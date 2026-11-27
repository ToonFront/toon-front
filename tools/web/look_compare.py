#!/usr/bin/env python3
"""Feature webbudget (2026-11-24): reads the frames of tools/web/look_body_tex.gd and says, per texture size, how much
of the figure changed against the largest size, as numbers, plus side-by-side crops for the eye.

usage: python3 tools/web/look_compare.py <dir> [--sizes 2048,1024,768,512] [--views back,front]

The mask is every pixel where the figure frame differs from the empty frame (the figure, its outline and its
shadow). Per size against the reference (the first size): mean change (0-255 levels, largest channel), p99, and the
share of figure pixels that changed by 8 levels or more. The bar for "no visible loss" (chosen, feature webbudget):
share >= 8 levels at most 1 % of the figure AND p99 at most 8 levels. 8 of 255 levels is about 3 % of the range, two
to three just-noticeable steps in the mid-tones; a change on under 1 % of the figure's pixels is scattered texels,
not a feature. The noise floor (the reference rendered twice) must be 0, else the frames are not comparable.
Writes <dir>/side_<view>.png (1:1 crops, sizes left to right) and <dir>/zoom_<view>.png (3x, where the
smallest size changed the figure most).
"""
import argparse
import os
import sys

import numpy as np
from PIL import Image, ImageDraw

BAR_LEVELS = 8
BAR_SHARE = 0.01


def load(path):
    return np.asarray(Image.open(path).convert("RGB"), dtype=np.int16)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dir")
    ap.add_argument("--sizes", default="2048,1024,768,512")
    ap.add_argument("--views", default="back,front")
    ap.add_argument("--mask-shot", default="", help="a shot of tiny textures (e.g. 16): the mask is then only the pixels "
                    "that shot changes, the surfaces of the swapped textures (a held gun), not the whole figure")
    a = ap.parse_args()
    sizes = a.sizes.split(",")
    bad = 0
    for view in a.views.split(","):
        empty = load(f"{a.dir}/{view}_empty.png")
        frames = {s: load(f"{a.dir}/{view}_{s}.png") for s in sizes}
        ref = frames[sizes[0]]
        mask = np.abs(ref - empty).max(axis=2) > 0
        if a.mask_shot:
            mask &= np.abs(load(f"{a.dir}/{view}_{a.mask_shot}.png") - ref).max(axis=2) > 0
        n = int(mask.sum())
        twice = f"{a.dir}/{view}_{sizes[0]}r.png"  # look_body_tex.gd renders only its first size twice
        floor = np.abs(load(twice) - ref).max(axis=2) if os.path.exists(twice) else np.zeros(1)
        print(f"LOOKCMP {view} vs {sizes[0]}: figure mask {n} px; noise floor (reference twice) max {int(floor.max())} levels"
              + ("" if os.path.exists(twice) else " (not rendered twice: not checked)"))
        if floor.max() > 0:
            print(f"FAIL  {view}: the reference rendered twice differs (max {int(floor.max())}): frames not comparable")
            bad += 1
        for s in sizes[1:]:
            d = np.abs(frames[s] - ref).max(axis=2)[mask]
            share = float((d >= BAR_LEVELS).mean())
            p99 = float(np.percentile(d, 99))
            ok = share <= BAR_SHARE and p99 <= BAR_LEVELS
            print(f"{'PASS' if ok else 'OVER'}  {view} {s} vs {sizes[0]}: mean {d.mean():.2f}, p99 {p99:.0f}, "
                  f"max {int(d.max())} levels; {share * 100:.2f} % of the figure changed by >= {BAR_LEVELS} "
                  f"(bar: <= {BAR_SHARE * 100:.0f} % and p99 <= {BAR_LEVELS})")
        ys, xs = np.nonzero(mask)
        y0, y1 = max(0, ys.min() - 12), min(ref.shape[0], ys.max() + 12)
        x0, x1 = max(0, xs.min() - 12), min(ref.shape[1], xs.max() + 12)
        crops = [Image.fromarray(frames[s][y0:y1, x0:x1].astype(np.uint8)) for s in sizes]
        _strip(crops, sizes, f"{a.dir}/side_{view}.png", 1)
        # the zoom: a 160 x 120 px window where the smallest size changed the figure most (a 40 px box sum of the
        # change), so the eye looks where the numbers say the loss is
        d = np.abs(frames[sizes[-1]] - ref).max(axis=2) * mask
        c = np.pad(d, ((1, 0), (1, 0))).cumsum(0).cumsum(1)
        box = c[40:, 40:] - c[:-40, 40:] - c[40:, :-40] + c[:-40, :-40]
        cy, cx = np.unravel_index(np.argmax(box), box.shape)
        zy = int(min(max(0, cy + 20 - 60), ref.shape[0] - 120))
        zx = int(min(max(0, cx + 20 - 80), ref.shape[1] - 160))
        zooms = [Image.fromarray(frames[s][zy:zy + 120, zx:zx + 160].astype(np.uint8)) for s in sizes]
        _strip(zooms, sizes, f"{a.dir}/zoom_{view}.png", 3)
    return 1 if bad else 0


def _strip(crops, labels, path, scale):
    w, h = crops[0].width * scale, crops[0].height * scale
    out = Image.new("RGB", (len(crops) * (w + 6), h + 18), (255, 255, 255))
    draw = ImageDraw.Draw(out)
    for i, (c, lab) in enumerate(zip(crops, labels)):
        out.paste(c.resize((w, h), Image.NEAREST), (i * (w + 6), 18))
        draw.text((i * (w + 6) + 4, 3), lab, fill=(0, 0, 0))
    out.save(path)


if __name__ == "__main__":
    sys.exit(main())
