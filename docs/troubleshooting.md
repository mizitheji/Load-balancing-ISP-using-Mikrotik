# Troubleshooting

Issues hit while building this lab, and the fixes.

## All routes inactive (`I`) on the PCC router

**Cause:** check routes pointed to the router's own WAN IPs (10.0.x.2), and all
three routing tables used the same check IP (8.8.4.4).

```
/ip route
set [find comment="Check ISP1"] gateway=10.0.1.1
set [find comment="Check ISP2"] gateway=10.0.2.1
set [find comment="Check ISP3"] gateway=10.0.3.1
set [find routing-table=To-ISP-2 dst-address=0.0.0.0/0] gateway=1.0.0.1
set [find routing-table=To-ISP-3 dst-address=0.0.0.0/0] gateway=9.9.9.9
```

If default routes are still `I`, check `scope=10` on check routes and
`target-scope=11` on default routes (`/ip route print detail`).

## `in-interface-list=LAN` vs `bridge-LAN`

`LAN` is an **interface list** (which contains `bridge-LAN`), not an interface.
`in-interface-list=LAN` and `in-interface=bridge-LAN` do the same thing.
`in-interface=LAN` does not work.

## LibreNMS: "Could not connect using SNMP"

![SNMP validation failed](../screenshots/troubleshooting/librenms-snmp-validation-failed.png)

**Cause:** wrong values in the Add Device form.

| Field | Wrong | Right |
|---|---|---|
| Auth Name | `Private` | `librenms` |
| Auth Algorithm | MD5 | SHA |

Also check: the LibreNMS IP is inside the community `addresses=`, the PCC
firewall allows UDP 161 from OOB above the drop rule, and `snmpwalk` works
from the LibreNMS server.

## LibreNMS install: "Access denied ... (using password: NO)"

![DB access denied](../screenshots/troubleshooting/librenms-db-access-denied.png)

**Cause:** DB password missing from `/opt/librenms/.env`.

```bash
mysql -u librenms -p librenms -e "select 1;"      # confirm the password works
sudo nano /opt/librenms/.env                      # set DB_HOST/DATABASE/USERNAME/PASSWORD
sudo chown librenms:librenms /opt/librenms/.env
sudo su - librenms -c "php artisan optimize:clear && php artisan migrate --force"
```

Then click **Retry** in the web installer. Quote the password in `.env` if it
contains `#` or spaces.

## Graphs show `-nan`

Normal after adding a device. Rates need two polls. Wait about 10 minutes or force a
poll with `lnms device:poll all`. If it persists, check the cron job and
`./validate.php`.

## Ubuntu 22.04 to 24.04 upgrade: "Not enough free disk space"

The VM had a 12 GB root partition (no LVM). Fix:

1. Delete checkpoints and wait for **Merge in Progress** to finish.
2. Hyper-V → VM Settings → SCSI Controller → **Hard Drive → Edit → Expand** (e.g. 50 GB).
3. Inside the VM:

   ```bash
   sudo apt install -y cloud-guest-utils
   sudo growpart /dev/sda 1
   sudo resize2fs /dev/sda1
   df -h /
   ```

4. `sudo do-release-upgrade`

## Throughput never above about 1 Mbps

Unlicensed CHR limits each interface to 1 Mbps upload. The PCC LAN port is the
bottleneck. Use `/system license renew` for a 60-day trial.
