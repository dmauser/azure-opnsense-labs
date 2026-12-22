---
name: test-lab
description: Deploy a lab end to end in a test subscription, replay every README checkpoint through az vm run-command, fix what breaks, then tear it down. Use when the user asks to test, verify, validate or deploy a lab.
---

# Test a lab end to end

The goal is to prove the README is right: a learner who follows it gets exactly the output it shows.

## Rules

- **Ask which subscription** if the user hasn't named one. Never change the user's default CLI subscription: copy `~/.azure` to a folder in the scratchpad, set `AZURE_CONFIG_DIR` to it, and run `az account set` there. Delete that folder when done.
- Generate a random password into a scratchpad file and pass it to the script. Don't print it, and delete the file when done.
- Don't touch resource groups the lab didn't create.
- Don't sign in to OPNsense (web UI, SSH or serial console): you may not enter passwords. Configure and read OPNsense through `az vm run-command invoke` instead (see below).
- Deployments take 10–20 minutes: run them with `run_in_background` and keep working on something else.
- Redact IPs before you show logs (`sed -E 's/[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/<ip>/g'`).

## Steps

1. **Deploy** with the lab's numbered scripts, in order. Test the `.ps1` twins in Windows PowerShell 5.1 too when the lab has them.
2. **Check the resources** against the README's architecture table (names, IPs, NSG rules, route tables).
3. **Replay each step.** UI steps can't be clicked, so make the same change through run-command on the firewall (PHP with OPNsense's MVC models, then `configctl`):
   - rules and SNAT: `OPNsense\Firewall\Filter`; aliases: `OPNsense\Firewall\Alias`; DNAT: `OPNsense\Firewall\DNat`; then `configctl filter reload`;
   - static routes: `OPNsense\Routes\Route`, then `configctl interface routes configure`.
   Then run the step's checkpoint exactly as written in the README, in each shell the README supports, and compare the output with the expected block.
4. **Test the failure paths** the README describes (challenges, troubleshooting rows): break it, check that the symptom matches, fix it.
5. **Fix** the README, the scripts or the upstream template when something doesn't match, and rerun that step.
6. **Tear down** with the lab's cleanup script, check `az group exists` returns `false` (it runs with `--no-wait`), then delete the CLI profile copy and the password file.

## Report

Per step: passed, or what differed and what you changed. Include the deployment time and anything that cost more or took longer than the README says.
