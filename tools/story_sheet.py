#!/usr/bin/env python3
"""Contact sheets of lane story's tiles (tools/snapshot_story.gd): python3 tools/story_sheet.py <tiles dir>
Writes <dir>/sheet_16x9.png and <dir>/sheet_phone.png: the title, the four fly-in frames, the view after it and the
respawn card, each tile labelled."""
import sys
from pathlib import Path
from PIL import Image, ImageDraw

D = Path(sys.argv[1])
SHOTS = [("title", "title: the bath"), ("fly_0", "fly-in 0.15 s"), ("fly_1", "fly-in 1.3 s"), ("fly_2", "fly-in 2.6 s"),
         ("fly_3", "fly-in 3.6 s"), ("play", "0.5 s after it"), ("respawn", "respawn countdown"),
         ("results", "results with Stay")]
PAD, LABEL = 12, 24
BACK, INK = (24, 26, 32), (235, 235, 230)

def sheet(tag, cols, tile_w):
    tiles = [(Image.open(D / f"{tag}_{s}.png").convert("RGB"), label) for s, label in SHOTS if (D / f"{tag}_{s}.png").exists()]
    if not tiles:
        return
    tile_h = round(tile_w * tiles[0][0].height / tiles[0][0].width)
    rows = -(-len(tiles) // cols)
    out = Image.new("RGB", (PAD + cols * (tile_w + PAD), PAD + rows * (tile_h + LABEL + PAD)), BACK)
    draw = ImageDraw.Draw(out)
    for i, (img, label) in enumerate(tiles):
        x = PAD + (i % cols) * (tile_w + PAD)
        y = PAD + (i // cols) * (tile_h + LABEL + PAD)
        draw.text((x, y + 4), f"{tag}  {label}", fill=INK)
        out.paste(img.resize((tile_w, tile_h), Image.LANCZOS), (x, y + LABEL))
    out.save(D / f"sheet_{tag}.png")
    print("SHEET", D / f"sheet_{tag}.png", out.size)

sheet("16x9", 4, 760)
sheet("phone", 8, 330)
