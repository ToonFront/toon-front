#!/usr/bin/env python3
"""The table of tools/wardrobe/pose_film.gd: per view, role and pose, how far the prop tips.
usage: pose_table.py <poses.csv> [...]
Reads upside down = the prop's up past INVERTED deg from the world's up for at least SHARE of a pose's frames; lying =
past LYING; 'floor' = its lowest point more than 5 cm under the floor. Roles are worst-of both factions."""
import csv
import sys
from collections import defaultdict

INVERTED, LYING, SHARE = 100.0, 60.0, 0.10
rows = []
for path in sys.argv[1:]:
    rows += [r for r in csv.DictReader(open(path)) if r["up_deg"]]
if not rows:
    sys.exit("FAIL: no prop rows")
groups = defaultdict(list)
for r in rows:
    groups[(r["view"], r["role"], r["pose"], r["faction"])].append(r)
worst = {}
for (view, role, pose, fac), g in groups.items():
    up = [float(r["up_deg"]) for r in g]
    inv = sum(u > INVERTED for u in up) / len(up)
    lying = sum(u > LYING for u in up) / len(up)
    floor = min(float(r["low_m"]) for r in g)
    key = (view, role, pose)
    cur = worst.get(key)
    low_at = min(floor, cur[3]) if cur else floor   # the lowest point over both factions
    if cur is None or max(up) > cur[0]:
        worst[key] = (max(up), inv, lying, low_at, fac, float(g[-1]["up_deg"]))
    else:
        worst[key] = cur[:3] + (low_at,) + cur[4:]
print("%-6s %-9s %-11s %8s %8s %8s %8s %8s %s" % ("view", "role", "pose", "max_up", "end_up", "inv%", "lying%", "low_m", "worst faction"))
n_bad = 0
for (view, role, pose), (mx, inv, ly, low, fac, end) in sorted(worst.items(), key=lambda k: (k[0][0], k[0][2], k[0][1])):
    bad = inv >= SHARE
    n_bad += bad
    print("%-6s %-9s %-11s %8.0f %8.0f %7.0f%% %7.0f%% %8.2f %s%s" % (view, role, pose, mx, end, 100 * inv, 100 * ly, low, fac, "  UPSIDE DOWN" if bad else ("  FLOOR" if low < -0.05 else "")))
print("SUMMARY: %d of %d role-poses read upside down (over %d%% of frames past %.0f deg)" % (n_bad, len(worst), 100 * SHARE, INVERTED))
