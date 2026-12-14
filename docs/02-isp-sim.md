# 2. ISP-SIM router

Config: [`configs/isp-sim.rsc`](../configs/isp-sim.rsc)

ISP-SIM gets internet from the GNS3 NAT node over DHCP and offers it to the
PCC router on three separate links, masquerading everything out of ether1.

| Interface | Address | Role |
|---|---|---|
| ether1 | DHCP (192.168.42.x) | Uplink to GNS3 NAT |
| ether2 | 10.0.1.1/24 | ISP1 gateway |
| ether3 | 10.0.2.1/24 | ISP2 gateway |
| ether4 | 10.0.3.1/24 | ISP3 gateway |
| ether5 | 172.31.3.10/24 | OOB / SNMP |

## Verify

```
/ip dhcp-client print
/ping 8.8.8.8
/ip address print
```

![Verify isp sim](../screenshots/isp-sim-verify.png)

## Failover test helpers

```
# Link down (the port itself goes down)
/interface disable ether2
/interface enable ether2

# Upstream down (port stays up, internet broken)
/ip firewall filter add chain=forward in-interface=ether3 action=drop comment=ISP2-upstream-down
/ip firewall filter remove [find comment=ISP2-upstream-down]
```
