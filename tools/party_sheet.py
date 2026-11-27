#!/usr/bin/env python3
"""Contact sheets of feature party's tiles (tools/snapshot_party.gd): python3 tools/party_sheet.py <tiles dir>
Writes <dir>/sheet_door.png (the door, new and after a pick, 16:9 and the phone screen, the callsign row at 2x) and
<dir>/sheet_match.png (the score sheet and the kill feed on both screens, the panel at 1.5x and the feed at 3x)."""
import json, sys
from pathlib import Path
from PIL import Image, ImageDraw

D = Path(sys.argv[1])
TAGS = ["16x9", "phone"]
PAD, LABEL, TILE_W = 12, 22, 900
BACK, INK = (24, 26, 32), (235, 235, 230)

def tile(tag, shot):
    return Image.open(D / f"{tag}_{shot}.png").convert("RGB")

def crop(tag, shot, key, zoom, grow=(0, 0, 0, 0)):
    x, y, w, h = json.loads((D / f"{tag}_rects.json").read_text())[key]
    img = tile(tag, shot)
    box = (max(0, int(x - grow[0])), max(0, int(y - grow[1])), min(img.width, int(x + w + grow[2])), min(img.height, int(y + h + grow[3])))
    part = img.crop(box)
    return part.resize((int(part.width * zoom), int(part.height * zoom)), Image.LANCZOS)

def fit(img, width):
    return img.resize((width, round(img.height * width / img.width)), Image.LANCZOS)

def sheet(rows, out):
    """rows: list of lists of (label, image)"""
    width = max(sum(i.width for _, i in row) + PAD * (len(row) + 1) for row in rows)
    height = sum(max(i.height for _, i in row) + LABEL + PAD for row in rows) + PAD
    page = Image.new("RGB", (width, height), BACK)
    draw = ImageDraw.Draw(page)
    y = PAD
    for row in rows:
        x = PAD
        for label, img in row:
            draw.text((x, y + 4), label, fill=INK)
            page.paste(img, (x, y + LABEL))
            x += img.width + PAD
        y += max(i.height for _, i in row) + LABEL + PAD
    page.save(D / out)
    print("SHEET", D / out, page.size)

door = []
for tag in TAGS:
    size = "x".join(str(v) for v in tile(tag, "door_new").size)
    door.append([(f"{tag} ({size}): a new player, the first callsign worn", fit(tile(tag, "door_new"), TILE_W)),
                 (f"{tag}: a known player after one press on the second callsign", fit(tile(tag, "door_pick"), TILE_W))])
door.append([(f"{tag}: the callsign row at 2x", crop(tag, "door_pick", "door_pick_CallsignRow", 2.0, (8, 30, 8, 8))) for tag in TAGS])
sheet(door, "sheet_door.png")

match = [[(f"{tag}: the score sheet (3 other humans, the widest callsign among them)", fit(tile(tag, "scoreboard"), TILE_W)) for tag in TAGS],
         [(f"{tag}: the kill feed", fit(tile(tag, "killfeed"), TILE_W)) for tag in TAGS],
         [("16x9: the score sheet at 1.5x", crop("16x9", "scoreboard", "scoreboard_panel", 1.5))],
         [(f"{tag}: the kill feed at 3x", crop(tag, "killfeed", "killfeed_feed", 3.0)) for tag in TAGS]]
sheet(match, "sheet_match.png")
