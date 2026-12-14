# 6. Moving to a real deployment

Template: [`configs/pcc-production.rsc`](../configs/pcc-production.rsc)

The logic is identical to the lab. The differences:

| Item | Lab | Production |
|---|---|---|
| WAN addressing | 10.0.x.2/24 from ISP-SIM | Real ISP IPs (static, PPPoE or DHCP) |
| Check-route gateway | 10.0.x.1 | Each ISP's real gateway |
| LAN | Single port | Bridge (ether4, ether5, ...) |
| Management | OOB port | Winbox/SSH restricted to LAN |
| Hardening | Basic | Services off, MAC server / discovery LAN only |

## PPPoE ISPs

1. Create the VLAN (if the ISP uses one) and a `pppoe-client` with
   `add-default-route=no`.
2. Use `pppoe-out1` in place of `ether1` in: interface list WAN, mangle
   `in-interface`, NAT `out-interface`.
3. Check route: `add dst-address=8.8.4.4/32 gateway=pppoe-out1 scope=10`.

## DHCP ISPs

Set `add-default-route=no` on the DHCP client and put the gateway it receives
into the check route, or update it from a DHCP client script if it changes.

## Unequal ISP speeds

Give faster ISPs more PCC slots. Example 300 / 300 / 100 Mbps:

```
per-connection-classifier=both-addresses-and-ports:7/0 → ISP1
... 7/1, 7/2 → ISP1
... 7/3, 7/4, 7/5 → ISP2
... 7/6 → ISP3
```

## Before go-live checklist

- [ ] Every example IP replaced
- [ ] `/user set admin password=...` done
- [ ] `/ip route print` shows all check and default routes **A**
- [ ] All three PCC mangle rules counting
- [ ] Unplug each ISP once; browsing still works
- [ ] Block one ISP's upstream; recursive check fails it over
- [ ] LibreNMS polling all WANs
