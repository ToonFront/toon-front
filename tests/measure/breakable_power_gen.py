#!/usr/bin/env python3
"""Lane breakable: the todo file (gh_batch.sh format) of the blast-power levels. usage: breakable_power_gen.py [N seeds] > todo
One line a match: p<level*100>_<seed>.log, plus off_<seed>.log (feature off, the reference). The order is shuffled with a
fixed seed so that every shard of the planner holds every level (a shard's runner speed then hits all levels alike)."""
import random
import sys

LEVELS = (0.5, 1.0, 1.5, 2.0)
n = int(sys.argv[1]) if len(sys.argv) > 1 else 120
lines = []
for seed in range(1, n + 1):
    for lv in LEVELS:
        lines.append(f"p{int(lv * 100):03d}_{seed}.log||--fixed-fps 60 --script tests/measure/breakable_match.gd -- seed={seed} on=1 power={lv}")
    lines.append(f"off_{seed}.log||--fixed-fps 60 --script tests/measure/breakable_match.gd -- seed={seed} on=0")
random.Random(7).shuffle(lines)
print("\n".join(lines))
