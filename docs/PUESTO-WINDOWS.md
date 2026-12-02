l# Puesto Windows unido al dominio (plantilla QEMU para la defensa)

## Requisitos de la plantilla
- **Edición:** Windows 10/11 **Pro, Enterprise o Education** (la Home no se une a dominios). Windows 11 Enterprise de evaluación (90 días) sirve.
- **Hardware QEMU en GNS3:** 4 GB de RAM, 2 vCPU, disco SATA, **NIC e1000** (Windows la reconoce sin controladores extra). Si se usa virtio, hay que instalar `virtio-win`.
- **Red:** conectar el puerto de red a un puerto libre del switch de una sede (p. ej. `sw-sede-02`): recibe IP por **DHCP del kit**, con DNS **dc1/dc2** y dominio de búsqueda `ad.alcaldia.lab`.

## Unión al dominio (una sola vez, ya lo dejas hecho en la plantilla)
1. Comprobar resolución: `nslookup -type=SRV _ldap._tcp.ad.alcaldia.lab` debe devolver dc1/dc2.
2. *Configuración → Sistema → Acerca de → Dominio o grupo de trabajo → Cambiar* → **Dominio:** `ad.alcaldia.lab`.
3. Credenciales con permiso para unir equipos: `ALCALDIA\administrator` o `ALCALDIA\admin.dc` (Domain Admins). Reiniciar.
4. En la pantalla de inicio: **Otro usuario** → `ALCALDIA\tecnico.soporte` (o cualquier usuario creado en LAM).

## Hora (Kerberos admite como máximo 5 min de diferencia)
El DC de Samba no sirve NTP firmado, así que en el puesto: `w32tm /config /manualpeerlist:"pool.ntp.org" /syncfromflags:manual /update` (la sede tiene Internet por su ISP).

## Horario y lugar en Windows
La GPO «ACC Control de acceso» (`scripts/gpo-setup.sh`, `config/gpo/`), enlazada a `OU=Equipos`, instala una tarea que comprueba cada sesión del dominio con las mismas reglas que Linux: avisa del motivo y la cierra. Tras unir un equipo: `gpo-setup.sh asignar <EQUIPO> <unidad>` y reiniciarlo. Limitación: la sesión llega a abrirse unos segundos antes del cierre.

## Firewall
Ya permitido desde las sedes y la VLAN USUARIOS hacia dc1/dc2 (`PUERTOS_AD_CLIENTE`). No hace falta tocar nada más.

## «Preparando reparación automática» que no avanza (resuelto el 24/11/2026)
Causa: con `-cpu host` QEMU expone VMX y Windows 24H2 falla con `0xc00000bb` al pasar al sistema operativo. Solución: `-cpu host,-vmx,…` en las opciones del nodo (ya en la plantilla). Si un clon antiguo queda en «Reparación automática»: cambiar la opción con el nodo detenido, arrancar y elegir **Reiniciar**. No hay que reinstalar.
