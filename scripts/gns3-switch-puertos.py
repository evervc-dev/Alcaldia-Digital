#!/usr/bin/env python3
"""Amplía los puertos de un switch Open vSwitch de GNS3 conservando sus cables (AGENTS.md 13: cambiar adaptadores recrea el nodo
sin enlaces). Los equipos conectados quedan sin red unos segundos. Después: deploy-config.sh ACC-Lab <switch>.
Uso: set -a; . ./.env; set +a; gns3-switch-puertos.py <switch> <puertos>"""
import glob, json, os, sys, time, urllib.request, urllib.error
SW, N = sys.argv[1], int(sys.argv[2]); U = os.environ["GNS3_URL"] + "/v3"; T = ""
def api(m, p, b=None, tol=False):
    r = urllib.request.Request(U + p, json.dumps(b).encode() if b is not None else None, {"Content-Type": "application/json", **({"Authorization": "Bearer " + T} if T else {})}, method=m)
    try:
        with urllib.request.urlopen(r, timeout=120) as f: t = f.read(); return json.loads(t) if t else None
    except urllib.error.HTTPError as e:
        if tol: return None
        sys.exit(f"{m} {p}: {e.code} {e.read()[:300]!r}")
T = api("POST", "/access/users/authenticate", {"username": os.environ["GNS3_USER"], "password": os.environ["GNS3_PASS"]})["access_token"]
P = "/projects/" + next(f.split("/")[-2] for f in glob.glob(os.path.expanduser("~/GNS3/projects/*/*.gns3")) if '"name": "ACC-Lab"' in open(f).read())
nodos = {n["node_id"]: n for n in api("GET", P + "/nodes")}; sw = next(n for n in nodos.values() if n["name"] == SW); sid = sw["node_id"]
if sw["properties"]["adapters"] >= N: sys.exit(f"{SW} ya tiene {sw['properties']['adapters']} puertos")
ant = []
for l in api("GET", P + "/links"):
    yo = [x for x in l["nodes"] if x["node_id"] == sid]
    if yo: o = next(x for x in l["nodes"] if x["node_id"] != sid); ant.append((l["link_id"], o["node_id"], o["adapter_number"], yo[0]["adapter_number"]))
json.dump(ant, open(os.path.expanduser(f"~/.local/state/acc/{SW}-enlaces.json"), "w"))
api("POST", f"{P}/nodes/{sid}/stop", {}); time.sleep(3)
for l, *_ in ant: api("DELETE", f"{P}/links/{l}", tol=True)
api("PUT", f"{P}/nodes/{sid}", {"properties": {"adapters": N}}); time.sleep(3)
for _, o, oa, ya in ant:
    api("POST", P + "/links", {"nodes": [{"node_id": o, "adapter_number": oa, "port_number": 0}, {"node_id": sid, "adapter_number": ya, "port_number": 0}]}); print(f"  {nodos[o]['name']} - {SW} eth{ya}")
api("POST", f"{P}/nodes/{sid}/start", {}); print(f"{SW}: {N} puertos")
