#!/usr/bin/env python3
"""Lane vfx: the contact sheets and the table of tools/vfx_strip.gd.

  vfx_strip.py <strips dir> <look dir> <label>            one sheet a group: 6 tiles a row, frame number and numbers
  vfx_strip.py <strips dir> <look dir> <label> --ab       the same with the effect-off frame (B) below each frozen A
  vfx_strip.py <strips dir> <look dir> <label> --ladder   one sheet, the first of each of the 6 ladder families
  vfx_strip.py <strips dir> --table                       markdown: one row an effect

Reads <dir>/<id>_<k>.png, the "VFX {json}" lines of the numbers and cost logs. Frame numbers come from OFFSETS in
the numbers lines; an effect with no numbers line shows its tile without numbers.
"""
import glob
import json
import os
import re
import statistics
import sys

from PIL import Image, ImageDraw, ImageFont

GROUPS = {
    "shots": ["shot_pug_pistol", "shot_peashooter_smg", "shot_blunderbuss", "shot_long_rifle", "shot_keg_mortar",
              "shot_rifle_incoming", "shot_blazing"],
    "hits": ["hit_body_10m", "hit_head_10m", "hit_body_rifle_30m", "hit_pellets_6m", "hit_world", "hit_blocked",
             "hit_water", "hit_taken"],
    "kos_booms": ["ko_long_rifle", "ko_blunderbuss", "ko_peashooter_smg", "ko_head", "boom_mortar", "boom_mine",
                  "boom_cart", "burning_body"],
    "cook_boarder": ["cook_pot_start", "cook_pot_end", "cook_pot_mate", "cook_bandage", "cook_pepper",
                     "boarder_grapnel", "boarder_barge", "boarder_party"],
    "lookout_sapper": ["lookout_spyglass", "lookout_bell", "lookout_flare", "sapper_sandbags", "sapper_mine_set",
                       "sapper_barrel"],
}
LADDER = ["shot_long_rifle", "hit_body_rifle_30m", "cook_pot_start", "boom_mine", "cook_pepper", "boarder_grapnel"]
TW, TH, PAD, CAP = 380, 214, 4, 42


def rows(src):
    """(id, k) -> measured line, (id, frame) -> first-frame runs, id -> [(gpu on, off), ...], (id, k) -> dark runs"""
    by_k, by_frame, cost, dark = {}, {}, {}, {}
    for log in sorted(glob.glob(os.path.join(src, "*.log"))):
        name = os.path.basename(log)
        for line in open(log, errors="replace"):
            if not line.startswith("VFX {"):
                continue
            m = json.loads(line[4:])
            if name.startswith("cost"):
                cost.setdefault(m["id"], []).append(m["gpu_with_without"])
            elif "_dark_" in name:
                dark[(m["id"], m["k"])] = m
            elif re.search(r"_fr[1-9]", name):
                by_frame[(m["id"], m["frame"])] = m
            else:
                by_k[(m["id"], m["k"])] = m
    return by_k, by_frame, cost, dark


def font(size):
    for path in ("/usr/share/fonts/google-noto-vf/NotoSansMono[wght].ttf", "/usr/share/fonts/liberation-mono-fonts/LiberationMono-Regular.ttf"):
        if os.path.exists(path):
            return ImageFont.truetype(path, size)
    return ImageFont.load_default(size)


def pct(v):
    return "%.2f%%" % (v * 100.0)


def sheet(src, dest, label, group, ids, by_k, ab):
    ids = [i for i in ids if os.path.exists(os.path.join(src, i + "_1.png"))]
    if not ids:
        return
    step = (TH * (2 if ab else 1)) + CAP + PAD
    img = Image.new("RGB", (6 * (TW + PAD) + PAD, len(ids) * step + 30), "#14181f")
    d = ImageDraw.Draw(img)
    big, small = font(17), font(13)
    d.text((8, 5), "vfx %s  %s  (screen = share of the whole screen, HUD off; cover = share of the foe's pixels)" % (group, label), "#ffffff", font=big)
    for n, i in enumerate(ids):
        y = 30 + n * step
        for k in range(6):
            x = PAD + k * (TW + PAD)
            m = by_k.get((i, k))
            for part, suffix in enumerate(["_a", "_b"] if ab else [""]):
                path = os.path.join(src, "%s_%d%s.png" % (i, k, suffix))
                if os.path.exists(path):
                    tile = Image.open(path).convert("RGB")
                    tile.thumbnail((TW, TH), Image.LANCZOS)
                    img.paste(tile, (x, y + part * TH))
            cy = y + TH * (2 if ab else 1) + 2
            head = i if k == 0 else ("f%d" % m["frame"] if m else "-")
            d.text((x + 2, cy), head + ("  before" if k == 0 else ""), "#ffd25e" if k == 0 else "#ffffff", font=big if k == 0 else small)
            if m:
                cover = "" if m["cover"] < 0 else "  cover " + pct(m["cover"])
                d.text((x + 44, cy), "screen %s  white %s" % (pct(m["changed"]), pct(m["bright"])), "#c8d2e0", font=small)
                d.text((x + 2, cy + 18), "draws +%d%s" % (m["draws"], cover), "#ff8a80" if m["cover"] > 0.10 else "#c8d2e0", font=small)
    path = os.path.join(dest, "%s_%s%s.png" % (label, group, "_ab" if ab else ""))
    img.save(path)
    print(path, img.size)


def table(src):
    by_k, by_frame, cost, dark = rows(src)
    print("| effect | first frame | frames seen at | peak screen | drawn only | peak white | peak foe cover | drawn only | peak draws | GPU ms on, off |")
    print("|---|---|---|---|---|---|---|---|---|---|")
    for ids in GROUPS.values():
        for i in ids:
            got = [by_k[(i, k)] for k in range(1, 6) if (i, k) in by_k]
            if not got:
                continue
            first = next((f for f in (1, 2, 3) if by_frame.get((i, f), {}).get("changed", 0) > 0.0002), None)
            seen = [str(m["frame"]) for m in got if m["changed"] > 0.0002]
            c = [m["cover"] for m in got if m["cover"] >= 0]
            gpu = "; ".join("%.2f, %.2f" % tuple(g) for g in cost.get(i, []))
            dg = [dark[(i, k)] for k in range(1, 6) if (i, k) in dark]
            dc = [m["cover"] for m in dg if m["cover"] >= 0]
            print("| %s | %s | %s | %s | %s | %s | %s | %s | %d | %s |" % (
                i, first or ">3", " ".join(seen) or "none", pct(max(m["changed"] for m in got)),
                pct(max(m["changed"] for m in dg)) if dg else "", pct(max(m["bright"] for m in got)),
                pct(max(c)) if c else "-", pct(max(dc)) if dc else "-", max(m["draws"] for m in got), gpu))
    noise = [a - b for g in cost.values() for a, b in g]
    if noise:
        print("\nGPU delta over %d readings: median %.3f ms, min %.3f, max %.3f" % (len(noise), statistics.median(noise), min(noise), max(noise)))


if __name__ == "__main__":
    if "--table" in sys.argv:
        table(sys.argv[1])
    else:
        src, dest, label = sys.argv[1:4]
        os.makedirs(dest, exist_ok=True)
        measured = rows(src)[0]
        for g, members in ({"ladder": LADDER} if "--ladder" in sys.argv else GROUPS).items():
            sheet(src, dest, label, g, members, measured, "--ab" in sys.argv)
