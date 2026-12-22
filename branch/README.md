# Lab: Highly Available OPNsense Pair behind an Azure Internal Load Balancer

![Level](https://img.shields.io/badge/level-300-blue) ![Time](https://img.shields.io/badge/time-~45%20min-green) ![Cost](https://img.shields.io/badge/cost-~%240.26%2Fh-orange)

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
- [Validate the lab](#validate-the-lab)
- [Troubleshooting](#troubleshooting)
- [Clean up](#clean-up)
- [Challenges](#challenges)
- [Taking it to production](#taking-it-to-production)
- [References](#references)

## What you'll learn

- Deploy two OPNsense NVAs in one VNet and add their LAN NICs to a load balancer backend pool.
- Configure an internal load balancer with an **HA ports** rule and a **health probe**, and explain what each does for an NVA.
- Route a subnet through the load balancer frontend with a **UDR**, and keep your own management traffic out of that path.
- Watch the load balancer **fail over** when a firewall stops answering its probe.

## Why this matters

A single firewall VM is a single point of failure: a reboot, an update or a crash cuts off every subnet behind it. Putting two or more NVAs behind an internal load balancer is the most common way to make third-party firewalls highly available in Azure. The load balancer sends each flow to a healthy firewall and stops using one that fails its health probe, with no route changes.

This design brings its own rules: HA ports to forward every protocol and port, probes that reflect whether the firewall can really forward traffic, and attention to **symmetry**, so a flow and its reply cross the same firewall. Building it yourself is the quickest way to understand those rules.

## Architecture

```mermaid
flowchart TB
    internet((Internet))
    subgraph vnet["branch1-vnet 192.168.100.0/24"]
        subgraph main["main 192.168.100.0/28"]
            vm["branch-vm1<br/>Ubuntu"]
        end
        subgraph trusted["trusted 192.168.100.32/28"]
            ilb["Internal load balancer<br/>branch1-nvalb<br/>HA ports · probe TCP 443"]
        end
        subgraph nvas["OPNsense pair"]
            nva1["branch1-nvalb1"]
            nva2["branch1-nvalb2"]
        end
        untrusted["untrusted 192.168.100.16/28<br/>WAN NICs with public IPs"]
    end
    vm -- "UDR 0.0.0.0/0 → ILB frontend" --> ilb
    ilb -- "flow hash" --> nva1
    ilb -- "flow hash" --> nva2
    nva1 --> untrusted
    nva2 --> untrusted
    untrusted --> internet
```

| Component | Network | Details |
|---|---|---|
| **Branch VNet** (`branch1-vnet`) | 192.168.100.0/24 | Resource group `lab-opn-branch` |
| `main` subnet | 192.168.100.0/28 | `branch-vm1` (Ubuntu, test client), route table `rt-branch1-to-nva` |
| `untrusted` subnet | 192.168.100.16/28 | OPNsense WAN NICs, each with a public IP |
| `trusted` subnet | 192.168.100.32/28 | OPNsense LAN NICs, load balancer frontend |
| **Load balancer** (`branch1-nvalb`) | trusted | Standard SKU, internal, rule `haportrule` (all protocols, all ports), probe `httpsprobe` (TCP 443) |

## Key concepts

- **HA ports**: a load-balancing rule with protocol `All` and port `0` that forwards every TCP and UDP flow on every port. It's designed for NVAs, which must pass any traffic, not just one service. [Learn more](https://learn.microsoft.com/azure/load-balancer/load-balancer-ha-ports-overview)
- **Health probes**: the load balancer checks each firewall (here, TCP 443 on the LAN NIC) from `168.63.129.16`. A firewall that stops answering gets no new flows. Choose a probe that fails when the firewall can't forward. [Learn more](https://learn.microsoft.com/azure/load-balancer/load-balancer-custom-probe-overview)
- **UDR to the load balancer frontend**: `rt-branch1-to-nva` sends `0.0.0.0/0` from `main` to the frontend IP, so branch traffic goes through whichever firewall the load balancer picks. A second route sends your own public IP straight to the internet, so your management session doesn't take the firewall path. [Learn more](https://learn.microsoft.com/azure/virtual-network/virtual-networks-udr-overview)
- **Flow symmetry**: a stateful firewall must see both directions of a flow. Outbound internet traffic stays symmetric here because each OPNsense translates it to its own public IP, so replies come back to the same firewall. [Learn more](https://learn.microsoft.com/azure/architecture/networking/guide/network-virtual-appliance-high-availability)

## Prerequisites

Complete the [shared prerequisites](../README.md#before-you-start), then:

```bash
git clone https://github.com/dmauser/azure-opnsense-labs.git
cd azure-opnsense-labs/branch
```

> ℹ️ This lab is an Azure CLI file ([deploy.azcli](deploy.azcli)) that you run **section by section**, so you can watch each resource appear. Paste each block into your shell, or open the file in VS Code with the [Azure CLI Tools](https://marketplace.visualstudio.com/items?itemName=ms-vscode.azurecli) extension and run the lines from there.

## Estimated cost

Approximate pay-as-you-go prices for **West US 3**, checked December 2026. Verify with the [Azure pricing calculator](https://azure.microsoft.com/pricing/calculator/).

| Resource | SKU / details | Qty | $/h each | $/h total |
|---|---|:---:|:---:|:---:|
| OPNsense VMs | `Standard_DS1_v2`, FreeBSD, no software fee | 2 | $0.073 | $0.146 |
| Test VM (`branch-vm1`) | `Standard_DS1_v2` | 1 | $0.073 | $0.073 |
| Standard load balancer | Internal, one rule | 1 | ~$0.025 | $0.025 |
| Standard public IPs | 2 × OPNsense, 1 × test VM | 3 | $0.005 | $0.015 |

| Scenario | Estimated cost |
|---|---|
| Per hour | ~**$0.26** |
| Per day | ~**$6.20** |

The script sets every VM to shut down at 04:00 UTC to limit cost if you forget. The load balancer and public IPs keep billing: run [cleanup](#clean-up) when you finish.

## Step 1 – Deploy the lab

Work through [deploy.azcli](deploy.azcli) section by section:

| Section | What it does |
|---|---|
| Parameters | Sets region, names and address ranges, asks for your password, and detects your public IP |
| Resource group and VNet | Creates `lab-opn-branch` and `branch1-vnet` with `main`, `untrusted` and `trusted` subnets |
| OPNsense NVA1 and NVA2 | Deploys two OPNsense 26.7 firewalls from [opnazure](https://github.com/dmauser/opnazure), with `root` set to your password and every resource tagged `deployedBy: opnazure`, then waits (up to 45 minutes) for both to finish, because the next sections change their NICs |
| NSG | Allows HTTPS only from your IP, IKE/IPsec, and traffic from the VNet; applies it to all three subnets |
| Load balancer | Creates `branch1-nvalb` with the HA ports rule and TCP 443 probe, and adds both LAN NICs to the backend |
| Branch VM and UDR | Creates `branch-vm1` and the route table that sends `main` to the load balancer frontend |
| Extras | Boot diagnostics and auto-shutdown |

✅ **Checkpoint:** both firewalls are in the backend pool and healthy.

```bash
az network lb address-pool show -g lab-opn-branch --lb-name branch1-nvalb -n nvabackend \
  --query "backendIPConfigurations[].id" -o tsv
```

Expect two IP configurations, one per OPNsense LAN NIC. In the portal, **branch1-nvalb › Monitoring › Insights** (or the **Health Probe Status** metric) should show both backends up.

## Step 2 – Let the test subnet through both firewalls

The UDR sends `branch-vm1`'s traffic to the firewalls, but the configuration opnazure installs only allows and NATs traffic from `LAN net`, the trusted subnet (192.168.100.32/28). `branch-vm1` lives in `main` (192.168.100.0/28), so both firewalls drop its traffic until you allow it. This is the same thing you'd do for any subnet behind a firewall that isn't directly connected to it.

Sign in to each OPNsense (`https://<public IP>`, user `root`, your password) and make the same three changes on **both** `branch1-nvalb1` and `branch1-nvalb2`:

1. **System › Routes › Configuration**: add a route to `192.168.100.0/28` with gateway `LAN_GW`, then **Apply**.
   **Why:** the firewall isn't directly connected to `main`. Without this route, replies to `branch-vm1` would leave through the WAN interface instead of the LAN, and the flow would be asymmetric.
2. **Firewall › Rules › LAN**: add a **Pass** rule, source network `192.168.100.0/28`, destination `any`, then **Apply**.
   **Why:** the default LAN rule only allows `LAN net`, which doesn't include `main`.
3. **Firewall › NAT › Outbound**: the mode is already **Hybrid**. Add a rule with interface `WAN`, source `192.168.100.0/28`, translation **Interface address**, then **Apply**.
   **Why:** automatic outbound NAT only covers `LAN net`. Without this rule, `branch-vm1`'s traffic would leave with a private source address, and the replies would never come back.

✅ **Checkpoint:** on each firewall, **System › Routes › Status** lists `192.168.100.0/28` via the LAN gateway, and **Firewall › NAT › Outbound** shows your rule under manual rules. The next section proves it end to end.

## Validate the lab

### 1. Effective routes on the test VM

```bash
nic=$(az vm show -g lab-opn-branch -n branch-vm1 --query "networkProfile.networkInterfaces[0].id" -o tsv)
az network nic show-effective-route-table --ids "$nic" -o table
```

Expect `0.0.0.0/0` with source `User`, next hop type `VirtualAppliance`, and the load balancer frontend IP; and your public IP `/32` with next hop `Internet`.

### 2. Traffic through the firewalls

Open `branch-vm1` in the **Serial console**, sign in, and check which public IP the internet sees:

```bash
for i in $(seq 1 6); do curl -s -4 --max-time 5 ifconfig.io; done
```

Each new connection is hashed to one firewall, so you should see the public IP of `branch1-nvalb1`, `branch1-nvalb2`, or both. Compare them with:

```bash
az network public-ip list -g lab-opn-branch --query "[].{name:name, ip:ipAddress}" -o table
```

### 3. Each firewall sees the traffic

Sign in to each OPNsense (`https://<public IP>`, user `root`) and open **Firewall › Log Files › Live View** while you repeat the test.

## Troubleshooting

| Symptom | Likely cause | Confirm | Fix |
|---|---|---|---|
| Backends unhealthy | OPNsense doesn't answer TCP 443 on the LAN from `168.63.129.16` | Health probe metric at 0; Live View shows blocked probes | Allow TCP 443 from `168.63.129.16` on the LAN interface |
| Only one firewall used | The other one is unhealthy, or your test reuses connections | Health probe status per backend | Fix the probe; use new connections for each test |
| No internet from `branch-vm1` (`curl` times out) | Step 2 not done on one or both firewalls | Live View shows the traffic from `192.168.100.4` blocked, or leaving WAN without NAT | Repeat [Step 2](#step-2--let-the-test-subnet-through-both-firewalls) on both firewalls |
| Lab deployment fails with `DeploymentActive` on `freebsd-terms-read-…` | An older opnazure template: two deployments in one resource group accepted the image terms at the same time | Activity log of the subscription | Rerun the OPNsense section: it deploys NVA2 only after NVA1 accepted the terms. Current opnazure names these deployments per VM |
| `branch-vm1` creation fails with a public IP quota error | The subscription limit for public IPs (often 10) is reached | `az network public-ip list --query "length(@)"` | Delete unused public IPs or request a quota increase |
| Web UI unreachable | Your public IP changed | `curl -4 ifconfig.io` vs. the `default-allow-https` rule | Update the rule's source IP |

## Clean up

```bash
chmod +x 2cleanup.sh
./2cleanup.sh
```

It deletes the `lab-opn-branch` resource group in the background.

## Challenges

**1. Fail a firewall.** Stop `branch1-nvalb1` (`az vm stop -g lab-opn-branch -n branch1-nvalb1`) and rerun the `curl` loop.

<details><summary>What to observe</summary>

After the probe marks it down (a few probe intervals), every new connection uses `branch1-nvalb2`'s public IP. Start the VM again and watch both IPs return.

</details>

**2. Make the probe meaningful.** TCP 443 only proves the web UI answers. What would you probe to prove the firewall can forward traffic?

<details><summary>Hint</summary>

Read the probe guidance in [Deploy highly available NVAs](https://learn.microsoft.com/azure/architecture/networking/guide/network-virtual-appliance-high-availability), then consider an OPNsense service that only answers when routing is healthy.

</details>

**3. Explain the exception route.** Why does `rt-branch1-to-nva` have a route for your public IP with next hop `Internet`? Delete it and try to reach `branch-vm1` from your machine.

**4. Add east-west traffic.** Add a second subnet with its own VM and a UDR to the frontend. Why does traffic between the two subnets stay symmetric, even with two firewalls?

<details><summary>Hint</summary>

The load balancer hashes on the flow's 5-tuple, and both directions of the flow use the same frontend.

</details>

## Taking it to production

- Use availability zones or an availability set for the firewalls, and keep their configurations in sync (OPNsense HA sync, or the opnazure *Active-Active* scenario).
- Add a public load balancer for inbound traffic, and plan source NAT so return traffic stays symmetric.
- Use a health probe that reflects forwarding health, not only management.
- Manage the firewalls over a private path instead of public IPs.

## References

**Azure**

- [Deploy highly available NVAs](https://learn.microsoft.com/azure/architecture/networking/guide/network-virtual-appliance-high-availability)
- [HA ports overview](https://learn.microsoft.com/azure/load-balancer/load-balancer-ha-ports-overview)
- [Load Balancer health probes](https://learn.microsoft.com/azure/load-balancer/load-balancer-custom-probe-overview)
- [Virtual network traffic routing (UDRs)](https://learn.microsoft.com/azure/virtual-network/virtual-networks-udr-overview)
- [Network security groups](https://learn.microsoft.com/azure/virtual-network/network-security-groups-overview)
- [Diagnose a VM routing problem](https://learn.microsoft.com/azure/virtual-network/diagnose-network-routing-problem)
- [Serial console for Linux](https://learn.microsoft.com/troubleshoot/azure/virtual-machines/linux/serial-console-linux)

**OPNsense**

- [Firewall rules](https://docs.opnsense.org/manual/firewall.html)
- [Routes](https://docs.opnsense.org/manual/routes.html)
- [opnazure: OPNsense on Azure templates](https://github.com/dmauser/opnazure)
