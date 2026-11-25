#!/bin/bash
# GLPI: gestión de problemas, errores conocidos (KEDB), cambios (RFC) y contactos (Fase 4 §3.2-3.3, Fase 5 §5).
# Idempotente y NO pisa nada: lo que ya existe (por nombre) se deja igual, para que el equipo edite en la web.
# Sin datos personales: los contactos son puestos; correos y teléfonos se escriben en GLPI, nunca en git.
# Uso: glpi-itil-setup.sh            carga lo que falte        glpi-itil-setup.sh --pareto   informe mensual de Pareto (80 %)
set -euo pipefail; cd "$(dirname "$0")/.."; set -a; . ./.env; set +a
PID=$(grep -l '"name": "ACC-Lab"' ~/GNS3/projects/*/*.gns3 | head -1 | xargs dirname | xargs basename); C() { echo "GNS3.$1.$PID"; }
if [ "${1:-}" = --pareto ]; then
  docker exec -i -e MYSQL_PWD="$GLPI_DB_ROOT_PASS" "$(C glpi-db)" mariadb -uroot --table glpi <<'SQL'
WITH g AS (SELECT CASE WHEN t.name LIKE '[Zabbix] %' THEN SUBSTRING_INDEX(SUBSTRING(t.name,10),':',1) ELSE COALESCE(c.name,'(sin categoría)') END AS origen, COUNT(*) n
           FROM glpi_tickets t LEFT JOIN glpi_itilcategories c ON c.id=t.itilcategories_id
           WHERE t.is_deleted=0 AND t.date >= NOW() - INTERVAL 30 DAY GROUP BY origen),
     a AS (SELECT origen, n, ROUND(100*SUM(n) OVER (ORDER BY n DESC, origen)/SUM(n) OVER (),1) acumulado, ROUND(100*(SUM(n) OVER (ORDER BY n DESC, origen)-n)/SUM(n) OVER (),1) previo FROM g)
SELECT origen, n AS tickets, acumulado AS 'acumulado %' FROM a WHERE previo < 80 ORDER BY n DESC, origen;
SQL
  exit 0
fi
docker exec -i -e GLPI_ADMIN_PASS "$(C portal)" python3 - <<'PY'
import base64, json, os, urllib.error, urllib.request
U = "http://10.10.20.31/apirest.php"; TOK = None
def call(m, p, b=None, auth=None):
    h = {"Content-Type": "application/json", **({"Authorization": auth} if auth else {"Session-Token": TOK})}
    try:
        with urllib.request.urlopen(urllib.request.Request(U + p, json.dumps(b).encode() if b is not None else None, h, method=m), timeout=60) as f:
            t = f.read(); return json.loads(t) if t else None
    except urllib.error.HTTPError as e:
        raise SystemExit(f"API {m} {p}: {e.code} {e.read()[:300]!r}")
TOK = call("GET", "/initSession", auth="Basic " + base64.b64encode(b"glpi:" + os.environ["GLPI_ADMIN_PASS"].encode()).decode())["session_token"]
nuevos = {}; cache = {}
def lista(t): 
    if t not in cache: cache[t] = {str(i.get("name")): i["id"] for i in call("GET", f"/{t}?range=0-4999") or []}
    return cache[t]
def alta(t, nombre, **d):
    """Devuelve (id, creado)."""
    if nombre in lista(t): return lista(t)[nombre], False
    i = call("POST", f"/{t}", {"input": {"name": nombre, "entities_id": 0, "is_recursive": 1, **d}})["id"]
    cache[t][nombre] = i; nuevos[t] = nuevos.get(t, 0) + 1; return i, True
html = lambda s: "".join(f"<p>{x.strip()}</p>" for x in s.strip().split("\n") if x.strip())
CATS = lista("ITILCategory"); INFRA = CATS.get("Infraestructura (alerta de Zabbix)", 0)
TK = [(t["id"], t["name"]) for t in call("GET", "/Ticket?range=0-4999&order=ASC") or [] if t["name"].startswith("[Zabbix]")]

# ---------- Base de conocimiento ----------
KC = {n: alta("KnowbaseItemCategory", n)[0] for n in ("KEDB · Errores conocidos", "Procedimientos", "Continuidad", "Preguntas frecuentes")}
def articulo(cat, nombre, texto, faq=0):
    i, nuevo = alta("KnowbaseItem", nombre, answer=html(texto), is_faq=faq)
    if nuevo:
        call("POST", "/KnowbaseItem_KnowbaseItemCategory", {"input": {"knowbaseitems_id": i, "knowbaseitemcategories_id": KC[cat]}})
        call("POST", "/Entity_KnowbaseItem", {"input": {"knowbaseitems_id": i, "entities_id": 0, "is_recursive": 1}})
    return i

# ---------- Problemas y errores conocidos ----------
# estado: 1 nuevo, 4 en espera, 7 aceptado, 8 en observación; con «solucion» queda resuelto (5)
def problema(nombre, prio, sintoma, causa, impacto, temporal, estado=1, solucion=None, tickets=None, cat=INFRA):
    i, nuevo = alta("Problem", nombre, content=html(sintoma), symptomcontent=html(sintoma), causecontent=html(causa), impactcontent=html(impacto),
                    urgency=prio, impact=prio, priority=prio, itilcategories_id=cat)
    if nuevo:
        for tid in [t for t, n in TK if tickets and tickets(n)]:
            call("POST", "/Problem_Ticket", {"input": {"problems_id": i, "tickets_id": tid}})
        if solucion: call("POST", "/ITILSolution", {"input": {"itemtype": "Problem", "items_id": i, "content": html(solucion)}})
        else: call("PUT", f"/Problem/{i}", {"input": {"status": estado}})
    if temporal:
        k = articulo("KEDB · Errores conocidos", "EC: " + nombre, f"<b>Síntoma.</b> {sintoma}\n<b>Causa raíz.</b> {causa}\n<b>Solución temporal.</b> {temporal}\n<b>Solución definitiva.</b> {solucion or 'Pendiente: ver el problema.'}")
        if nuevo: call("POST", "/KnowbaseItem_Item", {"input": {"knowbaseitems_id": k, "itemtype": "Problem", "items_id": i}})
    return i
P = {}
P["tunel"] = problema("Portal inaccesible desde Internet cuando la red bloquea UDP 7844", 5,
    "El portal no responde desde Internet (error 1033) aunque los servidores estén bien.",
    "¿Por qué no responde? El túnel no tiene conexiones. ¿Por qué? QUIC no llega a Cloudflare. ¿Por qué? Hay redes que bloquean UDP 7844. ¿Por qué afectaba? El túnel solo intentaba QUIC. Los tickets enlazados no se revisaron uno por uno: algunos vienen de ensayos y apagados.",
    "Ciudadanía y funcionarios sin acceso (S2, S3 y login).", "Cambiar de red o reiniciar el nodo cloudflared del sitio activo.", estado=8,
    tickets=lambda n: n.startswith(("[Zabbix] internet-evervc:", "[Zabbix] cloudflared-a:")))
P["504"] = problema("Portal con error 504 después de un simulacro de DR", 5,
    "Error 504 en el portal con el Site A sano.", "Se activó el Site B y no se hizo el retorno: el dominio seguía apuntando a B. Nada avisaba de que el DR seguía activo.",
    "Portal inaccesible desde Internet.", "bash scripts/dr-retorno-a.sh", solucion="lab-check avisa si el DR sigue activo y una segunda activación conserva los datos de B (commits 66d736b y anteriores).", cat=CATS.get("S2 Portal de trámites", 0))
P["ret"] = problema("El retorno del DR podía borrar trámites creados en el Site A", 5,
    "Al volver a A faltaba un trámite creado allí después de la última réplica.", "El retorno sustituía la base completa de A por la de B.",
    "Pérdida de datos del ciudadano (RPO de S2).", None, solucion="dr-activar-b.sh guarda una foto y dr-retorno-a.sh lleva solo lo creado o cambiado en B. Probado el 24/11 (commit 66d736b).", cat=CATS.get("S2 Portal de trámites", 0))
P["win"] = problema("Los puestos Windows no arrancan (0xc00000bb)", 3, "Windows entra en reparación automática al arrancar.",
    "La virtualización anidada (VMX) que veía el puesto hacía fallar el arranque de Windows.", "Puestos Windows sin uso.", "Arrancar el nodo con -cpu host,-vmx.", solucion="Plantilla corregida (commit 0d33d5e).", cat=0)
P["frio"] = problema("Decenas de alertas al encender o apagar la infraestructura", 3,
    "Al arrancar aparecen a la vez alertas de túneles, sedes, Site B y servicios, que se resuelven solas en minutos.",
    "Los equipos arrancan en paralelo y el monitoreo está listo antes que los túneles y OSPF. Incluye también ensayos de falla: los tickets enlazados no se revisaron uno por uno.",
    "Cerca del 95 % de los tickets son alertas del monitoreo: ocultan las fallas reales.", "Esperar 6 min y ejecutar lab-check.sh. El correo a responsables calla los primeros 10 min.", estado=7,
    tickets=lambda n: n.startswith(("[Zabbix] kit-sede-", "[Zabbix] tunel-ab-", "[Zabbix] sw-b1:", "[Zabbix] fw-b:", "[Zabbix] nas-b:", "[Zabbix] dc2:", "[Zabbix] nginx-dmz-b:", "[Zabbix] cloudflared-b:", "[Zabbix] mailpit:", "[Zabbix] isp1-gw-a:", "[Zabbix] isp2-gw-a:")))
P["rep"] = problema("Réplica del portal detenida o atrasada en el Site B", 4, "Alerta de portal-db-b: PostgreSQL caído o réplica con más de 1 h.",
    "Por confirmar en cada ticket. Causa conocida: la réplica se detiene durante un DR y en los arranques; se recupera al reiniciar el nodo.",
    "El RPO de 1 h de S2 no se cumple mientras dure.", "Reiniciar portal-db-b: al arrancar fuerza una réplica.", estado=8, tickets=lambda n: n.startswith("[Zabbix] portal-db-b:"))
P["nuc"] = problema("Núcleo del Site A con 47 de 48 puertos en uso", 3, "Aviso permanente P4 de capacidad del núcleo (umbral: 38).",
    "El laboratorio conecta cada servidor con dos enlaces (uno por switch).", "No se pueden agregar más equipos en A.", "Dejar libre un puerto por switch y no agregar equipos en A.", estado=4)
P["p1"] = problema("P1 aislados: confirmar si fueron ensayos", 4,
    "Tickets P1 de portal, identidad (dc1), LAM, firewalls, switch de A y sala.", "Pendiente. Varios coinciden con pruebas provocadas (lam, proveedores de fw-a1 y sala, 22 a 24/11); falta confirmar cada uno.",
    "La Fase 4 pide un problema por cada P1.", None, estado=1,
    tickets=lambda n: n.startswith(("[Zabbix] portal:", "[Zabbix] dc1:", "[Zabbix] lam:", "[Zabbix] sala-", "[Zabbix] sw-a1:")) or (n.startswith("[Zabbix] fw-a1:") and "IDS" not in n))

# ---------- Cambios (RFC) ----------
# estado: 9 evaluación, 10 aprobación, 8 en revisión, 6 cerrado
POST = "Registro posterior: el cambio se hizo durante la construcción del laboratorio, sin sesión formal del CAB. La evidencia es el commit."
def cambio(nombre, tipo, fecha, commit, motivo, plan, prueba, estado=6, prio=3, problemas=()):
    i, nuevo = alta("Change", nombre, content=html(f"<b>Tipo:</b> {tipo}\n<b>Motivo:</b> {motivo}\n" + (f"<b>Commit:</b> {commit}\n{POST}" if commit else "Pendiente de decisión del CAB.")),
        impactcontent=html(motivo), rolloutplancontent=html(plan), backoutplancontent=html("Volver al commit anterior (git revert), reaplicar el mismo guion y comprobar con lab-check.sh." if commit else "Por definir en el CAB."),
        checklistcontent=html(prueba), urgency=prio, impact=prio, priority=prio, itilcategories_id=0, **({"date": fecha + " 12:00:00"} if fecha else {}))
    if nuevo:
        call("PUT", f"/Change/{i}", {"input": {"status": estado}})
        for p in problemas: call("POST", "/Change_Problem", {"input": {"changes_id": i, "problems_id": P[p]}})
F = "docs/pruebas/F13-site-b-capacidad-correos.md"
cambio("RFC: cerrar la suplantación por la cabecera Remote-User", "Emergencia", "2026-11-23", "f433095", "Vulnerabilidad: un equipo interno podía presentarse como otro usuario.", "Portal y archivo solo aceptan la cabecera desde nginx-dmz.", "Petición directa rechazada.", prio=4)
cambio("RFC: roles del personal y accesos de emergencia con caducidad", "Normal", "2026-11-23", "5955024", "Separar administración, TI, soporte y empleados.", "ad-setup.sh y gate.", "docs/ROLES-Y-ACCESOS.md")
cambio("RFC: retirar sw-b2 del Site B", "Normal", "2026-11-23", "d4fbf77", "El Site B es Tier I: un solo switch.", "Quitar el nodo y ajustar Zabbix y los documentos.", "lab-check.sh")
cambio("RFC: túnel con HTTP/2 automático y Windows sin VMX", "Normal", "2026-11-24", "0d33d5e", "Redes que bloquean UDP y puestos Windows que no arrancaban.", "Nueva imagen de cloudflared y plantilla de Windows.", "Windows arranca. FALTA probar el túnel en una red que bloquee UDP.", estado=8, prio=4, problemas=("tunel", "win"))
cambio("RFC: Zabbix, GLPI y LAM en espera en el Site B y retorno sin pérdidas", "Normal", "2026-11-24", "66d736b", "RTO de S4 y S5 (Fase 5) y pérdida de trámites al volver.", "dr-servicios-b.sh y dr-retorno-a.sh.", F, prio=4, problemas=("504", "ret"))
cambio("RFC: switches de sede con 16 puertos", "Normal", "2026-11-24", "2fd9972", "Puertos para equipos nuevos en las sedes.", "gns3-switch-puertos.py, una sede y después el resto.", F)
cambio("RFC: alertas de capacidad y correo a responsables", "Normal", "2026-11-24", "8d9bb04", "Fase 4 T. 13 y avisos P1 y P2.", "zbx-setup.sh, capacidad.py y avisos-setup.sh.", F, problemas=("nuc",))
cambio("RFC: portal con ciclo completo de trámites", "Normal", "2026-11-24", "6ad85fd", "No se podía resolver un trámite.", "Nueva imagen del portal (A y B).", F + ". FALTA la prueba con login real.", estado=8)
cambio("RFC: ampliar o liberar puertos del núcleo del Site A", "Normal", None, None, "47 de 48 puertos en uso.", "Propuesta: mover equipos de ensayo o agregar un switch de acceso.", "Aviso de capacidad cerrado en Zabbix.", estado=9, problemas=("nuc",))
cambio("RFC: rotación de cinta y copia de identidad cada 15 min", "Normal", None, None, "Diferencia con las Fases 2 y 5.", "Por diseñar.", "Restauración de prueba.", estado=9)

# ---------- Procedimientos, continuidad y preguntas frecuentes ----------
articulo("Procedimientos", "Cómo abrir un problema", "Se abre uno por cada P1 y, cada mes, para el 80 % de Pareto (bash scripts/glpi-itil-setup.sh --pareto).\n1. Asistencia → Problemas → Agregar. 2. Enlazar los tickets. 3. Análisis: 5 porqués o Ishikawa. 4. Escribir el error conocido en la KEDB. 5. Pedir el cambio (RFC). 6. Cerrar con la lección aprendida.")
articulo("Procedimientos", "Cómo pedir un cambio (RFC)", "1. Asistencia → Cambios → Agregar: tipo, motivo e impacto. 2. Plan de implantación, plan de reversa y lista de comprobación. 3. Validación del CAB. 4. Ventana: sábado de 2:00 a 5:00 si afecta a S1-S3. 5. Prueba posterior. 6. Revisión y cierre.\nEstándar: preaprobado. Normal: CAB semanal. Emergencia: director y jefe del área; se documenta después.")
articulo("Procedimientos", "Restablecer el segundo factor de una persona", "1. Confirmar la identidad de quien lo pide. 2. Administrador: authelia storage user totp delete en el nodo authelia (Documentación, nota 08). 3. La persona vuelve a registrarse en auth.evervc.dev. 4. Pedir el código una sola vez: cada petición anula la anterior.")
articulo("Procedimientos", "Activar el Site B y volver al Site A", "Activar: bash scripts/dr-activar-b.sh (portal, archivo, login, Zabbix, GLPI y LAM; 74 s medidos).\nVolver: bash scripts/dr-retorno-a.sh. Comprobar con bash scripts/lab-check.sh.\nNo activar B dos veces sin haber vuelto a A.")
articulo("Continuidad", "Árbol de llamadas del DRP", "Director → Jefe de Continuidad y Respaldos → jefes de Infraestructura, Servicios, Soporte y Oficial de Seguridad → cada jefe llama a su personal.\nSi alguien no responde en 15 min, se llama al siguiente de su área.\nSuplencias: el Jefe de Continuidad suple al director en la declaración; un ingeniero suple a cada jefe técnico.\nTeléfonos: Gestión → Contactos. La lista se guarda también impresa en los dos sitios (Fase 5 §5).")
articulo("Continuidad", "Escalamiento de la mesa", "Nivel 1: mesa de servicio. Nivel 2: ingenieros y administradores (guardia fuera de horario, solo P1). Nivel 3: fabricante o proveedor (Gestión → Proveedores).")
articulo("Preguntas frecuentes", "¿Por qué no puedo entrar fuera de horario?", "El acceso de funcionarios y soporte es de lunes a viernes, de 07:00 a 19:00. Si es urgente, pida un acceso de emergencia a la mesa.", 1)
articulo("Preguntas frecuentes", "¿Cómo consulto mi trámite?", "En portal.evervc.dev escriba su folio en «Consultar». Verá el estado, quién lo atiende y los comentarios.", 1)
articulo("Preguntas frecuentes", "¿Cómo registro mi código de acceso (MFA)?", "Entre en auth.evervc.dev, confirme con el código que llega a su correo y escanee el QR con su aplicación. Pida el código una sola vez.", 1)

# ---------- Contactos (puestos, sin datos personales) y proveedores ----------
TI = alta("ContactType", "Continuidad (árbol de llamadas)")[0]
for n, (puesto, llama, rol) in enumerate((
    ("Director del centro de datos", "Jefe de Continuidad y Respaldos", "Autoridad del plan: declara el desastre"),
    ("Jefe de Continuidad y Respaldos", "Jefes de área y Oficial de Seguridad", "Coordinador del DRP; suple al director"),
    ("Jefe de Infraestructura y Redes", "2 ingenieros", "Energía, red, firewalls y servidores del Site B"),
    ("Jefe de Servicios y Aplicaciones", "2 administradores", "Identidad, portal y archivo"),
    ("Jefe de Soporte y Monitoreo", "Mesa de servicio", "Avisos a los enlaces municipales"),
    ("Oficial de Seguridad y Riesgos", "Analista de seguridad", "Aislamiento y evidencia"),
    ("Coordinador de Calidad", "—", "Registra tiempos, RTO y RPO reales"),
    ("Técnico regional de oriente", "—", "Acceso físico al Site B"),
    ("Guardia de la semana (nivel 2)", "Jefe del área", "Solo P1 fuera de horario")), 1):
    alta("Contact", puesto, contacttypes_id=TI, comment=f"Orden {n}. {rol}. Llama a: {llama}. Si no responde en 15 min, el siguiente de su área. Escribir aquí nombre, teléfono y correo (nunca en git).")
for n, c in (("Proveedor de enlace 1", "Enlaces WAN1"), ("Proveedor de enlace 2", "Enlaces WAN2"), ("Dell", "Servidores y cinta"), ("Fortinet", "Firewalls"), ("Cisco", "Switches"), ("APC", "UPS"), ("Synology", "NAS, 3 años de garantía")):
    alta("Supplier", n, is_active=1, comment=f"Nivel 3. {c}. Escribir el contrato y el teléfono de soporte.")
call("GET", "/killSession")
print("creado:", nuevos or "nada (ya estaba todo)")
PY
