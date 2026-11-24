"""Portal de trámites - Alcaldía Digital (simulación académica). Ciudadano: catálogo, solicitud, consulta y reporte de fallas.
Funcionarios (/funcionarios, tras Authelia + gate): bandeja y flujo Recibido -> En proceso -> Resuelto | Rechazado."""
import hmac, os, html, secrets, datetime, json, base64, threading, time, uuid, urllib.request, urllib.parse
import psycopg
from fastapi import FastAPI, Form, Request
from fastapi.responses import HTMLResponse, RedirectResponse
from fastapi.staticfiles import StaticFiles

DB = os.environ.get("DATABASE_URL", "postgresql://portal@10.10.20.22/portal")
SITE = os.environ.get("PORTAL_SITE", "Site A")
TRAMITES = ["Constancia de residencia", "Solvencia municipal", "Permiso de construcción",
            "Partida de nacimiento", "Licencia de funcionamiento"]
SEDES = ["Sede 1", "Sede 2", "Sede 3"]
FALLAS = ["El portal no carga o da error", "No puedo enviar una solicitud", "No encuentro mi folio",
          "Información incorrecta en un trámite", "Otro problema"]
# Mesa de servicio (Fase 4 §2.2): cada reporte ciudadano abre un ticket P4 en GLPI (API interna, cuenta de servicio 'portal')
GLPI_URL = os.environ.get("GLPI_URL", "")            # p. ej. http://10.10.20.31/apirest.php (vacío: solo se guarda)
GLPI_USER, GLPI_PASS = os.environ.get("GLPI_PORTAL_USER", "portal"), os.environ.get("GLPI_PORTAL_PASS", "")
GLPI_CATEGORIA = os.environ.get("GLPI_CATEGORIA", "Portal ciudadano: reporte de falla")
app = FastAPI(title="Portal de trámites", docs_url=None, redoc_url=None, openapi_url=None)
app.mount("/static", StaticFiles(directory=os.path.join(os.path.dirname(os.path.abspath(__file__)), "static")), name="static")
TZ = datetime.timezone(datetime.timedelta(hours=-6))
fecha = lambda d: d.astimezone(TZ).strftime("%d/%m/%Y %H:%M")
E = lambda x: html.escape(str(x if x is not None else ""))

_ready = False
def db():
    """Conexión a la BD; crea el esquema en la primera conexión correcta (la BD puede arrancar después que el portal)."""
    global _ready
    c = psycopg.connect(DB, connect_timeout=5, autocommit=True)
    if not _ready:
        c.execute("""CREATE TABLE IF NOT EXISTS tramites(folio text PRIMARY KEY, creado timestamptz DEFAULT now(),
            nombre text, documento text, tramite text, sede text, estado text DEFAULT 'Recibido', atendido_por text)""")
        c.execute("""CREATE TABLE IF NOT EXISTS reportes(folio text PRIMARY KEY, creado timestamptz DEFAULT now(),
            nombre text, contacto text, sede text, tipo text, detalle text, ticket int, estado text DEFAULT 'Pendiente de registro')""")
        for col in ("comentario text", "atendido_nombre text", "actualizado timestamptz"):
            c.execute("ALTER TABLE tramites ADD COLUMN IF NOT EXISTS " + col)
        c.execute("""CREATE TABLE IF NOT EXISTS tramites_historial(id text PRIMARY KEY, folio text NOT NULL, cuando timestamptz DEFAULT now(),
            estado text, por text, nombre text, comentario text)""")
        _ready = True
    return c

NAV = (("/", "Inicio"), ("/consulta", "Consultar folio"), ("/reportar", "Reportar una falla"), ("/funcionarios", "Funcionarios"))
def page(title, body, activa="", portada="", status=200, ancho=""):
    nav = "".join(f'<a href="{u}"{" class=on aria-current=page" if u == activa else ""}>{t}</a>' for u, t in NAV)
    return HTMLResponse(f"""<!doctype html><html lang="es"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>{E(title)} · Alcaldía Digital</title><link rel="icon" href="/static/favicon.ico"><link rel="stylesheet" href="/static/acc.css?v=3"></head><body>
<div class="aviso-sup">Proyecto académico (simulación). No es un sitio oficial del Gobierno: no ingrese datos personales reales.</div>
<header class="cab"><div class="ancho"><a class="marca" href="/"><img src="/static/emblema.svg" alt=""><div><b>ALCALDÍA DIGITAL</b><span>Trámites municipales en línea</span></div></a><nav aria-label="Principal">{nav}</nav></div></header>
{portada}<main><div class="ancho {ancho}">{body}</div></main>
<footer><div class="ancho"><span>Centro de Datos Gubernamental «Alcaldía Digital»</span><span>Servido desde: <b>{SITE}</b></span><a href="/consulta">Consultar folio</a><a href="/reportar">Reportar una falla</a></div></footer></body></html>""", status_code=status)

@app.exception_handler(psycopg.Error)
def sin_bd(request: Request, exc):
    return page("Servicio no disponible", '<div class="tar estrecho"><h1>Estamos con un problema</h1><p>El servicio no está disponible en este momento. Inténtelo de nuevo en unos minutos; su información no se ha perdido.</p><a class="bt" href="/">Volver al inicio</a></div>', status=503)

PROXY_SECRET = os.environ.get("PROXY_SECRET", "")
def usuario(request):
    """Usuario autenticado por Authelia. Solo se cree a nginx-dmz, que envía X-Acc-Proxy; sin secreto configurado, a nadie."""
    if not PROXY_SECRET or not hmac.compare_digest(request.headers.get("X-Acc-Proxy", "").encode(), PROXY_SECRET.encode()):
        return ""
    return request.headers.get("Remote-User", "")

INFO = {'Constancia de residencia': ('Acredita dónde vive usted.', 'M4 11 12 4l8 7M6 10v10h12V10M10 20v-6h4v6'), 'Solvencia municipal': ('Comprueba que no tiene pagos pendientes.', 'M7 3h10v18l-5-3-5 3zM10 9l2 2 3-4'), 'Permiso de construcción': ('Para construir, ampliar o remodelar.', 'M3 21h18M6 21V8l6-4 6 4v13M9 21v-6h6v6M9 11h6'), 'Partida de nacimiento': ('Copia del registro de nacimiento.', 'M6 3h9l4 4v14H6zM15 3v4h4M9 13h6M9 17h4'), 'Licencia de funcionamiento': ('Para abrir o renovar un negocio.', 'M4 9l1-5h14l1 5M4 9v11h16V9M4 9a3 3 0 0 0 5 1 3 3 0 0 0 6 0 3 3 0 0 0 5-1M10 20v-5h4v5')}
CLASE = {"Recibido": "", "En proceso": "p", "Resuelto": "r", "Rechazado": "x"}
chip = lambda e: f'<span class="est {CLASE.get(e, "")}">{E(e)}</span>'
def opciones(xs, sel=""): return "".join(f"<option{' selected' if x == sel else ''}>{E(x)}</option>" for x in xs)

@app.get("/", response_class=HTMLResponse)
def inicio():
    cat = "".join(f'<li><a href="/solicitar?tramite={urllib.parse.quote(t)}"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="{INFO[t][1]}"/></svg><b>{E(t)}</b><small>{E(INFO[t][0])}</small></a></li>' for t in TRAMITES)
    portada = """<section class="portada"><img class="fondo" src="/static/emblema-claro.svg" alt=""><div class="ancho"><h1>Su alcaldía, sin filas</h1>
<p>Solicite un trámite, reciba un folio y siga su avance desde cualquier lugar, a cualquier hora.</p>
<form action="/consulta" class="linea" style="max-width:560px"><input name="folio" required aria-label="Número de folio" placeholder="¿Ya tiene folio? 20261124-7B1B05"><button class="bt">Consultar</button></form></div></section>"""
    return page("Inicio", f'<h2>¿Qué trámite necesita?</h2><ul class="reja">{cat}</ul>', "/", portada)

@app.get("/solicitar", response_class=HTMLResponse)
def form_solicitar(tramite: str = ""):
    return page("Solicitar un trámite", f"""<h1>Solicitar un trámite</h1><form class="tar" method="post" action="/solicitar">
<label>Trámite<select name="tramite">{opciones(TRAMITES, tramite)}</select></label>
<label>Nombre completo<input name="nombre" required maxlength="120" autocomplete="name"></label>
<label>Documento (DUI) <small>Ejemplo: 00000000-0</small><input name="documento" required maxlength="20" pattern="[0-9-]+" inputmode="numeric"></label>
<label>Sede distrital<select name="sede">{opciones(SEDES)}</select></label>
<button class="bt">Enviar solicitud</button></form>""", "", ancho="estrecho")

@app.post("/solicitar", response_class=HTMLResponse)
def solicitar(nombre: str = Form(...), documento: str = Form(...), tramite: str = Form(...), sede: str = Form(...)):
    tramite = tramite if tramite in TRAMITES else TRAMITES[0]; sede = sede if sede in SEDES else SEDES[0]
    folio = datetime.datetime.now(TZ).strftime("%Y%m%d-") + secrets.token_hex(3).upper()
    with db() as c, c.transaction():
        c.execute("INSERT INTO tramites(folio,nombre,documento,tramite,sede,actualizado) VALUES(%s,%s,%s,%s,%s,now())", (folio, nombre[:120], documento[:20], tramite, sede))
        c.execute("INSERT INTO tramites_historial(id,folio,estado) VALUES(%s,%s,'Recibido')", (uuid.uuid4().hex, folio))
    return page("Solicitud recibida", f"""<div class="tar"><h1>Solicitud recibida</h1><p>Guarde su folio: con él puede ver el avance de <b>{E(tramite)}</b> en {E(sede)}.</p>
<div class="folio">{folio}</div><div class="linea"><a class="bt" href="/consulta?folio={folio}">Ver el avance</a><a class="bt sec" href="/">Solicitar otro trámite</a></div></div>""", ancho="estrecho")

def pasos(estado):
    ult = "Rechazado" if estado == "Rechazado" else "Resuelto"; n = {"Recibido": 1, "En proceso": 2, "Resuelto": 3, "Rechazado": 3}.get(estado, 1)
    return '<ol class="pasos">' + "".join(f'<li class="{("m" if t == "Rechazado" else "h") if k <= n else ""}">{t}</li>' for k, t in enumerate(("Recibido", "En proceso", ult), 1)) + "</ol>"
def historial(c, folio, interno=False):
    r = c.execute("SELECT cuando, estado, nombre, comentario, por FROM tramites_historial WHERE folio=%s ORDER BY cuando", (folio,)).fetchall()
    def li(q, e, n, k, por):
        quien = (n or "Personal de la alcaldía") + (f" ({por})" if interno and por else "") if por or n else ""
        return f'<li><time>{fecha(q)}</time><b>{E(e)}</b>{" · atendió " + E(quien) if quien else ""}{f"<p class=cita>{E(k)}</p>" if k else ""}</li>'
    return '<ul class="hist">' + "".join(li(*x) for x in r) + "</ul>" if r else ""

@app.get("/consulta", response_class=HTMLResponse)
def consulta(folio: str = ""):
    folio = folio.strip().upper()[:40]; res = ""
    if folio:
        with db() as c:
            if folio.startswith("R-"):
                r = c.execute("SELECT tipo, sede, estado, creado, ticket FROM reportes WHERE folio=%s", (folio,)).fetchone()
                if r: res = f'<h2>Reporte {E(folio)}</h2><dl class="datos"><div><dt>Falla</dt><dd>{E(r[0])}</dd></div><div><dt>Sede</dt><dd>{E(r[1])}</dd></div><div><dt>Recibido</dt><dd>{fecha(r[3])}</dd></div><div><dt>Estado</dt><dd>{E(r[2])}{f" (ticket #{r[4]})" if r[4] else ""}</dd></div></dl>'
            else:
                r = c.execute("SELECT tramite, sede, estado, creado, atendido_nombre, atendido_por, comentario FROM tramites WHERE folio=%s", (folio,)).fetchone()
                if r:
                    quien = r[4] or ("Personal de la alcaldía" if r[5] else "Aún sin asignar")
                    res = (f'<h2>{E(r[0])} {chip(r[2])}</h2>{pasos(r[2])}<dl class="datos"><div><dt>Folio</dt><dd>{E(folio)}</dd></div><div><dt>Sede</dt><dd>{E(r[1])}</dd></div><div><dt>Recibido</dt><dd>{fecha(r[3])}</dd></div><div><dt>Lo atiende</dt><dd>{E(quien)}</dd></div></dl>'
                           + (f'<h3>{"Motivo del rechazo" if r[2] == "Rechazado" else "Comentario"}</h3><p class="cita">{E(r[6])}</p>' if r[6] else "") + f"<h3>Avance</h3>{historial(c, folio)}")
        res = f'<div class="tar" style="margin-top:1.2rem">{res or "<h2>No encontramos ese folio</h2><p>Revise que esté completo, con guiones. Ejemplo: 20261124-7B1B05.</p>"}</div>'
    return page("Consultar folio", f'<h1>Consultar folio</h1><form class="tar linea"><input name="folio" value="{E(folio)}" required aria-label="Número de folio" placeholder="20261124-7B1B05"><button class="bt">Consultar</button></form>{res}', "/consulta", ancho="estrecho" if not folio else "")

# ---------- Reporte ciudadano de fallas -> ticket P4 en GLPI ----------
def glpi(method, path, body=None, token=None, auth=None, espera=10):
    h = {"Content-Type": "application/json"}
    if token: h["Session-Token"] = token
    if auth: h["Authorization"] = auth
    req = urllib.request.Request(GLPI_URL + path, json.dumps(body).encode() if body is not None else None, h, method=method)
    with urllib.request.urlopen(req, timeout=espera) as r:
        t = r.read(); return json.loads(t) if t else None

def abrir_ticket(folio, nombre, contacto, sede, tipo, detalle):
    """Crea el ticket (urgencia e impacto bajos -> prioridad Baja = P4 de la Fase 4). Devuelve el n.º o None."""
    if not (GLPI_URL and GLPI_PASS): return None
    tok = glpi("GET", "/initSession", auth="Basic " + base64.b64encode(f"{GLPI_USER}:{GLPI_PASS}".encode()).decode(), espera=3)["session_token"]   # sin GLPI el ciudadano no debe esperar
    try:
        cat = [int(os.environ["GLPI_CATEGORIA_ID"])] if os.environ.get("GLPI_CATEGORIA_ID", "").isdigit() else []   # Self-Service no lista categorías
        e = lambda x: html.escape(x).replace("\n", "<br>")
        cuerpo = (f"<b>Reporte ciudadano {folio}</b> (portal.evervc.dev)<br>Nombre: {e(nombre)}<br>Contacto: {e(contacto) or '—'}<br>"
                  f"Sede: {e(sede)}<br>Tipo: {e(tipo)}<br><br>{e(detalle)}")
        t = glpi("POST", "/Ticket", {"input": {"name": f"[Portal] {tipo} ({sede}) - {folio}", "content": cuerpo, "type": 1,
                                              "urgency": 2, "impact": 2, **({"itilcategories_id": cat[0]} if cat else {})}}, token=tok)
        return t["id"]
    finally:
        try: glpi("GET", "/killSession", token=tok)
        except Exception: pass

def registrar(folio):
    with db() as c:
        r = c.execute("SELECT nombre, contacto, sede, tipo, detalle FROM reportes WHERE folio=%s AND ticket IS NULL", (folio,)).fetchone()
        if not r: return
        try: n = abrir_ticket(folio, *r)
        except Exception: n = None
        if n: c.execute("UPDATE reportes SET ticket=%s, estado='Registrado en la mesa de servicio' WHERE folio=%s", (n, folio))

def reintentos():   # sin GLPI (caída, o DR en el Site B): los reportes quedan guardados y se registran cuando vuelve
    while True:
        time.sleep(300)
        try:
            with db() as c: pend = [r[0] for r in c.execute("SELECT folio FROM reportes WHERE ticket IS NULL ORDER BY creado LIMIT 20").fetchall()]
            for f in pend: registrar(f)
        except Exception: pass
threading.Thread(target=reintentos, daemon=True).start()

_envios = []   # límite global sencillo contra abuso: 20 reportes por minuto
@app.get("/reportar", response_class=HTMLResponse)
def form_reportar():
    return page("Reportar una falla", f"""<h1>Reportar una falla del portal</h1><p>Su reporte llega a la mesa de servicio. Recibirá un folio para darle seguimiento.</p>
<form class="tar" method="post" action="/reportar"><label>¿Qué ocurre?<select name="tipo">{opciones(FALLAS)}</select></label>
<label>Detalle<textarea name="detalle" required maxlength="1500" rows="5"></textarea></label>
<label>Nombre<input name="nombre" required maxlength="80" autocomplete="name"></label>
<label>Correo o teléfono <small>(opcional)</small><input name="contacto" maxlength="80"></label>
<label>Sede distrital<select name="sede">{opciones(SEDES)}</select></label>
<input name="sitio_web" style="display:none" tabindex="-1" autocomplete="off"><button class="bt">Enviar reporte</button></form>""", "/reportar", ancho="estrecho")

@app.post("/reportar", response_class=HTMLResponse)
def reportar(nombre: str = Form(...), detalle: str = Form(...), sede: str = Form(...), tipo: str = Form(...),
             contacto: str = Form(""), sitio_web: str = Form("")):
    if sitio_web:   # campo trampa: solo lo rellenan los robots
        return page("Reporte recibido", "<p>Gracias.</p>")
    now = time.time(); _envios[:] = [t for t in _envios if now - t < 60]
    if len(_envios) >= 20:
        return page("Inténtelo más tarde", '<div class="tar estrecho"><h1>Inténtelo más tarde</h1><p>Hay muchos reportes en este momento. Inténtelo de nuevo en un minuto.</p></div>', status=429)
    _envios.append(now)
    sede = sede if sede in SEDES else SEDES[0]; tipo = tipo if tipo in FALLAS else FALLAS[-1]
    folio = "R-" + datetime.datetime.now(TZ).strftime("%Y%m%d-") + secrets.token_hex(3).upper()
    with db() as c:
        c.execute("INSERT INTO reportes(folio,nombre,contacto,sede,tipo,detalle) VALUES(%s,%s,%s,%s,%s,%s)", (folio, nombre[:80], contacto[:80], sede, tipo, detalle[:1500]))
    registrar(folio)
    with db() as c: t = c.execute("SELECT ticket FROM reportes WHERE folio=%s", (folio,)).fetchone()[0]
    extra = (f"Quedó registrado en la mesa de servicio con el ticket <b>#{t}</b>." if t else "La mesa de servicio lo registrará en cuanto esté disponible.")
    return page("Reporte recibido", f'<div class="tar"><h1>Reporte recibido</h1><p>{extra}</p><div class="folio">{folio}</div><a class="bt" href="/consulta?folio={folio}">Ver el estado</a></div>', ancho="estrecho")

# ---------- Funcionarios ----------
ESTADOS = ("Recibido", "En proceso", "Resuelto", "Rechazado")
#       acción     -> (desde qué estados, estado nuevo, comentario obligatorio)
ACCIONES = {"tomar": (("Recibido",), "En proceso", False), "comentar": (("En proceso",), "En proceso", True),
            "resolver": (("En proceso",), "Resuelto", False), "rechazar": (("Recibido", "En proceso"), "Rechazado", True),
            "reabrir": (("Resuelto", "Rechazado"), "En proceso", True)}
def nombre_de(request):
    n = request.headers.get("Remote-Name", "")
    try: n = n.encode("latin-1").decode("utf-8")    # las cabeceras llegan como latin-1
    except UnicodeError: pass
    return n.strip()[:80]
NO_SESION = '<div class="tar estrecho"><h1>Acceso para funcionarios</h1><p>Esta área requiere iniciar sesión con su cuenta institucional.</p></div>'
MSG = {"tomar": "El trámite quedó a su cargo.", "comentar": "Comentario agregado.", "resolver": "Trámite resuelto.", "rechazar": "Trámite rechazado.", "reabrir": "Trámite reabierto.",
       "estado": "No se hizo: otra persona ya cambió el estado de este trámite.", "comentario": "No se hizo: escriba un comentario o motivo (mínimo 5 caracteres).", "origen": "No se hizo: la petición no vino del portal.", "nada": "No se hizo: el trámite no existe."}
def aviso(m): return f'<p class="msg{"" if m in ACCIONES else " mal"}" role="status">{MSG[m]}</p>' if m in MSG else ""

@app.get("/funcionarios", response_class=HTMLResponse)
def bandeja(request: Request, estado: str = "", sede: str = "", q: str = ""):
    user = usuario(request)
    if not user: return page("Acceso", NO_SESION, "/funcionarios", status=403)
    w, p = ["true"], []
    if estado in ESTADOS: w.append("estado=%s"); p.append(estado)
    if sede in SEDES: w.append("sede=%s"); p.append(sede)
    if q.strip(): w.append("(folio ILIKE %s OR nombre ILIKE %s OR tramite ILIKE %s)"); p += ["%" + q.strip()[:60] + "%"] * 3
    with db() as c:
        n = dict(c.execute("SELECT estado, count(*) FROM tramites GROUP BY 1").fetchall())
        rows = c.execute("SELECT folio, creado, tramite, sede, nombre, estado, coalesce(atendido_nombre, atendido_por, '') FROM tramites WHERE " + " AND ".join(w) + " ORDER BY (estado IN ('Resuelto','Rechazado')), creado DESC LIMIT 100", p).fetchall()
    u = lambda **k: "/funcionarios?" + urllib.parse.urlencode({a: b for a, b in {"estado": estado, "sede": sede, "q": q, **k}.items() if b})
    cu = "".join(f'<li><a href="{E(u(estado=e))}"{" class=on" if e == estado else ""}><b>{n.get(e, 0)}</b>{e}</a></li>' for e in ESTADOS) + f'<li><a href="/funcionarios"{" class=on" if not estado else ""}><b>{sum(n.values())}</b>Todos</a></li>'
    filas = "".join(f'<tr><td class="m"><a href="/funcionarios/tramite/{E(f)}">{E(f)}</a></td><td>{fecha(k)}</td><td>{E(t)}</td><td>{E(s)}</td><td>{E(nm)}</td><td>{chip(e)}</td><td>{E(a)}</td><td><a class="bt sec peq" href="/funcionarios/tramite/{E(f)}">Abrir</a></td></tr>' for f, k, t, s, nm, e, a in rows)
    t = (f'<div class="tabla"><table><thead><tr><th>Folio</th><th>Recibido</th><th>Trámite</th><th>Sede</th><th>Solicitante</th><th>Estado</th><th>Atiende</th><th></th></tr></thead><tbody>{filas}</tbody></table></div>' if filas
         else '<div class="tar vacio">No hay trámites con ese filtro.</div>')
    return page("Bandeja de trámites", f"""<h1>Bandeja de trámites</h1><p>Sesión: <b>{E(nombre_de(request) or user)}</b> ({E(user)}) · <a href="https://auth.evervc.dev/logout">Cerrar sesión</a></p><ul class="cuenta">{cu}</ul>
<form class="filtros">{f'<input type="hidden" name="estado" value="{E(estado)}">' if estado else ""}<input name="q" value="{E(q)}" aria-label="Buscar" placeholder="Folio, solicitante o trámite"><select name="sede" aria-label="Sede"><option value="">Todas las sedes</option>{opciones(SEDES, sede)}</select><button class="bt">Buscar</button></form>{t}""", "/funcionarios")

@app.get("/funcionarios/tramite/{folio}", response_class=HTMLResponse)
def detalle(request: Request, folio: str, m: str = ""):
    if not usuario(request): return page("Acceso", NO_SESION, "/funcionarios", status=403)
    with db() as c:
        r = c.execute("SELECT tramite, sede, estado, creado, nombre, documento, atendido_nombre, atendido_por FROM tramites WHERE folio=%s", (folio,)).fetchone()
        if not r: return page("No encontrado", '<div class="tar estrecho"><h1>No existe ese trámite</h1><a class="bt" href="/funcionarios">Volver a la bandeja</a></div>', "/funcionarios", status=404)
        h_ = historial(c, folio, True)
    def form(a, texto, clase, et="", req=False):
        return (f'<form method="post" action="/funcionarios/atender"><input type="hidden" name="folio" value="{E(folio)}"><input type="hidden" name="accion" value="{a}">'
                + (f'<label>{et} <small>Lo verá el ciudadano</small><textarea name="comentario" maxlength="1000"{" required minlength=5" if req else ""}></textarea></label>' if et else "") + f'<button class="bt {clase}">{texto}</button></form>')
    ac = ""
    if r[2] == "Recibido": ac += form("tomar", "Tomar el trámite", "") + form("rechazar", "Rechazar", "mal", "Motivo del rechazo", True)
    if r[2] == "En proceso": ac += form("resolver", "Marcar como resuelto", "ok", "Comentario de cierre (opcional)") + form("comentar", "Agregar comentario", "sec", "Nuevo comentario", True) + form("rechazar", "Rechazar", "mal", "Motivo del rechazo", True)
    if r[2] in ("Resuelto", "Rechazado"): ac += form("reabrir", "Reabrir", "sec", "Motivo para reabrir", True)
    return page(f"Trámite {folio}", f"""<p><a href="/funcionarios">← Bandeja</a></p>{aviso(m)}<h1>{E(r[0])} {chip(r[2])}</h1><div class="dos"><div class="tar">{pasos(r[2])}
<dl class="datos"><div><dt>Folio</dt><dd>{E(folio)}</dd></div><div><dt>Solicitante</dt><dd>{E(r[4])}</dd></div><div><dt>Documento</dt><dd>{E(r[5])}</dd></div><div><dt>Sede</dt><dd>{E(r[1])}</dd></div><div><dt>Recibido</dt><dd>{fecha(r[3])}</dd></div><div><dt>Atiende</dt><dd>{E(r[6] or r[7] or "Sin asignar")}</dd></div></dl><h3>Historial</h3>{h_ or "<p>Sin movimientos registrados.</p>"}</div>
<div class="tar acc"><h2>Acciones</h2>{ac}</div></div>""", "/funcionarios")

@app.post("/funcionarios/atender")
def atender(request: Request, folio: str = Form(...), accion: str = Form("tomar"), comentario: str = Form("")):
    user = usuario(request)
    if not user: return HTMLResponse("Requiere iniciar sesión", status_code=403)
    ir = lambda m: RedirectResponse(f"/funcionarios/tramite/{urllib.parse.quote(folio[:40])}?m={m}", status_code=303)
    o = request.headers.get("Origin")
    if o and urllib.parse.urlparse(o).netloc != request.headers.get("Host"): return ir("origen")   # CSRF
    if accion not in ACCIONES: return ir("nada")
    desde, nuevo, obliga = ACCIONES[accion]; comentario = comentario.strip()[:1000]; nom = nombre_de(request)
    if obliga and len(comentario) < 5: return ir("comentario")
    with db() as c, c.transaction():
        n = c.execute("UPDATE tramites SET estado=%s, atendido_por=%s, atendido_nombre=%s, comentario=CASE WHEN %s<>'' THEN %s ELSE comentario END, actualizado=now() WHERE folio=%s AND estado = ANY(%s)",
                      (nuevo, user, nom or None, comentario, comentario, folio, list(desde))).rowcount
        if n: c.execute("INSERT INTO tramites_historial(id,folio,estado,por,nombre,comentario) VALUES(%s,%s,%s,%s,%s,%s)", (uuid.uuid4().hex, folio, {"comentar": "Comentario", "reabrir": "Reabierto"}.get(accion, nuevo), user, nom or None, comentario or None))
    return ir(accion if n else "estado")

@app.get("/salud")
def salud():
    with db() as c:
        n = c.execute("SELECT count(*) FROM tramites").fetchone()[0]
    return {"ok": True, "sitio": SITE, "tramites": n}
