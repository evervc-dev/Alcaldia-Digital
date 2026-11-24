#!/bin/bash
# Retorno del DR: registra en el GLPI de A lo que las PERSONAS hicieron en el GLPI de B (tickets nuevos, y seguimientos o
# soluciones en tickets anteriores). Los que abrió Zabbix en B no se copian (solo se cuentan). Se puede repetir: no duplica.
set -euo pipefail; cd "$(dirname "$0")/.."; set -a; . ./.env; set +a
PID=$(grep -l '"name": "ACC-Lab"' ~/GNS3/projects/*/*.gns3 | head -1 | xargs dirname | xargs basename)
q() { docker exec -i -e MYSQL_PWD="$GLPI_DB_ROOT_PASS" "GNS3.$1.$PID" mariadb -h127.0.0.1 -uroot -N --default-character-set=utf8mb4 glpi; }
D=$(q glpi-db-b <<'SQL'
select json_object(
 'nuevos', (select coalesce(json_arrayagg(json_object('id',t.id,'n',t.name,'c',t.content,'f',t.date,'st',t.status,'u',t.urgency,'i',t.impact,'cat',t.itilcategories_id,'quien',coalesce(u.name,'?'))),json_array()) from glpi_tickets t left join glpi_users u on u.id=t.users_id_recipient where t.id>(select valor from acc_dr where clave='ticket') and t.is_deleted=0 and coalesce(u.name,'')<>'zabbix'),
 'zabbix', (select count(*) from glpi_tickets t join glpi_users u on u.id=t.users_id_recipient where t.id>(select valor from acc_dr where clave='ticket') and u.name='zabbix'),
 'seg', (select coalesce(json_arrayagg(json_object('t',s.items_id,'c',s.content,'f',s.date,'quien',coalesce(u.name,'?'))),json_array()) from glpi_itilfollowups s left join glpi_users u on u.id=s.users_id where s.itemtype='Ticket' and s.id>(select valor from acc_dr where clave='seguimiento') and coalesce(u.name,'')<>'zabbix'),
 'sol', (select coalesce(json_arrayagg(json_object('t',s.items_id,'c',s.content,'f',s.date_creation,'quien',coalesce(u.name,'?'))),json_array()) from glpi_itilsolutions s left join glpi_users u on u.id=s.users_id where s.itemtype='Ticket' and s.id>(select valor from acc_dr where clave='solucion') and coalesce(u.name,'')<>'zabbix'),
 'base', (select valor from acc_dr where clave='ticket'));
SQL
)
Y=$(echo "select coalesce(json_arrayagg(substring_index(substring_index(name,']',1),'[DR-B ',-1)),json_array()) from glpi_tickets where name like '[DR-B %'" | q glpi-db)
docker exec -i -e D="$D" -e Y="$Y" -e GLPI_ADMIN_PASS -e MARCA="$(date +%Y%m%d%H%M)" "GNS3.portal.$PID" python3 - <<'PY'
import base64, json, os, urllib.request
d = json.loads(os.environ["D"]); ya = set(json.loads(os.environ["Y"])); U = "http://10.10.20.31/apirest.php"
def c(m, p, b=None, h=None):
    r = urllib.request.Request(U + p, json.dumps(b).encode() if b else None, {"Content-Type": "application/json", **(h or {"Session-Token": T})}, method=m)
    return json.loads(urllib.request.urlopen(r, timeout=30).read() or "null")
T = c("GET", "/initSession", h={"Authorization": "Basic " + base64.b64encode(("glpi:" + os.environ["GLPI_ADMIN_PASS"]).encode()).decode()})["session_token"]
acts = {}
for k, et in (("seg", "Seguimiento"), ("sol", "Solución")):
    for x in d[k]: acts.setdefault(x["t"], []).append(f"<p><b>{et} en el Site B</b> · {x['quien']} · {x['f']} UTC</p>{x['c']}")
n = v = 0
for t in d["nuevos"]:
    marca = f"{t['id']}/{t['f'][:10]}"
    if marca in ya: continue
    cuerpo = f"<p><i>Abierto en el Site B durante el DR por {t['quien']} el {t['f']} UTC.</i></p>{t['c']}" + "".join(acts.get(t["id"], []))
    r = c("POST", "/Ticket", {"input": {"name": f"[DR-B {marca}] {t['n']}", "content": cuerpo, "type": 1, "urgency": t["u"], "impact": t["i"], **({"itilcategories_id": t["cat"]} if t["cat"] else {})}})
    n += 1
    if t["st"] in (5, 6): c("POST", "/ITILSolution", {"input": {"itemtype": "Ticket", "items_id": r["id"], "content": "Resuelto en el Site B durante el DR."}})
for tid, xs in acts.items():
    if tid <= d["base"]:
        for x in xs:
            try: c("POST", "/ITILFollowup", {"input": {"itemtype": "Ticket", "items_id": tid, "content": x}}); v += 1
            except Exception as e: print("ticket", tid, "no aceptó el seguimiento:", e)
c("GET", "/killSession"); print(f"mesa: {n} tickets de B registrados en A, {v} seguimientos añadidos, {d['zabbix']} tickets automáticos de Zabbix no copiados")
PY
echo "update acc_dr a set valor=(select coalesce(max(id),0) from glpi_itilfollowups) where clave='seguimiento'; update acc_dr a set valor=(select coalesce(max(id),0) from glpi_itilsolutions) where clave='solucion'" | q glpi-db-b
# el reporte ciudadano debe apuntar al número que su ticket tiene en A
echo "select concat(id,' ',regexp_substr(name,'R-[0-9]{8}-[0-9A-F]{6}')) from glpi_tickets where name like '[DR-B %' and name regexp 'R-[0-9]{8}-[0-9A-F]{6}'" | q glpi-db | while read -r id fol; do
  echo "update reportes set ticket=$id where folio='$fol';"; done | docker exec -i "GNS3.portal-db.$PID" sh -c '. /etc/acc/pg.env; PGPASSWORD=$POSTGRES_PASSWORD psql -q -h 127.0.0.1 -U $POSTGRES_USER -d portal'
