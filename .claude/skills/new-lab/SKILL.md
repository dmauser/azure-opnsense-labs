---
name: new-lab
description: Scaffold a new hands-on lab in this repo (folder, numbered Bash and PowerShell scripts, README from the template, diagram, catalog entry). Use when the user asks to create, add or start a new lab.
---

# New lab

Build a lab the learner can follow without help: every step does one thing, explains why, and ends with a checkpoint they can run. [opnsense-101/](../../../opnsense-101/) is the reference: copy its patterns, not just the template.

## 1. Agree on the design first

Before writing files, confirm with the user:

- the folder name (lowercase, hyphenated; it can never be renamed later, because raw URLs point at it);
- the level (100/200/300), the objectives (three to six), and what the learner configures by hand versus what the script deploys;
- the resource group (`lab-<short>`), the name prefix, and the CIDRs. Every lab's OPNsense VNet is `192.168.100.0/24`, so labs never share a resource group.

## 2. Create the files

```text
<lab>/
├── README.md         # from docs/lab-template.md, sections in order
├── 1deploy.sh        # Bash
├── 1deploy.ps1       # PowerShell twin: same names, same resources, same output
├── 2cleanup.sh
├── 2cleanup.ps1
├── diagram.drawio    # source, built with the lab-diagram skill; README links it with "Open in draw.io"
└── media/diagram.png # exported at 2x
```

**Bash scripts:** `#!/usr/bin/env bash`, `set -euo pipefail`, check `az`, prompt for location, username and password, variables at the top, quote everything, poll with a deadline that also stops on `Failed`/`Canceled`, print a summary at the start and the elapsed time at the end. LF line endings.

**PowerShell scripts:** must run in Windows PowerShell 5.1 and PowerShell 7. Use `param()` with a `[securestring]` password, `$ErrorActionPreference = 'Stop'`, and a wrapper that throws when `$LASTEXITCODE -ne 0` (native commands don't stop on errors). Known traps:

- 5.1 strips embedded double quotes from native arguments: pass JSON (such as an array parameter) in a temp parameters file, and delete it in `finally`.
- 5.1 drops empty-string arguments (`--nsg ""`): create the resource explicitly instead (for example the NIC, then `az vm create --nics`).
- `curl` is an alias for `Invoke-WebRequest` in 5.1: call `curl.exe`.

**Deployer IP:** detect it with `curl -4 -s --max-time 10 ifconfig.io`, validate it as IPv4, and stop if it fails. Never fall back to `*`.

**OPNsense:** deploy [opnazure](https://github.com/dmauser/opnazure) `ARM/main.json` with `scenarioOption=TwoNics`, `existingvirtualNetwork=existing` and `OpnSensePassword`. Read the CLAUDE.md notes on its naming contract and on what its TwoNics config does and doesn't allow.

## 3. Write the README for learning by doing

Follow [CONTRIBUTING.md](../../../CONTRIBUTING.md). In particular:

- **Prerequisites:** a requirements table (subscription rights, vCPU quota, shell, Azure CLI, curl/git), "get the files" for both shells, `az login`, and an **environment check** block for each shell with the expected result as a comment.
- **Steps:** UI path in bold (`**Firewall › Rules**`), a field/value table for anything typed into a form, a **Why:** line, then **✅ Checkpoint** with a command and the exact expected output in a `text` block.
- **Commands:** make each one work in both shells. Pass commands to `vmrun`/`opnrun` in single quotes with no inner double quotes. Where a step needs shell variables, give a `Bash:` block and a `PowerShell:` block.
- **Break-it challenges:** two to four, with the answer in `<details>`.

## 4. Register the lab

- Add a row to the catalog table in the root `README.md`, and to the learning-path diagram if it's part of the path.
- Add the folder to the list in `CLAUDE.md` if it introduces a new pattern.

## 5. Finish

Run the **review-lab** skill, then the **test-lab** skill. A lab isn't done until it was deployed end to end and every checkpoint matched.
