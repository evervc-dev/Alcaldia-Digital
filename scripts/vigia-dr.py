#!/usr/bin/env python3
"""Vigía del DR (Fase 5, P-A): detecta la pérdida del Site A y pide por correo la DECLARACIÓN del Director.
No activa nada por su cuenta: el desastre lo declara una persona con scripts/dr-declarar.sh.

Dos testigos independientes, los dos durante VIGIA_MIN minutos (defecto 3):
  1) desde el Site B (adm-pc-b): no responde nada del Site A por los túneles (dc1, nginx-dmz, VIP de gestión)
  2) desde Internet (API de Cloudflare): el túnel del Site A sin conexiones, con el del Site B sano
Solo se arma cuando ha visto el Site A sano (al encender el laboratorio todo «falla» unos minutos).
Si el DR ya está activo, avisa una vez cuando el Site A vuelve (el retorno es manual: dr-retorno-a.sh).
Destinatarios (P1): rol-admin, rol-ti y rol-soporte del AD, leídos en dc2. SOLO_ADMIN=1: solo administradores.
Uso: vigia-dr.py bucle | estado | correo <asunto> (texto por la entrada estándar)        (servicio systemd --user acc-vigia-dr, tareas-instalar.sh)
"""
import glob, json, os, smtplib, subprocess, sys, time, urllib.request
from email.message import EmailMessage
from email.utils import formatdate

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ENV = {}
for l in open(os.path.join(REPO, ".env")):
    if "=" in l and not l.lstrip().startswith("#"):
        k, v = l.rstrip("\n").split("=", 1); ENV[k.strip()] = v.strip().strip("'\"")
PID = next(os.path.basename(os.path.dirname(f)) for f in glob.glob(os.path.expanduser("~/GNS3/projects/*/*.gns3")) if '"name": "ACC-Lab"' in open(f).read())
EST = os.path.expanduser("~/.local/state/acc-vigia-dr.json"); LOG = os.path.expanduser("~/.local/state/acc-vigia-dr.log")
MIN = float(os.environ.get("VIGIA_MIN", "3")); RECORDAR = 30 * 60
SITIO_A = ("10.10.20.10", "10.10.30.10", "10.10.10.1")

def log(m):
    os.makedirs(os.path.dirname(LOG), exist_ok=True)
    with open(LOG, "a") as f: f.write(time.strftime("%F %T ") + m + "\n")
def dx(nodo, *cmd, t=15):
    try: return subprocess.run(["docker", "exec", f"GNS3.{nodo}.{PID}", *cmd], capture_output=True, text=True, timeout=t)
    except Exception: return None
def corre(nodo):
    try: return subprocess.run(["docker", "inspect", "-f", "{{.State.Running}}", f"GNS3.{nodo}.{PID}"], capture_output=True, text=True, timeout=10).stdout.strip() == "true"
    except Exception: return False

def a_desde_b():
    """True: alguien del Site A responde desde B. False: nadie. None: no se puede medir (adm-pc-b apagado)."""
    if not corre("adm-pc-b"): return None
    for ip in SITIO_A:
        r = dx("adm-pc-b", "ping", "-c", "2", "-W", "2", ip)
        if r and r.returncode == 0: return True
    return False
def tunel(s):
    """Estado del túnel de Cloudflare del sitio s (healthy, degraded, down, inactive) o None si no hay Internet/API."""
    try:
        q = urllib.request.Request(f"https://api.cloudflare.com/client/v4/accounts/{ENV['CF_ACCOUNT_ID']}/cfd_tunnel/{ENV['CF_TUNNEL_ID_' + s]}",
                                   headers={"Authorization": "Bearer " + ENV["CF_API_TOKEN"]})
        r = json.load(urllib.request.urlopen(q, timeout=15))["result"]
        return "down" if not r.get("connections") else r.get("status")
    except Exception: return None
def dr_activo():
    r = dx("portal-db-b", "test", "-e", "/etc/acc/DR-ACTIVO"); return bool(r and r.returncode == 0)

def destinatarios():
    grupos = ("rol-admin",) if os.environ.get("SOLO_ADMIN") else ("rol-admin", "rol-ti", "rol-soporte")
    out = set()
    for g in grupos:
        r = dx("dc2", "samba-tool", "group", "listmembers", g)
        for u in (r.stdout.split() if r and r.returncode == 0 else []):
            s = dx("dc2", "samba-tool", "user", "show", u, "--attributes=mail")
            for l in (s.stdout.splitlines() if s else []):
                if l.startswith("mail: ") and not l.endswith("@alcaldia.lab"): out.add(l[6:].strip())
    return sorted(out)
def correo(asunto, texto):
    a = destinatarios()
    if not a: log("sin destinatarios (dc2 no responde): correo NO enviado: " + asunto); return False
    m = EmailMessage(); m["From"] = f"Vigía del DR - Alcaldía Digital <{ENV['SMTP_USER']}>"; m["To"] = ", ".join(a)
    m["Subject"] = asunto; m["Date"] = formatdate(localtime=True); m.set_content(texto + "\n\nPanel: https://monitor.evervc.dev   Mesa: https://mesa.evervc.dev\n")
    for i in range(3):
        try:
            with smtplib.SMTP(ENV.get("SMTP_HOST", "smtp.gmail.com"), int(ENV.get("SMTP_PORT", "587")), timeout=30) as s:
                s.starttls(); s.login(ENV["SMTP_USER"], ENV["SMTP_PASS"]); s.send_message(m)
            log(f"correo enviado a {len(a)} destinatario(s): {asunto}"); return True
        except Exception as e: log(f"correo: intento {i + 1} falló: {type(e).__name__}"); time.sleep(20)
    return False

def leer():
    try: return json.load(open(EST))
    except Exception: return {}
def guardar(e):
    os.makedirs(os.path.dirname(EST), exist_ok=True); json.dump(e, open(EST, "w"))

def medir():
    return {"a_desde_b": a_desde_b(), "tunel_a": tunel("A"), "tunel_b": tunel("B"), "dr": dr_activo()}
def caido(m):   # los dos testigos de acuerdo y el Site B sano (si B también cayó, no hay a dónde ir)
    return m["a_desde_b"] is False and m["tunel_a"] in ("down", "inactive") and m["tunel_b"] == "healthy"
def sano(m):
    return m["a_desde_b"] is True and m["tunel_a"] == "healthy"

def paso(e):
    m = medir(); ahora = time.time(); hora = lambda t: time.strftime("%H:%M:%S", time.localtime(t))
    if m["dr"]:
        if sano(m) and not e.get("aviso_vuelta"):
            correo("[INFO · DR] El Site A responde de nuevo: el retorno es manual",
                   f"Desde {hora(ahora)} el Site A responde por los túneles y su conexión con Cloudflare está sana.\n"
                   "El Site B sigue atendiendo. Cuando el Director apruebe el retorno (Fase 5), en el equipo anfitrión:\n\n"
                   "    bash scripts/dr-retorno-a.sh\n\nSolo vuelve a A lo creado o cambiado en B.")
            e["aviso_vuelta"] = True
        e.pop("desde", None); e.pop("avisado", None); return e, m
    e.pop("aviso_vuelta", None)
    if sano(m):
        if not e.get("armado"): log("Site A sano: vigía armado")
        if e.get("avisado"):
            correo("[RESUELTO] El Site A responde de nuevo: no hace falta declarar el desastre",
                   f"Desde {hora(ahora)} el Site A responde otra vez. No se activó el Site B.")
        e.update(armado=True); e.pop("desde", None); e.pop("avisado", None); return e, m
    if not (e.get("armado") and caido(m)):
        e.pop("desde", None); return e, m
    e.setdefault("desde", ahora); mins = (ahora - e["desde"]) / 60
    if mins >= MIN and ahora - e.get("avisado", 0) >= RECORDAR:
        rep = " (RECORDATORIO)" if e.get("avisado") else ""
        correo(f"[P1 · DESASTRE] Site A caído hace {mins:.0f} min: se requiere la declaración del Director{rep}",
               f"El vigía del DR detecta la pérdida del Site A desde las {hora(e['desde'])}.\n\n"
               f"Evidencia (se repite cada 30 s):\n"
               f"  - Desde el Site B no responde nada del Site A por los túneles ({', '.join(SITIO_A)}).\n"
               f"  - Cloudflare: túnel del Site A «{m['tunel_a']}»; túnel del Site B «{m['tunel_b']}».\n\n"
               "NO se ha activado nada. Según la Fase 5, el Director declara el desastre.\n"
               "Para declararlo y activar el Site B (portal, archivo, login, Zabbix, GLPI y LAM; unos 75 s), en el equipo anfitrión:\n\n"
               "    cd ~/Documents/acc-project/Alcaldia-Digital && bash scripts/dr-declarar.sh\n\n"
               "Si el Site A vuelve antes, llegará un correo «RESUELTO». Recordatorio cada 30 min mientras siga caído.")
        e["avisado"] = ahora
    return e, m

if __name__ == "__main__":
    modo = sys.argv[1] if len(sys.argv) > 1 else "estado"
    if modo == "estado":
        e, m = leer(), medir()
        print(f"Site A desde B: {m['a_desde_b']} · túnel A: {m['tunel_a']} · túnel B: {m['tunel_b']} · DR activo: {m['dr']}")
        print(f"armado: {e.get('armado', False)} · caído desde: {time.strftime('%T', time.localtime(e['desde'])) if e.get('desde') else '-'} · avisado: {bool(e.get('avisado'))} · espera: {MIN:g} min")
        sys.exit(0)
    if modo == "correo": sys.exit(0 if correo(sys.argv[2], sys.stdin.read()) else 1)
    if modo != "bucle": print(__doc__); sys.exit(1)
    e = leer(); e.pop("armado", None); log(f"vigía iniciado (espera {MIN:g} min{', solo administradores' if os.environ.get('SOLO_ADMIN') else ''})")
    while True:
        try: e, _ = paso(e); guardar(e)
        except Exception as x: log(f"error: {type(x).__name__}: {x}")
        time.sleep(30)
