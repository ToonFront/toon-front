#!/usr/bin/env python3
"""The cost of a change to how the body clips are stored (feature webbudget): two tools/web/anim_dump.gd dumps (before,
after) compared bone by bone, frame by frame. Prints the largest bone position error of each clip in millimetres and
a PASS/FAIL line against the bound: 2 mm, half a pixel for a figure 3 m from the camera on a 1080-high screen (FOV 75:
235 px a metre), 0.8 px at the aim camera (2.1 m, FOV 65).

    python3 tools/web/anim_compare.py before.json after.json
"""
import json, math, sys

BOUND_MM = 2.0
a, b = (json.load(open(p)) for p in sys.argv[1:3])
worst, clips = 0.0, 0
for path in a:
    for name, frames in a[path]['clips'].items():
        other = b[path]['clips'][name]
        assert len(other) == len(frames), (path, name, len(frames), len(other))
        e = max(math.dist(r[i:i + 3], s[i:i + 3]) for r, s in zip(frames, other) for i in range(0, len(r), 3)) * 1000
        print(f'CLIP {path.rsplit("/", 1)[-1]:14} {name:14} frames {len(frames):4}  max bone error {e:7.3f} mm')
        worst, clips = max(worst, e), clips + 1
print(f'{"PASS" if worst <= BOUND_MM else "FAIL"}  the body clips move every bone within {BOUND_MM} mm of the uncompressed clips   [worst {worst:.3f} mm over {clips} clips]')
sys.exit(0 if worst <= BOUND_MM else 1)
