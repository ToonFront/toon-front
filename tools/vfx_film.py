#!/usr/bin/env python3
"""Lane vfx: the before/after sheet of the film_* strips (tools/vfx_strip.gd), true pixels: nothing is scaled.

  vfx_film.py <before dir> <after dir> <out.jpg> <label> [ground] [effect,effect]

Each effect is two rows, before over after, one tile a frame (f = frames of 1/60 s after the event).
"""
import glob
import os
import re
import sys

from PIL import Image, ImageDraw, ImageFont

EFFECTS = ["muzzle_pug_pistol", "muzzle_peashooter_smg", "muzzle_blunderbuss", "muzzle_long_rifle", "hit_small", "hit_body", "hit_head", "heal"]
PAD, CAP, LEFT = 4, 22, 26


def tiles(src, ident):
    out = []
    for path in sorted(glob.glob(os.path.join(src, ident + "_[0-9]*.png"))) + sorted(glob.glob(os.path.join(src, ident + "_end_[0-9]*.png"))):
        n = int(re.search(r"_(\d+)\.png$", path).group(1))
        out.append((("end+%d" if "_end_" in path else "f%d") % n, Image.open(path).convert("RGB")))
    return out


def main():
    before, after, dest, label = sys.argv[1:5]
    grounds = [sys.argv[5]] if len(sys.argv) > 5 and sys.argv[5] else ["sand", "grass"]
    effects = sys.argv[6].split(",") if len(sys.argv) > 6 else EFFECTS
    rows = []
    for g in grounds:
        for e in effects:
            ident = "film_%s_%s" % (g, e)
            a, b = tiles(before, ident), tiles(after, ident)
            assert len(a) == len(b) and a, "%s: %d before, %d after" % (ident, len(a), len(b))
            rows.append((ident[5:], a, b))
    wide = max(LEFT + sum(t.width + PAD for _, t in a) for _, a, _ in rows)
    high = 30 + sum(CAP + 2 * (a[0][1].height + PAD) for _, a, _ in rows)
    font = ImageFont.truetype("/usr/share/fonts/liberation-mono-fonts/LiberationMono-Regular.ttf", 15) if os.path.exists(
        "/usr/share/fonts/liberation-mono-fonts/LiberationMono-Regular.ttf") else ImageFont.load_default(15)
    img = Image.new("RGB", (wide, high), "#14181f")
    d = ImageDraw.Draw(img)
    d.text((8, 6), label, "#ffffff", font=font)
    y = 30
    for name, a, b in rows:
        d.text((LEFT, y + 2), name + "   " + "  ".join(t[0] for t in a), "#ffd75e", font=font)
        y += CAP
        for side, strip in (("before", a), ("after", b)):
            x, h = LEFT, strip[0][1].height
            tag = Image.new("RGB", (h, LEFT - 4), "#14181f")
            ImageDraw.Draw(tag).text((6, 2), side, "#ff8a7a" if side == "before" else "#8affa0", font=font)
            img.paste(tag.rotate(90, expand=True), (0, y))
            for _, t in strip:
                img.paste(t, (x, y))
                x += t.width + PAD
            y += h + PAD
    img.save(dest, quality=92, subsampling=0)
    print(dest, img.size)


main()
