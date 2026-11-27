#!/usr/bin/env python3
"""A contact sheet of the PNG tiles in a folder: python3 tools/map_kit/sheet.py <dir> <sheet.png> [title] [cols]."""
import sys
from pathlib import Path
from PIL import Image, ImageDraw

src, out = Path(sys.argv[1]), sys.argv[2]
title = sys.argv[3] if len(sys.argv) > 3 else src.name
cols = int(sys.argv[4]) if len(sys.argv) > 4 else 3
tiles = sorted(p for p in src.glob("*.png"))
w, h, bar = 640, 360, 22
rows = -(-len(tiles) // cols)
sheet = Image.new("RGB", (cols * w, rows * (h + bar) + 30), (24, 24, 28))
draw = ImageDraw.Draw(sheet)
draw.text((8, 8), f"{title}  ({len(tiles)} tiles)", fill=(255, 255, 255))
for i, p in enumerate(tiles):
    x, y = (i % cols) * w, 30 + (i // cols) * (h + bar)
    sheet.paste(Image.open(p).convert("RGB").resize((w, h), Image.LANCZOS), (x, y + bar))
    draw.text((x + 6, y + 5), p.stem, fill=(230, 230, 120))
sheet.save(out)
print("SHEET", out, sheet.size)
