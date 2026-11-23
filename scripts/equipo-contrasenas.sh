#!/bin/bash
# Aplica al AD las contraseñas de las tablas de un archivo PRIVADO (| usuario | rol | contraseña |). No las muestra. Comprueba cada una con un inicio de sesión.
# Uso: equipo-contrasenas.sh <archivo.md>
set -euo pipefail; F=$(realpath "${1:?archivo}"); cd "$(dirname "$0")/.."; chmod 600 "$F"
PID=$(grep -l '"name": "ACC-Lab"' ~/GNS3/projects/*/*.gns3 | head -1 | xargs dirname | xargs basename)
F="$F" PID="$PID" python3 - <<'PY'
import os,re,subprocess,json
P=os.environ["PID"]; filas=[]
for l in open(os.environ["F"]):
    m=re.match(r"^\|\s*`([a-z0-9._-]+)`\s*\|[^|]*\|\s*`(.+)`\s*\|\s*$",l)
    if m: filas.append((m.group(1),m.group(2).replace("\\|","|")))
def login(u,p):
    r=subprocess.run(["docker","exec","-i",f"GNS3.gate.{P}","python3","-c","import sys,json,ssl,ldap3;u,p=json.load(sys.stdin)\ntry: ldap3.Connection(ldap3.Server('ldaps://10.10.20.10',tls=ldap3.Tls(validate=ssl.CERT_NONE)),u+'@ad.alcaldia.lab',p,auto_bind=True);print('ok')\nexcept Exception as e: print(type(e).__name__)"],input=json.dumps([u,p]),capture_output=True,text=True); return r.stdout.strip()=="ok"
for u,p in filas:
    # El AD acepta 60 min la contraseña ANTERIOR: no se puede saber con un login si la vigente es esta. Se fija siempre, y antes una temporal
    # aleatoria para que la antigua deje de valer en el acto.
    import secrets
    subprocess.run(["docker","exec","-e","NP",f"GNS3.dc1.{P}","sh","-c",f'samba-tool user setpassword "{u}" --newpassword="$NP"'],env={**os.environ,"NP":"Tmp-"+secrets.token_urlsafe(24)+"-9z"},capture_output=True)
    r=subprocess.run(["docker","exec","-e","NP",f"GNS3.dc1.{P}","sh","-c",f'samba-tool user setpassword "{u}" --newpassword="$NP" && samba-tool user unlock "{u}"'],env={**os.environ,"NP":p},capture_output=True,text=True)
    print(f"  {u}:","cambiada y comprobada" if login(u,p) else "NO SE PUDO: "+(r.stderr.strip().splitlines() or [""])[-1].replace(p,"***")[:120])
PY
