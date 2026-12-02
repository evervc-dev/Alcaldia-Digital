# Alcaldía Digital — Resumen del laboratorio

> Simulación en GNS3 del centro de datos de la Alcaldía Digital: **Site A** (Tier II, principal), **Site B** (Tier I, recuperación en caliente), **3 sedes distritales** y publicación real en Internet con Cloudflare (`evervc.dev`).
> Estado al 30/11/2026: **F0–F10 completas**, más mesa de servicio (F11), IDS (F12), SLA, sala simulada, roles y emergencias, puestos Windows y Linux, monitoreo/mesa/LAM en el Site B, correo a responsables, portal con ciclo completo de trámites y proveedor local de las sedes (`isp-sedes`). **67 nodos y 89 enlaces** en GNS3. Detalle técnico en `ESTADO.md`; evidencias en `docs/pruebas/`; procedimientos en `docs/PROCEDIMIENTOS-DR.md`; operación diaria en `APAGAR-ENCENDER.md`.

---

## Abreviaturas y tecnologías

Cada sigla o nombre que aparece en este resumen, qué significa y para qué se usa aquí.

### Red y enrutamiento
| Sigla o nombre    | Significado                                                                                     | Uso en el laboratorio                                                                                  |
| ----------------- | ----------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------ |
| **ISP**           | *Internet Service Provider*, proveedor de Internet                                              | `isp1` e `isp2` (centro de datos) e `isp-sedes` (alcaldías)                                            |
| **WAN / LAN**     | Red de área amplia (hacia el proveedor) / red de área local                                     | WAN1 = proveedor 1, WAN2 = proveedor 2; LAN = red interna de cada sede o sitio                         |
| **VLAN**          | *Virtual LAN*: red lógica separada dentro del mismo switch                                      | Una por zona (10, 20, 30, 40, 50, 60, 99, 999)                                                         |
| **Troncal**       | Enlace que lleva varias VLAN marcadas (802.1Q)                                                  | Firewall ↔ switch y sw-a1 ↔ sw-a2 (ver sección 3)                                                      |
| **802.1Q**        | Estándar que marca cada trama con su número de VLAN                                             | Troncal entre los switches y el firewall                                                               |
| **DMZ**           | Zona desmilitarizada: red intermedia entre Internet y la red interna                            | VLAN 30: `nginx-dmz` y `cloudflared`, única entrada web                                                |
| **BGP**           | *Border Gateway Protocol*: enrutamiento entre redes de distintos dueños (Internet)              | `inet-core` (AS65000) intercambia rutas con `isp1` (AS65001), `isp2` (AS65002) e `isp-sedes` (AS65003) |
| **AS**            | Sistema autónomo: red con su propia política de enrutamiento, identificada por un número        | Cada proveedor simulado es un AS privado (65000–65003)                                                 |
| **OSPF**          | *Open Shortest Path First*: enrutamiento interno que elige el camino de menor coste             | Sobre los túneles: costes 10 (A por WAN1), 20 (A por WAN2) y 100 (Site B)                              |
| **FRR**           | *FRRouting*: software de enrutamiento (BGP, OSPF) para Linux                                    | En `inet-core`, los ISP y los kits de sede                                                             |
| **NAT**           | Traducción de direcciones: muchas IP privadas salen con una pública                             | Los firewalls y los kits salen a Internet con su IP pública                                            |
| **CGNAT**         | *Carrier-Grade NAT*: NAT del propio proveedor; el cliente recibe una IP privada (100.64.0.0/10) | `isp-sedes` da 100.64.N.2 a cada kit y lo traduce a la IP pública de la sede                           |
| **NAT-T**         | *NAT Traversal*: IPsec dentro de UDP 4500 para atravesar un NAT                                 | Los túneles de las sedes cruzan el CGNAT así                                                           |
| **IPsec**         | Conjunto de protocolos para cifrar el tráfico IP entre dos puntos                               | Túneles A↔B y sede↔sitios                                                                              |
| **IKEv2**         | *Internet Key Exchange* v2: negocia las claves de IPsec                                         | Autenticación con clave precompartida (PSK)                                                            |
| **ESP**           | *Encapsulating Security Payload*: la parte de IPsec que cifra los datos                         | AES-GCM de 128 bits                                                                                    |
| **AES / SHA**     | Algoritmos de cifrado (AES) y de resumen (SHA-256)                                              | Negociación IKE con AES-128 + SHA-256                                                                  |
| **PSK**           | *Pre-Shared Key*: clave compartida de antemano                                                  | Una sola para todas las sedes (limitación conocida)                                                    |
| **VTI**           | *Virtual Tunnel Interface*: el túnel se ve como una tarjeta de red más                          | Permite que OSPF elija el túnel como si fuera una ruta                                                 |
| **SA**            | *Security Association*: el túnel ya negociado, con sus claves                                   | No se copia entre fw-a1 y fw-a2, por eso las sedes renegocian                                          |
| **DPD**           | *Dead Peer Detection*: comprueba cada 5 s si el otro extremo sigue vivo                         | En los túneles de las sedes                                                                            |
| **MTU / MSS**     | Tamaño máximo de paquete / de segmento TCP                                                      | MTU 1400 y MSS 1360 en los túneles, para no fragmentar                                                 |
| **VPN**           | Red privada virtual                                                                             | Los túneles IPsec y WARP                                                                               |
| **CARP**          | *Common Address Redundancy Protocol*: dos firewalls comparten una IP virtual (VIP)              | fw-a1 maestro, fw-a2 respaldo; 8 VIP                                                                   |
| **VIP**           | Dirección IP virtual, la que «se mueve» al firewall activo                                      | `.1` de cada VLAN del Site A y `203.0.113.4` / `198.51.100.4` en las WAN                               |
| **pfsync**        | Sincroniza el estado de las conexiones entre firewalls CARP                                     | Por el cable directo de la VLAN 99                                                                     |
| **pf**            | *Packet Filter*: el motor de firewall de OPNsense (FreeBSD)                                     | Reglas por zona y la tabla `ACC_IDS_BLOQUEO`                                                           |
| **nftables**      | Firewall y NAT del kernel Linux                                                                 | En los kits y los ISP simulados                                                                        |
| **OPNsense**      | Firewall de código abierto (FreeBSD)                                                            | fw-a1, fw-a2 y fw-b (equivalen a los FortiGate del diseño)                                             |
| **OVS**           | *Open vSwitch*: switch virtual con VLAN y LACP                                                  | sw-a1, sw-a2, sw-b1 y los switches de sede                                                             |
| **LACP**          | Agregación de enlaces: varios cables como uno solo                                              | Entre sw-a1 y sw-a2                                                                                    |
| **bond**          | Varias tarjetas de red en un servidor que actúan como una                                       | Activo-respaldo: una tarjeta a cada switch, comprobación ARP cada 0.2 s                                |
| **ARP**           | Protocolo que traduce IP a dirección MAC                                                        | El bond lo usa para saber si su camino funciona                                                        |
| **DHCP**          | Asignación automática de IP                                                                     | Kea en los OPNsense (VLAN 40 y 50) y dnsmasq en los kits                                               |
| **DNS**           | Traducción de nombres a direcciones                                                             | dc1 y dc2 (zona `ad.alcaldia.lab`); Cloudflare para `evervc.dev`                                       |
| **dnsmasq**       | Servidor DHCP y DNS ligero                                                                      | En cada kit de sede                                                                                    |
| **strongSwan**    | Software IPsec para Linux                                                                       | En los kits de sede                                                                                    |
| **SNMP**          | Protocolo para consultar el estado de equipos de red                                            | Zabbix lee túneles y OSPF de los kits                                                                  |
| **QUIC**          | Transporte sobre UDP, más rápido para reconectar que TCP                                        | Túnel de Cloudflare (pasó de 146 s a 0 s de corte)                                                     |
| **Hub-and-spoke** | Estrella: las sedes (radios) solo hablan con el centro                                          | Las sedes no se ven entre sí                                                                           |

### Identidad y acceso
| Sigla o nombre                      | Significado                                                        | Uso en el laboratorio                                      |
| ----------------------------------- | ------------------------------------------------------------------ | ---------------------------------------------------------- |
| **AD**                              | *Active Directory*: directorio de usuarios, grupos y equipos       | Dominio `ad.alcaldia.lab`: una cuenta sirve para todo      |
| **Samba AD DC**                     | Samba como controlador de dominio compatible con AD                | `dc1` (Site A) y `dc2` (Site B)                            |
| **DC**                              | *Domain Controller*: servidor que guarda el directorio             | dc1 y dc2                                                  |
| **DRS**                             | Replicación del directorio entre controladores                     | dc1 ↔ dc2 en continuo                                      |
| **FSMO**                            | Roles únicos del dominio (solo un DC los tiene)                    | Todos en dc1; transferirlos solo si un DR dura más de 24 h |
| **OU**                              | Unidad organizativa: carpeta del directorio                        | Una por sede, con gestores delegados                       |
| **LDAP / LDAPS**                    | Protocolo para consultar el directorio / el mismo, cifrado con TLS | LAM, GLPI y Authelia leen el AD por LDAPS (636)            |
| **Kerberos**                        | Protocolo de autenticación con tickets                             | Inicio de sesión en ts1 y en los puestos                   |
| **SMB**                             | Protocolo de archivos compartidos de Windows                       | Puerto 445 de los DC                                       |
| **SSO**                             | *Single Sign-On*: un solo inicio de sesión para varios servicios   | Authelia para portal, archivo y mesa                       |
| **MFA**                             | Autenticación de varios factores                                   | Contraseña del AD + TOTP                                   |
| **TOTP**                            | Código de un solo uso que cambia cada 30 s (app del celular)       | Segundo factor de Authelia                                 |
| **Authelia**                        | Portal de login único con MFA y bloqueo por fuerza bruta           | `auth.evervc.dev` (3 fallos ⇒ 5 min de bloqueo)            |
| **gate**                            | Servicio propio que aplica el horario laboral por grupo            | Responde a nginx si el usuario puede entrar ahora          |
| **LAM**                             | *LDAP Account Manager*: gestión web de usuarios del AD             | `lam.evervc.dev`, solo por WARP                            |
| **RDP / xrdp**                      | Escritorio remoto / su servidor para Linux                         | ts1: escritorio XFCE por usuario                           |
| **XFCE / LightDM**                  | Escritorio ligero / pantalla de inicio de sesión de Linux          | ts1 y `puesto-01`                                          |
| **VNC**                             | Consola gráfica remota                                             | Consola de `pc-gui` y `puesto-01` en GNS3                  |
| **Zero Trust**                      | Modelo que verifica cada acceso, sin confiar en la red             | Cloudflare Access y Gateway                                |
| **WARP**                            | Cliente VPN de Cloudflare Zero Trust                               | TI llega a LAM y a ts1 desde fuera                         |
| **Cloudflare Access**               | Puerta de acceso con PIN al correo                                 | Delante de `monitor.evervc.dev`                            |
| **Cloudflare Tunnel / cloudflared** | Conector que abre un túnel *saliente* hacia Cloudflare             | La web entra sin abrir puertos en los firewalls            |

### Servicios, monitoreo y operación
| Sigla o nombre | Significado | Uso en el laboratorio |
|---|---|---|
| **FastAPI** | Framework web de Python | Portal ciudadano |
| **PostgreSQL** | Base de datos relacional | `portal-db` (portal y Authelia) y `zbx-db` |
| **MariaDB** | Base de datos relacional (derivada de MySQL) | `glpi-db` |
| **nginx** | Servidor web y proxy inverso | `nginx-dmz`: recibe la web y la reparte |
| **filebrowser** | Gestor de archivos web | `archivo.evervc.dev` |
| **Zabbix** | Sistema de monitoreo y alertas | `zbx-server`, `zbx-web`, `zbx-db` (`monitor.evervc.dev`) |
| **trapper** | Dato que el equipo *envía* a Zabbix (en vez de que Zabbix lo pida) | IDS de los firewalls y sensores de la sala |
| **ODBC** | Interfaz estándar para consultar bases de datos | Zabbix mide la antigüedad de la réplica del portal |
| **GLPI** | *Gestionnaire Libre de Parc Informatique*: mesa de servicio e inventario | `mesa.evervc.dev`; Zabbix abre y cierra tickets |
| **SLA** | Acuerdo de nivel de servicio (tiempos de respuesta y disponibilidad) | P1–P4 en GLPI; S1–S6 mensual en Zabbix |
| **P1 · P2 · P3 · P4** | Prioridad: crítica, alta, media, baja | Severidad de alertas y tickets |
| **S1 … S6** | Servicios del catálogo de la Fase 4 | S1 Identidad, S2 Portal, S3 Archivo, S4 Monitoreo, S5 Mesa, S6 Respaldos |
| **KEDB** | Base de errores conocidos (ITIL) | Mejora posible en GLPI |
| **ITIL** | Buenas prácticas de gestión de servicios de TI | Incidentes, solicitudes y SLA de la Fase 4 |
| **IDS / IPS** | Sistema de detección / de prevención de intrusiones | Suricata detecta; el vigía bloquea (no es IPS en línea) |
| **Suricata** | Motor IDS/IPS de código abierto | En WAN1 y WAN2 de los 3 firewalls |
| **ET Open** | *Emerging Threats Open*: reglas gratuitas de Suricata | Escaneos, DoS y exploits |
| **DoS** | Denegación de servicio | Categoría de reglas del IDS |
| **IaC** | Infraestructura como código | Todo se reconstruye con `scripts/` y `config/` |
| **UPS / PDU** | Sistema de alimentación ininterrumpida / regleta de distribución | Simulados por `sensores.py`; camino de energía A y B |

### Continuidad y respaldos
| Sigla o nombre | Significado | Uso en el laboratorio |
|---|---|---|
| **RTO** | *Recovery Time Objective*: tiempo máximo para recuperar un servicio | Ver «Resumen general» |
| **RPO** | *Recovery Point Objective*: pérdida máxima de datos, medida en tiempo | Ver «Resumen general» |
| **MTD / WRT** | Tiempo máximo tolerable de interrupción / tiempo de verificación | Condición de la Fase 2: RTO + WRT ≤ MTD |
| **DR** | *Disaster Recovery*: recuperación ante desastre | Activar el Site B si se pierde el Site A |
| **P-A, P-E, P-R** | Procedimientos de la Fase 5 | Pérdida del Site A, corte de energía prolongado, ransomware |
| **Tier I / Tier II** | Niveles de disponibilidad del Uptime Institute | Site A Tier II (N+1 y dos caminos); Site B Tier I |
| **N+1** | Un componente más de los necesarios | Dos firewalls, dos switches y dos switches WAN en el Site A |
| **Sitio tibio (*warm*)** | Sitio de respaldo con datos al día y servicios en espera | Site B: 10 nodos apagados que se encienden en un DR |
| **NAS** | Almacenamiento en red | `nas-a` y `nas-b` |
| **MinIO / S3** | Almacenamiento de objetos / su protocolo (el de Amazon S3) | Los NAS guardan los respaldos como objetos S3 |
| **Object Lock / WORM** | Bloqueo de versiones: *Write Once, Read Many* | Modo **COMPLIANCE** 7 días: nadie, ni root, borra una copia |
| **restic** | Programa de respaldo con cifrado y deduplicación | En cada equipo con datos, hacia nas-a |
| **LTO** | Cinta magnética de respaldo | Nodo `tape`, apagado salvo al grabar |
| **3-2-1** | 3 copias, 2 medios, 1 fuera del sitio | Producción, NAS (A y B) y cinta |

### Plataforma
| Sigla o nombre | Significado | Uso en el laboratorio |
|---|---|---|
| **GNS3** | Simulador de redes | Proyecto `ACC-Lab`: 67 nodos y 89 enlaces |
| **Docker** | Contenedores | La mayoría de los nodos |
| **QEMU / KVM** | Máquinas virtuales | OPNsense y los puestos Windows |
| **Kit de sede** | Contenedor propio que hace de router de la alcaldía | Equivale al FortiGate 40F del diseño |
| **CD** | Centro de datos | Site A y Site B |

---

## Resumen general

### Tiempo de recuperación (RTO) y pérdida de datos (RPO)
Los objetivos vienen de la Fase 2 (Tabla de servicios) y se aplican en la Fase 5. «Medido» es lo comprobado en las pruebas; «real» es la frecuencia con la que se copian los datos.

| Servicio | RTO de las fases | RTO medido | RPO de las fases | RPO real | Cómo se cumple |
|---|---|---|---|---|---|
| S1 Identidad (AD, login) | 2 h | Sin corte para el usuario (dc2 responde); login web en B a los 69 s | 15 min | Segundos (réplica continua dc1 ↔ dc2) + copia diaria | dc2 siempre encendido en el Site B |
| S2 Portal de trámites | 4 h | 5 s (base restaurada, prueba 4); 69 s en el Site B (prueba 7) | 1 h | 5 min (réplica `portal-db` → `portal-db-b`) | Réplica cada 5 min + copia diaria |
| S3 Archivo digital | 8 h | 69 s en el Site B | 4 h | 15 min | restic cada 15 min; en el DR se restaura desde nas-b |
| S4 Monitoreo (Zabbix) | 8 h | 74 s en el Site B | 24 h | 24 h | Copia diaria de `zbx-db`; nodos en espera en B |
| S5 Mesa de servicio (GLPI) | 8 h | 74 s en el Site B | 4 h | 4 h | Copia cada 4 h de `glpi-db` y `glpi` |
| S6 Respaldos | 24 h | Sin corte (nas-b siempre encendido) | 24 h | Continuo (réplica nas-a → nas-b) | Réplica de MinIO |

- En la pérdida del Site A hay que sumar el aviso del vigía (~3–5 min) y lo que tarde el Director en declarar con `dr-declarar.sh`; aun así todos los servicios quedan muy por debajo de su RTO.
- El retorno (`dr-retorno-a.sh`) no pierde datos: lo registrado en A después de la última réplica sigue en A, y de B solo vuelve lo creado o cambiado allí.
- El histórico de Zabbix generado durante el DR no vuelve a A (RPO de S4 = 24 h, aceptado en la Fase 5).

### Copias de seguridad
**Cómo se hacen:** cada equipo con datos ejecuta **restic** (cifrado y deduplicado) hacia el bucket `respaldos` de **MinIO en `nas-a`** (VLAN 60). El bucket tiene **Object Lock COMPLIANCE de 7 días**: durante ese tiempo nadie, ni el administrador ni root, puede borrar ni cambiar una copia, y la cuenta de restic puede escribir pero no destruir versiones. MinIO **replica de forma continua** cada objeto a `nas-b` (Site B), sin propagar borrados. Cada **7 días** el host enciende `tape`, graba un cartucho desde `nas-b` y lo **vuelve a apagar** (copia fuera de línea). Todo equipo, además, se respalda **a los 5 min de arrancar**, porque el laboratorio suele estar apagado a las 02:00.

| Qué se copia | Nodo | Método | Cada cuánto |
|---|---|---|---|
| Base del portal (a la réplica) | `portal-db` → `portal-db-b` | `pg_dump` / `pg_restore` | 5 min |
| Documentos y base del archivo | `archivo` | restic de `/srv` y `/database` | 15 min |
| Base de la mesa | `glpi-db` | `mariadb-dump` + restic | 4 h |
| Adjuntos y llave de cifrado de GLPI | `glpi` | restic de `/var/glpi` | 4 h |
| Base del portal y de Authelia | `portal-db` | `pg_dumpall` + restic | Diario, 02:00 |
| Directorio completo | `dc1` | `samba-tool domain backup offline` + restic | Diario, 02:00 |
| Base de Zabbix | `zbx-db` | `pg_dumpall` + restic | Diario, 02:00 |
| Escritorios de usuarios | `ts1` | restic de `/home` | Diario, 02:00 |
| Configuración de firewalls, routers, kits y switches | host (`backup-configs.sh`) | Copia completa a `nas-a` (WORM) + copia sin secretos en `configs/` (git) | 24 h (`acc-tareas.timer`) |
| Cartucho de cinta | `nas-b` → `tape` | Copia del repositorio | 7 días |
| Mantenimiento (retención y verificación) | `nas-a` | `restic forget --prune` + `restic check` | Diario, 04:00 |

**Cuánto duran:** se conserva **todo lo de las últimas 24 h, 30 copias diarias, 4 semanales y 12 mensuales** (≈ 1 año). Ninguna versión se puede borrar antes de 7 días (Object Lock). Zabbix avisa si un equipo pasa más tiempo del debido sin respaldo o si no puede comprobarlo.

**Nodos que intervienen:** `portal-db`, `portal-db-b`, `archivo`, `glpi-db`, `glpi`, `dc1`, `zbx-db`, `ts1`, `nas-a`, `nas-b`, `tape`, los firewalls, kits y switches (configuraciones) y el host (temporizador `acc-tareas`). Restaurar: `restaurar-config.sh <equipo>` para configuraciones y `restic restore` desde el NAS para datos.

### Enlaces: sitios, centro de datos y sedes
| Enlace | Cómo se implementa | Capacidad de diseño | Redundancia |
|---|---|---|---|
| Site A ↔ Internet | `isp1` por `wsw-a1` (WAN1, 203.0.113.0/29) e `isp2` por `wsw-a2` (WAN2, 198.51.100.0/29); salida con la VIP CARP | 2 × 600 Mbps | Dos proveedores; el firewall vigila cada gateway cada segundo y pasa a WAN2 |
| Site B ↔ Internet | `isp1` (203.0.113.8/30) e `isp2` (198.51.100.8/30) directos a `fw-b` | 2 × 400 Mbps | Dos proveedores, un solo firewall (Tier I) |
| Site A ↔ Site B | 2 túneles IPsec VTI iniciados por `fw-b` hacia las VIP de A: por ISP1 (172.16.0.0/30, coste 10) y por ISP2 (172.16.0.4/30, coste 20), con OSPF | Fibra de 200 km en el diseño: ≈ 0.98 ms de ida | Si cae un proveedor, OSPF pasa al otro túnel; un vigía relanza los túneles cada minuto. Por aquí viajan la réplica del AD, del portal y de los NAS |
| Sede ↔ centro de datos | 3 túneles IPsec por sede, iniciados por el kit (IKEv2 + NAT-T): A por WAN1 (coste 10), A por WAN2 (20) y Site B (100) | — | OSPF detecta la falla en ≤ 8 s y cambia de túnel; ruta *blackhole* para que lo interno nunca salga sin cifrar |
| Sede ↔ Internet | Enlace local de cada alcaldía: `isp-sedes` (CGNAT 100.64.N.0/30) con la IP pública de la sede anunciada por BGP | 1 enlace local por sede | Independiente de `isp1`/`isp2`: si caen ambos, la sede sigue con Internet (DNS de reserva 1.1.1.1). Si cae el enlace local, la sede queda aislada (Zabbix: Desastre) |
| Sede ↔ sede | No existe | — | Bloqueado y registrado en A y en B (hub-and-spoke) |
| Publicación web | `cloudflared-a` / `-b` abren un túnel QUIC **saliente** a Cloudflare | — | En un DR el DNS de Cloudflare pasa al túnel del Site B |
| Internet simulado | `inet-core` (AS65000) con BGP hacia `isp1` (AS65001), `isp2` (AS65002) e `isp-sedes` (AS65003); salida real por el NAT de GNS3 | — | — |

---

## 1. Qué hace el sistema, en una página

| Funcionalidad | Qué hace | Cómo lo hace |
|---|---|---|
| **Portal ciudadano** | Cualquier persona solicita y consulta trámites desde Internet | FastAPI + PostgreSQL, publicado por Cloudflare Tunnel; sin puertos abiertos en los firewalls |
| **Zona de funcionarios** | Bandeja: tomar, comentar, resolver, rechazar o reabrir trámites; archivo documental | Login único (Authelia) con usuario del AD + **TOTP**, y **horario laboral** por grupo |
| **Directorio (AD)** | Un usuario de la alcaldía sirve para todo: web, escritorios, NAS, puestos | Samba AD (`ad.alcaldia.lab`), dc1 en A y dc2 en B con réplica |
| **Escritorios por usuario** | Cada usuario tiene su escritorio XFCE y su `/home` | xrdp en ts1 (RDP), unido al dominio; horario con ventana explicativa |
| **Puestos unidos al dominio** | Un PC en una sede inicia sesión con la cuenta de la alcaldía | Debian + LightDM (`puesto-01`, `lin-empleado`, `lin-soporte`) y Windows 11 (`win-empleado`, `win-admin`); rol, horario y lugar por unidad del equipo |
| **Gestión de identidades** | TI crea, desactiva y mueve usuarios por web | LAM sobre LDAPS, **solo por VPN WARP**, con MFA; gestores de TI delegados por sede |
| **Alta disponibilidad (Tier II)** | Si cae un firewall, un switch, un proveedor o un camino de energía, el servicio sigue | CARP + pfsync, doble ISP, enlaces dobles (bond) a dos switches, LACP |
| **Sedes** | Cada sede llega al CD por 3 túneles cifrados con conmutación automática | Kit Docker (strongSwan + FRR + nftables + dnsmasq) tras el CGNAT de su proveedor local (`isp-sedes`); OSPF elige el mejor túnel. Si caen los dos ISP del centro de datos, las sedes siguen con Internet |
| **Recuperación ante desastre** | Si se pierde el Site A, vuelven desde el B portal, archivo, login, **Zabbix, GLPI y LAM** (todo en 74 s) | Réplica del portal cada 5 min, archivo cada 15 min, 10 nodos en espera, datos de nas-b, DNS y WARP conmutables. Un vigía avisa a los 3 min de perder el Site A; el Director declara con `dr-declarar.sh` (llama a `dr-activar-b.sh`); el retorno (`dr-retorno-a.sh`) solo lleva lo cambiado en B |
| **Monitoreo y alertas** | Ver el estado de la red y recibir correos cuando algo falla | Zabbix 7 (40 hosts y 9 de B en DR, mapa, SLA, capacidad) + **correo real a TI, Soporte y administrador (P1/P2)** + ticket automático en GLPI |
| **Mesa de servicio** | El personal reporta incidencias; TI las atiende; las caídas abren tickets solas | GLPI 11 en `mesa.evervc.dev`, login único con el AD (perfil según grupo); Zabbix abre y resuelve tickets por la API |
| **Respaldos** | Copias cifradas (archivo cada 15 min; GLPI cada 4 h; el resto diario), inmutables, en otro sitio y fuera de línea | restic → NAS con Object Lock **COMPLIANCE** → réplica a nas-b → cinta simulada |
| **Sala simulada (energía y ambiente)** | Ver y alertar UPS, generador, temperatura y humedad que GNS3 no emula | `scripts/sensores.py` (servicio `acc-sensores`) envía cada minuto las lecturas de diseño de la Fase 3 a Zabbix; escenarios inyectables (corte, falla del generador, calor…) con los umbrales de la Tabla 13 |
| **Detección de intrusiones con bloqueo automático** | Detectar escaneos y ataques desde Internet y bloquear la IP en ≈ 1 min (no es IPS en línea) | Suricata (ET Open) en las WAN de los 3 firewalls; la IP atacante se bloquea 1 h; alerta en Zabbix y ticket en GLPI |
| **Acceso remoto de TI** | Administrar desde casa de forma segura | Cloudflare Zero Trust + **WARP**, solo para los correos autorizados |

---

## 2. Servicios expuestos y rutas

### Públicos (Internet → Cloudflare → túnel → nginx-dmz)
| URL                                      | Qué es                                                                                       | Protección                                                                                                                                                                                           |
| ---------------------------------------- | -------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `https://portal.evervc.dev/`             | Portal ciudadano: inicio, `POST /solicitar`, `GET /consulta?folio=...`                       | Pública                                                                                                                                                                                              |
| `https://portal.evervc.dev/reportar`     | Reporte ciudadano de fallas → **ticket P4 en GLPI** (folio `R-…` consultable en `/consulta`) | Pública (campo trampa, máx. 20 reportes/min)                                                                                                                                                         |
| `https://portal.evervc.dev/funcionarios` | Bandeja de trámites y `POST /funcionarios/atender`                                           | Authelia (AD + TOTP), grupos `funcionarios` o `acceso-24h`, **horario** (gate)                                                                                                                       |
| `https://archivo.evervc.dev/`            | Archivo documental (filebrowser), carpeta por usuario                                        | Authelia + horario; usuario por cabecera `Remote-User`                                                                                                                                               |
| `https://auth.evervc.dev/`               | Login único (Authelia): contraseña del AD + TOTP; 3 fallos ⇒ bloqueo de 5 min                | —                                                                                                                                                                                                    |
| `https://monitor.evervc.dev/`            | Zabbix (mapa, problemas, gráficas)                                                           | **Cloudflare Access** (PIN al correo del equipo TI) + login de Zabbix                                                                                                                                |
| `https://mesa.evervc.dev/`               | Mesa de servicio GLPI: el personal abre tickets (vista Helpdesk); TI los atiende             | Authelia (AD + TOTP) + horario; GLPI entra solo con la cabecera `Remote-User` (SSO). Perfil: `mesa-tecnicos` → Technician, `mesa-admins` → Admin, resto → Self-Service. `/apirest.php` cerrado (403) |

### Solo con WARP (VPN de Cloudflare, correos autorizados)
| Destino                  | Qué es                                                                       |
| ------------------------ | ---------------------------------------------------------------------------- |
| `https://lam.evervc.dev` | LAM: gestión de usuarios (grupo `gestores-identidad` o Domain Admins, + MFA) |
| `https://lam.evervc.dev/accesos` | Horarios y accesos de emergencia (gate): `rol-admin` cambia el horario de los grupos y da emergencias de hasta 72 h; `rol-ti` solo emergencias de hasta 4 h para `rol-soporte` (+ MFA) |
| RDP a `10.10.20.40`      | Escritorio XFCE propio (ts1)                                                 |

### Internos (dentro del laboratorio)
| Servicio                    | Dirección                                                                                                                                                     |
| --------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| DNS/Kerberos/LDAP(S)        | dc1 `10.10.20.10`, dc2 `10.20.20.10`                                                                                                                          |
| IDS de los firewalls        | *Servicios → Detección de intrusiones* en la GUI de cada firewall (alertas); IP bloqueadas: `pfctl -t ACC_IDS_BLOQUEO -T show`; liberar una: `-T delete <IP>` (cierra también el problema de Zabbix en < 1 min) |
| GUI y SSH de los firewalls  | Solo desde GESTION/ADMIN: `https://10.10.40.2`, `.3` y `https://10.20.40.1`; SSH **solo con clave** (`scripts/fw.sh`)                                         |
| Consola de los NAS          | nas-a `http://10.10.60.10:9001`, nas-b `10.20.60.10:9001` (grupo `nas-admins` del AD)                                                                         |
| API de GLPI                 | `http://10.10.20.31/apirest.php`, solo desde la VLAN SERVIDORES (la usa Zabbix). Cuenta local de emergencia `glpi` (contraseña `GLPI_ADMIN_PASS` del `.env`)  |

---

## 3. Zonas de red: quién está en cada una y qué ofrece

### Direccionamiento IP y VLAN por zona
Formato **10.S.V.E**: S = sitio (10 Site A, 20 Site B, 100 sedes), V = VLAN (en las sedes, el número de sede), E = equipo. Ejemplo: `10.20.30.10` es el equipo 10 de la DMZ del Site B.

| VLAN | Zona | Site A | Site B | Puerta de enlace | Qué contiene | Por qué así |
|---|---|---|---|---|---|---|
| 10 | GESTION | 10.10.10.0/24 | 10.20.10.0/24 | `.1` (fw-a1 `.2`, fw-a2 `.3`) | Gestión de switches y entrada de emergencia a los firewalls | Si un servidor o un usuario se ve comprometido, no llega a la gestión de los equipos de red |
| 20 | SERVIDORES | 10.10.20.0/24 | 10.20.20.0/24 | `.1` | Servicios y bases de datos | Los datos quedan detrás del firewall: solo entran los puertos publicados |
| 30 | DMZ | 10.10.30.0/24 | 10.20.30.0/24 | `.1` | `nginx-dmz` y `cloudflared` | Es lo más expuesto: si cae, el atacante no llega a bases, AD ni NAS |
| 40 | ADMINISTRACION | 10.10.40.0/24 | 10.20.40.0/24 | `.1` | PC del personal de TI (`adm-pc`) | Única zona con acceso total; separada para que solo TI administre |
| 50 | USUARIOS | 10.10.50.0/24 | No existe | `.1` | Puestos internos (DHCP .100–.199) | Un equipo infectado no alcanza bases de datos ni la administración. En B no hay personal fijo (sitio de recuperación Tier I) |
| 60 | RESPALDO | 10.10.60.0/24 | 10.20.60.0/24 | `.1` | `nas-a`, `nas-b`, `tape` | Ni los servidores ni los usuarios llegan a la consola del NAS: un ransomware no destruye las copias |
| 99 | PFSYNC | 10.10.99.0/29 | No existe | — | Cable directo fw-a1 ↔ fw-a2 | La sincronía del par CARP no depende de los switches |
| 999 | Aparcamiento | — | — | — | Puertos libres de los switches | Un cable conectado a un puerto libre no da acceso a nada |
| — | Sede N | 10.100.N.0/24 | — | `.1` (kit) | PC de la alcaldía (DHCP .100–.199) | Una /24 por sede: hasta 255 sedes (139 hoy, 190 en el crecimiento) sin cambiar el plan |

**Por qué este diseño:**
- **Mismo número de VLAN y mismo último octeto en los dos sitios** (`10.10.20.22` ↔ `10.20.20.22`): en un DR los servicios cambian solo el segundo octeto y las reglas son espejo.
- **El tercer octeto es la VLAN:** con ver la IP se sabe la zona.
- **/24 por zona:** caben 254 equipos (H = 2^(32−n) − 2), de sobra para cada VLAN y cada sede.
- **/29 en las WAN del Site A:** caben 6 (proveedor, fw-a1, fw-a2 y la VIP); **/30 en túneles y enlaces punto a punto:** caben 2.
- **Redes reservadas para documentación** como «públicas» (203.0.113.0/24, 198.51.100.0/24, 192.0.2.0/24) y **100.64.0.0/10** (rango oficial de CGNAT, RFC 6598) para las sedes: no chocan con Internet real.
- Toda comunicación entre zonas pasa por el firewall: mínimo privilegio y registro de lo bloqueado.

| Otros bloques | Uso |
|---|---|
| 172.16.0.0/30 y .4/30 | Túneles A↔B (por ISP1 y por ISP2) |
| 172.16.N.0/30, .4/30, .8/30 | Túneles de la sede N: A por WAN1, A por WAN2, Site B |
| 203.0.113.0/29 · 198.51.100.0/29 | WAN1 y WAN2 del Site A (`.4` = VIP CARP) |
| 203.0.113.8/30 · 198.51.100.8/30 | WAN1 y WAN2 del Site B (`.10` = fw-b) |
| 192.0.2.0/30, .4/30, .8/30 | Tránsito de `inet-core` con `isp1`, `isp2` e `isp-sedes` |
| 100.64.N.0/30 | CGNAT de la sede N (`.1` isp-sedes, `.2` kit) |
| 203.0.113.251 · 198.51.100.252 · 203.0.113.253 | IP públicas de las sedes 1, 2 y 3 |

### Enlaces troncales (802.1Q)
Un **troncal** lleva varias VLAN por el mismo cable; cada trama va marcada con su número de VLAN (802.1Q). Un puerto de **acceso** lleva una sola VLAN y el equipo conectado no sabe que existe. En el laboratorio hay **4 troncales**, todos en los centros de datos (3 en el Site A y 1 en el Site B):

| Troncal | Dónde (puertos) | VLAN que pasan | Función y por qué |
|---|---|---|---|
| fw-a1 ↔ sw-a1 | `vtnet2` de fw-a1 ↔ `eth1` de sw-a1 | 10, 20, 30, 40, 50, 60 | El firewall es la puerta de enlace de **todas** las zonas: recibe cada VLAN en una subinterfaz (`vlan0.20`, `vlan0.30`, …) y filtra el tráfico **entre** zonas. Camino de energía A |
| fw-a2 ↔ sw-a2 | `vtnet2` de fw-a2 ↔ `eth1` de sw-a2 | 10, 20, 30, 40, 50, 60 | Igual que el anterior, por el camino de energía B: si cae fw-a1 o sw-a1, fw-a2 atiende todas las VLAN con las mismas VIP (CARP) |
| sw-a1 ↔ sw-a2 (`isl`) | `eth14` + `eth15` de cada switch, agregados con **LACP** | 10, 20, 30, 40, 50, 60 | Une los dos caminos: un servidor conectado por sw-a2 llega al firewall maestro (fw-a1, por sw-a1), y los anuncios CARP de cada VLAN llegan al otro firewall. Son dos cables, así que si uno falla el troncal sigue |
| fw-b ↔ sw-b1 | `eth1` de sw-b1 | 10, 20, 30, 40, 60 | Puerta de enlace de las zonas del Site B. **No lleva la 50**, porque el Site B (Tier I, recuperación) no tiene usuarios internos. Un solo troncal: sin redundancia, como corresponde a Tier I |

**VLAN que no pasan por ningún troncal, a propósito:**
- **99 (PFSYNC):** va por un **cable directo** fw-a1 ↔ fw-a2 (`vtnet3`), sin switch, para que la sincronía del par no dependa de sw-a1 ni de sw-a2.
- **999 (aparcamiento):** solo en los puertos libres. No está en ningún troncal, así que un equipo conectado ahí no llega a ningún sitio.

**Enlaces que no son troncales:**
- **Servidores del Site A:** dos puertos de **acceso** (uno en sw-a1 y otro en sw-a2, en su VLAN), unidos en el servidor como *bond* activo-respaldo. Es redundancia, no troncal: cada servidor pertenece a una sola VLAN.
- **`wsw-a1` y `wsw-a2`:** switches del lado del proveedor, **sin VLAN**. Unen al proveedor con los dos firewalls (WAN1 en `wsw-a1`, WAN2 en `wsw-a2`) para que compartan la VIP de la WAN.
- **Sedes:** `sw-sede-0N` es plano (sin VLAN): una sola red `10.100.N.0/24` detrás del kit.
- **Túneles IPsec:** no son troncales; transportan tráfico enrutado (capa 3) entre sitios y sedes, y el firewall lo filtra por zona.

> Toda comunicación **entre** zonas pasa por el firewall del sitio (gateway `.1`; en A es la VIP CARP) y lo no permitido se bloquea y se registra. **Dentro** de una misma VLAN el tráfico no pasa por el firewall.
> Site A = `10.10.<VLAN>.0/24`, Site B = `10.20.<VLAN>.0/24`.

| Zona (VLAN) | Site A | Site B | Para qué |
|---|---|---|---|
| **Internet / WAN** | `isp1`, `isp2` → `wsw-a1`, `wsw-a2` → fw-a1/a2 (VIP `203.0.113.4`, `198.51.100.4`) | `isp1`, `isp2` → fw-b (`203.0.113.10`, `198.51.100.10`) | Salida y túneles IPsec. Ningún servicio publicado. Suricata escucha aquí |
| **DMZ (30)** | `nginx-dmz` .10, `cloudflared-a` .11 | `nginx-dmz-b` .10, `cloudflared-b` .11 | Única entrada web desde Internet |
| **SERVIDORES (20)** | `dc1`, `authelia`, `gate`, `portal`, `portal-db`, `archivo`, `zbx-server`, `zbx-web`, `zbx-db`, `glpi`, `glpi-db`, `ts1`, `lam` | `dc2`, `portal-db-b`; en espera: `portal-b`, `authelia-b`, `gate-b`, `archivo-b`, `zbx-server-b`, `zbx-web-b`, `zbx-db-b`, `glpi-b`, `glpi-db-b`, `lam-b` | Servicios y bases de datos |
| **RESPALDO (60)** | `nas-a` .10 | `nas-b` .10, `tape` .20 (apagada) | Copias inmutables y cinta |
| **ADMIN (40)** | `adm-pc` .50 | `adm-pc-b` .50 | Equipos del personal de TI |
| **GESTION (10)** | `sw-a1` .11, `sw-a2` .12, IP de los firewalls (.2, .3) | `sw-b1` .11, fw-b (.1) | Gestión de equipos de red |
| **USUARIOS (50)** | `usr-pc`, `pc-gui` (DHCP) | no existe | Puestos internos del Site A |
| **Sedes** (`10.100.N.0/24`) | `kit-sede-0N`, `sw-sede-0N`, `pc-0N-a/b`; en la sede 1, `puesto-01` | — | Spokes: llegan por IPsec a A y a B; Internet por `isp-sedes` |
| **PFSYNC / VTI** | fw-a1 ↔ fw-a2; `172.16.x.x` | `172.16.x.x` | Sincronía del par CARP; túneles A↔B y sedes |

### DMZ (VLAN 30)
Solo tiene **dos equipos por sitio** y no guarda datos:

| Equipo | Qué hace |
|---|---|
| `cloudflared-a` / `-b` | **Abre hacia fuera** el túnel QUIC a Cloudflare: por él entra el tráfico web, sin abrir puertos. El de A también es la salida de los clientes **WARP** |
| `nginx-dmz` / `-b` | Proxy inverso: recibe el nombre pedido, exige login y horario cuando toca, y reenvía al servidor interno |

| Nombre                            | nginx-dmz lo envía a | Control previo                             |
| --------------------------------- | -------------------- | ------------------------------------------ |
| `portal.evervc.dev`               | `portal:8000`        | Público; `/funcionarios` con MFA + horario |
| `archivo.evervc.dev`              | `archivo:80`         | MFA + horario                              |
| `auth.evervc.dev`                 | `authelia:9091`      | Es el propio login                         |
| `mesa.evervc.dev`                 | `glpi:80`            | MFA + horario; `/apirest.php` cerrada      |
| `monitor.evervc.dev`              | `zbx-web:8080`       | Cloudflare Access + login de Zabbix        |
| `lam.evervc.dev` (443, solo WARP) | `lam:80`             | MFA + login de LAM                         |

En el Site B, `nginx-dmz-b` solo entra en juego en un DR (los seis nombres). El portal, el archivo y GLPI **no están en la DMZ**: viven en SERVIDORES y la DMZ solo los expone.

### SERVIDORES (VLAN 20)
| Función | Equipos (A) | Servicio y puerto |
|---|---|---|
| Identidad | `dc1` (y `dc2` en B) | DNS 53, Kerberos 88, LDAP/LDAPS 389/636, SMB 445 |
| Acceso web | `authelia`, `gate` | SSO + TOTP 9091; horario 9200 |
| Portal | `portal`, `portal-db` | 8000; PostgreSQL 5432 |
| Archivo | `archivo` | 80 |
| Mesa de servicio | `glpi`, `glpi-db` | 80; MariaDB 3306 |
| Monitoreo | `zbx-server`, `zbx-web`, `zbx-db` | 10051; 8080; 5432 |
| Escritorios | `ts1` | RDP 3389 |
| Gestión de cuentas | `lam` | 80 (publicado solo por WARP) |

### Otras zonas
- **RESPALDO:** S3 de MinIO en 9000 y consola en 9001. `nas-a` replica a `nas-b`; `tape` solo se enciende para grabar.
- **ADMIN:** única zona con acceso total; desde ella se entra por SSH (clave) y GUI a los firewalls.
- **GESTION:** gestión de switches y vía de emergencia a los firewalls (`GESTION=1 scripts/fw.sh`).
- **Sedes:** el kit da DHCP, NAT a Internet local y 3 túneles. Las sedes no se ven entre sí.

### Quién puede hablar con quién
| Origen | Permitido | Bloqueado |
|---|---|---|
| Internet | IKE/ESP desde las sedes y el otro sitio; la web entra por Cloudflare | Todo lo demás |
| DMZ | SERVIDORES: 80, 443, 8000, 8080, 9091, 9200 y DNS (también a B); Internet; `cloudflared-a` → `ts1` RDP | LDAP, bases de datos, NAS, ADMIN, GESTION |
| SERVIDORES | Internet, el otro sitio y GESTION; `zbx-server` → todo; NAS en 9000 | DMZ, ADMIN, consola del NAS |
| USUARIOS | DNS y AD (dc1/dc2); `ts1` RDP; Internet | Portal, archivo, GLPI y LAM directos (se usan por la URL pública, con MFA); bases de datos, NAS, ADMIN, GESTION |
| Sedes | AD (dc1/dc2), DNS y RDP, ping a SERVIDORES; Internet por su ISP | Portal interno, NAS, ADMIN, GESTION, DMZ, otras sedes |
| RESPALDO | AD, Internet y el otro sitio | Resto |
| GESTION | Todo menos ADMIN | ADMIN |
| ADMIN | Todo | — |
| WARP (TI) | `lam.evervc.dev` y RDP a `ts1` | El resto de `10.x` (política de Gateway) |

### Identidad entre la DMZ y los servicios
`portal`, `archivo` y GLPI confían en el usuario que les pasa nginx-dmz, y **solo** en él (cerrado el 23/11): el portal exige un secreto compartido, el archivo lee el usuario de una cabecera de nombre secreto y GLPI comprueba la IP. Sin el secreto, nadie entra (falla cerrado). `test-zones.sh` prueba 55 flujos y dos intentos de suplantación desde `ts1`.

### Puntos débiles conocidos de la segmentación
- La DMZ alcanza los puertos publicados en **toda** la VLAN SERVIDORES, no servidor por servidor.
- Los servidores comparten VLAN, incluido `ts1`: entre ellos no filtra el firewall. Desde `ts1` se ven las páginas de login de LAM, GLPI y Zabbix sin pasar por el MFA (cada una pide su propio usuario).

---

## 4. Qué hace cada nodo

### Borde e Internet simulado
| Nodo | Función |
|---|---|
| `internet-real` | NAT de GNS3: salida real a Internet (Cloudflare, actualizaciones) |
| `inet-core` | «Internet» del laboratorio (AS65000): enruta por BGP entre `isp1`, `isp2`, `isp-sedes` y la salida real |
| `isp1`, `isp2` | Proveedores 1 y 2 del centro de datos (AS65001 y AS65002): WAN1 y WAN2 de los Site A y B |
| `isp-sedes` | Proveedores locales de las alcaldías (AS65003): **CGNAT** a las 3 sedes y anuncio por BGP de su IP pública. Independiente de `isp1`/`isp2`: si ambos caen, las sedes siguen con Internet |
| `atacante-ext` | Equipo hostil en Internet para las pruebas de hacking (nmap, hydra) |

### Site A (Tier II) — red `10.10.0.0/16`
| Nodo | IP | Función |
|---|---|---|
| `fw-a1`, `fw-a2` | VIP `.1`, `.2`/`.3` en cada VLAN | OPNsense en **CARP** (maestro/respaldo): firewall, NAT, IPsec/VTI, OSPF, DHCP |
| `wsw-a1`, `wsw-a2` | — | Switches WAN (camino de energía A / B) |
| `sw-a1`, `sw-a2` | gestión `10.10.10.11/.12` | Switches de acceso OVS con VLAN y LACP entre ellos; cada servidor va a los dos |
| `dc1` | `10.10.20.10` | Samba AD DC principal + DNS |
| `authelia` | `10.10.20.11` | Login único con TOTP y regulación de fuerza bruta |
| `gate` | `10.10.20.13` | Política de **horario laboral** por grupo para la web (pregunta a Authelia y al AD) |
| `portal` / `portal-db` | `10.10.20.20` / `.22` | Portal ciudadano y su PostgreSQL (con el esquema de Authelia) |
| `archivo` | `10.10.20.21` | Archivo documental (filebrowser) |
| `zbx-server`, `zbx-web`, `zbx-db` | `.30`, `.33`, `.34` | Monitoreo Zabbix |
| `glpi` / `glpi-db` | `10.10.20.31` / `.35` | Mesa de servicio GLPI 11 y su MariaDB 11.4 |
| `ts1` | `10.10.20.40` | Escritorios XFCE por RDP, `/home` por usuario |
| `lam` | `10.10.20.50` | Gestión de identidades (LDAP Account Manager) |
| `nginx-dmz` / `cloudflared-a` | `10.10.30.10` / `.11` | Proxy inverso de la DMZ / conector Cloudflare Tunnel y WARP (QUIC) |
| `nas-a` | `10.10.60.10` | NAS de respaldo (MinIO, WORM COMPLIANCE 7 días) |
| `adm-pc` | `10.10.40.50` | PC del personal de TI (VLAN ADMIN): punto de administración |
| `usr-pc`, `pc-gui` | VLAN 50 (DHCP) | Usuarios internos (`pc-gui` con escritorio gráfico, consola VNC) |

### Site B (Tier I, DR en caliente) — red `10.20.0.0/16`
| Nodo | Función |
|---|---|
| `fw-b` | OPNsense único (`10.20.x.1`) |
| `sw-b1` | Único switch (OVS, 24 puertos; Tier I, sin redundancia) |
| `dc2` | Segundo DC (réplica del AD, DNS secundario) |
| `portal-db-b` | Réplica de la BD del portal (copia cada 5 min; RPO de la Fase 2: 1 h) |
| `portal-b`, `authelia-b`, `gate-b`, `archivo-b`, `zbx-*-b`, `glpi-b`, `glpi-db-b`, `lam-b` | **Apagados en espera**: se encienden solo en un DR (`espera-b.sh` los apaga tras *Start all*) |
| `nginx-dmz-b`, `cloudflared-b` | DMZ y túnel del Site B (siempre conectado, sin tráfico hasta el DR) |
| `nas-b` | Copia replicada de los respaldos |
| `tape` | Cinta LTO simulada: **apagada** (fuera de línea); al encenderla graba un cartucho. La tarea semanal la enciende, graba y la apaga sola |
| `adm-pc-b` | PC de administración del Site B |

### Sedes (`10.100.N.0/24`, N = 1..3)
| Nodo | Función |
|---|---|
| `kit-sede-0N` | Router de la sede (equivale al FortiGate 40F): 3 túneles (A-WAN1, A-WAN2, B), OSPF, DHCP, NAT a Internet local, filtro hacia la gestión del CD |
| `sw-sede-0N` | Switch de la sede (16 puertos, 12 libres) |
| `pc-0N-a`, `pc-0N-b` | PC de funcionarios (DHCP del kit; DNS dc1, dc2 y 1.1.1.1 de reserva) |
| `puesto-01` | Puesto Linux **unido al dominio** con login gráfico (Sede 1, consola VNC) |

---

## 5. Pruebas manuales y respuesta esperada del centro de datos

> Cómo provocar fallos en la GUI de GNS3:
> - **Apagar un equipo:** clic derecho → *Stop*, o *Suspend* para un corte instantáneo.
> - **Quitar un enlace:** clic derecho sobre el cable → *Suspend*; *Resume* lo restablece. **No lo borres.**
>
> Observa el efecto en `https://monitor.evervc.dev`, en `https://mesa.evervc.dev` (tickets) y en el correo del equipo, y confírmalo con `bash scripts/lab-check.sh` al terminar.
> El plan oficial de la defensa son **7 pruebas** (6 mínimas de la guía + pérdida total del Site A): `../Fases-entregables/guia-defensa-25min.md`. Esta tabla es el catálogo ampliado.

| # | Qué haces | Qué debe pasar | Tiempo medido |
|---|---|---|---|
| 1 | *Suspend* de `fw-a1` | `fw-a2` toma las 8 VIP (CARP); Internet y portal siguen. Las sedes renegocian sus túneles. Al volver, `fw-a1` recupera el rol | portal ≈ 1 s · ADMIN ≈ 3 s · sedes ≈ 23 s |
| 2 | *Suspend* del cable `isp1` ↔ `wsw-a1` (WAN1 del Site A) | La salida pasa a WAN2 (ISP2); los túneles de las sedes pasan a A-WAN2; cloudflared reconecta | portal ≈ 7 s · sedes ≈ 6 s · ADMIN ≈ 3 s |
| 3 | *Suspend* de `fw-a1` + `sw-a1` + `wsw-a1` (corte de la PDU A) | Todo sigue por el camino B (bond de los servidores a `sw-a2`, `fw-a2` maestro) | portal ≈ 1 s · sedes ≈ 23 s |
| 4 | *Stop* de `sw-a2` | Servicios sin corte (bond por `sw-a1`). Zabbix: «sw-a2 Unavailable» por correo; «RESUELTO» al volver | alerta < 1 min |
| 5 | *Stop* de `portal` | `portal.evervc.dev` da error; Zabbix alerta «servicio Portal caído». Al arrancarlo vuelve solo | alerta < 1 min |
| 6 | *Stop* de `dc1` | Los usuarios siguen entrando: Authelia, ts1 y las sedes usan **dc2**. Zabbix alerta | sin corte para el usuario |
| 7 | *Suspend* del cable `kit-sede-02` ↔ `isp-sedes` (WAN de la sede) | Zabbix: túneles WAN1/WAN2 caídos y «Sede 2 AISLADA» (Disaster). Al volver, el kit reconecta solo | alerta ≈ 1 min · reconexión ≈ 10 s |
| 8 | *Stop* de `fw-a1` **y** `fw-a2` (el Site A sin firewalls) | Las sedes siguen funcionando por el **túnel al Site B** con dc2. El portal cae hasta activar el DR (prueba 14). Al volver, los túneles a A se restablecen solos | sedes ≈ 7 s |
| 9 | Login en `archivo.evervc.dev` con `ana.funcionaria` fuera de horario (fines de semana, o lunes a viernes fuera de 07:00–19:00) | Página explicando el motivo del rechazo | — |
| 10 | Login en `puesto-01` (consola VNC) con `ana.funcionaria` fuera de horario | Ventana con el motivo y cierre de sesión; con `tecnico.soporte` (`acceso-24h`) entra | — |
| 11 | 4 contraseñas falsas seguidas en `auth.evervc.dev` | Bloqueo de 5 min, incluso con la contraseña correcta | — |
| 12 | Desde `pc-01-a`: `nc -z -w3 10.100.2.1 53` o `nc -z -w3 10.10.40.2 443` | Bloqueado: ni otras sedes ni la gestión del CD son alcanzables | — |
| 13 | Crear un usuario en LAM (con WARP), dentro de `Sede-02` | Puede iniciar sesión en el portal (TOTP), en ts1 y en `puesto-01`; un gestor de sede no puede darle `acceso-24h` | — |
| 14 | **Pérdida del Site A**: *Stop* de `wsw-a1` y `wsw-a2` (o de todo el Site A) → a los ~4 min llega el correo del vigía → `bash scripts/dr-declarar.sh` (escribir `DECLARO`) | El portal vuelve **servido por el Site B** («Site B» en la portada), con los trámites anteriores. También `monitor`, `mesa` y `lam`. Retorno: `bash scripts/dr-retorno-a.sh` | portal ≈ 69 s · todo 74 s |
| 15 | `bash scripts/tareas.sh ahora cinta` (o encender `tape` a mano) | Enciende `tape`, graba un cartucho con todos los respaldos (`/data/cartuchos/registro.log`) y lo **apaga** solo | ≈ 1 min en total |
| 16 | *Stop* de `lam` (o de cualquier servidor) y luego *Start* | Zabbix abre un **ticket en GLPI** (`mesa.evervc.dev`, categoría «Infraestructura», asignado a `zabbix`, prioridad y SLA según la severidad: aquí P1). Al volver, el ticket pasa a **Resuelto** con la solución automática. En Zabbix, el problema tiene el enlace «Ticket GLPI #N» | ticket ≈ 60 s · cierre < 1 min |
| 17 | Entrar a `mesa.evervc.dev` con `ana.funcionaria` y con `tecnico.soporte` | Ana ve la vista simple (crear/seguir sus tickets); el técnico ve la vista completa con todos los tickets. Ninguno escribe contraseña en GLPI (SSO) | — |
| 18 | Desde `atacante-ext`: `nmap -Pn -sS -p 22,1433,1521,3306,5432,5900-5905 203.0.113.4` | Suricata alerta («ET SCAN…»); en < 1 min la IP 198.18.0.66 queda **bloqueada 1 h** en las WAN; Zabbix: «IDS detectó un ataque» (Media, P2) → **ticket en GLPI**. Para liberar al atacante (y cerrar el problema de Zabbix en < 1 min): `pfctl -t ACC_IDS_BLOQUEO -T delete 198.18.0.66` en el firewall | bloqueo ≈ 40 s · ticket ≈ 1 min |
| 19 | En `https://portal.evervc.dev/reportar` enviar un reporte; repetir con `glpi` apagado y luego encenderlo | Folio `R-…` y **ticket P4** (prioridad Baja, categoría «Portal ciudadano») en GLPI. Con GLPI caído: «Pendiente de registro» y se registra solo al volver | ticket inmediato · pendiente < 5 min tras volver |
| 20 | *Stop* de `portal` y `dc1` 3 min, luego *Start* y `bash scripts/sla-informe.sh` | En Zabbix (*Servicios*) S2 en problema y **S1 OK** (dc2). El informe descuenta los minutos de S2 del margen del mes (4 h 22 min) y sigue «cumple» | — |
| 21 | `python3 scripts/sensores.py a corte` (y luego `a normal`) | Zabbix: «UPS A/B en baterías» (**P1**, ticket) → a los ~20 s arranca el generador: «en baterías» se resuelve y queda «alimentado por el generador» (P3) | P1 → resuelto en < 1 min |
| 22 | `python3 scripts/sensores.py b generador-falla` (y luego `b normal`) | «Generador: falla de arranque» (P2) + «UPS B1 en baterías» (P1); la autonomía baja de 7,9 min y a < 2 min salta **«aplicar P-E»** (desastre). Es el disparador del procedimiento P-E / prueba 14 | ≈ 6 min hasta P-E |
| 23 | `python3 scripts/sensores.py a calor` / `a humedad` / `a sobrecarga` | > 27 °C → P2 (en ~4 min) · 85 % HR → P3 · 4,6 kW + UPS B fuera de servicio → UPS A > 80 % (P2) y aviso de capacidad | — |
| 24 | `python3 scripts/prueba-carga.py 133 60` (estrés) o `python3 scripts/prueba-carga.py 267 120 10` (realista) | 100 % de respuestas correctas; realista p95 ≈ 0,2 s. Borrar después: `delete from tramites where nombre='PRUEBA DE CARGA'` en portal-db | 157 pet/s (estrés) |
| 25 | Romper fw-b (p. ej. borrar reglas en su GUI) y `bash scripts/restaurar-config.sh fw-b` | Restaura el `config.xml` de la última copia del NAS (WORM); si SSH por ADMIN no responde, entra por la VLAN GESTION. El Site B vuelve | ≈ 15–20 s |

Pruebas automáticas equivalentes: `scripts/test-zones.sh` (55 flujos + suplantación), `scripts/f10-sonda.sh` (mide cortes) y `scripts/lab-check.sh` (estado general).

---

## 6. Cómo funcionan los sistemas (por dentro)

- **Login y horario web:**
  1. nginx-dmz pregunta a `gate` (`auth_request`) en cada petición protegida.
  2. `gate` consulta a Authelia si hay sesión con MFA.
  3. Lee los grupos y la política del AD (editable en `lam.evervc.dev/accesos`): `funcionarios` y `rol-soporte` de lunes a viernes de 07:00 a 19:00; `rol-admin`, `rol-ti` y `acceso-24h` siempre.
  4. Fuera de horario devuelve una página con el motivo; en ts1 y en los puestos lo hace `horario.sh` con una ventana.
- **Portal:**
  - FastAPI genera un folio (`AAAAMMDD-XXXXXX`) y lo guarda en `portal-db`.
  - `/funcionarios` recibe el usuario por la cabecera `Remote-User` que pone nginx tras el login.
  - `/reportar` guarda el reporte en `portal-db` (tabla `reportes`) y abre un ticket P4 en GLPI con la cuenta de servicio `portal` (Self-Service). Si GLPI no responde (caída o DR en el Site B) queda pendiente y se reintenta cada 5 min; en un DR el ticket se abre en el GLPI de B y `dr-retorno-a.sh` lo registra en el de A (probado).
  - Trámites: Recibido → En proceso → Resuelto o Rechazado (con motivo), con historial; el ciudadano ve quién lo atiende y los comentarios.
- **Túneles entre sitios (A↔B):** dos IPsec VTI (ISP1 coste 10, ISP2 coste 20) con OSPF. Los inicia fw-b; un vigía (cron cada minuto) relanza los que no tengan SA.
- **Túneles de sede:**
  - Cada kit **inicia** 3 túneles IKEv2 (atraviesan el CGNAT con NAT-T) hacia la VIP de A por WAN1 (coste 10), por WAN2 (coste 20) y hacia B (coste 100).
  - OSPF elige el de menor coste.
  - Si no hay túnel, una ruta *blackhole* impide que el tráfico interno salga a Internet.
  - Un vigilante relanza los túneles caídos cada 30 s.
- **Réplica y DR:**
  - `portal-db-b` copia la BD de A cada 5 min (`pg_dump`/`pg_restore`; si falla, reintenta a los 5 min).
  - En un DR se marca `DR-ACTIVO` para que no la pise, y Cloudflare pasa a apuntar al túnel B.
  - El AD replica en continuo (DRS).
- **Respaldos:**
  - restic cifra y deduplica. **Cada 15 min**: archivo. **Cada 4 h** (RPO de la Fase 2): MariaDB de GLPI y `/var/glpi` (llave de cifrado y adjuntos). **Cada noche a las 02:00**: homes de ts1, BD del portal, AD y BD de Zabbix. Todos, además, a los 5 min de arrancar.
  - Retención: 24 h completas + 30 diarias + 4 semanales + 12 mensuales.
  - Destino: nas-a, con versiones bloqueadas 7 días (ni root las borra), replicado a nas-b y copiable a cinta.
  - La cuenta de restic puede escribir, pero no destruir versiones.
- **Monitoreo:**
  - Zabbix hace ping a todo cada 20 s y comprueba puertos y servicios.
  - Lee por SNMP el estado de los túneles y OSPF de los kits.
  - Lee la antigüedad de la réplica (ODBC), la de los respaldos (restic, solo lectura) y la ocupación del NAS.
  - En P1 y P2 envía **correo real a los responsables** (`avisos-setup.sh`, según el rol del AD), de problema y de «RESUELTO», agrupado y con reintento sin Internet. En un DR, `SITIO=B avisos-setup.sh` configura el Zabbix del Site B.
  - Capacidad: enlaces > 70 %, proveedores, CPU, memoria, puertos del núcleo y réplica del AD (`capacidad.py` y los firewalls).
  - **SLA mensual** por servicio (S1–S6, objetivos de la Tabla 4 de la Fase 4): informe con `bash scripts/sla-informe.sh` o en *Servicios → Informe de SLA*. S1 solo cuenta como caído si caen dc1 **y** dc2.
  - Desde severidad *Advertencia*, un webhook abre un ticket en GLPI (guarda su n.º como etiqueta del evento), añade seguimientos y lo resuelve al recuperarse.
- **Mesa de servicio (GLPI):**
  - nginx-dmz pasa el usuario autenticado (Authelia + horario) en `Remote-User`; Apache en `glpi` **descarta esa cabecera** si no viene de nginx-dmz (nadie de la VLAN puede suplantar).
  - GLPI crea al usuario la primera vez con sus datos del AD (LDAPS a dc1, réplica dc2) y le asigna el perfil por su grupo (reglas).
  - Catálogo S1–S6 con las solicitudes estándar de la Fase 4; calendario L–V 07:00–19:00; SLA P1 (24×7, 15 min / 4 h) a P4 (8 h / 72 h hábiles) asignados por reglas según la prioridad. Los tickets de Zabbix llevan prioridad según la severidad (Tabla 13).
  - GLPI no envía correos propios (los avisos los manda Zabbix). Todo se configura con `scripts/glpi-setup.sh` (idempotente).
- **IDS/IPS:**
  - Suricata 8 en modo IDS escucha WAN1 y WAN2 de fw-a1, fw-a2 y fw-b (reglas ET Open: scan, dos, exploit, attack_response).
  - Cada minuto, el vigía `acc-ids-vigia.py` (cron de OPNsense) lee las alertas nuevas y bloquea 1 h la IP de origen de los escaneos, exploits y DoS contra las WAN en la tabla `ACC_IDS_BLOQUEO`, primera regla de cada WAN. Nunca bloquea redes del laboratorio, las sedes, el otro sitio, los DNS públicos ni Cloudflare.
  - Envía a Zabbix (trapper) el n.º de alertas, la última firma y las IP bloqueadas. El problema «IDS detectó un ataque» sigue abierto mientras haya IP bloqueadas y se cierra al vaciarse la tabla.
- **Seguridad perimetral:**
  - No hay puertos abiertos en Internet: todo entra por Cloudflare.
  - Firewall por zonas con mínimo privilegio y registro de bloqueos.
  - SSH de los firewalls solo con clave y solo desde ADMIN/GESTION.
  - Los kits filtran el acceso de las sedes a la gestión.
- **Sala simulada:** `sensores.py` envía cada minuto a Zabbix los UPS, el generador, la temperatura y la humedad de cada sitio.
- **Infraestructura como código:**
  - Todo se reconstruye con `scripts/` y `config/`.
  - Los secretos solo están en `.env` (fuera de git).
  - Las configuraciones de red se guardan saneadas en `configs/` (`backup-configs.sh`), **cada 24 h de forma automática** (`acc-tareas.timer` → `scripts/tareas.sh`, con commit local y aviso en Zabbix si falla o no se ejecuta).

---

## 7. Qué hay, qué hay a medias y qué se puede agregar

### ✅ Hecho y probado
- **Tier II en el Site A:**
  - CARP, doble ISP y caminos de energía A/B.
  - Bonds y LACP.
  - Medido: firewall ≈ 3 s, ISP ≈ 7 s, energía ≈ 1–3 s.
- **Site B en caliente:** DR completo (incluidos Zabbix, GLPI y LAM) en 74 s, con retorno que no borra nada de A.
- **3 sedes replicables** (`new-sede.sh N`): hub-and-spoke, aisladas entre sí, failover WAN1 → WAN2 → B.
- **Identidad y acceso:**
  - AD con OU por sede y delegación.
  - MFA (TOTP).
  - Horario laboral con motivo visible.
  - Escritorios por usuario y puesto unido al dominio.
  - LAM solo por WARP.
- **Publicación segura:** Cloudflare Tunnel, Zero Trust/WARP y Access para el monitoreo.
- **IDS/IPS:** Suricata en las WAN con respuesta activa (bloqueo 1 h), alerta y ticket (probado en A y B).
- **Monitoreo:** Zabbix con alertas por correo, mapa de red y supervisión de túneles, réplica, NAS y respaldos.
- **Mesa de servicio:** GLPI en `mesa.evervc.dev` con SSO del AD, perfiles por grupo y tickets automáticos desde Zabbix (abrir y resolver, probado); la ciudadanía reporta fallas desde el portal (ticket P4, probado también con GLPI caído).
- **Respaldos 3-2-1:** WORM COMPLIANCE, réplica a nas-b, cinta y respaldo de configuraciones; resistentes al ransomware (probado).
- **Tareas programadas:** respaldo de configuraciones diario y cinta semanal automáticos (temporizador systemd en el host), vigilados por Zabbix.
- **Operación (Fase 4):** catálogo, SLA P1–P4 en GLPI y SLA mensual S1–S6 en Zabbix (`sla-informe.sh`).
- **Sala simulada:** UPS, generador y ambiente con escenarios (probados: corte y falla del generador).
- **Pruebas formales:** T1–T8, **T10** (carga) y **T11** (restaurar una configuración) con evidencias; T9 solo documentada. Desde el 29/11 el plan de la Fase 7 son **7 pruebas** (6 mínimas + pérdida del Site A).
- **Entrega:** `exportar-entrega.sh` (topología sin secretos, diagrama, configs, pruebas e imágenes) en `../entrega/`.

### 🟡 A medias / limitaciones conocidas
- **Windows:** la sesión se abre unos segundos antes de que la política la cierre; licencia de evaluación vencida.
- **No disponibles en DR:** escritorios ts1. El histórico de Zabbix del DR no vuelve a A.
- **Sedes al perder `fw-a1`:** ≈ 23 s de corte, porque OPNsense no sincroniza las SA IPsec entre los dos firewalls.
- **pf no filtra** el tráfico de las VTI dirigido al propio firewall. Está mitigado en los kits y con SSH/GUI restringidos.
- **Tareas programadas en el host:** corren con tu sesión abierta (temporizador systemd de usuario); con el equipo apagado se recuperan en la primera hora con el lab encendido.
- **Tarea manual:** la toma de roles FSMO en un DR largo está documentada, no ejecutada.
- **IDS:** bloquea después de la primera alerta. Una IP de origen falsificada podría bloquear a un tercero fuera de la lista de confianza.
- **Sin syslog central ni MFA en RDP.** Los bloqueos quedan en el registro local de cada firewall.
- **Entrega:** faltan capturas de pantalla (hay 5) y la copia completa del proyecto (exige el lab detenido).
- **Correo:** P1 y P2 llegan por correo real (Zabbix y el vigía del DR); GLPI no envía correos.
- **Sedes:** las tres comparten el nodo `isp-sedes` (en la realidad cada alcaldía tiene su proveedor) y un solo enlace local cada una.
- **Archivo:** aplicación mínima (filebrowser).
- **Repositorio de prueba roto** `respaldos/restic` en los NAS: inocuo, se puede borrar (ver `ESTADO.md`).

### ➕ Se puede agregar
- **GLPI:** inventario automático de equipos (agente GLPI), problemas/cambios/KEDB; recolector de correo para abrir tickets por email.
- **IPS en línea** (modo *divert* o *netmap* de Suricata, que descarta el paquete en el acto) en lugar de la respuesta activa; inspección de la DMZ.
- **oxidized** (interfaz web con el historial de configuraciones) en lugar de `backup-configs.sh` + git.
- Alerta de cambios hechos en LAM; escritorios de contingencia en B.
- **WebAuthn/llaves de seguridad** en Authelia, además de TOTP.
- **Más sedes:** `new-sede.sh 4` y siguientes, con los pasos de `ESTADO.md`.
