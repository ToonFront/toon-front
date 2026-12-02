"""Cloud shade readability bar, main's ruling S-R1 (lane sky, 2026-12-01). Reads the look shots of
tools/sky/look_cloud.gd and prints a PASS or FAIL line a bar; exit 1 on any FAIL.
  python3 tools/sky/cloud_readable.py <light> <shipped variant> <shots dir> [<repeat dir> ...]
For each view (sun_near, shade_near, sun_far, shade_far) and team (Marine, Smuggler):
- the unit against the ground (dE76 of medians, unit pixels vs a ring of ground round it) under the SHIPPED cloud
  variant is >= the clear-sky value of the SAME view minus the probe's noise;
- teams apart (dE) under the shipped cloud is >= clear sky's in the same view minus the probe's measured spread
  of this light (no 2 dE floor; main's ruling S-R2, 2026-12-01: strict >= fails at every cloud level by -0.0 to
  -0.3 dE, inside the probe's own spread);
- the probe ran: each id mask holds both units (an empty mask was the dusk nan), and the cloud is there (the ground
  of the sun_far view is 2 % darker or more under the shipped variant).
Noise: the spread (max - min) of every clear value of this light (unit-vs-ground and teams apart; S-R2) over
the repeat dirs (each a separate staging run); for unit-vs-ground, if under 2 dE, 2 is used. With one dir only, 2 is used and the line says so. Every variant in the dir is printed as info.
"""
import os, sys, glob
import numpy as np
from PIL import Image, ImageFilter

L, SHIP, *DIRS = sys.argv[1:]
VIEWS = ("sun_near", "shade_near", "sun_far", "shade_far")
MIN_PX = 200


def lab(a):
    a = a.astype(float) / 255
    a = np.where(a <= .04045, a / 12.92, ((a + .055) / 1.055) ** 2.4)
    x = a @ np.array([[.4124, .2126, .0193], [.3576, .7152, .1192], [.1805, .0722, .9505]]) / np.array([.95047, 1, 1.08883])
    f = np.where(x > .008856, np.cbrt(x), 7.787 * x + 16 / 116)
    return np.stack([116 * f[..., 1] - 16, 500 * (f[..., 0] - f[..., 1]), 200 * (f[..., 1] - f[..., 2])], -1)


def load(d, n):
    return np.asarray(Image.open(f"{d}/{n}.png").convert("RGB"))


def dil(a, n):
    return np.asarray(Image.fromarray((a * 255).astype("uint8")).filter(ImageFilter.MaxFilter(n))) > 0


def score(d, L=L):
    """{(view, variant): {"marine", "smuggler", "apart"}}, {view: (marine px, smuggler px)}"""
    rows, px = {}, {}
    for v in VIEWS:
        idp = load(d, f"{L}_{v}_id").astype(int)
        m = np.abs(idp - (255, 0, 0)).sum(-1) < 30
        s = np.abs(idp - (0, 255, 0)).sum(-1) < 30
        px[v] = (int(m.sum()), int(s.sum()))
        if min(px[v]) < MIN_PX:
            continue
        rings = [dil(a, 25) & ~dil(a, 7) & ~dil(b, 7) for a, b in ((m, s), (s, m))]
        for f in sorted(glob.glob(f"{d}/{L}_{v}_*.png")):
            n = os.path.basename(f)[len(L) + len(v) + 2:-4]
            if n in ("id", "raw"):
                continue
            im = lab(load(d, f"{L}_{v}_{n}"))
            de = [float(np.linalg.norm(np.median(im[a], 0) - np.median(im[r], 0))) for a, r in ((m, rings[0]), (s, rings[1]))]
            rows[(v, n)] = {"marine": de[0], "smuggler": de[1], "apart": float(np.linalg.norm(np.median(im[m], 0) - np.median(im[s], 0)))}
    return rows, px


fails = 0


def bar(label, ok, detail=""):
    global fails
    fails += 0 if ok else 1
    print(f"{'PASS' if ok else 'FAIL'} {L} {label}" + (f"   [{detail}]" if detail else ""))


runs = [score(d) for d in DIRS]
rows, px = runs[0]
for v in VIEWS:
    bar(f"{v}: the id mask holds both units (>= {MIN_PX} px)", min(px[v]) >= MIN_PX, f"marine {px[v][0]} px, smuggler {px[v][1]} px")

spread = 0.0
for v in VIEWS:
    for t in ("marine", "smuggler", "apart"):
        vals = [r[0][(v, "clear")][t] for r in runs if (v, "clear") in r[0]]
        if len(vals) > 1:
            spread = max(spread, max(vals) - min(vals))
noise = max(spread, 2.0)
print(f"NOISE {L} clear spread over {len(runs)} staging runs: {spread:.2f} dE -> unit-vs-ground allowance {noise:.2f}, teams apart allowance {spread:.2f}" + ("" if len(runs) > 1 else " (one run: no spread)"))

for (v, n), r in sorted(rows.items()):
    c = rows.get((v, "clear"))
    if c and n != "clear":
        print(f"INFO {L} {v:10s} {n:9s} marine {r['marine']:5.1f} ({r['marine'] - c['marine']:+5.1f})  smuggler {r['smuggler']:5.1f} ({r['smuggler'] - c['smuggler']:+5.1f})  apart {r['apart']:5.1f} ({r['apart'] - c['apart']:+5.1f})")

for v in VIEWS:
    c, r = rows.get((v, "clear")), rows.get((v, SHIP))
    if c is None or r is None:
        bar(f"{v} {SHIP}: rows exist", False, "missing")
        continue
    for t in ("marine", "smuggler"):
        bar(f"{v} {SHIP}: {t} against the ground dE {r[t]:.1f} >= clear {c[t]:.1f} - {noise:.1f}", r[t] >= c[t] - noise)
    bar(f"{v} {SHIP}: teams apart dE {r['apart']:.2f} >= clear {c['apart']:.2f} - {spread:.2f}", r["apart"] >= c["apart"] - spread)


def ground_l(name):
    a = np.asarray(Image.open(os.path.join(DIRS[0], f"{L}_sun_far_{name}.png")).convert("L"), dtype=float)
    return a[int(a.shape[0] * 0.75):, :].mean()  # the bottom quarter: ground before the units


g0, g1 = ground_l("clear"), ground_l(SHIP)
bar(f"sun_far: the cloud is there, the ground is 2 % darker or more under {SHIP}", g1 <= g0 * 0.98, f"luma {g0:.1f} -> {g1:.1f} ({(1 - g1 / g0) * 100:.1f} %)")
sys.exit(1 if fails else 0)
