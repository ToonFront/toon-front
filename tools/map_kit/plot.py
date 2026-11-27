#!/usr/bin/env python3
"""Top-down plot of a map from tools/map_kit/probe.gd's JSON: read it before you run a check.

usage: python3 tools/map_kit/plot.py probe.json out.png [scale_px_per_m=7]

What it draws:
  ground shaded by height (contours every metre), sea below sea level, the walls (bounds) as a black frame;
  walkable navmesh cells as a light dot grid, cells NOT reachable from both camps in magenta;
  collider footprints: buildings orange, other cover grey, mirrored names share a colour;
  capture circles in green with the flag letter and the building each flag sees (red ring = sees none);
  camps as blue/red squares with their radius; the flank lanes as dashed lines;
  the test suites' spots in red hatching (blocked ones as black crosses); bot routes as thin lines;
  ambient zones as faint named circles.
"""
import json
import sys

from PIL import Image, ImageDraw

data = json.load(open(sys.argv[1]))
K = float(sys.argv[3]) if len(sys.argv) > 3 else 7.0
mx0, mz0, mx1, mz1 = data["mesh"]
pad = 2
W, H = int((mx1 - mx0 + 2 * pad) * K), int((mz1 - mz0 + 2 * pad) * K) + 40
im = Image.new("RGB", (W, H), "white")
g = ImageDraw.Draw(im, "RGBA")


def P(x, z):
    return ((x - mx0 + pad) * K, (z - mz0 + pad) * K)


def rect(x0, z0, x1, z1, **kw):
    g.rectangle([P(x0, z0), P(x1, z1)], **kw)


# ground by height
sea = data["sea_level"]
hs = data["heights"]
for iz, row in enumerate(hs):
    for ix, h in enumerate(row):
        x, z = mx0 + ix * 2, mz0 + iz * 2
        if h < sea:
            col = (120, 170, 210)
        else:
            t = max(0.0, min(1.0, h / 12.0))
            col = (int(235 - 90 * t), int(225 - 70 * t), int(200 - 90 * t))
            if int(h) != int(row[ix - 1] if ix else h) or (iz and int(h) != int(hs[iz - 1][ix])):
                col = tuple(c - 35 for c in col)   # a contour every metre
        rect(x - 1, z - 1, x + 1, z + 1, fill=col)
bx0, bz0, bx1, bz1 = data["bounds"]
rect(bx0, bz0, bx1, bz1, outline="black", width=2)
for x, z in data["walkable"]:
    g.point(P(x, z), fill=(90, 120, 90))
for x, z in data["islands"]:
    rect(x - 0.8, z - 0.8, x + 0.8, z + 0.8, fill=(220, 0, 220))
# routes
for route in data["routes"]:
    if len(route) > 1:
        g.line([P(x, z) for x, z in route], fill=(60, 60, 200, 110), width=1)
# lanes
for lz in (data["flank_lane_z"], -data["flank_lane_z"]):
    for x in range(int(bx0), int(bx1), 4):
        g.line([P(x, lz), P(x + 2, lz)], fill=(70, 70, 200), width=2)
# zones
for name, x, z, r in data["zones"]:
    g.ellipse([P(x - r, z - r), P(x + r, z + r)], outline=(150, 150, 220, 90))
    g.text(P(x - r * 0.5, z - r * 0.8), name, fill=(120, 120, 200))
# test spots
for x0, z0, x1, z1 in data["spots"]:
    rect(x0, z0, x1, z1, fill=(255, 120, 120, 90), outline=(220, 60, 60))
# footprints
for r in data["footprints"]:
    if r["scene"] in ("", None) and r["name"] in ("Slab",):
        continue
    fill = (240, 160, 60) if r["building"] else (175, 175, 175)
    rect(r["x0"], r["z0"], r["x1"], r["z1"], fill=fill, outline="black")
    if (r["x1"] - r["x0"]) * (r["z1"] - r["z0"]) > 5 or r["building"]:
        g.text(P(r["x0"], r["z1"] + 0.2), r["name"].replace("West", "").replace("East", "")[:14], fill="black")
for s in data["blocked_spots"]:
    try:
        xs, zs = s.split(")")[0].strip("(").split(",")
        x, z = float(xs), float(zs)
        g.line([P(x - 0.8, z - 0.8), P(x + 0.8, z + 0.8)], fill="black", width=3)
        g.line([P(x - 0.8, z + 0.8), P(x + 0.8, z - 0.8)], fill="black", width=3)
    except ValueError:
        pass
# flags and camps
for f in data["flags"]:
    x, z, r = f["x"], f["z"], f["radius"]
    seen = f["sees"] != ""
    g.ellipse([P(x - r, z - r), P(x + r, z + r)], outline=(0, 150, 0) if seen else (220, 0, 0), width=3)
    g.text(P(x - 0.6, z - 1.2), f["short"], fill=(0, 110, 0))
    g.text(P(x - r, z + r + 0.4), "%s (sees %s %.0f m)" % (f["name"], f["sees"].replace("West", "").replace("East", "") or "NO BUILDING", f["sees_m"]), fill=(0, 100, 0))
for (x, z), col in zip(data["camps"], ((40, 70, 220), (220, 50, 40))):
    r = data["camp_radius"]
    g.rectangle([P(x - 1, z - 1), P(x + 1, z + 1)], fill=col)
    g.ellipse([P(x - r, z - r), P(x + r, z + r)], outline=col, width=2)
g.text((8, H - 32), "%s: %.0f x %.0f m, %.0f m2 a player at 5 v 5, %d footprints, %d walkable 2 m cells, %d not reachable" % (
    data["name"], bx1 - bx0, bz1 - bz0, data["area_per_player"], len(data["footprints"]), len(data["walkable"]), len(data["islands"])), fill="black")
im.save(sys.argv[2])
print("PLOT", sys.argv[2])
