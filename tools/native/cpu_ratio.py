#!/usr/bin/env python3
"""cpu_ratio.py A.json B.json [--a-name laptop --b-name runner]: per row ratio A/B of the frame-time tool's CPU numbers.

Lane native, 2026-12-03. Reads two nft.json files (tools/native/native_frame_time.gd, out=...) and prints one
"CPUREF" line a row: work_ms p50 and p95 (the frame interval) and proc_ms p50 and p95 (script + physics time of a frame, the
CPU part a headless run keeps; work_ms of a headless run has a floor of 6.9 ms, the 144 fps pacing). A ratio over 1 means A is
slower than B. It says nothing final about a desktop CPU: one machine against another. Exit 1 when the two files do not
hold the same rows or a number needed is missing (--work-only: compare work_ms only, for a file from before proc_ms) or not above 0 (a ratio of nothing is no ratio)."""
import json, statistics, sys

def load(p):
    rows = json.load(open(p))
    return {r["label"]: r for r in rows}

def main(argv):
    names = ["A", "B"]
    work_only = False   # a file from before proc_ms existed: compare work_ms only
    args = []
    i = 0
    while i < len(argv):
        if argv[i] == "--a-name": names[0] = argv[i + 1]; i += 2
        elif argv[i] == "--b-name": names[1] = argv[i + 1]; i += 2
        elif argv[i] == "--work-only": work_only = True; i += 1
        else: args.append(argv[i]); i += 1
    if len(args) != 2:
        print(__doc__); return 2
    a, b = load(args[0]), load(args[1])
    fails = []
    if set(a) != set(b):
        fails.append("rows differ: only in %s %s, only in %s %s" % (names[0], sorted(set(a) - set(b)), names[1], sorted(set(b) - set(a))))
    keys = ["work_ms_p50", "work_ms_p95"] + ([] if work_only else ["proc_ms_p50", "proc_ms_p95"])
    print("CPUREF ratio %s / %s (above 1 = %s slower)" % (names[0], names[1], names[0]))
    print("CPUREF %-22s %9s %9s %6s | %9s %9s %6s | %9s %9s %6s | %6s" % ("row", "work50 " + names[0][:3], "work50 " + names[1][:3], "ratio", "proc50 " + names[0][:3], "proc50 " + names[1][:3], "ratio", "work95 " + names[0][:3], "work95 " + names[1][:3], "ratio", "p95 r"))
    ratios = {k: [] for k in keys}
    for lab in sorted(set(a) & set(b)):
        ra, rb = a[lab], b[lab]
        cells = {"proc_ms_p50": None, "proc_ms_p95": None}
        for k in keys:
            va, vb = ra.get(k), rb.get(k)
            if va is None or vb is None or not (va > 0) or not (vb > 0):
                cells[k] = None
                fails.append("%s: %s missing or 0 (%s %s, %s %s)" % (lab, k, names[0], va, names[1], vb))
            else:
                cells[k] = va / vb; ratios[k].append(va / vb)
        f = lambda x: "%6.2f" % x if x is not None else "   n/a"
        print("CPUREF %-22s %9.2f %9.2f %s | %9.2f %9.2f %s | %9.2f %9.2f %s | %s" % (lab, ra.get("work_ms_p50", 0), rb.get("work_ms_p50", 0), f(cells["work_ms_p50"]),
            ra.get("proc_ms_p50", 0), rb.get("proc_ms_p50", 0), f(cells["proc_ms_p50"]), ra.get("work_ms_p95", 0), rb.get("work_ms_p95", 0), f(cells["work_ms_p95"]), f(cells["proc_ms_p95"])))
    for k in keys:
        if ratios[k]:
            print("CPUREF median %-12s %.2f  (min %.2f, max %.2f, %d rows)" % (k, statistics.median(ratios[k]), min(ratios[k]), max(ratios[k]), len(ratios[k])))
    for m in fails:
        print("FAIL cpu_ratio: " + m)
    print("RESULT cpu_ratio fail=%d" % len(fails))
    return 1 if fails else 0

if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
