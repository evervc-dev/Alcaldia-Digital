#!/bin/bash
# El token del túnel vive en /etc/acc/tunnel.token (volumen persistente; se escribe desde .env, nunca en git)
# T2 (F10): al conmutar de WAN el FW borra los estados NAT y las conexiones TCP del túnel quedan "zombis"
# (cloudflared se cree conectado, Cloudflare responde 530). Linux tardaría ~15 min en darlas por muertas:
# se acorta para que cloudflared reconecte por la nueva WAN en segundos.
# Además QUIC (no HTTP/2): con HTTP/2 el keepalive TCP lo fija Go (15 s + 9x15 s = 150 s de corte medido en T2);
# QUIC detecta la pérdida en pocos segundos y reconecta por la WAN que quede.
sysctl -qw net.ipv4.tcp_retries2=5 net.ipv4.tcp_keepalive_time=15 net.ipv4.tcp_keepalive_intvl=5 net.ipv4.tcp_keepalive_probes=3 2>/dev/null
if [ -s /etc/acc/tunnel.token ]; then
  # Redes que cortan UDP 7844 (p. ej. la de la universidad, 24/11/2026): QUIC conecta y muere a los segundos.
  # Vigía: si el túnel suma ~40 s netos sin conexiones (/ready), se reinicia con el otro protocolo. Cada arranque empieza por QUIC.
  echo quic > /tmp/protocolo
  ( while true; do cloudflared tunnel --no-autoupdate --metrics 127.0.0.1:20241 --protocol "$(cat /tmp/protocolo)" run --token "$(cat /etc/acc/tunnel.token)" >> /var/log/cloudflared.log 2>&1; sleep 2; done ) &
  ( n=0; sleep 15; while true; do sleep 5
      if curl -sf -m 3 -o /dev/null http://127.0.0.1:20241/ready; then [ $n -gt 0 ] && n=$((n-1)); elif curl -sf -m 4 -o /dev/null https://1.1.1.1/cdn-cgi/trace; then n=$((n+1)); fi   # sin Internet no se cambia: no es culpa del protocolo
      if [ $n -ge 8 ]; then n=0
        if [ "$(cat /tmp/protocolo)" = quic ]; then echo http2 > /tmp/protocolo; else echo quic > /tmp/protocolo; fi
        echo "$(date -u +%FT%TZ) ACC túnel sin conexiones: se cambia a $(cat /tmp/protocolo)" >> /var/log/cloudflared.log
        pkill -9 -x cloudflared; sleep 15; fi; done ) &
  echo "[acc] cloudflared iniciado"
else
  echo "[acc] falta /etc/acc/tunnel.token"
fi
exec /bin/bash -l
