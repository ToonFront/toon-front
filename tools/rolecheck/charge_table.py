#!/usr/bin/env python3
"""Lane moments: the charge table of R5 from the CHARGE lines of moment_sim.gd.
usage: charge_table.py <folder of logs> [label]     (logs are <map>_<seed>_<off>.log; only off=none counts)
Prints per map: Qs a player a match (median, quartiles, shares), the first Q's match time (median of the units' first
use in a match, then the median over matches), first full (seconds of play), the charge share by source (bar: no
source over 60 %), and the share of Qs with a flag turn to the user's team within 10 s, per Q."""
import glob, json, os, statistics as st, sys

def q(v, p):
    v = sorted(v)
    if not v:
        return float("nan")
    k = (len(v) - 1) * p
    lo = int(k)
    hi = min(lo + 1, len(v) - 1)
    return v[lo] + (v[hi] - v[lo]) * (k - lo)

def main():
    folder = sys.argv[1]
    label = sys.argv[2] if len(sys.argv) > 2 else os.path.basename(os.path.normpath(folder))
    maps = {}
    for path in sorted(glob.glob(os.path.join(folder, "*_none.log"))):
        name = os.path.basename(path)[: -len("_none.log")]
        map_id = name.rsplit("_", 1)[0]
        for line in open(path, errors="replace"):
            if line.startswith("CHARGE "):
                maps.setdefault(map_id, []).append(json.loads(line[7:]))
                break
    print("### charge table: %s" % label)
    for map_id, rows in sorted(maps.items()):
        per_unit, first_q, first_full, per_min = [], [], [], []
        sources, by_q, turned = {}, {}, {}
        for r in rows:
            firsts = []
            for u in r["units"]:
                per_unit.append(len(u[4]))
                if u[4]:
                    firsts.append(min(u[4]))
                if u[3] >= 0:
                    first_full.append(u[3])
            if firsts:
                first_q.append(st.median(firsts))
            per_min.append(sum(len(u[4]) for u in r["units"]) / max(1, len(r["units"])) / (r["t_end"] / 60.0))
            for k, v in r["sources"].items():
                sources[k] = sources.get(k, 0.0) + v
            for e in r["q"]:
                by_q[e[2]] = by_q.get(e[2], 0) + 1
                turned[e[2]] = turned.get(e[2], 0) + int(e[3])
        n = len(per_unit)
        share = lambda lo, hi: 100.0 * sum(1 for c in per_unit if lo <= c <= hi) / max(1, n)
        total = sum(sources.values()) or 1.0
        top = max(sources.items(), key=lambda kv: kv[1]) if sources else ("-", 0.0)
        print("%s: %d matches, match length median %.0f s" % (map_id, len(rows), st.median([r["t_end"] for r in rows])))
        print("  Qs a player a match: median %.1f, quartiles %.1f - %.1f, mean %.2f; share with 0: %.0f %%, 1: %.0f %%, 2-3: %.0f %%, 4+: %.0f %%  (n %d units)"
              % (st.median(per_unit), q(per_unit, 0.25), q(per_unit, 0.75), st.mean(per_unit), share(0, 0), share(1, 1), share(2, 3), share(4, 999), n))
        print("  Qs a player a minute: median %.2f" % st.median(per_min))
        print("  first Q (match time; the median unit of a match, then over matches): median %.0f s, quartiles %.0f - %.0f s"
              % (st.median(first_q), q(first_q, 0.25), q(first_q, 0.75)))
        print("  first full (seconds of play of the unit): median %.0f s, quartiles %.0f - %.0f s" % (st.median(first_full), q(first_full, 0.25), q(first_full, 0.75)))
        print("  charge by source: " + ", ".join("%s %.0f %%" % (k, 100.0 * v / total) for k, v in sorted(sources.items(), key=lambda kv: -kv[1]))
              + "   -> top source %s %.0f %% (bar: under 60 %%): %s" % (top[0], 100.0 * top[1] / total, "PASS" if top[1] / total < 0.6 else "FAIL"))
        print("  Qs with a flag turn to the user's team within 10 s: " + ", ".join("%s %d of %d (%.0f %%)" % (k, turned[k], by_q[k], 100.0 * turned[k] / by_q[k]) for k in sorted(by_q)))

if __name__ == "__main__":
    main()
