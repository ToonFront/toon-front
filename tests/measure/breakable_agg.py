#!/usr/bin/env python3
"""Lane breakable: sums the match measure's logs (tests/measure/breakable_match.gd, one log a match, on=1 and on=0
with the same seeds). usage: python3 tests/measure/breakable_agg.py <dir with m_<seed>_<on>.log>
Only seeds with BOTH matches count. Prints n, each mean with its standard error, the win shares with the binomial
noise, and the paired differences (on minus off) with their standard error."""
import re
import sys
from pathlib import Path
from statistics import mean, stdev

rows = {}
behind = []
stuck = [] # STUCK lines (ruling B-9: no bot stuck > 8 s), from logs of the measure from agent 5 on
breaks = {}
for log in sorted(Path(sys.argv[1]).glob("m_*_*.log")):
    text = log.read_text(errors="replace")
    m = re.search(r"^MATCH (.*)$", text, re.M)
    if not m:
        continue
    row = dict(kv.split("=", 1) for kv in m.group(1).split(" states=")[0].split())
    row["states"] = m.group(1).split(" states=")[1]
    rows[(int(row["seed"]), int(row["on"]))] = row
    behind += re.findall(r"^BEHIND (.*)$", text, re.M)
    stuck += [f"on={row['on']} {x}" for x in re.findall(r"^STUCK (.*)$", text, re.M)]
    for prop, state in re.findall(r"^BREAK seed=\d+ t=[\d.]+ prop=(\S+) state=(\d)", text, re.M):
        breaks.setdefault(prop, [0, 0])[int(state) - 1] += 1

seeds = sorted(s for (s, on) in rows if on == 1 and (s, 0) in rows)
n = len(seeds)
print(f"AGG n={n} paired seeds: {seeds}")
if n < 2:
    sys.exit(0)


def se(xs):
    return stdev(xs) / len(xs) ** 0.5 if len(xs) > 1 else 0.0


def col(on, key):
    return [float(rows[(s, on)][key]) for s in seeds]


for key in ("seconds", "flag_s_blue", "flag_s_red", "recoveries", "cover_s"):
    a, b = col(1, key), col(0, key)
    d = [x - y for x, y in zip(a, b)]
    print(f"AGG {key}: on {mean(a):.1f} +- {se(a):.1f}, off {mean(b):.1f} +- {se(b):.1f}, on - off {mean(d):+.1f} +- {se(d):.1f}")
for on in (1, 0):
    blue = sum(rows[(s, on)]["winner"] == "blue" for s in seeds)
    draw = sum(rows[(s, on)]["winner"] == "draw" for s in seeds)
    p = blue / n
    print(f"AGG wins on={on}: blue {blue}, red {n - blue - draw}, draw {draw}; blue share {p:.2f} +- {(p * (1 - p) / n) ** 0.5:.2f}")
    share = [float(rows[(s, on)]["flag_s_blue"]) / max(1.0, float(rows[(s, on)]["flag_s_blue"]) + float(rows[(s, on)]["flag_s_red"])) for s in seeds]
    print(f"AGG flag share on={on}: blue {mean(share):.3f} +- {se(share):.3f}")
same = sum(rows[(s, 1)]["winner"] == rows[(s, 0)]["winner"] for s in seeds)
print(f"AGG the same winner on and off: {same} of {n} seeds")
a = col(1, "props_broken")
first = [float(rows[(s, 1)]["first_break_s"]) for s in seeds if float(rows[(s, 1)]["first_break_s"]) >= 0]
print(f"AGG props broken a match: {mean(a):.1f} +- {se(a):.1f} of 10 (min {min(a):.0f}, max {max(a):.0f}); breaks {mean(col(1, 'breaks')):.1f}; "
      f"first break at {mean(first):.0f} s +- {se(first):.0f} (earliest {min(first):.0f} s); matches with no break: {n - len(first)}")
west = sum(v[0] + v[1] for k, v in breaks.items() if k.endswith("West"))
east = sum(v[0] + v[1] for k, v in breaks.items() if k.endswith("East"))
print(f"AGG breaks by side (all logs): West (blue's) {west}, East (red's) {east}")
for prop in sorted(breaks):
    print(f"AGG   {prop}: damaged {breaks[prop][0]}, gone {breaks[prop][1]}")
for key in ("behind_gone_strict_s", "behind_gone_still_s", "behind_gone_near_s"):
    a = col(1, key)
    print(f"AGG {key}: sum {sum(a):.1f} over {n} matches (max {max(a):.1f}); cover_s sum {sum(col(1, 'cover_s')):.0f}")
# the base rate (logs of the measure from agent 4 on): of a bot's seconds in cover WITH a live target, the share in
# which that target has a clear line to it. Cover is picked against where the threat WAS; the target moves on.
has = [s for s in seeds if "cover_seen_s" in rows[(s, 1)] and "cover_seen_s" in rows[(s, 0)]]
if has:
    def tot(on, key):
        return sum(float(rows[(s, on)][key]) for s in has)
    for on in (1, 0):
        t, sn = tot(on, "cover_target_s"), tot(on, "cover_seen_s")
        print(f"AGG seen in cover on={on}: {sn:.1f} s of {t:.1f} s with a target = {sn / max(t, 0.1):.3f} (n={len(has)} matches)")
    t, sn = tot(1, "near_target_s"), tot(1, "near_seen_s")
    print(f"AGG seen in cover within 2.5 m of a gone prop (on=1): {sn:.1f} s of {t:.1f} s = {sn / max(t, 0.1):.3f}")
gone_for = [float(re.search(r"gone_for=([\d.]+)", b).group(1)) for b in behind]
still = [b for b in behind if float(re.search(r"speed=([\d.]+)", b).group(1)) < 0.5]
if gone_for:
    print(f"AGG behind samples: {len(behind)} (0.1 s each), {len(still)} still; the prop was gone for min {min(gone_for):.1f} s, "
          f"median {sorted(gone_for)[len(gone_for) // 2]:.1f} s, max {max(gone_for):.1f} s; under 1 s: {sum(g < 1.0 for g in gone_for)}")
# B-9: a bot that wants to move and stays within 1.5 m for over 8 s
st = [(int(r["seed"]), int(r["on"]), float(r["stuck_max_s"]), int(r["stuck_over8"])) for r in rows.values() if "stuck_max_s" in r]
if st:
    for on in (1, 0):
        x = [t for t in st if t[1] == on]
        if x:
            print(f"AGG stuck on={on}: n={len(x)} matches, longest {max(t[2] for t in x):.1f} s, episodes over 8 s {sum(t[3] for t in x)}")
    for line in stuck:
        print(f"AGG   STUCK {line}")
