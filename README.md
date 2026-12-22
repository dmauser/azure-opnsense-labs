# Azure + OPNsense Networking Labs

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![OPNsense](https://img.shields.io/badge/OPNsense-26.7-E44A20?logo=opnsense&logoColor=white)](https://docs.opnsense.org/releases.html)
[![FreeBSD](https://img.shields.io/badge/FreeBSD-15.1-AB2B28?logo=freebsd&logoColor=white)](https://www.freebsd.org/releases/)
[![Azure CLI](https://img.shields.io/badge/Azure%20CLI-bash-0078D4?logo=microsoftazure&logoColor=white)](https://learn.microsoft.com/cli/azure/install-azure-cli)

Hands-on labs that teach Azure networking by building it: VPN gateways, BGP, user-defined routes, network virtual appliances and remote-access VPNs, with [OPNsense](https://opnsense.org/) as the firewall. Each lab deploys a working environment in your own subscription in minutes, walks you through the configuration, and checks your progress at every step.

> **Learn by doing.** Every lab follows the same path: deploy → configure → verify with a checkpoint → break it on purpose → clean up. You finish with a working environment and an understanding of why it works.

## Why these labs

Most enterprise networks in Azure are hybrid: a hub VNet connected to branches and data centers over IPsec, with routes exchanged by BGP and traffic steered through firewalls. Those pieces are easy to read about and hard to picture until you watch routes appear, tunnels come up and packets flow. These labs give you a real, disposable environment to do exactly that, using an open-source firewall you can inspect from the inside.

## Lab catalog

| Lab | What you build | You'll learn | Level | Time | Cost* |
|---|---|---|:---:|:---:|:---:|
| [**OPNsense 101: your first firewall in Azure**](opnsense-101/) | One OPNsense firewall and a private Ubuntu VM that reaches the internet and serves a web page only through it | UDRs and effective routes, firewall rules and aliases, block vs. reject, source and destination NAT, NSGs around an NVA | 100 | ~60 min | ~$0.09/h |
| [**Active/Active VPN Gateway with BGP**](hs-vpn-aa/) | Hub and spoke in Azure, connected to an OPNsense branch over two IPsec tunnels | Active/active gateways, route-based (VTI) IPsec, BGP over APIPA, route propagation | 300 | ~90 min | ~$0.64/h |
| [**WireGuard remote access**](wireguard/) | OPNsense in Azure as a WireGuard server, with Linux clients | WireGuard keys and peers, tunnel addressing, NVA routing with UDRs, firewall rules | 200 | ~60 min | ~$0.21/h |
| [**OPNsense pair behind an internal load balancer**](branch/) | Two OPNsense firewalls behind an Azure Standard Load Balancer with HA ports | NVA high availability, HA ports, health probes, symmetric routing | 300 | ~45 min | ~$0.25/h |
| [**Gateway Load Balancer with an OPNsense HA pair**](https://github.com/dmauser/azure-gateway-lb)† | A public app whose traffic is chained through two active-active OPNsense firewalls by a Gateway Load Balancer | GLB chaining, VXLAN tunnels, transparent NVA insertion, HA config sync, IDS/IPS | 300 | ~90 min | ~$0.19/h‡ |

\* Approximate pay-as-you-go cost in West US 3, checked December 2026. Prices change: check the [Azure pricing calculator](https://azure.microsoft.com/pricing/calculator/).
† Lives in its own repository. It was updated to these conventions in [dmauser/azure-gateway-lb#9](https://github.com/dmauser/azure-gateway-lb/pull/9).
‡ West US 2, the lab's default region.

### Roadmap

The labs listed in [OPNsense in other labs](#opnsense-in-other-labs) are being brought to OPNsense 26.7 and the conventions in [CONTRIBUTING.md](CONTRIBUTING.md), one at a time. Each lab is deployed end to end and reviewed, then it joins the catalog above and the learning path, and its row in the other-labs list records the major changes.

Done so far: **Gateway Load Balancer with an OPNsense HA pair** (December 2026), now in the catalog.

| Next up | Repo | What it adds to the path | Status |
|---|---|---|---|
| [Virtual WAN labs](https://github.com/dmauser/azure-virtualwan) (13) | azure-virtualwan | NVAs in Virtual WAN: spokes, routing intent, BGP peering, VPN over ExpressRoute | ⏳ Waiting on an opnazure update |
| Hub and spoke, ExpressRoute, Route Server and DNS labs | several | Hybrid routing with Route Server and ExpressRoute | ⏳ Planned |

### Suggested learning path

```mermaid
flowchart LR
    Z["OPNsense 101<br/><i>routes, rules, NAT, NSGs</i>"] --> A
    A["WireGuard remote access<br/><i>NVA basics, UDRs, firewall rules</i>"] --> B["OPNsense pair behind an ILB<br/><i>NVA high availability</i>"]
    A --> C["Active/Active VPN Gateway + BGP<br/><i>hybrid connectivity, dynamic routing</i>"]
    B --> D["Gateway Load Balancer + OPNsense HA pair<br/><i>transparent NVA insertion, VXLAN</i>"]
```

New to firewalls in Azure? Start with **OPNsense 101**: one firewall, one VM, and the routes, rules and NAT that every other lab builds on. Then **WireGuard** adds a VPN on top. Then pick the topic you need next. The **Gateway Load Balancer** lab builds on the internal load balancer one: the same idea of an HA firewall pair, inserted into an app's traffic without route tables.

## OPNsense in other labs

OPNsense also appears in labs that live in topic repositories: Virtual WAN, hub and spoke, ExpressRoute, Route Server, DNS and Gateway Load Balancer. They stay in those repositories, because blog posts and READMEs download their scripts by URL, and they're listed here so you can find them all from one place.

These labs were written before OPNsense 26.7 on FreeBSD 15.1 and the conventions in [CONTRIBUTING.md](CONTRIBUTING.md). Each one is marked ⚠️ until it has been deployed end to end against the current versions, then ✅ with its major changes. The **Known issues** column lists what a code scan found; an empty cell only means the scan found nothing specific.

Issues that affect almost all of them:

- They use hard-coded shared keys and passwords instead of prompting for them.
- Except for the Gateway Load Balancer lab, they don't pass `OpnSensePassword`, so OPNsense keeps the template's default password. Change it on first sign-in.

> These labs are being updated one at a time. See the [roadmap](#roadmap) for the order.

**Status:** ✅ verified with OPNsense 26.7 · ⚠️ not verified yet · 🗄️ archived

### Virtual WAN ([dmauser/azure-virtualwan](https://github.com/dmauser/azure-virtualwan))

| Lab | Status | Known issues |
|---|:---:|---|
| [Any-to-any](https://github.com/dmauser/azure-virtualwan/tree/main/any-to-any) | ⚠️ | Ships its own OPNsense bootstrap script |
| [Forced tunneling over ExpressRoute](https://github.com/dmauser/azure-virtualwan/tree/main/ft-wan) | ⚠️ | |
| [Route traffic through an NVA spoke](https://github.com/dmauser/azure-virtualwan/tree/main/inter-region-nva) | ⚠️ | Ships its own OPNsense bootstrap script |
| [Route through an NVA spoke (static routes)](https://github.com/dmauser/azure-virtualwan/tree/main/inter-region-nva-srp) | ⚠️ | |
| [Route through an NVA spoke with BGP peering](https://github.com/dmauser/azure-virtualwan/tree/main/inter-region-nvabgp) | ⚠️ | |
| [Inter-region transit with BGP](https://github.com/dmauser/azure-virtualwan/tree/main/inter-region-transitbgp) | ⚠️ | *Base hub*; no README |
| [IPsec VPN with NAT over ExpressRoute](https://github.com/dmauser/azure-virtualwan/tree/main/natvpn-over-er) | ⚠️ | Its own bootstrap script pins OPNsense 22.7 |
| [Secured hubs: multi-hub](https://github.com/dmauser/azure-virtualwan/tree/main/svh-multi-hub) | ⚠️ | No README |
| [Secured hubs: routing intent with BGP](https://github.com/dmauser/azure-virtualwan/tree/main/svh-ri-bgp) | ⚠️ | No README |
| [Secured hubs: routing intent, inter-region](https://github.com/dmauser/azure-virtualwan/tree/main/svh-ri-inter-region) | ⚠️ | |
| [Unified lab builder](https://github.com/dmauser/azure-virtualwan/tree/main/unified-lab) | ⚠️ | |
| [IPsec VPN over ExpressRoute](https://github.com/dmauser/azure-virtualwan/tree/main/vpn-over-er) | ⚠️ | Ships its own OPNsense bootstrap script |
| [VRF scenarios](https://github.com/dmauser/azure-virtualwan/tree/main/vrf-vwan) | ⚠️ | |

### Hub and spoke ([dmauser/azure-hub-spoke](https://github.com/dmauser/azure-hub-spoke))

| Lab | Status | Known issues |
|---|:---:|---|
| [Hub with a DMZ firewall](https://github.com/dmauser/azure-hub-spoke/tree/main/hub-dmz-fw) | ⚠️ | *Base hub*; no README |
| [Second tunnel through OPNsense WAN2](https://github.com/dmauser/azure-hub-spoke/tree/main/hub-ervpn-transit-opn) | ⚠️ | *Base hub* |
| [Hub and spoke with on-premises over ExpressRoute](https://github.com/dmauser/azure-hub-spoke/tree/main/hubspk-onprem-er-azure) | ⚠️ | *Base hub* |
| [Multi-region ExpressRoute with Route Server](https://github.com/dmauser/azure-hub-spoke/tree/main/multi-region-er-ars) | ⚠️ | *Base hub*; also sets `VpnGw1` directly |
| [SD-WAN inspection with Route Server and UDRs](https://github.com/dmauser/azure-hub-spoke/tree/main/sd-wan-inspection) | ⚠️ | *Base hub* |
| [Vendor VNet with Route Server](https://github.com/dmauser/azure-hub-spoke/tree/main/vendor-vnet-ars) | ⚠️ | *Base hub* |
| [VNet with Route Server, ExpressRoute and OPNsense](https://github.com/dmauser/azure-hub-spoke/tree/main/vnet-ars-er-opn) | ⚠️ | *Base hub*; no README |
| [IPsec over ExpressRoute and Route Server route preference](https://github.com/dmauser/azure-hub-spoke/tree/main/vpner-hub-spoke) | ⚠️ | *Base hub*; ships its own bootstrap scripts |

### ExpressRoute ([dmauser/azure-expressroute](https://github.com/dmauser/azure-expressroute))

| Lab | Status | Known issues |
|---|:---:|---|
| [BGP over BGP across ExpressRoute](https://github.com/dmauser/azure-expressroute/tree/main/er-bgp-over-bgp) | ⚠️ | *Base hub*; no README |
| [Transit between ExpressRoute circuits](https://github.com/dmauser/azure-expressroute/tree/main/er-to-er-transit) | ⚠️ | *Base hub*; one script calls an opnazure template that no longer exists |
| [IPsec over ExpressRoute](https://github.com/dmauser/azure-expressroute/tree/main/ipsec-over-er) | ⚠️ | *Base hub*; no README |

### Route Server, DNS and Gateway Load Balancer

| Lab | Repo | Status | Known issues |
|---|---|:---:|---|
| [SD-WAN with Azure Route Server](https://github.com/dmauser/azure-routeserver/tree/main/ars-sdwan-er) | azure-routeserver | ⚠️ | *Base hub* |
| [DNS Private Resolver behind firewalls](https://github.com/dmauser/azure-dns-private-resolver/tree/main/adr-fw-lab) | azure-dns-private-resolver | ⚠️ | No README |
| [DNS Private Resolver with VNet UDRs](https://github.com/dmauser/azure-dns-private-resolver/tree/main/adr-vnet-udr-scenario) | azure-dns-private-resolver | ⚠️ | No README |
| [Gateway Load Balancer with an OPNsense HA pair](https://github.com/dmauser/azure-gateway-lb) | azure-gateway-lb | ✅ | **In the catalog.** Deployed end to end in December 2026 ([#9](https://github.com/dmauser/azure-gateway-lb/pull/9)). Major changes: turns off opnazure's GLB test app, which had opened the firewalls; always sets the OPNsense password; management only from your IP; `cleanup.sh`; README in the lab template. The web UI steps (Steps 3–4) weren't re-run |

### Older labs ([dmauser/Lab](https://github.com/dmauser/Lab))

| Lab | Status | Known issues |
|---|:---:|---|
| [Forced tunneling through active/active OPNsense with Route Server (ExpressRoute)](https://github.com/dmauser/Lab/tree/master/RS-AA-OPNsense-ForceTunnel-ER) | ⚠️ | Calls an opnazure template that no longer exists |
| [Forced tunneling through active/active OPNsense with Route Server (VPN)](https://github.com/dmauser/Lab/tree/master/RS-AA-OPNsense-ForceTunnel-VPN) | ⚠️ | |
| [Private Link Service for on-premises workloads behind a firewall](https://github.com/dmauser/Lab/tree/master/PLS-for-onprem-workloads-firewall) | ⚠️ | Calls an opnazure template that no longer exists |
| [Migrating a spoke VNet to a Virtual WAN hub](https://github.com/dmauser/Lab/tree/master/vWAN-spoke-vnet-sample-migration-script) | ⚠️ | Sets `VpnGw1` directly |

To bring one of these labs up to date, apply the same rules as the labs in this repository: deploy OPNsense from opnazure's `ARM/main.json` (`scenarioOption` `TwoNics` or `Active-Active`), drop the lab's own copy of the bootstrap script, pass `OpnSensePassword`, prompt for shared keys, and use `VpnGw1AZ` or higher. Then deploy it end to end and change its status here.

## Before you start

You need these for every lab:

| Requirement | Details |
|---|---|
| **Azure subscription** | Contributor on the subscription. The OPNsense template accepts the FreeBSD Marketplace image terms at subscription scope. |
| **A shell** | Bash: [Azure Cloud Shell](https://learn.microsoft.com/azure/cloud-shell/overview) (nothing to install), Linux, macOS or WSL. PowerShell (Windows PowerShell 5.1 or PowerShell 7) works for labs that ship `.ps1` scripts, starting with [OPNsense 101](opnsense-101/). |
| **Azure CLI** | [Install](https://learn.microsoft.com/cli/azure/install-azure-cli), then `az login` and `az account set --subscription "<name-or-id>"` |
| **Your public IP** | Scripts allow the OPNsense web UI only from the IP that runs them. In Cloud Shell, set `mypip` in the script to the IP you browse from. |
| **Basic knowledge** | IP addressing and subnets, what a VNet is. Each lab explains the rest. |

```bash
git clone https://github.com/dmauser/azure-opnsense-labs.git
cd azure-opnsense-labs/<lab-folder>
chmod +x *.sh
```

Each lab's Prerequisites section ends with an environment check: run it before Step 1.

## How the labs are built

- **OPNsense in Azure** comes from [dmauser/opnazure](https://github.com/dmauser/opnazure). It starts a FreeBSD 15.1 Marketplace image and converts it to OPNsense 26.7, preconfigured for Azure (two NICs, gateways, Azure agent).
- **The Azure hub and spoke** comes from [dmauser/azure-hub-spoke-base-lab](https://github.com/dmauser/azure-hub-spoke-base-lab).
- **Test VMs** are plain Ubuntu. The labs don't install extra tools on them, because a VM behind OPNsense has no internet until you configure the firewall. Built-in tools such as `ping`, `tracepath` and `curl` cover the checkpoints.
- **Scripts** are plain Azure CLI in bash, numbered in the order you run them, so you can read every command before you run it.

## Cost and safety

- Labs create **billable resources**. Each lab lists its hourly cost and ships a cleanup script. Run it as soon as you're done: VPN gateways and Bastion bill every hour, even when idle.
- No lab stores secrets in the repo. Scripts ask for passwords at run time, generate shared keys, and keep generated configs out of git.
- These are **learning environments**, not production designs. Each lab's README calls out what you'd change for production.

## Repository layout

```text
azure-opnsense-labs/
├── README.md               # you are here: catalog and shared prerequisites
├── CONTRIBUTING.md         # required lab structure, script and security rules
├── docs/
│   └── lab-template.md     # starting point for every lab README
├── opnsense-101/           # entry-level lab: routes, rules and NAT
├── hs-vpn-aa/              # Active/Active VPN Gateway + BGP lab
├── wireguard/              # WireGuard remote-access lab
└── branch/                 # OPNsense pair behind an internal load balancer
```

## Contributing

New labs and fixes are welcome. Every lab follows the structure in [CONTRIBUTING.md](CONTRIBUTING.md), built from [docs/lab-template.md](docs/lab-template.md).

## Further reading

- [Hub-spoke network topology in Azure](https://learn.microsoft.com/azure/architecture/networking/architecture/hub-spoke) (Azure Architecture Center)
- [Deploy highly available NVAs](https://learn.microsoft.com/azure/architecture/networking/guide/network-virtual-appliance-high-availability) (Azure Architecture Center)
- [What is VPN Gateway?](https://learn.microsoft.com/azure/vpn-gateway/vpn-gateway-about-vpngateways) (Microsoft Learn)
- [OPNsense documentation](https://docs.opnsense.org/)

## License

[MIT](LICENSE)
