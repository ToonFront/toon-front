#!/usr/bin/env python3
"""Feature charm: cut the six generated VFX sheets into one sprite atlas (assets/vfx/vfx_atlas.png).

Design note 3 (2026-11-23): powder_smoke, starch_puff, tea_leaves, water_splash are drawn on WHITE: flood-fill the
white from the border to alpha and keep the dark outline (no ML matte). keg_blast and muzzle_flash are drawn on BLACK
for additive blending: alpha is the brightness. Each sheet holds 8-9 separate shapes; the 8 largest go into one row
of 8 cells of 128 px. Rows follow ROWS (scripts/charm/vfx_sheets.gd reads the same order). Free and local: PIL + numpy.

Usage: python3 tools/charm/cut_vfx.py <dir with the six 1024 px sheets> [out.png]
"""
import sys
from collections import deque
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

ROWS = ["powder_smoke", "starch_puff", "tea_leaves", "water_splash", "keg_blast", "muzzle_flash"]
ADDITIVE = {"keg_blast", "muzzle_flash"}
CELL, COLS, PAD = 128, 8, 3
GRID = 256  # component search runs on a 256 px mask: 4 sheet px a cell


def cut_white(img: Image.Image) -> Image.Image:
    rgb = img.convert("RGB")
    probe = rgb.copy()
    w, h = probe.size
    hole = (255, 0, 255)
    for x in range(0, w, 8):  # every near-white border run is a seed: the background may be split by a shape
        for y in (0, h - 1):
            if min(probe.getpixel((x, y))) > 225:
                ImageDraw.floodfill(probe, (x, y), hole, thresh=40)
    for y in range(0, h, 8):
        for x in (0, w - 1):
            if min(probe.getpixel((x, y))) > 225:
                ImageDraw.floodfill(probe, (x, y), hole, thresh=40)
    p = np.asarray(probe)
    bg = (p[..., 0] == 255) & (p[..., 1] == 0) & (p[..., 2] == 255)
    rgba = np.dstack([np.asarray(rgb), np.where(bg, 0, 255).astype(np.uint8)])
    return Image.fromarray(rgba, "RGBA")


def cut_black(img: Image.Image) -> Image.Image:
    rgb = np.asarray(img.convert("RGB")).astype(np.float32)
    lum = rgb.max(axis=2)
    alpha = np.clip((lum - 12.0) * 1.15, 0, 255)
    # un-premultiply so that colour * alpha (blend add) gives back the sheet's own colour
    colour = np.where(alpha[..., None] > 0, np.clip(rgb * 255.0 / np.maximum(alpha[..., None], 1.0), 0, 255), 0)
    return Image.fromarray(np.dstack([colour, alpha]).astype(np.uint8), "RGBA")


def shapes(rgba: Image.Image, want: int) -> list:
    """The `want` largest connected shapes as sheet-pixel boxes (x0, y0, x1, y1), in reading order."""
    a = np.asarray(rgba)[..., 3]
    s = a.shape[0] // GRID
    mask = a[: GRID * s, : GRID * s].reshape(GRID, s, GRID, s).max(axis=(1, 3)) > 24
    label = np.zeros(mask.shape, dtype=np.int32)
    boxes = []
    for y0, x0 in zip(*np.nonzero(mask)):
        if label[y0, x0]:
            continue
        n = len(boxes) + 1
        label[y0, x0] = n
        q, box, area = deque([(y0, x0)]), [x0, y0, x0, y0], 0
        while q:
            y, x = q.popleft()
            area += 1
            box = [min(box[0], x), min(box[1], y), max(box[2], x), max(box[3], y)]
            for dy in (-1, 0, 1):
                for dx in (-1, 0, 1):
                    v, u = y + dy, x + dx
                    if 0 <= v < GRID and 0 <= u < GRID and mask[v, u] and not label[v, u]:
                        label[v, u] = n
                        q.append((v, u))
        boxes.append((area, box))
    boxes.sort(key=lambda b: -b[0])
    picked = [b for _, b in boxes[:want]]
    picked.sort(key=lambda b: (b[1] // 64, b[0]))
    return [(b[0] * s, b[1] * s, (b[2] + 1) * s, (b[3] + 1) * s) for b in picked]


def main() -> None:
    src = Path(sys.argv[1])
    out = Path(sys.argv[2]) if len(sys.argv) > 2 else Path("assets/vfx/vfx_atlas.png")
    atlas = Image.new("RGBA", (CELL * COLS, CELL * len(ROWS)), (0, 0, 0, 0))
    for row, name in enumerate(ROWS):
        sheet = Image.open(src / f"{name}.png")
        cut = cut_black(sheet) if name in ADDITIVE else cut_white(sheet)
        found = shapes(cut, COLS)
        if len(found) < COLS:
            raise SystemExit(f"{name}: {len(found)} shapes, want {COLS}")
        for col, box in enumerate(found):
            piece = cut.crop(box)
            k = (CELL - 2 * PAD) / max(piece.width, piece.height)
            piece = piece.resize((max(1, round(piece.width * k)), max(1, round(piece.height * k))), Image.LANCZOS)
            atlas.alpha_composite(piece, (col * CELL + (CELL - piece.width) // 2, row * CELL + (CELL - piece.height) // 2))
        print(f"{name}: {len(found)} shapes, row {row}")
    out.parent.mkdir(parents=True, exist_ok=True)
    atlas.save(out, optimize=True)
    print(f"{out}: {atlas.size[0]}x{atlas.size[1]}, {out.stat().st_size} B")


if __name__ == "__main__":
    main()
