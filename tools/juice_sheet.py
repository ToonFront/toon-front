#!/usr/bin/env python3
"""The juice LOOK sheet (lane juice), from the frames tools/juice_sheet.gd took.

    python3 tools/juice_sheet.py <dir with before_*.png and after_*.png> [out.png]

Rows: hit, headshot, direction mark, blast flash, banner, death card; columns: before, after (each a whole 16x9 frame,
scaled). It also measures the hit flinch at 20 m on the pixels: the victim's mask is every pixel that differs from the
plate (the same view without the victim); its move is the largest shift of the mask's centroid or top edge after a
12-damage hit, against the idle frames before it. Bar: >= 0.5 % of the frame height.
"""
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

STATES = ["hit", "headshot", "direction", "blast", "banner", "card"]
MASK = 40
BAR = 0.005


def load(p):
    return np.asarray(Image.open(p).convert("RGB")).astype(np.int16)


def flinch(d: Path, tag: str):
    plate = d / f"{tag}_flinch_plate.png"
    if not plate.exists():
        return None
    base = load(plate)
    h = base.shape[0]
    x0, y0, x1, y1 = [int(v) for v in (d / f"{tag}_flinch_box.txt").read_text().split()]
    base = base[y0:y1, x0:x1]

    def shape(p):
        m = (np.abs(load(p)[y0:y1, x0:x1] - base).max(axis=2) > MASK)
        ys, xs = np.nonzero(m)
        if len(xs) < 20:
            return None
        return np.array([xs.mean(), ys.mean()]), ys.min()

    idle = [shape(p) for p in sorted(d.glob(f"{tag}_flinch_idle*.png"))]
    idle = [s for s in idle if s]
    hits = [shape(p) for p in sorted(d.glob(f"{tag}_flinch_hit*.png"))]
    hits = [s for s in hits if s]
    if not idle or not hits:
        return None
    c0 = np.mean([s[0] for s in idle], axis=0)
    t0 = np.mean([s[1] for s in idle])
    jitter = max(max(np.linalg.norm(s[0] - c0), abs(s[1] - t0)) for s in idle)
    move = max(max(np.linalg.norm(s[0] - c0), abs(s[1] - t0)) for s in hits)
    return move / h, jitter / h


def main():
    d = Path(sys.argv[1])
    out = Path(sys.argv[2]) if len(sys.argv) > 2 else d / "juice_sheet.png"
    tw, th = 640, 360
    sheet = Image.new("RGB", (tw * 2 + 30, (th + 26) * len(STATES) + 60), (24, 26, 30))
    dr = ImageDraw.Draw(sheet)
    for c, tag in enumerate(["before", "after"]):
        dr.text((10 + c * (tw + 10), 8), tag, fill=(240, 240, 240))
    for r, state in enumerate(STATES):
        y = 30 + r * (th + 26)
        dr.text((10, y), state, fill=(255, 210, 80))
        for c, tag in enumerate(["before", "after"]):
            p = d / f"{tag}_{state}.png"
            if p.exists():
                sheet.paste(Image.open(p).convert("RGB").resize((tw, th)), (10 + c * (tw + 10), y + 14))
    lines = []
    for tag in ["before", "after"]:
        f = flinch(d, tag)
        if f:
            lines.append(f"flinch {tag}: move {100 * f[0]:.2f} % of height (idle jitter {100 * f[1]:.2f} %) {'PASS' if f[0] >= BAR else 'FAIL'}")
    dr.text((10, sheet.height - 24), "   ".join(lines), fill=(240, 240, 240))
    sheet.save(out)
    print("\n".join(lines))
    print("SHEET", out)


if __name__ == "__main__":
    main()
