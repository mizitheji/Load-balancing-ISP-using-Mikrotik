# 4. LibreNMS monitoring

LibreNMS (172.31.3.30) sits behind **Cloud1** and polls both routers over SNMP v3
on the OOB network.

## Install

Script: [`scripts/install-librenms.sh`](../scripts/install-librenms.sh)

It detects the OS first and only installs on supported versions:

| OS | PHP source |
|---|---|
| Ubuntu 24.04, Debian 12 | Sury repository (PHP 8.5) |
| Ubuntu 26.04, Debian 13 | Distribution packages |
| Rocky / Alma / Oracle / RHEL 8, 9, 10 | EPEL + Remi module |
| Ubuntu 22.04 and older | Stops (PHP 8.1 is too old; LibreNMS needs 8.4+) |

```bash
nano scripts/install-librenms.sh            # set DB_PASS, SNMP_COMMUNITY, TIMEZONE
bash scripts/install-librenms.sh --check    # detect OS + pre-flight only
sudo bash scripts/install-librenms.sh       # install
```

Then open `http://<server-ip>/install`, enter the DB details the script
prints, and create your admin user (there is no default web login).

Health check: `sudo su - librenms -c "./validate.php"`

## SNMP on the routers

Already included in both `.rsc` files:

```
/snmp community
set [find name=public] disabled=yes
add name=librenms addresses=172.31.3.0/24 security=private \
    authentication-protocol=SHA1 authentication-password=YourPass \
    encryption-protocol=AES encryption-password=YourPrivPass
/snmp set enabled=yes
```

The PCC firewall needs an input rule for UDP 161 from the OOB subnet, placed
above the final drop rule (included in `pcc-lab.rsc`).

## Add devices

Devices → Add Device:

| Field | Value |
|---|---|
| Hostname | 172.31.3.10 (ISP-SIM), 172.31.3.11 (PCC) |
| SNMP version | v3 |
| Auth Level | Authentication, Privacy |
| **Auth Name** | `librenms` (the community name, not `private`) |
| Auth Password | AuthPass123 |
| **Auth Algorithm** | SHA (not MD5) |
| Crypto Algorithm | AES |
| Crypto Password | PrivPass123 |

Test from the LibreNMS server first:

```bash
snmpwalk -v3 -l authPriv -u librenms -a SHA -A YourPass \
  -x AES -X YourPrivPass 172.31.3.11 sysName
```

![Devices added](../screenshots/librenms-devices.png)

## First poll

Graphs show `-nan` until **two** polls have run (rates are calculated from the
difference between polls). Force a poll instead of waiting 5 minutes:

```bash
sudo su - librenms -c "./discovery.php -h all"
sudo su - librenms -c "lnms device:poll all"
```

![First poll, -nan is expected](../screenshots/librenms-first-poll.png)

## Dashboard

A Default dashboard with four port graphs: WAN-1, WAN-2, WAN-3 and LAN.
Interface comments on the router (`/interface set WAN1 comment="ISP1 ..."`)
show up in LibreNMS as the port description.
