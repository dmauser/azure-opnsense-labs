# Contributing

These labs exist so people **learn by doing**: they deploy something real, configure it themselves, see it work, and understand why. Every lab, new or updated, must follow the rules below.

## The mandate: learn by doing, easy to follow

Every lab must let someone who has never seen it get from an empty subscription to a working result, and understand each piece, without outside help. In practice:

1. **Ready before Step 1.** Prerequisites list the subscription rights, quota, shell and tools, and end with an **environment check** the learner runs, with the expected result for each line.
2. **One idea per step.** Each step does one thing, says **why**, and ends with a **✅ Checkpoint**: a command and its exact expected output. The learner always knows whether they're on track.
3. **The learner does the learning part.** Scripts deploy the plumbing; the learner configures what the lab teaches (routes, rules, NAT, tunnels, BGP) by hand, and sees what breaks without it.
4. **Works in Bash and PowerShell.** Scripts come as `.sh` and `.ps1` twins that create the same resources. README commands run in both shells, or show a block for each.
5. **A clear picture.** A draw.io diagram with Azure and vendor icons, numbered traffic paths and a legend that maps them to the steps. Under it, an **Open in draw.io** link (`https://app.diagrams.net/#U` plus the URL-encoded raw GitHub URL of the `.drawio` file on `main`) and a link to the source file.
6. **Break it on purpose.** Two to four challenges, troubleshooting for what learners actually hit, and a cleanup script.
7. **Proven.** The lab was deployed end to end, and every checkpoint shows what the tester saw.

[opnsense-101](opnsense-101/) is the reference lab. The project skills in [.claude/skills/](.claude/skills/) apply this standard: `new-lab`, `review-lab`, `test-lab`, `lab-diagram` and `lab-screenshots`.

## Required lab structure

Each lab lives in its own folder and has a `README.md` built from [docs/lab-template.md](docs/lab-template.md), with these sections in this order:

1. **Title and badges**: level, time, approximate hourly cost.
2. **What you'll learn**: three to six objectives the learner can check.
3. **Why this matters**: the real-world problem and the trade-offs.
4. **Architecture**: draw.io diagram (PNG plus `.drawio` source) and a table of address spaces, ASNs and key IPs.
5. **Key concepts**: short explanations, each linked to a reference.
6. **Prerequisites**: requirements, getting the files in each shell, sign-in, and an environment check.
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
├── 1<step>-deploy.ps1     # PowerShell twin of each script
├── 2<step>-deploy.sh
├── …
├── Ncleanup.sh            # last number: deletes every resource group the lab created
├── Ncleanup.ps1
├── <config>-template.*    # configs with placeholders, never real values
├── diagram.drawio         # diagram source
└── media/                 # exported diagram and screenshots
```

Use lowercase, hyphenated folder names. Don't rename existing folders: blog posts and the README one-liners link to their raw URLs.

## Script rules

- Start with `#!/usr/bin/env bash` and `set -euo pipefail`.
- Check that `az` is installed. Prompt for anything personal (location, username, password); never hard-code it.
- Quote every variable. Polling loops need a timeout and must handle `Failed` and `Canceled`.
- Print a deployment summary at the start and the elapsed time at the end.
- Save scripts with LF line endings (`.gitattributes` enforces it). Run [ShellCheck](https://www.shellcheck.net/) before you commit.
- PowerShell twins run in Windows PowerShell 5.1 and PowerShell 7: `param()` with a SecureString password, `$ErrorActionPreference = 'Stop'`, and a `$LASTEXITCODE` check after every `az` call. Use `curl.exe`, not `curl`, and pass JSON through a parameters file.

## Security rules

- **No secrets in the repo:** no passwords, shared keys, private keys, certificates or API keys, not even lab ones. Templates use placeholders (`__VPN_PSK__`, `__ROOT_PASSWORD_HASH__`) that a script fills in at run time.
- **Generated files stay out of git:** anything a script produces with real IPs or secrets goes in `.gitignore`.
- **Management access is restricted:** NSG rules for HTTPS or SSH allow only the deployer's public IP. If the IP can't be detected, the script stops; it never falls back to `*`.
- **No default passwords:** pass the learner's password to `OpnSensePassword` when you deploy [opnazure](https://github.com/dmauser/opnazure).
- **Cost safety:** every lab documents its cost and ships a cleanup script.

## Screenshot quality (opnsense-101)

This rule is mandatory for [opnsense-101](opnsense-101/); the other labs don't have to meet it yet. The [lab-screenshots](.claude/skills/lab-screenshots/SKILL.md) skill has the capture and check tools.

- **Capture at 2x.** Use a browser device scale factor of 2 (or a 200% display scale), so a dialog 700 CSS pixels wide gives an image about 1,400 pixels wide.
- **Keep the original pixels.** Save PNG straight from the capture. No JPEG at any stage, no upscaling, no color reduction.
- **In focus:** every label is sharp at 100% and readable at the 900 pixels GitHub shows. Open every image at both sizes before you commit.
- **One subject, tightly framed:** crop to the dialog, panel or rows the step is about, at most 1,100 CSS pixels wide. Leave out side menus and empty space.
- **Hide personal data** (public IPs, account names, subscription IDs) in the page before you capture, or with a solid box. Never blur.

If an image was captured at low resolution, capture it again from a live lab. Resizing can't bring the detail back.

## Before you open a pull request

- [ ] The lab meets every point of [the mandate](#the-mandate-learn-by-doing-easy-to-follow), and every step has a checkpoint.
- [ ] You ran the lab end to end and the checkpoints match what you saw.
- [ ] Every reference link resolves.
- [ ] ShellCheck passes, the `.ps1` scripts parse, and `git grep` finds no secrets.
- [ ] The cleanup script removes everything.
- [ ] The lab is listed in the root README.
