#!/bin/bash
# Demostraciones de la defensa. Cada una mide el corte y deja el laboratorio como estaba (también con Ctrl+C).
# Uso: demo.sh previo | zonas | isp | energia | bloqueo | respaldos | sla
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
  *) sed -n 2,3p "$0"; exit 1 ;;
esac
