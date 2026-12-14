# 🌐 MikroTik 3-WAN PCC Load Balancing Lab (GNS3 + LibreNMS)

A GNS3 lab that simulates **three ISPs from a single NAT node**, load balances
them with **MikroTik PCC**, fails over using **recursive health checks**, and
monitors every WAN link in **LibreNMS** over an out-of-band network.

![GNS3 topology](screenshots/gns3-topology.png)

## ✨ Highlights

- 🛰️ 3 ISPs simulated with one GNS3 NAT node and one "ISP-SIM" router
- ⚖️ PCC (`both-addresses-and-ports:3/N`) splits LAN connections across WAN1–WAN3
- 🔁 Recursive check routes detect **upstream** failures, not just link-down
- 🔒 Out-of-band management network for SNMP v3 polling
- 📊 LibreNMS installer that detects the OS before installing
- 🚦 Traffic generator for repeatable PCC and failover tests
- 🏭 Production template for real ISPs (static, PPPoE, DHCP)

## 🗺️ Topology

```mermaid
flowchart TB
    NAT((GNS3 NAT<br/>Internet))
    ISP[ISP-SIM<br/>CHR]
    PCC[MikroTik-PCC<br/>CHR]
    L2[Layer2 switch]
    W1[webterm-1]
    W2[webterm-2]
    W3[webterm-3]
    OOB[OOB switch<br/>172.31.3.0/24]
    C1((Cloud1))
    NMS[LibreNMS<br/>172.31.3.30]

    NAT -- ether1 DHCP --> ISP
    ISP -- "ISP1 10.0.1.0/24" --> PCC
    ISP -- "ISP2 10.0.2.0/24" --> PCC
    ISP -- "ISP3 10.0.3.0/24" --> PCC
    PCC -- "bridge-LAN 192.168.1.0/24" --> L2
    L2 --> W1 & W2 & W3
    ISP -. ether8 .- OOB
    PCC -. ether8 .- OOB
    OOB -.- C1 -.- NMS
```

## 📋 Addressing

| Device | Interface | Address | Notes |
|---|---|---|---|
| ISP-SIM | ether1 | DHCP 192.168.42.x | GNS3 NAT uplink |
| ISP-SIM | ether2 / 3 / 4 | 10.0.1.1 / 10.0.2.1 / 10.0.3.1 | ISP 1 / 2 / 3 gateways |
| ISP-SIM | ether8 | 172.31.3.10/24 | OOB |
| MikroTik-PCC | WAN 1 / 2 / 3 | 10.0.1.2 / 10.0.2.2 / 10.0.3.2 | ether1–3 renamed |
| MikroTik-PCC | bridge-LAN | 192.168.1.1/24 | DHCP .10–.254 |
| MikroTik-PCC | ether8 | 172.31.3.11/24 | OOB |
| LibreNMS | eth0 | 172.31.3.30/24 | Via Cloud1 |

## 📁 Repository layout

```
.
├── configs/
│   ├── isp-sim.rsc            # 🛰️ ISP simulator
│   ├── pcc-lab.rsc            # ⚖️ PCC router, lab version
│   └── pcc-production.rsc     # 🏭 PCC template for real ISPs
├── scripts/
│   ├── install-librenms.sh    # 📊 OS-aware LibreNMS installer
│   └── traffic-gen.sh         # 🚦 timed traffic for PCC/failover tests
├── docs/
│   ├── 01-gns3-setup.md
│   ├── 02-isp-sim.md
│   ├── 03-pcc-router.md
│   ├── 04-librenms.md
│   ├── 05-testing.md
│   ├── 06-production.md
│   └── troubleshooting.md
└── screenshots/
```

## 🚀 Quick start

1. 🧱 Build the topology in GNS3: [docs/01-gns3-setup.md](docs/01-gns3-setup.md)
2. 🛰️ Configure ISP-SIM: `/import isp-sim.rsc`, then confirm `/ping 8.8.8.8`
3. ⚖️ Configure the PCC router: `/import pcc-lab.rsc`
4. 🔑 Set an admin password on both routers and change the SNMP passwords
5. 📊 Install LibreNMS: `sudo bash scripts/install-librenms.sh`
6. ➕ Add both routers in LibreNMS (SNMP v3, see [docs/04-librenms.md](docs/04-librenms.md))
7. 🧪 Generate traffic and run the tests: [docs/05-testing.md](docs/05-testing.md)


## 📈 Results

### ⚖️ PCC split

All three WANs carry traffic at once; their sum matches the LAN output.

![PCC traffic split](screenshots/06-pcc-traffic-split.png)

### 🔁 Failover

WAN1 disabled at 00:45 and restored at 00:50. WAN2 picked up WAN1's share
and LAN traffic stayed steady.

![Failover test](screenshots/07-failover-test.png)

📄 Full results and test steps: [docs/05-testing.md](docs/05-testing.md)

## 🧠 Lessons learned

- 🔗 PCC balances **connections**, not bandwidth. Test with many connections.
- ⚠️ FastTrack bypasses mangle and silently breaks PCC.
- 🩺 Gateway-only checks miss upstream outages; recursive checks catch them.
- 🎯 Keep health-check IPs separate from DNS servers, and add blackhole fallbacks.
- 🐢 An unlicensed CHR caps each interface at 1 Mbps. Fine for proving behaviour, not throughput.
- 🔐 LibreNMS SNMP v3: Auth Name = community name; match SHA/AES exactly.

🛠️ More in [docs/troubleshooting.md](docs/troubleshooting.md).

## 🧰 Tools

🖥️ GNS3 · 🪟 Hyper-V · 📡 MikroTik CHR (RouterOS v7) · 📊 LibreNMS · 🐳 Docker webterm
