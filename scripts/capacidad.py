#!/usr/bin/env python3
"""Capacidad de los servidores y del núcleo (Fase 1 R01; Fase 4, Tabla 13) -> Zabbix cada minuto (trapper, zabbix_sender).
En el diseño lo leerían el agente y SNMP; aquí se lee de Docker, que es quien aloja cada servidor.
  acc.cpu / acc.mem   % de la capacidad nominal del servidor (VCPU y MB de NOMINAL)
  nucleo.puertos      puertos en uso de sw-a1 + sw-a2 (48)
  ad.replica          1 = réplica dc1 <-> dc2 correcta (cada 5 min)
Uso: capacidad.py bucle | ahora      (servicio systemd --user acc-capacidad, tareas-instalar.sh)"""
import json, pathlib, re, subprocess, sys, time
NOMINAL = {"*": (2, 1024), "nas-a": (2, 2048), "nas-b": (2, 2048)}      # (vCPU, MB): valores de la simulación
SIN = re.compile(r"^(sw-|wsw-|pc-|adm-pc|usr-pc|kit-|isp|inet-|atacante|puesto|tape)")
def sh(*a, t=40):
    try: return subprocess.run(a, capture_output=True, text=True, timeout=t).stdout
    except Exception: return ""
def pid():
    for f in pathlib.Path.home().glob("GNS3/projects/*/*.gns3"):
        if '"name": "ACC-Lab"' in f.read_text(errors="ignore"): return f.parent.name
def mb(x):
    m = re.match(r"([\d.]+)([KMG]?)iB", x); return float(m[1]) * {"": 1 / 1048576, "K": 1 / 1024, "M": 1, "G": 1024}[m[2]] if m else 0
def una(vuelta):
    p = pid(); L = []; vivos = set()
    for l in sh("docker", "stats", "--no-stream", "--format", "{{.Name}} {{.CPUPerc}} {{.MemUsage}}").splitlines():
        m = re.match(rf"GNS3\.(.+)\.{p} ([\d.]+)% (\S+) /", l)
        if not m: continue
        n = m[1]; vivos.add(n)
        if SIN.match(n): continue
        c, r = NOMINAL.get(n, NOMINAL["*"]); L += [f"{n} acc.cpu {float(m[2]) / c:.1f}", f"{n} acc.mem {100 * mb(m[3]) / r:.1f}"]
    pu = 0
    for s in ("sw-a1", "sw-a2"):
        o = sh("docker", "exec", f"GNS3.{s}.{p}", "ovs-vsctl", "--format=json", "--columns=name,tag,interfaces", "list", "port")
        try: pu += sum((len(i[1]) if i[0] == "set" else 1) for n, t, i in json.loads(o)["data"] if (n.startswith("eth") or n == "isl") and t != 999)
        except Exception: pu = -99
    if pu > 0: L.append(f"sw-a1 nucleo.puertos {pu}")
    if vuelta % 5 == 0 and {"dc1", "dc2"} <= vivos: L.append("dc2 ad.replica %d" % ("ALL GOOD" in sh("docker", "exec", f"GNS3.dc2.{p}", "samba-tool", "drs", "showrepl", "--summary")))
    for z in ("zbx-server", "zbx-server-b"):
        if z in vivos: subprocess.run(["docker", "exec", "-i", f"GNS3.{z}.{p}", "zabbix_sender", "-z", "127.0.0.1", "-i", "-"], input="\n".join(L) + "\n", text=True, capture_output=True, timeout=30)
    return L
if sys.argv[1:] == ["ahora"]: print("\n".join(una(0)))
elif sys.argv[1:] == ["bucle"]:
    v = 0
    while True:
        try: una(v)
        except Exception as e: print("capacidad:", e, file=sys.stderr)
        v += 1; time.sleep(60 - time.time() % 60)
else: print(__doc__)
