#!/usr/bin/env python3
"""Cut the painted commander portraits into the puppet's layers (lane portrait, 2026-11-26).

Local and free (Pillow + numpy), re-runnable: python3 assets/commanders/cut_layers.py [--preview <png>]

Per commander it writes, from assets/commanders/<id>.png (never changed: lane clip reads it):
  <id>_body.png  the shown region (CROP) with the head filled in by diffusion, so a tilted head shows no ghost outline
  <id>_head.png  the head (hat or bandana included) cut with a feathered mask, RGBA, in the same CROP coordinates
Rook's painted wink is replaced in her head layer by her open eye, mirrored: the wink is now a mood (plotting),
drawn by the puppet. All coordinates are pixels of the 287 x 384 source; portrait_rig.gd holds the same numbers.
"""
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

HERE = Path(__file__).resolve().parent
CROP = (30, 35, 260, 342)  # the shown region, 230 x 307 (aspect 0.75, as the puppet)
FEATHER = 2.0
# The backdrop: the painted wall or room inside the oval, behind the figure. It is cut out of the body into <id>_back.png
# so the puppet can paint a mood backdrop there instead (2026-11-26). In CROP pixels.
BACK = {
    # the cream wall: pixels near the wall colour, connected to these seeds (the oval's dark ring stops the fill)
    "puddifoot": {"key": (230, 203, 155), "tol": 46, "seeds": [(200, 60), (20, 90), (180, 20), (215, 110), (8, 140)]},
    # the busy tavern: the oval minus a hand-drawn figure outline
    "rook": {"oval": (115, 160, 110, 168), "figure": [
        (65, 20), (85, 10), (115, 12), (145, 28), (160, 58), (165, 84), (220, 88), (222, 116), (206, 140), (201, 176),
        (186, 200), (181, 220), (166, 250), (156, 266), (196, 307), (14, 307), (14, 260), (17, 210), (14, 170), (21, 145),
        (24, 124), (58, 96), (58, 80)]},
}
RIG = {
    "puddifoot": {
        "head": [(60, 136), (70, 100), (105, 62), (150, 44), (200, 46), (236, 88), (242, 136), (210, 146), (214, 186),
                 (194, 204), (150, 212), (108, 204), (90, 184), (96, 146)],
    },
    "rook": {
        "head": [(114, 98), (126, 74), (168, 64), (206, 76), (216, 104), (204, 138), (188, 156), (160, 164), (134, 154),
                 (120, 132)],
        # the open eye (her left on screen right) and the winking eye it replaces
        "eye_from": (166, 104, 186, 122),
        "eye_to": (135, 103),
    },
}


def mask_of(poly, size, grow=0):
    m = Image.new("L", size, 0)
    ImageDraw.Draw(m).polygon(poly, fill=255)
    if grow > 0:
        m = m.filter(ImageFilter.MaxFilter(grow * 2 + 1))
    elif grow < 0:
        m = m.filter(ImageFilter.MinFilter(-grow * 2 + 1))
    return m


def diffuse_fill(rgb: np.ndarray, hole: np.ndarray, rounds: int = 400) -> np.ndarray:
    """Fill the hole (True) from its border: repeated 3x3 averaging of known pixels (a cheap inpaint)."""
    img = rgb.astype(np.float32).copy()
    known = (~hole).astype(np.float32)
    img[hole] = 0.0
    for _ in range(rounds):
        acc = np.zeros_like(img)
        cnt = np.zeros_like(known)
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                acc += np.roll(np.roll(img * known[..., None], dy, 0), dx, 1)
                cnt += np.roll(np.roll(known, dy, 0), dx, 1)
        fill = hole & (cnt > 0)
        img[fill] = acc[fill] / cnt[fill][:, None]
        known = np.where(fill, 1.0, known)
        if known.min() > 0:
            break
    return img.clip(0, 255).astype(np.uint8)


def back_mask(who: str, body: Image.Image) -> Image.Image:
    """255 where the backdrop shows (CROP space), feathered by 1 px."""
    b = BACK[who]
    w, h = body.size
    if "key" in b:
        rgb = np.array(body.convert("RGB")).astype(np.int32)
        near = (np.abs(rgb - np.array(b["key"])).sum(axis=2) < b["tol"] * 1.6) & \
               (np.sqrt(((rgb - np.array(b["key"])) ** 2).sum(axis=2)) < b["tol"])
        m = Image.fromarray((near * 128).astype(np.uint8))
        for seed in b["seeds"]:
            if m.getpixel(seed) == 128:
                ImageDraw.floodfill(m, seed, 255)
        m = m.point(lambda v: 255 if v == 255 else 0)
        m = m.filter(ImageFilter.MaxFilter(3)).filter(ImageFilter.MinFilter(5)).filter(ImageFilter.MaxFilter(3))  # close specks
    else:
        cx, cy, rx, ry = b["oval"]
        m = Image.new("L", (w, h), 0)
        ImageDraw.Draw(m).ellipse((cx - rx, cy - ry, cx + rx, cy + ry), fill=255)
        ImageDraw.Draw(m).polygon(b["figure"], fill=0)
    return m.filter(ImageFilter.GaussianBlur(1.0))


def cut(who: str) -> tuple:
    src = Image.open(HERE / f"{who}.png").convert("RGB")
    rig = RIG[who]
    if "eye_from" in rig:  # mirror the open eye over the wink (head layer only)
        eye = src.crop(rig["eye_from"]).transpose(Image.FLIP_LEFT_RIGHT)
        w, h = eye.size
        soft = Image.new("L", (w, h), 0)
        ImageDraw.Draw(soft).ellipse((1, 2, w - 2, h - 2), fill=255)
        soft = soft.filter(ImageFilter.GaussianBlur(1.5))
        head_src = src.copy()
        head_src.paste(eye, rig["eye_to"], soft)
    else:
        head_src = src
    head_mask = mask_of(rig["head"], src.size).filter(ImageFilter.GaussianBlur(FEATHER))
    head = head_src.convert("RGBA")
    head.putalpha(head_mask)
    hole = np.array(mask_of(rig["head"], src.size, grow=-4)) > 0  # keep a 4 px rim of the real outline in the body
    body = Image.fromarray(diffuse_fill(np.array(src), hole))
    body = body.crop(CROP)
    head = head.crop(CROP)
    head = head.crop(head.getbbox())  # the bbox offset is stored in portrait_rig.gd (printed below)
    return body, head


def main() -> None:
    preview = sys.argv[sys.argv.index("--preview") + 1] if "--preview" in sys.argv else ""
    tiles = []
    for who in RIG:
        body, head = cut(who)
        src = Image.open(HERE / f"{who}.png").convert("RGBA")
        bb = mask_of(RIG[who]["head"], src.size).filter(ImageFilter.GaussianBlur(FEATHER))
        # the head's offset inside CROP: from the alpha bbox of the full-size cut
        full = Image.new("RGBA", src.size)
        full.putalpha(bb)
        box = full.crop(CROP).getbbox()
        # 256-colour palettes: the web build stores lossless, and a palette image packs to about half
        hole = back_mask(who, body)
        back = body.convert("RGBA")
        back.putalpha(hole.filter(ImageFilter.MaxFilter(3)))  # 1 px under the body's edge: no seam
        body = body.convert("RGBA")
        body.putalpha(hole.point(lambda v: 255 - v))
        body.quantize(256, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.FLOYDSTEINBERG).save(HERE / f"{who}_body.png", optimize=True)
        back.crop(back.getbbox()).quantize(64, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.FLOYDSTEINBERG).save(HERE / f"{who}_back.png", optimize=True)
        print(f"{who}: back at {back.getbbox()[:2]} {(HERE / f'{who}_back.png').stat().st_size} B, share {np.array(hole).mean() / 255:.2f}")
        head.quantize(256, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.FLOYDSTEINBERG).save(HERE / f"{who}_head.png", optimize=True)
        print(f"{who}: body {body.size} {(HERE / f'{who}_body.png').stat().st_size} B, head {head.size} at {box[:2]} "
              f"{(HERE / f'{who}_head.png').stat().st_size} B")
        if preview:
            for ang in (0, 6):
                t = Image.new("RGBA", body.size, (255, 0, 255, 255))
                t.alpha_composite(body.convert("RGBA"))
                h = head.rotate(ang, resample=Image.BICUBIC, expand=False)
                t.alpha_composite(h, box[:2])
                tiles.append(t)
            tiles.append(body.convert("RGBA"))
    if preview:
        w, h = tiles[0].size
        sheet = Image.new("RGBA", (w * 3, h * 2), "white")
        for i, t in enumerate(tiles):
            sheet.alpha_composite(t, ((i % 3) * w, (i // 3) * h))
        sheet.save(preview)


if __name__ == "__main__":
    main()
