"""LOOK sheet of lane sky (2026-12-01) from tools/sky/look_sky.gd shots.
  python3 tools/sky/sky_sheet.py <shots root (holds 1920x1080/ and 1366x768/)> <out dir>
before_after_<res>.png: rows cove (noon) and lighthouse (dusk), flag and wide view; columns base, head at 360 s.
sun_strip_<map>.png: the head's wide view at each shot time (the sun moving, the clouds drifting)."""
import glob, os, re, sys
from PIL import Image, ImageDraw

R, O = sys.argv[1:3]
os.makedirs(O, exist_ok=True)
def cell(p, w):
    im = Image.open(p).convert("RGB")
    return im.resize((w, round(im.height * w / im.width)))
def label(im, text):
    d = ImageDraw.Draw(im)
    d.rectangle((0, 0, 8 * len(text) + 12, 22), fill=(0, 0, 0))
    d.text((6, 5), text, fill=(255, 255, 255))
    return im
for res in ("1920x1080", "1366x768"):
    W = 960
    rows = []
    for m in ("cove", "lighthouse"):
        for v in ("flag", "wide"):
            rows.append([label(cell(f"{R}/{res}/{m}_{v}_base_t300.png", W), f"BEFORE base {m} {v} {res}"),
                         label(cell(f"{R}/{res}/{m}_{v}_head_t360.png", W), f"AFTER head {m} {v} t=360 s {res}")])
    h = rows[0][0].height
    sheet = Image.new("RGB", (2 * W, h * len(rows)))
    for i, (a, b) in enumerate(rows):
        sheet.paste(a, (0, i * h)); sheet.paste(b, (W, i * h))
    sheet.save(f"{O}/before_after_{res}.png")
for m in ("cove", "lighthouse"):
    ps = sorted(glob.glob(f"{R}/1920x1080/{m}_wide_head_t*.png"), key=lambda p: int(re.search(r"_t(\d+)", p).group(1)))
    W = 640
    cells = [label(cell(p, W), f"{m} t={re.search(r'_t(\d+)', p).group(1)} s") for p in ps]
    strip = Image.new("RGB", (W * 3, cells[0].height * ((len(cells) + 2) // 3)))
    for i, c in enumerate(cells):
        strip.paste(c, ((i % 3) * W, (i // 3) * c.height))
    strip.save(f"{O}/sun_strip_{m}.png")
print("SHEET", sorted(os.listdir(O)))
