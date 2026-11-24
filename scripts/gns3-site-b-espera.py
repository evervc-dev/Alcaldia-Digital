#!/usr/bin/env python3
"""Site B: sw-b1 con 24 puertos (C9300L-24T) y nodos en espera de monitoreo, mesa y LAM (Fase 5, Tabla 1). Idempotente.
Cambiar los adaptadores de un nodo Docker lo recrea sin sus enlaces (AGENTS.md 13): se detiene, se quitan y se rehacen.
El Site B queda sin red ~1 min la primera vez. Credenciales de GNS3 por entorno (set -a; . ./.env).
Uso: gns3-site-b-espera.py"""
import glob, json, os, sys, time, urllib.request, urllib.error
U = os.environ["GNS3_URL"] + "/v3"; T = ""
def api(m, p, b=None, tol=False):
    r = urllib.request.Request(U + p, json.dumps(b).encode() if b is not None else None,
                               {"Content-Type": "application/json", **({"Authorization": "Bearer " + T} if T else {})}, method=m)
    try:
        with urllib.request.urlopen(r, timeout=120) as f: t = f.read(); return json.loads(t) if t else None
    except urllib.error.HTTPError as e:
        if tol: return None
        sys.exit(f"{m} {p}: {e.code} {e.read()[:300]!r}")
T = api("POST", "/access/users/authenticate", {"username": os.environ["GNS3_USER"], "password": os.environ["GNS3_PASS"]})["access_token"]
PID = next(f.split("/")[-2] for f in glob.glob(os.path.expanduser("~/GNS3/projects/*/*.gns3")) if '"name": "ACC-Lab"' in open(f).read()); P = f"/projects/{PID}"
nodos = lambda: {n["name"]: n for n in api("GET", P + "/nodes")}
def enlazar(a, aa, b, ba):
    n = nodos(); x = [{"node_id": n[a]["node_id"], "adapter_number": aa, "port_number": 0}, {"node_id": n[b]["node_id"], "adapter_number": ba, "port_number": 0}]
    api("POST", P + "/links", {"nodes": x}); print(f"  enlace {a} {aa} - {b} {ba}")
N = nodos(); sw = N["sw-b1"]; sid = sw["node_id"]
if sw["properties"]["adapters"] < 24:
    ant = []; nom = {n["node_id"]: n["name"] for n in N.values()}
    for l in api("GET", P + "/links"):
        e = l["nodes"]; yo = [x for x in e if x["node_id"] == sid]
        if yo: o = next(x for x in e if x["node_id"] != sid); ant.append((l["link_id"], nom[o["node_id"]], o["adapter_number"], yo[0]["adapter_number"]))
    json.dump(ant, open(os.path.expanduser("~/.local/state/acc/sw-b1-enlaces.json"), "w")); print(f"sw-b1: {len(ant)} enlaces anotados")
    api("POST", f"{P}/nodes/{sid}/stop", {}); time.sleep(3)
    for l, *_ in ant: api("DELETE", f"{P}/links/{l}", tol=True)
    api("PUT", f"{P}/nodes/{sid}", {"properties": {"adapters": 24}}); time.sleep(3)
    ids = {l["link_id"] for l in api("GET", P + "/links")}; print("enlaces sin borrar:", [x for x in ant if x[0] in ids])
    for _, o, oa, ya in ant: enlazar(o, oa, "sw-b1", ya)
    api("POST", f"{P}/nodes/{sid}/start", {}); print("sw-b1: 24 puertos")
PLANT = {t["name"]: t["template_id"] for t in api("GET", "/templates")}
REF = {"zbx-db-b": ("zbx-db", 14, 1030, -35), "zbx-server-b": ("zbx-server", 15, 1030, 50), "zbx-web-b": ("zbx-web", 16, 1030, 135),
       "glpi-db-b": ("glpi-db", 17, 1030, 220), "glpi-b": ("glpi", 18, 1030, 305), "lam-b": ("lam", 19, 1030, 390)}
TPL = {t["template_id"]: t for t in api("GET", "/templates")}
for n, (a, pto, x, y) in REF.items():
    if n in nodos(): continue
    img = N[a]["properties"]["image"]; tid = next(i for i, t in TPL.items() if t.get("image") == img)
    d = api("POST", f"{P}/templates/{tid}", {"x": x, "y": y}); time.sleep(1)
    d = next(v for v in nodos().values() if (v["x"], v["y"]) == (x, y)); 
    api("PUT", f"{P}/nodes/{d['node_id']}", {"name": n}); enlazar(n, 0, "sw-b1", pto); print(n, img)
