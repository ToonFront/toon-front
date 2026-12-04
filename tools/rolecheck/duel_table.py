#!/usr/bin/env python3
"""Lane moments, M-24: read the DUEL lines of debuff_duel.gd in one or more folders and print, per tree, role and arm:
n, decided, red's win share (+-1 SE), the paired change against arm none (same seeds; +-1 SE of the paired difference),
red's and blue's hits a shot, and the median duel seconds.

  python3 tools/rolecheck/duel_table.py .runs/duel_base [.runs/m24_fix]
A result counts a draw (no one or both down in 10 s) as half to each side."""
import json, math, os, sys
from collections import defaultdict


def load(folder):
    out = defaultdict(dict)  # (tree, role, arm) -> seed -> row
    for name in sorted(os.listdir(folder)):
        if not name.startswith("duel"):
            continue
        tree = "fix" if name.startswith("duelfix_") else "base"
        for line in open(os.path.join(folder, name), errors="replace"):
            if line.startswith("DUEL "):
                d = json.loads(line[5:])
                for r in d["res"]:
                    out[(tree, d["role"], d["arm"])][r[0]] = r
    return out


def score(r):
    return 1.0 if r[1] == 1 else 0.0 if r[1] == 0 else 0.5


def mean_se(xs):
    n = len(xs)
    if n < 2:
        return (xs[0] if xs else float("nan")), float("nan")
    m = sum(xs) / n
    return m, math.sqrt(sum((x - m) ** 2 for x in xs) / (n - 1) / n)


def main():
    data = defaultdict(dict)
    for f in sys.argv[1:]:
        for k, v in load(f).items():
            data[k].update(v)
    print("| tree | role | arm | n | decided | red win share | paired change vs none | z | red hits/shot | blue hits/shot | median s |")
    print("|---|---|---|---|---|---|---|---|---|---|---|")
    for key in sorted(data):
        tree, role, arm = key
        rows = data[key]
        sc = [score(r) for r in rows.values()]
        m, se = mean_se(sc)
        base = data.get((tree, role, "none"), {})
        pair = [score(rows[s]) - score(base[s]) for s in rows if s in base]
        pm, pse = mean_se(pair) if arm != "none" else (float("nan"), float("nan"))
        z = pm / pse if pse and pse == pse and pse > 0 else float("nan")
        rs = sum(r[3] for r in rows.values()); rh = sum(r[4] for r in rows.values())
        bs = sum(r[5] for r in rows.values()); bh = sum(r[6] for r in rows.values())
        t = sorted(r[2] / 60.0 for r in rows.values() if r[1] >= 0)
        med = t[len(t) // 2] if t else float("nan")
        dec = sum(1 for r in rows.values() if r[1] >= 0)
        print(f"| {tree} | {role} | {arm} | {len(rows)} | {dec} | {m:.3f} +-{se:.3f} | "
              + (f"{pm:+.3f} +-{pse:.3f} | {z:+.2f}" if arm != "none" else "- | -")
              + f" | {rh / max(1, rs):.2f} | {bh / max(1, bs):.2f} | {med:.2f} |")


if __name__ == "__main__":
    main()
