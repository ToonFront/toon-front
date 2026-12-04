#!/usr/bin/env python3
"""Lane breakable: per blast-power level, the sums of the match logs written by breakable_power_gen.py's todo.
usage: python3 tests/measure/breakable_power_agg.py <dir with p<level>_<seed>.log and off_<seed>.log>
Every mean has its standard error (n matches). Tool of a break = the radius of the blast (mine 3.0, mortar 3.5, barrel 1.2).
A level's damaged and gone steps both count as a break (a prop goes whole -> damaged -> gone: up to 2 a prop)."""
import re
import sys
from pathlib import Path
from statistics import mean, stdev

TOOL = {3.0: "mine", 3.5: "mortar", 1.2: "barrel"}
NAMES = {"p050": "0.5x (50)", "p100": "1.0x (100, shipped)", "p150": "1.5x (150)", "p200": "2.0x (200)", "off": "off (no breakables)"}


def se(xs):
    return stdev(xs) / len(xs) ** 0.5 if len(xs) > 1 else 0.0


def ms(xs, f="{:.2f}"):
    return (f + " +- " + f).format(mean(xs), se(xs)) if xs else "n/a"


groups = {}
for log in sorted(Path(sys.argv[1]).glob("*_*.log")):
    key = log.name.split("_")[0]
    text = log.read_text(errors="replace")
    m = re.search(r"^MATCH (.*)$", text, re.M)
    if not m or key not in NAMES:
        groups.setdefault(key, {"bad": 0, "rows": []})["bad"] += 1
        continue
    row = dict(kv.split("=", 1) for kv in m.group(1).split(" states=")[0].split())
    row["tools"] = {"mine": 0, "mortar": 0, "barrel": 0, "?": 0}
    row["gone_by"] = {"mine": 0, "mortar": 0, "barrel": 0, "?": 0}
    for st, r in re.findall(r"^BREAK seed=\d+ t=[\d.]+ prop=\S+ state=(\d) radius=([\d.]+)", text, re.M):
        t = TOOL.get(round(float(r), 1), "?")
        row["tools"][t] += 1
        row["gone_by"][t] += int(st == "2")
    row["stuck_lines"] = len(re.findall(r"^STUCK ", text, re.M))
    row["stuck_near"] = re.findall(r"^STUCK .*near_prop=(\S+)", text, re.M)
    groups.setdefault(key, {"bad": 0, "rows": []})["rows"].append(row)

base = None
for key in ("p050", "p100", "p150", "p200", "off"):
    g = groups.get(key)
    if not g or not g["rows"]:
        print(f"{key}: no matches" + (f" ({g['bad']} without a MATCH line)" if g else ""))
        continue
    rows = g["rows"]
    n = len(rows)
    f = lambda k: [float(r[k]) for r in rows]
    blue, red = f("flag_s_blue"), f("flag_s_red")
    share = [b / max(1.0, b + r) for b, r in zip(blue, red)]
    wins = sum(r["winner"] == "blue" for r in rows)
    draws = sum(r["winner"] == "draw" for r in rows)
    first = [float(r["first_break_s"]) for r in rows if float(r["first_break_s"]) >= 0]
    nb = n - draws
    p = wins / max(1, nb)
    print(f"== {NAMES[key]}: n={n} matches" + (f" ({g['bad']} logs without a MATCH line)" if g["bad"] else ""))
    print(f"   props broken a match (of 10): {ms(f('props_broken'), '{:.2f}')}  (min {min(f('props_broken')):.0f}, max {max(f('props_broken')):.0f}); "
          f"break steps a match: {ms(f('breaks'))}")
    print(f"   first break: {ms(first, '{:.0f}')} s over {len(first)} matches (earliest {min(first) if first else -1:.0f} s); matches with no break: {n - len(first)}")
    gone = [sum(r["gone_by"].values()) for r in rows]
    print(f"   props gone a match: {ms(gone)} (damaged only: {mean(float(r['props_broken']) - g for r, g in zip(rows, gone)):.2f} a match)")
    tl = {t: [r["tools"][t] for r in rows] for t in ("mine", "mortar", "barrel", "?")}
    print("   break steps a match by tool: " + ", ".join(f"{t} {ms(v)}" for t, v in tl.items() if t != "?" or sum(v)))
    tot = sum(sum(v) for v in tl.values())
    if tot:
        print("   share of all break steps: " + ", ".join(f"{t} {100 * sum(v) / tot:.0f} %" for t, v in tl.items() if sum(v)))
    print(f"   blue flag-seconds share: {ms(share, '{:.3f}')}; blue win share {p:.2f} +- {(p * (1 - p) / max(1, nb)) ** 0.5:.2f} "
          f"({wins} blue, {nb - wins} red, {draws} draw)")
    print(f"   match length: {ms(f('seconds'), '{:.0f}')} s")
    bs = f("behind_gone_strict_s")
    print(f"   bot-seconds behind a gone prop (strict): {ms(bs, '{:.2f}')} a match, sum {sum(bs):.1f} over {n} (max {max(bs):.1f}); "
          f"within 2.5 m of a gone prop: {ms(f('behind_gone_near_s'), '{:.2f}')} a match")
    st = [float(r["stuck_max_s"]) for r in rows if "stuck_max_s" in r]
    near = [x for r in rows for x in r["stuck_near"]]
    print(f"   STUCK lines near a prop: {sum(1 for x in near if x != '-')} of {len(near)}")
    print(f"   STUCK lines (a bot stuck over 8 s): {sum(r['stuck_lines'] for r in rows)} in {sum(1 for r in rows if r['stuck_lines'])} matches; "
          f"longest stuck {max(st) if st else -1:.1f} s; rebakes {sum(float(r['rebakes']) for r in rows):.0f}")
    if key == "p100":
        base = rows
if base:
    print("== difference to the shipped level (1.0x), each mean difference with its standard error")
    for key in ("p050", "p150", "p200"):
        g = groups.get(key)
        if not g or not g["rows"]:
            continue
        for label, k in (("props broken", "props_broken"), ("match seconds", "seconds")):
            a = [float(r[k]) for r in g["rows"]]
            b = [float(r[k]) for r in base]
            d = mean(a) - mean(b)
            e = (se(a) ** 2 + se(b) ** 2) ** 0.5
            print(f"   {NAMES[key]} minus 1.0x, {label}: {d:+.2f} +- {e:.2f} ({d / e if e else 0:+.1f} sigma)")
