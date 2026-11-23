#!/bin/bash
# OU=Equipos (sede-01..03, soporte, administracion) y GPO «ACC Control de acceso» (horario y lugar en Windows). Copia sysvol a dc2 (Samba no lo replica). Idempotente.
# Asignar un equipo: gpo-setup.sh asignar <EQUIPO> <sede-01|sede-02|sede-03|soporte|administracion>
set -euo pipefail; cd "$(dirname "$0")/.."; PID=$(grep -l '"name": "ACC-Lab"' ~/GNS3/projects/*/*.gns3 | head -1 | xargs dirname | xargs basename); D1="GNS3.dc1.$PID"; D2="GNS3.dc2.$PID"; B=DC=ad,DC=alcaldia,DC=lab
if [ "${1:-}" = asignar ]; then [[ ${2:-} =~ ^[A-Za-z0-9-]{1,15}$ && ${3:-} =~ ^(sede-0[1-9]|soporte|administracion)$ ]] || { echo "uso: asignar <EQUIPO> <unidad>"; exit 1; }; docker exec "$D1" samba-tool computer move "$2" "OU=$3,OU=Equipos,$B"; exit; fi
for o in OU=Equipos OU=sede-01,OU=Equipos OU=sede-02,OU=Equipos OU=sede-03,OU=Equipos OU=soporte,OU=Equipos OU=administracion,OU=Equipos; do docker exec "$D1" sh -c "samba-tool ou list --full-dn | grep -qix '$o,$B' || samba-tool ou create '$o,$B' >/dev/null"; done
tar -C config/gpo -cf - acc-acceso.ps1 instalar.ps1 | docker exec -i "$D1" sh -c 'rm -rf /tmp/gpo; mkdir /tmp/gpo; tar -C /tmp/gpo -xf -'
docker exec -i "$D1" python3 - <<'PY'
import os,uuid,shutil,ldb
from samba.samdb import SamDB
from samba.auth import system_session
from samba.param import LoadParm
lp=LoadParm(); lp.load_default(); db=SamDB(url="/var/lib/samba/private/sam.ldb",session_info=system_session(),lp=lp); B=str(db.domain_dn()); N="ACC Control de acceso"
pol="CN=Policies,CN=System,"+B; r=db.search(pol,scope=ldb.SCOPE_ONELEVEL,expression=f"(displayName={N})",attrs=["cn","versionNumber"])
g=str(r[0]["cn"]) if r else "{"+str(uuid.uuid4()).upper()+"}"; ver=(int(str(r[0]["versionNumber"])) if r else 0)+1; dn=f"CN={g},{pol}"
if not r:
    db.add({"dn":dn,"objectClass":"groupPolicyContainer","displayName":N,"gPCFileSysPath":f"\\\\ad.alcaldia.lab\\sysvol\\ad.alcaldia.lab\\Policies\\{g}","gPCFunctionalityVersion":"2","flags":"0","versionNumber":"0"})
    for c in("Machine","User"): db.add({"dn":f"CN={c},{dn}","objectClass":"container"})
m=ldb.Message(ldb.Dn(db,dn)); m["a"]=ldb.MessageElement("[{42B5FAAE-6536-11D2-AE5A-0000F87571E3}{40B6664F-4972-11D1-A7CA-0000F87571E3}]",ldb.FLAG_MOD_REPLACE,"gPCMachineExtensionNames"); m["b"]=ldb.MessageElement(str(ver),ldb.FLAG_MOD_REPLACE,"versionNumber"); db.modify(m)
p=f"/var/lib/samba/sysvol/ad.alcaldia.lab/Policies/{g}"; s=p+"/MACHINE/Scripts/Startup"; os.makedirs(s,exist_ok=True); os.makedirs(p+"/USER",exist_ok=True)
for f in("acc-acceso.ps1","instalar.ps1"): open(f"{s}/{f}","w",encoding="utf-8-sig",newline="\r\n").write(open(f"/tmp/gpo/{f}",encoding="utf-8").read())
open(p+"/MACHINE/Scripts/psscripts.ini","wb").write("﻿\r\n[Startup]\r\n0CmdLine=instalar.ps1\r\n0Parameters=\r\n".encode("utf-16-le"))
open(p+"/MACHINE/Scripts/scripts.ini","wb").write("﻿\r\n".encode("utf-16-le")); open(p+"/GPT.INI","w",newline="").write(f"[General]\r\nVersion={ver}\r\ndisplayName={N}\r\n")
ou="OU=Equipos,"+B; l=f"[LDAP://{dn.lower()};0]"; cur=db.search(ou,scope=ldb.SCOPE_BASE,attrs=["gPLink"])[0].get("gPLink"); cur=str(cur) if cur else ""
if g.lower() not in cur.lower(): m=ldb.Message(ldb.Dn(db,ou)); m["l"]=ldb.MessageElement(cur+l,ldb.FLAG_MOD_REPLACE,"gPLink"); db.modify(m)
print("GPO",g,"versión",ver)
PY
docker exec "$D1" sh -c 'samba-tool ntacl sysvolreset >/dev/null 2>&1; samba-tool ntacl sysvolcheck >/dev/null 2>&1 && echo "dc1: permisos de sysvol correctos" || echo "dc1: revisar sysvolcheck"'
docker exec "$D1" tar -C /var/lib/samba/sysvol -cf - ad.alcaldia.lab | docker exec -i "$D2" tar -C /var/lib/samba/sysvol -xf -; docker exec "$D2" sh -c 'samba-tool ntacl sysvolreset >/dev/null 2>&1; samba-tool ntacl sysvolcheck >/dev/null 2>&1 && echo "dc2: copia y permisos correctos" || echo "dc2: revisar sysvolcheck"'
