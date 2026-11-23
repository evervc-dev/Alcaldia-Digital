# Roles del personal, horarios y accesos de emergencia (23/11/2026)

| Rol (grupo AD) | Demo | Horario | Puede |
|---|---|---|---|
| `rol-admin` | admin.dc | sin límite | Todo; horarios; emergencias de hasta 72 h a Soporte, empleados o una persona |
| `rol-ti` | ti.guardia, tecnico.soporte | sin límite | Crear empleados (LAM), Zabbix Admin, tickets; emergencia de hasta 4 h **solo a Soporte** |
| `rol-soporte` | soporte.mesa | L–V 07–19 | Tickets, Zabbix en lectura, restablecer contraseñas de empleados |
| `funcionarios` | ana.funcionaria | L–V 07–19 | Portal, archivo y sus tickets |

Una cuenta **sin rol** no entra a la web ni a los escritorios. Instalar: `roles-setup.sh` → `glpi-setup.sh` → `services-setup.sh` → `zbx-setup.sh`.

## Cómo funciona
- La política vive en el AD (`OU=Politica-Acceso`, objetos `acc-*`), se replica a dc2 y solo la escriben `svc-politica` (gate) y Domain Admins.
- Las mismas reglas (`acc_politica.py`) valen para `gate` (web, en cada petición), `ts1` y los puestos Linux (al entrar; el agente lee cada 30 s).
- **Página:** `https://lam.evervc.dev/accesos` (solo WARP + MFA). Cada acceso de emergencia exige motivo, caduca solo, abre un **ticket P1** y envía correo. Al vencer, `ts1` y los puestos cierran la sesión que entró por él.
- **Sin AD:** 15 min con la última lectura; después se deniega. Rescate: `scripts/acceso-rescate.sh <usuario> <horas> "<motivo>"` (máx. 8 h; registro en `~/.local/state/acc/rescate.log`). Si Authelia tampoco autentica: SSH de firewalls, `Admin` de Zabbix y `glpi` de GLPI.
- **Zabbix:** usuarios del AD por rol; `monitor` pide Cloudflare Access + MFA + política + login de Zabbix.

## Pruebas (Authelia simulado; AD, GLPI, correo y ts1 reales)
| Prueba | Resultado |
|---|---|
| Ana y Soporte no ven `/accesos`; TI y admin sí; otro origen y cabecera falsa rechazados | ✅ |
| TI no puede: > 4 h, empleados, cambiar horario, encadenar | ✅ |
| Soporte fuera de horario denegado → TI da 4 h → entra en 0,4 s → revocado → denegado | ✅ |
| Excepción de 20 s caduca sola; replicada en dc2; ticket #84 con prioridad 5 y SLA | ✅ |
| `ts1`: proceso que imita la sesión de Soporte, cerrado tras revocar | ✅ |
| AD caído: con caché entra, sin caché deniega; dc1 caído usa dc2; rescate local | ✅ |
| Delegación: TI crea empleados, no TI; Soporte no crea; svc-politica no puede darse roles | ✅ |
| Zabbix: admin.dc = Super admin, ti.guardia = Admin, soporte.mesa = lectura, Ana no entra | ✅ |
| Navegador con TOTP, crear TI/Soporte en LAM, restablecer contraseñas con Soporte, escritorio RDP real | ⏳ sin probar |

## Firewalls (OPNsense) con el AD — 23/11
`opn-ldap.sh <fw>`: LDAPS con la CA del laboratorio a los dos DC. `rol-admin`: todo. `rol-ti`: reglas, alias, IDS, estado y registros; **no** usuarios, copias de configuración, claves ni reinicio. Soporte y empleados no entran. La base local (`root`) sigue como rescate y SSH no cambia (solo clave).

| GUI de fw-a1, fw-a2 y fw-b | Entra | IDS y reglas | Usuarios y copias |
|---|---|---|---|
| Administrador | ✅ | ✅ | ✅ |
| TI | ✅ | ✅ | ❌ |
| Soporte / empleado / contraseña falsa | ❌ | ❌ | ❌ |

Personas: `equipo-setup.sh <archivo privado>`. Sin probar en los firewalls: login con dc1 caído.

## Pendiente
VLAN de Soporte · qué rol entra en qué puesto · puestos Windows (no ejecutan el agente) · Zabbix solo consulta dc1.

## Quién entra en cada puesto
Según la unidad del equipo en el AD (`OU=Equipos`). Sin unidad asignada (p. ej. ts1) no se limita por lugar.

| Unidad | Entran |
|---|---|
| `sede-0N` | empleados de esa sede (OU `Funcionarios/Sede-0N`), Soporte y TI. **Administradores no.** |
| `soporte` | Soporte y TI |
| `administracion` | Administradores y TI |

Las cuentas locales (`acc-local`) no pasan por la política. El acceso de emergencia amplía el horario, no el lugar.
