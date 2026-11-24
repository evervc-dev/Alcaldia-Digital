#!/bin/bash
# Retorno al Site A tras un DR (P-A inverso). Requiere el Site A ya operativo (firewalls y cloudflared-a encendidos).
#   1) BD: se llevan a A solo las filas creadas o cambiadas en B (trámites, reportes, TOTP); nada de A se borra
#   2) archivo: documentos de archivo-b -> archivo (A)
#   3) mesa: los tickets abiertos por personas en B se registran en el GLPI de A (dr-tickets-b-a.py); DNS y WARP -> Site A
#      (el histórico de Zabbix en B no vuelve: RPO de S4 = 24 h)
#   4) portal-db-b vuelve a ser réplica (se quita la marca DR y se reinicia) y los nodos de B vuelven a espera
set -euo pipefail; cd "$(dirname "$0")/.."; set -a; . ./.env; set +a
PID=$(grep -l '"name": "ACC-Lab"' ~/GNS3/projects/*/*.gns3 | head -1 | xargs dirname | xargs basename)
. scripts/lib/gns3-nodos.sh
C() { echo "GNS3.$1.$PID"; }
T0=$(date +%s); paso() { echo "[$(( $(date +%s) - T0 ))s] $*"; }

docker exec "$(C portal-db)" sh -c ". /etc/acc/pg.env; PGPASSWORD=\$POSTGRES_PASSWORD pg_isready -q -h 10.20.20.22" || { echo "! el Site A aún no alcanza al Site B"; exit 1; }

docker exec "$(C portal-db-b)" test -e /etc/acc/DR-ACTIVO || { echo "! el DR no está activo: no hay nada que devolver (para mover solo el DNS: dr-dns-switch.sh A)"; exit 1; }

# 1) BD: a A se llevan SOLO las filas creadas o cambiadas en B desde la activación (dr_base); lo que A tuviera se conserva
docker exec "$(C portal-db)" /etc/acc/respaldo.sh ahora | sed 's/^/    respaldo previo: /'
B() { docker exec -i "$(C portal-db-b)" sh -c '. /etc/acc/pg.env; PGPASSWORD=$POSTGRES_PASSWORD psql -q -tA -v ON_ERROR_STOP=1 -h 127.0.0.1 -U $POSTGRES_USER -d portal'; }
A() { docker exec -i "$(C portal-db)" sh -c '. /etc/acc/pg.env; PGPASSWORD=$POSTGRES_PASSWORD psql -q -tA -v ON_ERROR_STOP=1 -h 127.0.0.1 -U $POSTGRES_USER -d portal'; }
[ "$(echo "select to_regclass('dr_base.tramites') is not null" | B)" = t ] || { echo "! falta la foto de partida (dr_base) en portal-db-b: comparar a mano antes de volver"; exit 1; }
for t in tramites reportes tramites_historial; do
  K=$([ $t = tramites_historial ] && echo id || echo folio)
  COL=$(echo "select string_agg(column_name,',' order by ordinal_position) from information_schema.columns where table_schema='public' and table_name='$t'" | B)
  SETS=$(tr ',' '\n' <<<"$COL" | grep -vx "$K" | sed 's/.*/&=excluded.&/' | paste -sd,)
  N=$(echo "select count(*) from (select * from public.$t except select * from dr_base.$t) x" | B)
  { echo "begin; create temp table x (like public.$t) on commit drop; copy x ($COL) from stdin;"
    echo "copy (select $COL from public.$t except select $COL from dr_base.$t) to stdout" | B; echo '\.'
    echo "insert into public.$t ($COL) select $COL from x on conflict ($K) do update set $SETS; commit;"; } | A
  paso "BD: $t: $N creados o cambiados en B, llevados a A (total en A: $(echo "select count(*) from public.$t" | A))"
done
{ echo "begin; create temp table x (like authelia.totp_configurations) on commit drop; alter table x drop column id; copy x (created_at,last_used_at,username,issuer,algorithm,digits,period,secret) from stdin;"
  echo "copy (select created_at,last_used_at,username,issuer,algorithm,digits,period,secret from authelia.totp_configurations c where not exists (select 1 from dr_base.totp b where b.username=c.username and b.created_at=c.created_at)) to stdout" | B; echo '\.'
  echo "delete from authelia.totp_configurations a using x where a.username=x.username; insert into authelia.totp_configurations (created_at,last_used_at,username,issuer,algorithm,digits,period,secret) select * from x; commit;"; } | A
paso "MFA: registros TOTP nuevos de B llevados a A"

# 2) archivo B -> A
# solo lo creado o cambiado en B desde la activación: B partió del último respaldo y no debe pisar documentos más nuevos de A
docker exec "$(C archivo-b)" test -e /config/acc-dr-inicio || { echo "! falta la marca de inicio del DR en archivo-b"; exit 1; }
N=$(docker exec "$(C archivo-b)" sh -c 'cd /srv && find . -type f -newer /config/acc-dr-inicio ! -name .gns3_perms > /tmp/dr-lista; wc -l < /tmp/dr-lista')
if [ "$N" -gt 0 ]; then docker exec "$(C archivo-b)" sh -c 'cd /srv && tar -cf - -T /tmp/dr-lista' | docker exec -i "$(C archivo)" tar -C /srv -xf -; fi; paso "archivo: $N documentos creados o cambiados en B"
docker exec "$(C archivo)" sh -c 'chown -R user /srv 2>/dev/null; true'
paso "archivo: $(docker exec "$(C archivo)" sh -c 'find /srv -type f ! -name ".*" | wc -l') documentos en A"

# 3) mesa y DNS -> A
if docker exec "$(C glpi-b)" true 2>/dev/null && [ -n "$(docker exec -e MYSQL_PWD="$GLPI_DB_ROOT_PASS" "$(C glpi-db-b)" mariadb -h127.0.0.1 -uroot -N glpi -e 'select valor from acc_dr where clave="ticket"' 2>/dev/null)" ]; then
  bash scripts/dr-tickets-b-a.sh | sed 's/^/    /' || { echo "! los tickets de B no se pudieron copiar: se deja glpi-b encendido"; GLPI_B=1; }
fi
CF_HOSTS="portal archivo auth monitor mesa" bash scripts/dr-dns-switch.sh A | sed 's/^/    /'; bash scripts/dr-warp-switch.sh A | sed 's/^/    /'
for i in $(seq 1 30); do [ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 8 https://portal.evervc.dev/)" = 200 ] && break; sleep 3; done
paso "portal.evervc.dev: HTTP $(curl -s -o /dev/null -w '%{http_code}' --max-time 8 https://portal.evervc.dev/) — $(curl -s --max-time 8 https://portal.evervc.dev/ | grep -oE 'Site [AB]' | head -1)"

# Cloudflare tarda 1-2 min en propagar el cambio a todos sus nodos: B debe seguir sirviendo mientras tanto
paso "esperando 120 s de propagación de DNS en Cloudflare antes de devolver B a espera..."; sleep 120
# 4) B vuelve a ser réplica
docker exec "$(C portal-db-b)" sh -c 'mv /etc/acc/DR-ACTIVO /etc/acc/DR-finalizado-$(date +%Y%m%d%H%M) 2>/dev/null; true'
paso "marca DR retirada"
nodo stop portal-b authelia-b gate-b archivo-b portal-db-b zbx-server-b zbx-web-b zbx-db-b lam-b; [ "${GLPI_B:-0}" = 1 ] || nodo stop glpi-b glpi-db-b; nodo start portal-db-b
paso "portal-db-b reiniciado (vuelve a ser réplica); los demás nodos de B, en espera"
