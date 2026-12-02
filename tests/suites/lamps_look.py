#!/usr/bin/env python3
"""Lane lamps: numbers from tests/suites/lamps_look.gd's shots. usage: lamps_look.py <dir> <light> [bars.json]
Per view and variant: median Lab L of the Marine's and the Smuggler's pixels (the id pass, eroded 2 px), of a sand ring
round them (dilate 25, minus dilate 7), its change against "base"; in the far views the teams' distance dE76 (as
tools/look/readable.py). With bars.json it checks them and exits 1 on a fail; each line prints what decided it."""
import sys, os, glob, json, numpy as np
from PIL import Image, ImageFilter
D, LIGHT = sys.argv[1], sys.argv[2]
BARS = json.load(open(sys.argv[3])) if len(sys.argv) > 3 else None
def lab(a):
    a = a.astype(float) / 255; a = np.where(a <= .04045, a / 12.92, ((a + .055) / 1.055) ** 2.4)
    x = a @ np.array([[.4124, .2126, .0193], [.3576, .7152, .1192], [.1805, .0722, .9505]]) / np.array([.95047, 1, 1.08883])
    f = np.where(x > .008856, np.cbrt(x), 7.787 * x + 16 / 116)
    return np.stack([116 * f[..., 1] - 16, 500 * (f[..., 0] - f[..., 1]), 200 * (f[..., 1] - f[..., 2])], -1)
def load(n): return np.asarray(Image.open(f"{D}/{n}.png").convert("RGB"))
def morph(a, n, op): return np.asarray(Image.fromarray((a * 255).astype("uint8")).filter(op(n))) > 0
rows = {}; masks = {}; rings = {}; marines = {}
# the base's own run-to-run spread of the far views' teams dE (the sky and sea move): 0.12 and 0.16 on two runs; 3x
APART_NOISE = 0.5
views = sorted({os.path.basename(f)[len(LIGHT) + 1:-7] for f in glob.glob(f"{D}/{LIGHT}_*_id.png")})
for v in views:
    idp = load(f"{LIGHT}_{v}_id").astype(int)
    m = np.abs(idp - (255, 0, 0)).sum(-1) < 30; s = np.abs(idp - (0, 255, 0)).sum(-1) < 30; pr = np.abs(idp - (0, 0, 255)).sum(-1) < 30
    me, se = morph(m, 5, ImageFilter.MinFilter), morph(s, 5, ImageFilter.MinFilter)
    ring = morph(m | s, 25, ImageFilter.MaxFilter) & ~morph(m | s | pr, 7, ImageFilter.MaxFilter)
    masks[v] = m | s; rings[v] = ring; marines[v] = me
    if not m.any() or not s.any():
        print(f"{LIGHT} {v}: a unit is hidden in this view (marine {int(m.sum())} px, smuggler {int(s.sum())} px): skipped"); continue
    names = sorted(os.path.basename(f)[len(LIGHT) + len(v) + 2:-4] for f in glob.glob(f"{D}/{LIGHT}_{v}_*.png"))
    for n in names:
        if n in ("id", "raw"): continue
        raw = load(f"{LIGHT}_{v}_{n}"); im = lab(raw)
        r = {"marine": float(np.median(im[me][:, 0])), "smuggler": float(np.median(im[se][:, 0])), "ground": float(np.median(im[ring][:, 0])),
             "p90": float(max(np.percentile(im[me][:, 0], 90), np.percentile(im[se][:, 0], 90))),
             "apart": float(np.linalg.norm(np.median(im[m], 0) - np.median(im[s], 0)))}
        r["raw"] = raw
        rows[(v, n)] = r
out = []
for (v, n), r in sorted(rows.items()):
    b = rows.get((v, "base"))
    d = {k: r[k] - b[k] for k in ("marine", "smuggler", "ground")} if b else {}
    same = bool(b) and np.array_equal(r["raw"], b["raw"])
    print(f"{LIGHT} {v:10s} {n:12s} L marine {r['marine']:5.1f} ({d.get('marine', 0):+5.1f}) smuggler {r['smuggler']:5.1f} ({d.get('smuggler', 0):+5.1f}) "
          f"ground {r['ground']:5.1f} ({d.get('ground', 0):+5.1f}) | teams apart dE {r['apart']:4.1f} | pixel-equal to base {same}")
    out.append({"light": LIGHT, "view": v, "variant": n, **{k: r[k] for k in ("marine", "smuggler", "ground", "apart")}, **{"d_" + k: d[k] for k in d}, "equal_base": same})
json.dump(out, open(f"{D}/{LIGHT}_numbers.json", "w"), indent=1)
fails = 0
if BARS:
    for (v, n), r in sorted(rows.items()):
        b = rows[(v, "base")]
        floor = min((rows[(w, "base")]["apart"] for (w, n2) in rows if n2 == "base" and w.endswith("far")), default=0.0)
        for rule in BARS.get("rules", []):
            if not (n == rule["variant"] and v.endswith(rule.get("views", ""))): continue
            k = rule["what"]
            if k == "lit":  # both units' L up by at least rule.min
                val = min(r["marine"] - b["marine"], r["smuggler"] - b["smuggler"]); ok = val >= rule["min"]
            elif k == "unchanged":  # the units' pixels identical to the base shot (the sky's birds and the sea move)
                val = int(np.abs(r["raw"].astype(int) - b["raw"].astype(int))[masks[v]].max()); ok = val == 0
            elif k == "apart":  # the teams stay apart at least as far as the adopted look's own at 14 m (base, least of the far views)
                val = r["apart"]; ok = val >= floor - APART_NOISE; rule = {**rule, "min": f">= {floor - APART_NOISE:.2f} (base {floor:.2f} - noise {APART_NOISE})"}
            elif k == "seen":  # the beat lights a share of the view: pixels whose colour moves dE76 > 3 against the base shot
                val = float(np.mean(np.linalg.norm(lab(r["raw"]) - lab(b["raw"]), axis=-1) > 3.0) * 100); ok = val >= rule["min"]
            elif k == "warm":  # warmth over whiteness (ruling L-LOOK1): on the units and their sand ring, the median gain in
                # Lab chroma C* minus the median gain in L, pixel by pixel against the base shot; a bleach lifts L and drops C*
                la, lb = lab(r["raw"]), lab(b["raw"]); sel = masks[v] | rings[v]
                dc = np.hypot(la[..., 1], la[..., 2])[sel] - np.hypot(lb[..., 1], lb[..., 2])[sel]; dl = (la[..., 0] - lb[..., 0])[sel]
                val = float(np.median(dc) - np.median(dl)); ok = val >= rule["min"]
                rule = {**rule, "min": f">= {rule['min']} (median dC* {np.median(dc):+.2f}, median dL {np.median(dl):+.2f})"}
            elif k == "hue":  # ruling L-LOOK2: the Marine's median hue (Lab, the angle of median a*, b*) under the flash moves no
                # more than the base's own shade -> sun change (the no-light near views): a red light pushes blue toward the enemy's red
                def hue(raw, v2):
                    la = lab(raw)[marines[v2]]; return float(np.degrees(np.arctan2(np.median(la[:, 2]), np.median(la[:, 1]))))
                def turn(x, y): return abs((x - y + 180) % 360 - 180)
                if ("sun_near", "base") not in rows or ("shade_near", "base") not in rows: continue
                ref = turn(hue(rows[("sun_near", "base")]["raw"], "sun_near"), hue(rows[("shade_near", "base")]["raw"], "shade_near"))
                val = turn(hue(r["raw"], v), hue(b["raw"], v)); ok = val <= ref
                rule = {**rule, "min": f"<= {ref:.2f} deg (the base's shade -> sun turn; marine hue {hue(b['raw'], v):.1f} -> {hue(r['raw'], v):.1f})"}
            elif k == "redpush":  # ruling L-LOOK3: a warm light must not push the Marine's blue toward the enemy's red:
                # the Marine's median a* (eroded body pixels) under the flash minus the base shot's, at most rule.max
                ma, mb = lab(r["raw"])[marines[v]], lab(b["raw"])[marines[v]]
                val = float(np.median(ma[:, 1]) - np.median(mb[:, 1])); ok = val <= rule["max"]
                rule = {**rule, "min": f"<= {rule['max']} (marine a* {np.median(mb[:, 1]):+.2f} -> {np.median(ma[:, 1]):+.2f})"}
            elif k == "ko":  # the KO ring's gold (KillMarker.COLOR) stays `margin` L above a lit unit's body (its median L)
                ko = float(lab(np.array([[[255, 209, 64]]]))[0, 0, 0]); val = max(r["marine"], r["smuggler"]); ok = val <= ko - rule["margin"]
                rule = {**rule, "min": f"<= {ko - rule['margin']:.1f} (KO gold L {ko:.1f} - {rule['margin']}); brightest tenth {b['p90']:.1f} -> {r['p90']:.1f}"}
            else: continue
            if "bar_at" in rule and LIGHT not in rule["bar_at"]:  # a bar under some light presets only, INFO under the rest (L-LOOK3)
                rule = {**rule, "info": rule.get("info") or f"a bar under {'/'.join(rule['bar_at'])} only (ruling L-LOOK3)"}
            if rule.get("info"):  # printed with its value, never a fail (ruling L-M2b: the muzzle apart at 14 m)
                print(f"INFO {LIGHT} {v} {n} {k}: {val:.2f} (would pass {rule.get('min', 0)}: {'yes' if ok else 'no'}) {rule['info']}"); continue
            fails += 0 if ok else 1
            print(f"{'PASS' if ok else 'FAIL'} {LIGHT} {v} {n} {k}: {val:.2f} (bar {rule.get('min', 0)})")
sys.exit(1 if fails else 0)
