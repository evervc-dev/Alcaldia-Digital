#!/bin/bash
# Demostraciones de la defensa. Cada una mide el corte y deja el laboratorio como estaba (también con Ctrl+C).
# Uso: demo.sh previo | zonas | isp | energia | bloqueo | respaldos | sla | desastre
set -uo pipefail; cd "$(dirname "$0")/.."; set -a; . ./.env; set +a
PID=$(grep -l '"name": "ACC-Lab"' ~/GNS3/projects/*/*.gns3 | head -1 | xargs dirname | xargs basename); . scripts/lib/gns3-nodos.sh
caida() { # segundos nodos...
  local s=$1 l; shift; l=$(mktemp); local N=("$@")
  trap 'nodo start "${N[@]}"; echo "  restaurado: ${N[*]}"; exit 130' INT TERM
  bash scripts/f10-sonda.sh $(( s + 70 )) "$l" & local sp=$!; sleep 10
  echo "$(date +%T) FUERA DE SERVICIO: ${N[*]} ($s s)"; for n in "${N[@]}"; do case $n in fw-*) nodo suspend "$n" ;; *) nodo stop "$n" ;; esac || { nodo start "${N[@]}"; return 1; }; done   # pausar un contenedor no corta: el kernel sigue reenviando
  sleep "$s"; nodo start "${N[@]}"; trap - INT TERM; echo "$(date +%T) restaurados; midiendo el retorno..."
  wait $sp; bash scripts/f10-sonda.sh informe "$l"; rm -f "$l"
}
case "${1:-}" in
  previo)  bash scripts/lab-check.sh | tail -60 ;;
  zonas)   bash scripts/test-zones.sh ;;
  isp)     caida 60 wsw-a1 ;;   # la acometida de ISP1 al Site A (apagar isp1 dejaría sin Internet a las sedes que solo lo tienen a él)
  energia) caida 60 fw-a1 sw-a1 wsw-a1 ;;
  bloqueo) docker exec "GNS3.atacante-ext.$PID" nmap -sS -Pn -n --top-ports 300 -T4 203.0.113.4 | tail -8
           echo "Esperando a que el vigía (1 min) lo bloquee..."; for i in $(seq 18); do sleep 5; bash scripts/fw.sh fw-a1 'pfctl -t ACC_IDS_BLOQUEO -T show' 2>/dev/null | grep -E '198\.18' && { echo "bloqueado a los $((i*5)) s"; exit 0; }; done; echo "no aparece en la tabla" ; exit 1 ;;
  respaldos) bash scripts/lab-check.sh | grep -iE 'respaldo|WORM|tape|Lock' ;;
  sla)     bash scripts/sla-informe.sh ;;
  desastre) # prepara el escenario (B con los últimos datos) y corta el Site A; NO activa B: lo pide el vigía y lo declara el Director
    C() { echo "GNS3.$1.$PID"; }; T0=$(date +%s); t() { echo "[$(( $(date +%s) - T0 ))s] $*"; }
    docker exec "$(C portal-db-b)" test -e /etc/acc/DR-ACTIVO 2>/dev/null && { echo "El DR ya está activo: primero bash scripts/dr-retorno-a.sh"; exit 1; }
    antes=$(docker exec "$(C portal-db-b)" cat /var/lib/postgresql/data/pgdata/replica_ok 2>/dev/null || true)
    nodo stop portal-db-b; nodo start portal-db-b; t "portal-db-b reiniciado: fuerza una réplica"
    docker exec "$(C archivo)" /config/acc/respaldo.sh ahora | sed 's/^/    /'; t "respaldo del archivo hecho (nas-a lo replica a nas-b)"
    for i in $(seq 60); do r=$(docker exec "$(C portal-db-b)" cat /var/lib/postgresql/data/pgdata/replica_ok 2>/dev/null || true); [ -n "$r" ] && [ "$r" != "$antes" ] && break; sleep 3; done
    [ -n "$r" ] && [ "$r" != "$antes" ] || { echo "! la réplica no se renovó en 3 min: revisar antes de seguir"; exit 1; }
    t "réplica del portal al día: $r"
    sleep 15; nodo stop wsw-a1 wsw-a2; t "FUERA DE SERVICIO: wsw-a1 y wsw-a2 (el Site A queda sin Internet ni túneles)"
    echo "El vigía avisará por correo en unos $(( ${VIGIA_MIN:-3} + 1 )) min. Estado: python3 scripts/vigia-dr.py estado"
    echo "El Director declara con: bash scripts/dr-declarar.sh   ·   Volver: encender wsw-a1 y wsw-a2 y bash scripts/dr-retorno-a.sh" ;;
  *) sed -n 2,3p "$0"; exit 1 ;;
esac
