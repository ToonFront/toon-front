#!/usr/bin/env python3
"""Lane moments, M-22: what a Pepper Pot cloud does to the foes in it, from the PEPPER lines of tools/rolecheck/pepper_sim.gd.

    python3 tools/rolecheck/pepper_table.py <log dir> [--off none]

Per map: clouds a match, where they land, foes and foe-seconds in a cloud, how foes leave it (walk out / die), the
flag seconds the cloud took from foes, and a peppered unit's rate against a clear one (shots, accuracy, damage dealt
and taken a second alive). Default: the matches with off=none only (both sides throw clouds there).
"""
import json, math, os, re, sys
from collections import defaultdict


def mean_se(xs):
    n = len(xs)
    if n == 0:
        return 0.0, 0.0
    m = sum(xs) / n
    if n < 2:
        return m, 0.0
    v = sum((x - m) ** 2 for x in xs) / (n - 1)
    return m, math.sqrt(v / n)


def main():
    d = sys.argv[1]
    off = sys.argv[sys.argv.index("--off") + 1] if "--off" in sys.argv else "none"
    by_map = defaultdict(list)
    for name in sorted(os.listdir(d)):
        m = re.match(r"(.+)_(\d+)_(.+)\.log$", name)
        if not m or m.group(3) != off:
            continue
        rec = None
        with open(os.path.join(d, name), errors="replace") as f:
            for line in f:
                if line.startswith("PEPPER {"):
                    rec = json.loads(line[7:])
        if rec:
            by_map[m.group(1)].append(rec)
    for mp, recs in sorted(by_map.items()):
        n = len(recs)
        clouds = [c for r in recs for c in r["clouds"]]
        nc = len(clouds)
        print(f"== {mp}: {n} matches (off={off}), {nc} clouds, {nc / max(n, 1):.1f} a match")
        if nc:
            def q(xs, p):
                xs = sorted(xs)
                return xs[min(len(xs) - 1, int(p * len(xs)))]
            dist = [c[2] for c in clouds]
            print(f"  landing: flat m to the nearest flag median {q(dist, .5):.1f} (quartiles {q(dist, .25):.1f}-{q(dist, .75):.1f});"
                  f" on a flag ring (<= 7.5 m) {sum(1 for x in dist if x <= 7.5) / nc:.0%}")
            print(f"  foes in it at burst: mean {sum(max(c[3], 0) for c in clouds) / nc:.2f}, zero {sum(1 for c in clouds if c[3] <= 0) / nc:.0%};"
                  f" unique foes touched mean {sum(c[5] for c in clouds) / nc:.2f}, zero {sum(1 for c in clouds if c[5] == 0) / nc:.0%}")
            fs = [c[4] for c in clouds]
            uniq = sum(c[5] for c in clouds)
            print(f"  foe-seconds in a cloud: mean {sum(fs) / nc:.1f} a cloud (of 8 s x foes), {sum(fs) / max(uniq, 1):.1f} s a touched foe;"
                  f" a match {sum(fs) / n:.1f} foe-s")
            outs, died = sum(c[6] for c in clouds), sum(c[7] for c in clouds)
            print(f"  how a foe's stay ended (before the cloud ends): walked out {outs}, died in it {died}")
            print(f"  flag seconds near the cloud where pepper changed a count: {sum(c[8] for c in clouds) / nc:.2f} s a cloud")
        fl = [r["flag"] for r in recs]
        for k in ("raw_s", "blocked_s", "turned_s"):
            m_, se = mean_se([x[k] for x in fl])
            print(f"  flag {k}: {m_:.1f} +-{se:.1f} s a match (all flags)")
        pep = [sum(r["units"]["pep"][i] for r in recs) for i in range(5)]
        clr = [sum(r["units"]["clear"][i] for r in recs) for i in range(5)]
        def rates(a):
            s = max(a[0], 1e-9)
            return a[1] / s, a[2] / max(a[1], 1), a[3] / s, a[4] / s
        rp, rc = rates(pep), rates(clr)
        print(f"  peppered alive {pep[0] / n:.1f} s a match (both sides; {pep[0] / max(pep[0] + clr[0], 1):.1%} of unit time)")
        print(f"  shots/s peppered {rp[0]:.2f} vs clear {rc[0]:.2f}; hits a shot {rp[1]:.3f} vs {rc[1]:.3f} ({(rp[1] / max(rc[1], 1e-9) - 1):+.0%});"
              f" dmg dealt/s {rp[2]:.2f} vs {rc[2]:.2f} ({(rp[2] / max(rc[2], 1e-9) - 1):+.0%}); dmg taken/s {rp[3]:.2f} vs {rc[3]:.2f} ({(rp[3] / max(rc[3], 1e-9) - 1):+.0%})")


if __name__ == "__main__":
    main()
