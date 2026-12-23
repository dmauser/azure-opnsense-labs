# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repo is

Hands-on Azure + OPNsense networking labs. The goal is **learn by doing**. Each top-level folder (`opnsense-101/`, `hs-vpn-aa/`, `wireguard/`, `branch/`) is a self-contained lab: numbered bash scripts that call the Azure CLI, a README that walks the learner through it, and diagrams and screenshots in `media/`. There's no build system, no package manager and no test suite. "Running" a lab means deploying real, billable Azure resources.

## Rules for every lab

**Mandate:** every lab is learn by doing and easy to follow: an environment check before Step 1, one idea per step with a checkpoint and its exact expected output, Bash and PowerShell, a draw.io diagram with an "Open in draw.io" link under it, break-it challenges, and an end-to-end test. [opnsense-101/](opnsense-101/) is the reference lab, and [CONTRIBUTING.md](CONTRIBUTING.md#the-mandate-learn-by-doing-easy-to-follow) has the full list. Use the project skills in `.claude/skills/`: `new-lab` to scaffold, `review-lab` to check a lab against the standard, `test-lab` to deploy and replay the checkpoints, `lab-diagram` for diagrams, `lab-screenshots` for screenshots.

When you create or update a lab, follow [CONTRIBUTING.md](CONTRIBUTING.md) and start from [docs/lab-template.md](docs/lab-template.md):

- **README sections, in this order:** objectives, why it matters, architecture, key concepts, prerequisites, cost, steps (each ending with a ✅ checkpoint and its expected output), validation, troubleshooting, cleanup, challenges, references.
- **References:** public docs only (Microsoft Learn, docs.opnsense.org, RFCs, vendor docs). Check that each link resolves. Check Azure facts (SKUs, retirements, limits) against Microsoft Learn.
- **Security:**
  - Keep secrets and real IPs out of the repo.
  - NSG rules for HTTPS or SSH allow only the deployer IP (`mypip`). Fail if it can't be detected; never fall back to `*`.
  - Always pass the learner's password as `OpnSensePassword` to the OPNsense template.
  - Every lab needs a cleanup script.
- **Screenshots (opnsense-101 only, for now):** use the `lab-screenshots` skill. Every image must be in focus: captured at 2x device scale, lossless PNG, and framed tightly on what the step is about; never JPEG, upscaled or color-reduced. The Chrome extension's screenshots are 1x JPEGs, so don't publish them. See [CONTRIBUTING.md](CONTRIBUTING.md#screenshot-quality-opnsense-101).
- **Catalog:** add or update the lab in the root `README.md` catalog table.
- **Don't rename lab folders or scripts.** READMEs and external blog posts download scripts by raw GitHub URL, for example `wireguard/script/wfconfig.sh`.

## Checking changes

Nothing runs offline beyond syntax and lint checks. CI (`.github/workflows/lint.yml`) runs the same checks on every push and PR: `bash -n`, ShellCheck at error severity, a PowerShell parse of `*.ps1`, the secrets grep, and LF endings for `*.sh`.

```bash
bash -n path/to/script.sh                    # syntax check one script
for f in */*.sh */script/*.sh; do bash -n "$f" || echo "FAIL $f"; done
shellcheck */*.sh                            # not installed locally; use it if available
git grep -nE "abc123|<prv>|\\\$2[aby]\\\$"   # leaked shared keys, private keys or password hashes
```

`.azcli` files (for example `branch/deploy.azcli`, `hs-vpn-aa/validation.azcli`) are run section by section, not end to end, so `bash -n` doesn't fully apply to them. End-to-end verification needs an Azure subscription: run the numbered scripts in order and the lab's `validation.azcli` or checkpoint commands.

Shell scripts must keep LF line endings (`.gitattributes` enforces `*.sh eol=lf`). Markdown and XML files are stored with CRLF in the working tree; preserve the existing line endings when you edit them with scripts.

## Architecture: what spans multiple files

**External templates the labs depend on** (other repos, fetched by raw URL at deploy time):

- `dmauser/opnazure` (`ARM/main.json`) deploys OPNsense. It currently installs OPNsense 26.7 on FreeBSD 15.1 (publisher `freebsd`) and accepts the Marketplace terms itself (`AcceptFreeBSDTerms`, which needs subscription-scope rights). Labs call it with `scenarioOption=TwoNics`, `existingvirtualNetwork=existing` and `OpnSensePassword`. Its naming is a contract the labs rely on: `<vm>-PublicIP`, `<vm>-Trusted-NIC`, `<vm>-Untrusted-NIC`, and a nested deployment `<vm>-TwoNics`. If opnazure changes a name, `az network nic`/`public-ip show` calls in the lab scripts break. Its other resources (load balancers, Windows VM, GLB test app) are named `<vm>-...` too, but the labs don't use them. Every resource it creates is tagged `deployedBy: opnazure` and `scenario: TwoNics` (dmauser/opnazure#117), so `az resource list -g <rg> --tag deployedBy=opnazure` lists the template's part of a lab. Two more behaviors matter:
  - Its terms deployments run at subscription scope and are named `freebsd-terms-read-`/`freebsd-terms-accept-<uniqueString(resourceGroup().id, virtualMachineName)>`, so several OPNsense deployments can run in parallel in one resource group (dmauser/opnazure#103). Older templates named them per resource group only, and the second deployment failed with `DeploymentActive`. `branch/deploy.azcli` and gateway-lb still pass `AcceptFreeBSDTerms=false` to the second NVA: that's harmless, so the code doesn't need to change.
  - `OpnConfigURI` (optional) is a base URI ending in `/` that the bootstrap fetches the config XMLs from (`config.xml`, `config-active-active-*.xml`, the GLB ones) instead of `OpnScriptURI`. A lab can ship its own config that way, but only one with no secrets in it: the URI is public.
  - Its TwoNics config only allows and NATs internet traffic from the trusted subnet (`LAN net`). A test VM in another subnet that routes through OPNsense has no internet until the learner adds a static route, a LAN rule and outbound NAT for that subnet, so nothing at deploy time (such as the net-tools extension) can download through it.
  - The Azure VM agent (`waagent`) keeps running after OPNsense boots and reports *Ready* (dmauser/opnazure#104). Before that fix the VMs showed "VM Agent is unresponsive" and extensions hung.
  - `EnableRunCommand` (default `true`) turns on FreeBSD's Linux binary compatibility, so `az vm run-command invoke --command-id RunShellScript` runs as root on the firewall. Anyone with run-command rights on the VM gets that access. With `false`, run-command fails with `Exec format error` and the VM stays healthy. Use run-command for read-only checks in checkpoints (`opnsense-version`, `netstat -rn`, `pfctl -sr`). Configuration stays in the web UI or serial console, which is what the labs teach. The Custom Script extension can't be re-run after the reboot (OPNsense's Python 3.13 breaks it).
- `dmauser/azure-hub-spoke-base-lab` (`azuredeployv6.json` plus its remote `parameters.json`) deploys the hub and spokes for `hs-vpn-aa`. It creates the deployment `Hub1-<location>` (which later scripts poll), the NSG `<location>-default-nsg` (which `2branch-deploy.sh` reuses), and an active/active gateway with APIPA BGP addresses 169.254.21.1 and .2. It defaults to `VpnGw1AZ` (Generation1). Non-AZ `VpnGw1`–`5` SKUs are rejected with `NonAzSkusNotAllowedForVPNGateway`. Its spoke-to-hub peerings always set `useRemoteGateways`, so it can't deploy without the gateway.
- `dmauser/azure-vm-net-tools` (troubleshooting tools through a custom script extension) is no longer used: a test VM behind OPNsense can't download it at deploy time. Checkpoints use tools built into Ubuntu (`ping`, `tracepath`, `curl`).

**Script conventions:** resource group, branch name and CIDRs are variables at the top of each script, and later scripts in a lab repeat them. Keep them in sync across the numbered scripts. Scripts use `set -euo pipefail`, check that `az` exists, prompt for location, username and password, poll with timeouts, and print the elapsed time. Wait for a VM (`az vm wait --created`) before adding an extension to it. Azure CLI calls that take resource IDs (`--ids`) break under Git Bash on Windows unless `MSYS_NO_PATHCONV=1` is set; Bash learners use Linux, macOS, WSL or Cloud Shell. Windows learners use the `.ps1` twins (so far only in opnsense-101), which must match the `.sh` scripts resource for resource. They must work in Windows PowerShell 5.1, which strips embedded double quotes and drops empty-string arguments passed to native commands, and aliases `curl` to `Invoke-WebRequest`.

**hs-vpn-aa secret flow:**

1. `3configureazpn.sh` generates a random IPsec shared key, or takes `VPN_PSK`, and sets it on the Azure connection `azure-to-<branch>-conn`.
2. `4generate-configxml.sh` reads the key back with `az network vpn-connection shared-key show`. It hashes the root password (Python `bcrypt`, then `htpasswd`, then `openssl passwd -6`) and fills `config-vpn-template.xml`.
3. That produces the git-ignored `config-OPNsense.xml`, which the learner imports in the OPNsense web UI.

The template's placeholders are `a.a.a.a` and `b.b.b.b` (gateway instance IPs), `c.c.c.c` (OPNsense public IP), `d.d.d.d` (OPNsense WAN private IP, the VTIs' local address), `__VPN_PSK__` and `__ROOT_PASSWORD_HASH__`. The template has no certificates on purpose: OPNsense creates its own. It uses only the MVC models that OPNsense 26.x reads: IPsec in `Swanctl` (connections, children, VTIs) with keys in `IPsec/preSharedKeys`, and firewall rules and outbound NAT in `Firewall/Filter`. OPNsense 26.x silently ignores legacy `<ipsec><phase1>` entries and legacy `<filter>` rules (their pages are gone), so never add those. BGP in that config needs the `os-frr` plugin, which the opnazure bootstrap installs (`configureopnsense.sh`).

**Addressing reused across labs:** every lab's OPNsense VNet is `192.168.100.0/24`, so labs must not share a resource group or be peered together. Azure-side BGP is ASN 65515; the `hs-vpn-aa` branch is ASN 65100 with loopback peer 169.254.0.1 and VTIs 169.254.21.0/31 and 169.254.21.2/31 (OPNsense side .21.0 and .21.3).
