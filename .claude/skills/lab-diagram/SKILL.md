---
name: lab-diagram
description: Draw or redesign a lab's architecture diagram in draw.io with Azure icons, in the repo's house style, export it to PNG and review it. Use when the user asks for a diagram, or says a diagram looks wrong.
---

# Lab diagram

Diagrams are generated from a short Python script, so the grid stays exact and the diagram is easy to change. [example-opnsense-101.py](example-opnsense-101.py) builds [opnsense-101/diagram.drawio](../../../opnsense-101/diagram.drawio): copy it and change the shapes. The other labs' diagrams come from `gen-<lab>.py`, which share the building blocks in [drawio_lib.py](drawio_lib.py) (subnet cards, firewall card, Ubuntu tile, paths, legend): run `python .claude/skills/lab-diagram/gen-<lab>.py` from the repo root.

## House style

- **Canvas:** 1400 px wide, light background `#F6F8FB`, navy title bar `#0B2545` with the lab name, a one-line subtitle (level, what's deployed, resource group).
- **Containers:** resource group as a dashed gray box; VNet as a light blue box (`#EAF2FB`, border `#0078D4`) with its icon and CIDR; each subnet as a white card with a colored header showing name and CIDR. Colors: WAN/untrusted `#B5452B`, LAN/trusted `#2E7D4F`, workload `#2B5C8A`.
- **Vendor icons:** products get their vendor's logo, not a generic icon: OPNsense's mark on the dark firewall card, Ubuntu's white Circle of Friends on an orange `#E95420` tile, each with a small Azure VM icon as a corner badge. The SVGs are in [logos/](logos/) (OPNsense from `opnsense/core`, Ubuntu from assets.ubuntu.com); embed them as `image=data:image/svg+xml,<base64>` so the `.drawio` file stands alone. For a new vendor, get the logo from the vendor's own site or repository, and read the SVG before you use it.
- **Icons:** draw.io's Azure set, `img/lib/azure2/<category>/<Name>.svg` (for example `networking/Network_Interfaces.svg`, `compute/Virtual_Machine.svg`). Labels: name in bold, details in gray `#5B6B7F` below. The firewall is a dark card with its version and SKU.
- **Traffic paths:** one lane per direction, outside the icon row. Outbound green `#1E8E3E` solid, inbound orange `#E8710A` dashed, 3 px. Mark each hop with a numbered (1, 2, 3) or lettered (A, B, C) badge instead of text on the line.
- **Legend card** at the bottom: each badge with one line saying what makes that hop work and the README step that configures it, for example "(2c)".
- **Font:** Segoe UI. No text on lines, no lines through text.

## Export and review

```bash
"$LOCALAPPDATA/Programs/draw.io/draw.io.exe" -x -f png -s 2 -o <lab>/media/diagram.png <lab>/diagram.drawio
```

draw.io Desktop on Windows lives in `%LOCALAPPDATA%\Programs\draw.io`. Then **open the PNG and look at it**: check that no line crosses a label, no label is clipped by a card, every badge is in the legend, and names and IPs match the scripts. Fix and re-export until it's clean.

In the README, use the PNG with alt text that describes the architecture. Below it, add an "Open in draw.io" link, `https://app.diagrams.net/#U` followed by the URL-encoded raw GitHub URL of the `.drawio` file on `main`, and a link to the source file.
