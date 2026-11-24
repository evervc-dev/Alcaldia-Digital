#!/bin/bash
# WARP (VPN del personal) hacia el sitio indicado: rutas privadas por el túnel de ese sitio, lam.evervc.dev -> su nginx-dmz
# y regla de acceso (LAM en A o B; ts1 solo existe en A). Uso: dr-warp-switch.sh A|B
set -euo pipefail; cd "$(dirname "$0")/.."; set -a; . ./.env; set +a
export S=${1:?uso: dr-warp-switch.sh A|B}
python3 - <<'PY'
import json, os, urllib.request, sys
S = os.environ["S"]; assert S in "AB"; tid = os.environ[f"CF_TUNNEL_ID_{S}"]; ip = "10.10.30.10" if S == "A" else "10.20.30.10"
B = f"https://api.cloudflare.com/client/v4/accounts/{os.environ['CF_ACCOUNT_ID']}"
def c(m, p, b=None):
    r = urllib.request.Request(f"{B}/{p}", json.dumps(b).encode() if b else None, {"Authorization": "Bearer " + os.environ["CF_API_TOKEN"], "Content-Type": "application/json"}, method=m)
    return json.load(urllib.request.urlopen(r, timeout=30))["result"]
for r in c("GET", "teamnet/routes?is_deleted=false"):
    if r["network"] in ("10.10.0.0/16", "10.20.0.0/16") and r["tunnel_id"] != tid: c("PATCH", f"teamnet/routes/{r['id']}", {"tunnel_id": tid})
print(f"rutas WARP -> túnel Site {S}")
for r in c("GET", "gateway/rules"):
    n = r["name"]; d = {k: r[k] for k in ("name", "action", "filters", "enabled", "precedence", "traffic", "identity") if r.get(k) not in (None, "")}
    if n.startswith("ACC DNS lam"): d["rule_settings"] = {"override_ips": [ip]}
    elif n.startswith("ACC permitir"): d["traffic"] = f"(net.dst.ip == {ip} and net.dst.port == 443) or (net.dst.ip == 10.10.20.40 and net.dst.port == 3389)"
    else: continue
    c("PUT", f"gateway/rules/{r['id']}", d); print(f"{n} -> {ip}")
PY
