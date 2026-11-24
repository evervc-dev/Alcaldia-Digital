#!/bin/sh
# Zabbix (tipo de medio Script): correo a los responsables, AGRUPADO por destinatario: espera ESPERA s y manda juntos los avisos.
# Si no hay Internet los guarda y reintenta cada minuto hasta 2 h. Credenciales: /etc/acc/smtp.env (nunca en git).
# Uso (Zabbix): acc-correo.sh <destino> <asunto> <mensaje>      Registro: /tmp/acc-correo.log
umask 077
A=$1; D=/tmp/acc-correo/$(printf %s "$A" | md5sum | cut -c1-16); mkdir -p "$D"
case $A in *[!A-Za-z0-9._@+-]*|"") exit 1 ;; esac   # solo direcciones simples
# al encender el laboratorio todo «falla» unos minutos: en el Site A no se avisa hasta SILENCIO s después de arrancar (en B, DR, sí)
if ! ip -4 addr 2>/dev/null | grep -q '10\.20\.20\.30'; then
  [ $(( $(date +%s) - $(stat -c %Y /proc/1) )) -lt "${SILENCIO:-600}" ] && { echo "$(date -Is) omitido (arranque): $2" >> /tmp/acc-correo.log; exit 0; }
fi
F=$(mktemp "$D/av.XXXXXX"); { printf '%s' "$2" | tr '\r\n' '  '; echo; printf '%s\n' "$3"; } | sed "s/\(ICMP Ping\|Linux\): Unavailable by ICMP ping/no responde en la red/" > "$F.t" && mv "$F.t" "$F.ok"; rm -f "$F"
mkdir "$D/cerrojo" 2>/dev/null || { [ -n "$(find "$D/cerrojo" -maxdepth 0 -mmin +130 2>/dev/null)" ] && rmdir "$D/cerrojo"; mkdir "$D/cerrojo" 2>/dev/null || exit 0; }
(
  trap 'rmdir "$D/cerrojo" 2>/dev/null' EXIT
  . /etc/acc/smtp.env; sleep "${ESPERA:-45}"; n=0
  while ls "$D"/*.ok >/dev/null 2>&1 && [ $n -lt 120 ]; do
    L=$(ls -tr "$D"/*.ok); C=$(echo "$L" | wc -l)
    S=$(head -1 "$(echo "$L" | head -1)"); [ "$C" = 1 ] || S="$C avisos del monitoreo: $S"
    M="$D/correo"
    { printf 'From: Monitoreo Alcaldia Digital <%s>\r\nTo: <%s>\r\nSubject: =?UTF-8?B?%s?=\r\nDate: %s\r\nMIME-Version: 1.0\r\nContent-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: 8bit\r\n\r\n' "$SMTP_USER" "$A" "$(printf %s "$S" | base64 | tr -d '\n')" "$(date -R)"
      [ "$C" = 1 ] || { echo "Se agrupan $C avisos:"; for f in $L; do echo " - $(head -1 "$f")"; done; echo; }
      for f in $L; do [ "$C" = 1 ] || { echo "=================================================="; head -1 "$f"; echo; }; sed 1d "$f"; echo; done
      echo "Panel: https://monitor.evervc.dev   Mesa: https://mesa.evervc.dev"; } > "$M"
    printf 'user = "%s:%s"\n' "$SMTP_USER" "$SMTP_PASS" > "$D/cfg"
    if curl -sS --connect-timeout 20 -m 60 --ssl-reqd -K "$D/cfg" --mail-from "$SMTP_USER" --mail-rcpt "$A" -T "$M" "smtp://${SMTP_HOST:-smtp.gmail.com}:${SMTP_PORT:-587}" 2> "$D/err"; then
      echo "$(date -Is) enviado ($C avisos) a ${D##*/}" >> /tmp/acc-correo.log; rm -f $L "$M" "$D/cfg"; sleep "${ESPERA:-45}"   # lo que llegue mientras tanto va junto en el siguiente
    else n=$((n+1)); echo "$(date -Is) reintento $n ${D##*/}: $(tail -1 "$D/err" | cut -c1-120)" >> /tmp/acc-correo.log; rm -f "$D/cfg"; sleep 60; fi
  done
) >/dev/null 2>&1 </dev/null &
exit 0
