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
| [**Active/Active VPN Gateway with BGP**](hs-vpn-aa/) | Hub and spoke in Azure, connected to an OPNsense branch over two IPsec tunnels | Active/active gateways, route-based (VTI) IPsec, BGP over APIPA, route propagation | 300 | ~90 min | ~$0.65/h |
| [**WireGuard remote access**](wireguard/) | OPNsense in Azure as a WireGuard server, with Linux clients | WireGuard keys and peers, tunnel addressing, NVA routing with UDRs, firewall rules | 200 | ~60 min | ~$0.16/h |
| [**OPNsense pair behind an internal load balancer**](branch/) | Two OPNsense firewalls behind an Azure Standard Load Balancer with HA ports | NVA high availability, HA ports, health probes, symmetric routing | 300 | ~45 min | ~$0.26/h |

\* Approximate pay-as-you-go cost in West US 3, checked December 2026. Prices change: check the [Azure pricing calculator](https://azure.microsoft.com/pricing/calculator/).

### Suggested learning path

```mermaid
flowchart LR
    A["WireGuard remote access<br/><i>NVA basics, UDRs, firewall rules</i>"] --> B["OPNsense pair behind an ILB<br/><i>NVA high availability</i>"]
    A --> C["Active/Active VPN Gateway + BGP<br/><i>hybrid connectivity, dynamic routing</i>"]
```

New to network virtual appliances? Start with **WireGuard**: it teaches how traffic reaches a firewall VM in Azure. Then pick the topic you need next.

## Before you start

You need these for every lab:

| Requirement | Details |
|---|---|
| **Azure subscription** | Contributor on the subscription. The OPNsense template accepts the FreeBSD Marketplace image terms at subscription scope. |
| **Bash shell** | [Azure Cloud Shell](https://learn.microsoft.com/azure/cloud-shell/overview) (nothing to install), Linux, macOS or WSL |
| **Azure CLI** | [Install](https://learn.microsoft.com/cli/azure/install-azure-cli), then `az login` and `az account set --subscription "<name-or-id>"` |
| **Your public IP** | Scripts allow the OPNsense web UI only from the IP that runs them. In Cloud Shell, set `mypip` in the script to the IP you browse from. |
| **Basic knowledge** | IP addressing and subnets, what a VNet is. Each lab explains the rest. |

```bash
git clone https://github.com/dmauser/azure-opnsense-labs.git
cd azure-opnsense-labs/<lab-folder>
chmod +x *.sh
```

## How the labs are built

- **OPNsense in Azure** comes from [dmauser/opnazure](https://github.com/dmauser/opnazure). It starts a FreeBSD 15.1 Marketplace image and converts it to OPNsense 26.7, preconfigured for Azure (two NICs, gateways, Azure agent).
- **The Azure hub and spoke** comes from [dmauser/azure-hub-spoke-base-lab](https://github.com/dmauser/azure-hub-spoke-base-lab).
- **Test VMs** get troubleshooting tools (traceroute, iperf3, hping3 and others) from [dmauser/azure-vm-net-tools](https://github.com/dmauser/azure-vm-net-tools).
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
