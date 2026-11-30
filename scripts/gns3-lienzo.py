#!/usr/bin/env python3
"""Ordena el lienzo de GNS3 según la documentación (03-Equipos, 04-Servicios-por-servidor, ipam.md).
Íconos según el equipo del diseño (FortiGate, C9300L, Dell, Synology). Recuadros: Internet, Site A, Site B y sedes; en cada sitio, borde, firewalls, switches, puestos y los servidores
físicos (Dell R360) con sus máquinas virtuales; debajo de cada nodo, su IP. Solo mueve nodos y rehace los dibujos:
no toca enlaces, configuraciones ni el estado de los nodos (funciona con todo encendido). Amplía el tamaño
de la escena (scene_width/height) si el contenido no cabe, para poder desplazarse con zoom hasta las orillas.
BORRA TODOS LOS DIBUJOS del proyecto antes de dibujar (copia del .gns3 recomendada antes).
Credenciales de GNS3 por entorno (set -a; . ./.env). Uso: gns3-lienzo.py [--seco | --iconos | --rebloquear]"""
import glob, json, os, sys, urllib.request, urllib.error
from xml.sax.saxutils import escape

SECO = "--seco" in sys.argv
U = os.environ["GNS3_URL"] + "/v3"; T = ""
def api(m, p, b=None):
    r = urllib.request.Request(U + p, json.dumps(b).encode() if b is not None else None,
                               {"Content-Type": "application/json", **({"Authorization": "Bearer " + T} if T else {})}, method=m)
    try:
        with urllib.request.urlopen(r, timeout=60) as f: t = f.read(); return json.loads(t) if t else None
    except urllib.error.HTTPError as e: sys.exit(f"{m} {p}: {e.code} {e.read()[:300]!r}")
T = api("POST", "/access/users/authenticate", {"username": os.environ["GNS3_USER"], "password": os.environ["GNS3_PASS"]})["access_token"]
PID = next(f.split("/")[-2] for f in glob.glob(os.path.expanduser("~/GNS3/projects/*/*.gns3")) if '"name": "ACC-Lab"' in open(f).read()); P = f"/projects/{PID}"

# ---------- IP o función bajo cada nodo ----------
IP = {
 "internet-real": "NAT de GNS3\n192.168.122.0/24", "inet-core": "AS65000\n192.0.2.1 · .5 · 198.18.0.1",
 "isp1": "AS65001 · 203.0.113.1", "isp2": "AS65002 · 198.51.100.1", "isp-sedes": "AS65003 · 192.0.2.10\nCGNAT 100.64.N.1 de las 3 sedes", "atacante-ext": "198.18.0.66 (hostil)",
 "wsw-a1": "L2 · fibra ISP1", "wsw-a2": "L2 · fibra ISP2",
 "fw-a1": "MAESTRO · .2 en cada VLAN\nWAN1 203.0.113.2 · WAN2 198.51.100.2\npfsync 10.10.99.1",
 "fw-a2": "RESPALDO · .3 en cada VLAN\nWAN1 203.0.113.3 · WAN2 198.51.100.3\npfsync 10.10.99.2",
 "sw-a1": "gestión 10.10.10.11", "sw-a2": "gestión 10.10.10.12",
 "adm-pc": "10.10.40.50", "win-admin": "VLAN 40 · DHCP", "lin-soporte": "VLAN 50 · DHCP",
 "usr-pc": "VLAN 50 · DHCP", "pc-gui": "VLAN 50 · DHCP",
 "dc1": "10.10.20.10", "authelia": "10.10.20.11", "gate": "10.10.20.13", "lam": "10.10.20.50",
 "portal": "10.10.20.20", "portal-db": "10.10.20.22", "archivo": "10.10.20.21",
 "zbx-server": "10.10.20.30", "zbx-web": "10.10.20.33", "zbx-db": "10.10.20.34",
 "glpi": "10.10.20.31", "glpi-db": "10.10.20.35", "ts1": "10.10.20.40",
 "nginx-dmz": "10.10.30.10", "cloudflared-a": "10.10.30.11", "nas-a": "10.10.60.10",
 "fw-b": ".1 en cada VLAN\nWAN1 203.0.113.10 · WAN2 198.51.100.10", "sw-b1": "gestión 10.20.10.11", "adm-pc-b": "10.20.40.50",
 "dc2": "10.20.20.10", "authelia-b": "10.20.20.11 · espera", "gate-b": "10.20.20.13 · espera", "lam-b": "10.20.20.50 · espera",
 "portal-b": "10.20.20.20 · espera", "portal-db-b": "10.20.20.22 · réplica", "archivo-b": "10.20.20.21 · espera",
 "zbx-server-b": "10.20.20.30 · espera", "zbx-web-b": "10.20.20.33 · espera", "zbx-db-b": "10.20.20.34 · espera",
 "glpi-b": "10.20.20.31 · espera", "glpi-db-b": "10.20.20.35 · espera",
 "nginx-dmz-b": "10.20.30.10", "cloudflared-b": "10.20.30.11", "nas-b": "10.20.60.10", "tape": "10.20.60.20 · apagada",
}
for s, isp in ((1, "ISP1"), (2, "ISP2"), (3, "ISP1")):
    IP[f"kit-sede-0{s}"] = f"LAN 10.100.{s}.1\nWAN 100.64.{s}.2 ({isp}, CGNAT)"; IP[f"sw-sede-0{s}"] = "L2 · sin VLAN"
    for p in ("a", "b"): IP[f"pc-0{s}-{p}"] = f"DHCP 10.100.{s}.100–199"
IP.update({"puesto-01": "DHCP 10.100.1.x", "win-empleado": "DHCP 10.100.2.x", "lin-empleado": "DHCP 10.100.3.x"})

# ---------- colores ----------
C = {"inet": ("#f2f2f2", "#7f7f7f"), "a": ("#eaf2fb", "#2f6db5"), "b": ("#fdf1e4", "#c46a12"), "sede": ("#eaf6ea", "#3c8a3c"),
     "red": ("#fffbe6", "#b59a2f"), "srv": ("#ffffff", "#555555"), "vm": ("#f7f7f7", "#888888"), "pc": ("#f4eefb", "#7a4fb0"), "alm": ("#eef7f7", "#2f8a8a")}
D = []      # dibujos
POS = {}    # nodo -> (x, y)
CELDA, ICONO = 130, 60

def rect(x, y, w, h, c, z=-3, dash=False, sw=2):
    f, s = C[c]; da = ' stroke-dasharray="8, 4"' if dash else ""
    D.append({"x": x, "y": y, "z": z, "svg": f'<svg width="{w}" height="{h}"><rect width="{w}" height="{h}" fill="{f}" fill-opacity="1.0" stroke="{s}" stroke-width="{sw}"{da} /></svg>'})
def texto(x, y, s, size=10, bold=True, color="#202020", z=2):
    lin = s.split("\n"); w = int(max(map(len, lin)) * size * 0.62) + 10; h = int(len(lin) * size * 1.5) + 6
    D.append({"x": x, "y": y, "z": z, "svg": f'<svg width="{w}" height="{h}"><text font-family="TypeWriter" font-size="{size}.0" '
              f'font-weight="{"bold" if bold else "normal"}" fill="{color}" fill-opacity="1.0">{escape(s)}</text></svg>'})
def nodo(n, cx, y):
    """Reserva para el nodo una celda de ICONO px con centro en cx y parte de arriba en y (icono e IP se ajustan al tamaño real al aplicar)."""
    POS[n] = (cx, y)
def fila(nodos, x, y):
    for i, n in enumerate(nodos): nodo(n, x + CELDA * i + CELDA // 2, y)
    return CELDA * len(nodos)
def caja(x, y, titulo, nodos, c, sub=None, z=-2, ancho=None):
    """Recuadro con título y una fila de nodos. Devuelve (ancho, alto)."""
    w = ancho or max(CELDA * len(nodos) + 20, int(len(titulo) * 10 * 0.62) + 30, int(len(sub or '') * 9 * 0.62) + 30); off = (w - CELDA * len(nodos)) // 2
    h = 165 + (16 if sub else 0) + 14 * max(0, max(IP.get(n, "").count("\n") for n in nodos))
    rect(x, y, w, h, c, z=z); texto(x + 8, y + 6, titulo, size=10)
    if sub: texto(x + 8, y + 22, sub, size=9, bold=False, color="#444444")
    fila(nodos, x + off, y + 62 + (16 if sub else 0)); return w, h
def servidor(x, y, titulo, sub, vms, ancho=None):
    """Servidor físico (recuadro) con sus VM (recuadros punteados). vms = [(nombre, [nodos])]."""
    ws = [max(CELDA * len(ns) + 16, int(len(nom) * 9 * 0.62) + 20) for nom, ns in vms]
    w = ancho or max(sum(ws) + 16 * (len(vms) + 1), int(len(titulo) * 10 * 0.62) + 30, int(len(sub) * 9 * 0.62) + 30)
    h = 62 + 165; rect(x, y, w, h, "srv", z=-2); texto(x + 8, y + 6, titulo, size=10); texto(x + 8, y + 22, sub, size=9, bold=False, color="#444444")
    vx = x + 16
    for (nom, ns), vw in zip(vms, ws):
        rect(vx, y + 50, vw, 165, "vm", z=-1, dash=True, sw=1); texto(vx + 6, y + 53, nom, size=9, color="#555555")
        fila(ns, vx + (vw - CELDA * len(ns)) // 2, y + 50 + 55); vx += vw + 16
    return w, h

# =============== INTERNET ===============
rect(-700, -1290, 1700, 250, "inet"); texto(-690, -1284, "INTERNET SIMULADO · inet-core AS65000 · ISP1 AS65001 · ISP2 AS65002 · proveedores locales de las sedes AS65003 · salida real por NAT", size=11)
nodo("isp1", -480, -1150); nodo("isp-sedes", -165, -1240); nodo("internet-real", 150, -1240); nodo("inet-core", 150, -1150); nodo("atacante-ext", 480, -1150); nodo("isp2", 780, -1150)
texto(-575, -1066, "ISP1: Site A WAN1 · Site B WAN1", size=9, bold=False)
texto(685, -1066, "ISP2: Site A WAN2 · Site B WAN2", size=9, bold=False)
texto(-40, -1030, "Túneles IPsec VTI + OSPF: A↔B ×2 (ISP1 coste 10 · ISP2 coste 20) · cada sede ×3 (A-WAN1 10 · A-WAN2 20 · B 100)", size=9, color="#5a3d00")

# =============== SITE A ===============
AX, AY = -1560, -1000
texto(AX + 10, AY + 8, "SITE A — San Salvador · TIER II (N+1) · 10.10.0.0/16", size=13, color="#1d4f8f")
# columnas de los caminos de energía
cA, cB = AX + 330, AX + 600
texto(cA - 105, AY + 40, "CAMINO DE ENERGÍA A\n(UPS A · circuito A)", size=9, color="#1d4f8f")
texto(cB - 105, AY + 40, "CAMINO DE ENERGÍA B\n(UPS B · circuito B)", size=9, color="#1d4f8f")
filas = [("Borde: un switch por proveedor, a los dos firewalls", ("wsw-a1", "wsw-a2"), 0),
         ("Clúster HA · 2 × FortiGate 120G (activo-pasivo · CARP 8 VIP: .1 LAN, .4 WAN)", ("fw-a1", "fw-a2"), 2),
         ("Pila · 2 × Cisco Catalyst C9300L (24 p.) · troncal + LACP", ("sw-a1", "sw-a2"), 0)]
y = AY + 80
for tit, (n1, n2), extra in filas:
    h = 155 + 14 * extra; rect(AX + 40, y, 860, h, "red", z=-2); texto(AX + 48, y + 6, tit, size=10)
    nodo(n1, cA, y + 55); nodo(n2, cB, y + 55); y += h + 15
texto(AX + 48, y - 8, "En GNS3: firewalls = OPNsense · switches = Open vSwitch", size=9, bold=False, color="#555555")
# puestos del Site A
px = AX + 930
w1, h1 = caja(px, AY + 80, "Puestos ADMIN · VLAN 40", ["adm-pc", "win-admin"], "pc", sub="diagnóstico en sitio (los-comandos 7)")
caja(px, AY + 80 + h1 + 15, "Puestos USUARIOS · VLAN 50", ["lin-soporte", "usr-pc", "pc-gui"], "pc")
# servidores (Fase 3: 6 × Dell PowerEdge R360; reparto de VM: 04-Servicios-por-servidor)
sy = y + 25; texto(AX + 40, sy - 4, "SERVIDORES · 6 × Dell PowerEdge R360 en clúster (doble enlace: bond eth0→sw-a1, eth1→sw-a2) · VLAN 20 SERVIDORES / 30 DMZ", size=10, color="#1d4f8f")
sy += 22; G = 20
S = [("A1 · Datos (4×2 TB RAID 10)", "BD del portal (S2) · catálogo de respaldos (S6)", [("VM BD del portal", ["portal-db"])]),
     ("A2 · Datos (4×2 TB RAID 10)", "Archivo digital y su base (S3)", [("VM Archivo", ["archivo"])]),
     ("A3 · Aplicación (2×2 TB RAID 1)", "Identidad 1 (S1) · gestión de usuarios", [("VM Identidad 1", ["dc1", "authelia", "gate"]), ("VM Gestión", ["lam"])]),
     ("A4 · Aplicación (2×2 TB RAID 1)", "Portal 1 (S2) · DMZ propia (solo VLAN 30)", [("VM Portal 1", ["portal"]), ("VM DMZ · VLAN 30", ["nginx-dmz", "cloudflared-a"])]),
     ("A5 · Aplicación (2×2 TB RAID 1)", "Monitoreo (S4) · escritorios remotos", [("VM Monitoreo", ["zbx-server", "zbx-web", "zbx-db"]), ("VM Escritorios", ["ts1"])]),
     ("A6 · Aplicación (2×2 TB RAID 1)", "Mesa de servicio (S5) · reserva", [("VM Mesa de servicio", ["glpi", "glpi-db"])])]
fila1 = [S[0], S[1], S[2]]; fila2 = [S[3], S[4], S[5]]
x = AX + 40
for s in fila1: w, h = servidor(x, sy, *s); x += w + G
fin1 = x; x = AX + 40; sy2 = sy + h + G
for s in fila2: w, h = servidor(x, sy2, *s); x += w + G
fin = max(fin1, x)
ay = sy2 + h + G
caja(AX + 40, ay, "Almacenamiento · Synology RS1226RP+ · VLAN 60", ["nas-a"], "alm", sub="MinIO + Object Lock (WORM 7 días)")
texto(AX + 420, ay + 20, "VLAN 10 GESTION · 20 SERVIDORES · 30 DMZ · 40 ADMIN · 50 USUARIOS · 60 RESPALDO · 99 pfsync\n"
      "Gateway de cada VLAN: VIP CARP .1 (fw-a1 .2 · fw-a2 .3) · DNS dc1/dc2 · DHCP en los firewalls\n"
      "Reparto de VM en servidores: propuesta de 04-Servicios-por-servidor (las Fases fijan 6 servidores y 10 VM)", size=9, bold=False)
AW = max(fin, AX + 1400) - AX + 20; AH = ay + 200 - AY
rect(AX, AY, AW, AH, "a", z=-4)

# =============== SITE B ===============
BX, BY = AX + AW + 60, AY
texto(BX + 10, BY + 8, "SITE B — San Miguel · TIER I (sitio tibio / DR) · 10.20.0.0/16 · un camino de energía", size=13, color="#8a4a0c")
w, h = caja(BX + 40, BY + 80, "FortiGate 120G (sin HA) · inicia los túneles hacia A", ["fw-b"], "red")
w2, _ = caja(BX + 40 + w + 20, BY + 80, "Cisco Catalyst C9300L-24T · único switch", ["sw-b1"], "red")
caja(BX + 40 + w + w2 + 40, BY + 80, "Puesto ADMIN · VLAN 40", ["adm-pc-b"], "pc")
by = BY + 80 + h + 40
texto(BX + 40, by - 22, "SERVIDORES · 4 × Dell PowerEdge R360 · «espera» = apagado hasta que el Director declare el desastre", size=10, color="#8a4a0c")
x = BX + 40
w, h = servidor(x, by, "B1 · Datos", "Réplica de la BD del portal (cada 5 min) · tarjeta SAS de la cinta",
                [("VM BD del portal (réplica)", ["portal-db-b"]), ("HPE LTO-9 (SAS)", ["tape"])]); x += w + G
w, h = servidor(x, by, "B2 · Datos", "Archivo (se restaura desde nas-b)", [("VM Archivo", ["archivo-b"])]); x += w + G
w, h = servidor(x, by, "B3 · Aplicación", "Identidad 2 (S1) · gestión de usuarios", [("VM Identidad 2", ["dc2", "authelia-b", "gate-b"]), ("VM Gestión", ["lam-b"])]); x += w + G
fb1 = x; by2 = by + h + G
w, h = servidor(BX + 40, by2, "B4 · Aplicación", "Portal 2 (S2) · DMZ de B · Monitoreo (S4) y Mesa (S5) según la Fase 5",
                [("VM Portal 2", ["portal-b"]), ("VM DMZ · VLAN 30", ["nginx-dmz-b", "cloudflared-b"]),
                 ("VM Monitoreo", ["zbx-server-b", "zbx-web-b", "zbx-db-b"]), ("VM Mesa de servicio", ["glpi-b", "glpi-db-b"])])
fb = max(fb1, BX + 40 + w + G); by3 = by2 + h + G
caja(BX + 40, by3, "Almacenamiento · Synology RS1226RP+ · VLAN 60", ["nas-b"], "alm", sub="copia de nas-a (réplica WORM)")
texto(BX + 420, by3 + 20, "VLAN 10/20/30/40/60 en 10.20.x.0/24 · gateway fw-b .1\nEncendidos en normal: fw-b, sw-b1, dc2, portal-db-b,\nnginx-dmz-b, cloudflared-b, nas-b, adm-pc-b", size=9, bold=False)
BW = fb - BX + 20; BH = AH
rect(BX, BY, BW, BH, "b", z=-4)

# =============== SEDES ===============
SY = AY + AH + 60; SX = AX; SW = BX + BW - AX
texto(SX + 10, SY + 8, "SEDES DISTRITALES (spokes) · kit replicable detrás de CGNAT · 3 túneles salientes · sede↔sede bloqueado (hub-and-spoke) · 139 en el diseño, 3 simuladas", size=12, color="#2b6b2b")
puesto = {1: "puesto-01", 2: "win-empleado", 3: "lin-empleado"}
x = SX + 40; cw = (SW - 80 - 2 * 30) // 3
for s in (1, 2, 3):
    caja(x, SY + 50, f"Sede {s} · 10.100.{s}.0/24 · FortiGate 40F + switch de sede", [f"kit-sede-0{s}", f"sw-sede-0{s}", f"pc-0{s}-a", f"pc-0{s}-b", puesto[s]], "sede", z=-2, ancho=cw,
         sub="kit: strongSwan, FRR, dnsmasq, nftables (en GNS3: contenedor)")
    x += cw + 30
rect(SX, SY, SW, 270, "sede", z=-4)

# =============== íconos (equipo del diseño: 03-Equipos) ===============
# FortiGate: símbolo de la biblioteca de appliances de GNS3 (~/GNS3/symbols); el resto, símbolos propios de GNS3.
def simbolo(n):
    if n.startswith(("fw-", "kit-sede-")): return "fortigate_bybaro.svg"                      # FortiGate 120G / 40F
    if n in ("sw-a1", "sw-a2", "sw-b1"): return ":/symbols/classic/multilayer_switch.svg"      # Cisco C9300L
    if n.startswith(("wsw-", "sw-sede-")): return ":/symbols/classic/ethernet_switch.svg"
    if n in ("isp1", "isp2", "isp-sedes", "inet-core"): return ":/symbols/classic/router.svg"
    if n == "internet-real": return ":/symbols/classic/cloud.svg"
    if n == "atacante-ext": return ":/symbols/affinity/square/red/scull.svg"
    if n.startswith("nas-"): return ":/symbols/affinity/square/blue/nas.svg"                   # Synology RS1226RP+
    if n == "tape": return ":/symbols/affinity/square/blue/storage.svg"                        # HPE LTO-9
    if n.startswith(("adm-pc", "usr-pc", "pc-", "win-", "lin-", "puesto-")): return ":/symbols/classic/computer.svg"
    return ":/symbols/classic/server.svg"                                                     # servicios en los Dell R360

# =============== aplicar ===============
N = {n["name"]: n for n in api("GET", P + "/nodes")}
faltan = sorted(set(N) - set(POS)); sobran = sorted(set(POS) - set(N))
print(f"nodos: {len(N)} · colocados: {len(POS)} · sin colocar: {faltan or '-'} · inexistentes: {sobran or '-'} · recuadros y títulos: {len(D)} (+ IP)")
if SECO: sys.exit(0)
if "--iconos" in sys.argv:   # solo íconos: cada nodo conserva su centro y los dibujos no se tocan (sirve con el lienzo bloqueado)
    for nm, nd in N.items():
        if nd.get("symbol") == simbolo(nm): continue
        cx, cy = nd["x"] + (nd.get("width") or ICONO) // 2, nd["y"] + (nd.get("height") or ICONO) // 2
        r = api("PUT", f"{P}/nodes/{nd['node_id']}", {"symbol": simbolo(nm)}); w, h = r.get("width") or ICONO, r.get("height") or ICONO
        lab = dict(r["label"]); lab.update(x=w // 2 - int(len(nm) * 10 * 0.62 / 2) - 2, y=-20 - max(0, ICONO - h) // 2, rotation=0)
        api("PUT", f"{P}/nodes/{nd['node_id']}", {"x": cx - w // 2, "y": cy - h // 2, "label": lab}); print(f"  {nm}: {simbolo(nm)}")
    sys.exit(print("íconos aplicados"))
ANT = api("GET", P + "/drawings")
BLOQ = any(d.get("locked") for d in ANT) or any(x.get("locked") for x in N.values())
if BLOQ and "--rebloquear" not in sys.argv: sys.exit("hay elementos bloqueados: usa --rebloquear (desbloquea, redibuja y vuelve a bloquear) o --iconos")
# Si el lienzo se movió entero en GNS3, se conserva el desplazamiento (se mide con el recuadro de Internet)
ref = [d for d in ANT if 'width="1700" height="250"' in d["svg"]]
DX, DY = (ref[0]["x"] + 700, ref[0]["y"] + 1290) if ref else (0, 0)
for d in ANT:
    if d.get("locked"): api("PUT", f"{P}/drawings/{d['drawing_id']}", {"locked": False})
    api("DELETE", f"{P}/drawings/{d['drawing_id']}")
for n, (cx, y) in POS.items():
    if n not in N: continue
    nid = N[n]["node_id"]; r = api("PUT", f"{P}/nodes/{nid}", {"symbol": simbolo(n), "locked": False})
    w, h = r.get("width") or ICONO, r.get("height") or ICONO; yi = y + max(0, ICONO - h) // 2
    lab = dict(r["label"]); lab.update(x=w // 2 - int(len(n) * 10 * 0.62 / 2) - 2, y=-20 - (yi - y), rotation=0)
    api("PUT", f"{P}/nodes/{nid}", {"x": cx - w // 2 + DX, "y": yi + DY, "label": lab, "locked": BLOQ})
    ip = IP.get(n, ""); lin = ip.split("\n")
    if ip: texto(cx - int(max(map(len, lin)) * 9 * 0.62 / 2) - 5, yi + h + 4, ip, size=9, bold=False, color="#333333")
for d in D: api("POST", P + "/drawings", {**d, "x": d["x"] + DX, "y": d["y"] + DY, "rotation": 0, "locked": BLOQ})
# Tamaño del lienzo (scene): GNS3 lo centra en (0, 0) y no deja desplazarse fuera; se amplía para que quepa todo con margen
import re as _re
caj = [(d["x"] + DX, d["y"] + DY, *map(int, _re.search(r'width="(\d+)" height="(\d+)"', d["svg"]).groups())) for d in D]
caj += [(x["x"], x["y"], x.get("width") or ICONO, x.get("height") or ICONO) for x in api("GET", P + "/nodes")]
ax = max(max(abs(x), abs(x + w)) for x, y, w, h in caj); ay = max(max(abs(y), abs(y + h)) for x, y, w, h in caj)
pr = api("GET", P); ew, eh = max(pr.get("scene_width") or 0, 2 * ax + 400), max(pr.get("scene_height") or 0, 2 * ay + 400)
if (ew, eh) != (pr.get("scene_width"), pr.get("scene_height")): api("PUT", P, {"scene_width": ew, "scene_height": eh})
print(f"lienzo aplicado (desplazamiento {DX}, {DY}{'; vuelto a bloquear' if BLOQ else ''}; escena {ew} x {eh}, contenido hasta ±{ax} x ±{ay})")
