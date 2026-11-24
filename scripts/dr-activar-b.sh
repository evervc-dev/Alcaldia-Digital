#!/bin/bash
# Procedimiento P-A (Fase 5): pérdida total del Site A -> servicios en el Site B (DR en caliente).
# Enciende los nodos en espera del Site B (portal-b, authelia-b, gate-b, archivo-b) y mide los tiempos:
#   1) portal-db-b deja de ser réplica (si no, al volver A la copia horaria pisaría los trámites nuevos)
#   2) configuración de los servicios de B desde .env (services-setup.sh SITE=B)
#   3) archivo-b: restaura los documentos del último respaldo desde nas-b (restic)
#   4) DNS de Cloudflare -> túnel del Site B (portal, archivo, auth)
#   5) verificación desde Internet
#   6) monitoreo, mesa y LAM (dr-servicios-b.sh), después de S1-S3 (orden de la Fase 2)
# Si el DR ya estaba activo no se restaura nada (se perdería lo registrado en B).
# Uso: dr-activar-b.sh [--sin-soporte]
set -euo pipefail; cd "$(dirname "$0")/.."; set -a; . ./.env; set +a
PID=$(grep -l '"name": "ACC-Lab"' ~/GNS3/projects/*/*.gns3 | head -1 | xargs dirname | xargs basename)
. scripts/lib/gns3-nodos.sh
C() { echo "GNS3.$1.$PID"; }
T0=$(date +%s); paso() { echo "[$(( $(date +%s) - T0 ))s] $*"; }

nodo start portal-b authelia-b gate-b archivo-b; sleep 5; paso "nodos en espera del Site B encendidos"
for n in portal-b authelia-b gate-b archivo-b portal-db-b nas-b cloudflared-b dc2; do
  docker inspect -f '{{.State.Running}}' "$(C $n)" 2>/dev/null | grep -q true || { echo "! $n no está encendido: enciéndalo primero"; exit 1; }
done

YA=0; docker exec "$(C portal-db-b)" test -e /etc/acc/DR-ACTIVO && YA=1
[ $YA = 1 ] && paso "AVISO: el DR ya estaba activo (sin retorno): se conserva lo que hay en B"
# 1) fin de la réplica: marca DR (la respetan las imágenes nuevas) y se detiene el bucle en marcha
docker exec "$(C portal-db-b)" sh -c 'touch /etc/acc/DR-ACTIVO
  for s in $(ps -o pid,args | awk "\$2==\"sleep\" && (\$3==3600 || \$3==300) {print \$1}"); do
    pp=$(awk "/^PPid/{print \$2}" /proc/$s/status); kill "$pp" "$s" 2>/dev/null; done; true'
paso "portal-db-b: réplica detenida, BD en modo primario (último dato: $(docker exec "$(C portal-db-b)" cat /var/lib/postgresql/data/pgdata/replica_ok))"

# foto de partida: al volver solo se llevan a A las filas creadas o cambiadas en B (dr-retorno-a.sh)
if [ $YA = 0 ]; then docker exec -i "$(C portal-db-b)" sh -c '. /etc/acc/pg.env; PGPASSWORD=$POSTGRES_PASSWORD psql -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -U $POSTGRES_USER -d portal' <<'SQL'
set client_min_messages=warning; drop schema if exists dr_base cascade; create schema dr_base;
create table dr_base.tramites as table public.tramites; create table dr_base.reportes as table public.reportes; create table dr_base.tramites_historial as table public.tramites_historial;
create table dr_base.totp as select username, created_at from authelia.totp_configurations;
SQL
paso "foto de partida de la BD del portal (para el retorno sin pérdidas)"; fi

# 2) servicios de B
LOG=$(mktemp); SITE=B bash scripts/services-setup.sh >"$LOG" 2>&1 || { echo "! services-setup SITE=B falló: NO se cambia el DNS"; tail -5 "$LOG"; exit 1; }
rm -f "$LOG"; nodo stop portal-b authelia-b gate-b; nodo start portal-b authelia-b gate-b   # leen la configuración (y los secretos) al arrancar
paso "servicios del Site B configurados (portal-b, authelia-b, gate-b, cloudflared-b)"

# 3) archivo-b desde nas-b
if [ $YA = 0 ]; then
docker exec -e RESTIC_PASSWORD="$RESTIC_PASSWORD" -e AWS_ACCESS_KEY_ID=restic -e AWS_SECRET_ACCESS_KEY="$RESTIC_S3_KEY" "$(C nas-b)" sh -c \
  'export RESTIC_REPOSITORY=s3:http://127.0.0.1:9000/respaldos/repo; mkdir -p /tmp/dr-archivo; restic restore latest --no-cache --no-lock --host archivo --target /tmp/dr-archivo -q --include /srv'
docker exec "$(C nas-b)" tar -C /tmp/dr-archivo/srv -cf - . | docker exec -i "$(C archivo-b)" tar -C /srv -xf -
docker exec "$(C archivo-b)" sh -c 'chown -R user /srv 2>/dev/null; true'
docker exec "$(C archivo-b)" touch /config/acc-dr-inicio   # lo posterior a esta marca es lo creado en B: solo eso vuelve a A
paso "archivo-b: $(docker exec "$(C archivo-b)" sh -c 'find /srv -type f ! -name ".*" | wc -l') documentos restaurados desde nas-b"
fi

# 4) B tiene que responder ANTES de mover el DNS (desde su propia DMZ)
for i in $(seq 1 40); do docker exec "$(C nginx-dmz-b)" curl -sf -m 3 -o /dev/null -H "Host: portal.evervc.dev" http://127.0.0.1/ && docker exec "$(C nginx-dmz-b)" curl -sf -m 3 -o /dev/null -H "Host: auth.evervc.dev" http://127.0.0.1/api/health && L=1 && break; sleep 2; done
[ "${L:-0}" = 1 ] || { echo "! portal/authelia de B no responden: NO se cambia el DNS"; exit 1; }
paso "portal-b y authelia-b responden por nginx-dmz-b"
bash scripts/dr-dns-switch.sh B | sed 's/^/    /'
paso "DNS de Cloudflare apuntando al Site B"

# 5) verificación
for i in $(seq 1 30); do [ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 8 https://portal.evervc.dev/)" = 200 ] && break; sleep 3; done
paso "portal.evervc.dev: HTTP $(curl -s -o /dev/null -w '%{http_code}' --max-time 8 https://portal.evervc.dev/) — $(curl -s --max-time 8 https://portal.evervc.dev/ | grep -oE 'Site [AB]' | head -1)"
paso "archivo.evervc.dev (pide login): HTTP $(curl -s -o /dev/null -w '%{http_code}' --max-time 8 https://archivo.evervc.dev/)"
paso "auth.evervc.dev: HTTP $(curl -s -o /dev/null -w '%{http_code}' --max-time 8 https://auth.evervc.dev/)"
if [ "${1:-}" != --sin-soporte ]; then
  bash scripts/dr-servicios-b.sh $([ $YA = 1 ] && echo --sin-restaurar) || echo "! monitoreo, mesa o LAM no quedaron listos en B (portal, archivo y login sí): repetir dr-servicios-b.sh"
  paso "monitoreo, mesa y LAM"
fi
echo "Site B ACTIVO. Retorno: scripts/dr-retorno-a.sh (cuando el Site A vuelva)."
