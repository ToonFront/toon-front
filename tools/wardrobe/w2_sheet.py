#!/usr/bin/env python3
"""LOOK sheet before | after of two pose_film.gd tile folders (W2: own view without the prop; tipped props hidden).
usage: w2_sheet.py <before_dir> <after_dir> <out_dir>"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

before, after, out = map(Path, sys.argv[1:4])
font = ImageFont.load_default(15)
BODIES = [(f, r) for f in ("marine", "smuggler") for r in ("boarder", "lookout", "cook", "sapper")]


def sheet(name, title, cols, crop):
    tw, th, left, top = 292, 127, 100, 34
    im = Image.new("RGB", (left + tw * len(cols) * 2, top + th * 8), (24, 26, 32))
    d = ImageDraw.Draw(im)
    d.text((6, 8), title, fill="white", font=font)
    for r, (f, role) in enumerate(BODIES):
        d.text((4, top + r * th + 46), f"{f}\n{role}", fill="white", font=font)
        for c, stem in enumerate(cols):
            for k, src in enumerate((before, after)):
                p = src / (f"own_{f}_{role}_{stem}.png" if crop else f"{f}_{role}_{stem}.png")
                if not p.exists():
                    raise SystemExit(f"FAIL: no tile {p}")
                tile = Image.open(p).convert("RGB")
                tile = tile.crop((330, 270, 1130, 618)) if crop else tile.crop((0, 140, 400, 314))
                im.paste(tile.resize((tw - 4, th - 3), Image.LANCZOS), (left + (c * 2 + k) * tw, top + r * th))
    for w, h in ((1920, 1080), (1366, 768)):
        s = im.copy()
        s.thumbnail((w, h), Image.LANCZOS)
        s.save(out / f"{name}_{w}x{h}.png")
        print(name, s.size)


sheet("w2_own", "OWN VIEW: before | after. stand, crouch, ads", ["stand", "crouch", "ads"], True)
sheet("w2_others", "OTHER VIEWS: before | after. roll@6, death_fwd@110, death_r@110", ["roll_006", "death_fwd_110", "death_r_110"], False)
