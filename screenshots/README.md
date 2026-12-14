# Screenshots

Drop screenshots here using these names so the docs link to them. Files marked
✅ are already included; the rest are empty slots for you to capture.

| File | What to capture | Used in | Status |
|---|---|---|---|
| `01-gns3-topology.png` | Full GNS3 topology | README, docs/01 | ✅ |
| `02-isp-sim-verify.png` | ISP-SIM: `/ip dhcp-client print` + `/ping 8.8.8.8` | docs/02 | ⬜ |
| `03-pcc-routes.png` | PCC: `/ip route print`, all check and default routes **A** | docs/03 | ⬜ |
| `03-pcc-mangle-stats.png` | PCC: `/ip firewall mangle print stats` with all 3 PCC rules counting | docs/03 | ⬜ |
| `03-pcc-monitor-traffic.png` | PCC: `/interface monitor-traffic WAN1,WAN2,WAN3` during traffic | docs/03 | ⬜ |
| `04-librenms-devices.png` | LibreNMS device list | docs/04 | ✅ |
| `05-librenms-first-poll.png` | Dashboard right after first poll (`-nan`) | docs/04 | ✅ |
| `06-pcc-traffic-split.png` | Dashboard, all 3 WANs carrying traffic | README, docs/05 | ✅ |
| `07-failover-test.png` | Dashboard during the link failover test | README, docs/05 | ✅ |
| `08-upstream-failover.png` | PCC `/ip route print` with ISP2 inactive while WAN2 is link-up | docs/05 | ⬜ |
| `09-winbox-traffic.png` | Winbox → Interfaces → WAN traffic graph during failover | optional | ⬜ |
| `troubleshooting/librenms-snmp-validation-failed.png` | SNMP validation error | troubleshooting | ✅ |
| `troubleshooting/librenms-db-access-denied.png` | Installer DB error | troubleshooting | ✅ |

## Adding a new screenshot to the docs

1. Save the file here with one of the names above.
2. In the matching doc, replace the `<!-- Screenshot slot: ... -->` comment with:

   ```markdown
   ![Short description](../screenshots/03-pcc-routes.png)
   ```

   (From the top-level README, use `screenshots/...` without `../`.)

## Before publishing

Blur or crop anything you don't want public: real public IPs, passwords,
SNMP secrets, hostnames from work networks.
