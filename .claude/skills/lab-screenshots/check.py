"""Check lab screenshots: python check.py opnsense-101/media   (needs: pip install pillow)

Catches the mechanical faults only. Sharp focus and framing still need a look at 100%.
"""
import sys
from pathlib import Path
from PIL import Image

MIN_W, MAX_W = 1000, 2200  # image pixels, so 500 to 1,100 CSS pixels at 2x
bad = 0
for f in sorted(Path(sys.argv[1]).iterdir()):
    if f.name.endswith("diagram.png"):
        continue
    why = []
    with Image.open(f) as im:
        if im.format != "PNG":
            why.append(f"{im.format}, not PNG")
        if im.mode == "P":
            why.append("color-reduced (palette)")
        if im.width < MIN_W:
            why.append(f"{im.width} px wide: captured at 1x?")
        if im.width > MAX_W:
            why.append(f"{im.width} px wide: crop tighter, GitHub shrinks it until the text is soft")
    if why:
        bad += 1
        print(f"FAIL {f.name}: {'; '.join(why)}")
print(f"{bad} failed" if bad else "all passed")
sys.exit(bool(bad))
