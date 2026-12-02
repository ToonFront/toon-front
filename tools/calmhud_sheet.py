#!/usr/bin/env python3
"""Lays out the calm HUD LOOK sheet (lane calmhud): before | after, one row per screen size and frame.
usage: python3 tools/calmhud_sheet.py <dir with {base,head}_{1920,1366}_{fight,ready}.png> <out.png>"""
import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

src, out = Path(sys.argv[1]), Path(sys.argv[2])
W = 960  # each frame is scaled to this width (16x9 keeps)
rows = [(size, frame) for size in ("1920", "1366") for frame in ("fight", "ready")]
H = W * 9 // 16
pad, head = 16, 34
sheet = Image.new("RGB", (pad + 2 * (W + pad), head + len(rows) * (H + head) + pad), (24, 24, 28))
d = ImageDraw.Draw(sheet)
try:
    font = ImageFont.truetype("assets/fonts/Comfortaa-Bold.otf", 20)
except OSError:
    font = ImageFont.load_default()
for col, side in enumerate(("base", "head")):
    d.text((pad + col * (W + pad), 6), "before (base build)" if side == "base" else "after (branch head)", fill=(235, 235, 235), font=font)
for r, (size, frame) in enumerate(rows):
    y = head + r * (H + head)
    d.text((pad, y + 4), f"{size} wide, {frame}", fill=(180, 180, 190), font=font)
    for col, side in enumerate(("base", "head")):
        p = src / f"{side}_{size}_{frame}.png"
        if p.exists():
            im = Image.open(p).convert("RGB").resize((W, H), Image.LANCZOS)
            sheet.paste(im, (pad + col * (W + pad), y + head - 4))
        else:
            d.text((pad + col * (W + pad) + 20, y + head + 40), f"missing {p.name}", fill=(255, 90, 90), font=font)
# 1:1 crops of the 1366x768 frames (main ruling 14c): the top bar and the bottom-left HP and crew block, unscaled
crops = [("top bar", (383, 0, 983, 120)), ("bottom left", (0, 618, 420, 768))]
strip_h = sum(b[3] - b[1] + head for _, b in crops) + pad
full = Image.new("RGB", (sheet.width, sheet.height + strip_h), (24, 24, 28))
full.paste(sheet, (0, 0))
d = ImageDraw.Draw(full)
y = sheet.height
for name, box in crops:
    d.text((pad, y + 4), f"1366x768 fight, {name}, 1:1", fill=(180, 180, 190), font=font)
    for col, side in enumerate(("base", "head")):
        p = src / f"{side}_1366_fight.png"
        if p.exists():
            full.paste(Image.open(p).convert("RGB").crop(box), (pad + col * (W + pad), y + head - 4))
    y += box[3] - box[1] + head
sheet = full
sheet.save(out)
print("SHEET", out, sheet.size)
