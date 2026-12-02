#!/usr/bin/env python3
"""Lane gags: the LOOK sheet from tools/snapshot_world_gags.gd's PNGs (16x9 tiles, before | after per row).

  python3 tools/world_gags_sheet.py <shots dir> <out.png> [tile_width]
"""
import sys
from pathlib import Path
from PIL import Image, ImageDraw

src, out = Path(sys.argv[1]), Path(sys.argv[2])
tw = int(sys.argv[3]) if len(sys.argv) > 3 else 480
th = tw * 9 // 16
rows = []
for before in sorted(src.glob("*_before.png")):
    stem = before.name[: -len("_before.png")]
    rows.append((stem, before, src / f"{stem}_after.png"))
tools = sorted(src.glob("tool_*.png"))
for i in range(0, len(tools), 2):
    pair = tools[i : i + 2]
    rows.append((" / ".join(p.stem for p in pair), pair[0], pair[1] if len(pair) > 1 else None))
pad, label = 8, 18
sheet = Image.new("RGB", (pad + 2 * (tw + pad), pad + len(rows) * (th + label + pad)), (32, 32, 36))
draw = ImageDraw.Draw(sheet)
for r, (name, a, b) in enumerate(rows):
    y = pad + r * (th + label + pad)
    for c, path in enumerate((a, b)):
        x = pad + c * (tw + pad)
        tag = ("before" if c == 0 else "after") if not name.startswith("tool_") else ""
        draw.text((x, y), f"{name} {tag}".strip(), fill=(230, 230, 230))
        if path is not None and path.exists():
            sheet.paste(Image.open(path).convert("RGB").resize((tw, th)), (x, y + label))
sheet.save(out)
print(f"SHEET {out} rows={len(rows)}")
