#!/usr/bin/env python3
"""Own-view contact sheet (feature ownview): the windowed shots of tools/snapshot_ownview.gd, own pixels tinted, the aim
box drawn with its split (the shoulder quadrant shaded, the target zone outlined), the 4 % ring, and the numbers
measured on the GPU mask of each frame.

usage: tools/ownview_sheet.py [--plain] [--native] <shot dir> <out.png> [title]
--plain: the frame as the player sees it (no tint, no quadrant, no ring), with only a thin aim box.
--native: <out.png> is a folder; each tile is written there alone at the window's size.
Tiles come in the order of the TILE lines of <shot dir>/../<name>.log if given as ORDER=<log>, else sorted by name.
"""
import os
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFont

BOX_W, BOX_H, RING = 0.20, 0.30, 0.04
TILE_W = 640
FONT = "/usr/share/fonts/liberation-sans-fonts/LiberationSans-Regular.ttf"


def numbers(mask: np.ndarray, body_left: bool) -> dict:
    h, w = mask.shape
    cx, cy = w / 2.0, h / 2.0
    bw, bh = BOX_W * w / 2.0, BOX_H * h / 2.0
    x0, x1, y0, y1 = int(round(cx - bw)), int(round(cx + bw)), int(round(cy - bh)), int(round(cy + bh))
    box = mask[y0:y1, x0:x1]
    xs = np.arange(x0, x1) + 0.5
    ys = np.arange(y0, y1) + 0.5
    lower = (ys > cy)[:, None]
    side = (xs < cx)[None, :] if body_left else (xs > cx)[None, :]
    quad = lower & side
    zone = ~quad
    yy, xx = np.nonzero(mask)
    ring = 100.0
    if len(yy):
        ring = float(np.min(np.hypot(xx + 0.5 - cx, yy + 0.5 - cy))) / h * 100.0
    return {
        "zone": float(box[zone].mean()), "quad": float(box[quad].mean()), "box": float(box.mean()),
        "ring": ring, "screen": float(mask.mean()),
        "rect": (x0, y0, x1, y1),
    }


PLAIN = "--plain" in sys.argv
NATIVE = "--native" in sys.argv
ARGS = [a for a in sys.argv[1:] if a not in ("--plain", "--native")]


def tile(shot_dir: str, stem: str, font) -> tuple:
    img = Image.open(os.path.join(shot_dir, stem + ".png")).convert("RGB")
    mask = np.array(Image.open(os.path.join(shot_dir, stem + "_mask.png")).convert("L")) > 127
    cam = stem.rsplit("_", 1)[1]
    body_left = cam.startswith("R")  # over the right shoulder the body is framed left of the crosshair
    n = numbers(mask, body_left)
    if not PLAIN:
        rgb = np.array(img).astype(np.float32)
        tint = np.array([255, 40, 200], np.float32)
        rgb[mask] = rgb[mask] * 0.45 + tint * 0.55
        img = Image.fromarray(rgb.astype(np.uint8))
    d = ImageDraw.Draw(img, "RGBA")
    w, h = img.size
    x0, y0, x1, y1 = n["rect"]
    if PLAIN:
        d.rectangle([x0, y0, x1, y1], outline=(255, 255, 255, 140), width=1)
    else:
        _marks(d, n, w, h, body_left)
    out = img if NATIVE else img.resize((TILE_W, int(TILE_W * h / w)), Image.LANCZOS)
    d = ImageDraw.Draw(out, "RGBA")
    parts = stem.split("_")
    title = "%s %s | %s %s" % (parts[0], parts[1], "_".join(parts[2:-1]), cam)
    line = "zone %.1f%%  quad %.0f%%  ring %s  screen %.1f%%" % (
        n["zone"] * 100, n["quad"] * 100, "HIT" if n["ring"] < 4.0 else "%.1f%%" % n["ring"], n["screen"] * 100)
    if PLAIN:
        d.text((6, 2), title, font=font, fill=(255, 255, 255, 200))
        return out, n
    d.rectangle([0, 0, TILE_W, 44], fill=(0, 0, 0, 170))
    d.text((6, 2), title, font=font, fill=(255, 255, 255))
    d.text((6, 22), line, font=font, fill=(255, 230, 0))
    return out, n


def _marks(d, n: dict, w: int, h: int, body_left: bool) -> None:
    x0, y0, x1, y1 = n["rect"]
    cx, cy = w / 2.0, h / 2.0
    qx0, qx1 = (x0, cx) if body_left else (cx, x1)
    d.rectangle([qx0, cy, qx1, y1], fill=(255, 255, 255, 40))  # the shoulder quadrant
    d.rectangle([x0, y0, x1, y1], outline=(255, 230, 0, 255), width=3)
    d.line([x0, cy, x1, cy], fill=(255, 230, 0, 200), width=2)
    d.line([cx, cy, cx, y1], fill=(255, 230, 0, 200), width=2)
    r = RING * h
    d.ellipse([cx - r, cy - r, cx + r, cy + r], outline=(0, 255, 255, 255), width=2)


def main() -> None:
    shot_dir, out = ARGS[0], ARGS[1]
    title = ARGS[2] if len(ARGS) > 2 else os.path.basename(out)
    order = os.environ.get("ORDER")
    if order:
        stems = [ln.split("file=")[1].split()[0] for ln in open(order) if ln.startswith("TILE ")]
    else:
        stems = sorted(f[:-4] for f in os.listdir(shot_dir) if f.endswith(".png") and not f.endswith("_mask.png"))
    font = ImageFont.truetype(FONT, 17)
    tiles = [tile(shot_dir, s, font) for s in stems]
    if NATIVE:
        os.makedirs(out, exist_ok=True)
        for s, (t, n) in zip(stems, tiles):
            t.save(os.path.join(out, s + ".png"))
            print("NATIVE %s zone=%.4f ring=%.2f" % (os.path.join(out, s + ".png"), n["zone"], n["ring"]))
        return
    cols = int(os.environ.get("COLS", "4"))
    th = tiles[0][0].size[1]
    rows = (len(tiles) + cols - 1) // cols
    sheet = Image.new("RGB", (cols * TILE_W + (cols + 1) * 6, rows * th + (rows + 1) * 6 + 40), (24, 24, 28))
    ImageDraw.Draw(sheet).text((8, 8), title, font=ImageFont.truetype(FONT, 24), fill=(255, 255, 255))
    for i, (t, n) in enumerate(tiles):
        sheet.paste(t, (6 + (i % cols) * (TILE_W + 6), 46 + (i // cols) * (th + 6)))
        print("SHEET %s zone=%.4f quad=%.4f ring=%.2f screen=%.4f" % (stems[i], n["zone"], n["quad"], n["ring"], n["screen"]))
    sheet.save(out)
    print("WROTE %s %dx%d" % (out, sheet.size[0], sheet.size[1]))


if __name__ == "__main__":
    main()
