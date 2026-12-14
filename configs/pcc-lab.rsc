# =============================================================================
#  MikroTik-PCC - 3-WAN PCC load balancing with recursive failover (LAB)
#  RouterOS v7 (MikroTik CHR)
#
#  WAN1 (ether1) -> ISP-SIM ether2   10.0.1.2/24   gw 10.0.1.1
#  WAN2 (ether2) -> ISP-SIM ether3   10.0.2.2/24   gw 10.0.2.1
#  WAN3 (ether3) -> ISP-SIM ether4   10.0.3.2/24   gw 10.0.3.1
#  bridge-LAN (ether4)               192.168.1.1/24  (DHCP for webterms)
#  ether8 -> OOB switch              172.31.3.11/24  (LibreNMS SNMP)
#
#  Import on a clean router:  /import pcc-lab.rsc
#  Change the SNMP passwords and set an admin password before use.
# =============================================================================

/system identity set name=MikroTik-PCC
/system clock set time-zone-name=Asia/Kuala_Lumpur

/system ntp client
set enabled=yes
/system ntp client servers
add address=time.google.com
add address=pool.ntp.org

# ----------------------------- interfaces ------------------------------------
/interface ethernet
set [find default-name=ether1] name=WAN1 comment="ISP1"
set [find default-name=ether2] name=WAN2 comment="ISP2"
set [find default-name=ether3] name=WAN3 comment="ISP3"
set [find default-name=ether8] comment="OOB"

/interface bridge add name=bridge-LAN
/interface bridge port add bridge=bridge-LAN interface=ether4

/interface list
add name=WAN
add name=LAN
/interface list member
add interface=WAN1 list=WAN
add interface=WAN2 list=WAN
add interface=WAN3 list=WAN
add interface=bridge-LAN list=LAN

# ----------------------------- addressing ------------------------------------
/ip dhcp-client remove [find]

/ip address
add address=172.31.3.11/24 comment=Mgmt interface=ether8 network=172.31.3.0
add address=10.0.1.2/24 comment=To-ISP-1 interface=WAN1 network=10.0.1.0
add address=10.0.2.2/24 comment=To-ISP-2 interface=WAN2 network=10.0.2.0
add address=10.0.3.2/24 comment=To-ISP-3 interface=WAN3 network=10.0.3.0
add address=192.168.1.1/24 comment=LAN interface=bridge-LAN network=192.168.1.0

/ip dns set servers=8.8.8.8,1.1.1.1 allow-remote-requests=yes

/ip pool add name=dhcp_pool0 ranges=192.168.1.10-192.168.1.254
/ip dhcp-server add address-pool=dhcp_pool0 interface=bridge-LAN name=dhcp1
/ip dhcp-server network add address=192.168.1.0/24 dns-server=192.168.1.1 gateway=192.168.1.1

# ----------------------------- routing tables --------------------------------
/routing table
add comment=To-ISP-1 disabled=no fib name=To-ISP-1
add comment=To-ISP-2 disabled=no fib name=To-ISP-2
add comment=To-ISP-3 disabled=no fib name=To-ISP-3

# ----------------------------- PCC mangle ------------------------------------
# Traffic between local/connected networks must not be load balanced
/ip firewall address-list
add address=10.0.1.0/24 comment=ISP-1 list=local-nets
add address=10.0.2.0/24 comment=ISP-2 list=local-nets
add address=10.0.3.0/24 comment=ISP-3 list=local-nets
add address=192.168.1.0/24 comment=LAN list=local-nets

/ip firewall mangle
add chain=prerouting in-interface-list=LAN dst-address-list=local-nets action=accept comment="Skip local"
# Inbound connections reply out the same WAN they came in on
add action=mark-connection chain=prerouting connection-mark=no-mark in-interface=WAN1 new-connection-mark=ISP1
add action=mark-connection chain=prerouting connection-mark=no-mark in-interface=WAN2 new-connection-mark=ISP2
add action=mark-connection chain=prerouting connection-mark=no-mark in-interface=WAN3 new-connection-mark=ISP3

# PCC: split new LAN connections 3 ways
add action=mark-connection chain=prerouting connection-mark=no-mark \
    dst-address-type=!local in-interface-list=LAN new-connection-mark=ISP1 \
    per-connection-classifier=both-addresses-and-ports:3/0
add action=mark-connection chain=prerouting connection-mark=no-mark \
    dst-address-type=!local in-interface-list=LAN new-connection-mark=ISP2 \
    per-connection-classifier=both-addresses-and-ports:3/1
add action=mark-connection chain=prerouting connection-mark=no-mark \
    dst-address-type=!local in-interface-list=LAN new-connection-mark=ISP3 \
    per-connection-classifier=both-addresses-and-ports:3/2

# Route marked connections
add action=mark-routing chain=prerouting connection-mark=ISP1 in-interface-list=LAN new-routing-mark=To-ISP-1 passthrough=no
add action=mark-routing chain=prerouting connection-mark=ISP2 in-interface-list=LAN new-routing-mark=To-ISP-2 passthrough=no
add action=mark-routing chain=prerouting connection-mark=ISP3 in-interface-list=LAN new-routing-mark=To-ISP-3 passthrough=no
add action=mark-routing chain=output connection-mark=ISP1 new-routing-mark=To-ISP-1
add action=mark-routing chain=output connection-mark=ISP2 new-routing-mark=To-ISP-2
add action=mark-routing chain=output connection-mark=ISP3 new-routing-mark=To-ISP-3

# ----------------------------- routes (recursive checks) ---------------------
# Each ISP is health-checked by pinging a public IP pinned to that ISP.
# Check IPs are NOT the same as the DNS servers.
/ip route
add comment="Check ISP1" disabled=no dst-address=8.8.4.4/32 gateway=10.0.1.1 routing-table=main scope=10
add comment="Check ISP2" disabled=no dst-address=1.0.0.1/32 gateway=10.0.2.1 routing-table=main scope=10
add comment="Check ISP3" disabled=no dst-address=9.9.9.9/32 gateway=10.0.3.1 routing-table=main scope=10

# If an ISP link dies, its check IP must not leak out another ISP
add blackhole disabled=no distance=20 dst-address=8.8.4.4/32 gateway="" routing-table=main
add blackhole disabled=no distance=20 dst-address=1.0.0.1/32 gateway="" routing-table=main
add blackhole disabled=no distance=20 dst-address=9.9.9.9/32 gateway="" routing-table=main

# Per-ISP tables used by PCC
add check-gateway=ping gateway=8.8.4.4 routing-table=To-ISP-1 target-scope=11
add check-gateway=ping gateway=1.0.0.1 routing-table=To-ISP-2 target-scope=11
add check-gateway=ping gateway=9.9.9.9 routing-table=To-ISP-3 target-scope=11

# Main table failover (router traffic + fallback for a dead ISP table)
add check-gateway=ping distance=1 gateway=8.8.4.4 target-scope=11 comment="Failover 1"
add check-gateway=ping distance=2 gateway=1.0.0.1 target-scope=11 comment="Failover 2"
add check-gateway=ping distance=3 gateway=9.9.9.9 target-scope=11 comment="Failover 3"

# ----------------------------- NAT -------------------------------------------
/ip firewall nat
add action=masquerade chain=srcnat out-interface=WAN1
add action=masquerade chain=srcnat out-interface=WAN2
add action=masquerade chain=srcnat out-interface=WAN3

# ----------------------------- firewall --------------------------------------
# No FastTrack rule on purpose: FastTrack bypasses mangle and breaks PCC.
/ip firewall filter
add action=accept chain=input connection-state=established,related,untracked
add action=drop chain=input connection-state=invalid
add action=accept chain=input protocol=icmp
add action=accept chain=input in-interface-list=LAN
add action=accept chain=input comment="SNMP from OOB" dst-port=161 in-interface=ether8 protocol=udp src-address=172.31.3.0/24
add action=drop chain=input comment="Drop all else from WAN"

add action=accept chain=forward connection-state=established,related,untracked
add action=drop chain=forward connection-state=invalid
add action=accept chain=forward in-interface-list=LAN out-interface-list=WAN
add action=accept chain=forward connection-nat-state=dstnat in-interface-list=WAN
add action=drop chain=forward

# ----------------------------- SNMP (LibreNMS) -------------------------------
/snmp community
set [find name=public] disabled=yes
add name=librenms addresses=172.31.3.0/24 security=private \
    authentication-protocol=SHA1 authentication-password=YourPass \
    encryption-protocol=AES encryption-password=YourPrivPass
/snmp set enabled=yes contact="Lab" location="GNS3 - Mikrotik-PCC"

# ----------------------------- services --------------------------------------
/ip service
set telnet disabled=yes
set ftp disabled=yes
set www disabled=yes
set api disabled=yes
set api-ssl disabled=yes
