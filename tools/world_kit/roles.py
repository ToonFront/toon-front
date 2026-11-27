"""The crew-role props (GAME_DESIGN 5): what each role wears above the shoulders, one per role and faction, and the
two things a role tool sets down. Writes assets/roles/<name>.glb, one mesh, one material each.

usage: blender -b --factory-startup --python tools/world_kit/roles.py -- [preview_dir] [name ...]

A worn prop is modelled in the wearer's body space: origin at the feet, +Z up, +Y the way the wearer faces, for a
1.80 m body whose shoulder line is at about 1.45 m and the top of the head at 1.80 m. The game hangs it on the
upper spine (scripts/roles/role_wear.gd), so it moves with the body. The reading rule it serves: one prop of
0.4 m or more above the shoulder line, a shape of its own in solid black at 28 px (tests/suites/roles.gd).

  boarder   coiled rope over the left shoulder (a ring you see through) and a grapnel over the right
  lookout   a tall pole on the left with a pennant flying to the right above the head
  cook      a wide pot behind the head, ears out to both sides, a ladle up on the right
  sapper    a shovel across the back, the blade high over the left shoulder; a powder keg low on the back

The two factions keep each role's shapes; the Smugglers wear them on the other shoulder (mirrored), in their own
colours, with one detail of their own (a swallow-tail pennant, a rope tail on the hook, an onion sack on the pot).
So the role reads the same on both sides and a Marine and a Smuggler of one role still differ in black: measured at
28 px, same-role pairs of the two factions came to 0.89 soft IoU before the mirror (the bar is 0.90).
"""
import math
import sys
from pathlib import Path

import bmesh

sys.path.insert(0, str(Path(__file__).resolve().parent))
import kit  # noqa: E402
from kit import box, tube  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
preview_dir = Path(argv[0]) if argv else None
wanted = set(argv[1:])

BACK = -0.27   # y of a prop's centre plane behind the wearer's back
MARINE = {"accent": "navy", "metal": "steel", "trim": "brass", "wood": "wood", "pot": "steel"}
SMUGGLER = {"accent": "smuggler_red", "metal": "iron", "trim": "ochre", "wood": "wood_dark", "pot": "iron"}


def prism(name, colour, points, y0, y1, bevel=0.0):
    """A flat plate: the polygon `points` [(x, z), ...] in the wearer's frontal plane, from y0 to y1 deep."""
    bm = bmesh.new()
    front = [bm.verts.new((x, y0, z)) for x, z in points]
    back = [bm.verts.new((x, y1, z)) for x, z in points]
    bm.faces.new(front)
    bm.faces.new(list(reversed(back)))
    n = len(points)
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((front[i], front[j], back[j], back[i]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return kit._finish(bm, name, colour, bevel)


def ring(name, colour, centre, radius, thickness, segments=14, plane="xz", sides=8):
    """A torus from tube segments: a coil of rope, a hoop. `plane` holds the ring (xz faces the wearer's front)."""
    cx, cy, cz = centre
    pts = []
    for i in range(segments + 1):
        a = 2.0 * math.pi * i / segments
        u, v = math.cos(a) * radius, math.sin(a) * radius
        pts.append((cx + u, cy, cz + v) if plane == "xz" else (cx, cy + u, cz + v) if plane == "yz" else (cx + u, cy + v, cz))
    for a, b in zip(pts, pts[1:]):
        tube(name, colour, a, b, thickness, sides=sides)


def mirror_x():
    """Mirrors every part across the body's middle (x -> -x): the Smugglers' gear sits on the other shoulder."""
    import bpy
    from mathutils import Matrix
    bpy.context.view_layer.update()
    flip = Matrix.Scale(-1.0, 4, (1.0, 0.0, 0.0))
    for ob in list(bpy.context.scene.objects):
        if ob.type != "MESH":
            continue
        ob.data.transform(flip @ ob.matrix_world)   # the world transform, mirrored, baked into the vertices
        ob.rotation_mode = "XYZ"
        ob.matrix_world = Matrix.Identity(4)
        bm = bmesh.new()
        bm.from_mesh(ob.data)
        bmesh.ops.reverse_faces(bm, faces=bm.faces)   # a mirror turns the faces inside out: turn them back
        bm.to_mesh(ob.data)
        bm.free()


def harness(c):
    """Two leather-dark straps over the shoulders that every worn prop hangs from (they read as gear, not as body)."""
    for sx in (-1, 1):
        box("strap", "rubber", (sx * 0.13 - 0.03, BACK + 0.05, 1.05), (sx * 0.13 + 0.03, BACK + 0.11, 1.44), bevel=0.01)


def boarder(c, faction):
    """Coiled rope over the left shoulder, standing in the frontal plane (the hole reads from the front and the back),
    and a three-tined grapnel over the right shoulder. Top 2.14 m."""
    harness(c)
    ring("coil", "rope", (-0.16, BACK - 0.02, 1.64), 0.23, 0.07, segments=16)
    ring("coil_in", "rope", (-0.16, BACK + 0.05, 1.64), 0.17, 0.05, segments=14)
    tube("lashing", c["accent"], (-0.16, BACK - 0.1, 1.38), (-0.16, BACK + 0.1, 1.38), 0.05, sides=8)
    tube("shank", c["metal"], (0.17, BACK, 1.15), (0.21, BACK, 2.02), 0.032, sides=8)
    tube("eye", c["metal"], (0.165, BACK, 1.12), (0.17, BACK, 1.17), 0.055, sides=8)
    for ang in (-50.0, 0.0, 50.0):   # three tines, curling down from the crown
        r = math.radians(ang)
        tip_out = (0.21 + math.sin(r) * 0.16, BACK + (0.05 if ang == 0.0 else 0.0), 2.0 + math.cos(r) * 0.12)
        tube("tine", c["metal"], (0.21, BACK, 2.04), tip_out, 0.03, 0.026, sides=6)
        tube("barb", c["metal"], tip_out, (tip_out[0] + math.sin(r) * 0.03, tip_out[1], tip_out[2] - 0.1), 0.026, 0.012, sides=6)
    tube("crown", c["trim"], (0.21, BACK, 2.0), (0.21, BACK, 2.08), 0.045, sides=8)
    if faction == "smuggler":   # a rope tail from the hook's eye, down the right side
        tube("tail", "rope", (0.17, BACK, 1.15), (0.34, BACK - 0.04, 0.85), 0.03, sides=6)


def lookout(c, faction):
    """A tall pole on the left of the head with a pennant flying to the right above it; a brass finial. Top 2.62 m."""
    harness(c)
    box("socket", c["wood"], (-0.24, BACK - 0.06, 0.98), (-0.1, BACK + 0.06, 1.3), bevel=0.015)
    tube("pole", c["wood"], (-0.17, BACK, 1.0), (-0.17, BACK, 2.55), 0.038, sides=8)
    tube("finial", c["trim"], (-0.17, BACK, 2.55), (-0.17, BACK, 2.62), 0.055, 0.02, sides=8)
    if faction == "marine":
        prism("pennant", c["accent"], [(-0.15, 2.52), (-0.15, 2.16), (0.42, 2.34)], BACK - 0.015, BACK + 0.015)
        prism("stripe", "bone", [(-0.14, 2.38), (-0.14, 2.30), (0.18, 2.34)], BACK - 0.02, BACK + 0.02)
    else:   # a swallow-tail
        prism("pennant", c["accent"], [(-0.15, 2.52), (-0.15, 2.16), (0.44, 2.2), (0.24, 2.34), (0.44, 2.48)], BACK - 0.015, BACK + 0.015)
    tube("cord", "rope", (-0.17, BACK, 2.16), (-0.1, BACK - 0.03, 1.72), 0.012, sides=4)


def cook(c, faction):
    """A wide pot on the back, standing behind the head with its two ears out past the shoulders, a lid with a knob,
    and a ladle up over the right shoulder. Top 2.24 m (the ladle), 1.9 m (the knob)."""
    harness(c)
    tube("pot", c["pot"], (0, BACK - 0.1, 1.32), (0, BACK - 0.1, 1.78), 0.25, 0.29, sides=14)
    tube("rim", c["trim"], (0, BACK - 0.1, 1.76), (0, BACK - 0.1, 1.81), 0.31, sides=14)
    tube("lid", c["pot"], (0, BACK - 0.1, 1.81), (0, BACK - 0.1, 1.86), 0.29, 0.2, sides=14)
    tube("knob", c["trim"], (0, BACK - 0.1, 1.86), (0, BACK - 0.1, 1.92), 0.05, sides=8)
    for sx in (-1, 1):   # the ears: loops out past the shoulders
        ring("ear", c["metal"], (sx * 0.36, BACK - 0.1, 1.68), 0.07, 0.022, segments=8, plane="xz", sides=6)
    tube("ladle", c["wood"], (0.2, BACK + 0.02, 1.45), (0.3, BACK + 0.02, 2.16), 0.028, sides=6)
    tube("bowl", c["metal"], (0.31, BACK + 0.02, 2.15), (0.31, BACK + 0.02, 2.26), 0.085, 0.06, sides=10)
    if faction == "smuggler":   # a sack of onions tied to the side
        tube("sack", "burlap", (-0.3, BACK - 0.05, 1.18), (-0.3, BACK - 0.05, 1.42), 0.09, 0.06, sides=8)


def sapper(c, faction):
    """A shovel across the back, the T-grip low on the right, the blade high over the left shoulder, flat to the
    front; a powder keg low on the back. Top 2.33 m."""
    harness(c)
    tube("keg", c["wood"], (0.05, BACK - 0.12, 1.0), (0.05, BACK - 0.12, 1.36), 0.15, 0.17, sides=10)
    for z in (1.05, 1.31):
        tube("hoop", c["metal"], (0.05, BACK - 0.12, z - 0.02), (0.05, BACK - 0.12, z + 0.02), 0.175, sides=10)
    tube("fuse", "rope", (0.05, BACK - 0.12, 1.36), (0.12, BACK - 0.16, 1.46), 0.012, sides=4)
    lo, hi = (0.27, BACK + 0.06, 0.98), (-0.24, BACK + 0.06, 1.98)
    tube("handle", c["wood"], lo, hi, 0.03, sides=8)
    tube("grip", c["wood"], (lo[0] - 0.09, lo[1], lo[2] - 0.045), (lo[0] + 0.09, lo[1], lo[2] + 0.045), 0.024, sides=6)
    d = (hi[0] - lo[0], hi[2] - lo[2])
    n = math.hypot(*d)
    ux, uz = d[0] / n, d[1] / n          # along the handle
    px, pz = -uz, ux                      # across it
    base = (hi[0], hi[2])
    w, length = 0.15, 0.34
    blade = [(base[0] + px * w, base[1] + pz * w), (base[0] - px * w, base[1] - pz * w),
             (base[0] - px * w * 0.8 + ux * length, base[1] - pz * w * 0.8 + uz * length),
             (base[0] + ux * (length + 0.08), base[1] + uz * (length + 0.08)),
             (base[0] + px * w * 0.8 + ux * length, base[1] + pz * w * 0.8 + uz * length)]
    prism("blade", c["metal"], blade, BACK + 0.04, BACK + 0.08)
    if faction == "marine":   # a navy band round the handle
        tube("band", c["accent"], (0.0, BACK + 0.06, 1.45), (-0.04, BACK + 0.06, 1.53), 0.04, sides=8)


def stew_pot():
    """The Cook's stew pot, set down: an iron pot on three legs over a small fire, 0.62 m across, 0.66 m high."""
    for i in range(3):
        a = 2.0 * math.pi * i / 3 + 0.4
        tube("leg", "iron", (math.cos(a) * 0.3, math.sin(a) * 0.3, 0.0), (math.cos(a) * 0.2, math.sin(a) * 0.2, 0.3), 0.025, sides=6)
    for i in range(3):
        a = 2.0 * math.pi * i / 3 + 1.4
        tube("log", "wood_dark", (math.cos(a) * 0.26, math.sin(a) * 0.26, 0.05), (math.cos(a) * -0.04, math.sin(a) * -0.04, 0.09), 0.045, sides=6)
    tube("embers", "glass_warm", (0, 0, 0.02), (0, 0, 0.1), 0.12, 0.06, sides=8)
    tube("pot", "iron", (0, 0, 0.24), (0, 0, 0.56), 0.24, 0.29, sides=14)
    tube("rim", "brass", (0, 0, 0.54), (0, 0, 0.59), 0.31, sides=14)
    tube("stew", "ochre", (0, 0, 0.53), (0, 0, 0.55), 0.27, sides=14)
    tube("ladle", "wood", (0.08, 0.05, 0.4), (0.2, 0.1, 0.66), 0.022, sides=6)
    return "cylinder", (0.31, 0.66)


def sandbags():
    """The Sapper's wall: three courses of burlap sacks, 2.4 m long, 0.6 m deep, 1.1 m high (the low harbour wall's
    height: it covers a standing body to the chest, not the head). The collider is the plain box."""
    for course, z in enumerate((0.0, 0.37, 0.74)):
        width = 0.6 if course != 1 else 0.48   # the middle course has five narrower sacks: the joints break
        count = round(2.4 / width)
        for i in range(count):
            cx = -1.2 + width * (i + 0.5)
            colour = ("burlap", "burlap_dark", "burlap")[(i + course) % 3]
            box("sack", colour, (cx - width / 2 + 0.02, -0.29, z), (cx + width / 2 - 0.02, 0.29, z + 0.36), bevel=0.09)
            box("seam", "burlap_dark" if colour == "burlap" else "burlap", (cx - width / 2 + 0.08, -0.012, z + 0.345),
                (cx + width / 2 - 0.08, 0.012, z + 0.37), bevel=0.0)
    return "box", (2.4, 0.6, 1.1)


def worn(build, colours, faction):
    build(colours, faction)
    if faction == "smuggler":
        mirror_x()


WORN = {"boarder": boarder, "lookout": lookout, "cook": cook, "sapper": sapper}
PLACED = (stew_pot, sandbags)

jobs = []
for role, build in WORN.items():
    for faction, colours in (("marine", MARINE), ("smuggler", SMUGGLER)):
        jobs.append((f"{role}_{faction}", lambda b=build, c=colours, f=faction: worn(b, c, f)))
for build in PLACED:
    jobs.append((build.__name__, build))

for name, make in jobs:
    if wanted and name not in wanted:
        continue
    kit.reset()
    footprint = make()
    kit.export(ROOT / "assets" / "roles" / f"{name}.glb", preview_dir / f"{name}.png" if preview_dir else None,
               view=(1.0, -1.6, 0.45) if footprint else (0.35, 1.0, 0.25))
    if footprint:
        print(f"FOOTPRINT {name}: {footprint[0]} {footprint[1]}")
