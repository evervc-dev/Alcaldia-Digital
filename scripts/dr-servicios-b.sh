#!/bin/bash
# DR (Fase 5 §4.2): enciende en el Site B el monitoreo (S4), la mesa (S5) y LAM, con los datos del último respaldo de nas-b.
# Nodos en espera: zbx-db-b, zbx-server-b, zbx-web-b, glpi-db-b, glpi-b, lam-b. Lo llama dr-activar-b.sh; también vale solo.
# Uso: [SIN_DNS=1] dr-servicios-b.sh [--sin-restaurar]   (si el DR ya estaba activo: no pisar lo registrado en B)
set -euo pipefail; cd "$(dirname "$0")/.."; set -a; . ./.env; set +a
PID=$(grep -l '"name": "ACC-Lab"' ~/GNS3/projects/*/*.gns3 | head -1 | xargs dirname | xargs basename); . scripts/lib/gns3-nodos.sh
C() { echo "GNS3.$1.$PID"; }; T0=$(date +%s); paso() { echo "[S4-S5 $(( $(date +%s) - T0 ))s] $*"; }
NB=(zbx-db-b zbx-server-b zbx-web-b glpi-db-b glpi-b lam-b)
rst() { docker exec -e RESTIC_PASSWORD="$RESTIC_PASSWORD" -e AWS_ACCESS_KEY_ID=restic -e AWS_SECRET_ACCESS_KEY="$RESTIC_S3_KEY" -e RESTIC_REPOSITORY=s3:http://127.0.0.1:9000/respaldos/repo "$(C nas-b)" restic --no-cache --no-lock "$@"; }
# 1) parar lo que use las BD antes de restaurar
docker exec "$(C zbx-server-b)" rm -f /etc/acc/zbx.env 2>/dev/null || true; docker exec "$(C glpi-b)" rm -f /etc/acc/glpi.env 2>/dev/null || true
nodo stop "${NB[@]}" ; nodo start "${NB[@]}"; sleep 4
docker exec "$(C zbx-server-b)" rm -f /etc/acc/zbx.env; docker exec "$(C glpi-b)" rm -f /etc/acc/glpi.env
SOLO_SOPORTE=1 CON_SOPORTE=1 SITE=B bash scripts/services-setup.sh >/dev/null; paso "nodos encendidos y configurados"
for i in $(seq 60); do docker exec "$(C zbx-db-b)" pg_isready -q -h 127.0.0.1 -U zabbix -d zabbix && break; sleep 2; done
for i in $(seq 60); do docker exec -e MYSQL_PWD="$GLPI_DB_ROOT_PASS" "$(C glpi-db-b)" mariadb -h127.0.0.1 -uroot -e 'select 1' >/dev/null 2>&1 && break; sleep 2; done
if [ "${1:-}" != --sin-restaurar ]; then
  # 2) Zabbix: BD del último respaldo (RPO 24 h)
  Z() { docker exec -i -e PGPASSWORD="$ZABBIX_DB_PASS" "$(C zbx-db-b)" psql -q -h 127.0.0.1 -U zabbix -v ON_ERROR_STOP="${1:-0}" -d "${2:-zabbix}"; }
  printf 'drop database if exists zabbix with (force);\ncreate database zabbix;\n' | Z 1 postgres
  rst dump --host zbx-db latest /tmp/respaldo-acc/zbx-db.sql | sed -n '/^\\connect zabbix/,$p' | sed '1d' | sed '/^\\connect /,$d' | Z >/dev/null 2>&1 || true
  N=$(echo 'select count(*) from hosts' | docker exec -i -e PGPASSWORD="$ZABBIX_DB_PASS" "$(C zbx-db-b)" psql -tA -h 127.0.0.1 -U zabbix -d zabbix 2>/dev/null || echo 0)
  [ "${N:-0}" -gt 40 ] || { echo "! la BD de Zabbix no se restauró (hosts=$N)"; exit 1; }
  # Site B: tickets a glpi-b, login por dc2, medio «Email» desactivado; equipos del Site A en pausa
  # (caído entero: se dejan fw-a1 y nas-a como testigos) y se vigilan los nodos que en B solo funcionan en DR
  Z 1 <<'SQL'
update media_type_param set value='http://10.20.20.31/apirest.php' where name='glpi_url' and value='http://10.10.20.31/apirest.php';
update media_type set status=1 where name='Email'; -- el correo a responsables (Script) sigue activo
update config set ldap_userdirectoryid=(select userdirectoryid from userdirectory where name='AD dc2');
update hosts set status=1 where hostid in (select hostid from hosts_groups join hstgrp using(groupid) where name='ACC/Site A') and host not in ('fw-a1','nas-a','Zabbix server');
update hosts set status=0 where hostid in (select hostid from hosts_groups join hstgrp using(groupid) where name='ACC/Site B');
SQL
  paso "Zabbix: base restaurada desde nas-b ($N registros de equipos)"
  # 3) GLPI: BD (RPO 4 h), adjuntos y llave de cifrado
  rst dump --host glpi-db latest /tmp/respaldo-acc/glpi-db.sql | docker exec -i -e MYSQL_PWD="$GLPI_DB_ROOT_PASS" "$(C glpi-db-b)" mariadb -h127.0.0.1 -uroot
  rst dump --host glpi latest /var/glpi | docker exec -i "$(C glpi-b)" tar -C / -xf - 2>/dev/null
  docker exec -i -e MYSQL_PWD="$GLPI_DB_ROOT_PASS" "$(C glpi-db-b)" mariadb -h127.0.0.1 -uroot -N <<'SQL'
FLUSH PRIVILEGES; USE glpi;
UPDATE glpi_apiclients SET ipv4_range_start=INET_ATON('10.20.20.0'), ipv4_range_end=INET_ATON('10.20.20.255') WHERE id=1;
UPDATE glpi_authldaps SET host='ldaps://10.20.20.10' WHERE host='ldaps://10.10.20.10';
UPDATE glpi_authldapreplicates SET host='ldaps://10.10.20.10' WHERE host='ldaps://10.20.20.10';
UPDATE glpi_configs SET value='0' WHERE context='core' AND name='notifications_mailing';
CREATE TABLE IF NOT EXISTS acc_dr (clave varchar(20) primary key, valor bigint);
REPLACE INTO acc_dr SELECT 'ticket', COALESCE(MAX(id),0) FROM glpi_tickets;
REPLACE INTO acc_dr SELECT 'seguimiento', COALESCE(MAX(id),0) FROM glpi_itilfollowups;
REPLACE INTO acc_dr SELECT 'solucion', COALESCE(MAX(id),0) FROM glpi_itilsolutions;
SQL
  docker exec "$(C glpi-b)" sed -i "s/10\.10\.20\.35/10.20.20.35/" /var/glpi/config/config_db.php
  docker exec "$(C glpi-b)" sh -c 'grep -q 10.20.20.35 /var/glpi/config/config_db.php && rm -rf /var/glpi/files/_cache/*'
  paso "GLPI: base, adjuntos y llave restaurados desde nas-b"
fi
# 4) comprobación de respaldos de Zabbix contra nas-b, y arranque
printf "RESTIC_REPOSITORY='s3:http://10.20.60.10:9000/respaldos/repo'\nRESTIC_PASSWORD='%s'\nAWS_ACCESS_KEY_ID='restic-lectura'\nAWS_SECRET_ACCESS_KEY='%s'\n" "$RESTIC_PASSWORD" "$RESTIC_RO_KEY" | docker exec -i "$(C zbx-server-b)" sh -c 'umask 077; cat > /etc/acc/restic.env; chown zabbix /etc/acc/restic.env'
printf '#!/bin/sh\nset -a; . /etc/acc/restic.env; set +a\nexec restic snapshots --no-lock --no-cache --host "$1" --latest 1 --json 2>&1\n' | docker exec -i "$(C zbx-server-b)" sh -c 'cat > /etc/acc/restic-ultimo.sh; chmod 755 /etc/acc/restic-ultimo.sh; mkdir -p /usr/lib/zabbix/externalscripts; ln -sf /etc/acc/restic-ultimo.sh /usr/lib/zabbix/externalscripts/'
SITIO=B bash scripts/avisos-setup.sh || echo "! sin correo a responsables en B"   # programa, SMTP y destinatarios (la BD de B puede venir sin ellos)
docker exec "$(C zbx-server-b)" mv /etc/acc/zbx.env.espera /etc/acc/zbx.env; docker exec "$(C glpi-b)" mv /etc/acc/glpi.env.espera /etc/acc/glpi.env
for i in $(seq 90); do
  docker exec "$(C nginx-dmz-b)" sh -c 'wget -qO- -T4 http://10.20.20.31/ 2>/dev/null | grep -qi glpi && wget -qO- -T4 http://10.20.20.33:8080/ 2>/dev/null | grep -qi zabbix && wget -qO- -T4 http://10.20.20.50/lam/ 2>/dev/null | grep -qi ldap' && L=1 && break; sleep 2; done
[ "${L:-0}" = 1 ] || { echo "! Zabbix, GLPI o LAM de B no responden: NO se cambia su DNS"; exit 1; }
paso "Zabbix, GLPI y LAM responden desde la DMZ de B"
[ -n "${SIN_DNS:-}" ] && { paso "SIN_DNS: no se mueven DNS ni WARP"; exit 0; }   # ensayo
CF_HOSTS="monitor mesa" bash scripts/dr-dns-switch.sh B | sed 's/^/    /'; bash scripts/dr-warp-switch.sh B | sed 's/^/    /'
paso "monitor, mesa y LAM (WARP) apuntan al Site B"
