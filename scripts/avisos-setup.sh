#!/bin/bash
# Correo a los responsables cuando algo falla (Zabbix, P1 y P2). Idempotente; tareas.sh la repite cada hora para seguir al AD.
#   TI (rol-ti): red, túneles, firewalls, energía, portal, archivo e identidad.   Soporte (rol-soporte): mesa y equipos de sede.
#   Administradores (rol-admin): todo.   P1 (Alta/Desastre): los tres.   Destino: atributo «mail» del AD (se omite @alcaldia.lab).
# Los correos solo quedan en la base de Zabbix: nunca se imprimen ni van a git.
# Uso: avisos-setup.sh [--solo-nodo zbx-server|zbx-server-b]   (solo instala el programa y las credenciales SMTP en ese nodo)
#      SOLO_ADMIN=1 avisos-setup.sh                            (ensayos: solo reciben los administradores)
#      SITIO=B avisos-setup.sh                                 (DR: el Zabbix del Site B; su BD viene de un respaldo que puede no traer los avisos)
set -euo pipefail; cd "$(dirname "$0")/.."; set -a; . ./.env; set +a
PID=$(grep -l '"name": "ACC-Lab"' ~/GNS3/projects/*/*.gns3 | head -1 | xargs dirname | xargs basename); C() { echo "GNS3.$1.$PID"; }
N=zbx-server; DC=dc1; PORTAL=portal; ZIP=10.10.20.33
[ "${SITIO:-A}" = B ] && { N=zbx-server-b; DC=dc2; PORTAL=portal-b; ZIP=10.20.20.33; }
[ "${1:-}" = --solo-nodo ] && N=$2
docker exec -i "$(C $N)" sh -c 'mkdir -p /usr/lib/zabbix/alertscripts; cat > /usr/lib/zabbix/alertscripts/acc-correo.sh; chmod 755 /usr/lib/zabbix/alertscripts/acc-correo.sh' < images/zabbix/rootfs/opt/acc/acc-correo.sh
printf "SMTP_USER='%s'\nSMTP_PASS='%s'\nSMTP_HOST='%s'\nSMTP_PORT='%s'\n" "${SMTP_USER:?}" "${SMTP_PASS:?}" "${SMTP_HOST:-smtp.gmail.com}" "${SMTP_PORT:-587}" | docker exec -i "$(C $N)" sh -c 'umask 077; cat > /etc/acc/smtp.env; chown zabbix /etc/acc/smtp.env'
[ "${1:-}" = --solo-nodo ] && { echo "$N: correo instalado"; exit 0; }
correos() { for u in $(docker exec "$(C $DC)" samba-tool group listmembers "$1"); do docker exec "$(C $DC)" samba-tool user show "$u" --attributes=mail 2>/dev/null | sed -n 's/^mail: //p'; done | { grep -v '@alcaldia\.lab$' || true; } | sort -u | paste -sd,; }
M_ADMIN=$(correos rol-admin); M_TI=$(correos rol-ti); M_SOPORTE=$(correos rol-soporte)
[ -n "$M_ADMIN" ] || { echo "! no se leyeron correos del AD: no se cambia nada"; exit 1; }
[ -n "${SOLO_ADMIN:-}" ] && { M_TI=""; M_SOPORTE=""; }
export M_ADMIN M_TI M_SOPORTE
docker exec -i -e ZABBIX_ADMIN_PASS -e M_ADMIN -e M_TI -e M_SOPORTE -e ZIP="$ZIP" "$(C $PORTAL)" python3 - <<'PY'
import json, os, secrets, urllib.request
def raw(m, p, t=None):
    r = urllib.request.Request(f"http://{os.environ['ZIP']}:8080/api_jsonrpc.php", json.dumps({"jsonrpc": "2.0", "method": m, "params": p, "id": 1}).encode(), {"Content-Type": "application/json-rpc"})
    if t: r.add_header("Authorization", "Bearer " + t)
    x = json.load(urllib.request.urlopen(r, timeout=30))
    if "error" in x: raise SystemExit(f"{m}: {x['error']}")
    return x["result"]
T = raw("user.login", {"username": "Admin", "password": os.environ["ZABBIX_ADMIN_PASS"]}); api = lambda m, p: raw(m, p, T)
def up(t, flt, d, idk):
    x = api(f"{t}.get", {"filter": flt, "output": [idk]})
    if x: api(f"{t}.update", {idk: x[0][idk], **d}); return x[0][idk]
    return api(f"{t}.create", {**flt, **d})[idk + "s"][0]
api("settings.update", {"severity_name_1": "P4 · Información", "severity_name_2": "P3 · Advertencia", "severity_name_3": "P2 · Media", "severity_name_4": "P1 · Alta", "severity_name_5": "P1 · Desastre"})
CU = ("Qué falló: {EVENT.NAME}\nEquipo: {HOST.NAME} ({HOST.IP})\nPrioridad: {EVENT.SEVERITY}\nDesde: {EVENT.DATE} {EVENT.TIME}\nGrupo: {TRIGGER.HOSTGROUP.NAME}\n\n"
      "Qué revisar: {TRIGGER.DESCRIPTION}\n\nEl ticket se abre solo en la mesa de servicio. Evento {EVENT.ID}.")
mt = up("mediatype", {"name": "Correo a responsables"}, {"type": 1, "status": 0, "exec_path": "acc-correo.sh", "maxattempts": 3, "maxsessions": 1,
    "parameters": [{"sortorder": 0, "value": "{ALERT.SENDTO}"}, {"sortorder": 1, "value": "{ALERT.SUBJECT}"}, {"sortorder": 2, "value": "{ALERT.MESSAGE}"}],
    "description": "Correo real agrupado (acc-correo.sh). Gestionado por avisos-setup.sh",
    "message_templates": [{"eventsource": 0, "recovery": 0, "subject": "[FALLA · {EVENT.SEVERITY}] {HOST.NAME}: {EVENT.NAME}", "message": CU},
                          {"eventsource": 0, "recovery": 1, "subject": "[RESUELTO] {HOST.NAME}: {EVENT.NAME} (duró {EVENT.DURATION})", "message": "Se recuperó: {EVENT.RECOVERY.DATE} {EVENT.RECOVERY.TIME}\n" + CU}]}, "mediatypeid")
hg = [g["groupid"] for g in api("hostgroup.get", {"output": ["groupid", "name"]}) if g["name"].startswith("ACC/")]
ug = up("usergroup", {"name": "ACC Avisos"}, {"gui_access": 3, "users_status": 0, "hostgroup_rights": [{"id": g, "permission": 2} for g in hg]}, "usrgrpid")
rol = next(r["roleid"] for r in api("role.get", {"output": ["roleid", "name"]}) if r["name"] == "User role"); U = {}
for k, n in (("ADMIN", "avisos-admin"), ("TI", "avisos-ti"), ("SOPORTE", "avisos-soporte")):
    med = [{"mediatypeid": mt, "sendto": c, "active": 0, "severity": 56, "period": "1-7,00:00-24:00"} for c in os.environ["M_" + k].split(",") if c]
    x = api("user.get", {"filter": {"username": n}, "output": ["userid"]})
    d = {"roleid": rol, "usrgrps": [{"usrgrpid": ug}], "medias": med, "name": "Avisos", "surname": k.title()}
    U[k] = x[0]["userid"] if x else api("user.create", {"username": n, "passwd": secrets.token_urlsafe(24) + "aA1!", **d})["userids"][0]
    if x: api("user.update", {"userid": U[k], **d})
    print(f"{n}: {len(med)} destinatario(s)")
SOP, AMB = {"glpi", "glpi-db", "glpi-b", "glpi-db-b", "ts1"}, {"kit-sede-01", "kit-sede-02", "kit-sede-03"}
for h in api("host.get", {"groupids": hg, "output": ["host"], "selectTags": ["tag", "value"]}):
    ant = [{"tag": t["tag"], "value": t["value"]} for t in h["tags"]]
    q = [t for t in ant if t["tag"] != "area"] + [{"tag": "area", "value": v} for v in (["soporte"] if h["host"] in SOP else ["ti", "soporte"] if h["host"] in AMB else ["ti"])]
    if sorted(map(str, q)) != sorted(map(str, ant)): api("host.update", {"hostid": h["hostid"], "tags": q})
sev = lambda v, f: {"conditiontype": 4, "operator": 5, "value": str(v), "formulaid": f}
area = lambda v, f: {"conditiontype": 26, "operator": 0, "value2": "area", "value": v, "formulaid": f}
for k, flt in (("ADMIN", {"evaltype": 1, "conditions": [{"conditiontype": 4, "operator": 5, "value": "3"}]}),
               ("TI", {"evaltype": 3, "formula": "A and (B or C)", "conditions": [sev(3, "A"), area("ti", "B"), sev(4, "C")]}),
               ("SOPORTE", {"evaltype": 3, "formula": "A and (B or C)", "conditions": [sev(3, "A"), area("soporte", "B"), sev(4, "C")]})):
    n = f"Correo a responsables: {k}"; x = api("action.get", {"filter": {"name": n}, "output": ["actionid"]})
    d = {"filter": flt, "status": 0, "esc_period": "1h", "pause_suppressed": 1,
         "operations": [{"operationtype": 0, "esc_period": "0", "esc_step_from": 1, "esc_step_to": 1, "opmessage": {"default_msg": 1, "mediatypeid": mt}, "opmessage_usr": [{"userid": U[k]}]}],
         "recovery_operations": [{"operationtype": 11, "opmessage": {"default_msg": 1}}]}
    if x: api("action.update", {"actionid": x[0]["actionid"], **d})
    else: api("action.create", {"name": n, "eventsource": 0, **d})
print("acciones de correo: P1 a los tres; P2 según el área")
PY
