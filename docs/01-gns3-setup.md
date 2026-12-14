# 1. GNS3 setup

## What you need

- GNS3 with the **GNS3 VM on Hyper-V**
- MikroTik **CHR** appliance (RouterOS v7)
- 1 × **NAT** node, 2 × CHR (ISP-SIM and MikroTik-PCC)
- 1 × Ethernet switch for the LAN, 1 × Ethernet switch for OOB
- 3 × webterm (Docker) as test PCs
- 1 × **Cloud** node bridged to the network where LibreNMS lives

## One NAT node is enough

You do **not** need 3 ISPs or 3 NAT clouds. Every GNS3 NAT node shares the
same host connection, so ISP-SIM takes one NAT uplink and hands out three
separate subnets (10.0.1.0/24, 10.0.2.0/24, 10.0.3.0/24). To the PCC router
these look like three different ISPs, which is all PCC and failover need.

## Hyper-V preparation

1. GNS3 VM → Settings → Network Adapter → **Default Switch** (internet for the NAT node).
2. Enable nested virtualization (VM powered off, PowerShell as admin):

   ```powershell
   Set-VMProcessor -VMName "GNS3 VM" -ExposeVirtualizationExtensions $true
   ```

3. GNS3 → Edit → Preferences → GNS3 VM → enable, engine **Hyper-V**.

## CHR template

File → New template → Install from GNS3 server → Routers → **MikroTik CHR**,
run on the GNS3 VM. Set each CHR to **8 adapters** (right-click → Configure →
Network) so ether8 is available for OOB.

## Cabling

| From | To | Purpose |
|---|---|---|
| NAT | ISP-SIM ether1 | Internet |
| ISP-SIM ether2 | PCC ether1 (WAN1) | ISP1 |
| ISP-SIM ether3 | PCC ether2 (WAN2) | ISP2 |
| ISP-SIM ether4 | PCC ether3 (WAN3) | ISP3 |
| PCC ether4 | Layer2 switch | LAN |
| Layer2 switch | webterm-1/2/3 | Test PCs |
| ISP-SIM ether5 | OOB switch | Management |
| PCC ether8 | OOB switch | Management |
| OOB switch | Cloud1 | Reach LibreNMS |

![GNS3 topology](../screenshots/gns3-topology.png)

## First login

CHR login is `admin` with a blank password; RouterOS asks you to set one.
Then import or paste the configs in [`configs/`](../configs).

## CHR speed limit

An unlicensed CHR caps each interface at **1 Mbps upload**. Graphs will
plateau around 1 Mbps total on the LAN port. For more, use a free 60-day
trial: `/system license renew` with a mikrotik.com account.
