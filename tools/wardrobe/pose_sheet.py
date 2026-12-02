#!/usr/bin/env python3
"""LOOK sheets of pose_film.gd tiles: own.png (the local player's own view) and others.png (every other view).
usage: pose_sheet.py <on_dir> <off_dir> <out_dir>   (on = props, off = props=0)"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

on, off, out = map(Path, sys.argv[1:4])
out.mkdir(parents=True, exist_ok=True)
FACTIONS, ROLES = ["marine", "smuggler"], ["boarder", "lookout", "cook", "sapper"]
font = ImageFont.load_default(16)


def sheet(cols, rows, tile, title, size):
    im = Image.new("RGB", (cols * tile[0] + 130, rows * tile[1] + 40), (24, 26, 32))
    d = ImageDraw.Draw(im)
    d.text((8, 10), title, fill="white", font=font)
    return im, d


def finish(im, name, size):
    im.thumbnail(size, Image.LANCZOS)
    im.save(out / name)
    print(name, im.size)


def own(size, name):
    states = ["stand", "run", "crouch", "ads"]
    tw, th = 440, 248
    im, d = sheet(8, 4, (tw, th), "OWN VIEW, the local player's camera, shipped build. Marine | Smuggler, columns: " + ", ".join(states), size)
    for r, role in enumerate(ROLES):
        d.text((6, 40 + r * th + th // 2), role, fill="white", font=font)
        for c, (f, s) in enumerate((f, s) for f in FACTIONS for s in states):
            p = on / f"own_{f}_{role}_{s}.png"
            if p.exists():
                im.paste(Image.open(p).convert("RGB").crop((330, 270, 1130, 720)).resize((tw, th), Image.LANCZOS), (130 + c * tw, 40 + r * th))
    finish(im, name, size)


def others(size, name, pose_frames):
    """one row a figure; each pose shows props ON above, props OFF below in alternating tile pairs"""
    tile = 150
    cols = len(pose_frames) * 2
    im, d = sheet(cols, 8, (tile, tile), "OTHER VIEWS: shipped prop ON | props OFF, per pose: " + ", ".join(f"{p}@{n}" for p, n in pose_frames), size)
    for r, (f, role) in enumerate((f, role) for f in FACTIONS for role in ROLES):
        d.text((6, 40 + r * tile + 60), f"{f}\n{role}", fill="white", font=font)
        for c, (pose, n) in enumerate(pose_frames):
            for k, src in enumerate((on, off)):
                p = src / f"{f}_{role}_{pose}_{n:03d}.png"
                if p.exists():
                    im.paste(Image.open(p).convert("RGB").resize((tile, tile), Image.LANCZOS), (130 + (c * 2 + k) * tile, 40 + r * tile))
    finish(im, name, size)


POSES = [("stand", 39), ("run", 30), ("knock_back", 12), ("roll", 6), ("roll", 12), ("mantle", 9), ("death", 110), ("death_r", 110)]
for tag, size in (("1920x1080", (1920, 1080)), ("1366x768", (1366, 768))):
    own(size, f"step1_own_{tag}.png")
    others(size, f"step1_others_{tag}.png", POSES)
