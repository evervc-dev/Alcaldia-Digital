# F10 — Pruebas formales (2026-11-22)

Medición de extremo a extremo con `scripts/f10-sonda.sh` (cada 0,5 s): **portal público** desde Internet (Cloudflare → túnel → DMZ → portal), **DNS del AD desde la Sede 1** (túneles + OSPF) y **salida a Internet desde ADMIN** (CARP + WAN).

| # | Prueba | Resultado | Aceptación | Req. |
|---|---|---|---|---|
| T1 | Matriz de zonas (`test-zones.sh`, 50 flujos: Internet, DMZ, sede, USUARIOS, ADMIN, GESTION, SERVIDORES) | ✅ **50/50** según la política (distingue filtrado de puerto cerrado por tiempo) | Solo pasa lo autorizado | RQ-09 |
| T2 | Caída de ISP1 hacia el Site A (60 s) | ✅ portal **6,7 s**, sede 5,7 s, ADMIN 3,1 s; retorno sin corte visible | Servicio continúa | RQ-08 |
| T3 | Camino de energía A (fw-a1 + sw-a1 + wsw-a1 suspendidos 60 s) | ✅ portal **1,1 s**, ADMIN 3,1 s, sede **23,5 s** (+8 s al volver fw-a1) | Servicios críticos arriba | RQ-07 |
| T4 | BD del portal destruida (`DROP DATABASE`) → restaurar desde nas-a | ✅ restauración **2 s**, caída total **5 s**; 3 trámites, misma huella | RTO ≤ 4 h | RQ-04 |
| T5 | Hacking: nmap desde Internet, hydra contra Authelia y SSH, movimiento lateral desde una sede | ✅ 4 000 puertos TCP filtrados (4 028 bloqueos registrados, IKE solo desde sedes); hydra **127 intentos, 0 aciertos** (bloqueo tras 3, la contraseña real también rechazada); sede → otras sedes/GESTION/ADMIN/RESPALDO: **0 equipos visibles** | Bloqueado y registrado | RQ-09 |
| T6 | Monitoreo: se detienen sw-a2 y LAM | ✅ alertas por correo a los **47 s / 56 s**, «RESUELTO» al volver; portal sin corte | Alerta + correo | RQ-10 |
| T7 | Ransomware: cifra 5 actas del archivo **y borra las instantáneas** con la clave restic robada | ✅ recuperación con el versionado WORM (*rewind*): documentos **idénticos (md5)** en **2 s**; repositorio sano | Datos dentro del RPO | P-R |
| T8 | **Pérdida total del Site A** (firewalls, switches WAN y cloudflared-a apagados) → P-A | ✅ **RTO del portal 86 s**; folio previo al desastre presente (RPO real 48 min < 1 h); trámite nuevo creado en B y devuelto a A en el retorno; sedes por `vti-b` con dc2 | RTO por servicio (Tabla 11) | P-A |
| T9 | Corte de energía prolongado | 📄 procedimiento de apagado ordenado documentado (`docs/PROCEDIMIENTOS-DR.md`); su parte técnica (P-A) es T8 | Apagado ordenado documentado | P-E |

## Hallazgos de las pruebas y correcciones (todas verificadas repitiendo la prueba)
| Prueba | Hallazgo | Corrección |
|---|---|---|
| T5 | SSH de los firewalls **con contraseña** y alcanzable desde las sedes; GUI/DNS del firewall también. Causa raíz: pf (FreeBSD 15.1/OPNsense 26.7) **no evalúa** lo que llega por una VTI con destino al propio firewall (ni con regla explícita) | SSH solo con clave y solo en GESTION/ADMIN; GUI solo en GESTION/ADMIN; los **kits** descartan todo hacia gestión, ADMIN, DMZ, RESPALDO e IP de los firewalls |
| T2 | Portal **146 s** caído al conmutar de WAN: cloudflared (HTTP/2) mantenía conexiones TCP «zombis» (keepalive de Go: 150 s) | cloudflared con **QUIC** (+ `tcp_retries2` corto): **6,7 s** |
| T3 | Sede 33,7 s al perder fw-a1 (las SA IPsec no se sincronizan entre FW en HA) | DPD 5 s y reintentos IKE cortos en los kits: 23,5 s |
| T6 | Un switch reiniciado quedaba **inalcanzable hasta 20 min** (MAC nueva del puerto de gestión) | se anuncia al gateway al arrancar: 5 s |
| T8 | Al conmutar DNS hay 1–2 min de respuestas mixtas (propagación en Cloudflare) | el retorno espera 120 s antes de apagar B |
| T8 | Zabbix comprobaba la GUI de los FW en la IP de SERVIDORES (cerrada desde T5) | se supervisan por su IP de ADMIN |
| T7 | (confirmado) la clave restic robada permite borrar instantáneas *lógicamente* | inocuo gracias a COMPLIANCE; procedimiento de *rewind* documentado |

## Limitaciones conocidas
- pf no filtra el tráfico de una VTI hacia el propio firewall: mitigado en el kit de la sede y endureciendo SSH/GUI; un kit comprometido podría intentar alcanzar los servicios del firewall (solo SSH con clave).
- Las SA IPsec no se replican entre fw-a1 y fw-a2: perder el maestro cuesta ~23 s a las sedes.
- En DR no hay escritorios (ts1), LAM ni Zabbix (servicios internos del Site A).

## Pruebas añadidas (22/11/2026 noche): capacidad y restauración de configuración

| # | Prueba | Resultado | Criterio | Requisito |
|---|---|---|---|---|
| T10 | **Carga del portal** desde Internet (Cloudflare → túnel → DMZ → portal → BD), `scripts/prueba-carga.py` | ✅ **Estrés**: 133 usuarios sin pausa, 60 s → 10 119 peticiones, **100 % OK**, 157 pet/s, p50 480 ms, p95 5,2 s (portal al 85 % de CPU: 1 proceso uvicorn). **Realista** (escenario de 190 sedes): 267 sesiones, una página cada ~10 s (3 veces lo que supone la Fase 3), 120 s → 3 435 peticiones, **100 % OK**, p50 168 ms, **p95 184 ms** | 133 sesiones simultáneas + margen | RQ-12 |
| T11 | **Restaurar una configuración**: cambio erróneo en fw-b (se borran sus 56 reglas: Site B inalcanzable y SSH por ADMIN bloqueado) → `scripts/restaurar-config.sh fw-b` | ✅ copia de `respaldos/configuraciones` (nas-a, WORM) aplicada **fuera de banda por la VLAN GESTION** (la regla anti-bloqueo de OPNsense): restauración en **14 s**, servicio de vuelta a los **19 s** del cambio; 304 reglas, IPsec/OSPF e IDS de nuevo en marcha; `lab-check` todo OK | Restauración de una configuración | RQ-11 |

Equivalencia de T10 con la Fase 3: una sesión pide una página cada 30 s, así que 157 pet/s sostenidas equivalen a unas 4 700 sesiones simultáneas, 35 veces el requisito del año 5.

Problemas encontrados en T11 y arreglos:
- La configuración en base64 (225 KB) no cabe como argumento: `fw.sh <fw> -` lee el script por la entrada estándar.
- Con las reglas rotas no hay SSH por ADMIN: `fw.sh` con `GESTION=1` salta por `nc` en el switch del sitio hasta la IP de GESTION del firewall. `restaurar-config.sh` lo usa solo si ADMIN no responde.
- `rc.reload_all` tarda varios minutos (el primer intento superó los 400 s): se recargan solo filtro, IPsec, OSPF e IDS.

## T12: suplantación de identidad desde la red interna (23/11/2026)
| Prueba | Antes | Después |
|---|---|---|
| `usr-pc` → `archivo` con `Remote-User: ana.funcionaria` | 200: sesión abierta sin MFA | bloqueado por el firewall |
| `ts1` → `archivo` con la cabecera falsa | 200 | cabecera ignorada |
| `ts1` → `portal/funcionarios` con la cabecera falsa | sesión de Ana | cabecera ignorada |
| Petición de nginx-dmz con el secreto | — | portal y archivo reconocen a Ana |
| Matriz de zonas | 50 flujos (no cubría esto) | **55/55** + 2 suplantaciones rechazadas |

No probado: el login completo en el navegador con TOTP tras el cambio.

## Repetición con el laboratorio completo (23/11/2026 noche)
| # | Resultado |
|---|---|
| T1 | 55/55 |
| T2 (`demo.sh isp`: se apaga `wsw-a1`) | portal 0 s, sede 5,7 s, ADMIN 3,1 s |
| T3 (`demo.sh energia`) | portal 1,8 s, ADMIN 5,6 s, sede 18,4 s; redundancia completa a los 168 s |
| T8 (Site A aislado: `wsw-a1` y `wsw-a2` apagados) | primera respuesta desde B a los 69 s, sin errores desde los 125 s; login con dc2; cabeceras de confianza correctas (válida sí, falsa y vacía no); retorno con el trámite, 2 reportes (convertidos en tickets) y el documento creados en B; los demás archivos de A, idénticos (md5) |

Hallazgos corregidos:
- **cloudflared corría con HTTP/2**: la corrección de T2 (QUIC) estaba en git pero la imagen nunca se reconstruyó. Con HTTP/2 la primera repetición de T3 cortó el portal 116 s.
- **T8 habría fallado**: `portal-b` y `gate-b` conservaban configuración anterior a los secretos de cabecera y el script no los reiniciaba; además ocultaba sus errores y cambiaba el DNS sin comprobar B.
- **El retorno pisaba los documentos de A** con la copia restaurada en B: ahora solo vuelven los creados o cambiados en B.
- Pausar un contenedor no simula su caída (el kernel sigue reenviando): `demo.sh` los apaga.
- Reporte ciudadano sin GLPI: 10 s de espera → 3 s (corregido, no vuelto a medir en DR).
- SLA S1: 11 h 29 min falsas (servicio padre atascado al crearlo con una alerta abierta); recreado.
