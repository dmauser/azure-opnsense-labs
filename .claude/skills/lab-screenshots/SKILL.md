---
name: lab-screenshots
description: Capture, retake or check README screenshots of the OPNsense web UI and the Azure portal so they are sharp, tightly framed and free of personal data. Use when adding or replacing screenshots in a lab, or when an image looks blurry, out of focus or too small. Mandatory for opnsense-101; the other labs don't have to meet it yet.
---

# Lab screenshots

A learner must be able to read every label in the image at the size GitHub shows it, without opening it. Two things make an image look out of focus:

- **Low-resolution capture.** The Chrome extension and the built-in browser return 1x, compressed images. Use them to look, never to publish. The lost detail can't be brought back: retake the shot.
- **Too much page.** GitHub shows a README image about 900 pixels wide. A 1,500-pixel-wide page shrinks to 60%, and its text goes soft.

## Standard

- **2x device scale**, saved straight to PNG. No JPEG at any stage, no upscaling, no color reduction.
- **One subject per image:** the dialog, panel or table rows the step talks about. Leave out side menus, empty space and unrelated panes, unless the step is about finding a menu.
- **At most 1,100 CSS pixels wide** (2,200 image pixels). For wide tables, narrow the window or hide columns first.
- **Whole edges:** don't cut through text, a button or a field. Leave a margin of about 12 CSS pixels.
- **Settled page:** wait for fonts, spinners and animations; move the mouse away unless the pointer is the point; close notifications.
- **No personal data:** replace public IPs with `<your public IP>` in the page before you capture, or cover them with a solid box. Never blur. Leave out the portal's top bar (account name) and any subscription name or ID.

## Capture

1. `python .claude/skills/lab-screenshots/capture.py <work-folder>` opens Chrome at 2x. Put the work folder outside the repo, and run it in the background.
2. The user signs in to OPNsense and the portal in that window. Never type their passwords, and leave the self-signed certificate warning to them.
3. Write `cmd1.py`, `cmd2.py`, ... in the work folder; read `outN.txt`. For example:

   ```python
   g = ctx.pages[0]
   box = g.locator(".modal-dialog:visible").bounding_box()
   m = 12
   g.screenshot(path=raw + "/static-route-form.png", animations="disabled",
                clip={"x": box["x"] - m, "y": box["y"] - m, "width": box["width"] + 2 * m, "height": box["height"] + 2 * m})
   ```

4. Create a file named `stop` in the work folder, then delete the folder: its browser profile holds the sign-ins.

Tips from opnsense-101:

- Size the window so the whole dialog fits in one image (1,400 x 1,500 CSS pixels fits OPNsense's long rule forms). Don't join two halves.
- Park the pointer on the page header: the collapsed OPNsense menu opens flyouts on hover.
- In OPNsense tables, hide columns with the list button and drag column borders until no value is cut off.
- Type into search boxes key by key (`press_sequentially`); `fill` doesn't trigger the filter.
- For an image narrower than 900 CSS pixels, use `<img src="..." width="<CSS width>" alt="...">` so GitHub doesn't show it at double size.

## Check before you commit

- [ ] `python .claude/skills/lab-screenshots/check.py <lab>/media` passes.
- [ ] You opened **every** image at 100%: the smallest text is sharp and nothing is cut off.
- [ ] You viewed it at 900 pixels wide: every label the step names is still readable.
- [ ] No public IP, account, subscription or tenant is visible.
- [ ] The image shows the values the README step tells the learner to enter.
