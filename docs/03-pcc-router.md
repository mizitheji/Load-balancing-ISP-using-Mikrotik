# 3. MikroTik-PCC router

Config: [`configs/pcc-lab.rsc`](../configs/pcc-lab.rsc)

## How it works

1. **Mangle, connection marks.** Each new LAN connection is hashed by
   `per-connection-classifier=both-addresses-and-ports:3/N` into ISP1, ISP2 or
   ISP3. Connections arriving on a WAN are marked with that WAN so replies go
   back out the same way.
2. **Mangle, routing marks.** Marked connections are sent to routing table
   `To-ISP-1`, `To-ISP-2` or `To-ISP-3`.
3. **Routes.** Each table has one default route to its ISP.
4. **NAT.** Masquerade on all three WANs.

PCC balances **connections**, not bandwidth. A single large download stays on
one WAN; many connections spread across all three.

## Recursive health checks

Checking only the ISP gateway (`check-gateway=ping` on 10.0.x.1) misses the
most common real failure: the modem is up but the ISP's upstream is broken.
So each ISP is checked by pinging a **public IP pinned to that ISP**:

| ISP | Check IP | Pinned via |
|---|---|---|
| ISP1 | 8.8.4.4 | 10.0.1.1 |
| ISP2 | 1.0.0.1 | 10.0.2.1 |
| ISP3 | 9.9.9.9 | 10.0.3.1 |

- Check routes use `scope=10`; default routes use `target-scope=11` so they
  resolve recursively through the check route.
- `blackhole distance=20` routes stop a check IP from leaking out another ISP
  when its own link is down (which would make a dead ISP look alive).
- Check IPs are deliberately **different** from the DNS servers (8.8.8.8, 1.1.1.1).

When an ISP fails, its table has no active route, so its traffic falls back
to the main table, which fails over by distance (1, 2, 3).

## Verify

```
/ip route print where dst-address=0.0.0.0/0     # all should show A (active)
/ip firewall mangle print stats                  # all 3 PCC rules counting up
/interface monitor-traffic WAN1,WAN2,WAN3        # live traffic on all WANs
```

Connections per ISP:

```
:put ("ISP1: " . [:len [/ip firewall connection find connection-mark=ISP1]])
:put ("ISP2: " . [:len [/ip firewall connection find connection-mark=ISP2]])
:put ("ISP3: " . [:len [/ip firewall connection find connection-mark=ISP3]])
```
![PCC Verify](../screenshots/pcc-routers.png)

## Gotchas

- **No FastTrack.** FastTrack bypasses mangle, so packets lose their routing
  mark and PCC stops working.
- **Names must match.** If you rename interfaces (WAN1..3) or tables
  (To-ISP-1..3), mangle, NAT and routes must all use the same names.
- **Check-route gateway = the ISP's IP**, not your own WAN IP. Pointing it at
  10.0.x.2 (the router itself) leaves every route inactive (`I`).
