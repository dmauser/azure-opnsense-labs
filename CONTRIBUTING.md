# Contributing

These labs exist so people **learn by doing**: they deploy something real, configure it themselves, see it work, and understand why. Every lab, new or updated, must follow the rules below.

## Required lab structure

Each lab lives in its own folder and has a `README.md` built from [docs/lab-template.md](docs/lab-template.md), with these sections in this order:

1. **Title and badges**: level, time, approximate hourly cost.
2. **What you'll learn**: three to six objectives the learner can check.
3. **Why this matters**: the real-world problem and the trade-offs.
4. **Architecture**: diagram plus a table of address spaces, ASNs and key IPs.
5. **Key concepts**: short explanations, each linked to a reference.
6. **Prerequisites**: link the shared ones in the root README.
7. **Estimated cost**: billable resources, totals, date checked.
8. **Steps**: each step says what to do, what happens, and ends with a **✅ Checkpoint** (command plus expected result).
9. **Validate the lab**: end-to-end tests from both sides.
10. **Troubleshooting**: symptom → cause → confirm → fix.
11. **Clean up**: a cleanup script that deletes everything the lab created.
12. **Challenges**: exercises that change or break something on purpose, with hints.
13. **References**: public documentation only, every link checked.

Add the lab to the catalog table in the root [README.md](README.md).

## Lab folder layout

```text
<lab-name>/
├── README.md              # built from docs/lab-template.md
├── 1<step>-deploy.sh      # numbered scripts, run in order (for example 1hub-deploy.sh)
├── 2<step>-deploy.sh
├── …
├── Ncleanup.sh            # last number: deletes every resource group the lab created
├── <config>-template.*    # configs with placeholders, never real values
├── diagram.excalidraw     # diagram source
└── media/                 # exported diagram and screenshots
```

Use lowercase, hyphenated folder names. Don't rename existing folders: blog posts and the README one-liners link to their raw URLs.

## Script rules

- Start with `#!/usr/bin/env bash` and `set -euo pipefail`.
- Check that `az` is installed. Prompt for anything personal (location, username, password); never hard-code it.
- Quote every variable. Polling loops need a timeout and must handle `Failed` and `Canceled`.
- Print a deployment summary at the start and the elapsed time at the end.
- Save scripts with LF line endings (`.gitattributes` enforces it). Run [ShellCheck](https://www.shellcheck.net/) before you commit.

## Security rules

- **No secrets in the repo:** no passwords, shared keys, private keys, certificates or API keys, not even lab ones. Templates use placeholders (`__VPN_PSK__`, `__ROOT_PASSWORD_HASH__`) that a script fills in at run time.
- **Generated files stay out of git:** anything a script produces with real IPs or secrets goes in `.gitignore`.
- **Management access is restricted:** NSG rules for HTTPS or SSH allow only the deployer's public IP. If the IP can't be detected, the script stops; it never falls back to `*`.
- **No default passwords:** pass the learner's password to `OpnSensePassword` when you deploy [opnazure](https://github.com/dmauser/opnazure).
- **Cost safety:** every lab documents its cost and ships a cleanup script.

## Before you open a pull request

- [ ] The README follows the template, and every step has a checkpoint.
- [ ] You ran the lab end to end and the checkpoints match what you saw.
- [ ] Every reference link resolves.
- [ ] ShellCheck passes, and `git grep` finds no secrets.
- [ ] The cleanup script removes everything.
- [ ] The lab is listed in the root README.
