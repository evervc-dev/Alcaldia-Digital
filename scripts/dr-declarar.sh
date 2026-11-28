#!/bin/bash
# Declaración del desastre (Fase 5, P-A): la decisión es del Director; este comando la registra y activa el Site B.
# Lo pide el correo del vigía (vigia-dr.py). Registra quién y cuándo (correo a los responsables y ticket P1 en la mesa de B).
# Uso: dr-declarar.sh                         (pregunta)
#      dr-declarar.sh --por "Cargo o nombre"  (sin preguntas; para ensayos)
set -euo pipefail; cd "$(dirname "$0")/.."; set -a; . ./.env; set +a
PID=$(grep -l '"name": "ACC-Lab"' ~/GNS3/projects/*/*.gns3 | head -1 | xargs dirname | xargs basename); C() { echo "GNS3.$1.$PID"; }
echo "== Estado según el vigía =="; python3 scripts/vigia-dr.py estado
if docker exec "$(C portal-db-b)" test -e /etc/acc/DR-ACTIVO 2>/dev/null; then echo "El DR ya está activo. Para volver: bash scripts/dr-retorno-a.sh"; exit 1; fi
POR=""; [ "${1:-}" = --por ] && POR=${2:?falta quién declara}
if [ -z "$POR" ]; then
  python3 scripts/vigia-dr.py estado | grep -q 'Site A desde B: True' && echo "!! El Site A RESPONDE desde el Site B. Declarar ahora deja dos sitios activos hasta el retorno."
  read -rp "Quién declara (cargo y nombre): " POR; [ -n "$POR" ] || exit 1
  read -rp "Escriba DECLARO para activar el Site B: " OK; [ "$OK" = DECLARO ] || { echo "Cancelado: no se cambió nada."; exit 1; }
fi
H=$(date '+%F %T'); mkdir -p ~/.local/state; echo "$H desastre declarado por: $POR" >> ~/.local/state/acc-vigia-dr.log
printf 'El desastre del Site A fue declarado a las %s por: %s.\nSe está activando el Site B (dr-activar-b.sh). Llegará otro correo al terminar.\n' "$H" "$POR" \
  | python3 scripts/vigia-dr.py correo "[P1 · DESASTRE DECLARADO] Activando el Site B" || echo "(no se pudo enviar el correo; se sigue)"
T0=$(date +%s); RES=0; bash scripts/dr-activar-b.sh 2>&1 | tee /tmp/dr-declarar.$$ || RES=$?
S=$(( $(date +%s) - T0 )); RESUMEN=$(grep -E '^\[|^!|Site B ACTIVO' /tmp/dr-declarar.$$ | tail -25); rm -f /tmp/dr-declarar.$$
if [ $RES = 0 ]; then ASUNTO="[DR] Site B ACTIVO en $S s"; else ASUNTO="[P1 · DR] La activación del Site B FALLÓ: revisar ya"; fi
printf 'Declarado a las %s por: %s.\n\n%s\n\nRetorno (cuando el Director lo apruebe): bash scripts/dr-retorno-a.sh\n' "$H" "$POR" "$RESUMEN" | python3 scripts/vigia-dr.py correo "$ASUNTO" || true
# ticket P1 en la mesa del Site B: deja constancia en GLPI (vuelve a A con dr-retorno-a.sh)
if [ $RES = 0 ]; then
  docker exec -i -e GLPI_ADMIN_PASS -e POR="$POR" -e H="$H" -e S="$S" "$(C portal-b)" python3 - <<'PY' || echo "(no se pudo abrir el ticket en GLPI de B)"
import base64, json, os, urllib.request as u
U = "http://10.20.20.31/apirest.php"
def c(m, p, b=None, h={}):
    return json.load(u.urlopen(u.Request(U + p, json.dumps(b).encode() if b else None, {"Content-Type": "application/json", **h}, method=m), timeout=30))
H = {"Session-Token": c("GET", "/initSession", h={"Authorization": "Basic " + base64.b64encode(b"glpi:" + os.environ["GLPI_ADMIN_PASS"].encode()).decode()})["session_token"]}
t = c("POST", "/Ticket", {"input": {"name": "[DR] Desastre declarado: servicios en el Site B", "urgency": 5, "impact": 5, "priority": 5, "type": 1,
      "content": f"<p>Declarado el {os.environ['H']} por: {os.environ['POR']}.</p><p>Site B activo en {os.environ['S']} s (dr-activar-b.sh). Retorno: dr-retorno-a.sh.</p>"}}, H)
print(f"ticket P1 #{t['id']} en la mesa del Site B")
PY
fi
exit $RES
