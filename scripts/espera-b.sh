#!/bin/bash
# Tras «Start all»: detiene los nodos que deben estar apagados (espera del Site B y cinta).
# Uso: espera-b.sh
set -euo pipefail; cd "$(dirname "$0")/.."; set -a; . ./.env; set +a
PID=$(grep -l '"name": "ACC-Lab"' ~/GNS3/projects/*/*.gns3 | head -1 | xargs dirname | xargs basename); . scripts/lib/gns3-nodos.sh
docker exec "GNS3.portal-db-b.$PID" test -e /etc/acc/DR-ACTIVO 2>/dev/null && { echo "! el DR está activo: no se apaga nada (retorno: dr-retorno-a.sh)"; exit 1; }
nodo stop portal-b authelia-b gate-b archivo-b zbx-db-b zbx-server-b zbx-web-b glpi-db-b glpi-b lam-b tape
echo "en espera: portal-b authelia-b gate-b archivo-b zbx-*-b glpi-*-b lam-b; tape apagado"
