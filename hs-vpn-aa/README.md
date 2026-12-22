# Lab: Active/Active Azure VPN Gateway with BGP and OPNsense

![Level](https://img.shields.io/badge/level-300-blue) ![Time](https://img.shields.io/badge/time-~90%20min-green) ![Cost](https://img.shields.io/badge/cost-~%240.64%2Fh-orange)

Connect an Azure hub-and-spoke network to a branch office running OPNsense, over **two IPsec tunnels** to an **active/active VPN gateway**, with routes exchanged by **BGP**. You deploy both sides, bring the tunnels up, watch BGP learn routes, then fail a tunnel and see traffic keep flowing.

## Table of contents

- [What you'll learn](#what-youll-learn)
- [Why this matters](#why-this-matters)
- [Architecture](#architecture)
- [Key concepts](#key-concepts)
- [Prerequisites](#prerequisites)
- [Estimated cost](#estimated-cost)
- [Step 1 – Deploy the Azure hub and spokes](#step-1--deploy-the-azure-hub-and-spokes)
- [Step 2 – Deploy the OPNsense branch](#step-2--deploy-the-opnsense-branch)
- [Step 3 – Create the Azure side of the VPN](#step-3--create-the-azure-side-of-the-vpn)
- [Step 4 – Configure OPNsense](#step-4--configure-opnsense)
- [Validate the lab](#validate-the-lab)
- [Troubleshooting](#troubleshooting)
- [Clean up](#clean-up)
- [Challenges](#challenges)
- [Taking it to production](#taking-it-to-production)
- [References](#references)

## What you'll learn

- Deploy an **active/active** Azure VPN gateway and explain how its two instances share the load and fail over.
- Build **route-based IPsec** on OPNsense with virtual tunnel interfaces (VTIs).
- Run **eBGP over APIPA addresses** (169.254.x.x) between Azure and a third-party device, with a loopback as the BGP peer address.
- Trace how BGP routes reach a spoke VNet through **gateway transit** and how a branch VM reaches Azure through a **user-defined route** (UDR).
- Verify tunnels, BGP sessions and effective routes from both the Azure and the OPNsense side.

## Why this matters

A single VPN tunnel is a single point of failure: planned gateway maintenance alone drops it. Active/active gateways with two tunnels and BGP are Microsoft's recommended design for resilient site-to-site connectivity. When one tunnel or gateway instance goes down, BGP withdraws its routes and traffic shifts to the other tunnel in seconds, with no manual route changes.

Static routes don't scale either: every new subnet on either side means editing both ends. With BGP, the branch learns new spokes and Azure learns new branch prefixes on their own. This lab lets you see both behaviors happen, which is the fastest way to trust them in production.

## Architecture

![Network diagram](./media/network-diagram.png)

*Source: [diagram.excalidraw](diagram.excalidraw)*

| Component | Network | Details |
|---|---|---|
| **Hub VNet** (`az-hub`) | 10.0.0.0/24 | Active/active VPN gateway in `GatewaySubnet` (10.0.0.32/27), Azure Bastion, test VM |
| **Spoke 1** (`az-spk1`) | 10.0.1.0/24 | Peered to the hub, uses the hub gateway (gateway transit), test VM |
| **Spoke 2** (`az-spk2`) | 10.0.2.0/24 | Peered to the hub, uses the hub gateway (gateway transit), test VM |
| **Branch VNet** (`branch1-vnet`) | 192.168.100.0/24 | `vm-subnet` .0/28 (test VM), `untrusted` .64/28 (OPNsense WAN), `trusted` .80/28 (OPNsense LAN) |

| BGP | Azure VPN gateway | OPNsense (branch1) |
|---|---|---|
| ASN | 65515 | 65100 |
| BGP peer addresses | 169.254.21.1 (instance 0), 169.254.21.2 (instance 1) | 169.254.0.1 (loopback) |
| Tunnel interfaces | – | `ipsec1` 169.254.0.2 → 169.254.21.1, `ipsec2` 169.254.0.3 → 169.254.21.2 |
| Advertises | 10.0.0.0/24, 10.0.1.0/24, 10.0.2.0/24 | 192.168.100.0/24 |

## Key concepts

- **Active/active VPN gateway**: both gateway instances are live, each with its own public IP, and each builds a tunnel to your device. Traffic uses both; if one instance goes down, the other keeps carrying traffic. [Learn more](https://learn.microsoft.com/azure/vpn-gateway/vpn-gateway-highlyavailable)
- **Route-based IPsec with VTIs**: instead of matching traffic to policies, OPNsense creates a tunnel *interface* per tunnel (`ipsec1`, `ipsec2`). Anything routed to that interface is encrypted, which is what lets BGP pick the path. [Learn more](https://docs.opnsense.org/manual/how-tos/ipsec-s2s-conn-route.html)
- **APIPA BGP addresses**: Azure lets you peer BGP over link-local 169.254.21.0–169.254.22.255 addresses, which most third-party devices expect for VTI tunnels. This lab sets 169.254.21.1 and .2 on the gateway. [Learn more](https://learn.microsoft.com/azure/vpn-gateway/vpn-gateway-bgp-overview)
- **Loopback as BGP peer**: OPNsense peers from a loopback (169.254.0.1) that stays up whichever tunnel is up, so Azure's local network gateway needs only one BGP peer address.
- **Gateway transit**: spokes peered to the hub use the hub's VPN gateway, so routes learned over BGP show up in the spokes too. [Learn more](https://learn.microsoft.com/azure/virtual-network/virtual-network-peering-overview)
- **User-defined routes**: in the branch, a route table sends `0.0.0.0/0` from `vm-subnet` to the OPNsense LAN NIC, so branch traffic goes through the firewall. [Learn more](https://learn.microsoft.com/azure/virtual-network/virtual-networks-udr-overview)

## Prerequisites

Complete the [shared prerequisites](../README.md#before-you-start), then:

```bash
git clone https://github.com/dmauser/azure-opnsense-labs.git
cd azure-opnsense-labs/hs-vpn-aa
chmod +x *.sh
```

> ℹ️ **VPN gateway SKU.** The hub gateway is `VpnGw1AZ` (Generation1). Microsoft stopped new non-AZ `VpnGw1`–`5` gateways on November 1, 2025, and retires existing ones on September 30, 2026 ([SKU consolidation](https://learn.microsoft.com/azure/vpn-gateway/gateway-sku-consolidation)); creating one now fails with `NonAzSkusNotAllowedForVPNGateway`. AZ SKUs work in every region: where a region has no availability zones, the gateway stays regional.

## Estimated cost

Approximate pay-as-you-go prices for **West US 3**, checked December 2026. Verify with the [Azure pricing calculator](https://azure.microsoft.com/pricing/calculator/).

| Resource | SKU / details | Qty | $/h each | $/h total |
|---|---|:---:|:---:|:---:|
| Hub and spoke Linux VMs | `Standard_B2s` | 3 | $0.046 | $0.138 |
| OPNsense VM | `Standard_B2s`, FreeBSD, no software fee | 1 | $0.046 | $0.046 |
| Branch Ubuntu VM | `Standard_B1ms` | 1 | $0.021 | $0.021 |
| VPN gateway | `VpnGw1AZ`, active/active (doesn't stop) | 1 | $0.210 | $0.210 |
| Azure Bastion | Basic | 1 | $0.190 | $0.190 |
| S2S connection | Azure ↔ OPNsense | 1 | $0.015 | $0.015 |
| Standard public IPs | 2 × gateway, 1 × Bastion, 1 × OPNsense | 4 | $0.005 | $0.020 |

| Scenario | Estimated cost |
|---|---|
| Per hour | ~**$0.64** |
| 8-hour session | ~**$5.10** |
| Left running for a month | ~**$465** |

The VPN gateway and Bastion are more than half of the cost and keep billing while idle. Run [cleanup](#clean-up) when you finish.

## Step 1 – Deploy the Azure hub and spokes

```bash
./1hub-deploy.sh
```

**What happens:** the script asks for a region, username and password, then deploys the hub, two peered spokes, a Linux VM in each, Azure Bastion, and the active/active VPN gateway with BGP (ASN 65515, APIPA addresses 169.254.21.1 and .2). The gateway takes 30–45 minutes.

> 💡 **Save time:** Step 2 doesn't depend on Step 1. Open a second shell and start Step 2 as soon as the resource group exists.

✅ **Checkpoint:** the gateway is active/active with BGP.

```bash
az network vnet-gateway list -g lab-vng-opn \
  --query "[].{name:name, sku:sku.name, activeActive:activeActive, asn:bgpSettings.asn, apipa:bgpSettings.bgpPeeringAddresses[].customBgpIpAddresses[0]}" -o jsonc
```

Expect `activeActive: true`, `asn: 65515` and `apipa: ["169.254.21.1", "169.254.21.2"]`.

## Step 2 – Deploy the OPNsense branch

```bash
./2branch-deploy.sh
```

**What happens:** the script builds `branch1-vnet` with three subnets, deploys OPNsense with two NICs (WAN on `untrusted`, LAN on `trusted`) from [opnazure](https://github.com/dmauser/opnazure), and adds an Ubuntu test VM in `vm-subnet`. It then:

- sets the OPNsense `root` password to the password you entered;
- creates an NSG that allows HTTPS only from your public IP, IKE/IPsec (UDP 500 and 4500), and private (RFC 1918) traffic;
- adds a route table that sends `vm-subnet` traffic to the OPNsense LAN NIC.

Everything opnazure creates (the firewall VM and its disk, NICs and public IP) is tagged `deployedBy: opnazure` and `scenario: TwoNics`: `az resource list -g lab-vng-opn --tag deployedBy=opnazure -o table` lists it.

✅ **Checkpoint:** you can sign in to OPNsense.

```bash
az network public-ip show -g lab-vng-opn -n branch1-opnnva-PublicIP --query ipAddress -o tsv
```

Open `https://<that IP>` (accept the self-signed certificate warning) and sign in as `root` with your password. The dashboard should show OPNsense 26.7.

## Step 3 – Create the Azure side of the VPN

```bash
./3configureazpn.sh
```

**What happens:**

- **Local network gateway `branch1-lgw`:** Azure's description of your branch, with the OPNsense public IP, BGP ASN 65100 and BGP peer address 169.254.0.1. It needs no address prefixes: BGP will advertise them.
- **Connection `azure-to-branch1-conn`:** BGP enabled, with a random 32-character shared key. Set `VPN_PSK` first if you want your own key.

✅ **Checkpoint:** the connection exists and waits for OPNsense.

```bash
az network vpn-connection show -g lab-vng-opn -n azure-to-branch1-conn \
  --query "{provisioning:provisioningState, status:connectionStatus, bgp:enableBgp}" -o table
```

Expect `Succeeded`, `True`, and a status of `NotConnected` or `Unknown`: OPNsense isn't configured yet.

## Step 4 – Configure OPNsense

### 4a. Install the FRR plugin

BGP on OPNsense comes from the FRR plugin. In the web UI, go to **System › Firmware › Plugins**, install **os-frr**, and wait for it to finish. The imported configuration in 4c includes the BGP settings, but they only take effect with the plugin installed.

### 4b. Generate the configuration

```bash
./4generate-configxml.sh
```

**What happens:** the script fills [config-vpn-template.xml](config-vpn-template.xml) with your gateway and OPNsense public IPs, reads the shared key back from the Azure connection, and asks for the OPNsense `root` password (use the same one), which it stores only as a hash. The result is `config-OPNsense.xml`.

> 🔒 `config-OPNsense.xml` holds the shared key and your password hash. It is git-ignored: don't commit or share it, and delete it after the import.

### 4c. Import it

In the web UI, go to **System › Configuration › Backups**, choose `config-OPNsense.xml` under **Restore**, and restore it. Importing replaces the whole configuration, so sign in again as `root` with the password you just gave the script. OPNsense creates a new self-signed certificate for the web UI.

**What the configuration contains:**

| Area | Settings |
|---|---|
| Interfaces | WAN (`hn0`), LAN (`hn1`), loopback `lo1` 169.254.0.1/32, VTIs `ipsec1` and `ipsec2` |
| IPsec | Two IKEv2 phase 1 entries (one per gateway instance), AES-256, SHA-256, DH group 2, route-based phase 2 |
| BGP (FRR) | ASN 65100, neighbors 169.254.21.1 and .2 (remote AS 65515) with the loopback as update source, advertises 192.168.100.0/24 |
| Firewall | Rules that allow IPsec on WAN and traffic between the LAN and the tunnels |

✅ **Checkpoint:** both tunnels are up.

- OPNsense: **VPN › IPsec › Status Overview** shows two connected phase 1 entries, each with an installed phase 2.
- Azure:

  ```bash
  az network vpn-connection show -g lab-vng-opn -n azure-to-branch1-conn --query connectionStatus -o tsv
  ```

  Expect `Connected`.

## Validate the lab

### 1. BGP sessions

```bash
gw=$(az network vnet-gateway list -g lab-vng-opn --query "[0].name" -o tsv)
az network vnet-gateway list-bgp-peer-status -g lab-vng-opn -n "$gw" -o table
```

Expect neighbor `169.254.0.1`, ASN 65100, state `Connected`, once for each gateway instance. On OPNsense, **Routing › Diagnostics › BGP** shows both neighbors as `Established`.

### 2. Routes learned on each side

```bash
az network vnet-gateway list-learned-routes -g lab-vng-opn -n "$gw" -o table
```

Expect `192.168.100.0/24` with origin `EBgp` from `169.254.0.1`. On OPNsense, **Routing › Diagnostics › BGP › IPv4 Routing Table** lists 10.0.0.0/24, 10.0.1.0/24 and 10.0.2.0/24, each with two paths, one per tunnel.

### 3. Effective routes on the VMs

```bash
bash validation.azcli
```

It prints VM IPs, the effective routes of every NIC, and BGP status. On the spoke VM NICs, `192.168.100.0/24` has next hop type `VirtualNetworkGateway`, with both gateway instances as next hops. On `branch1-vm1`, `0.0.0.0/0` points to the OPNsense LAN IP (`User`).

### 4. End-to-end traffic

- Branch VM: open `branch1-vm1` in **Serial console** in the Azure portal (it has no public IP), sign in, and ping a spoke VM:

  ```bash
  ping -c 4 <spoke1-vm-ip>
  tracepath -n <spoke1-vm-ip>   # first hop: the OPNsense LAN IP
  ```

- Hub or spoke VM: connect with **Azure Bastion** and ping `192.168.100.4` (`branch1-vm1`).

## Troubleshooting

| Symptom | Likely cause | Confirm | Fix |
|---|---|---|---|
| Step 1 fails on the VPN gateway with `NonAzSkusNotAllowedForVPNGateway` | The hub template asked for a non-AZ SKU | The error in the deployment's operation details names the SKU | Use `VpnGw1AZ` or higher ([SKU consolidation](https://learn.microsoft.com/azure/vpn-gateway/gateway-sku-consolidation)) |
| Tunnels stay down | Shared key mismatch: Step 3 was rerun after the config was generated | **VPN › IPsec › Log File** shows authentication failures | Rerun `4generate-configxml.sh` and import again |
| Tunnels stay down | Wrong peer IPs, or UDP 500/4500 blocked | Compare `remote-gateway` in the config with the gateway IPs; check the NSG | Regenerate the config; check `branch1-nva-nsg` |
| Tunnels up, BGP not established | os-frr not installed, or BGP disabled | **Routing › BGP** missing or disabled | Install os-frr (4a), then enable BGP and apply |
| BGP up, ping fails from the branch | UDR missing, or an OPNsense LAN rule blocks it | `az network nic show-effective-route-table` on `branch1-vm1`; **Firewall › Log Files › Live View** | Check route table `branch1-UDR` and the LAN rules |
| Web UI unreachable | Your public IP changed | `curl -4 ifconfig.io` vs. the `allow-https` rule | Update the rule's source IP |

More: [Create a site-to-site connection with the Azure CLI](https://learn.microsoft.com/azure/vpn-gateway/vpn-gateway-howto-site-to-site-resource-manager-cli), [BGP diagnostics](https://learn.microsoft.com/azure/vpn-gateway/bgp-diagnostics).

## Clean up

```bash
./5cleanup.sh
```

It deletes the `lab-vng-opn` resource group (about 15 minutes, in the background) and the generated `config-OPNsense.xml`.

## Challenges

**1. Fail a tunnel.** On OPNsense, disable the first phase 1 entry (**VPN › IPsec › Tunnel Settings**) and apply. Run a continuous ping from a spoke VM to `branch1-vm1` while you do it.

<details><summary>What to observe</summary>

One BGP peer drops on the gateway (`list-bgp-peer-status`), the spoke's effective route keeps a single next hop, and the ping continues with at most a few lost packets. Re-enable the tunnel and watch the second path return.

</details>

**2. Advertise a new branch network.** Add `192.168.200.0/24` to the BGP networks on OPNsense (**Routing › BGP**), with a matching route (a second loopback works).

<details><summary>What to observe</summary>

Without touching Azure, the prefix appears in `list-learned-routes` and in the spokes' effective routes. That's the case for BGP over static routes.

</details>

**3. Harden the IPsec policy.** DH group 2 is weak. Apply a custom IPsec/IKE policy on the connection (for example AES-256-GCM with DH group 14) with `az network vpn-connection ipsec-policy add`, then match it on both phase 1 entries in OPNsense.

<details><summary>Hint</summary>

A custom policy replaces Azure's default proposals: if both ends don't match exactly, the tunnels won't come back up. Check the supported values in [About VPN devices and IPsec/IKE parameters](https://learn.microsoft.com/azure/vpn-gateway/vpn-gateway-about-vpn-devices).

</details>

**4. Explain it.** Why does `branch1-lgw` need no address prefixes, and why can a single BGP peer address (169.254.0.1) serve two tunnels?

## Taking it to production

- Pick the gateway SKU for your throughput and tunnel count (`VpnGw2AZ` or higher), and use a custom IPsec policy with DH group 14 or higher.
- Run two OPNsense firewalls (see the [ILB lab](../branch/)), or put the two tunnels on two devices, so the branch has no single point of failure.
- Limit UDP 500/4500 on the NSG to the two gateway public IPs. Store the shared key in Azure Key Vault.
- Replace the self-signed web UI certificate, and manage OPNsense over a private path instead of a public IP.

## References

**Azure VPN Gateway**

- [What is VPN Gateway?](https://learn.microsoft.com/azure/vpn-gateway/vpn-gateway-about-vpngateways)
- [Highly available cross-premises connectivity](https://learn.microsoft.com/azure/vpn-gateway/vpn-gateway-highlyavailable)
- [Configure active/active VPN gateways](https://learn.microsoft.com/azure/vpn-gateway/active-active-portal)
- [About BGP and VPN Gateway](https://learn.microsoft.com/azure/vpn-gateway/vpn-gateway-bgp-overview) · [Configure BGP](https://learn.microsoft.com/azure/vpn-gateway/bgp-howto) · [BGP diagnostics](https://learn.microsoft.com/azure/vpn-gateway/bgp-diagnostics)
- [About VPN devices and IPsec/IKE parameters](https://learn.microsoft.com/azure/vpn-gateway/vpn-gateway-about-vpn-devices)
- [VPN Gateway SKU consolidation and migration](https://learn.microsoft.com/azure/vpn-gateway/gateway-sku-consolidation)
- [VPN Gateway pricing](https://azure.microsoft.com/pricing/details/vpn-gateway/)

**Azure networking**

- [Hub-spoke network topology](https://learn.microsoft.com/azure/architecture/networking/architecture/hub-spoke)
- [Virtual network peering and gateway transit](https://learn.microsoft.com/azure/virtual-network/virtual-network-peering-overview)
- [Virtual network traffic routing (UDRs)](https://learn.microsoft.com/azure/virtual-network/virtual-networks-udr-overview)
- [Diagnose a VM routing problem](https://learn.microsoft.com/azure/virtual-network/diagnose-network-routing-problem)
- [Azure Bastion](https://learn.microsoft.com/azure/bastion/bastion-overview) · [Serial console for Linux](https://learn.microsoft.com/troubleshoot/azure/virtual-machines/linux/serial-console-linux)

**OPNsense**

- [Virtual private networking](https://docs.opnsense.org/manual/vpnet.html)
- [IPsec: route-based (VTI) site-to-site](https://docs.opnsense.org/manual/how-tos/ipsec-s2s-conn-route.html)
- [Dynamic routing (FRR)](https://docs.opnsense.org/manual/dynamic_routing.html)
- [Configuration backups and restore](https://docs.opnsense.org/manual/backups.html)

**Standards**

- [RFC 4271 – BGP-4](https://datatracker.ietf.org/doc/html/rfc4271) · [RFC 7296 – IKEv2](https://datatracker.ietf.org/doc/html/rfc7296) · [RFC 3927 – IPv4 link-local addresses](https://datatracker.ietf.org/doc/html/rfc3927)
