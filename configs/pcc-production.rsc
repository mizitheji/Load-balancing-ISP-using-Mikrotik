# =============================================================================
#  3-WAN PCC load balancing + recursive failover - PRODUCTION TEMPLATE
#  RouterOS v7
#
#  !! Replace every example IP below with your ISP details !!
#    ISP1  203.0.113.2/30   gw 203.0.113.1    (example)
#    ISP2  198.51.100.2/30  gw 198.51.100.1   (example)
#    ISP3  192.0.2.2/30     gw 192.0.2.1      (example)
#    LAN   192.168.10.0/24
#
#  PPPoE ISP (e.g. VLAN + pppoe-client): use pppoe-outX instead of etherX in
#  mangle / NAT / interface lists, and gateway=pppoe-outX on its check route.
#  DHCP ISP: dhcp-client with add-default-route=no, then put the gateway it
#  receives in the check route (or update it from a dhcp-client script).
#
#  Unequal speeds: use more PCC slots, e.g. :7/0..:7/6 and give a faster ISP
#  more slots (300/300/100 Mbps -> 3 + 3 + 1).
# =============================================================================

/system identity set name=PCC-R1
/system clock set time-zone-name=Asia/Kuala_Lumpur
/system ntp client set enabled=yes servers=time.google.com,pool.ntp.org

/interface ethernet
set [find default-name=ether1] comment="ISP1"
set [find default-name=ether2] comment="ISP2"
set [find default-name=ether3] comment="ISP3"

/interface bridge add name=bridge-lan
/interface bridge port
add bridge=bridge-lan interface=ether4
add bridge=bridge-lan interface=ether5

/interface list
add name=WAN
add name=LAN
/interface list member
add list=WAN interface=ether1
add list=WAN interface=ether2
add list=WAN interface=ether3
add list=LAN interface=bridge-lan

/ip address
add address=203.0.113.2/30 interface=ether1
add address=198.51.100.2/30 interface=ether2
add address=192.0.2.2/30 interface=ether3
add address=192.168.10.1/24 interface=bridge-lan

/ip dns set servers=8.8.8.8,1.1.1.1 allow-remote-requests=yes

/ip pool add name=lan-pool ranges=192.168.10.100-192.168.10.250
/ip dhcp-server add name=lan-dhcp interface=bridge-lan address-pool=lan-pool lease-time=1d
/ip dhcp-server network add address=192.168.10.0/24 gateway=192.168.10.1 dns-server=192.168.10.1

/routing table
add name=to_ISP1 fib
add name=to_ISP2 fib
add name=to_ISP3 fib

/ip firewall address-list
add list=local-nets address=192.168.10.0/24
add list=local-nets address=203.0.113.0/30
add list=local-nets address=198.51.100.0/30
add list=local-nets address=192.0.2.0/30

/ip firewall mangle
add chain=prerouting in-interface-list=LAN dst-address-list=local-nets action=accept comment="Skip local"
add chain=prerouting in-interface=ether1 connection-mark=no-mark action=mark-connection new-connection-mark=ISP1
add chain=prerouting in-interface=ether2 connection-mark=no-mark action=mark-connection new-connection-mark=ISP2
add chain=prerouting in-interface=ether3 connection-mark=no-mark action=mark-connection new-connection-mark=ISP3
add chain=prerouting in-interface-list=LAN connection-mark=no-mark dst-address-type=!local per-connection-classifier=both-addresses-and-ports:3/0 action=mark-connection new-connection-mark=ISP1
add chain=prerouting in-interface-list=LAN connection-mark=no-mark dst-address-type=!local per-connection-classifier=both-addresses-and-ports:3/1 action=mark-connection new-connection-mark=ISP2
add chain=prerouting in-interface-list=LAN connection-mark=no-mark dst-address-type=!local per-connection-classifier=both-addresses-and-ports:3/2 action=mark-connection new-connection-mark=ISP3
add chain=prerouting in-interface-list=LAN connection-mark=ISP1 action=mark-routing new-routing-mark=to_ISP1 passthrough=no
add chain=prerouting in-interface-list=LAN connection-mark=ISP2 action=mark-routing new-routing-mark=to_ISP2 passthrough=no
add chain=prerouting in-interface-list=LAN connection-mark=ISP3 action=mark-routing new-routing-mark=to_ISP3 passthrough=no
add chain=output connection-mark=ISP1 action=mark-routing new-routing-mark=to_ISP1
add chain=output connection-mark=ISP2 action=mark-routing new-routing-mark=to_ISP2
add chain=output connection-mark=ISP3 action=mark-routing new-routing-mark=to_ISP3

/ip route
add dst-address=8.8.4.4/32 gateway=203.0.113.1 scope=10 comment="Check ISP1"
add dst-address=1.0.0.1/32 gateway=198.51.100.1 scope=10 comment="Check ISP2"
add dst-address=9.9.9.9/32 gateway=192.0.2.1 scope=10 comment="Check ISP3"
add dst-address=8.8.4.4/32 blackhole distance=20
add dst-address=1.0.0.1/32 blackhole distance=20
add dst-address=9.9.9.9/32 blackhole distance=20
add gateway=8.8.4.4 target-scope=11 check-gateway=ping routing-table=to_ISP1
add gateway=1.0.0.1 target-scope=11 check-gateway=ping routing-table=to_ISP2
add gateway=9.9.9.9 target-scope=11 check-gateway=ping routing-table=to_ISP3
add gateway=8.8.4.4 target-scope=11 check-gateway=ping distance=1 comment="Failover main"
add gateway=1.0.0.1 target-scope=11 check-gateway=ping distance=2
add gateway=9.9.9.9 target-scope=11 check-gateway=ping distance=3

/ip firewall nat
add chain=srcnat out-interface=ether1 action=masquerade
add chain=srcnat out-interface=ether2 action=masquerade
add chain=srcnat out-interface=ether3 action=masquerade

# No FastTrack: it bypasses mangle and breaks PCC
/ip firewall filter
add chain=input connection-state=established,related,untracked action=accept
add chain=input connection-state=invalid action=drop
add chain=input protocol=icmp action=accept
add chain=input in-interface-list=LAN action=accept
add chain=input action=drop comment="Drop all else from WAN"
add chain=forward connection-state=established,related,untracked action=accept
add chain=forward connection-state=invalid action=drop
add chain=forward in-interface-list=LAN out-interface-list=WAN action=accept
add chain=forward connection-nat-state=dstnat in-interface-list=WAN action=accept
add chain=forward action=drop

# Hardening - set a real admin password after import:
#   /user set admin password="StrongPasswordHere"
/ip service
set telnet disabled=yes
set ftp disabled=yes
set www disabled=yes
set api disabled=yes
set api-ssl disabled=yes
set winbox address=192.168.10.0/24
set ssh address=192.168.10.0/24
/tool mac-server set allowed-interface-list=LAN
/tool mac-server mac-winbox set allowed-interface-list=LAN
/ip neighbor discovery-settings set discover-interface-list=LAN
