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

![WireGuard lab architecture: a Linux client VNet with a NAT gateway, the internet, and the OPNsense VNet with WAN, LAN and VM subnets, showing the tunnel path to az-wg-vm1 and the reply path through the route table](./media/diagram.png)

*[Open in draw.io](https://app.diagrams.net/#Uhttps%3A%2F%2Fraw.githubusercontent.com%2Fdmauser%2Fazure-opnsense-labs%2Fmain%2Fwireguard%2Fdiagram.drawio) to explore or edit it in your browser · Source: [diagram.drawio](diagram.drawio) (also opens in the draw.io extension for VS Code)*

| Component | Resource group | Network | Details |
|---|---|---|---|
| **OPNsense VNet** (`az-wg-vnet`) | `lab-wg-nva` | 192.168.100.0/24 | `vm-subnet` .0/28, `untrusted` .64/28 (WAN, public IP), `trusted` .80/28 (LAN, usually **192.168.100.84**, Azure gateway .81 = `LAN_GW`) |
| **Test VM** (`az-wg-vm1`) | `lab-wg-nva` | 192.168.100.4 | Private only, reached through the tunnel. Route table `az-wg-UDR` sends its traffic to the OPNsense LAN NIC |
| **WireGuard tunnel** | – | 10.10.10.0/24 | OPNsense 10.10.10.1, clients from 10.10.10.2 |
| **Client VNet** (`wg-client-vnet`) | `lab-wg-client` | 192.168.10.0/24 | `wgclient-vm1`…`N` in `main` (.0/28), outbound through the NAT gateway `wg-client-natgw` |

**Traffic path:** client `wg0` → internet → OPNsense public IP, UDP 51820 → WireGuard interface → OPNsense LAN → `az-wg-vm1`. The reply goes back through the UDR on `vm-subnet` → OPNsense LAN → tunnel.

## Key concepts

- **Network virtual appliance (NVA) with two NICs**: OPNsense has a WAN NIC with a public IP and a LAN NIC in a private subnet, and forwards between them. Azure must have IP forwarding enabled on the NICs; the template does this. [Learn more](https://learn.microsoft.com/azure/virtual-network/virtual-network-network-interface#enable-or-disable-ip-forwarding)
- **User-defined route (UDR)**: `az-wg-UDR` sends everything from `vm-subnet` (`0.0.0.0/0`) to the OPNsense LAN IP. Without it, `az-wg-vm1` would reply directly instead of through the firewall, and the tunnel traffic would break. [Learn more](https://learn.microsoft.com/azure/virtual-network/virtual-networks-udr-overview)
- **Static routes on OPNsense**: OPNsense's default route points to the WAN. Routes for the private (RFC 1918) ranges via `LAN_GW` (the Azure gateway of the trusted subnet) tell it to reach Azure VNets through the LAN NIC. [Learn more](https://docs.opnsense.org/manual/routes.html)
- **Cryptokey routing**: each WireGuard peer has a public key and a list of `AllowedIPs`. Outbound, `AllowedIPs` decides which destinations go into the tunnel; inbound, it decides which source IPs a peer may use. [Learn more](https://www.wireguard.com/#cryptokey-routing)
- **Interface assignment**: OPNsense only lets you write firewall rules for an interface it knows about. Assigning the WireGuard device gives it a **WireGuard** rules tab, and makes its network part of automatic outbound NAT. [Learn more](https://docs.opnsense.org/manual/how-tos/wireguard-client.html)
- **Stateful filtering**: OPNsense keeps a state for each connection it allows, and lets the replies through without another rule, whichever interface they arrive on. A rule is only needed where a connection *starts*. [Learn more](https://docs.opnsense.org/manual/firewall.html)
- **NSG vs. OPNsense rules**: the Azure NSG filters before traffic reaches the VM (UDP 51820 in, HTTPS only from you); OPNsense rules filter inside the firewall. Both must allow the traffic. [Learn more](https://learn.microsoft.com/azure/virtual-network/network-security-groups-overview)
- **Explicit outbound for the clients**: VNets created with current network API versions get [private subnets](https://learn.microsoft.com/azure/virtual-network/ip-services/default-outbound-access) with no implicit internet access. The client VMs have no public IP, yet they need the internet to install WireGuard and reach OPNsense, so `2client-deploy` attaches a [NAT gateway](https://learn.microsoft.com/azure/nat-gateway/nat-overview) (`wg-client-natgw`). It also gives the clients one predictable public IP: the endpoint OPNsense sees.

## Prerequisites

The lab runs in **Bash** or **PowerShell**: each script comes in both (`.sh` and `.ps1`), and every command below works in either shell unless a step shows separate Bash and PowerShell blocks.

### What you need

| Requirement | Details |
|---|---|
| **Azure subscription** | **Contributor** (or Owner) on the *subscription*, not just a resource group: the OPNsense template accepts the FreeBSD Marketplace image terms at subscription scope. |
| **vCPU quota** | 3 vCPUs in your region: 2 in the DSv2 family (OPNsense and `az-wg-vm1`) and 1 in the B family per client. The check below shows your limits. |
| **A shell** | **Bash**: Linux, macOS, WSL or [Azure Cloud Shell](https://learn.microsoft.com/azure/cloud-shell/overview) (nothing to install).<br>**PowerShell**: Windows PowerShell 5.1 (built into Windows 10 and 11), or [PowerShell 7](https://learn.microsoft.com/powershell/scripting/install/installing-powershell) on Windows, Linux, macOS or Cloud Shell. |
| **Azure CLI** | [Install the Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) (already in Cloud Shell). The scripts call `az` in both shells; they were written for version 2.84. Run `az upgrade` if yours is older. |
| **curl and git** | Both are included in Windows 10 and 11 (as `curl.exe`), macOS, most Linux distributions and Cloud Shell. Without git, download the repository as a ZIP from GitHub. |
| **A browser** | For the OPNsense web UI (reachable only from the public IP you deploy from) and the Azure portal's serial console. |

### Get the files

Bash:

```bash
git clone https://github.com/dmauser/azure-opnsense-labs.git
cd azure-opnsense-labs/wireguard
chmod +x *.sh
```

PowerShell:

```powershell
git clone https://github.com/dmauser/azure-opnsense-labs.git
Set-Location azure-opnsense-labs/wireguard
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
az vm list-usage -l westus3 --query "[?name.value=='standardDSv2Family' || name.value=='standardBSFamily'].{family:localName, used:currentValue, limit:limit}" -o table   # limit - used >= 2 (DSv2) and >= 1 (B)
```

PowerShell:

```powershell
$PSVersionTable.PSVersion                         # 5.1 or 7.x
az version -o table                               # azure-cli 2.84 or later
az account show --query "{subscription:name, user:user.name}" -o table   # the subscription you chose
curl.exe -4 -s --max-time 10 ifconfig.io          # your public IPv4 (in PowerShell 7 on Linux or macOS, use curl)
az provider show -n Microsoft.Network --query registrationState -o tsv   # Registered
az provider show -n Microsoft.Compute --query registrationState -o tsv   # Registered
az vm list-usage -l westus3 --query "[?name.value=='standardDSv2Family' || name.value=='standardBSFamily'].{family:localName, used:currentValue, limit:limit}" -o table   # limit - used >= 2 (DSv2) and >= 1 (B)
```

Use your own region instead of `westus3` if you deploy elsewhere. If a provider shows `NotRegistered`, run `az provider register -n <namespace>` and check again a few minutes later.

### Three helpers for the checkpoints

The VMs have no public IP, and some checkpoints read OPNsense's own state. [Run Command](https://learn.microsoft.com/azure/virtual-machines/linux/run-command) runs a command on a VM through the Azure agent, with no network path needed. Define these once in the shell you use for the lab:

Bash:

```bash
vmrun()     { az vm run-command invoke -g lab-wg-nva    -n az-wg-vm1    --command-id RunShellScript --scripts "$1" --query "value[0].message" -o tsv; }
opnrun()    { az vm run-command invoke -g lab-wg-nva    -n az-wg-opnnva --command-id RunShellScript --scripts "$1" --query "value[0].message" -o tsv; }
clientrun() { az vm run-command invoke -g lab-wg-client -n wgclient-vm1 --command-id RunShellScript --scripts "$1" --query "value[0].message" -o tsv; }
```

PowerShell:

```powershell
function vmrun     { param([string]$Cmd) az vm run-command invoke -g lab-wg-nva    -n az-wg-vm1    --command-id RunShellScript --scripts $Cmd --query 'value[0].message' -o tsv }
function opnrun    { param([string]$Cmd) az vm run-command invoke -g lab-wg-nva    -n az-wg-opnnva --command-id RunShellScript --scripts $Cmd --query 'value[0].message' -o tsv }
function clientrun { param([string]$Cmd) az vm run-command invoke -g lab-wg-client -n wgclient-vm1 --command-id RunShellScript --scripts $Cmd --query 'value[0].message' -o tsv }
```

Each call takes 20–40 seconds. The output starts with `Enable succeeded:` and shows the command's `[stdout]` and `[stderr]`. The commands you pass run *on the VM* in Linux or FreeBSD, so they're the same whichever shell you use; that's why they're in single quotes.

> 🔒 `opnrun` runs as **root** on the firewall. Anyone with Run Command rights on the VM has that access. In this lab, use it only to *read* state (`wg show`, `pfctl`, `netstat`); configure OPNsense in its web UI.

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

Bash:

```bash
./1nva-deploy.sh
```

PowerShell:

```powershell
./1nva-deploy.ps1
```

**What happens:** the script asks for a region, username and password, then creates `lab-wg-nva` with:

- `az-wg-vnet` and its three subnets, and the test VM `az-wg-vm1` (192.168.100.4) in `vm-subnet`, with no public IP;
- OPNsense 26.7 with two NICs from [opnazure](https://github.com/dmauser/opnazure), with `root` set to your password;
- the NSG `az-wg-nva-nsg` on the OPNsense subnets: HTTPS only from your public IP, WireGuard (UDP 51820) from anywhere, and private traffic;
- the route table `az-wg-UDR`, sending `vm-subnet` traffic to the OPNsense LAN NIC.

Everything opnazure creates (the firewall VM and its disk, NICs and public IP) is tagged `deployedBy: opnazure` and `scenario: TwoNics`: `az resource list -g lab-wg-nva --tag deployedBy=opnazure -o table` lists it.

It takes 15–20 minutes.

> 🔒 If you run the script in Cloud Shell, the HTTPS rule allows Cloud Shell's IP, not yours. Set `mypip` (Bash) or `$mypip` (PowerShell) in the script to the IP you browse from.

✅ **Checkpoint:** `az-wg-vm1` sends everything to OPNsense.

```bash
az network nic show-effective-route-table -g lab-wg-nva -n az-wg-vm1VMNic -o table
```

```text
Source    State    Address Prefix    Next Hop Type     Next Hop IP
--------  -------  ----------------  ----------------  --------------
Default   Active   192.168.100.0/24  VnetLocal
Default   Invalid  0.0.0.0/0         Internet
User      Active   0.0.0.0/0         VirtualAppliance  192.168.100.84
```

Then sign in to OPNsense:

```bash
az network public-ip show -g lab-wg-nva -n az-wg-opnnva-PublicIP --query ipAddress -o tsv
```

Open `https://<that IP>`, accept the self-signed certificate warning, and sign in as `root` with your password.

## Step 2 – Deploy the WireGuard clients

Bash:

```bash
./2client-deploy.sh
```

PowerShell:

```powershell
./2client-deploy.ps1
```

**What happens:** the script creates `lab-wg-client` with `wg-client-vnet` (192.168.10.0/24) and as many Ubuntu client VMs as you ask for (`wgclient-vm1`, `wgclient-vm2`, …), with no public IP, a NAT gateway for outbound access, and boot diagnostics on for the serial console. It prints the NAT gateway's public IP: that's the address OPNsense sees as the client endpoint. You can run it in a second shell while Step 1 is still deploying.

✅ **Checkpoint:** the clients are running, and they reach the internet through the NAT gateway.

```bash
az vm list -g lab-wg-client -d --query "[].{name:name, state:powerState, ip:privateIps}" -o table
clientrun 'curl -4 -s -m 8 ifconfig.io'
```

```text
Name          State       Ip
------------  ----------  ------------
wgclient-vm1  VM running  192.168.10.4
```

The `clientrun` output shows the IP the script printed (the NAT gateway's public IP).

## Step 3 – Configure WireGuard on OPNsense

Do each part in the OPNsense web UI, and click **Apply** whenever OPNsense offers it.

### 3a. Static routes to Azure

**System › Routes › Configuration**: add three routes, each with gateway `LAN_GW`:

| Network | Gateway | Description |
|---|---|---|
| `10.0.0.0/8` | `LAN_GW` | RFC 1918 via LAN |
| `172.16.0.0/12` | `LAN_GW` | RFC 1918 via LAN |
| `192.168.0.0/16` | `LAN_GW` | RFC 1918 via LAN |

**Why:** OPNsense's default route points to the WAN. These routes send traffic for Azure VNets, including `vm-subnet`, out of the LAN NIC.

![System › Routes › Configuration](./media/system-routes-configuration.png)

✅ **Checkpoint:** OPNsense routes the private ranges through the LAN NIC (`hn1`).

```bash
opnrun 'netstat -rn -f inet | grep -e ^10.0.0.0/8 -e ^172.16.0.0/12 -e ^192.168.0.0/16'
```

```text
10.0.0.0/8         192.168.100.81     UGS             hn1
172.16.0.0/12      192.168.100.81     UGS             hn1
192.168.0.0/16     192.168.100.81     UGS             hn1
```

### 3b. WireGuard instance

**VPN › WireGuard › Instances**: add an instance, then tick **Enable WireGuard** on the page and **Apply**.

| Field | Value |
|---|---|
| Enabled | ✔ |
| Name | `wg-server` |
| Public key / Private key | Click the gear icon to **Generate** a new key pair |
| Listen port | `51820` |
| Tunnel address | `10.10.10.1/24` |

![VPN › WireGuard › Instances](./media/vpn-wireguard-configuration.png)

✅ **Checkpoint:** the instance listens on UDP 51820.

```bash
opnrun 'wg show wg0 listen-port'
```

```text
51820
```

### 3c. Assign the WireGuard interface

**Interfaces › Assignments**: add the device `wg0 (WireGuard - wg-server)` with the description `WireGuard`, and save.

![Interfaces › Assignments](./media/interfaces-assignments.png)
![Interfaces › Assignments, saved](./media/interfaces-assignments2.png)

**Interfaces › WireGuard**: tick **Enable interface** and **Prevent interface removal**, and save. Leave IPv4 configuration as **None**: the instance already sets the tunnel address.

![Interfaces › WireGuard](./media/interfaces-wireguard.png)

**Why:** assigning the interface gives it a **WireGuard** rules tab and makes OPNsense treat the tunnel like any other network, including automatic outbound NAT for 10.10.10.0/24.

✅ **Checkpoint:** `wg0` has the tunnel address.

```bash
opnrun 'ifconfig wg0 | grep inet'
```

```text
	inet 10.10.10.1 netmask 0xffffff00
```

### 3d. Firewall rules

Add three rules, then **Apply** on each tab.

**Firewall › Rules › WAN**: let the handshake in.

| Field | Value |
|---|---|
| Action | Pass |
| Protocol | UDP |
| Destination | WAN address |
| Destination port range | `51820` |
| Description | Allow WireGuard |

![Firewall › Rules › WAN](./media/firewall-rules-wan.png)
![Firewall › Rules › WAN, applied](./media/firewall-rules-wan2.png)

**Firewall › Rules › WireGuard**: let the clients' traffic out of the tunnel.

| Field | Value |
|---|---|
| Action | Pass |
| Protocol | any |
| Source | `WireGuard net` |
| Destination | any |
| Description | Allow WireGuard clients |

![Firewall › Rules › WireGuard](./media/firewall-rules-wireguard.png)

**Firewall › Rules › LAN**: let `az-wg-vm1` start connections to the clients.

| Field | Value |
|---|---|
| Action | Pass |
| Protocol | any |
| Source | `192.168.100.0/28` |
| Destination | `10.10.10.0/24` |
| Description | Allow vm-subnet to WireGuard clients |

**Why three rules:** OPNsense checks rules on the interface where a connection *arrives*. Client connections arrive on WAN (the encrypted UDP packets) and then on WireGuard (the decrypted traffic). Replies from `az-wg-vm1` match the state those connections created, so they need no rule. But anything `az-wg-vm1` *starts* arrives on LAN, and the default LAN rule only covers `LAN net`, the trusted subnet (192.168.100.80/28), not `vm-subnet`.

✅ **Checkpoint:** the three rules are loaded in the packet filter (`hn0` is WAN, `hn1` LAN). `WireGuard net` shows as `(wg0:network)`: pf reads the subnet from the interface, so the rule follows the tunnel address if you change it.

```bash
opnrun 'pfctl -sr | grep pass | grep -e 51820 -e "on wg0" -e 10.10.10.0/24'
```

```text
pass in quick on hn0 reply-to (hn0 192.168.100.65) inet proto udp from any to (hn0) port = 51820 keep state label "…"
pass in quick on wg0 inet from (wg0:network) to any flags S/SA keep state label "…"
pass in quick on hn1 inet from 192.168.100.0/28 to 10.10.10.0/24 flags S/SA keep state label "…"
```

### 3e. Generate the client configuration

**VPN › WireGuard › Peer generator**: set

| Field | Value |
|---|---|
| Instance | `wg-server` |
| Endpoint | `<OPNsense public IP>:51820` |
| Name | `wgclient-vm1` |
| Address | `10.10.10.2/32` (the generator suggests the next free address) |
| DNS servers | `8.8.8.8` |

> ⚠️ Copy the generated configuration (highlighted below) to a text editor **before** you click **Store and generate next** and **Apply**. It contains the client's private key, and OPNsense doesn't show it again.

![VPN › WireGuard › Peer generator](./media/vpn-wireguard-peer-generator.png)

✅ **Checkpoint:** OPNsense knows the peer and the address it may use.

```bash
opnrun 'wg show wg0 allowed-ips'
```

```text
<the client's public key>	10.10.10.2/32
```

**VPN › WireGuard › Peers** lists `wgclient-vm1` too.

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

**Why the serial console:** the configuration holds the client's private key. Pasting it into the VM's console keeps it off your disk and out of the Run Command history in Azure.

✅ **Checkpoint:** the tunnel is up, and the client reaches both OPNsense and `az-wg-vm1` through it.

```bash
clientrun 'wg show wg0 | grep -e endpoint -e handshake; ping -c 2 -W 2 10.10.10.1 | grep transmitted; ping -c 2 -W 2 192.168.100.4 | grep transmitted'
```

```text
  endpoint: <the OPNsense public IP>:51820
  latest handshake: 12 seconds ago
2 packets transmitted, 2 received, 0% packet loss, time 1001ms
2 packets transmitted, 2 received, 0% packet loss, time 1002ms
```

## Validate the lab

| Test | Command | Expected |
|---|---|---|
| Tunnel from the client | `clientrun 'wg show wg0 latest-handshakes'` | The OPNsense public key and a recent Unix time |
| Tunnel on OPNsense | `opnrun 'wg show wg0 endpoints'` | The client's public key and `<NAT gateway IP>:<port>` |
| Client to the VM | `clientrun 'ping -c 2 -W 2 192.168.100.4'` | 0% packet loss |
| VM to the client | `vmrun 'ping -c 2 -W 2 10.10.10.2'` | 0% packet loss (needs the LAN rule from 3d) |
| Client's internet path | `clientrun 'curl -4 -s -m 8 ifconfig.io'` | The **OPNsense** public IP: the generated config sends everything (`0.0.0.0/0`) through the tunnel |
| Routing in Azure | `az network nic show-effective-route-table -g lab-wg-nva -n az-wg-vm1VMNic -o table` | `User` `0.0.0.0/0` → `VirtualAppliance` 192.168.100.84 |

In the web UI, **VPN › WireGuard › Status** shows the peer with a recent handshake, and **Firewall › Log Files › Live View**, filtered on `10.10.10.`, shows the client's packets passing the WireGuard rule.

![VPN › WireGuard › Status](./media/vpn-wireguard-status.png)

From the client's serial console, `sudo wg show` and `ip addr show wg0` give the same picture.

![Client validation](./media/wg-client-validation.png)

## Troubleshooting

| Symptom | Likely cause | Confirm | Fix |
|---|---|---|---|
| `apt` fails on the client | No outbound access (private subnet without the NAT gateway) | `az network vnet subnet show -g lab-wg-client --vnet-name wg-client-vnet -n main --query natGateway` is empty | Rerun `2client-deploy` or attach `wg-client-natgw` to the subnet ([details](https://learn.microsoft.com/azure/virtual-network/ip-services/default-outbound-access)) |
| No handshake (`wg show` has no "latest handshake") | UDP 51820 blocked, or wrong endpoint or keys | NSG rule `allow-WGInbound`; `opnrun 'pfctl -sr \| grep 51820'`; endpoint IP in `wg0.conf` | Add the WAN rule (3d); fix the endpoint; regenerate the peer if keys don't match |
| Handshake OK, can't ping 10.10.10.1 | No WireGuard firewall rule, or the client's address isn't in the peer's allowed IPs | Live View shows blocks on the WireGuard interface; `opnrun 'wg show wg0 allowed-ips'` | Add the rule from 3d; fix the peer's address |
| Can ping 10.10.10.1, not 192.168.100.4 | Missing static routes or UDR | `opnrun 'netstat -rn -f inet'` (3a); effective routes on `az-wg-vm1` (Step 1) | Add the routes (3a); re-associate `az-wg-UDR` with `vm-subnet` |
| Client reaches the VM, VM can't reach the client | No LAN rule for `vm-subnet` | Live View shows the VM's packets blocked on LAN | Add the LAN rule from 3d |
| Web UI unreachable | Your public IP changed, or Cloud Shell's IP was used | `curl -4 ifconfig.io` vs. the source of `allow-https` in `az-wg-nva-nsg` | Update the rule's source IP |
| Pings work, large transfers stall | Packets too big for the tunnel (MTU) | Small `curl` requests work, large downloads hang | Set `MTU = 1380` in the `[Interface]` section of `wg0.conf`, then restart `wg0` |
| `vmrun`, `opnrun` or `clientrun` isn't recognized | The helpers are defined per shell window | – | Paste the helper block for your shell again ([Prerequisites](#three-helpers-for-the-checkpoints)) |
| PowerShell: "running scripts is disabled" | Execution policy | `Get-ExecutionPolicy` | `Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass` |

**Useful OPNsense commands** (read-only, through `opnrun` or the serial console): `wg show`, `pfctl -sr` (filter rules), `pfctl -s nat` (NAT rules), `netstat -rn -f inet` (routes).

## Clean up

Bash:

```bash
./3cleanup.sh
```

PowerShell:

```powershell
./3cleanup.ps1
```

It asks for confirmation, then deletes the `lab-wg-nva` and `lab-wg-client` resource groups in the background.

## Challenges

**1. Split tunnel.** The peer generator puts `AllowedIPs = 0.0.0.0/0` in the client config, so all client traffic goes through OPNsense. In the serial console, change it to `10.10.10.0/24, 192.168.100.0/24` in `/etc/wireguard/wg0.conf` and restart `wg0` (`sudo wg-quick down wg0 && sudo wg-quick up wg0`).

<details><summary>What to observe</summary>

`clientrun 'curl -4 -s ifconfig.io'` now shows the NAT gateway IP instead of the OPNsense IP, while `ping 192.168.100.4` still works. That's cryptokey routing at work: `AllowedIPs` on the client decides what goes into the tunnel.

</details>

**2. Second client.** Run `2client-deploy` again with 2 VMs, generate a peer for `wgclient-vm2`, and ping from one client to the other's tunnel address.

<details><summary>Hint</summary>

Client-to-client traffic enters *and* leaves on the WireGuard interface, so the WireGuard rule from 3d allows it. To block it, add a **Block** rule above it with source and destination `WireGuard net`.

</details>

**3. Which side needs the LAN rule?** Disable the LAN rule from 3d and **Apply**. Ping `az-wg-vm1` from the client, then the client from `az-wg-vm1` (`vmrun 'ping -c 2 -W 2 10.10.10.2'`).

<details><summary>What to observe</summary>

The client still reaches the VM: the VM's replies match the state OPNsense created when the client's packets arrived on the WireGuard interface. The VM can't reach the client: its echo requests start a *new* connection on LAN, and nothing there allows `vm-subnet`. A rule is needed where a connection starts, not where its replies come back. Enable the rule again.

</details>

**4. Break the return path.** Remove the subnet association of `az-wg-UDR` and ping `192.168.100.4` from the client:

```bash
az network vnet subnet update -g lab-wg-nva --vnet-name az-wg-vnet -n vm-subnet --remove routeTable -o none
```

<details><summary>What to observe</summary>

The echo requests arrive at `az-wg-vm1`, but its replies to 10.10.10.x follow Azure's default routing and never reach OPNsense. This is asymmetric routing, the most common NVA problem in Azure. Re-associate the route table to fix it:

```bash
az network vnet subnet update -g lab-wg-nva --vnet-name az-wg-vnet -n vm-subnet --route-table az-wg-UDR -o none
```

</details>

## Taking it to production

- Restrict UDP 51820 on the NSG to known client IP ranges where possible, and never expose the web UI publicly: manage OPNsense over a private path.
- Generate client keys on the client and give OPNsense only the public key, so private keys never travel.
- Use split tunneling unless you need to inspect all client traffic.
- Run two OPNsense firewalls for availability (see the [ILB lab](../branch/)).
- Limit who has Run Command and Contributor rights on the firewall VM: both give root access.

## References

**WireGuard**

- [WireGuard overview and cryptokey routing](https://www.wireguard.com/)
- [WireGuard quick start](https://www.wireguard.com/quickstart/)
- [WireGuard whitepaper](https://www.wireguard.com/papers/wireguard.pdf)

**OPNsense**

- [WireGuard road warrior setup](https://docs.opnsense.org/manual/how-tos/wireguard-client.html)
- [WireGuard site-to-site setup](https://docs.opnsense.org/manual/how-tos/wireguard-s2s.html)
- [Routes](https://docs.opnsense.org/manual/routes.html) · [Firewall rules](https://docs.opnsense.org/manual/firewall.html) · [Interfaces](https://docs.opnsense.org/manual/other-interfaces.html)

**Azure**

- [Virtual network traffic routing (UDRs)](https://learn.microsoft.com/azure/virtual-network/virtual-networks-udr-overview)
- [Network security groups](https://learn.microsoft.com/azure/virtual-network/network-security-groups-overview)
- [Enable IP forwarding on a network interface](https://learn.microsoft.com/azure/virtual-network/virtual-network-network-interface#enable-or-disable-ip-forwarding)
- [Deploy highly available NVAs](https://learn.microsoft.com/azure/architecture/networking/guide/network-virtual-appliance-high-availability)
- [Default outbound access](https://learn.microsoft.com/azure/virtual-network/ip-services/default-outbound-access)
- [What is Azure NAT Gateway?](https://learn.microsoft.com/azure/nat-gateway/nat-overview)
- [Diagnose a VM routing problem](https://learn.microsoft.com/azure/virtual-network/diagnose-network-routing-problem)
- [Run scripts in a Linux VM with Run Command](https://learn.microsoft.com/azure/virtual-machines/linux/run-command)
- [Serial console for Linux](https://learn.microsoft.com/troubleshoot/azure/virtual-machines/linux/serial-console-linux)
- [Install the Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) · [Azure CLI in PowerShell: quoting differences](https://learn.microsoft.com/cli/azure/use-azure-cli-successfully-powershell)

**PowerShell**

- [Installing PowerShell](https://learn.microsoft.com/powershell/scripting/install/installing-powershell)
- [about_Execution_Policies](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_execution_policies)

**Standards**

- [RFC 1918 – Private address space](https://datatracker.ietf.org/doc/html/rfc1918)
