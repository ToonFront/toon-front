#!/usr/bin/env python3
"""Mirror tool for a map scene edited by hand: every <Name>West under NavigationRegion3D/Cover gets its <Name>East
twin at (-x, y, z), turned to -yaw. You move the west piece; this moves the east one.

usage: python3 tools/map_kit/mirror.py scenes/environment/map_<id>.tscn            # report what is off
       python3 tools/map_kit/mirror.py scenes/environment/map_<id>.tscn --write    # move the east twins

A scene built from a layout (build_scene.py) is mirrored by construction: edit the layout, not the scene.
The east twin keeps its own scene and properties (other art is fine); only its transform is written. A west piece
without an east twin is listed, never invented. static_lint checks the result (positions, turns and footprints).
"""
import math
import re
import sys
from pathlib import Path

NODE = re.compile(r'\[node name="([^"]+)" parent="NavigationRegion3D/Cover"[^\]]*\]\ntransform = Transform3D\(([^)]*)\)')


def mirrored(values: list) -> list:
    """Transform3D numbers (row-major basis, then origin) of the mirror image x -> -x of a piece turned about y"""
    b = [float(v) for v in values[:9]]
    o = [float(v) for v in values[9:]]
    # a yaw-only basis is [[c, 0, s], [0, 1, 0], [-s, 0, c]]: the mirror turns it to -yaw (s -> -s)
    yaw = math.atan2(b[2], b[0])
    c, s = round(math.cos(-yaw), 5), round(math.sin(-yaw), 5)
    fmt = lambda v: "0" if abs(v) < 1e-9 else (str(int(v)) if v == int(v) else repr(round(v, 5)))
    return [fmt(c), "0", fmt(s), "0", "1", "0", fmt(-s), "0", fmt(c), fmt(-o[0]), fmt(o[1]), fmt(o[2])]


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    path = Path(sys.argv[1])
    write = "--write" in sys.argv
    text = path.read_text()
    nodes = {m.group(1): (m.start(2), m.end(2), [v.strip() for v in m.group(2).split(",")]) for m in NODE.finditer(text)}
    off, alone, edits = [], [], []
    for name, (_, _, values) in nodes.items():
        if not name.endswith("West"):
            continue
        twin = name[:-4] + "East"
        if twin not in nodes:
            alone.append(name)
            continue
        want = mirrored(values)
        have = nodes[twin][2]
        if any(abs(float(a) - float(b)) > 1e-3 for a, b in zip(want, have)):
            off.append(twin)
            edits.append((nodes[twin][0], nodes[twin][1], ", ".join(want)))
    for start, end, new in sorted(edits, reverse=True):
        text = text[:start] + new + text[end:]
    if write and edits:
        path.write_text(text)
    pairs = sum(1 for n in nodes if n.endswith("West")) - len(alone)
    print(f"MIRROR {path.name}: {pairs} west/east pairs, {len(off)} east twins {'moved' if write else 'off'}: {off[:8]}; west pieces without a twin: {alone[:8]}")
    return 0 if (write or not off) and not alone else 1


if __name__ == "__main__":
    sys.exit(main())
