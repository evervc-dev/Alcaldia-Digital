#!/bin/sh
# sw-sede-03 — switch de la sede 3: 16 puertos sin VLAN. eth1 = kit; el resto, equipos (DHCP del kit: .100-.199)
for i in $(seq 0 15); do ovs-vsctl --may-exist add-port br0 eth$i 2>/dev/null; ip link set eth$i up 2>/dev/null; done; true
