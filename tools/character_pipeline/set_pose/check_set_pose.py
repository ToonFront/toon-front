#!/usr/bin/env python3
"""Checks a rebuilt clip (rebuild.py) against the clip it came from and the saved key. Exit = failed checks.
usage: check_set_pose.py <in.glb> <key.json> <out.glb> [--window 6] [--posed posed.json --read read.json]
  key      every keyed bone within KEY_DEG of the saved rotation at the key's frame (the input clip must miss it)
  blender  (--posed/--read, headless.py) Blender's own pose of the rebuilt file is the pose that was saved, KEY_DEG
  seam     the loop seam is no wider than the input's + SEAM_DEG (merge_mixamo.py reports a seam over 0.05 deg)
  feet     planted: an ankle within ANKLE_M of the input clip's, and the lowest foot bone within FOOT_BAND_M of the
           input's (the clips suite's band), for every leg the key does not turn, on every frame. Subject ran: the same
           rebuild without planting (rebuilt here) moves an ankle further than ANKLE_M
  outside  at every whole frame outside the window the stored keys are the input's, bit for bit, and between two such
           frames (half frames) every channel plays within PLAY_EPS of it (a 2-key channel gets more keys on its line)
  others   the input's buffer is a prefix of the output's; the other clips, meshes, skins and nodes are unchanged"""
import argparse
import json
import sys

import numpy as np

from core import LEGS, Clip, Glb, angle_deg, mquat, rebuild

KEY_DEG, SEAM_DEG, ANKLE_M, FOOT_BAND_M, PLAY_EPS = 1.0, 0.05, 0.005, 0.03, 1e-6
ap = argparse.ArgumentParser()
ap.add_argument("src"), ap.add_argument("key"), ap.add_argument("dst")
ap.add_argument("--window", type=int, default=6)
ap.add_argument("--posed")
ap.add_argument("--read")
a = ap.parse_args()
key = json.load(open(a.key))
A, B = Clip(Glb(a.src), key["clip"], key["fps"]), Clip(Glb(a.dst), key["clip"], key["fps"])
fails = 0


def check(label, ok, detail):
    global fails
    fails += not ok
    print(f"{'PASS' if ok else 'FAIL'}  setpose: {key['clip']} {label}   [{detail}]")


f0 = key["frame"]
off = lambda c: max((angle_deg(q, c.over[f0][c.node[n]]["rotation"]), n) for n, q in key["bones"].items())
check(f"passes through the key at frame {f0} within {KEY_DEG} deg", off(B)[0] <= KEY_DEG < off(A)[0],
      "worst %.3f deg at %s; the input clip %.1f deg at %s; %d bones" % (*off(B), *off(A), len(key["bones"])))
if a.posed and a.read:
    posed, read = json.load(open(a.posed)), json.load(open(a.read))
    q = lambda m: mquat(np.array(m)[:3, :3] / np.linalg.norm(np.array(m)[:3, :3], axis=0))
    skip = {b for l in LEGS for b in l} | {l[2].replace("Foot", "ToeBase") for l in LEGS}   # the planting turns these
    bones = [n for n in posed if n.startswith("mixamorig:") and n not in skip and "Toe" not in n]
    worst = max((angle_deg(q(posed[n]), q(read[n])), n) for n in bones)
    check(f"Blender plays the saved pose back within {KEY_DEG} deg", worst[0] <= KEY_DEG and len(bones) > 15,
          "worst %.3f deg at %s of %d bones (legs left out: planted)" % (*worst, len(bones)))
sa, sb = A.seam(), B.seam()
check("the loop seam is no wider", sb[0] <= sa[0] + SEAM_DEG, "%.3f deg at %s, input %.3f deg; %s" % (*sb, sa[0], "a loop" if A.loop else "a one-shot"))
legs = [l for l in LEGS if not any(b in key["bones"] for b in l)]
feet = [p for l in legs for p in (l[2], l[2].replace("Foot", "ToeBase"))]


def drift(over):
    ankle, low = 0.0, 0.0
    for f in A.frames:
        wa, wb = A.worlds(A.over[f]), A.worlds(over[f])
        ankle = max([ankle] + [float(np.linalg.norm(wa(l[2])[:3, 3] - wb(l[2])[:3, 3])) for l in legs])
        low = max(low, abs(min(wa(p)[1, 3] for p in feet) - min(wb(p)[1, 3] for p in feet)))
    return ankle, low


loose = {f: {i: dict(v) for i, v in A.over[f].items()} for f in A.frames}
for f, per in rebuild(A, key, a.window, plant=False).items():
    for i, r in per.items():
        loose[f][i]["rotation"] = r
bare, held = drift(loose), drift(B.over)
check("the feet stay planted: ankles within %.0f mm, lowest foot bone within %.0f mm" % (ANKLE_M * 1e3, FOOT_BAND_M * 1e3),
      bool(legs) and held[0] <= ANKLE_M and held[1] <= FOOT_BAND_M and bare[0] > ANKLE_M,
      "ankle %.2f mm, lowest %.2f mm over %d frames; without planting %.1f mm, %.1f mm; %d legs" % (held[0] * 1e3, held[1] * 1e3, len(A.frames), bare[0] * 1e3, bare[1] * 1e3, len(legs)))
outside = [f for f in A.frames if A.weight(f, f0, a.window) <= 0.0]
worst, keys, wrong = 0.0, 0, 0
for t in [(f + 0.5) / A.fps for f in outside if f + 1 in outside]:
    ra, rb = A.g.sample(A.name, t), B.g.sample(B.name, t)
    worst = max([worst] + [float(np.abs(ra[i][p] - rb[i][p]).max()) for i in ra for p in ra[i]])


def stored(c):
    """{(node, path, frame): the key's value} of the clip's channels"""
    out = {}
    for ch in c.g.anims[c.name]["channels"]:
        s = c.g.anims[c.name]["samplers"][ch["sampler"]]
        for t, v in zip(c.g.accessor(s["input"])[:, 0], c.g.accessor(s["output"])):
            out[(ch["target"]["node"], ch["target"]["path"], int(round(t * c.fps)))] = (t, tuple(v))
    return out


ka, kb = stored(A), stored(B)
for k, v in ka.items():
    if k[2] in outside:
        keys += 1
        wrong += kb.get(k) != v
check("every frame outside the window is identical", keys > 0 and wrong == 0 and worst <= PLAY_EPS and len(outside) < len(A.frames),
      "%d of %d stored keys differ on %d outside frames of %d (window %d each side); between frames the largest difference %.1e" % (wrong, keys, len(outside), len(A.frames), a.window - 1, worst))
n = A.g.json["buffers"][0]["byteLength"]
same = [k for k in A.g.json if k not in ("buffers", "bufferViews", "accessors", "animations") and A.g.json[k] != B.g.json.get(k)]
clips = [x for x, y in zip(A.g.json["animations"], B.g.json["animations"]) if x["name"] != A.name and x != y]
kept = all(B.g.json[k][:len(A.g.json[k])] == A.g.json[k] for k in ("bufferViews", "accessors"))
check("nothing else in the file changed", A.g.bin[:n] == B.g.bin[:n] and not same and not clips and kept,
      "%d bytes of the input's buffer kept, %d other clips, changed keys %s" % (n, len(A.g.json["animations"]) - 1, same))
step = lambda c: max(angle_deg(c.over[f][i]["rotation"], c.over[f + 1][i]["rotation"]) for f in c.frames[:-1] for i in c.over[f] if "rotation" in c.over[f][i])
print("METRIC setpose largest turn of a bone in one frame: %.2f deg, input %.2f deg" % (step(B), step(A)))
sys.exit(fails)
