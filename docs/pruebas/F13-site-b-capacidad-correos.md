# F13 — Site B completo, capacidad, correos y portal (24/11/2026)

| # | Prueba | Resultado |
|---|---|---|
| S1 | DR completo (wsw-a1 y wsw-a2 apagados) con Zabbix, GLPI y LAM | ✅ todo listo a los **74 s**; sedes por `vti-b` |
| S2 | Zabbix de B abre tickets en GLPI de B; reporte ciudadano en B | ✅ 7 tickets automáticos y 1 ciudadano |
| S3 | SSO de GLPI en B | ✅ sesión por cabecera desde nginx-dmz-b |
| S4 | Retorno: trámite creado en A tras la réplica y otro en B | ✅ los dos presentes; ticket de B registrado en A |
| S5 | Retorno con historial de trámites (tomar y resolver en B) | ✅ 3 movimientos llevados a A |
| C1 | Enlace > 70 % (capacidad declarada 1 Mbps, ventana 3 min) | ✅ alerta P3 |
| C2 | wsw-a1 apagado 4 min | ✅ «proveedor WAN1 caído» P2 en fw-a1 y fw-a2 |
| C3 | Los dos apagados | ✅ «los DOS proveedores caídos» P1 |
| M1 | Correo P1 (lam) y P2 (proveedor, túneles de sede) | ✅ reparto por área en el registro de Zabbix |
| M2 | Sin Internet | ✅ reintento y entrega al volver |
| P1 | Trámites: transiciones válidas e inválidas, dos a la vez, CSRF, HTML, sin sesión | ✅ |
| K1 | Switch de sede de 16 puertos: equipo nuevo en eth12 y reinicio del switch | ✅ DHCP, centro de datos sí, otra sede no |

Sin probar: login real con MFA en B, LAM por WARP en B, cambio a HTTP/2 en una red que bloquee UDP, CPU/memoria/réplica provocadas.
