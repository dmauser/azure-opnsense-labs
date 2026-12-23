---
name: review-lab
description: Review a lab against the repo's learn-by-doing standard, CONTRIBUTING.md and the security rules, and report or fix the gaps. Use when the user asks to review, audit or improve a lab, or before opening a PR that changes one.
---

# Review a lab

Read the lab's README and every script, then check each item. Report each failure with the file and line and a concrete fix; apply fixes only if the user asked for them.

## Learn by doing: easy to follow

- [ ] The intro says in two sentences what the learner builds and learns.
- [ ] Prerequisites cover subscription rights, quota, shell, Azure CLI and curl/git, and end with an **environment check** the learner runs before Step 1.
- [ ] Each step does one thing, gives the UI path or command, says **why**, and ends with a **✅ Checkpoint**: a command plus the exact expected output.
- [ ] A learner can tell whether they're on track after every step, without guessing.
- [ ] Commands work in Bash and PowerShell, or have a block for each (scripts come as `.sh` and `.ps1` twins).
- [ ] Nothing is used before it's explained: each concept appears in **Key concepts** with a reference.
- [ ] Two to four **challenges** break something on purpose, with the answer hidden in `<details>`.
- [ ] Troubleshooting covers the problems learners actually hit (symptom → cause → confirm → fix).
- [ ] The architecture diagram is a clean draw.io export (see the **lab-diagram** skill) that matches the scripts, with an **Open in draw.io** link and a link to the `.drawio` source under it. Check that the draw.io link loads the diagram.
- [ ] opnsense-101 only, for now: every screenshot meets the **lab-screenshots** standard (sharp, tightly framed, no personal data) and its `check.py` passes.

## Structure (CONTRIBUTING.md)

- [ ] README sections in template order; badges for level, time and cost; table of contents.
- [ ] The cost table has a "checked" date and a pricing calculator link.
- [ ] The lab is in the root README catalog.
- [ ] Every reference is public documentation, and every link resolves (check them).
- [ ] Azure facts (SKUs, retirements, limits) match Microsoft Learn.

## Scripts and security

- [ ] `set -euo pipefail`, `az` check, prompts for location/username/password, quoted variables, polling with a deadline and `Failed`/`Canceled` handling, elapsed time.
- [ ] PowerShell twins check `$LASTEXITCODE`, take the password as a SecureString and create the same resources.
- [ ] HTTPS/SSH NSG rules allow only the detected deployer IP; the script stops if it can't detect it. No `*`.
- [ ] The learner's password goes to `OpnSensePassword`.
- [ ] No secrets, real IPs or subscription IDs in the repo; generated files are git-ignored.
- [ ] The cleanup script deletes everything the lab created.
- [ ] Variables (resource group, prefixes, CIDRs) are the same in every numbered script.

## Checks you can run

```bash
for f in <lab>/*.sh; do bash -n "$f"; done
git ls-files --eol '<lab>/*.sh'          # every line shows i/lf
```

Also run the secrets grep in CLAUDE.md ("Checking changes"). It isn't repeated here, because CI would flag its own pattern.

```powershell
Get-ChildItem <lab>/*.ps1 | ForEach-Object { $e = $null; [void][System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$null, [ref]$e); if ($e) { "$($_.Name): $e" } }
```

A review can't confirm the checkpoints are right: say so, and suggest the **test-lab** skill.
