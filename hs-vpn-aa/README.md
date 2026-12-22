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
- [End-to-end test](#end-to-end-test)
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

![Active/active VPN lab architecture: two spokes peered to a hub with an active/active VPN gateway, two IPsec tunnels across the internet to an OPNsense branch, with the spoke-to-branch and branch-to-spoke paths](./media/network-diagram.png)

*[Open in draw.io](https://app.diagrams.net/#Uhttps%3A%2F%2Fraw.githubusercontent.com%2Fdmauser%2Fazure-opnsense-labs%2Fmain%2Fhs-vpn-aa%2Fdiagram.drawio) to explore or edit it in your browser · Source: [diagram.drawio](diagram.drawio) (also opens in the draw.io extension for VS Code)*

| Component | Network | Details |
|---|---|---|
| **Hub VNet** (`az-hub`) | 10.0.0.0/24 | Active/active VPN gateway `az-hub-vpngw` in `GatewaySubnet` (10.0.0.32/27), Azure Bastion, test VM `az-hub-lxvm` (10.0.0.4) |
| **Spoke 1** (`az-spk1`) | 10.0.1.0/24 | Peered to the hub, uses the hub gateway (gateway transit), test VM `az-spk1-lxvm` (10.0.1.4) |
| **Spoke 2** (`az-spk2`) | 10.0.2.0/24 | Peered to the hub, uses the hub gateway (gateway transit), test VM `az-spk2-lxvm` (10.0.2.4) |
| **Branch VNet** (`branch1-vnet`) | 192.168.100.0/24 | `vm-subnet` .0/28 (test VM `branch1-vm1`, 192.168.100.4), `untrusted` .64/28 (OPNsense WAN), `trusted` .80/28 (OPNsense LAN, usually 192.168.100.84) |

| BGP | Azure VPN gateway | OPNsense (branch1) |
|---|---|---|
| ASN | 65515 | 65100 |
| BGP peer addresses | 169.254.21.1 (instance 0), 169.254.21.2 (instance 1) | 169.254.0.1 (loopback) |
| Tunnel interfaces | – | `ipsec1` 169.254.21.0 → 169.254.21.1, `ipsec2` 169.254.21.3 → 169.254.21.2 (each a /31) |
| Advertises | 10.0.0.0/24, 10.0.1.0/24, 10.0.2.0/24 | 192.168.100.0/24 |

## Key concepts

- **Active/active VPN gateway**: both gateway instances are live, each with its own public IP, and each builds a tunnel to your device. Traffic uses both; if one instance goes down, the other keeps carrying traffic. [Learn more](https://learn.microsoft.com/azure/vpn-gateway/vpn-gateway-highlyavailable)
- **Route-based IPsec with VTIs**: instead of matching traffic to policies, OPNsense creates a tunnel *interface* per tunnel (`ipsec1`, `ipsec2`). Anything routed to that interface is encrypted, which is what lets BGP pick the path. [Learn more](https://docs.opnsense.org/manual/how-tos/ipsec-s2s-conn-route.html)
- **APIPA BGP addresses**: Azure lets you peer BGP over link-local 169.254.21.0–169.254.22.255 addresses, which most third-party devices expect for VTI tunnels. This lab sets 169.254.21.1 and .2 on the gateway. [Learn more](https://learn.microsoft.com/azure/vpn-gateway/vpn-gateway-bgp-overview)
- **Loopback as BGP peer**: OPNsense peers from a loopback (169.254.0.1) that stays up whichever tunnel is up, so Azure's local network gateway needs only one BGP peer address.
- **Gateway transit**: spokes peered to the hub use the hub's VPN gateway, so routes learned over BGP show up in the spokes too. [Learn more](https://learn.microsoft.com/azure/virtual-network/virtual-network-peering-overview)
- **The VPN gateway SKU**: the hub gateway is `VpnGw1AZ` (Generation1). Microsoft stopped new non-AZ `VpnGw1`–`5` gateways on November 1, 2025, and retires existing ones on September 30, 2026; creating one now fails with `NonAzSkusNotAllowedForVPNGateway`. AZ SKUs work in every region: where a region has no availability zones, the gateway stays regional. [Learn more](https://learn.microsoft.com/azure/vpn-gateway/gateway-sku-consolidation)
- **User-defined routes**: in the branch, a route table sends `0.0.0.0/0` from `vm-subnet` to the OPNsense LAN NIC, so branch traffic goes through the firewall. [Learn more](https://learn.microsoft.com/azure/virtual-network/virtual-networks-udr-overview)

## Prerequisites

The lab runs in **Bash** or **PowerShell**: each script comes in both (`.sh` and `.ps1`), and every command below works in either shell unless a step shows separate Bash and PowerShell blocks.

### What you need

| Requirement | Details |
|---|---|
| **Azure subscription** | **Contributor** (or Owner) on the *subscription*, not just a resource group: the OPNsense template accepts the FreeBSD Marketplace image terms at subscription scope. |
| **vCPU quota** | 9 vCPUs in the B family in your region: 3 × `Standard_B2s` (hub and spoke VMs), 1 × `Standard_B2s` (OPNsense) and 1 × `Standard_B1ms` (branch VM). The check below shows your limit. |
| **A shell** | **Bash**: Linux, macOS, WSL or [Azure Cloud Shell](https://learn.microsoft.com/azure/cloud-shell/overview) (nothing to install).<br>**PowerShell**: Windows PowerShell 5.1 (built into Windows 10 and 11), or [PowerShell 7](https://learn.microsoft.com/powershell/scripting/install/installing-powershell) on Windows, Linux, macOS or Cloud Shell. |
| **Azure CLI** | [Install the Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) (already in Cloud Shell). The scripts call `az` in both shells; they were written for version 2.84. Run `az upgrade` if yours is older. |
| **curl and git** | Both are included in Windows 10 and 11 (as `curl.exe`), macOS, most Linux distributions and Cloud Shell. Without git, download the repository as a ZIP from GitHub. |
| **Password hashing (Bash only)** | `4generate-configxml.sh` hashes the OPNsense password with Python `bcrypt`, `htpasswd` or `openssl passwd -6`, whichever it finds first; `openssl` is in Cloud Shell, macOS and most Linux distributions. The PowerShell script needs nothing extra. |
| **A browser** | For the OPNsense web UI. It's reachable only from the public IP you deploy from. |

### Get the files

Bash:

```bash
git clone https://github.com/dmauser/azure-opnsense-labs.git
cd azure-opnsense-labs/hs-vpn-aa
chmod +x *.sh
```

PowerShell:

```powershell
git clone https://github.com/dmauser/azure-opnsense-labs.git
Set-Location azure-opnsense-labs/hs-vpn-aa
```

> ℹ️ If Windows blocks the script ("running scripts is disabled on this system"), allow scripts for **this PowerShell window only**: `Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass`. If you downloaded the ZIP instead of cloning, also run `Get-ChildItem *.ps1 | Unblock-File`. See [about_Execution_Policies](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_execution_policies).

### Sign in and choose your subscription

Both shells:

```bash
az login
az account set --subscription "<subscription name or ID>"
```

### Check your environment

Run these before Step 1. Each line should give the result in the comment.

Bash:

```bash
az version -o table                               # azure-cli 2.84 or later
az account show --query "{subscription:name, user:user.name}" -o table   # the subscription you chose
curl -4 -s --max-time 10 ifconfig.io; echo        # your public IPv4: the web UI will allow only this address
az provider show -n Microsoft.Network --query registrationState -o tsv   # Registered
az provider show -n Microsoft.Compute --query registrationState -o tsv   # Registered
az vm list-usage -l westus3 --query "[?name.value=='standardBSFamily'].{family:localName, used:currentValue, limit:limit}" -o table   # limit - used >= 9
command -v openssl htpasswd python3 | head -1     # at least one path: the password hasher for Step 4b
```

PowerShell:

```powershell
$PSVersionTable.PSVersion                         # 5.1 or 7.x
az version -o table                               # azure-cli 2.84 or later
az account show --query "{subscription:name, user:user.name}" -o table   # the subscription you chose
curl.exe -4 -s --max-time 10 ifconfig.io          # your public IPv4 (in PowerShell 7 on Linux or macOS, use curl)
az provider show -n Microsoft.Network --query registrationState -o tsv   # Registered
az provider show -n Microsoft.Compute --query registrationState -o tsv   # Registered
az vm list-usage -l westus3 --query "[?name.value=='standardBSFamily'].{family:localName, used:currentValue, limit:limit}" -o table   # limit - used >= 9
```

Use your own region instead of `westus3` if you deploy elsewhere. If a provider shows `NotRegistered`, run `az provider register -n <namespace>` and check again a few minutes later.

### Three helpers for the checkpoints

No VM in this lab has a public IP, and some checkpoints read OPNsense's own state. [Run Command](https://learn.microsoft.com/azure/virtual-machines/linux/run-command) runs a command on a VM through the Azure agent, with no network path needed. Define these once in the shell you use for the lab:

Bash:

```bash
rg=lab-vng-opn
vmrun()    { az vm run-command invoke -g "$rg" -n branch1-vm1    --command-id RunShellScript --scripts "$1" --query "value[0].message" -o tsv; }
opnrun()   { az vm run-command invoke -g "$rg" -n branch1-opnnva --command-id RunShellScript --scripts "$1" --query "value[0].message" -o tsv; }
spokerun() { az vm run-command invoke -g "$rg" -n az-spk1-lxvm   --command-id RunShellScript --scripts "$1" --query "value[0].message" -o tsv; }
```

PowerShell:

```powershell
$rg = 'lab-vng-opn'
function vmrun    { param([string]$Cmd) az vm run-command invoke -g $rg -n branch1-vm1    --command-id RunShellScript --scripts $Cmd --query 'value[0].message' -o tsv }
function opnrun   { param([string]$Cmd) az vm run-command invoke -g $rg -n branch1-opnnva --command-id RunShellScript --scripts $Cmd --query 'value[0].message' -o tsv }
function spokerun { param([string]$Cmd) az vm run-command invoke -g $rg -n az-spk1-lxvm   --command-id RunShellScript --scripts $Cmd --query 'value[0].message' -o tsv }
```

Each call takes 20–40 seconds. The output starts with `Enable succeeded:` and shows the command's `[stdout]` and `[stderr]`. The commands you pass run *on the VM* in Linux or FreeBSD, so they're the same whichever shell you use; that's why they're in quotes.

> 🔒 `opnrun` runs as **root** on the firewall. Anyone with Run Command rights on the VM has that access. In this lab, use it only to *read* state (`ifconfig`, `swanctl`, `vtysh`); configure OPNsense in its web UI.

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

Bash:

```bash
./1hub-deploy.sh
```

PowerShell:

```powershell
./1hub-deploy.ps1
```

**What happens:** the script asks for a region, username and password (12 characters or more), then deploys the hub, two peered spokes, a Linux VM in each, Azure Bastion, and the active/active VPN gateway with BGP (ASN 65515, APIPA addresses 169.254.21.1 and .2). The script takes about 30 minutes, most of it for the gateway; it waits and prints the elapsed time.

> 💡 **Save time:** Step 2 doesn't depend on the gateway. Open a second shell and start Step 2 right away: it waits for the resource group and the hub's NSG, then deploys in parallel.

✅ **Checkpoint:** the gateway is active/active with BGP.

```bash
az network vnet-gateway list -g lab-vng-opn --query "[].{name:name, sku:sku.name, activeActive:activeActive, asn:bgpSettings.asn}" -o table
az network vnet-gateway list -g lab-vng-opn --query "[0].bgpSettings.bgpPeeringAddresses[].customBgpIpAddresses[0]" -o tsv
```

Expected output:

```text
Name          Sku       ActiveActive    Asn
------------  --------  --------------  -----
az-hub-vpngw  VpnGw1AZ  True            65515
169.254.21.1
169.254.21.2
```

And the three Azure test VMs have their private IPs:

```bash
az vm list -g lab-vng-opn -d --query "[?starts_with(name,'az-')].{name:name, ip:privateIps}" -o table
```

```text
Name          Ip
------------  --------
az-hub-lxvm   10.0.0.4
az-spk1-lxvm  10.0.1.4
az-spk2-lxvm  10.0.2.4
```

## Step 2 – Deploy the OPNsense branch

Bash:

```bash
./2branch-deploy.sh
```

PowerShell:

```powershell
./2branch-deploy.ps1
```

**What happens:** the script builds `branch1-vnet` with three subnets, deploys OPNsense with two NICs (WAN on `untrusted`, LAN on `trusted`) from [opnazure](https://github.com/dmauser/opnazure), and adds an Ubuntu test VM `branch1-vm1` (192.168.100.4, no public IP) in `vm-subnet`. It then:

- sets the OPNsense `root` password to the password you entered;
- creates `branch1-nva-nsg`, which allows HTTPS only from your public IP, IKE/IPsec (UDP 500 and 4500), and private (RFC 1918) traffic, and applies it to the `untrusted` and `trusted` subnets;
- adds the route table `branch1-UDR`, which sends all `vm-subnet` traffic to the OPNsense LAN NIC.

It waits until OPNsense has finished installing (about 10 minutes), then prints the web UI address. Everything opnazure creates (the firewall VM and its disk, NICs and public IP) is tagged `deployedBy: opnazure` and `scenario: TwoNics`: `az resource list -g lab-vng-opn --tag deployedBy=opnazure -o table` lists it.

✅ **Checkpoint 1:** OPNsense runs and its web UI answers.

```bash
opnrun 'opnsense-version'
```

Expected output (the patch level may differ):

```text
Enable succeeded:
[stdout]
OPNsense 26.7.11p3 (amd64)

[stderr]
```

Then get the address, open `https://<that IP>` (accept the self-signed certificate warning) and sign in as `root` with your password:

```bash
az network public-ip show -g lab-vng-opn -n branch1-opnnva-PublicIP --query ipAddress -o tsv
```

✅ **Checkpoint 2:** the branch VM's default route points to the OPNsense LAN NIC.

```bash
az network nic show-effective-route-table -g lab-vng-opn -n branch1-vm1VMNic --query "value[?addressPrefix[0]=='0.0.0.0/0'].{source:source, state:state, hopType:nextHopType, nextHop:nextHopIpAddress[0]}" -o table
```

Expected output: the user route wins, and Azure's own internet route is `Invalid`.

```text
Source    State    HopType           NextHop
--------  -------  ----------------  --------------
Default   Invalid  Internet
User      Active   VirtualAppliance  192.168.100.84
```

The LAN IP is the first free address in the `trusted` subnet, usually 192.168.100.84.

## Step 3 – Create the Azure side of the VPN

Bash:

```bash
./3configureazpn.sh
```

PowerShell:

```powershell
./3configureazpn.ps1
```

**What happens:**

- **Local network gateway `branch1-lgw`:** Azure's description of your branch, with the OPNsense public IP, BGP ASN 65100 and BGP peer address 169.254.0.1. It needs no address prefixes: BGP will advertise them.
- **Connection `azure-to-branch1-conn`:** BGP enabled, with a random 32-character shared key. Set `VPN_PSK` first (`export VPN_PSK=...` or `$env:VPN_PSK = '...'`) if you want your own key.

✅ **Checkpoint:** the connection exists and waits for OPNsense.

```bash
az network local-gateway show -g lab-vng-opn -n branch1-lgw --query "{asn:bgpSettings.asn, peer:bgpSettings.bgpPeeringAddress}" -o table
az network vpn-connection show -g lab-vng-opn -n azure-to-branch1-conn --query "{provisioning:provisioningState, status:connectionStatus, bgp:enableBgp}" -o table
```

Expected output:

```text
Asn    Peer
-----  -----------
65100  169.254.0.1
Provisioning    Status    Bgp
--------------  --------  -----
Succeeded       Unknown   True
```

The status can also be `NotConnected`: either way, OPNsense isn't configured yet.

## Step 4 – Configure OPNsense

### 4a. Check the FRR plugin

BGP on OPNsense comes from the FRR plugin, `os-frr`. The opnazure template installs it while it sets up the firewall, so it should already be there. The configuration you import in 4c includes the BGP settings, but they only take effect with the plugin installed.

✅ **Checkpoint:** the plugin is installed.

```bash
opnrun 'pkg info -E os-frr'
```

Expected output: one line with the plugin and its version (yours may be newer):

```text
Enable succeeded:
[stdout]
os-frr-2.1_1

[stderr]
```

If `[stderr]` says `No package(s) matching os-frr`, install it in the web UI: **System › Firmware › Plugins**, then **os-frr**, and wait for it to finish.

### 4b. Generate the configuration

Bash:

```bash
./4generate-configxml.sh
```

PowerShell:

```powershell
./4generate-configxml.ps1
```

**What happens:** the script fills [config-vpn-template.xml](config-vpn-template.xml) with your two gateway instance IPs and the OPNsense public IP, reads the shared key back from the Azure connection, and asks for the OPNsense `root` password (use the same one), which it stores only as a hash. The result is `config-OPNsense.xml`, next to the script.

> 🔒 `config-OPNsense.xml` holds the shared key and your password hash. It is git-ignored: don't commit or share it, and delete it after the import (the cleanup script deletes it too).

✅ **Checkpoint:** every placeholder was replaced.

Bash:

```bash
grep -cE '__VPN_PSK__|__ROOT_PASSWORD_HASH__|a\.a\.a\.a|b\.b\.b\.b|c\.c\.c\.c' config-OPNsense.xml
```

PowerShell:

```powershell
(Select-String -Path config-OPNsense.xml -Pattern '__VPN_PSK__|__ROOT_PASSWORD_HASH__|a\.a\.a\.a|b\.b\.b\.b|c\.c\.c\.c').Count
```

Expected output: `0`.

### 4c. Import it

In the web UI, go to **System › Configuration › Backups**, choose `config-OPNsense.xml` under **Restore**, and restore it. Importing replaces the whole configuration, so sign in again as `root` with the password you just gave the script. OPNsense creates a new self-signed certificate for the web UI.

**What the configuration contains:**

| Area | Settings |
|---|---|
| Interfaces | WAN (`hn0`), LAN (`hn1`), loopback `lo1` 169.254.0.1, VTIs `ipsec1` (169.254.21.0 → 169.254.21.1) and `ipsec2` (169.254.21.3 → 169.254.21.2). OPNsense gives each VTI the smallest subnet that holds both ends, so these pairs make two separate /31s |
| IPsec | Two connections in **VPN › IPsec › Connections**, one per gateway instance: IKEv2, AES-256, SHA-256, DH group 2 (`modp1024`), pre-shared key, and a route-based child (`reqid` 1 and 2) bound to its VTI under **VPN › IPsec › Virtual Tunnel Interfaces** |
| BGP (FRR) | ASN 65100, neighbors 169.254.21.1 and .2 (remote AS 65515) with the loopback as update source, advertises 192.168.100.0/24, keepalive 10 s and hold time 30 s so a dead tunnel is noticed in about 30 seconds (BGP's default is 180) |
| Static routes | 10.0.0.0/8, 172.16.0.0/12 and 192.168.0.0/16 through the LAN gateway, so return traffic to the branch subnets leaves on the LAN |
| Firewall | Rules in **Firewall › Rules**: HTTPS to the WAN address, allow-all on LAN (any source, because the branch VM sits in `vm-subnet`, outside LAN net), IPsec and the loopback. Outbound NAT in hybrid mode |

✅ **Checkpoint 1:** both tunnels are up on OPNsense.

```bash
opnrun "swanctl --list-sas | grep -c ESTABLISHED; ifconfig ipsec1 | grep 'inet 169'; ifconfig ipsec2 | grep 'inet 169'"
```

Expected output:

```text
Enable succeeded:
[stdout]
2
	inet 169.254.21.0 --> 169.254.21.1 netmask 0xfffffffe
	inet 169.254.21.3 --> 169.254.21.2 netmask 0xfffffffe

[stderr]
no files found matching '/usr/local/etc/strongswan.opnsense.d/*.conf'
```

The `[stderr]` line is harmless: it means no extra strongSwan settings are configured.

In the web UI, **VPN › IPsec › Status Overview** shows the same two connections as established, each with an installed child.

✅ **Checkpoint 2:** Azure sees the connection.

```bash
az network vpn-connection show -g lab-vng-opn -n azure-to-branch1-conn --query connectionStatus -o tsv
```

Expected output: `Connected`. It can take a minute or two after the import.

## Validate the lab

### 1. BGP sessions

```bash
az network vnet-gateway list-bgp-peer-status -g lab-vng-opn -n az-hub-vpngw --query "value[?neighbor=='169.254.0.1'].{neighbor:neighbor, asn:asn, state:state}" -o table
```

Expected output: one session per gateway instance.

```text
Neighbor     Asn    State
-----------  -----  ---------
169.254.0.1  65100  Connected
169.254.0.1  65100  Connected
```

On OPNsense:

```bash
opnrun "/usr/local/bin/vtysh -c 'show ip bgp summary'"
```

Expected output (the counters and times differ):

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
169.254.21.1    4      65515         8         9        4    0    0 00:04:43            3        4 N/A
169.254.21.2    4      65515         8         9        4    0    0 00:04:43            3        4 N/A
```

A number in `State/PfxRcd` (the prefixes received) means the session is up; a word such as `Active` or `Connect` means it isn't. FRR also prints `SO_RCVBUF set to 2097152` warnings under `[stderr]`: they're harmless. The web UI shows the same under **Routing › Diagnostics › BGP**.

### 2. Routes learned on each side

```bash
az network vnet-gateway list-learned-routes -g lab-vng-opn -n az-hub-vpngw --query "value[?origin=='EBgp'].{prefix:network, nextHop:nextHop, asPath:asPath}" -o table
```

Expected output: the branch prefix, learned once by each gateway instance.

```text
Prefix            NextHop      AsPath
----------------  -----------  --------
192.168.100.0/24  169.254.0.1  65100
192.168.100.0/24  169.254.0.1  65100
```

On OPNsense:

```bash
opnrun "/usr/local/bin/vtysh -c 'show ip route bgp'"
```

Expected output (after the route-code legend):

```text
B>* 10.0.0.0/24 [20/0] via 169.254.21.1, ipsec1, weight 1, 00:05:36
  *                    via 169.254.21.2, ipsec2, weight 1, 00:05:36
B>* 10.0.1.0/24 [20/0] via 169.254.21.1, ipsec1, weight 1, 00:05:36
  *                    via 169.254.21.2, ipsec2, weight 1, 00:05:36
B>* 10.0.2.0/24 [20/0] via 169.254.21.1, ipsec1, weight 1, 00:05:36
  *                    via 169.254.21.2, ipsec2, weight 1, 00:05:36
```

FRR has two paths per prefix, one per tunnel. The firewall's kernel keeps only one of them, because OPNsense runs with `net.route.multipath=0`:

```bash
opnrun 'sysctl net.route.multipath; netstat -rn -f inet | grep ^10.0.'
```

```text
net.route.multipath: 0
10.0.0.0/24        169.254.21.1       UG1          ipsec1
10.0.0.0/8         192.168.100.81     UGS             hn1
10.0.1.0/24        169.254.21.1       UG1          ipsec1
10.0.2.0/24        169.254.21.1       UG1          ipsec1
```

The `/24` routes come from BGP. The `10.0.0.0/8` route is one of the config's static routes through the LAN gateway; the more specific `/24`s win.

So traffic from the branch to Azure uses one tunnel at a time, while traffic from Azure to the branch uses both: each gateway instance sends over its own tunnel. Either tunnel can carry everything if the other fails (challenge 1).

### 3. Effective routes on a spoke VM

Bash:

```bash
spk1nic=$(az network nic list -g lab-vng-opn --query "[?contains(name,'spk1')].name | [0]" -o tsv)
az network nic show-effective-route-table -g lab-vng-opn -n "$spk1nic" --query "value[?addressPrefix[0]=='192.168.100.0/24'].{source:source, hopType:nextHopType, nextHops:join(', ', nextHopIpAddress)}" -o table
```

PowerShell:

```powershell
$spk1nic = az network nic list -g lab-vng-opn --query "[?contains(name,'spk1')].name | [0]" -o tsv
az network nic show-effective-route-table -g lab-vng-opn -n $spk1nic --query "value[?addressPrefix[0]=='192.168.100.0/24'].{source:source, hopType:nextHopType, nextHops:join(', ', nextHopIpAddress)}" -o table
```

Expected output: the route comes from the gateway (gateway transit through the peering), with both instances as next hops.

```text
Source                 HopType                NextHops
---------------------  ---------------------  ----------------------
VirtualNetworkGateway  VirtualNetworkGateway  10.0.0.36, 10.0.0.37
```

The gateway instance IPs may differ. [validation.azcli](validation.azcli) runs this and more for every VM, section by section.

### 4. End-to-end traffic

From the branch to a spoke:

```bash
vmrun 'ping -c 4 -W 2 10.0.1.4; tracepath -n -m 4 10.0.1.4'
```

Expect `4 packets transmitted, 4 received, 0% packet loss`, and in the tracepath the OPNsense LAN IP (192.168.100.84) as the first hop.

From a spoke to the branch:

```bash
spokerun 'ping -c 4 -W 2 192.168.100.4'
```

Expect `0% packet loss`. If the first packets are lost, run it again: the tunnels and routes may still be converging.

## End-to-end test

Run this after the lab works. Each line prints `PASS` or `FAIL`; all should pass.

Bash:

```bash
rg=lab-vng-opn
chk() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1 (got '$2', expected '$3')"; fi; }
chk "gateway active/active" "$(az network vnet-gateway show -g $rg -n az-hub-vpngw --query activeActive -o tsv)" "true"
chk "connection connected"  "$(az network vpn-connection show -g $rg -n azure-to-branch1-conn --query connectionStatus -o tsv)" "Connected"
chk "2 BGP sessions up"     "$(az network vnet-gateway list-bgp-peer-status -g $rg -n az-hub-vpngw --query "length(value[?neighbor=='169.254.0.1' && state=='Connected'])" -o tsv)" "2"
chk "branch prefix learned" "$(az network vnet-gateway list-learned-routes -g $rg -n az-hub-vpngw --query "length(value[?network=='192.168.100.0/24' && origin=='EBgp']) > \`0\`" -o tsv)" "true"
chk "branch to spoke1"      "$(vmrun 'ping -c 3 -W 2 10.0.1.4 >/dev/null && echo ok' | grep -c '^ok')" "1"
chk "spoke1 to branch"      "$(spokerun 'ping -c 3 -W 2 192.168.100.4 >/dev/null && echo ok' | grep -c '^ok')" "1"
```

PowerShell:

```powershell
$rg = 'lab-vng-opn'
function chk($name, $got, $want) { if ("$got".Trim() -eq $want) { "PASS $name" } else { "FAIL $name (got '$got', expected '$want')" } }
chk 'gateway active/active' (az network vnet-gateway show -g $rg -n az-hub-vpngw --query activeActive -o tsv) 'true'
chk 'connection connected'  (az network vpn-connection show -g $rg -n azure-to-branch1-conn --query connectionStatus -o tsv) 'Connected'
chk '2 BGP sessions up'     (az network vnet-gateway list-bgp-peer-status -g $rg -n az-hub-vpngw --query "length(value[?neighbor=='169.254.0.1' && state=='Connected'])" -o tsv) '2'
chk 'branch prefix learned' (az network vnet-gateway list-learned-routes -g $rg -n az-hub-vpngw --query "length(value[?network=='192.168.100.0/24' && origin=='EBgp']) > ``0``" -o tsv) 'true'
chk 'branch to spoke1'      @(vmrun 'ping -c 3 -W 2 10.0.1.4 >/dev/null && echo ok' | Select-String '^ok').Count '1'
chk 'spoke1 to branch'      @(spokerun 'ping -c 3 -W 2 192.168.100.4 >/dev/null && echo ok' | Select-String '^ok').Count '1'
```

## Troubleshooting

| Symptom | Likely cause | Confirm | Fix |
|---|---|---|---|
| Step 1 fails on the VPN gateway with `NonAzSkusNotAllowedForVPNGateway` | The hub template asked for a non-AZ SKU | The error in the deployment's operation details names the SKU | Use `VpnGw1AZ` or higher ([SKU consolidation](https://learn.microsoft.com/azure/vpn-gateway/gateway-sku-consolidation)) |
| A script stops with `Could not determine your public IP` | `ifconfig.io` unreachable, or it returned something other than an IPv4 address | `curl -4 -s ifconfig.io` | Retry, or set `mypip` in `2branch-deploy` to the address you browse from. The scripts never fall back to "any" |
| Step 2 waits for `<region>-default-nsg` and times out | Step 1 failed before the hub template created its NSG | `az deployment group list -g lab-vng-opn -o table` | Fix and rerun Step 1, then Step 2 |
| Step 4b stops before writing the file | Step 3 hasn't run (no connection, so no shared key), or the hub deployment hasn't finished | `az network vpn-connection show -g lab-vng-opn -n azure-to-branch1-conn` | Run Step 3 first |
| Tunnels stay down | Shared key mismatch: Step 3 was rerun after the config was generated | **VPN › IPsec › Log File** shows authentication failures | Rerun Step 4b and import again |
| Tunnels stay down | Wrong peer IPs, or UDP 500/4500 blocked | Compare the remote addresses in **VPN › IPsec › Connections** with `az network vnet-gateway show -g lab-vng-opn -n az-hub-vpngw --query "ipConfigurations[].publicIPAddress.id"`; check `branch1-nva-nsg` | Regenerate the config (4b) and import it |
| After the import, no tunnels come up and **Firewall › Rules** is empty | The XML came from an older copy of the template, with legacy IPsec phase 1/phase 2 entries and legacy firewall rules. OPNsense 26.x ignores both | `opnrun "grep -c '<phase1>' /conf/config.xml"` prints more than 0 | Get the current `config-vpn-template.xml`, rerun Step 4b and import again |
| Tunnels up, BGP not established | os-frr missing, or BGP disabled | `opnrun 'pkg info -E os-frr'`; **Routing › BGP** | Install os-frr (4a), then enable BGP and apply |
| BGP up, ping fails from the branch | UDR missing, or an OPNsense rule blocks it | Step 2 checkpoint 2; **Firewall › Log Files › Live View** | Reassociate `branch1-UDR` with `vm-subnet`; check the LAN rules |
| Ping works one way only | Return route missing on OPNsense or in Azure | `opnrun 'netstat -rn -f inet'` shows the spoke prefixes on `ipsec1`/`ipsec2`; Validation 3 | Check BGP on both sides |
| Web UI unreachable | Your public IP changed | `curl -4 ifconfig.io` vs. the `allow-https` rule in `branch1-nva-nsg` | Update the rule's source IP |
| `opnrun` fails with `Exec format error` | The OPNsense VM was deployed with `EnableRunCommand=false` | The error text | Use the web UI or the serial console instead |

More: [Create a site-to-site connection with the Azure CLI](https://learn.microsoft.com/azure/vpn-gateway/vpn-gateway-howto-site-to-site-resource-manager-cli), [BGP diagnostics](https://learn.microsoft.com/azure/vpn-gateway/bgp-diagnostics).

## Clean up

Bash:

```bash
./5cleanup.sh
```

PowerShell:

```powershell
./5cleanup.ps1
```

It deletes the `lab-vng-opn` resource group (about 15 minutes, in the background) and the generated `config-OPNsense.xml`.

✅ **Checkpoint:** a few minutes later, the resource group is gone.

```bash
az group exists -n lab-vng-opn
```

Expected output: `false`.

## Challenges

**1. Fail a tunnel.** Start a two-minute ping from a spoke VM to the branch, `spokerun 'ping -c 120 -W 1 192.168.100.4 | tail -2'`, in one shell. While it runs, disable the first connection on OPNsense (**VPN › IPsec › Connections**, untick *Azure VPN gateway instance 0*) and apply.

<details><summary>What to observe</summary>

The ping loses about 25–30 packets, then carries on: that's the BGP hold time (30 seconds in this config). Until it expires, both sides still send over the dead tunnel. In the test run, 120 pings lost 25 in each direction. Then one BGP peer shows `Connecting` on the gateway (`list-bgp-peer-status`), the spoke's effective route keeps a single next hop, and `netstat -rn` on OPNsense moves the spoke prefixes to `ipsec2`. Re-enable the connection and watch the second path return within a minute. With BGP's default 180-second hold time the outage would last about three minutes; [BFD](https://docs.opnsense.org/manual/dynamic_routing.html) is how real networks get it under a second.

</details>

**2. Advertise a new branch network.** In **Routing › BGP**, add `192.168.200.0/24` to **Network** and apply. Check `list-learned-routes` (Validation 2) and the spoke's effective routes. Then tick **Network Import-Check**, apply, and check again.

<details><summary>What to observe</summary>

Without touching Azure, `192.168.200.0/24` appears on both gateway instances and in the spoke's effective routes, although nothing in the branch uses it. That's the case for BGP over static routes, and also its risk: this config turns off the network import check, so FRR advertises every network you list, whether or not it can reach it.

With the check on, FRR advertises only networks that exactly match a route in its table, and *both* prefixes disappear, even `192.168.100.0/24`: the firewall only has its `/28` subnets and the broader static routes, no exact `/24`. Branch connectivity stops. That's why the lab turns the check off. In production, leave it on and add a static route that matches each advertised network exactly, so you never advertise a network you can't reach. Untick the check, remove `192.168.200.0/24` and apply to restore the lab.

</details>

**3. Harden the IPsec policy.** DH group 2 is weak. Apply a custom IPsec/IKE policy on the connection (for example AES-256-GCM with DH group 14) with `az network vpn-connection ipsec-policy add`, then match it in OPNsense on both connections (**Proposals**) and both children (**ESP proposals**).

<details><summary>Hint</summary>

A custom policy replaces Azure's default proposals: if both ends don't match exactly, the tunnels won't come back up. Check the supported values in [About VPN devices and IPsec/IKE parameters](https://learn.microsoft.com/azure/vpn-gateway/vpn-gateway-about-vpn-devices).

</details>

**4. Explain it.** Why does `branch1-lgw` need no address prefixes, and why can a single BGP peer address (169.254.0.1) serve two tunnels?

<details><summary>Answer</summary>

With BGP, the gateway learns the branch prefixes from the BGP session, so the local network gateway only needs a route to the BGP peer address: Azure adds a /32 for 169.254.0.1 itself. The peer address lives on the OPNsense loopback, not on a tunnel, so it stays reachable over either VTI. Each gateway instance opens its own BGP session to it through its own tunnel, and if one tunnel drops, only that instance's session goes down.

</details>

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
- [Run scripts in a Linux VM with Run Command](https://learn.microsoft.com/azure/virtual-machines/linux/run-command)
- [Azure Bastion](https://learn.microsoft.com/azure/bastion/bastion-overview) · [Serial console for Linux](https://learn.microsoft.com/troubleshoot/azure/virtual-machines/linux/serial-console-linux)

**OPNsense**

- [Virtual private networking](https://docs.opnsense.org/manual/vpnet.html)
- [IPsec: route-based (VTI) site-to-site](https://docs.opnsense.org/manual/how-tos/ipsec-s2s-conn-route.html)
- [Dynamic routing (FRR)](https://docs.opnsense.org/manual/dynamic_routing.html)
- [Configuration backups and restore](https://docs.opnsense.org/manual/backups.html)

**Standards**

- [RFC 4271 – BGP-4](https://datatracker.ietf.org/doc/html/rfc4271) · [RFC 7296 – IKEv2](https://datatracker.ietf.org/doc/html/rfc7296) · [RFC 3927 – IPv4 link-local addresses](https://datatracker.ietf.org/doc/html/rfc3927)
