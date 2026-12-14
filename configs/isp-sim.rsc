# =============================================================================
#  ISP-SIM - simulates 3 ISPs from a single GNS3 NAT node
#  RouterOS v7 (MikroTik CHR)
#
#  ether1 -> GNS3 NAT (internet, DHCP 192.168.42.x)
#  ether2 -> ISP1 link to PCC WAN1   10.0.1.1/24
#  ether3 -> ISP2 link to PCC WAN2   10.0.2.1/24
#  ether4 -> ISP3 link to PCC WAN3   10.0.3.1/24
#  ether8 -> OOB switch              172.31.3.10/24
#
#  Import:  /import isp-sim.rsc   (or paste section by section)
#  Change the SNMP passwords before use.
# =============================================================================

/system identity set name=ISP-SIM
/system clock set time-zone-name=Asia/Kuala_Lumpur

/system ntp client servers
add address=time.google.com
add address=pool.ntp.org

/interface ethernet
set [find default-name=ether1] comment="To GNS3 NAT"
set [find default-name=ether2] comment="ISP1 -> PCC WAN1"
set [find default-name=ether3] comment="ISP2 -> PCC WAN2"
set [find default-name=ether4] comment="ISP3 -> PCC WAN3"
set [find default-name=ether8] comment="OOB"

# Internet from the GNS3 NAT node
/ip dhcp-client remove [find]
/ip dhcp-client add comment="To Internet" interface=ether1 name=client1

/ip address
add address=10.0.1.1/24 comment=ISP-1 interface=ether2 network=10.0.1.0
add address=10.0.2.1/24 comment=ISP-2 interface=ether3 network=10.0.2.0
add address=10.0.3.1/24 comment=ISP-3 interface=ether4 network=10.0.3.0
add address=172.31.3.10/24 comment=Mgmt interface=ether8 network=172.31.3.0

/ip dns set servers=8.8.8.8,1.1.1.1 allow-remote-requests=no

# Each "ISP" hides the PCC router behind ISP-SIM's NAT address
/ip firewall nat
add chain=srcnat out-interface=ether1 action=masquerade comment="To internet"

# SNMP v3 for LibreNMS (polled over OOB)
/snmp community
set [find name=public] disabled=yes
add name=librenms addresses=172.31.3.0/24 security=private \
    authentication-protocol=SHA1 authentication-password=YourPass \
    encryption-protocol=AES encryption-password=YourPrivPass
/snmp set enabled=yes contact="Lab" location="GNS3 - ISP-SIM"

# -----------------------------------------------------------------------------
#  Failover test helpers (run manually, not part of the config)
#
#  Link down (port goes down):
#    /interface disable ether2          ;  /interface enable ether2
#
#  Upstream down (port stays up, internet broken) - tests recursive checks:
#    /ip firewall filter add chain=forward in-interface=ether3 action=drop comment=ISP2-upstream-down
#    /ip firewall filter remove [find comment=ISP2-upstream-down]
# -----------------------------------------------------------------------------
