#!/usr/bin/env python3
"""The role likeness matrix of role_silhouettes.gd. usage: likeness_table.py <likeness.csv>
A cell = the worst (highest) soft IoU of the pair over the three views, per distance and layer; the bar for a
proposal = the `full` column (today's shipped figure, with props)."""
import csv
import sys
from collections import defaultdict

rows = list(csv.DictReader(open(sys.argv[1])))
best = defaultdict(float)  # (layer, dist, faction, pair) -> worst IoU
for r in rows:
    k = (r["layer"], int(r["dist"]), r["faction"], (r["a"], r["b"]))
    best[k] = max(best[k], float(r["iou"]))
for fac in ("marine", "smuggler"):
    pairs = sorted({k[3] for k in best if k[2] == fac})
    print(f"\n{fac}: worst-view IoU by distance (10/20/30 m); lower = further apart")
    print("%-20s %-20s %-20s %-20s %s" % ("pair", "body only", "body+gun", "with prop (BAR)", "props-off delta at 30 m"))
    for p in pairs:
        cells = ["/".join("%.2f" % best[(l, d, fac, p)] for d in (10, 20, 30)) for l in ("body", "gun", "full")]
        d30 = best[("gun", 30, fac, p)] - best[("full", 30, fac, p)]
        print("%-20s %-20s %-20s %-20s %+.2f" % ("/".join(p), *cells, d30))
n = sum(best[("gun", 30, k[2], k[3])] > best[("full", 30, k[2], k[3])] for k in best if k[0] == "full" and k[1] == 30)
print(f"\nSUMMARY: {n} of 12 role pairs are more alike with props off at 30 m than today; "
      f"worst body-only pair {max((best[k], k[2], k[3]) for k in best if k[0] == 'body' and k[1] == 30)}")
