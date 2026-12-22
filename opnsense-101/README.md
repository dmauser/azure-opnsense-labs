# Lab: OPNsense 101 – Your First Firewall in Azure

![Level](https://img.shields.io/badge/level-100-blue) ![Time](https://img.shields.io/badge/time-~60%20min-green) ![Cost](https://img.shields.io/badge/cost-~%240.09%2Fh-orange)

Deploy one OPNsense firewall and one private Ubuntu VM, then make the firewall do the three jobs every firewall does: **let traffic out**, **decide what's allowed**, and **publish a service**. This is the starting point of the learning path: no VPNs or BGP, just how a packet gets through a firewall VM in Azure, and why each route, rule and NAT entry matters.

## Table of contents

- [What you'll learn](#what-youll-learn)
- [Why this matters](#why-this-matters)
- [Architecture](#architecture)
- [Key concepts](#key-concepts)
- [Prerequisites](#prerequisites)
- [Estimated cost](#estimated-cost)
- [Step 1 – Deploy the lab](#step-1--deploy-the-lab)
- [Step 2 – Let the VM out through OPNsense](#step-2--let-the-vm-out-through-opnsense)
- [Step 3 – Firewall rules and aliases](#step-3--firewall-rules-and-aliases)
- [Step 4 – Publish a web server](#step-4--publish-a-web-server)
- [Validate the lab](#validate-the-lab)
- [Troubleshooting](#troubleshooting)
- [Clean up](#clean-up)
- [Challenges](#challenges)
- [Taking it to production](#taking-it-to-production)
- [References](#references)

## What you'll learn

- Send a subnet's traffic through OPNsense with a **user-defined route**, and check it in the VM's **effective routes**.
- Configure the three things OPNsense needs to forward a subnet to the internet: a **firewall rule**, **outbound (source) NAT** and a **static route**.
- Write rules with **aliases**, explain **rule order**, and tell **block** from **reject** by what the client sees.
- Publish a private web server with **Destination NAT** (port forwarding), and explain why the Azure NSGs must allow it too.
- Verify each step from Azure, from the VM and from OPNsense itself, using the firewall's live log and `az vm run-command`.

## Why this matters

In Azure, a firewall is just a VM with two NICs. Azure doesn't send anything to it unless a route tells it to, and the firewall doesn't forward anything unless its own rules, NAT and routes allow it. Every firewall deployment in Azure, from a lab like this to a production hub, depends on getting those layers right in both directions.

When something doesn't work, the cause is almost always one of a handful of things: a missing route, a rule in the wrong order, missing NAT, or an NSG that blocks what the firewall allowed. You'll configure each one yourself, and see what breaks without it.

## Architecture

![OPNsense 101 architecture: the OPNsense VM with WAN and LAN NICs, the workload VM, the route table, NSGs and the outbound and inbound traffic paths](./media/diagram.png)

*[Open in draw.io](https://app.diagrams.net/#Uhttps%3A%2F%2Fraw.githubusercontent.com%2Fdmauser%2Fazure-opnsense-labs%2Fmain%2Fopnsense-101%2Fdiagram.drawio) to explore or edit it in your browser · Source: [diagram.drawio](diagram.drawio) (also opens in the draw.io extension for VS Code)*

| Component | Network | Details |
|---|---|---|
| **VNet** `opn101-vnet` | 192.168.100.0/24 | All subnets are [private subnets](https://learn.microsoft.com/azure/virtual-network/ip-services/default-outbound-access): no default outbound access |
| `workload` subnet | 192.168.100.0/28 | `opn101-vm1` at **192.168.100.4**, no public IP. NSG `opn101-workload-nsg`. Route table `opn101-workload-rt` (you associate it in Step 2) |
| `untrusted` subnet (WAN) | 192.168.100.64/28 | OPNsense WAN NIC with the public IP. Azure gateway 192.168.100.65 |
| `trusted` subnet (LAN) | 192.168.100.80/28 | OPNsense LAN NIC, usually **192.168.100.84**. Azure gateway 192.168.100.81 (`LAN_GW` in OPNsense) |
| NSG `opn101-nva-nsg` | WAN and LAN subnets | HTTPS (web UI) from your IP only, forwarded workload traffic, private traffic |

Everything is in one resource group, `lab-opn101`.

## Key concepts

- **Network virtual appliance (NVA) with two NICs.** OPNsense has a WAN NIC with a public IP and a LAN NIC in a private subnet, and forwards packets between them. Azure only lets a NIC send traffic that isn't its own when IP forwarding is on; the template turns it on. [Learn more](https://learn.microsoft.com/azure/virtual-network/virtual-network-network-interface#enable-or-disable-ip-forwarding)
- **User-defined route (UDR).** By default Azure routes a VM's traffic itself. The route table `opn101-workload-rt` replaces the default route (`0.0.0.0/0`) with one whose next hop is the OPNsense LAN IP, so the VM's traffic goes through the firewall in both directions. [Learn more](https://learn.microsoft.com/azure/virtual-network/virtual-networks-udr-overview)
- **Firewall rules, first match wins.** OPNsense checks the rules on the interface where a packet *arrives*, top to bottom, and the first rule that matches decides. Anything no rule allows is dropped by the default deny rule. [Learn more](https://docs.opnsense.org/manual/firewall.html)
- **Aliases.** Named lists of networks, hosts (including DNS names) or ports that you reuse in rules. Change the alias and every rule that uses it follows. [Learn more](https://docs.opnsense.org/manual/aliases.html)
- **Source NAT (outbound NAT).** Azure maps the public IP only to the WAN NIC's own private address, so OPNsense must rewrite the VM's source address (192.168.100.4) to its WAN address before the packet leaves. OPNsense creates these rules automatically only for networks it's directly connected to. [Learn more](https://docs.opnsense.org/manual/nat.html)
- **Destination NAT (port forwarding).** Rewrites the *destination* of incoming traffic: a connection to OPNsense's public IP on port 8080 goes to 192.168.100.4 port 80. The client's source address doesn't change. [Learn more](https://docs.opnsense.org/manual/nat.html)
- **NSGs and OPNsense rules stack.** An NSG filters every packet entering or leaving a subnet or NIC, including packets OPNsense forwards on behalf of other hosts. A connection only works if both the NSGs and OPNsense allow it. [Learn more](https://learn.microsoft.com/azure/virtual-network/network-security-group-how-it-works)

## Prerequisites

The lab runs in **Bash** or **PowerShell**: each script comes in both (`.sh` and `.ps1`), and every command below works in either shell unless a step shows separate Bash and PowerShell blocks.

### What you need

| Requirement | Details |
|---|---|
| **Azure subscription** | **Contributor** (or Owner) on the *subscription*, not just a resource group: the OPNsense template accepts the FreeBSD Marketplace image terms at subscription scope. |
| **vCPU quota** | 2 vCPUs in your region: 1 in the DSv2 family (OPNsense) and 1 in the B family (test VM). The check below shows your limits. |
| **A shell** | **Bash**: Linux, macOS, WSL or [Azure Cloud Shell](https://learn.microsoft.com/azure/cloud-shell/overview) (nothing to install).<br>**PowerShell**: Windows PowerShell 5.1 (built into Windows 10 and 11), or [PowerShell 7](https://learn.microsoft.com/powershell/scripting/install/installing-powershell) on Windows, Linux, macOS or Cloud Shell. |
| **Azure CLI** | [Install the Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) (already in Cloud Shell). The scripts call `az` in both shells; they were tested with version 2.84. Run `az upgrade` if yours is older. |
| **curl and git** | Both are included in Windows 10 and 11 (as `curl.exe`), macOS, most Linux distributions and Cloud Shell. Without git, download the repository as a ZIP from GitHub. |
| **A browser** | For the OPNsense web UI. It's reachable only from the public IP you deploy from. |

### Get the files

Bash:

```bash
git clone https://github.com/dmauser/azure-opnsense-labs.git
cd azure-opnsense-labs/opnsense-101
chmod +x *.sh
```

PowerShell:

```powershell
git clone https://github.com/dmauser/azure-opnsense-labs.git
Set-Location azure-opnsense-labs/opnsense-101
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
az vm list-usage -l westus3 --query "[?name.value=='standardDSv2Family' || name.value=='standardBSFamily'].{family:localName, used:currentValue, limit:limit}" -o table   # limit - used >= 1 in each family
```

PowerShell:

```powershell
$PSVersionTable.PSVersion                         # 5.1 or 7.x
az version -o table                               # azure-cli 2.84 or later
az account show --query "{subscription:name, user:user.name}" -o table   # the subscription you chose
curl.exe -4 -s --max-time 10 ifconfig.io          # your public IPv4 (in PowerShell 7 on Linux or macOS, use curl)
az provider show -n Microsoft.Network --query registrationState -o tsv   # Registered
az provider show -n Microsoft.Compute --query registrationState -o tsv   # Registered
az vm list-usage -l westus3 --query "[?name.value=='standardDSv2Family' || name.value=='standardBSFamily'].{family:localName, used:currentValue, limit:limit}" -o table   # limit - used >= 1 in each family
```

Use your own region instead of `westus3` if you deploy elsewhere. If a provider shows `NotRegistered`, run `az provider register -n <namespace>` and check again a few minutes later.

### Two helpers for the checkpoints

The VM has no public IP, and some checkpoints read OPNsense's own state. [Run Command](https://learn.microsoft.com/azure/virtual-machines/linux/run-command) runs a command on a VM through the Azure agent, with no network path needed. Define these once in the shell you use for the lab:

Bash:

```bash
rg=lab-opn101
vmrun()  { az vm run-command invoke -g "$rg" -n opn101-vm1    --command-id RunShellScript --scripts "$1" --query "value[0].message" -o tsv; }
opnrun() { az vm run-command invoke -g "$rg" -n opn101-opnnva --command-id RunShellScript --scripts "$1" --query "value[0].message" -o tsv; }
```

PowerShell:

```powershell
$rg = 'lab-opn101'
function vmrun  { param([string]$Cmd) az vm run-command invoke -g $rg -n opn101-vm1    --command-id RunShellScript --scripts $Cmd --query 'value[0].message' -o tsv }
function opnrun { param([string]$Cmd) az vm run-command invoke -g $rg -n opn101-opnnva --command-id RunShellScript --scripts $Cmd --query 'value[0].message' -o tsv }
```

Each call takes 20–40 seconds. The output starts with `Enable succeeded:` and shows the command's `[stdout]` and `[stderr]`. The commands you pass run *on the VM* in Linux or FreeBSD, so they're the same whichever shell you use; that's why they're in single quotes.

> 🔒 `opnrun` runs as **root** on the firewall. Anyone with Run Command rights on the VM has that access. In this lab, use it only to *read* state (`pfctl`, `netstat`); configure OPNsense in its web UI.

## Estimated cost

Approximate pay-as-you-go prices for **West US 3**, checked December 2026. Verify with the [Azure pricing calculator](https://azure.microsoft.com/pricing/calculator/).

| Resource | SKU / details | Qty | $/h each | $/h total |
|---|---|:---:|:---:|:---:|
| OPNsense VM | `Standard_DS1_v2`, FreeBSD, no software fee | 1 | $0.073 | $0.073 |
| Test VM (`opn101-vm1`) | `Standard_B1s` | 1 | $0.010 | $0.010 |
| Standard public IP | OPNsense WAN | 1 | $0.005 | $0.005 |

| Scenario | Estimated cost |
|---|---|
| Per hour | ~**$0.09** (plus a few cents a day for disks) |
| Per day | ~**$2.15** |

Deallocating the VMs stops their compute charges, but disks and the public IP keep billing. Run [cleanup](#clean-up) when you finish.

## Step 1 – Deploy the lab

Bash:

```bash
./1deploy.sh
```

PowerShell:

```powershell
./1deploy.ps1
```

**What happens:** the script asks for a region, username and password, then creates `lab-opn101` with:

- `opn101-vnet` and its three private subnets;
- the Ubuntu VM `opn101-vm1` (192.168.100.4) in `workload`, with no public IP;
- OPNsense 26.7 with two NICs from [opnazure](https://github.com/dmauser/opnazure), with `root` set to your password;
- the NSG `opn101-nva-nsg` on the OPNsense subnets: HTTPS only from your public IP, plus the forwarded workload traffic;
- the route table `opn101-workload-rt` with a default route to the OPNsense LAN IP. It's **not associated** with the subnet yet: that's your first task.

It takes 10–15 minutes.

> 🔒 If you run the script in Cloud Shell, the HTTPS rule allows Cloud Shell's IP, not yours. Set `mypip` (Bash) or `$mypip` (PowerShell) in the script to the IP you browse from.

✅ **Checkpoint:** you can sign in to OPNsense.

```bash
az network public-ip show -g lab-opn101 -n opn101-opnnva-PublicIP --query ipAddress -o tsv
```

Open `https://<that IP>`, accept the self-signed certificate warning, and sign in as `root` with your password.

## Step 2 – Let the VM out through OPNsense

Right now `opn101-vm1` can't reach the internet at all. You'll fix that one layer at a time, and test after each one.

### 2a. See the starting point

```bash
vmrun 'curl -4 -s -m 8 ifconfig.me || echo FAILED'
```

You get `FAILED`. The workload subnet is a private subnet with no route out. (DNS still works: the VM uses Azure DNS at [168.63.129.16](https://learn.microsoft.com/azure/virtual-network/what-is-ip-address-168-63-129-16), which Azure answers directly.)

### 2b. Route the subnet through OPNsense

```bash
az network vnet subnet update -g lab-opn101 --vnet-name opn101-vnet -n workload --route-table opn101-workload-rt -o none
```

✅ **Checkpoint:** the VM's effective routes send everything to OPNsense.

```bash
az network nic show-effective-route-table -g lab-opn101 -n opn101-vm1VMNic -o table
```

```text
Source    State    Address Prefix    Next Hop Type     Next Hop IP
--------  -------  ----------------  ----------------  --------------
Default   Active   192.168.100.0/24  VnetLocal
Default   Invalid  0.0.0.0/0         Internet
User      Active   0.0.0.0/0         VirtualAppliance  192.168.100.84
```

Your `User` route replaced Azure's default route (now `Invalid`). Run the `curl` from 2a again: still `FAILED`. The packets reach OPNsense now, but OPNsense drops them.

### 2c. Allow the subnet on the LAN interface

**Firewall › Rules**, select the **LAN** interface, and add a rule:

| Field | Value |
|---|---|
| Action | Pass |
| Interface | LAN |
| Direction | in |
| TCP/IP version | IPv4 |
| Protocol | any |
| Source | `192.168.100.0/28` |
| Destination | any |
| Description | Allow workload subnet to any |

Save, then **Apply**.

**Why:** the default "allow LAN to any" rule only covers `LAN net`, the trusted subnet (192.168.100.80/28). The VM is in another subnet, so its packets match no pass rule and hit the default deny.

✅ **Checkpoint:** the rule is loaded in the packet filter (`hn1` is the LAN NIC).

```bash
opnrun 'pfctl -sr | grep 192.168.100.0/28'
```

```text
pass in quick on hn1 inet from 192.168.100.0/28 to any flags S/SA keep state label "…"
```

Run the `curl` again: still `FAILED`. OPNsense passes the packets now, but they leave with the VM's private source address, and Azure drops them.

### 2d. Add outbound NAT

**Firewall › NAT › Source NAT** is in **Hybrid** mode: OPNsense keeps its automatic rules and adds yours. Add a rule:

| Field | Value |
|---|---|
| Interface | WAN |
| TCP/IP version | IPv4 |
| Protocol | any |
| Source | `192.168.100.0/28` |
| Destination | any |
| Translation / target | WAN address |
| Description | NAT workload subnet to WAN address |

Save, then **Apply**.

**Why:** OPNsense generates automatic NAT rules only for networks it's directly connected to, such as `LAN net`. The workload subnet is one hop away, so it needs a manual rule.

✅ **Checkpoint:** the VM reaches the internet, and the internet sees OPNsense's public IP.

```bash
opnrun 'pfctl -s nat | grep 192.168.100.0/28'
vmrun 'curl -4 -s -m 8 ifconfig.me || echo FAILED'
```

```text
nat on hn0 inet from 192.168.100.0/28 to any -> (hn0:0) port 1024:65535
<the OPNsense public IP>
```

### 2e. Make the return path symmetric

It works, but OPNsense has no route for 192.168.100.0/28. Its only routes are its two connected subnets and a default route through the WAN, so it sends traffic *for* the VM out of the WAN NIC. Azure happens to deliver it, because both NICs are in the same VNet, but the traffic skips the LAN interface on the way back.

**System › Routes › Configuration**: add a route with network `192.168.100.0/28` and gateway `LAN_GW`, then **Apply**.

✅ **Checkpoint:** OPNsense now routes the workload subnet through its LAN NIC.

```bash
opnrun 'netstat -rn -f inet | grep 192.168.100.0/28'
```

```text
192.168.100.0/28   192.168.100.81     UGS             hn1
```

## Step 3 – Firewall rules and aliases

### 3a. Create aliases

**Firewall › Aliases**: add three aliases, then **Apply**.

| Name | Type | Content |
|---|---|---|
| `Workload_net` | Network(s) | `192.168.100.0/28` |
| `Blocked_sites` | Host(s) | `example.com` |
| `Web_ports` | Port(s) | `80`, `443` |

**Why:** a `Host(s)` alias can hold DNS names. OPNsense resolves them and keeps the addresses up to date, so a rule can follow a site whose IPs change.

✅ **Checkpoint:** OPNsense resolved `example.com` into the alias.

```bash
opnrun 'pfctl -t Blocked_sites -T show'
```

You see a few IPv4 and IPv6 addresses.

### 3b. Block a site, and watch it in the log

**Firewall › Rules**, **LAN** interface: add a rule **above** "Allow workload subnet to any":

| Field | Value |
|---|---|
| Action | Block |
| Source | `Workload_net` |
| Destination | `Blocked_sites` |
| Log | ✔ Log packets that are handled by this rule |
| Description | Block sites for the workload subnet |

Save, then **Apply**. Open **Firewall › Log Files › Live View** in another tab.

**Why above:** rules are checked top to bottom and the first match wins. Below the allow rule, the block rule would never be reached.

✅ **Checkpoint:** `example.com` is blocked, other sites still work, and Live View shows the blocked packets.

```bash
vmrun 'curl -4 -s -m 10 -o /dev/null http://example.com; echo example.com exit=$?; curl -4 -s -m 8 -o /dev/null -w ifconfig.me_http=%{http_code} http://ifconfig.me'
```

```text
example.com exit=28
ifconfig.me_http=200
```

Exit code 28 means the connection timed out: **Block** silently drops the packets, so the client waits.

### 3c. Block vs. reject

Edit the rule and change **Action** to **Reject**. **Apply**, then run the same command.

✅ **Checkpoint:** the connection now fails immediately.

```text
example.com exit=7
ifconfig.me_http=200
```

Exit code 7 is "connection refused": **Reject** answers TCP with a reset (and other protocols with an ICMP unreachable), so the client gives up at once. Use reject inside your network, where fast failures help users and apps. Use block facing the internet, where you don't want to confirm anything is there.

### 3d. Least privilege

Edit "Allow workload subnet to any": set **Protocol** to `TCP`, **Source** to `Workload_net`, **Destination port range** to `Web_ports`, and the description to "Allow workload subnet to the web". **Apply**.

✅ **Checkpoint:** web traffic works, everything else is dropped by the default deny rule.

```bash
vmrun 'ping -c2 -W2 1.1.1.1 | grep transmitted; curl -4 -s -m 8 -o /dev/null -w https=%{http_code} https://ifconfig.me'
```

```text
2 packets transmitted, 0 received, 100% packet loss, time 1017ms
https=200
```

Live View shows the ping blocked on LAN by the default deny rule. Leave this rule as it is: Step 4 installs nginx over HTTP and HTTPS.

## Step 4 – Publish a web server

### 4a. Install nginx on the VM

```bash
vmrun 'export DEBIAN_FRONTEND=noninteractive; apt-get update -q >/dev/null && apt-get install -y -q nginx >/dev/null; systemctl is-active nginx'
```

It takes a minute or two and prints `active`. This only works because of Step 2: the VM downloads the package through OPNsense.

### 4b. Forward port 8080 to the VM

**Firewall › NAT › Destination NAT**: add a rule, then **Apply**.

| Field | Value |
|---|---|
| Interface | WAN |
| TCP/IP version | IPv4 |
| Protocol | TCP |
| Destination | WAN address, port `8080` |
| Redirect target IP | `192.168.100.4` |
| Redirect target port | `80` |
| Firewall rule | Register rule |
| Description | Publish web server on WAN 8080 |

**Why "Register rule":** a NAT rule only rewrites the packet; a firewall rule still has to allow it. **Register rule** adds that rule for you and keeps it in step with the NAT rule.

✅ **Checkpoint:** OPNsense has the redirect.

```bash
opnrun 'pfctl -s nat | grep rdr'
```

```text
no rdr proto carp all
rdr on hn0 inet proto tcp from any to (hn0) port = http-alt -> 192.168.100.4 port 80
```

The first line is a built-in rule for CARP (high availability); yours is the second. (`http-alt` is the name for port 8080.) Now try it from your machine:

Bash:

```bash
opnpip=$(az network public-ip show -g lab-opn101 -n opn101-opnnva-PublicIP --query ipAddress -o tsv)
curl -s -m 8 "http://${opnpip}:8080" | grep -o '<title>.*</title>' || echo "timed out"
```

PowerShell:

```powershell
$opnpip = az network public-ip show -g lab-opn101 -n opn101-opnnva-PublicIP --query ipAddress -o tsv
try { [regex]::Match((Invoke-WebRequest -UseBasicParsing -TimeoutSec 8 "http://${opnpip}:8080").Content, '<title>.*</title>').Value } catch { 'timed out' }
```

`timed out`. OPNsense is ready, but Azure hasn't let the traffic in.

### 4c. Open the NSGs, for your IP only

The connection crosses two NSGs: `opn101-nva-nsg` where it enters OPNsense's WAN NIC, and `opn101-workload-nsg` where OPNsense hands it to the VM. Destination NAT doesn't change the source, so the second NSG also sees *your* public IP, not OPNsense's.

Save your public IP in a variable:

```bash
mypip=$(curl -4 -s ifconfig.io)                 # Bash
```

```powershell
$mypip = (curl.exe -4 -s ifconfig.io).Trim()    # PowerShell (curl on Linux or macOS)
```

Then, in either shell:

```bash
az network nsg rule create -g lab-opn101 --nsg-name opn101-nva-nsg -n allow-web-8080 --priority 301 --direction Inbound --access Allow --protocol Tcp --source-address-prefixes "$mypip" --destination-port-ranges 8080 -o none
az network nsg rule create -g lab-opn101 --nsg-name opn101-workload-nsg -n allow-web-80 --priority 300 --direction Inbound --access Allow --protocol Tcp --source-address-prefixes "$mypip" --destination-port-ranges 80 -o none
```

✅ **Checkpoint:** after about 30 seconds, the page loads, and nginx logs your public IP.

Run the test from 4b again (Bash or PowerShell), then read nginx's log:

```bash
vmrun 'tail -1 /var/log/nginx/access.log'
```

```text
<title>Welcome to nginx!</title>
<your public IP> - - [...] "GET / HTTP/1.1" 200 … "-" "<your client: curl or WindowsPowerShell>"
```

The reply leaves the VM through the UDR to OPNsense, which reverses the NAT and sends it back out of the WAN. That return path is why the UDR matters for inbound traffic too ([Challenge 1](#challenges)).

## Validate the lab

| Test | Command | Expected |
|---|---|---|
| Routing in Azure | `az network nic show-effective-route-table -g lab-opn101 -n opn101-vm1VMNic -o table` | `User` `0.0.0.0/0` → `VirtualAppliance` 192.168.100.84 |
| VM egress IP | `vmrun 'curl -4 -s -m 8 ifconfig.me'` | The OPNsense public IP |
| Web allowed | `vmrun 'curl -4 -s -o /dev/null -w %{http_code} https://ifconfig.me'` | `200` |
| Blocked site | `vmrun 'curl -4 -s -m 10 http://example.com; echo $?'` | `7` (reject) |
| Other traffic denied | `vmrun 'ping -c2 -W2 1.1.1.1'` | 100% packet loss |
| Published site | The 4b test from your machine | The nginx welcome page |
| OPNsense state | `opnrun 'pfctl -sr; pfctl -s nat'` | Your pass, block, NAT and rdr rules |

In the web UI, **Firewall › Log Files › Live View** shows each blocked and logged packet, and **System › Routes › Status** shows the static route.

## Troubleshooting

| Symptom | Likely cause | Confirm | Fix |
|---|---|---|---|
| Web UI unreachable | Your public IP changed, or the script used Cloud Shell's IP | `curl -4 ifconfig.io` vs. the source of `allow-https` in `opn101-nva-nsg` | Update the rule's source IP |
| `curl` from the VM still fails after 2d | Route table not associated, rule or NAT not applied | Effective routes (2b); `opnrun 'pfctl -sr; pfctl -s nat'` | Associate the route table; click **Apply** in OPNsense |
| Rule exists but traffic is still blocked | A rule above it matches first | Live View shows which rule blocked the packet | Move your rule up, or fix the one above |
| `Blocked_sites` is empty | Alias not applied yet, or DNS lookup failed | `opnrun 'pfctl -t Blocked_sites -T show'` | **Apply** on Firewall › Aliases; check **System › Settings › General** DNS |
| Port 8080 times out | Missing NSG rule on either NSG | `az network nsg rule list -g lab-opn101 --nsg-name opn101-workload-nsg -o table` | Add both rules from 4c |
| Port 8080 times out, NSGs are fine | No firewall rule for the NAT | `opnrun 'pfctl -sr \| grep 192.168.100.4'` is empty | Set **Firewall rule** to **Register rule** on the NAT rule |
| `vmrun` returns nothing or times out | VM stopped, or Run Command still busy | `az vm get-instance-view -g lab-opn101 -n opn101-vm1 --query "instanceView.statuses[1].displayStatus" -o tsv` | Start the VM; wait for the previous command |
| `vmrun` or `opnrun` isn't recognized | The helpers are defined per shell window | – | Paste the helper block for your shell again (Prerequisites) |
| PowerShell: "running scripts is disabled" | Execution policy | `Get-ExecutionPolicy` | `Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass` |

**Useful OPNsense commands** (read-only, through `opnrun` or the serial console): `pfctl -sr` (filter rules), `pfctl -s nat` (NAT rules), `pfctl -ss` (states), `netstat -rn -f inet` (routes).

## Clean up

Bash:

```bash
./2cleanup.sh
```

PowerShell:

```powershell
./2cleanup.ps1
```

It asks for confirmation, then deletes the `lab-opn101` resource group in the background.

## Challenges

**1. Break the return path.** Remove the route table from the workload subnet, then test both directions:

```bash
az network vnet subnet update -g lab-opn101 --vnet-name opn101-vnet -n workload --remove routeTable -o none
```

<details><summary>What to observe</summary>

After about 30 seconds, the VM loses the internet (Step 2a again), and the published site times out too, even though nothing changed for inbound traffic. The request still reaches nginx through OPNsense, but nginx's reply now follows Azure's default route instead of going back through OPNsense, so it never gets un-NATed. This is **asymmetric routing**, the most common problem with firewalls in Azure. Re-associate the route table (Step 2b) to fix it.

</details>

**2. Do you need the static route?** Disable the route from 2e (**System › Routes › Configuration**, untick it, **Apply**) and test the VM's internet access again. Does it still work? Which NIC does OPNsense use to reach 192.168.100.4 now?

<details><summary>Hint</summary>

It still works. `opnrun 'netstat -rn -f inet'` shows no route for 192.168.100.0/28, so OPNsense uses its default route and sends the VM's return traffic out of the WAN NIC. Azure delivers it because the whole VNet is one routing domain. It works by accident, and anything you configure on the LAN interface for that traffic is bypassed. Turn the route back on.

</details>

**3. Why does outbound NAT matter in Azure?** Disable the Source NAT rule from 2d and test from the VM.

<details><summary>What to observe</summary>

The VM loses the internet, although your pass rule still matches. Azure maps the public IP only to the WAN NIC's own private address, so a packet that leaves with 192.168.100.4 as its source has no public address to go back to. Enable the rule again.

</details>

**4. Defense in depth.** The firewall rule that **Register rule** created allows port 8080 from *any* source; only the NSG limits it to you. Edit the Destination NAT rule and set **Source** to your public IP, then check the registered rule with `opnrun 'pfctl -sr | grep 192.168.100.4'`. Why keep the limit in both places?

<details><summary>Hint</summary>

The rule now shows your IP instead of `any`. If someone later widens the NSG rule (say, to `Internet` while troubleshooting), OPNsense still only lets you in. Each layer is managed by different people and tools, and either one can be changed by mistake.

</details>

## Taking it to production

- Don't expose the web UI on the internet, even from one IP: manage OPNsense over a private path (VPN or Azure Bastion).
- Replace "any" with aliases everywhere, log your block rules, and send the logs to a central system.
- Publish web apps behind a reverse proxy or Azure Application Gateway rather than raw port forwarding, and keep the NSG and firewall rules matched.
- A single firewall VM is a single point of failure: see the [internal load balancer lab](../branch/) for a highly available pair.
- Limit who has Run Command and Contributor rights on the firewall VM: both give root access.

## References

**OPNsense**

- [Rules](https://docs.opnsense.org/manual/firewall.html)
- [Aliases](https://docs.opnsense.org/manual/aliases.html)
- [Network Address Translation](https://docs.opnsense.org/manual/nat.html)
- [Routes](https://docs.opnsense.org/manual/routes.html)

**Azure**

- [Virtual network traffic routing (UDRs)](https://learn.microsoft.com/azure/virtual-network/virtual-networks-udr-overview)
- [Diagnose a VM routing problem](https://learn.microsoft.com/azure/virtual-network/diagnose-network-routing-problem)
- [Network security groups](https://learn.microsoft.com/azure/virtual-network/network-security-groups-overview) · [How NSGs filter traffic](https://learn.microsoft.com/azure/virtual-network/network-security-group-how-it-works)
- [Enable IP forwarding on a network interface](https://learn.microsoft.com/azure/virtual-network/virtual-network-network-interface#enable-or-disable-ip-forwarding)
- [Default outbound access](https://learn.microsoft.com/azure/virtual-network/ip-services/default-outbound-access)
- [What is IP address 168.63.129.16?](https://learn.microsoft.com/azure/virtual-network/what-is-ip-address-168-63-129-16)
- [Run scripts in a Linux VM with Run Command](https://learn.microsoft.com/azure/virtual-machines/linux/run-command)
- [Install the Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) · [Azure CLI in PowerShell: quoting differences](https://learn.microsoft.com/cli/azure/use-azure-cli-successfully-powershell)

**PowerShell**

- [Installing PowerShell](https://learn.microsoft.com/powershell/scripting/install/installing-powershell)
- [about_Execution_Policies](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_execution_policies)
- [Deploy highly available NVAs](https://learn.microsoft.com/azure/architecture/networking/guide/network-virtual-appliance-high-availability)

**Standards**

- [RFC 1918 – Private address space](https://datatracker.ietf.org/doc/html/rfc1918)
