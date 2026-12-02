#!/usr/bin/env python3
"""Lane finale LOOK sheet: tiles the frames of tools/finale_sheet.gd into one PNG.

usage: finale_sheet.py <frames dir> <out.png> [tag ...]   (default tags: b1920 d1920 b1366 d1366)
One row a tag: beat, reveal, poses, rows, full, pratfall, then the wide and phone cards. "b" = before (base tree),
"d" = the lane. A missing frame is a grey tile marked "missing".
"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

STATES = ["beat", "reveal", "poses", "rows", "full", "pratfall", "card_wide", "card_phone"]
CAPTION = {"beat": "+1.2 s quiet beat", "reveal": "+2.6 s reveal", "poses": "+3.0 s poses", "rows": "+4.6 s rows",
           "full": "+6.2 s awards + excuse", "pratfall": "loser close-up", "card_wide": "card wide", "card_phone": "card phone"}
TILE_H = 300


def font(size: int):
    for p in ["/usr/share/fonts/google-noto/NotoSans-Regular.ttf", "/usr/share/fonts/dejavu-sans-fonts/DejaVuSans.ttf"]:
        if Path(p).exists():
            return ImageFont.truetype(p, size)
    return ImageFont.load_default()


def tile(path: Path) -> Image.Image:
    if not path.exists():
        im = Image.new("RGB", (TILE_H * 16 // 9, TILE_H), (90, 90, 90))
        ImageDraw.Draw(im).text((20, TILE_H // 2), "missing", fill=(255, 255, 255), font=font(28))
        return im
    im = Image.open(path).convert("RGB")
    return im.resize((max(1, im.width * TILE_H // im.height), TILE_H), Image.LANCZOS)


def main() -> None:
    src, out = Path(sys.argv[1]), Path(sys.argv[2])
    tags = sys.argv[3:] or ["b1920", "d1920", "b1366", "d1366"]
    rows = [[tile(src / f"{t}_{s}.png") for s in STATES] for t in tags]
    gap, label_w, head = 8, 150, 34
    width = label_w + max(sum(im.width + gap for im in r) for r in rows)
    sheet = Image.new("RGB", (width, head + len(rows) * (TILE_H + head)), (24, 24, 28))
    d = ImageDraw.Draw(sheet)
    for i, (t, r) in enumerate(zip(tags, rows)):
        y = head + i * (TILE_H + head)
        d.text((10, y + TILE_H // 2), ("before " if t[0] == "b" else "lane ") + t[1:], fill=(255, 220, 120), font=font(24))
        x = label_w
        for s, im in zip(STATES, r):
            sheet.paste(im, (x, y))
            d.text((x + 4, y - 28), CAPTION[s], fill=(230, 230, 230), font=font(20))
            x += im.width + gap
    sheet.save(out)
    print(f"SHEET {out} {sheet.width}x{sheet.height}")


if __name__ == "__main__":
    main()
