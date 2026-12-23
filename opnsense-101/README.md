# Lab: OPNsense 101 – Your First Firewall in Azure

![Level](https://img.shields.io/badge/level-100-blue) ![Time](https://img.shields.io/badge/time-~60%20min-green) ![Cost](https://img.shields.io/badge/cost-~%240.09%2Fh-orange)

Deploy one OPNsense firewall and one private Ubuntu VM, then make the firewall do the three jobs every firewall does: **let traffic out**, **decide what's allowed**, and **publish a service**. This is the starting point of the learning path: no VPNs or BGP, just how a packet gets through a firewall VM in Azure, and why each route, rule and NAT entry matters.

You configure everything in the **OPNsense web UI** and the **Azure portal**, with screenshots to compare against. Only the deployment and cleanup are scripts. Prefer a terminal? Most steps have the same thing as commands under **Optional**.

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
- Publish a private web server with **Destination NAT** (port forwarding), and explain how the Azure NSGs and the firewall share the filtering.
- Verify each step from Azure, from the VM and from OPNsense itself, using effective routes, Run command, rule statistics and the firewall's live log.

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

You need a shell to deploy and clean up the lab, and a browser for everything in between. The scripts come in **Bash** and **PowerShell** (`.sh` and `.ps1`), and every optional command works in either shell unless it shows separate Bash and PowerShell blocks.

### What you need

| Requirement | Details |
|---|---|
| **Azure subscription** | **Contributor** (or Owner) on the *subscription*, not just a resource group: the OPNsense template accepts the FreeBSD Marketplace image terms at subscription scope. |
| **vCPU quota** | 2 vCPUs in your region: 1 in the DSv2 family (OPNsense) and 1 in the B family (test VM). The check below shows your limits. |
| **A shell** | **Bash**: Linux, macOS, WSL or [Azure Cloud Shell](https://learn.microsoft.com/azure/cloud-shell/overview) (nothing to install).<br>**PowerShell**: Windows PowerShell 5.1 (built into Windows 10 and 11), or [PowerShell 7](https://learn.microsoft.com/powershell/scripting/install/installing-powershell) on Windows, Linux, macOS or Cloud Shell. |
| **Azure CLI** | [Install the Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) (already in Cloud Shell). The scripts call `az` in both shells; they were tested with version 2.84. Run `az upgrade` if yours is older. |
| **curl and git** | Both are included in Windows 10 and 11 (as `curl.exe`), macOS, most Linux distributions and Cloud Shell. Without git, download the repository as a ZIP from GitHub. |
| **A browser** | For the [Azure portal](https://portal.azure.com) and the OPNsense web UI. The web UI is reachable only from the public IP you deploy from. |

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

### Run a test on the VM

The VM has no public IP, so you run your tests with [Run command](https://learn.microsoft.com/azure/virtual-machines/linux/run-command): it runs a script on the VM through the Azure agent, with no network path needed. Whenever a step says "run this script on the VM":

1. In the Azure portal, search for **opn101-vm1** and open the virtual machine.
2. Go to **Operations › Run command** and select **RunShellScript**.
3. Replace what's in the **Linux Shell Script** box with the script, and select **Run**.

The result appears under **Output** after 20–40 seconds, between `[stdout]` and `[stderr]`. To run it again, select **Run** again.

<details><summary>Optional: helpers for the command line</summary>

The optional commands use two helpers that do the same from your terminal: `vmrun` runs a command on the VM, and `opnrun` on OPNsense. Define them once in the shell you use for the lab:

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

The commands you pass run *on the VM* in Linux or FreeBSD, so they're the same whichever shell you use; that's why they're in single quotes.

> 🔒 `opnrun` runs as **root** on the firewall. Anyone with Run Command rights on the VM has that access. In this lab, use it only to *read* state (`pfctl`, `netstat`); configure OPNsense in its web UI.

</details>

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

1. In the [Azure portal](https://portal.azure.com), search for **opn101-opnnva-PublicIP**, open it, and copy the **IP address** from its **Overview** page. This is the *OPNsense public IP* in the steps below.
2. Browse to `https://<OPNsense public IP>` and accept the self-signed certificate warning.
3. Sign in as `root` with your password.

Keep two browser tabs open from here on: OPNsense and the Azure portal.

> 💡 To keep the text readable, the screenshots show only the part of the page each step uses, and some table columns are hidden. Your lists have a few more columns, such as **Version** and **Gateway**.

<details><summary>Optional: get the IP from the command line</summary>

```bash
az network public-ip show -g lab-opn101 -n opn101-opnnva-PublicIP --query ipAddress -o tsv
```

</details>

## Step 2 – Let the VM out through OPNsense

Right now `opn101-vm1` can't reach the internet at all. You'll fix that one layer at a time, and test after each one.

### 2a. See the starting point

Open **Run command** on `opn101-vm1` ([how to](#run-a-test-on-the-vm)) and run this script. You'll use it several times in this step, so keep the page open in its own browser tab:

```bash
curl -4 -s -m 8 ifconfig.me || echo FAILED
```

✅ **Checkpoint:** the output is `FAILED`.

![Run command page of opn101-vm1 with the curl script and the output FAILED](./media/run-command.png)

**Why:** the workload subnet is a private subnet with no route out. (DNS still works: the VM uses Azure DNS at [168.63.129.16](https://learn.microsoft.com/azure/virtual-network/what-is-ip-address-168-63-129-16), which Azure answers directly.)

<details><summary>Optional: use the command line</summary>

```bash
vmrun 'curl -4 -s -m 8 ifconfig.me || echo FAILED'
```

</details>

### 2b. Route the subnet through OPNsense

In the Azure portal:

1. Search for **opn101-workload-rt** and open the route table.
2. Go to **Settings › Subnets** and select **+ Associate**.
3. Choose the virtual network **opn101-vnet** and the subnet **workload**, then select **OK**.

<img src="./media/associate-route-table.png" width="584" alt="Associate subnet panel with opn101-vnet and the workload subnet selected">

**Why:** the deployment already created the route `0.0.0.0/0` → `192.168.100.84` (OPNsense's LAN IP), but a route table does nothing until it's associated with a subnet.

✅ **Checkpoint:** the VM's effective routes send everything to OPNsense. Search for **opn101-vm1VMNic**, open the network interface, and go to **Help › Effective routes**:

| Source | State | Address prefixes | Next hop type | Next hop IP address |
|---|---|---|---|---|
| Default | Active | 192.168.100.0/24 | Virtual network | - |
| Default | Invalid | 0.0.0.0/0 | Internet | - |
| **User** | **Active** | **0.0.0.0/0** | **Virtual appliance** | **192.168.100.84** |

![Effective routes of opn101-vm1VMNic with the user route to the virtual appliance](./media/effective-routes.png)

Your `User` route replaced Azure's default route (now `Invalid`). Run the script from 2a again: still `FAILED`. The packets reach OPNsense now, but OPNsense drops them.

<details><summary>Optional: use the command line</summary>

```bash
az network vnet subnet update -g lab-opn101 --vnet-name opn101-vnet -n workload --route-table opn101-workload-rt -o none
az network nic show-effective-route-table -g lab-opn101 -n opn101-vm1VMNic -o table
```

```text
Source    State    Address Prefix    Next Hop Type     Next Hop IP
--------  -------  ----------------  ----------------  --------------
Default   Active   192.168.100.0/24  VnetLocal
Default   Invalid  0.0.0.0/0         Internet
User      Active   0.0.0.0/0         VirtualAppliance  192.168.100.84
```

</details>

### 2c. Allow the subnet on the LAN interface

In the OPNsense web UI, go to **Firewall › Rules** and select the orange **+** at the bottom right of the list. Fill in these fields and leave the rest at their defaults:

| Field | Value |
|---|---|
| Description | `Allow workload subnet to any` |
| Interface (rule) | LAN |
| Action | Pass |
| Direction | In |
| Version | IPv4 |
| Protocol | any |
| Source | **Single host or Network**, then type `192.168.100.0/28` in the box below it |
| Destination | any |

![The rule form, with interface LAN and source 192.168.100.0/28](./media/lan-rule-form.png)

Select **Save**, then **Apply** at the bottom of the page.

![Rules list with the new rule at the bottom and the reminder to apply the changes](./media/rules-apply.png)

> ⚠️ **Save only stores a change; Apply makes it live.** Every OPNsense page in this lab works this way. If a test doesn't behave as expected, look for the "please remember to apply them" bar first.

**Why:** the default "allow LAN to any" rule only covers the LAN network, the trusted subnet (192.168.100.80/28). The VM is in another subnet, so its packets match no pass rule and hit the default deny. (The other LAN rules come with the template. Leave them alone.)

✅ **Checkpoint:** the rule matches the VM's traffic. Run the script from 2a again: still `FAILED`. Then, on **Firewall › Rules**, select the **eye** button (*Show rule statistics*). Your rule now shows states, packets and bytes above zero:

![Rule statistics, with states, packets and bytes counted on the workload rule](./media/rule-statistics.png)

OPNsense passes the packets now, but they leave with the VM's private source address, and Azure drops them.

<details><summary>Optional: check it from the command line</summary>

The rule is loaded in the packet filter (`hn1` is the LAN NIC):

```bash
opnrun 'pfctl -sr | grep 192.168.100.0/28'
```

```text
pass in quick on hn1 inet from 192.168.100.0/28 to any flags S/SA keep state label "…"
```

</details>

### 2d. Add outbound NAT

Go to **Firewall › NAT › Source NAT**. The mode is **Hybrid**: OPNsense keeps its automatic rules and adds yours. Select **+** and add:

| Field | Value |
|---|---|
| Description | `NAT workload subnet to WAN address` |
| Interface | **WAN** (the form starts with LAN, so change it) |
| Version | IPv4 |
| Protocol | any |
| Source Address | **Single host or Network**, `192.168.100.0/28` |
| Destination Address | any |
| Translate Source IP | WAN address |

![The Source NAT form, with interface WAN, source 192.168.100.0/28 and translation to the WAN address](./media/source-nat-form.png)

Select **Save**, then **Apply**.

**Why:** OPNsense generates automatic NAT rules only for networks it's directly connected to. Expand **Automatically generated rules** on the same page to see them: they list the LAN network, not the workload subnet, which is one hop away. So it needs a manual rule.

✅ **Checkpoint:** run the script from 2a again. This time the output is **OPNsense's public IP**, the same address you use for the web UI. The VM reaches the internet, and the internet sees the firewall.

<details><summary>Optional: check it from the command line</summary>

```bash
opnrun 'pfctl -s nat | grep 192.168.100.0/28'
vmrun 'curl -4 -s -m 8 ifconfig.me || echo FAILED'
```

```text
nat on hn0 inet from 192.168.100.0/28 to any -> (hn0:0) port 1024:65535
<the OPNsense public IP>
```

</details>

### 2e. Make the return path symmetric

It works, but OPNsense has no route for 192.168.100.0/28. Its only routes are its two connected subnets and a default route through the WAN, so it sends traffic *for* the VM out of the WAN NIC. Azure happens to deliver it, because both NICs are in the same VNet, but the traffic skips the LAN interface on the way back.

Go to **System › Routes › Configuration**, select **+** and add:

| Field | Value |
|---|---|
| Network Address | `192.168.100.0/28` |
| Gateway | `LAN_GW - 192.168.100.81` |
| Description | `Workload subnet through LAN` |

![Static route form for 192.168.100.0/28 through LAN_GW](./media/static-route-form.png)

Select **Save**, then **Apply**.

✅ **Checkpoint:** OPNsense now routes the workload subnet through its LAN NIC. **System › Routes › Status** has a row with destination `192.168.100.0/28`, gateway `192.168.100.81` and interface `LAN`:

![Routes status page with 192.168.100.0/28 through 192.168.100.81 on LAN](./media/routes-status.png)

<details><summary>Optional: check it from the command line</summary>

```bash
opnrun 'netstat -rn -f inet | grep 192.168.100.0/28'
```

```text
192.168.100.0/28   192.168.100.81     UGS             hn1
```

</details>

## Step 3 – Firewall rules and aliases

### 3a. Create aliases

Go to **Firewall › Aliases**. Select **+** and **Save** for each of these three aliases, then select **Apply** once:

| Name | Type | Content |
|---|---|---|
| `Workload_net` | Network(s) | `192.168.100.0/28` |
| `Blocked_sites` | Host(s) | `example.com` |
| `Web_ports` | Port(s) | `80` and `443` |

In **Content**, press **Enter** after each value so it turns into a tag:

![Alias form for Blocked_sites with example.com as a tag in the Content field](./media/alias-form.png)

**Why:** a `Host(s)` alias can hold DNS names. OPNsense resolves them and keeps the addresses up to date, so a rule can follow a site whose IPs change.

✅ **Checkpoint:** OPNsense resolved `example.com`. The **Loaded#** column shows a number above zero for `Blocked_sites` (refresh the list after a few seconds if it's still empty):

![Aliases list with loaded entries for Blocked_sites and Workload_net](./media/aliases-loaded.png)

To see the addresses themselves, go to **Firewall › Diagnostics › Aliases** and choose `Blocked_sites`: a few IPv4 and IPv6 addresses.

<details><summary>Optional: check it from the command line</summary>

```bash
opnrun 'pfctl -t Blocked_sites -T show'
```

</details>

### 3b. Block a site, and watch it in the log

On **Firewall › Rules**, select **+** and add:

| Field | Value |
|---|---|
| Description | `Block sites for the workload subnet` |
| Interface (rule) | LAN |
| Action | Block |
| Source | `Workload_net` |
| Destination | `Blocked_sites` |
| Log | ✔ |

![Rule form with action Block, source Workload_net, destination Blocked_sites and Log selected](./media/block-rule-form.png)

Select **Save**. OPNsense adds a new rule at the **bottom** of the list, below "Allow workload subnet to any". Move it up:

1. Tick the checkbox at the start of the **Block sites** row.
2. In the **Allow workload subnet to any** row, select the **←** button (*Move 1 rule(s) before this rule*).

![The block rule selected, and the move button on the allow rule's row](./media/move-rule.png)

**Block sites** is now above **Allow workload subnet to any**. Select **Apply**.

**Why above:** rules are checked top to bottom and the first match wins. Below the allow rule, the block rule would never be reached.

✅ **Checkpoint:** `example.com` is blocked and other sites still work. Run this script on the VM:

```bash
curl -4 -s -m 10 -o /dev/null http://example.com; echo example.com exit=$?
curl -4 -s -m 8 -o /dev/null -w ifconfig.me_http=%{http_code} http://ifconfig.me
```

```text
example.com exit=28
ifconfig.me_http=200
```

Exit code 28 means the connection timed out: **Block** silently drops the packets, so the client waits.

Now see the same thing from the firewall. Open **Firewall › Log Files › Live View** and type `Block sites` in the filter box. The label column shows which rule dropped each packet:

![Live View filtered on Block sites, with the VM's packets to example.com blocked on LAN](./media/live-view-block.png)

<details><summary>Optional: use the command line</summary>

```bash
vmrun 'curl -4 -s -m 10 -o /dev/null http://example.com; echo example.com exit=$?; curl -4 -s -m 8 -o /dev/null -w ifconfig.me_http=%{http_code} http://ifconfig.me'
```

</details>

### 3c. Block vs. reject

On **Firewall › Rules**, select the **pencil** on the **Block sites** row, change **Action** to **Reject**, then **Save** and **Apply**.

✅ **Checkpoint:** run the script from 3b again. The connection to `example.com` now fails immediately.

```text
example.com exit=7
ifconfig.me_http=200
```

Exit code 7 is "connection refused": **Reject** answers TCP with a reset (and other protocols with an ICMP unreachable), so the client gives up at once. Use reject inside your network, where fast failures help users and apps. Use block facing the internet, where you don't want to confirm anything is there.

### 3d. Least privilege

Edit **Allow workload subnet to any** (the pencil on its row) and change:

| Field | Value |
|---|---|
| Description | `Allow workload subnet to the web` |
| Protocol | TCP |
| Source | `Workload_net` only: this field takes several values, so also untick **Single host or Network** in the list |
| Destination Port | `Web_ports` |

Select **Save**, then **Apply**. Your last two rules now look like this:

![Rules list ending with the reject rule for Blocked_sites and the TCP rule to Web_ports](./media/least-privilege-rules.png)

✅ **Checkpoint:** web traffic works, everything else is dropped by the default deny rule. Run this script on the VM:

```bash
ping -c2 -W2 1.1.1.1 | grep transmitted
curl -4 -s -m 8 -o /dev/null -w https=%{http_code} https://ifconfig.me
```

```text
2 packets transmitted, 0 received, 100% packet loss, time 1038ms
https=200
```

In **Live View**, type `1.1.1.1` in the filter box. No rule of yours blocked the ping, so the label is the default deny:

![Live View with two ICMP packets to 1.1.1.1 blocked by the default deny rule](./media/live-view-default-deny.png)

Leave this rule as it is: Step 4 installs nginx over HTTP and HTTPS.

<details><summary>Optional: use the command line</summary>

```bash
vmrun 'ping -c2 -W2 1.1.1.1 | grep transmitted; curl -4 -s -m 8 -o /dev/null -w https=%{http_code} https://ifconfig.me'
```

</details>

## Step 4 – Publish a web server

### 4a. Install nginx on the VM

Run this script on `opn101-vm1` with **Run command**. It takes a minute or two:

```bash
export DEBIAN_FRONTEND=noninteractive
apt-get update -q >/dev/null && apt-get install -y -q nginx >/dev/null
systemctl is-active nginx
```

✅ **Checkpoint:** the output is `active`.

This only works because of Step 2: the VM downloads the package through OPNsense.

<details><summary>Optional: use the command line</summary>

```bash
vmrun 'export DEBIAN_FRONTEND=noninteractive; apt-get update -q >/dev/null && apt-get install -y -q nginx >/dev/null; systemctl is-active nginx'
```

</details>

### 4b. Forward port 8080 to the VM

In OPNsense, go to **Firewall › NAT › Destination NAT**, select **+** and add:

| Field | Value |
|---|---|
| Description | `Publish web server on WAN 8080` |
| Interface | WAN |
| Version | IPv4 |
| Protocol | TCP |
| Source Address | leave the box empty (any source) |
| Destination Address | WAN address |
| Destination Port | **Single port or range**, `8080` |
| Redirect Target IP | **Single host or Network**, `192.168.100.4` |
| Redirect Target Port | **Single port**, `80` |
| Firewall rule | Register rule |

![The Destination NAT form, from WAN address port 8080 to 192.168.100.4 port 80](./media/destination-nat-form.png)

Select **Save**, then **Apply**.

**Why "Register rule":** a NAT rule only rewrites the packet; a firewall rule still has to allow it. **Register rule** adds that rule for you and keeps it in step with the NAT rule.

✅ **Checkpoint:** OPNsense created the firewall rule. On **Firewall › Rules**, type `Publish` in the search box and expand **Automatically generated rules**. The destination is already the VM's address, because OPNsense rewrites the packet before it checks the rules:

![The registered rule, which allows TCP on WAN to 192.168.100.4 port 80](./media/registered-rule.png)

Now browse to `http://<OPNsense public IP>:8080` (`http`, not `https`). The page **times out**. OPNsense is ready, but Azure hasn't let the traffic in.

<details><summary>Optional: check it from the command line</summary>

```bash
opnrun 'pfctl -s nat | grep rdr'
```

```text
no rdr proto carp all
rdr on hn0 inet proto tcp from any to (hn0) port = http-alt -> 192.168.100.4 port 80
```

The first line is a built-in rule for CARP (high availability); yours is the second. (`http-alt` is the name for port 8080.) To test the page from your machine:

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

</details>

### 4c. Open the NSG, for your IP only

The connection enters through OPNsense's WAN NIC, where `opn101-nva-nsg` only allows HTTPS from your IP so far. In the Azure portal:

1. Search for **opn101-nva-nsg** and open the network security group.
2. Go to **Settings › Inbound security rules** and select **+ Add**.
3. Fill in the form and select **Add**:

| Field | Value |
|---|---|
| Source | **My IP address** (the portal fills in your public IP) |
| Source port ranges | `*` |
| Destination | Any |
| Service | Custom |
| Destination port ranges | `8080` |
| Protocol | TCP |
| Action | Allow |
| Priority | `301` |
| Name | `allow-web-8080` |

<img src="./media/nsg-rule.png" width="584" alt="Add inbound security rule form with source My IP address, port 8080, TCP and priority 301">

> 🔒 Never choose **Any** as the source here: that publishes the page to the whole internet.

✅ **Checkpoint:** after about 30 seconds, reload `http://<OPNsense public IP>:8080`:

<img src="./media/nginx-page.png" width="700" alt="The nginx welcome page">

Then read nginx's log with **Run command** on `opn101-vm1`:

```bash
grep "GET / " /var/log/nginx/access.log | tail -1
```

```text
<your public IP> - - [...] "GET / HTTP/1.1" 200 … "-" "<your browser>"
```

Destination NAT doesn't change the source, so the VM sees *your* public IP, not OPNsense's. The reply leaves the VM through the UDR to OPNsense, which reverses the NAT and sends it back out of the WAN. That return path is why the UDR matters for inbound traffic too ([Challenge 1](#challenges)).

> 💡 **Why didn't the VM's own NSG block it?** `opn101-workload-nsg` has only the default rules, and the client is on the internet. But the default rule `AllowVnetInBound` uses the `VirtualNetwork` tag, and that tag [includes the address prefixes of your user-defined routes](https://learn.microsoft.com/azure/virtual-network/service-tags-overview#available-service-tags). With a `0.0.0.0/0` route on the subnet, it matches **every** address. So behind a firewall with a default route, the workload NSG doesn't filter internet traffic unless you add your own deny rules: here, OPNsense and `opn101-nva-nsg` do that job.

<details><summary>Optional: use the command line</summary>

Save your public IP in a variable:

```bash
mypip=$(curl -4 -s ifconfig.io)                 # Bash
```

```powershell
$mypip = (curl.exe -4 -s ifconfig.io).Trim()    # PowerShell (curl on Linux or macOS)
```

Check that it isn't empty, then, in either shell:

```bash
az network nsg rule create -g lab-opn101 --nsg-name opn101-nva-nsg -n allow-web-8080 --priority 301 --direction Inbound --access Allow --protocol Tcp --source-address-prefixes "$mypip" --destination-port-ranges 8080 -o none
```

Run the page test from 4b again, then read nginx's log:

```bash
vmrun 'tail -1 /var/log/nginx/access.log'
```

</details>

## Validate the lab

Run the scripts on `opn101-vm1` with **Run command**.

| Test | Where | Expected |
|---|---|---|
| Routing in Azure | Portal: `opn101-vm1VMNic` › **Help › Effective routes** | `User` `0.0.0.0/0` → Virtual appliance 192.168.100.84 |
| Routing in OPNsense | **System › Routes › Status** | `192.168.100.0/28` through 192.168.100.81 on LAN |
| VM egress IP | Script: `curl -4 -s -m 8 ifconfig.me` | The OPNsense public IP |
| Web allowed | Script: `curl -4 -s -o /dev/null -w %{http_code} https://ifconfig.me` | `200` |
| Blocked site | Script: `curl -4 -s -m 10 http://example.com; echo $?` | `7` (reject) |
| Other traffic denied | Script: `ping -c2 -W2 1.1.1.1` | 100% packet loss |
| Published site | Your browser: `http://<OPNsense public IP>:8080` | The nginx welcome page |
| What the firewall dropped | **Firewall › Log Files › Live View** | The blocked site and the ping, each with the rule that dropped it |

<details><summary>Optional: use the command line</summary>

```bash
az network nic show-effective-route-table -g lab-opn101 -n opn101-vm1VMNic -o table
vmrun 'curl -4 -s -m 8 ifconfig.me'
vmrun 'curl -4 -s -o /dev/null -w %{http_code} https://ifconfig.me'
vmrun 'curl -4 -s -m 10 http://example.com; echo $?'
vmrun 'ping -c2 -W2 1.1.1.1'
opnrun 'pfctl -sr; pfctl -s nat'
```

</details>

## Troubleshooting

| Symptom | Likely cause | Confirm | Fix |
|---|---|---|---|
| Web UI unreachable | Your public IP changed, or the script used Cloud Shell's IP | Portal: the source of `allow-https` in `opn101-nva-nsg` isn't your public IP | Edit the rule and set **Source** to **My IP address** |
| A change in OPNsense has no effect | Saved but not applied | The page shows "please remember to apply them" | Select **Apply** |
| `curl` from the VM still fails after 2d | Route table not associated, or the NAT rule is on LAN instead of WAN | Effective routes (2b); the interface column on **Firewall › NAT › Source NAT** | Associate the route table; edit the NAT rule |
| Rule exists but traffic is still blocked | A rule above it matches first | Live View: the label shows which rule blocked the packet | Move your rule up (3b), or fix the one above |
| `Blocked_sites` is empty | Alias not applied yet, or DNS lookup failed | The **Loaded#** column on **Firewall › Aliases** | **Apply** on the same page; check **System › Settings › General** DNS |
| Port 8080 times out | Missing NSG rule, or your public IP changed | Portal: the inbound rules of `opn101-nva-nsg` | Add the rule from 4c, or update its source |
| Port 8080 times out, the NSG is fine | No firewall rule for the NAT | **Firewall › Rules**: searching for `Publish` finds nothing | Set **Firewall rule** to **Register rule** on the NAT rule |
| Port 8080 shows a security or connection error | The browser switched to `https` | The address bar | Type `http://` explicitly |
| Run command is stuck or returns nothing | VM stopped, or another command is still running | Portal: the status on the VM's **Overview** page | Start the VM; wait for the previous command |
| `vmrun` or `opnrun` isn't recognized | The optional helpers are defined per shell window | – | Paste the helper block for your shell again (Prerequisites) |
| PowerShell: "running scripts is disabled" | Execution policy | `Get-ExecutionPolicy` | `Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass` |

<details><summary>Optional: read-only OPNsense commands</summary>

Through `opnrun` or the serial console: `pfctl -sr` (filter rules), `pfctl -s nat` (NAT rules), `pfctl -ss` (states), `netstat -rn -f inet` (routes).

</details>

## Clean up

Bash:

```bash
./2cleanup.sh
```

PowerShell:

```powershell
./2cleanup.ps1
```

It asks for confirmation, then deletes the `lab-opn101` resource group in the background. You can also do it in the Azure portal: open the resource group **lab-opn101**, select **Delete resource group** and type its name to confirm.

## Challenges

**1. Break the return path.** Remove the route table from the workload subnet: in the portal, open **opn101-workload-rt › Settings › Subnets**, select **…** at the end of the `workload` row, then **Dissociate**. Wait about 30 seconds and test both directions: the script from 2a, and the published page.

![The Dissociate option in the menu of the workload subnet](./media/dissociate-route-table.png)

<details><summary>What to observe</summary>

The VM loses the internet (2a again), and the published page times out too, even though you changed nothing for inbound traffic. Two things broke:

- **The NSG now drops the request.** Without the `0.0.0.0/0` route, the `VirtualNetwork` tag no longer covers the internet (see the note in 4c), so `opn101-workload-nsg` blocks the packet before it reaches the VM.
- **The reply would get lost anyway.** Add an inbound rule to `opn101-workload-nsg` that allows TCP port 80 from **My IP address**, and the request reaches nginx again, but the page still times out. The VM's answer now follows Azure's default route instead of going back through OPNsense, so it never gets un-NATed. This is **asymmetric routing**, the most common problem with firewalls in Azure.

Associate the route table again (2b) to fix it, and delete the extra NSG rule if you added one.

</details>

<details><summary>Optional: use the command line</summary>

```bash
az network vnet subnet update -g lab-opn101 --vnet-name opn101-vnet -n workload --remove routeTable -o none
```

</details>

**2. Do you need the static route?** On **System › Routes › Configuration**, untick the route from 2e and select **Apply**. Test the VM's internet access again. Does it still work? Which NIC does OPNsense use to reach 192.168.100.4 now?

<details><summary>Hint</summary>

It still works. **System › Routes › Status** has no row for 192.168.100.0/28, so OPNsense uses its default route and sends the VM's return traffic out of the WAN NIC. Azure delivers it because the whole VNet is one routing domain. It works by accident, and anything you configure on the LAN interface for that traffic is bypassed. Turn the route back on and **Apply**.

</details>

**3. Why does outbound NAT matter in Azure?** On **Firewall › NAT › Source NAT**, untick the rule from 2d, select **Apply**, and test from the VM.

<details><summary>What to observe</summary>

The VM loses the internet, although your pass rule still matches. Azure maps the public IP only to the WAN NIC's own private address, so a packet that leaves with 192.168.100.4 as its source has no public address to go back to. Tick the rule again and **Apply**.

</details>

**4. Defense in depth.** The firewall rule that **Register rule** created allows port 8080 from *any* source; only the NSG limits it to you. Edit the Destination NAT rule, type your public IP in the box under **Source Address**, then **Save** and **Apply**. Find the registered rule again (4b): what changed? Why keep the limit in both places?

<details><summary>Hint</summary>

The rule's source is now your IP instead of `*`, and the page still loads for you. If someone later widens the NSG rule (say, to `Internet` while troubleshooting), OPNsense still only lets you in. Each layer is managed by different people and tools, and either one can be changed by mistake.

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
- [Firewall logs and Live View](https://docs.opnsense.org/manual/logging_firewall.html)

**Azure**

- [Virtual network traffic routing (UDRs)](https://learn.microsoft.com/azure/virtual-network/virtual-networks-udr-overview)
- [Diagnose a VM routing problem](https://learn.microsoft.com/azure/virtual-network/diagnose-network-routing-problem)
- [Network security groups](https://learn.microsoft.com/azure/virtual-network/network-security-groups-overview) · [How NSGs filter traffic](https://learn.microsoft.com/azure/virtual-network/network-security-group-how-it-works)
- [Service tags, including `VirtualNetwork`](https://learn.microsoft.com/azure/virtual-network/service-tags-overview)
- [Create, change, or delete a route table](https://learn.microsoft.com/azure/virtual-network/manage-route-table)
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
