# Lab: WireGuard Remote Access with OPNsense in Azure

![Level](https://img.shields.io/badge/level-200-blue) ![Time](https://img.shields.io/badge/time-~60%20min-green) ![Cost](https://img.shields.io/badge/cost-~%240.21%2Fh-orange)

Turn OPNsense in Azure into a **WireGuard VPN server**, connect Linux clients from another VNet, and reach a private VM behind the firewall. Along the way you learn how traffic reaches a firewall VM in Azure, and why every route and rule in the path matters.

## Table of contents

- [What you'll learn](#what-youll-learn)
- [Why this matters](#why-this-matters)
- [Architecture](#architecture)
- [Key concepts](#key-concepts)
- [Prerequisites](#prerequisites)
- [Estimated cost](#estimated-cost)
- [Step 1 – Deploy OPNsense](#step-1--deploy-opnsense)
- [Step 2 – Deploy the WireGuard clients](#step-2--deploy-the-wireguard-clients)
- [Step 3 – Configure WireGuard on OPNsense](#step-3--configure-wireguard-on-opnsense)
- [Step 4 – Configure the client](#step-4--configure-the-client)
- [Validate the lab](#validate-the-lab)
- [Troubleshooting](#troubleshooting)
- [Clean up](#clean-up)
- [Challenges](#challenges)
- [Taking it to production](#taking-it-to-production)
- [References](#references)

## What you'll learn

- Deploy OPNsense as a two-NIC **network virtual appliance** (NVA) and send a subnet's traffic through it with a **user-defined route**.
- Configure a **WireGuard** instance, assign it as an interface, and generate peers with the OPNsense peer generator.
- Explain **cryptokey routing**: how WireGuard's `AllowedIPs` decides what goes into the tunnel.
- Write the **static routes and firewall rules** OPNsense needs to forward between the tunnel and an Azure VNet.
- Verify the tunnel and the traffic path from the client, from OPNsense and from Azure.

## Why this matters

Remote users and small sites often need private access to Azure workloads without exposing them to the internet. WireGuard does this with a small, modern protocol: a few lines of configuration, fast handshakes, and strong default cryptography. It's built into the Linux kernel and supported by OPNsense out of the box.

The harder lesson is about Azure itself: a firewall VM only sees traffic that Azure routes to it. Getting the routes, NSGs and firewall rules right in both directions is the same skill you need for any NVA in Azure, from a lab firewall to a production one.

## Architecture

![Network diagram](./media/diagram.png)

*Source: [diagram.excalidraw](diagram.excalidraw)*

| Component | Resource group | Network | Details |
|---|---|---|---|
| **OPNsense VNet** (`az-wg-vnet`) | `lab-wg-nva` | 192.168.100.0/24 | `vm-subnet` .0/28, `untrusted` .64/28 (WAN, public IP), `trusted` .80/28 (LAN) |
| **Test VM** (`az-wg-vm1`) | `lab-wg-nva` | 192.168.100.4 | Private only, reached through the tunnel |
| **WireGuard tunnel** | – | 10.10.10.0/24 | OPNsense 10.10.10.1, clients from 10.10.10.2 |
| **Client VNet** (`wg-client-vnet`) | `lab-wg-client` | 192.168.10.0/24 | `wgclient-vm1`…`N` in `main` (.0/28) |

**Traffic path:** client `wg0` → internet → OPNsense public IP, UDP 51820 → WireGuard interface → OPNsense LAN → `az-wg-vm1`. The reply goes back through the UDR on `vm-subnet` → OPNsense LAN → tunnel.

## Key concepts

- **Network virtual appliance (NVA) with two NICs**: OPNsense has a WAN NIC with a public IP and a LAN NIC in a private subnet, and forwards between them. Azure must have IP forwarding enabled on the NICs; the template does this. [Learn more](https://learn.microsoft.com/azure/architecture/networking/guide/network-virtual-appliance-high-availability)
- **User-defined route (UDR)**: `az-wg-UDR` sends everything from `vm-subnet` (`0.0.0.0/0`) to the OPNsense LAN IP. Without it, `az-wg-vm1` would reply directly instead of through the firewall, and the tunnel traffic would break. [Learn more](https://learn.microsoft.com/azure/virtual-network/virtual-networks-udr-overview)
- **Static routes on OPNsense**: OPNsense's default route points to the WAN. Routes for the private (RFC 1918) ranges via `LAN_GW` (the Azure gateway of the trusted subnet) tell it to reach Azure VNets through the LAN NIC. [Learn more](https://docs.opnsense.org/manual/routes.html)
- **Cryptokey routing**: each WireGuard peer has a public key and a list of `AllowedIPs`. Outbound, `AllowedIPs` decides which destinations go into the tunnel; inbound, it decides which source IPs a peer may use. [Learn more](https://www.wireguard.com/#cryptokey-routing)
- **NSG vs. OPNsense rules**: the Azure NSG filters before traffic reaches the VM (UDP 51820 in, HTTPS only from you); OPNsense rules filter inside the firewall. Both must allow the traffic. [Learn more](https://learn.microsoft.com/azure/virtual-network/network-security-groups-overview)

## Prerequisites

Complete the [shared prerequisites](../README.md#before-you-start), then:

```bash
git clone https://github.com/dmauser/azure-opnsense-labs.git
cd azure-opnsense-labs/wireguard
chmod +x *.sh
```

> ℹ️ **Why the clients have a NAT gateway.** The client VMs have no public IP, yet they need the internet to install WireGuard and to reach OPNsense. VNets created with network API versions released after March 31, 2026 get [private subnets by default](https://learn.microsoft.com/azure/virtual-network/ip-services/default-outbound-access), with no implicit outbound access, so `2client-deploy.sh` attaches a [NAT gateway](https://learn.microsoft.com/azure/nat-gateway/nat-overview) (`wg-client-natgw`) to `wg-client-vnet/main`. That's the explicit outbound method Microsoft recommends, and it gives the clients one predictable public IP.

## Estimated cost

Approximate pay-as-you-go prices for **West US 3**, checked December 2026. Verify with the [Azure pricing calculator](https://azure.microsoft.com/pricing/calculator/).

| Resource | SKU / details | Qty | $/h each | $/h total |
|---|---|:---:|:---:|:---:|
| OPNsense VM | `Standard_DS1_v2`, FreeBSD, no software fee | 1 | $0.073 | $0.073 |
| Test VM (`az-wg-vm1`) | `Standard_DS1_v2` | 1 | $0.073 | $0.073 |
| WireGuard client VM | `Standard_B1s` | 1 per client | $0.010 | $0.010 |
| Standard public IP | OPNsense, NAT gateway | 2 | $0.005 | $0.010 |
| NAT gateway | Standard, client subnet (plus $0.045/GB processed) | 1 | $0.045 | $0.045 |

| Scenario | Estimated cost |
|---|---|
| Per hour (one client) | ~**$0.21** |
| Per day | ~**$5.05** |

Deallocating the VMs stops their compute charges, but disks, public IPs and the NAT gateway keep billing. Run [cleanup](#clean-up) when you finish.

## Step 1 – Deploy OPNsense

```bash
./1nva-deploy.sh
```

**What happens:** the script asks for a region, username and password, then creates `lab-wg-nva` with:

- `az-wg-vnet` and its three subnets, and the test VM `az-wg-vm1` in `vm-subnet`;
- OPNsense 26.7 with two NICs from [opnazure](https://github.com/dmauser/opnazure), with `root` set to your password;
- an NSG that allows HTTPS only from your public IP, WireGuard (UDP 51820) from anywhere, and private traffic;
- the route table `az-wg-UDR`, sending `vm-subnet` traffic to the OPNsense LAN NIC.

Everything opnazure creates (the firewall VM and its disk, NICs and public IP) is tagged `deployedBy: opnazure` and `scenario: TwoNics`: `az resource list -g lab-wg-nva --tag deployedBy=opnazure -o table` lists it.

It takes 15–20 minutes.

> 🔒 If you run the script in Cloud Shell, the HTTPS rule allows Cloud Shell's IP, not yours. Set `mypip` at the top of the script to the IP you browse from.

✅ **Checkpoint:** you can sign in to OPNsense.

```bash
az network public-ip show -g lab-wg-nva -n az-wg-opnnva-PublicIP --query ipAddress -o tsv
```

Open `https://<that IP>`, accept the self-signed certificate warning, and sign in as `root` with your password.

## Step 2 – Deploy the WireGuard clients

```bash
./2client-deploy.sh
```

**What happens:** the script creates `lab-wg-client` with `wg-client-vnet` (192.168.10.0/24) and as many Ubuntu client VMs as you ask for (`wgclient-vm1`, `wgclient-vm2`, …), with no public IP, a NAT gateway for outbound access, and boot diagnostics on for the serial console. It prints the NAT gateway's public IP: that's the address OPNsense sees as the client endpoint. You can run it while Step 1 is still deploying.

✅ **Checkpoint:** the clients are running.

```bash
az vm list -g lab-wg-client -d --query "[].{name:name, state:powerState, ip:privateIps}" -o table
```

## Step 3 – Configure WireGuard on OPNsense

Do each part in the OPNsense web UI, and click **Apply** whenever OPNsense offers it.

### 3a. Static routes to Azure

**System › Routes › Configuration**: add routes for `10.0.0.0/8`, `172.16.0.0/12` and `192.168.0.0/16`, each with gateway `LAN_GW`.

**Why:** OPNsense's default route points to the WAN. These routes send traffic for Azure VNets out of the LAN NIC.

![System › Routes › Configuration](./media/system-routes-configuration.png)

### 3b. WireGuard instance

**VPN › WireGuard › Instances**: add an instance with a name, listen port `51820`, tunnel address `10.10.10.1/24`, and **Generate** a new key pair.

![VPN › WireGuard › Instances](./media/vpn-wireguard-configuration.png)

### 3c. Assign the WireGuard interface

**Interfaces › Assignments**: add the WireGuard device with the description `WireGuard`, and save.

![Interfaces › Assignments](./media/interfaces-assignments.png)
![Interfaces › Assignments, saved](./media/interfaces-assignments2.png)

**Interfaces › WireGuard**: tick **Enable interface** and **Prevent interface removal**, and save.

![Interfaces › WireGuard](./media/interfaces-wireguard.png)

**Why:** assigning the interface lets you write firewall rules for tunnel traffic and makes OPNsense treat it like any other network.

### 3d. Firewall rules

- **Firewall › Rules › WireGuard**: allow all traffic arriving from the tunnel.

  ![Firewall › Rules › WireGuard](./media/firewall-rules-wireguard.png)

- **Firewall › Rules › LAN**: edit the default "allow LAN to any" rule and change the source from `LAN net` to `any`.

  **Why:** replies from `az-wg-vm1` (192.168.100.4) arrive on the LAN interface through the UDR, but `LAN net` only covers the trusted subnet (192.168.100.80/28), so the default rule would drop them. (Challenge 3 tightens this.)

  ![Firewall › Rules › LAN](./media/firewall-rules-lan.png)
  ![Firewall › Rules › LAN, applied](./media/firewall-rules-lan2.png)

- **Firewall › Rules › WAN**: allow UDP port 51820 to the WAN address.

  ![Firewall › Rules › WAN](./media/firewall-rules-wan.png)
  ![Firewall › Rules › WAN, applied](./media/firewall-rules-wan2.png)

### 3e. Generate the client configuration

**VPN › WireGuard › Peer generator**: set

- **Endpoint**: `<OPNsense public IP>:51820`
- **Name**: `wgclient-vm1`
- **DNS server**: `8.8.8.8`

> ⚠️ Copy the generated configuration (highlighted below) to a text editor **before** you click **Store and generate next** and **Apply**. It contains the client's private key, and OPNsense doesn't show it again.

![VPN › WireGuard › Peer generator](./media/vpn-wireguard-peer-generator.png)

✅ **Checkpoint:** **VPN › WireGuard › Peers** lists `wgclient-vm1`, and **VPN › WireGuard › Instances** shows your instance enabled.

![VPN › WireGuard › Peers](./media/vpn-wireguard-peers.png)

## Step 4 – Configure the client

1. In the Azure portal, open `wgclient-vm1` › **Help › Serial console** and sign in.
2. Download and run the setup script:

   ```bash
   curl -sSL -o wgconfig.sh https://raw.githubusercontent.com/dmauser/azure-opnsense-labs/main/wireguard/script/wfconfig.sh
   chmod +x wgconfig.sh
   ./wgconfig.sh
   ```

   ![Client setup](./media/wg-client-config1.png)

3. Paste the configuration you copied in 3e, then type `EOF` on its own line and press Enter.

   ![Paste the configuration](./media/wg-client-config2.png)

**What happens:** the script installs WireGuard, saves your configuration to `/etc/wireguard/wg0.conf` (readable only by root), brings up `wg0`, and enables it at boot.

## Validate the lab

### 1. From the client

```bash
sudo wg show               # a recent "latest handshake" and growing transfer counters
ip addr show wg0           # your tunnel address, for example 10.10.10.2
ping -c 4 10.10.10.1       # OPNsense end of the tunnel
ping -c 4 192.168.100.4    # az-wg-vm1, behind the firewall
```

![Client validation](./media/wg-client-validation.png)

### 2. On OPNsense

**VPN › WireGuard › Status** shows the peer with a recent handshake.

![VPN › WireGuard › Status](./media/vpn-wireguard-status.png)

**Firewall › Log Files › Live View**: filter on `10.10.10.` to watch the client's packets pass the WireGuard and LAN rules.

### 3. In Azure

```bash
az network nic show-effective-route-table -g lab-wg-nva -n az-wg-vm1VMNic -o table
```

Expect `0.0.0.0/0` with source `User` and next hop type `VirtualAppliance` (the OPNsense LAN IP). If your NIC has another name, list them with `az network nic list -g lab-wg-nva -o table`.

## Troubleshooting

| Symptom | Likely cause | Confirm | Fix |
|---|---|---|---|
| `apt` fails on the client | No outbound access (private subnet without the NAT gateway) | `curl -I https://archive.ubuntu.com` times out; `az network vnet subnet show -g lab-wg-client --vnet-name wg-client-vnet -n main --query natGateway` is empty | Rerun `2client-deploy.sh` or attach `wg-client-natgw` to the subnet ([details](https://learn.microsoft.com/azure/virtual-network/ip-services/default-outbound-access)) |
| No handshake (`wg show` has no "latest handshake") | UDP 51820 blocked, or wrong endpoint or keys | NSG rule `allow-WGInbound`; OPNsense WAN rule; endpoint IP in `wg0.conf` | Fix the rule or endpoint; regenerate the peer if keys don't match |
| Handshake OK, can't ping 10.10.10.1 | No WireGuard firewall rule | **Firewall › Log Files › Live View** shows blocks on the WireGuard interface | Add the rule from 3d |
| Can ping 10.10.10.1, not 192.168.100.4 | Missing static routes, LAN rule source, or UDR | **System › Routes › Status**; Live View on LAN; effective routes on `az-wg-vm1` | Check 3a and 3d, and the `az-wg-UDR` association |
| Web UI unreachable | Your public IP changed, or Cloud Shell's IP was used | `curl -4 ifconfig.io` vs. the `allow-https` rule | Update the rule's source IP |
| Pings work, large transfers stall | Packets too big for the tunnel (MTU) | Small `curl` requests work, large downloads hang | Set `MTU = 1380` in the `[Interface]` section of `wg0.conf`, then restart `wg0` |

**Useful commands on OPNsense** (console or SSH): `wg show`, `netstat -rn`, `clog -f /var/log/system/latest.log` (or **System › Log Files**).

## Clean up

```bash
./3cleanup.sh
```

It asks for confirmation, then deletes the `lab-wg-nva` and `lab-wg-client` resource groups in the background.

## Challenges

**1. Split tunnel.** The peer generator puts `AllowedIPs = 0.0.0.0/0` in the client config, so all client traffic goes through OPNsense. Change it to `10.10.10.0/24, 192.168.100.0/24` and restart `wg0` (`sudo wg-quick down wg0 && sudo wg-quick up wg0`).

<details><summary>What to observe</summary>

`curl -4 ifconfig.io` on the client now shows the NAT gateway IP instead of the OPNsense IP, while `ping 192.168.100.4` still works. That's cryptokey routing at work.

</details>

**2. Second client.** Run `./2client-deploy.sh` again with 2 VMs, generate a peer for `wgclient-vm2`, and ping from one client to the other's tunnel address.

<details><summary>Hint</summary>

Client-to-client traffic enters and leaves on the WireGuard interface. Which firewall rule allows it, and how would you block it?

</details>

**3. Least privilege on the LAN.** Replace the `any` source in the LAN rule with an alias for `192.168.100.0/24`. Does the tunnel still work? Why was `LAN net` not enough?

**4. Break it on purpose.** Remove the subnet association of `az-wg-UDR` (`az network vnet subnet update -g lab-wg-nva --vnet-name az-wg-vnet -n vm-subnet --remove routeTable`) and ping `192.168.100.4` from the client.

<details><summary>What to observe</summary>

The echo requests arrive at `az-wg-vm1`, but its replies to 10.10.10.x go to Azure's default routing and never reach OPNsense. This is asymmetric routing, the most common NVA problem in Azure. Re-associate the route table to fix it.

</details>

## Taking it to production

- Restrict UDP 51820 on the NSG to known client IP ranges where possible, and never expose the web UI publicly: manage OPNsense over a private path.
- Generate client keys on the client and give OPNsense only the public key, so private keys never travel.
- Use split tunneling unless you need to inspect all client traffic.
- Run two OPNsense firewalls for availability (see the [ILB lab](../branch/)).

## References

**WireGuard**

- [WireGuard overview and cryptokey routing](https://www.wireguard.com/)
- [WireGuard quick start](https://www.wireguard.com/quickstart/)
- [WireGuard whitepaper](https://www.wireguard.com/papers/wireguard.pdf)

**OPNsense**

- [WireGuard road warrior setup](https://docs.opnsense.org/manual/how-tos/wireguard-client.html)
- [WireGuard site-to-site setup](https://docs.opnsense.org/manual/how-tos/wireguard-s2s.html)
- [Routes](https://docs.opnsense.org/manual/routes.html) · [Firewall rules](https://docs.opnsense.org/manual/firewall.html) · [Interfaces](https://docs.opnsense.org/manual/other-interfaces.html)
- [OPNsense API](https://docs.opnsense.org/development/api.html)

**Azure**

- [Virtual network traffic routing (UDRs)](https://learn.microsoft.com/azure/virtual-network/virtual-networks-udr-overview)
- [Network security groups](https://learn.microsoft.com/azure/virtual-network/network-security-groups-overview)
- [Deploy highly available NVAs](https://learn.microsoft.com/azure/architecture/networking/guide/network-virtual-appliance-high-availability)
- [Default outbound access](https://learn.microsoft.com/azure/virtual-network/ip-services/default-outbound-access)
- [What is Azure NAT Gateway?](https://learn.microsoft.com/azure/nat-gateway/nat-overview)
- [Diagnose a VM routing problem](https://learn.microsoft.com/azure/virtual-network/diagnose-network-routing-problem)
- [Serial console for Linux](https://learn.microsoft.com/troubleshoot/azure/virtual-machines/linux/serial-console-linux)

**Standards**

- [RFC 1918 – Private address space](https://datatracker.ietf.org/doc/html/rfc1918)
