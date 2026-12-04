#!/usr/bin/env python3
"""Lane breakable: the A/B of the N-stage props against the old 3-state props (spec v1 step 4).
Reads OUT of gh_batch.sh: h_<seed>.log (head, N stages) and b_<seed>.log (base e0736a5, 3 states), one match each, the
same seed in both arms (both played on GitHub; a GitHub match equals only another GitHub match).
usage: python3 tests/measure/breakable_ab_agg.py <OUT> [--sigma-bar 2]
Only seeds with BOTH arms count. Prints n, each metric as head and base mean +- standard error, the paired difference
head - base with its standard error and z, the blue share with binomial noise, the breaks per stage, time to the first
ruin (base: first 'gone' step), STUCK lines. |z| < 2 on a fairness metric = no measured difference."""
import re
import sys
from pathlib import Path
from statistics import mean, stdev

out = Path(sys.argv[1])
rows = {}   # (arm, seed) -> dict
steps = {}  # (arm, seed) -> [(t, prop, state)]
stuck = {"h": [], "b": []}


def parse(arm: str, log: Path):
    text = log.read_text(errors="replace")
    m = re.search(r"^MATCH (.*)$", text, re.M)
    if not m:
        return
    row = dict(kv.split("=", 1) for kv in m.group(1).split(" states=")[0].split())
    seed = int(row["seed"])
    rows[(arm, seed)] = row
    steps[(arm, seed)] = [(float(t), p, int(s)) for t, p, s in re.findall(r"^BREAK seed=\d+ t=([\d.]+) prop=(\S+) state=(\d)", text, re.M)]
    stuck[arm] += [f"seed={seed} {x}" for x in re.findall(r"^STUCK (.*)$", text, re.M)]


for arm in ("h", "b"):
    for log in sorted(out.glob(f"{arm}_*.log")):
        parse(arm, log)
seeds = sorted(s for (a, s) in rows if a == "h" and ("b", s) in rows)
n = len(seeds)
print(f"AB n={n} paired seeds ({min(seeds) if seeds else 0}..{max(seeds) if seeds else 0}); head only {sum(1 for (a, s) in rows if a == 'h') - n}, base only {sum(1 for (a, s) in rows if a == 'b') - n}")
if n < 2:
    sys.exit(0)


def se(xs):
    return stdev(xs) / len(xs) ** 0.5 if len(xs) > 1 else 0.0


def ruins(arm, s):
    """props that reached the last stage: head S4 (state 4), base 'gone' (state 2)."""
    last = 4 if arm == "h" else 2
    return [t for t, _p, st in steps[(arm, s)] if st == last]


def metric(name, fn):
    a = [fn("h", s) for s in seeds]
    b = [fn("b", s) for s in seeds]
    ok = [(x, y) for x, y in zip(a, b) if x is not None and y is not None]
    d = [x - y for x, y in ok]
    z = mean(d) / se(d) if len(d) > 1 and se(d) > 0 else 0.0
    ha, hb = [x for x in a if x is not None], [y for y in b if y is not None]
    if not ha or not hb or not d:
        print(f"AB {name}: head n={len(ha)}, base n={len(hb)}: no pair to compare")
        return
    print(f"AB {name}: head {mean(ha):.2f} +- {se(ha):.2f}, base {mean(hb):.2f} +- {se(hb):.2f}, head - base {mean(d):+.2f} +- {se(d):.2f} (z {z:+.1f}, n={len(d)})")


def f(key):
    return lambda arm, s: float(rows[(arm, s)][key])


metric("match seconds", f("seconds"))
metric("flag_s_blue", f("flag_s_blue"))
metric("flag_s_red", f("flag_s_red"))
metric("blue tickets", f("blue_tickets"))
metric("red tickets", f("red_tickets"))
metric("flag share blue", lambda arm, s: float(rows[(arm, s)]["flag_s_blue"]) / max(1.0, float(rows[(arm, s)]["flag_s_blue"]) + float(rows[(arm, s)]["flag_s_red"])))
metric("bot recoveries", f("recoveries"))
metric("cover_s", f("cover_s"))
metric("behind a ruin, strict s", f("behind_gone_strict_s"))
metric("behind a ruin, still s", f("behind_gone_still_s"))
metric("behind a ruin, near s", f("behind_gone_near_s"))
metric("steps (breaks) a match", lambda arm, s: float(len(steps[(arm, s)])))
metric("ruins a match (of 10)", lambda arm, s: float(len(ruins(arm, s))))
metric("props touched a match", f("props_broken"))
metric("time to first ruin s (matches with one)", lambda arm, s: min(ruins(arm, s)) if ruins(arm, s) else None)
metric("time to first step s (matches with one)", lambda arm, s: min(t for t, _p, _s in steps[(arm, s)]) if steps[(arm, s)] else None)
metric("stuck_max_s", f("stuck_max_s"))
metric("stuck episodes over 8 s", f("stuck_over8"))
for arm, label in (("h", "head"), ("b", "base")):
    blue = sum(rows[(arm, s)]["winner"] == "blue" for s in seeds)
    draw = sum(rows[(arm, s)]["winner"] == "draw" for s in seeds)
    p = blue / n
    print(f"AB wins {label}: blue {blue}, red {n - blue - draw}, draw {draw}; blue share {p:.3f} +- {(p * (1 - p) / n) ** 0.5:.3f}")
same = sum(rows[("h", s)]["winner"] == rows[("b", s)]["winner"] for s in seeds)
print(f"AB the same winner in both arms: {same} of {n} seeds (chaotic sims: the arms diverge once a prop differs)")
# breaks per match per stage
print("AB steps into each stage a match (mean over matches):")
for arm, label, names in (("h", "head", {1: "S1", 2: "S2", 3: "S3", 4: "S4 ruin"}), ("b", "base", {1: "damaged", 2: "gone"})):
    for st, nm in names.items():
        xs = [sum(1 for _t, _p, k in steps[(arm, s)] if k == st) for s in seeds]
        print(f"AB   {label} {nm}: {mean(xs):.2f} +- {se(xs):.2f}")
hs = {}
for s in seeds:
    for _t, p, k in steps[("h", s)]:
        hs.setdefault(p, [0, 0, 0, 0])[k - 1] += 1
for p in sorted(hs):
    print(f"AB   head {p}: S1 {hs[p][0]} S2 {hs[p][1]} S3 {hs[p][2]} ruin {hs[p][3]} (all {n} matches)")
for arm, label in (("h", "head"), ("b", "base")):
    over = sum(int(rows[(arm, s)]["stuck_over8"]) for s in seeds)
    print(f"AB stuck {label}: matches {n}, episodes over 8 s {over}, longest {max(float(rows[(arm, s)]['stuck_max_s']) for s in seeds):.1f} s; STUCK lines {len(stuck[arm])}")
    for line in stuck[arm][:10]:
        print(f"AB   STUCK {label} {line}")
