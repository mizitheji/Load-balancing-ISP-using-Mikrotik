# 5. Testing PCC and failover

## Generate traffic

Script: [`scripts/traffic-gen.sh`](../scripts/traffic-gen.sh)

### Copy it into each webterm

1. GNS3 → right-click the webterm → **Auxiliary console** (the normal console
   only opens the browser).
2. Type the first line, paste the whole script, then type `EOF` on its own line:

   ```sh
   cat > /root/traffic-gen.sh <<'EOF'
   ...paste script here...
   EOF
   ```

3. Check it saved: `sh /root/traffic-gen.sh -h`

Once the repo is on GitHub you can download it instead:

```sh
curl -fsSLo /root/traffic-gen.sh https://raw.githubusercontent.com/<user>/mikrotik-pcc-lab/main/scripts/traffic-gen.sh
```

### Run it

```sh
sh /root/traffic-gen.sh                      # 15 min, 8 downloads + 2 uploads
sh /root/traffic-gen.sh -t 600 -p 12 -u 4    # 10 min, 12 down, 4 up
sh /root/traffic-gen.sh -b                   # background, log: tail -f /tmp/traffic-gen.log
sh /root/traffic-gen.sh stop                 # stop early
```

Run it in the foreground on **webterm-1** to watch the live table, and with
`-b` on webterm-2 and webterm-3. Start them within a minute of each other.

The live table updates every 5 seconds:

```
TIME      ELAPSED  LEFT         RX (down)        TX (up)      RX total      TX total
11:15:05  00:05    14:55       42.10 Mbps      5.80 Mbps       26.3 MB        3.6 MB
```

Use the **TIME** column to note when you trigger each failover, so you can
match it against the graphs afterwards.

With licensed CHRs, raise `-p` until throughput stops growing. After that,
your internet speed or the GNS3 VM is the limit.

Pinging one IP or running one big download is a poor test: it is a single
connection, so it stays on one WAN.

## LibreNMS dashboards

All widgets are **Graph** widgets. Use a **1 Hour** date range while testing.

### MikroTik-PCC

| Widget | Graph type | Port / device |
|---|---|---|
| WAN-1 / WAN-2 / WAN-3 | Manual Ports | WAN1, WAN2, WAN3 (172.31.3.11) |
| LAN | Manual Ports | ether4 (172.31.3.11) |

### ISP-SIM

| Widget | Graph type | Port / device |
|---|---|---|
| Internet Uplink | Manual Ports | ether1 (172.31.3.10) |
| ISP1 / ISP2 / ISP3 | Manual Ports | ether2, ether3, ether4 (172.31.3.10) |
| ISP-SIM CPU | Processor | 172.31.3.10 |
| ISP-SIM Ping | Ping Response | 172.31.3.10 |

### Reading the direction

The two routers see the same traffic from opposite sides:

| Traffic | MikroTik-PCC | ISP-SIM |
|---|---|---|
| Downloads to the webterms | WAN1–3 **In** | ether2–4 **Out** |
| Uploads from the webterms | WAN1–3 **Out** | ether2–4 **In** |
| From the internet | n/a | ether1 **In** |

ISP-SIM's ether1 should roughly equal WAN1 + WAN2 + WAN3.

Interface comments on the routers become port descriptions in LibreNMS. After
changing them, refresh with `sudo su - librenms -c "./discovery.php -h <ip>"`.

## Test 1: PCC split

Run traffic on all webterms and watch on MikroTik-PCC:

```
/interface monitor-traffic WAN1,WAN2,WAN3
/ip firewall mangle print stats
```

**Pass:** all three WANs carry traffic. The split is uneven (PCC hashes
connections), but none stays at zero. On ISP-SIM, ether2, ether3 and ether4
are all busy.

![PCC traffic split](../screenshots/pcc-traffic-split.png)

Result from this lab (first 5-minute sample, unlicensed CHR):

| Link | Download |
|---|---|
| WAN1 | ~209 kbps |
| WAN2 | ~381 kbps |
| WAN3 | ~335 kbps |
| LAN out | ~896 kbps (= sum of WANs, capped by CHR 1 Mbps) |

## Test 2: Link failover

15-minute traffic run with this schedule on **ISP-SIM**:

| Time | Action |
|---|---|
| 0–5 min | All links up |
| 5 min | `/interface disable ether2` (WAN1 down) |
| 10 min | `/interface enable ether2` (WAN1 back) |

**Pass:** WAN1 drops to 0, WAN2/WAN3 pick up its share, LAN traffic stays
steady, then all three share again after WAN1 returns. In LibreNMS, ISP-SIM's
ether2 drops to 0 **and the port shows as down**.

![Failover test](../screenshots/failover-test.png)

Result from this lab:

| Time | WAN1 | WAN2 | WAN3 | Event |
|---|---|---|---|---|
| 00:35–00:45 | ✅ | ✅ | ✅ | Normal split |
| 00:45–00:50 | **0** | ↑ ~120k | ~60k | WAN1 down, WAN2 took over |
| 00:50–00:55 | ✅ | ✅ | ✅ | WAN1 restored |
| after 00:55 | 0 | 0 | 0 | Traffic script ended |

## Test 3: Upstream failure (recursive check)

Simulates the most common real outage: the link to the ISP stays up and its
gateway still answers, but nothing beyond it works. A gateway-only check
would miss this; the recursive check (ping 1.0.0.1 through ISP2) catches it.

The drop rule on ISP-SIM blocks **forwarded** traffic from WAN2, so pings to
the gateway 10.0.2.1 still work while pings to 1.0.0.1 fail.

### Steps

1. Start traffic on the webterms and wait about 2 minutes so all three WANs are busy.
2. **Baseline** on MikroTik-PCC:

   ```
   /ip route print where dst-address=0.0.0.0/0
   /interface monitor-traffic WAN1,WAN2,WAN3
   ```
   ![PCC Baseline routes](../screenshots/pcc-baseline-routes.png)

   All default routes show **A**; all three WANs carry traffic.
3. **Break ISP2's upstream** on ISP-SIM (note the time):

   ```
   /ip firewall filter add chain=forward in-interface=ether3 action=drop comment=ISP2-upstream-down
   ```

4. **Wait about 30 s**, then on MikroTik-PCC:

   ```
   /interface print where name=WAN2
   /ping 10.0.2.1 count=3
   /ping 1.0.0.1 count=3
   /ip route print where gateway=1.0.0.1
   /interface monitor-traffic WAN1,WAN2,WAN3
   ```

   ![ISP2 Broken](../screenshots/pcc-isp2-upstream-down.png)

   ![ISP2 Broken Librenms](../screenshots/pcc-traffic-isp2-down.png)

5. Leave it broken for about 5 minutes so LibreNMS records it, then **restore** on ISP-SIM:

   ```
   /ip firewall filter remove [find comment=ISP2-upstream-down]
   ```

   ![ISP2 Restore Librenms](../screenshots/pcc-traffic-isp2-down.png)

6. After about 15 s, check `/ip route print where gateway=1.0.0.1` again: back to **A**.

   ![ISP2 Gateway](../screenshots/isp2-gateway.png)

### Pass criteria

| Check | Expected while ISP2 upstream is down |
|---|---|
| WAN2 interface | Still **R** (running), link up |
| `/ping 10.0.2.1` | Replies: the gateway is alive |
| `/ping 1.0.0.1` | Timeouts: the internet via ISP2 is dead |
| Routes with gateway 1.0.0.1 | **Inactive** (no `A`) in both To-ISP-2 and main |
| Check route `1.0.0.1/32 via 10.0.2.1` | Still active (its gateway is reachable) |
| WAN2 traffic | Drops to about 0 |
| WAN1 traffic | Rises: ISP2's share falls back to the main table (distance 1 = ISP1) |
| WAN3 traffic | About the same as before |
| ISP-SIM ether3 in LibreNMS | Traffic about 0, but the port stays **up** (unlike Test 2) |
| webterm traffic-gen | Short dip, then recovers |

Downloads that were already running on WAN2 stall until curl's 60 s timeout,
because their NAT address belonged to WAN2. New connections go out WAN1
straight away.

## Tip

LibreNMS averages over 5 minutes. To see the exact moment of failover, keep
`/interface monitor-traffic WAN1,WAN2,WAN3` (or Winbox → Interfaces → Traffic)
open during the test, and compare it with the TIME column in traffic-gen.
