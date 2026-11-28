# Guion de la defensa (jueves 26/11/2026)

Todos los comandos se ejecutan en `~/Documents/acc-project/Alcaldia-Digital`. Los tiempos son los medidos el 23/11 con el laboratorio completo. Duración de las demostraciones: unos 25 min; si hay menos, hacer solo las marcadas con ★.

## Antes de empezar (45 min antes)
1. Cargador puesto, **sin** las máquinas Windows. Red con Internet (probarla antes: hace falta UDP 7844 saliente para el túnel; si la universidad lo bloquea, usar el móvil como punto de acceso).
2. GNS3 → abrir ACC-Lab → *Start all* → `bash scripts/espera-b.sh`. Para no enviar correos a todo el equipo en las demos: `SOLO_ADMIN=1 bash scripts/avisos-setup.sh` (al final, sin `SOLO_ADMIN`).
3. Esperar **6 min** (los respaldos de arranque salen a los 5) y ejecutar `bash scripts/demo.sh previo` → `RESULTADO: todo OK`.
4. Abrir pestañas: portal, archivo, monitor, mesa, lam (con WARP). **Iniciar sesión ya**, con el móvil del MFA a mano.
5. Abrir las consolas de `lin-empleado` y `lin-soporte`.

## Demostraciones

| # | Qué se muestra | Cómo | Qué se verá | Requisito |
|---|---|---|---|---|
| 1 ★ | Servicio al ciudadano | Móvil del jurado: `portal.evervc.dev` → solicitar trámite → un funcionario lo toma y lo resuelve → consultar folio. Después *Reportar una falla* | Avance, quién atiende y comentario; ticket P4 en la mesa | RQ-02, Fase 4 |
| 2 ★ | Identidad y roles | `lin-empleado`: entrar con `empleado.sede2` y luego con `empleado.sede3` | El primero: «este equipo es solo para empleados de sede-03». El segundo entra | RQ-01 |
| 3 | Emergencia | `lam.evervc.dev/accesos`: acceso temporal a una cuenta de Soporte | Caduca solo y queda registrado | Fase 4 |
| 4 ★ | Segmentación | `bash scripts/demo.sh zonas` (2 min) | 55 de 55 flujos según la política; suplantación rechazada | RQ-09 |
| 5 ★ | Ataque desde Internet | `bash scripts/demo.sh bloqueo` (40 s) | 300 puertos filtrados y la IP del atacante en la lista de bloqueo; alerta y ticket | RQ-09 |
| 6 | Caída de un proveedor | `bash scripts/demo.sh isp` (2 min 20 s) | Cortes: portal 0 s, sede 5,7 s, ADMIN 3,1 s | RQ-08 |
| 7 ★ | Falla del camino de energía A | `bash scripts/demo.sh energia` (2 min 20 s) | Cortes: portal 1,8 s, ADMIN 5,6 s, sede 18,4 s | RQ-07 |
| 8 | Respaldos inmutables | `bash scripts/demo.sh respaldos` | 7 equipos respaldados, WORM, cinta apagada | RQ-04, Fase 5 |
| 9 ★ | Pérdida del Site A | `bash scripts/demo.sh desastre` (réplica, respaldo y corte) → a los ~4 min llega el correo del vigía → el Director: `bash scripts/dr-declarar.sh`. Retorno: encender `wsw-a1`/`wsw-a2` → `bash scripts/dr-retorno-a.sh` | Portal en el Site B; primera respuesta a los **69 s** del corte, estable a los **125 s**; Zabbix, GLPI y LAM listos a los **74 s** | RQ-04, P-A |
| 10 | SLA y monitoreo | `bash scripts/demo.sh sla` y el mapa en monitor.evervc.dev | S1–S6 frente al compromiso | Fase 4 |

**Esperar 4 min entre las demos 6, 7 y 9:** los túneles de las sedes tardan hasta 3 min en recuperar toda su redundancia. La demo 9 va **la última**. La 5 solo se repite al cabo de 1 h (la IP queda bloqueada).

### Detalle de la 9
1. Mostrar el folio creado en la demo 1.
2. `demo.sh desastre` fuerza la réplica, respalda el archivo y apaga `wsw-a1` y `wsw-a2`: el portal deja de responder.
3. El vigía ve el Site A caído desde B y desde Cloudflare durante 3 min y pide por correo la declaración (P1). Nada se activa solo.
4. `dr-declarar.sh` pide quién declara y «DECLARO», avisa por correo, deja un ticket P1 en la mesa de B y ejecuta `dr-activar-b.sh`, que enciende los nodos en espera, restaura el archivo desde nas-b, comprueba que B responde y **solo entonces** cambia el DNS.
5. Durante 1–2 min algunas peticiones dan error 530: Cloudflare está propagando el cambio. Decirlo antes de que pregunten.
6. Crear otro trámite (pie de página: «Site B»). Retornar y consultarlo desde A.

Límite real: en B solo está lo ocurrido hasta la última réplica (cada hora); un folio creado minutos antes del corte **no aparece en B**, pero **no se pierde**: al volver, A conserva lo suyo y recibe lo creado o cambiado en B. Para que el folio de la demo 1 se vea en B, reiniciar antes `portal-db-b`.

## Si algo falla
| Síntoma | Qué hacer |
|---|---|
| Una demo se queda a medias | Ctrl+C: `isp` y `energia` vuelven a encender lo que apagaron |
| Portal 530 | Esperar 1 min. Si sigue: reiniciar `cloudflared-a` |
| No llega el código MFA | `bash scripts/codigo-mfa.sh`, o una cuenta con TOTP ya registrado |
| El DR no termina | El script no cambia el DNS si B no responde. Encender `wsw-a1`/`wsw-a2`: todo sigue en A |
| AD o página de accesos caídos | `bash scripts/acceso-rescate.sh <usuario> 1 "defensa"` |
| Sin Internet | Seguir con 2, 4, 5, 6, 7 y 8 (los valores del portal fallarán) y los registros de `docs/pruebas/` |

## Preguntas probables
| Pregunta | Respuesta corta |
|---|---|
| ¿Por qué Cloudflare, si los datos deben estar en el país? | Es un artificio de la simulación: el equipo está tras CGNAT, sin IP pública. En el diseño real publica el FortiGate. Los datos residen en los NAS de los dos sitios |
| ¿Por qué OPNsense y no FortiGate? | Licencias. Mismas funciones: HA, zonas, NAT, IPsec, OSPF |
| ¿Dónde está la VPN de cliente? | WARP + Zero Trust + MFA, por el mismo motivo (CGNAT) |
| ¿Es un IPS? | Detección + bloqueo automático en menos de 1 min; no es en línea |
| ¿RAID 6, cinta LTO? | Simulados: MinIO WORM y un nodo apagado (air gap). El RAID no se modela |
| ¿Y GLPI/Zabbix si cae el Site A? | Se encienden en B con los datos de nas-b (74 s), como pide la Fase 5; LAM también, por WARP |
| ¿El DR es automático? | La detección y el aviso sí (vigía con dos testigos); la activación no: la declara el Director (Fase 5) con un comando |
| ¿Quién se entera de una falla? | Ticket automático y correo: P1 a TI, Soporte y administrador; P2 según el área |
| ¿Se puede suplantar a un usuario desde dentro? | Se podía; se encontró y se cerró (T12 en `docs/pruebas/F10`) |
| ¿Por qué un administrador no entra en una sede? | Un equipo comprometido capturaría la contraseña del dominio |

## Equivalencias
| Diseño | Simulación |
|---|---|
| FortiGate 120G en HA / 40F en sedes | OPNsense CARP / kit (strongSwan, FRR, nftables) |
| Cisco C9300L + EtherChannel | 2 Open vSwitch con LACP |
| Synology con instantáneas inmutables | MinIO Object Lock + restic |
| LTO-9 | Nodo `tape` apagado salvo al grabar |
| Dell R360 con VM | Contenedores y máquinas QEMU |
| VPN IPsec de cliente + MFA | WARP + Authelia TOTP |
