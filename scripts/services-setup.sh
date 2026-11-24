#!/bin/bash
# Entrega configuración con secretos (desde .env) a los servicios del Site A. Nunca imprime secretos. Idempotente.
# Después: reiniciar los nodos afectados con gns3-mcp.
set -euo pipefail; cd "$(dirname "$0")/.."; set -a; . ./.env; set +a
PID=$(grep -l '"name": "ACC-Lab"' ~/GNS3/projects/*/*.gns3 | head -1 | xargs dirname | xargs basename)
put() { docker exec -i "GNS3.$1.$PID" sh -c "mkdir -p \$(dirname '$2') && umask 077 && cat > '$2'"; echo "  $1: $2"; }
SITE=${SITE:-A}; SFX=$([ "$SITE" = B ] && echo "-b" || echo "")
DBIP=$([ "$SITE" = B ] && echo 10.20.20.22 || echo 10.10.20.22)
REPL=$([ "$SITE" = B ] && printf "REPLICA_DE='10.10.20.22'\nREPLICA_CADA='3600'\n" || true)
if [ "${SOLO_SOPORTE:-0}" = 0 ]; then   # SOLO_SOPORTE=1: solo LAM, Zabbix y GLPI
{ printf "POSTGRES_USER='portal'\nPOSTGRES_PASSWORD='%s'\nPOSTGRES_DB='portal'\nPGDATA='/var/lib/postgresql/data/pgdata'\n" "$PORTAL_DB_PASS"; printf '%s' "$REPL"; } | put portal-db$SFX /etc/acc/pg.env
CAT=$(echo "select id from glpi_itilcategories where name='Portal ciudadano: reporte de falla'" | docker exec -i -e MYSQL_PWD="$GLPI_DB_ROOT_PASS" "GNS3.glpi-db.$PID" mariadb -uroot -N glpi 2>/dev/null || true)
printf "DATABASE_URL='postgresql://portal:%s@%s/portal'\nPORTAL_SITE='Site %s'\nTZ='America/El_Salvador'\nGLPI_URL='http://%s/apirest.php'\nGLPI_PORTAL_USER='portal'\nGLPI_PORTAL_PASS='%s'\nGLPI_CATEGORIA_ID='%s'\nPROXY_SECRET='%s'\n" "$PORTAL_DB_PASS" "$DBIP" "$SITE" "$([ "$SITE" = B ] && echo 10.20.20.31 || echo 10.10.20.31)" "$GLPI_PORTAL_PASS" "$CAT" "${PROXY_SECRET:?gen-secrets.sh}" | put portal$SFX /etc/acc/portal.env   # reportes ciudadanos -> GLPI (en DR, pendientes hasta que GLPI de B arranca)
printf 'proxy_set_header X-Acc-Proxy "%s";\n' "$PROXY_SECRET" | put nginx-dmz$SFX /etc/nginx/conf.d/certs/portal-auth.inc
printf 'proxy_set_header X-Acc-%s $acc_user;\n' "${ARCHIVO_HEADER_ID:?gen-secrets.sh}" | put nginx-dmz$SFX /etc/nginx/conf.d/certs/archivo-auth.inc   # el mismo nombre en filebrowser: archivo-setup.sh
TOK_VAR="CF_TUNNEL_TOKEN_$SITE"; printf '%s' "${!TOK_VAR}" | put cloudflared-$(echo $SITE | tr A-Z a-z) /etc/acc/tunnel.token
# --- gate y authelia (en B quedan en espera: se encienden en DR) ---
GATE=gate$SFX; AUTH=authelia$SFX
LDAPS=$([ "$SITE" = B ] && echo "ldaps://10.20.20.10,ldaps://10.10.20.10" || echo "ldaps://10.10.20.10,ldaps://10.20.20.10")
put $GATE /etc/acc/horario.conf < config/politicas/horario.conf
[ "$SITE" = A ] && for n in ts1 puesto-01; do docker inspect "GNS3.$n.$PID" >/dev/null 2>&1 && put $n /var/lib/samba/acc/horario.conf < config/politicas/horario.conf; done
printf "LDAP_BIND_DN=svc-lectura@ad.alcaldia.lab\nLDAP_BIND_PW=%s\nLDAP_URL=%s\nAUTHELIA_URL=http://%s:9091\nPOLITICA_DN=svc-politica@ad.alcaldia.lab\nPOLITICA_PW=%s\nGLPI_PASS=%s\nGLPI_URL=http://%s/apirest.php\n" "$SVC_LDAP_PASS" "$LDAPS" "$([ "$SITE" = B ] && echo 10.20.20.11 || echo 10.10.20.11)" "$SVC_POLITICA_PASS" "$GLPI_ACCESOS_PASS" "$([ "$SITE" = B ] && echo 10.20.20.31 || echo 10.10.20.31)" | put $GATE /etc/acc/gate.env
export LDAP_ADDR="ldaps://$([ "$SITE" = B ] && echo 10.20.20.10 || echo 10.10.20.10):636" PG_ADDR=$DBIP
if [ -n "${SMTP_USER:-}" ] && [ -n "${SMTP_PASS:-}" ]; then   # correo REAL (códigos del MFA); sin estas variables: mailpit
  export NOTIFIER="  disable_startup_check: true
  smtp:
    address: 'submission://${SMTP_HOST:-smtp.gmail.com}:${SMTP_PORT:-587}'
    timeout: '30s'   # redes lentas (24/11: los códigos no salían con 5 s)
    username: '$SMTP_USER'
    password: '$SMTP_PASS'
    sender: 'Alcaldia Digital <$SMTP_USER>'
    subject: '[Alcaldia Digital] {title}'"
elif [ "$SITE" = B ]; then export NOTIFIER="  filesystem:
    filename: '/config/notificaciones.txt'"
else export NOTIFIER="  smtp:
    address: 'smtp://10.10.20.32:1025'
    sender: 'Alcaldia Digital <no-reply@evervc.dev>'
    disable_require_tls: true
    disable_starttls: true"; fi
python3 - <<'PY2' | put $AUTH /config/configuration.yml
import os,re,sys
t=open("config/authelia/configuration.yml.tpl").read()
sys.stdout.write(re.sub(r"\$\{(\w+)\}", lambda m: os.environ[m.group(1)], t))
PY2
put $AUTH /config/certs/ca.crt < config/pki/ca.crt
for x in logo.png favicon.ico; do put $AUTH /config/assets/$x < config/authelia/assets/$x; done
for l in es en; do put $AUTH /config/assets/locales/$l/portal.json < config/authelia/assets/locales/$l/portal.json; done
fi
# --- LAM, Zabbix y GLPI (en B quedan en espera: se encienden y restauran con dr-servicios-b.sh) ---
R=$([ "$SITE" = B ] && echo 10.20.20 || echo 10.10.20)
if [ "$SITE" = A ] || [ "${CON_SOPORTE:-0}" = 1 ]; then
  [ "$SITE" = B ] && LDC=10.20.20.10 || LDC=10.10.20.10
  sed "s|ldaps://10.10.20.10:636|ldaps://$LDC:636|" config/lam/lam-perfil.json | put lam$SFX /etc/acc/lam-perfil.json
  printf "SVC_LDAP_PASS='%s'\nLAM_MASTER_PASS='%s'\n" "$SVC_LDAP_PASS" "$LAM_MASTER_PASS" | put lam$SFX /etc/acc/lam.env
  printf "POSTGRES_USER='zabbix'\nPOSTGRES_PASSWORD='%s'\nPOSTGRES_DB='zabbix'\nPGDATA='/var/lib/postgresql/data/pgdata'\n" "$ZABBIX_DB_PASS" | put zbx-db$SFX /etc/acc/pg.env
  printf "DB_SERVER_HOST='%s.34'\nPOSTGRES_USER='zabbix'\nPOSTGRES_PASSWORD='%s'\nPOSTGRES_DB='zabbix'\nZBX_STARTPINGERS='5'\nZBX_STARTHTTPPOLLERS='5'\nZBX_TIMEOUT='10'\n" "$R" "$ZABBIX_DB_PASS" | put zbx-server$SFX /etc/acc/zbx.env$([ "$SITE" = B ] && echo .espera)   # en B se activa tras restaurar la BD
  printf "DB_SERVER_HOST='%s.34'\nPOSTGRES_USER='zabbix'\nPOSTGRES_PASSWORD='%s'\nPOSTGRES_DB='zabbix'\nZBX_SERVER_HOST='%s.30'\nZBX_SERVER_NAME='Alcaldía Digital%s'\nPHP_TZ='America/El_Salvador'\n" "$R" "$ZABBIX_DB_PASS" "$R" "$([ "$SITE" = B ] && echo ' · Site B (DR)')" | put zbx-web$SFX /etc/acc/zbx.env
  printf "MARIADB_ROOT_PASSWORD='%s'\nMARIADB_DATABASE='glpi'\nMARIADB_USER='glpi'\nMARIADB_PASSWORD='%s'\nMARIADB_AUTO_UPGRADE='1'\n" "$GLPI_DB_ROOT_PASS" "$GLPI_DB_PASS" | put glpi-db$SFX /etc/acc/db.env
  printf "GLPI_DB_HOST='%s.35'\nGLPI_DB_PORT='3306'\nGLPI_DB_NAME='glpi'\nGLPI_DB_USER='glpi'\nGLPI_DB_PASSWORD='%s'\n" "$R" "$GLPI_DB_PASS" | put glpi$SFX /etc/acc/glpi.env$([ "$SITE" = B ] && echo .espera)
fi
if [ "$SITE" = B ]; then   # lam.evervc.dev en la DMZ de B (solo por WARP)
  for x in crt key; do [ -s secrets/lego/certificates/lam.evervc.dev.$x ] && put nginx-dmz-b /etc/nginx/conf.d/certs/lam.evervc.dev.$x < secrets/lego/certificates/lam.evervc.dev.$x; done
  [ -s secrets/lego/certificates/lam.evervc.dev.key ] && sed 's/10\.10\.20\./10.20.20./g; s/10\.10\.30\./10.20.30./g' config/nodes/nginx-dmz/extra/lam.conf | put nginx-dmz-b /etc/nginx/conf.d/lam.conf
  docker exec "GNS3.nginx-dmz-b.$PID" sh -c 'chmod 644 /etc/nginx/conf.d/lam.conf 2>/dev/null; nginx -t 2>/dev/null && nginx -s reload'
fi
