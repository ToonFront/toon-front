#!/usr/bin/env python3
"""Holds the full matches of a kept test run against tests/net_offline_baseline.json.

usage: tools/compare_offline_baseline.py <logs dir of `tests/run_all.sh --seeds 6 --keep`>
Exit 0 when every seeded match in the baseline was played again and is identical (duration, kills, tickets, flag
flips, winner and the ticket curve); 1 otherwise. The offline game is seeded and repeatable, so one differing number
means a change reached the offline game.
"""
import glob
import json
import os
import sys

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
base = json.load(open(os.path.join(root, "tests", "net_offline_baseline.json")))["full_match"]
got = {}
for path in sorted(glob.glob(os.path.join(sys.argv[1], "sim_match_*.log"))):
    for line in open(path, errors="replace"):
        if line.startswith("MATCH "):
            m = json.loads(line[6:])
            got["%s_%d" % (m["scenario"], m["seed"])] = m
bad = 0
for key, want in sorted(base.items()):
    m = got.get(key)
    if m is None:
        print("MISSING  %s: not played in this run" % key)
        bad += 1
        continue
    diff = [k for k in want if m.get(k) != want[k]]
    if diff:
        bad += 1
        print("DIFFERS  %s: %s" % (key, ", ".join("%s %s -> %s" % (k, want[k] if k != "tickets_log" else "...", m.get(k) if k != "tickets_log" else "...") for k in diff)))
    else:
        print("SAME     %s: %.2f s, kills %s, tickets %s, flips %d, winner %d" % (key, m["duration"], m["kills"], m["tickets"], m["flips"], m["winner"]))
print("OFFLINE BASELINE: %s (%d of %d identical)" % ("IDENTICAL" if bad == 0 and base else "CHANGED", len(base) - bad, len(base)))
sys.exit(0 if bad == 0 and base else 1)
