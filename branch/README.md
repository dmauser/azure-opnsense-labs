# Lab: Highly Available OPNsense Pair behind an Azure Internal Load Balancer

![Level](https://img.shields.io/badge/level-300-blue) ![Time](https://img.shields.io/badge/time-~45%20min-green) ![Cost](https://img.shields.io/badge/cost-~%240.25%2Fh-orange)

Deploy **two OPNsense firewalls** in a branch VNet, put them behind an **Azure Standard internal load balancer with HA ports**, and route a subnet's traffic through the pair. You'll see how Azure spreads flows across firewalls, how health probes take a failed firewall out of the path, and why flow symmetry matters.

## Table of contents

- [What you'll learn](#what-youll-learn)
- [Why this matters](#why-this-matters)
- [Architecture](#architecture)
- [Key concepts](#key-concepts)
- [Prerequisites](#prerequisites)
- [Estimated cost](#estimated-cost)
- [Step 1 – Deploy the lab](#step-1--deploy-the-lab)
- [Step 2 – Let the test subnet through both firewalls](#step-2--let-the-test-subnet-through-both-firewalls)
- [Step 3 – Watch the load balancer spread flows](#step-3--watch-the-load-balancer-spread-flows)
- [Validate the lab](#validate-the-lab)
- [Troubleshooting](#troubleshooting)
- [Clean up](#clean-up)
- [Challenges](#challenges)
- [Taking it to production](#taking-it-to-production)
- [References](#references)

## What you'll learn

- Deploy two OPNsense NVAs in one VNet and add their LAN NICs to a load balancer backend pool.
- Configure an internal load balancer with an **HA ports** rule and a **health probe**, and explain what each does for an NVA.
- Route a subnet through the load balancer frontend with a **UDR**, and configure the same route, rule and NAT on both firewalls.
- Explain why each flow stays on one firewall in both directions (**flow symmetry**), and what breaks when the firewalls differ.
- Watch the load balancer **fail over** when a firewall stops answering its probe.

## Why this matters

A single firewall VM is a single point of failure: a reboot, an update or a crash cuts off every subnet behind it. Putting two or more NVAs behind an internal load balancer is the most common way to make third-party firewalls highly available in Azure. The load balancer sends each flow to a healthy firewall and stops using one that fails its health probe, with no route changes.

This design brings its own rules: HA ports to forward every protocol and port, probes that reflect whether the firewall can really forward traffic, identical configuration on every firewall, and attention to **symmetry**, so a flow and its reply cross the same firewall. Building it yourself is the quickest way to understand those rules.

## Architecture

![ILB lab architecture: branch-vm1 in the main subnet routes through the internal load balancer to two OPNsense firewalls, each with its own public IP; replies return to the firewall that translated them and go straight back to the VM](./media/diagram.png)

*[Open in draw.io](https://app.diagrams.net/#Uhttps%3A%2F%2Fraw.githubusercontent.com%2Fdmauser%2Fazure-opnsense-labs%2Fmain%2Fbranch%2Fdiagram.drawio) to explore or edit it in your browser · Source: [diagram.drawio](diagram.drawio) (also opens in the draw.io extension for VS Code)*

| Component | Network | Details |
|---|---|---|
| **Branch VNet** (`branch1-vnet`) | 192.168.100.0/24 | Resource group `lab-opn-branch` |
| `main` subnet | 192.168.100.0/28 | `branch-vm1` at **192.168.100.4** (Ubuntu, no public IP), route table `rt-branch1-to-nva` |
| `untrusted` subnet (WAN) | 192.168.100.16/28 | OPNsense WAN NICs, each with its own public IP |
| `trusted` subnet (LAN) | 192.168.100.32/28 | OPNsense LAN NICs, Azure gateway **192.168.100.33** (`LAN_GW`), load balancer frontend **192.168.100.40** |
| **Load balancer** (`branch1-nvalb`) | trusted | Standard SKU, internal, rule `haportrule` (all protocols, all ports), probe `httpsprobe` (TCP 443) |
| **NSG** (`<region>-default-nsg`) | all three subnets | HTTPS (web UI) from your IP only, and traffic from the VNet |

## Key concepts

- **HA ports**: a load-balancing rule with protocol `All` and port `0` that forwards every TCP and UDP flow on every port. It's designed for NVAs, which must pass any traffic, not just one service. [Learn more](https://learn.microsoft.com/azure/load-balancer/load-balancer-ha-ports-overview)
- **Health probes**: the load balancer checks each firewall (here, TCP 443 on the LAN NIC) from `168.63.129.16`. A firewall that stops answering gets no new flows. Choose a probe that fails when the firewall can't forward. [Learn more](https://learn.microsoft.com/azure/load-balancer/load-balancer-custom-probe-overview)
- **Flow hashing**: the load balancer picks a backend per flow, from a hash of its 5-tuple (source and destination IP and port, protocol). Every packet of a flow goes to the same firewall; a new connection, with a new source port, may go to the other one. [Learn more](https://learn.microsoft.com/azure/load-balancer/distribution-mode-concepts)
- **UDR to the load balancer frontend**: `rt-branch1-to-nva` sends `0.0.0.0/0` from `main` to the frontend IP, so branch traffic goes through whichever firewall the load balancer picks. [Learn more](https://learn.microsoft.com/azure/virtual-network/virtual-networks-udr-overview)
- **Flow symmetry**: a stateful firewall must see both directions of a flow. Outbound internet traffic stays symmetric here because each OPNsense translates it to its *own* public IP, so replies come back to the same firewall. [Learn more](https://learn.microsoft.com/azure/architecture/networking/guide/network-virtual-appliance-high-availability)
- **Same configuration on every firewall**: the load balancer doesn't know what each firewall allows. If one firewall is missing a rule, route or NAT entry, only the flows hashed to it fail, which is one of the hardest problems to spot. [Learn more](https://docs.opnsense.org/manual/firewall.html)

## Prerequisites

The lab runs in **Bash** or **PowerShell**: the deployment comes as `1deploy.sh` and `1deploy.ps1` (and, for Bash, as [deploy.azcli](deploy.azcli) to run section by section), and every command below works in either shell unless a step shows separate Bash and PowerShell blocks.

### What you need

| Requirement | Details |
|---|---|
| **Azure subscription** | **Contributor** (or Owner) on the *subscription*, not just a resource group: the OPNsense template accepts the FreeBSD Marketplace image terms at subscription scope. |
| **vCPU quota** | 3 vCPUs in the DSv2 family in your region (two firewalls and the test VM). The check below shows your limit. |
| **A shell** | **Bash**: Linux, macOS, WSL or [Azure Cloud Shell](https://learn.microsoft.com/azure/cloud-shell/overview) (nothing to install).<br>**PowerShell**: Windows PowerShell 5.1 (built into Windows 10 and 11), or [PowerShell 7](https://learn.microsoft.com/powershell/scripting/install/installing-powershell) on Windows, Linux, macOS or Cloud Shell. |
| **Azure CLI** | [Install the Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) (already in Cloud Shell). The scripts were written for version 2.84. Run `az upgrade` if yours is older. |
| **curl and git** | Both are included in Windows 10 and 11 (as `curl.exe`), macOS, most Linux distributions and Cloud Shell. Without git, download the repository as a ZIP from GitHub. |
| **A browser** | For the two OPNsense web UIs. They're reachable only from the public IP you deploy from. |

### Get the files

Bash:

```bash
git clone https://github.com/dmauser/azure-opnsense-labs.git
cd azure-opnsense-labs/branch
chmod +x *.sh
```

PowerShell:

```powershell
git clone https://github.com/dmauser/azure-opnsense-labs.git
Set-Location azure-opnsense-labs/branch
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
curl -4 -s --max-time 10 ifconfig.io; echo        # your public IPv4: the web UIs will allow only this address
az provider show -n Microsoft.Network --query registrationState -o tsv   # Registered
az provider show -n Microsoft.Compute --query registrationState -o tsv   # Registered
az vm list-usage -l westus3 --query "[?name.value=='standardDSv2Family'].{family:localName, used:currentValue, limit:limit}" -o table   # limit - used >= 3
```

PowerShell:

```powershell
$PSVersionTable.PSVersion                         # 5.1 or 7.x
az version -o table                               # azure-cli 2.84 or later
az account show --query "{subscription:name, user:user.name}" -o table   # the subscription you chose
curl.exe -4 -s --max-time 10 ifconfig.io          # your public IPv4 (in PowerShell 7 on Linux or macOS, use curl)
az provider show -n Microsoft.Network --query registrationState -o tsv   # Registered
az provider show -n Microsoft.Compute --query registrationState -o tsv   # Registered
az vm list-usage -l westus3 --query "[?name.value=='standardDSv2Family'].{family:localName, used:currentValue, limit:limit}" -o table   # limit - used >= 3
```

Use your own region instead of `westus3` if you deploy elsewhere. If a provider shows `NotRegistered`, run `az provider register -n <namespace>` and check again a few minutes later.

### Two helpers for the checkpoints

The test VM has no public IP, and some checkpoints read each firewall's own state. [Run Command](https://learn.microsoft.com/azure/virtual-machines/linux/run-command) runs a command on a VM through the Azure agent, with no network path needed. Define these once in the shell you use for the lab. `opnrun` takes the firewall's name first:

Bash:

```bash
vmrun()  { az vm run-command invoke -g lab-opn-branch -n branch-vm1 --command-id RunShellScript --scripts "$1" --query "value[0].message" -o tsv; }
opnrun() { az vm run-command invoke -g lab-opn-branch -n "$1"       --command-id RunShellScript --scripts "$2" --query "value[0].message" -o tsv; }
```

PowerShell:

```powershell
function vmrun  { param([string]$Cmd) az vm run-command invoke -g lab-opn-branch -n branch-vm1 --command-id RunShellScript --scripts $Cmd --query 'value[0].message' -o tsv }
function opnrun { param([string]$Vm, [string]$Cmd) az vm run-command invoke -g lab-opn-branch -n $Vm --command-id RunShellScript --scripts $Cmd --query 'value[0].message' -o tsv }
```

Each call takes 20–40 seconds. The output starts with `Enable succeeded:` and shows the command's `[stdout]` and `[stderr]`. The commands you pass run *on the VM* in Linux or FreeBSD, so they're the same whichever shell you use; that's why they're in single quotes.

> 🔒 `opnrun` runs as **root** on the firewall. Anyone with Run Command rights on the VM has that access. In this lab, use it only to *read* state (`pfctl`, `netstat`); configure OPNsense in its web UI.

## Estimated cost

Approximate pay-as-you-go prices for **West US 3**, checked December 2026. Verify with the [Azure pricing calculator](https://azure.microsoft.com/pricing/calculator/).

| Resource | SKU / details | Qty | $/h each | $/h total |
|---|---|:---:|:---:|:---:|
| OPNsense VMs | `Standard_DS1_v2`, FreeBSD, no software fee | 2 | $0.073 | $0.146 |
| Test VM (`branch-vm1`) | `Standard_DS1_v2` | 1 | $0.073 | $0.073 |
| Standard load balancer | Internal, one rule | 1 | ~$0.025 | $0.025 |
| Standard public IPs | One per OPNsense | 2 | $0.005 | $0.010 |

| Scenario | Estimated cost |
|---|---|
| Per hour | ~**$0.25** |
| Per day | ~**$6.10** |

The script sets every VM to shut down at 04:00 UTC to limit cost if you forget. The load balancer and public IPs keep billing: run [cleanup](#clean-up) when you finish.

## Step 1 – Deploy the lab

Bash:

```bash
./1deploy.sh
```

PowerShell:

```powershell
./1deploy.ps1
```

Or, in Bash, work through [deploy.azcli](deploy.azcli) section by section to watch each resource appear: paste each block into your shell, or run the lines from VS Code with the [Azure CLI Tools](https://marketplace.visualstudio.com/items?itemName=ms-vscode.azurecli) extension. It runs the same commands as `1deploy.sh`.

**What happens:** the script asks for a region, username and password, then creates `lab-opn-branch` with:

| Part | What it does |
|---|---|
| VNet | `branch1-vnet` with `main`, `untrusted` and `trusted` subnets |
| OPNsense NVA1 and NVA2 | Two OPNsense 26.7 firewalls from [opnazure](https://github.com/dmauser/opnazure), with `root` set to your password and every resource tagged `deployedBy: opnazure`. NVA1 accepts the FreeBSD image terms first; the script waits (up to 45 minutes) for both, because the next parts change their NICs |
| Test VM | `branch-vm1` (192.168.100.4) in `main`, with no public IP |
| NSG | HTTPS only from your IP, and traffic from the VNet; applied to all three subnets |
| Load balancer | `branch1-nvalb` with frontend 192.168.100.40, the HA ports rule and the TCP 443 probe, and both LAN NICs in the backend pool |
| UDR | `rt-branch1-to-nva` sends `main` to the load balancer frontend |
| Extras | Boot diagnostics and a 04:00 UTC auto-shutdown on every VM |

It takes 15–20 minutes.

> 🔒 If you run the script in Cloud Shell, the HTTPS rule allows Cloud Shell's IP, not yours. Set `mypip` (Bash) or `$mypip` (PowerShell) in the script to the IP you browse from.

✅ **Checkpoint:** both firewalls are in the backend pool, and `branch-vm1` sends everything to the load balancer.

```bash
az network lb address-pool show -g lab-opn-branch --lb-name branch1-nvalb -n nvabackend --query "backendIPConfigurations[].id" -o tsv
az network nic show-effective-route-table -g lab-opn-branch -n branch-vm1VMNic -o table
```

```text
/subscriptions/<id>/resourceGroups/lab-opn-branch/providers/Microsoft.Network/networkInterfaces/branch1-nvalb1-Trusted-NIC/ipConfigurations/ipconfig1
/subscriptions/<id>/resourceGroups/lab-opn-branch/providers/Microsoft.Network/networkInterfaces/branch1-nvalb2-Trusted-NIC/ipConfigurations/ipconfig1
Source    State    Address Prefix    Next Hop Type     Next Hop IP
--------  -------  ----------------  ----------------  --------------
Default   Active   192.168.100.0/24  VnetLocal
Default   Invalid  0.0.0.0/0         Internet
User      Active   0.0.0.0/0         VirtualAppliance  192.168.100.40
```

Now see the starting point: the VM can't reach the internet yet.

```bash
vmrun 'curl -4 -s -m 8 ifconfig.io || echo FAILED'
```

You get `FAILED`: the packets reach a firewall through the load balancer, and the firewall drops them. Step 2 fixes that.

## Step 2 – Let the test subnet through both firewalls

The configuration opnazure installs only allows and NATs traffic from `LAN net`, the trusted subnet (192.168.100.32/28). `branch-vm1` lives in `main` (192.168.100.0/28), so both firewalls drop its traffic until you allow it. This is the same thing you'd do for any subnet behind a firewall that isn't directly connected to it.

Get the two web UI addresses:

```bash
az network public-ip list -g lab-opn-branch --query "[].{name:name, ip:ipAddress}" -o table
```

Sign in to each (`https://<public IP>`, user `root`, your password) and make the **same three changes on both** `branch1-nvalb1` and `branch1-nvalb2`. Click **Apply** after each.

### 2a. Route back to `main` through the LAN

**System › Routes › Configuration**: add a route with network `192.168.100.0/28` and gateway `LAN_GW`.

**Why:** the firewall isn't directly connected to `main`. Without this route, its default route would send replies to `branch-vm1` out of the WAN interface instead of the LAN.

✅ **Checkpoint** (run it for `branch1-nvalb2` too):

```bash
opnrun branch1-nvalb1 'netstat -rn -f inet | grep ^192.168.100.0/28'
```

```text
192.168.100.0/28   192.168.100.33     UGS             hn1
```

### 2b. Allow `main` on the LAN interface

**Firewall › Rules › LAN**: add a rule.

| Field | Value |
|---|---|
| Action | Pass |
| Interface | LAN |
| Direction | in |
| TCP/IP version | IPv4 |
| Protocol | any |
| Source | `192.168.100.0/28` |
| Destination | any |
| Description | Allow main subnet to any |

**Why:** the default LAN rule only allows `LAN net`, which doesn't include `main`.

✅ **Checkpoint** (both firewalls):

```bash
opnrun branch1-nvalb1 'pfctl -sr | grep 192.168.100.0/28'
```

```text
pass in quick on hn1 inet from 192.168.100.0/28 to any flags S/SA keep state label "…"
```

### 2c. Outbound NAT for `main`

**Firewall › NAT › Source NAT** is already in **Hybrid** mode. Add a rule:

| Field | Value |
|---|---|
| Interface | WAN |
| TCP/IP version | IPv4 |
| Protocol | any |
| Source | `192.168.100.0/28` |
| Destination | any |
| Translation / target | WAN address |
| Description | NAT main subnet to WAN address |

**Why:** automatic outbound NAT only covers `LAN net`. Without this rule, `branch-vm1`'s traffic would leave with a private source address, and Azure would drop it. Translating to *each firewall's own* WAN address is also what keeps the flows symmetric: the reply comes back to the firewall that sent the request.

✅ **Checkpoint** (both firewalls):

```bash
opnrun branch1-nvalb1 'pfctl -s nat | grep 192.168.100.0/28'
```

```text
nat on hn0 inet from 192.168.100.0/28 to any -> (hn0:0) port 1024:65535
```

## Step 3 – Watch the load balancer spread flows

Each new connection from `branch-vm1` has a new source port, so the load balancer may hash it to either firewall, and each firewall translates it to its own public IP. Ask a "what's my IP" service six times:

```bash
vmrun 'for i in 1 2 3 4 5 6; do curl -4 -s -m 5 ifconfig.io; done'
```

✅ **Checkpoint:** six lines, each the public IP of `branch1-nvalb1` or `branch1-nvalb2` (compare with the list in Step 2), usually a mix of both:

```text
<nvalb1 public IP>
<nvalb2 public IP>
<nvalb2 public IP>
<nvalb1 public IP>
<nvalb1 public IP>
<nvalb2 public IP>
```

If you only ever see one IP, run it again: the hash is random per flow. If it stays on one, see [Troubleshooting](#troubleshooting).

## Validate the lab

| Test | Command | Expected |
|---|---|---|
| Routing in Azure | `az network nic show-effective-route-table -g lab-opn-branch -n branch-vm1VMNic -o table` | `User` `0.0.0.0/0` → `VirtualAppliance` 192.168.100.40 |
| Both firewalls healthy | The probe metric below | Two lines, one per LAN IP, each `100.0` |
| Traffic spreads | The `curl` loop from Step 3 | Both firewall public IPs |
| Same config on both | `opnrun branch1-nvalb1 'pfctl -sr; pfctl -s nat'`, then `branch1-nvalb2` | The rule and NAT entry for 192.168.100.0/28 on both |

Health probe status per backend, over the last few minutes (the same command works in both shells):

```bash
az monitor metrics list --resource $(az network lb show -g lab-opn-branch -n branch1-nvalb --query id -o tsv) --metric DipAvailability --filter "BackendIPAddress eq '*'" --interval PT1M --query "value[0].timeseries[].[metadatavalues[0].value, data[-2].average]" -o tsv
```

```text
<LAN IP of one firewall>	100.0
<LAN IP of the other>	100.0
```

In each web UI, **Firewall › Log Files › Live View** filtered on `192.168.100.4` shows the flows that firewall handled while you repeat the test.

## Troubleshooting

| Symptom | Likely cause | Confirm | Fix |
|---|---|---|---|
| Backends unhealthy (probe at 0) | OPNsense doesn't answer TCP 443 on the LAN from `168.63.129.16` | Probe metric above; Live View shows blocked probes on LAN | Allow TCP 443 from `168.63.129.16` on the LAN interface |
| Only one firewall used | The other is unhealthy, or your test reuses one connection | Probe metric per backend | Fix the probe; use new connections for each test |
| No internet from `branch-vm1` (`curl` times out) | Step 2 not done on either firewall | `opnrun <fw> 'pfctl -sr; pfctl -s nat'` has nothing for 192.168.100.0/28 | Do [Step 2](#step-2--let-the-test-subnet-through-both-firewalls) on both firewalls |
| About half of the connections fail | Step 2 done on one firewall only | Repeat the Step 3 loop: only one public IP ever appears, and some lines are missing | Make both firewalls' configuration identical |
| Lab deployment fails with `DeploymentActive` on `freebsd-terms-read-…` | An older opnazure template: two deployments in one resource group accepted the image terms at the same time | Activity log of the subscription | Run the deployment again: it starts NVA2 only after NVA1 accepted the terms. Current opnazure names these deployments per VM |
| Web UI unreachable | Your public IP changed, or the script used Cloud Shell's IP | `curl -4 ifconfig.io` vs. the source of `default-allow-https` | Update the rule's source IP |
| `vmrun` or `opnrun` isn't recognized | The helpers are defined per shell window | – | Paste the helper block for your shell again ([Prerequisites](#two-helpers-for-the-checkpoints)) |
| PowerShell: "running scripts is disabled" | Execution policy | `Get-ExecutionPolicy` | `Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass` |

## Clean up

Bash:

```bash
./2cleanup.sh
```

PowerShell:

```powershell
./2cleanup.ps1
```

It asks for confirmation, then deletes the `lab-opn-branch` resource group in the background.

## Challenges

**1. Fail a firewall.** Stop `branch1-nvalb1` and rerun the `curl` loop from Step 3:

```bash
az vm stop -g lab-opn-branch -n branch1-nvalb1 -o none
```

<details><summary>What to observe</summary>

After the probe marks it down (a few probe intervals), every new connection uses `branch1-nvalb2`'s public IP, and the probe metric shows one backend at 0. Nothing changed in the route table: the load balancer did the failover. Start the VM again (`az vm start`) and watch both IPs return.

</details>

**2. Make the probe meaningful.** TCP 443 only proves the web UI answers. What would you probe to prove the firewall can forward traffic?

<details><summary>Hint</summary>

Read the probe guidance in [Deploy highly available NVAs](https://learn.microsoft.com/azure/architecture/networking/guide/network-virtual-appliance-high-availability), then consider an OPNsense service that only answers when the firewall and its uplink are healthy, and what happens to *all* flows if both probes fail at once.

</details>

**3. Let the firewalls drift apart.** On `branch1-nvalb2` only, disable the Source NAT rule from 2c (untick it, **Apply**). Run the Step 3 loop a few times.

<details><summary>What to observe</summary>

Only `branch1-nvalb1`'s IP appears, and some lines are simply missing: the flows hashed to `branch1-nvalb2` leave with the private source 192.168.100.4 and never get a reply. Both probes stay healthy, so the load balancer keeps sending flows to the broken firewall. That's why HA pairs need identical configuration (OPNsense's HA sync does this in production). Enable the rule again.

</details>

**4. Add east-west traffic.** Add a second subnet with its own VM and a UDR to the frontend. Why does traffic between the two subnets stay symmetric, even with two firewalls?

<details><summary>Hint</summary>

The load balancer hashes on the flow's 5-tuple, and both directions of the flow use the same frontend, so the reply is hashed to the same firewall. Each firewall also needs a static route and a rule for the new subnet.

</details>

## Taking it to production

- Use availability zones or an availability set for the firewalls, and keep their configurations in sync (OPNsense HA sync, or the opnazure *Active-Active* scenario).
- Add a public load balancer for inbound traffic, and plan source NAT so return traffic stays symmetric.
- Use a health probe that reflects forwarding health, not only management.
- Manage the firewalls over a private path instead of public IPs, and limit who has Run Command and Contributor rights on them: both give root access.

## References

**Azure**

- [Deploy highly available NVAs](https://learn.microsoft.com/azure/architecture/networking/guide/network-virtual-appliance-high-availability)
- [HA ports overview](https://learn.microsoft.com/azure/load-balancer/load-balancer-ha-ports-overview)
- [Load Balancer health probes](https://learn.microsoft.com/azure/load-balancer/load-balancer-custom-probe-overview)
- [Load Balancer distribution modes](https://learn.microsoft.com/azure/load-balancer/distribution-mode-concepts)
- [Virtual network traffic routing (UDRs)](https://learn.microsoft.com/azure/virtual-network/virtual-networks-udr-overview)
- [Network security groups](https://learn.microsoft.com/azure/virtual-network/network-security-groups-overview)
- [Diagnose a VM routing problem](https://learn.microsoft.com/azure/virtual-network/diagnose-network-routing-problem)
- [Run scripts in a Linux VM with Run Command](https://learn.microsoft.com/azure/virtual-machines/linux/run-command)
- [Install the Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) · [Azure CLI in PowerShell: quoting differences](https://learn.microsoft.com/cli/azure/use-azure-cli-successfully-powershell)

**OPNsense**

- [Firewall rules](https://docs.opnsense.org/manual/firewall.html)
- [Network Address Translation](https://docs.opnsense.org/manual/nat.html)
- [Routes](https://docs.opnsense.org/manual/routes.html)
- [opnazure: OPNsense on Azure templates](https://github.com/dmauser/opnazure)

**PowerShell**

- [Installing PowerShell](https://learn.microsoft.com/powershell/scripting/install/installing-powershell)
- [about_Execution_Policies](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_execution_policies)
