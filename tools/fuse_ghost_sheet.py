#!/usr/bin/env python3
"""Lays out the puppet ghost LOOK sheet (lane fuse, item 11: the commander puppet ghosts over a foe): before | after, one row per screen size and frame.
usage: python3 tools/fuse_ghost_sheet.py <dir with {base,head}_{1920,1366}_{under,clear}.png> <out.png>"""
import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

src, out = Path(sys.argv[1]), Path(sys.argv[2])
W = 960  # each frame is scaled to this width (16x9 keeps)
rows = [(size, frame) for size in ("1920", "1366") for frame in ("under", "clear")]
H = W * 9 // 16
pad, head = 16, 34
sheet = Image.new("RGB", (pad + 2 * (W + pad), head + len(rows) * (H + head) + pad), (24, 24, 28))
d = ImageDraw.Draw(sheet)
try:
    font = ImageFont.truetype("assets/fonts/Comfortaa-Bold.otf", 20)
except OSError:
    font = ImageFont.load_default()
for col, side in enumerate(("base", "head")):
    d.text((pad + col * (W + pad), 6), "before (6b86b2f card)" if side == "base" else "after (lane fuse head)", fill=(235, 235, 235), font=font)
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
# a 1:1 crop of the 1366x768 "under" frames: the card, the puppet and the foe behind it
crops = [("the puppet", (280, 440, 880, 640))]
strip_h = sum(b[3] - b[1] + head for _, b in crops) + pad
full = Image.new("RGB", (sheet.width, sheet.height + strip_h), (24, 24, 28))
full.paste(sheet, (0, 0))
d = ImageDraw.Draw(full)
y = sheet.height
for name, box in crops:
    d.text((pad, y + 4), f"1366x768 under, {name}, 1:1", fill=(180, 180, 190), font=font)
    for col, side in enumerate(("base", "head")):
        p = src / f"{side}_1366_under.png"
        if p.exists():
            full.paste(Image.open(p).convert("RGB").crop(box), (pad + col * (W + pad), y + head - 4))
    y += box[3] - box[1] + head
sheet = full
sheet.save(out)
print("SHEET", out, sheet.size)
