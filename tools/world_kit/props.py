"""The scripted world kit: cover, buildings and dock parts. Writes assets/kit/<name>.glb, one mesh, one material each.

usage: blender -b --factory-startup --python tools/world_kit/props.py -- [preview_dir] [name ...]

Every piece stands on z = 0 with its footprint centred on the origin, so a wrapper scene can give it a plain box
or cylinder collider from the FOOTPRINT table printed at the end. Sizes that replace an old primitive prop keep
that prop's collider (crate 1.5 m cube, low wall 3 x 1.1 x 0.7 m), so the navmesh and the cover tests do not move.
"""
import math
import random
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import kit  # noqa: E402
from kit import box, tube  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
preview_dir = Path(argv[0]) if argv else None
wanted = set(argv[1:])


def stone_face(rng, x0, x1, z0, z1, y, depth, rows, cols, axis="x"):
    """A course of stones proud of a wall face at y (axis 'x': wall runs along x) or at x = y (axis 'y')."""
    row_h = (z1 - z0) / rows
    for r in range(rows):
        edges = [x0] + sorted(x0 + (x1 - x0) * (c + rng.uniform(-0.18, 0.18)) / cols for c in range(1, cols)) + [x1]
        if r % 2:   # break the joints between courses
            edges = [x0] + [min(x1, e + (x1 - x0) / cols / 2) for e in edges[1:-1]] + [x1]
        for a, b in zip(edges, edges[1:]):
            if b - a < 0.08:
                continue
            g = 0.018
            lo2, hi2 = (a + g, z0 + r * row_h + g), (b - g, z0 + (r + 1) * row_h - g)
            d = depth * rng.uniform(0.6, 1.0)
            colour = rng.choice(("stone_a", "stone_a", "stone_b", "stone_c"))
            if axis == "x":
                box("stone", colour, (lo2[0], min(y, y + d), lo2[1]), (hi2[0], max(y, y + d), hi2[1]), bevel=0.0)
            else:
                box("stone", colour, (min(y, y + d), lo2[0], lo2[1]), (max(y, y + d), hi2[0], hi2[1]), bevel=0.0)


def plank_row(rng, x0, x1, y0, y1, z0, z1, count, along="x", colours=("plank_a", "plank_b", "plank_c"), gap=0.012):
    """`count` planks side by side filling x0..x1 (along='x') or y0..y1 (along='y'); each a little different."""
    for i in range(count):
        colour = rng.choice(colours)
        jitter = rng.uniform(0.0, 0.012)
        if along == "x":
            w = (x1 - x0) / count
            box("plank", colour, (x0 + i * w + gap / 2, y0, z0), (x0 + (i + 1) * w - gap / 2, y1, z1 - jitter), bevel=0.0)
        else:
            w = (y1 - y0) / count
            box("plank", colour, (x0, y0 + i * w + gap / 2, z0), (x1, y0 + (i + 1) * w - gap / 2, z1 - jitter), bevel=0.0)


def crate():
    """Cargo crate, 1.5 m cube: plank sides in a heavy frame with one brace per side."""
    rng = random.Random(11)
    s, f = 0.75, 0.11   # half size, frame beam thickness
    box("core", "plank_b", (-s + 0.03, -s + 0.03, 0.03), (s - 0.03, s - 0.03, 2 * s - 0.03), bevel=0.0)
    plank_row(rng, -s + f, s - f, -s, -s + 0.035, f, 2 * s - f, 6)
    plank_row(rng, -s + f, s - f, s - 0.035, s, f, 2 * s - f, 6)
    plank_row(rng, -s, -s + 0.035, -s + f, s - f, f, 2 * s - f, 6, along="y")
    plank_row(rng, s - 0.035, s, -s + f, s - f, f, 2 * s - f, 6, along="y")
    plank_row(rng, -s + f, s - f, -s + f, s - f, 2 * s - 0.035, 2 * s, 6)
    for sx in (-1, 1):
        for sy in (-1, 1):
            box("post", "plank_c", (sx * s - f / 2 - sx * f / 2, sy * s - f / 2 - sy * f / 2, 0),
                (sx * s + f / 2 - sx * f / 2, sy * s + f / 2 - sy * f / 2, 2 * s), bevel=0.012)
    for z in (0.0, 2 * s - f):
        for sy in (-1, 1):
            box("rail", "plank_c", (-s, sy * s - f / 2 - sy * f / 2, z), (s, sy * s + f / 2 - sy * f / 2, z + f), bevel=0.012)
        for sx in (-1, 1):
            box("rail", "plank_c", (sx * s - f / 2 - sx * f / 2, -s, z), (sx * s + f / 2 - sx * f / 2, s, z + f), bevel=0.012)
    for sy, tilt in ((-1, 40), (1, -40)):
        box("brace", "plank_c", (-0.92, sy * (s + 0.01) - 0.02, s - 0.05), (0.92, sy * (s + 0.01) + 0.02, s + 0.05),
            bevel=0.008, rot=(0, tilt, 0))
    for sx, tilt in ((-1, 40), (1, -40)):
        box("brace", "plank_c", (sx * (s + 0.01) - 0.02, -0.92, s - 0.05), (sx * (s + 0.01) + 0.02, 0.92, s + 0.05),
            bevel=0.008, rot=(tilt, 0, 0))
    return "box", (1.5, 1.5, 1.5)


def barrel():
    """Oak barrel, 0.9 m across, 1.1 m tall: bulging staves, three iron hoops."""
    tube("lower", "plank_a", (0, 0, 0.0), (0, 0, 0.55), 0.36, 0.45, sides=12)
    tube("upper", "plank_a", (0, 0, 0.55), (0, 0, 1.10), 0.45, 0.36, sides=12)
    tube("lid", "plank_c", (0, 0, 1.06), (0, 0, 1.085), 0.33, sides=12)
    for z, r in ((0.12, 0.385), (0.55, 0.458), (0.98, 0.385)):
        tube("hoop", "iron", (0, 0, z - 0.03), (0, 0, z + 0.03), r, sides=12)
    return "cylinder", (0.45, 1.10)


def low_wall():
    """Harbour wall segment, 3 x 0.7 m, 1.1 m high: rough stone courses under a cap."""
    rng = random.Random(23)
    box("core", "mortar", (-1.48, -0.31, 0.0), (1.48, 0.31, 0.94), bevel=0.0)
    stone_face(rng, -1.5, 1.5, 0.0, 0.94, -0.31, -0.04, rows=3, cols=6)
    stone_face(rng, -1.5, 1.5, 0.0, 0.94, 0.31, 0.04, rows=3, cols=6)
    stone_face(rng, -0.31, 0.31, 0.0, 0.94, -1.48, -0.02, rows=3, cols=1, axis="y")
    stone_face(rng, -0.31, 0.31, 0.0, 0.94, 1.48, 0.02, rows=3, cols=1, axis="y")
    for i in range(4):
        box("cap", rng.choice(("stone_c", "stone_a")), (-1.5 + i * 0.75 + 0.012, -0.35, 0.94),
            (-1.5 + (i + 1) * 0.75 - 0.012, 0.35, 1.10 - rng.uniform(0, 0.02)), bevel=0.02)
    return "box", (3.0, 0.7, 1.1)


def hut():
    """Fisher's hut, 6 x 5 m walls (6.76 x 5.82 m over the eaves): plaster on a stone base, timber frame, tiled
    gable roof, a closed door at ground level on the front (-y)."""
    rng = random.Random(37)
    w, d, h = 3.0, 2.5, 2.6
    box("plaster", "plaster", (-w, -d, 0.5), (w, d, h), bevel=0.0)
    box("base", "mortar", (-w - 0.02, -d - 0.02, 0.0), (w + 0.02, d + 0.02, 0.5), bevel=0.0)
    stone_face(rng, -w, w, 0.0, 0.5, -d - 0.02, -0.05, rows=2, cols=9)
    stone_face(rng, -w, w, 0.0, 0.5, d + 0.02, 0.05, rows=2, cols=9)
    stone_face(rng, -d, d, 0.0, 0.5, -w - 0.02, -0.05, rows=2, cols=7, axis="y")
    stone_face(rng, -d, d, 0.0, 0.5, w + 0.02, 0.05, rows=2, cols=7, axis="y")
    t = 0.16
    for sx in (-1, 1):
        for sy in (-1, 1):
            box("corner_post", "wood_dark", (sx * w - t / 2, sy * d - t / 2, 0.5), (sx * w + t / 2, sy * d + t / 2, h), bevel=0.015)
    for sy in (-1, 1):
        box("top_beam", "wood_dark", (-w, sy * d - t / 2 + sy * 0.02, h - t), (w, sy * d + t / 2 + sy * 0.02, h), bevel=0.015)
        box("mid_beam", "wood_dark", (-w, sy * d - 0.05 + sy * 0.03, 1.45), (w, sy * d + 0.05 + sy * 0.03, 1.57), bevel=0.012)
        for x in (-1.0, 1.0):
            box("stud", "wood_dark", (x - 0.06, sy * d - 0.05 + sy * 0.03, 0.5), (x + 0.06, sy * d + 0.05 + sy * 0.03, h - t), bevel=0.012)
    for sx in (-1, 1):
        box("top_beam", "wood_dark", (sx * w - t / 2 + sx * 0.02, -d, h - t), (sx * w + t / 2 + sx * 0.02, d, h), bevel=0.015)
        box("gable_brace", "wood_dark", (sx * w - 0.05 + sx * 0.03, -1.6, 2.72), (sx * w + 0.05 + sx * 0.03, 1.6, 2.84), bevel=0.012)
    # gable ends and the roof: ridge along x, 38 degree pitch
    rise, over = 1.95, 0.45
    for sx in (-1, 1):
        for i in range(6):   # stepped plaster triangle
            z0 = h + i * rise / 6
            half = d * (1 - (i + 0.5) / 6)
            box("gable", "plaster_shade", (sx * w - 0.10, -half, z0), (sx * w + 0.10, half, z0 + rise / 6 + 0.005), bevel=0.0)
    import math
    pitch = math.degrees(math.atan2(rise, d))
    slope = math.hypot(rise, d) + over
    rows = 9
    for sy in (-1, 1):
        for r in range(rows):
            t0 = r / rows
            mid = (0.0, sy * (d + over * 0.8) * (1 - t0 - 0.5 / rows) , h - 0.10 + rise * (t0 + 0.5 / rows) * (1 + over * 0.8 / d) - 0.08)
            colour = "tile_a" if r % 2 else "tile_b"
            box("tiles", colour, (-w - 0.35, mid[1] - slope / rows / 2 - 0.03, mid[2] - 0.05),
                (w + 0.35, mid[1] + slope / rows / 2 + 0.03, mid[2] + 0.05), bevel=0.012, rot=(sy * -pitch, 0, 0))
    box("ridge", "tile_b", (-w - 0.38, -0.14, h + rise - 0.02), (w + 0.38, 0.14, h + rise + 0.14), bevel=0.03)
    box("chimney", "stone_b", (1.5, 0.5, h + 0.9), (2.1, 1.1, h + 2.5), bevel=0.02)
    box("chimney_cap", "stone_c", (1.42, 0.42, h + 2.5), (2.18, 1.18, h + 2.62), bevel=0.02)
    # door and windows on the front (-y)
    box("door_frame", "wood_dark", (-0.64, -d - 0.10, 0.0), (0.64, -d + 0.02, 2.24), bevel=0.012)   # proud of the base stones
    box("threshold", "stone_c", (-0.72, -d - 0.22, 0.0), (0.72, -d - 0.02, 0.06), bevel=0.015)
    plank_row(rng, -0.5, 0.5, -d - 0.13, -d - 0.08, 0.06, 2.1, 5, colours=("plank_a", "plank_c"))
    box("door_band", "iron", (-0.5, -d - 0.145, 0.45), (0.5, -d - 0.125, 0.53), bevel=0.0)
    box("door_band", "iron", (-0.5, -d - 0.145, 1.55), (0.5, -d - 0.125, 1.63), bevel=0.0)
    box("door_ring", "brass", (0.30, -d - 0.16, 1.02), (0.38, -d - 0.13, 1.10), bevel=0.01)
    for x in (-1.95, 1.95):
        box("window", "glass_warm", (x - 0.34, -d - 0.02, 1.62), (x + 0.34, -d + 0.02, 2.22), bevel=0.0)
        box("window_frame", "wood_dark", (x - 0.42, -d - 0.05, 1.54), (x + 0.42, -d - 0.01, 1.62), bevel=0.008)
        box("window_frame", "wood_dark", (x - 0.42, -d - 0.05, 2.22), (x + 0.42, -d - 0.01, 2.30), bevel=0.008)
        for sx in (-1, 1):
            box("shutter", "navy_light", (x + sx * 0.36, -d - 0.07, 1.60), (x + sx * 0.66, -d - 0.035, 2.24), bevel=0.008)
    return "box", (6.0, 5.0, 2.6)


def pier_section():
    """Timber pier deck, 4 m long x 3 m wide, deck top at z = 0 (posts go down into the water)."""
    rng = random.Random(41)
    plank_row(rng, -2.0, 2.0, -1.5, 1.5, -0.09, 0.0, 13, gap=0.03)
    for y in (-1.25, 0.0, 1.25):
        box("beam", "wood_dark", (-2.0, y - 0.09, -0.30), (2.0, y + 0.09, -0.09), bevel=0.012)
    for x in (-1.75, 1.75):
        for y in (-1.38, 1.38):
            tube("post", "wood_dark", (x, y, -2.6), (x, y, 0.55), 0.13, 0.12, sides=8)
            tube("post_rope", "rope", (x, y, 0.30), (x, y, 0.42), 0.15, sides=8)
            tube("post_cap", "plank_c", (x, y, 0.55), (x, y, 0.60), 0.15, sides=8)
    return "box", (4.0, 3.0, 0.3)


def lamp_post():
    """Harbour lamp: iron post, bracket, a warm lantern. 3.4 m."""
    tube("foot", "stone_b", (0, 0, 0), (0, 0, 0.35), 0.22, 0.16, sides=8)
    tube("post", "iron", (0, 0, 0.35), (0, 0, 3.2), 0.06, 0.045, sides=8)
    box("arm", "iron", (-0.03, -0.55, 3.05), (0.03, 0.03, 3.11), bevel=0.008)
    box("lantern_top", "iron", (-0.16, -0.71, 2.98), (0.16, -0.39, 3.04), bevel=0.012)
    box("lantern", "glass_warm", (-0.12, -0.67, 2.66), (0.12, -0.43, 2.98), bevel=0.0)
    box("lantern_base", "iron", (-0.14, -0.69, 2.62), (0.14, -0.41, 2.66), bevel=0.008)
    return "cylinder", (0.22, 3.2)


def _flag_pole(cloth: str):
    tube("foot", "stone_b", (0, 0, 0), (0, 0, 0.45), 0.30, 0.22, sides=8)
    tube("pole", "plank_c", (0, 0, 0.45), (0, 0, 6.0), 0.07, 0.05, sides=8)
    tube("knob", "brass", (0, 0, 6.0), (0, 0, 6.14), 0.09, 0.03, sides=8)
    for i in range(5):   # a banner in five stepped strips reads as cloth without a cloth shader
        box("banner", cloth, (0.06 + i * 0.36, -0.015, 4.55 - 0.04 * (i % 2)), (0.06 + (i + 1) * 0.36, 0.015, 5.75 - 0.04 * (i % 2)), bevel=0.0)
    return "cylinder", (0.30, 6.0)


def flag_pole_blue():
    """Marine flagpole with a navy banner. 6.1 m."""
    return _flag_pole("navy")


def flag_pole_red():
    """Smuggler flagpole with a red banner. 6.1 m."""
    return _flag_pole("smuggler_red")


def bastion_wall():
    """Ruined fort wall, 6 x 1.2 m, 4.2 m high at the whole end, broken down to 2.4 m at the other, with three
    fallen blocks beyond the low end (x 3.1 to 4.8, y -0.7 to 1.3)."""
    rng = random.Random(53)
    steps = ((-3.0, -1.0, 4.2), (-1.0, 0.6, 3.5), (0.6, 2.0, 2.9), (2.0, 3.0, 2.4))
    for x0, x1, top in steps:
        box("core", "mortar", (x0, -0.55, 0.0), (x1, 0.55, top - 0.02), bevel=0.0)
        rows = max(3, round(top / 0.42))
        cols = max(1, round((x1 - x0) / 0.62))
        stone_face(rng, x0, x1, 0.0, top - 0.02, -0.55, -0.06, rows=rows, cols=cols)
        stone_face(rng, x0, x1, 0.0, top - 0.02, 0.55, 0.06, rows=rows, cols=cols)
        box("cap", rng.choice(("stone_c", "stone_a")), (x0 + 0.02, -0.62, top - 0.02), (x1 - 0.02, 0.62, top + 0.14), bevel=0.03)
    for x in (-2.75, -1.75):   # two merlons on the whole end
        box("merlon", "stone_a", (x - 0.4, -0.62, 4.34), (x + 0.4, 0.62, 5.0), bevel=0.04)
    stone_face(rng, -0.55, 0.55, 0.0, 4.18, -3.0, -0.05, rows=10, cols=2, axis="y")
    stone_face(rng, -0.55, 0.55, 0.0, 2.38, 3.0, 0.05, rows=6, cols=2, axis="y")
    # fallen blocks, each at least 0.6 m high: too high for a unit to step on, so they are honest cover (x to 4.8)
    for x, y, z, sz in ((3.6, -0.25, 0.0, 0.85), (4.35, 0.55, 0.0, 0.75), (3.5, 0.95, 0.0, 0.7)):
        box("rubble", rng.choice(("stone_a", "stone_b")), (x - sz / 2, y - sz / 2, z), (x + sz / 2, y + sz / 2, z + sz * 0.9),
            bevel=0.03, rot=(rng.uniform(-8, 8), rng.uniform(-8, 8), rng.uniform(0, 60)))
    return "box", (6.0, 1.2, 2.4)


def lighthouse():
    """Lighthouse, 17.5 m to the lamp roof: white tower, red bands, gallery, lantern. The plinth is 6.0 m across
    and 1.2 m high; the tower on it is 5.2 m across at its foot and 3.1 m under the gallery; the door faces -y."""
    tube("plinth", "stone_b", (0, 0, 0.0), (0, 0, 1.2), 3.0, 2.8, sides=12)
    bands = (("plaster", 1.2, 4.4, 2.6, 2.3), ("smuggler_red", 4.4, 6.4, 2.3, 2.12), ("plaster", 6.4, 9.6, 2.12, 1.85),
             ("smuggler_red", 9.6, 11.6, 1.85, 1.7), ("plaster", 11.6, 13.6, 1.7, 1.55))
    for colour, z0, z1, r0, r1 in bands:
        tube("tower", colour, (0, 0, z0), (0, 0, z1), r0, r1, sides=12)
    tube("gallery", "stone_c", (0, 0, 13.6), (0, 0, 13.85), 2.3, sides=12, bevel=0.03)
    for i in range(12):
        import math
        a = math.tau * i / 12
        tube("rail_post", "iron", (2.15 * math.cos(a), 2.15 * math.sin(a), 13.85), (2.15 * math.cos(a), 2.15 * math.sin(a), 14.75), 0.05, sides=6)
    tube("rail", "iron", (0, 0, 14.70), (0, 0, 14.78), 2.2, sides=12)
    tube("lantern_base", "iron", (0, 0, 13.85), (0, 0, 14.2), 1.35, sides=8)
    tube("lantern", "glass_warm", (0, 0, 14.2), (0, 0, 15.9), 1.2, sides=8)
    tube("roof", "smuggler_red", (0, 0, 15.9), (0, 0, 17.2), 1.5, 0.15, sides=8)
    tube("roof_knob", "brass", (0, 0, 17.2), (0, 0, 17.5), 0.16, 0.05, sides=6)
    box("door", "wood_dark", (-0.55, -3.02, 1.2), (0.55, -2.5, 3.2), bevel=0.02)
    for z, r in ((5.4, 2.22), (8.2, 1.98), (10.6, 1.78)):
        box("window", "glass_warm", (-0.25, -r - 0.03, z), (0.25, -r + 0.3, z + 0.7), bevel=0.0)
    return "cylinder", (3.0, 13.6)


def _stall(cloth: str):
    rng = random.Random(61)
    for x in (-1.4, 1.4):
        for y in (-0.9, 0.9):
            box("post", "wood_dark", (x - 0.06, y - 0.06, 0.0), (x + 0.06, y + 0.06, 2.3 if y > 0 else 2.0), bevel=0.012)
    plank_row(rng, -1.5, 1.5, -1.0, 0.2, 0.86, 0.92, 7)
    box("counter_front", "plank_b", (-1.5, -1.0, 0.25), (1.5, -0.95, 0.86), bevel=0.0)
    for i in range(6):   # striped awning sloping to the front
        x0 = -1.65 + i * 0.55
        box("awning", cloth if i % 2 == 0 else "canvas", (x0, -1.25, 2.02), (x0 + 0.55, 1.05, 2.07), bevel=0.0, rot=(8, 0, 0))
    for x, c in ((-0.9, "leaf"), (-0.2, "ochre"), (0.5, "smuggler_red")):   # baskets of goods
        tube("basket", "rope", (x, -0.45, 0.92), (x, -0.45, 1.12), 0.24, 0.28, sides=8)
        tube("goods", c, (x, -0.45, 1.12), (x, -0.45, 1.22), 0.26, 0.12, sides=8)
    return "box", (3.0, 2.0, 2.2)


def stall_blue():
    """Harbour stall with a navy striped awning. 3 x 2 m."""
    return _stall("navy_light")


def stall_red():
    """Village stall with a red striped awning. 3 x 2 m."""
    return _stall("smuggler_red")


def sack_pile():
    """Five grain sacks stacked two high. 1.6 x 1.0 m, 0.8 m high: knee-to-waist cover. Each sack is a fat burlap
    body with a seam along the top and a tied neck at one end, so it does not read as a stone slab."""
    import math
    rng = random.Random(67)
    spots = ((-0.5, -0.2, 0.0, 12), (0.3, -0.15, 0.0, -8), (-0.1, 0.3, 0.0, 70), (-0.2, -0.05, 0.36, 4), (0.35, 0.2, 0.36, 55))
    for x, y, z, turn in spots:
        c, s = math.cos(math.radians(turn)), math.sin(math.radians(turn))
        at = lambda dx, dy, dz: (x + dx * c - dy * s, y + dx * s + dy * c, z + dz)   # a point in the sack's own frame

        def part(name, colour, lo, hi, bevel):
            mid = at((lo[0] + hi[0]) / 2, (lo[1] + hi[1]) / 2, (lo[2] + hi[2]) / 2)
            half = [(hi[i] - lo[i]) / 2 for i in range(3)]
            box(name, colour, [mid[i] - half[i] for i in range(3)], [mid[i] + half[i] for i in range(3)], bevel=bevel, rot=(0, 0, turn))
        body = rng.choice(("burlap", "burlap", "burlap_dark"))
        part("sack", body, (-0.36, -0.26, 0.0), (0.36, 0.26, 0.38), 0.10)
        part("seam", "burlap_dark" if body == "burlap" else "burlap", (-0.33, -0.014, 0.365), (0.33, 0.014, 0.39), 0.0)
        tube("neck", body, at(0.33, 0, 0.20), at(0.44, 0, 0.21), 0.11, 0.05, sides=8)
        tube("tie", "rope", at(0.425, 0, 0.21), at(0.455, 0, 0.21), 0.065, sides=8)
        tube("ear", body, at(0.45, 0, 0.21), at(0.53, 0, 0.23), 0.05, 0.10, sides=8)
    return "box", (1.6, 1.0, 0.8)


def fence():
    """Rough plank fence, 3 m long, pales 1.3 m and posts 1.4 m high. Blocks sight, not a hiding place for the
    navmesh (0.2 m thick)."""
    rng = random.Random(71)
    for x in (-1.42, 0.0, 1.42):
        box("post", "wood_dark", (x - 0.07, -0.07, 0.0), (x + 0.07, 0.07, 1.4), bevel=0.012)
    for z in (0.35, 0.95):
        box("rail", "plank_b", (-1.5, -0.03, z), (1.5, 0.03, z + 0.12), bevel=0.0)
    for i in range(11):
        x0 = -1.5 + i * (3.0 / 11)
        box("pale", rng.choice(("plank_a", "plank_c", "plank_b")), (x0 + 0.012, 0.03, 0.05),
            (x0 + 3.0 / 11 - 0.012, 0.07, 1.3 - rng.uniform(0, 0.12)), bevel=0.0)
    return "box", (3.0, 0.2, 1.4)


def stone_steps():
    """Twelve stone steps, 2 m wide, climbing 1.2 m over 2.4 m (27 degrees: walkable for bots). Risers are 0.1 m,
    so a ramp collider from (y 0, z 0) to (y 2.4, z 1.2) is never more than 0.1 m from a tread."""
    rng = random.Random(73)
    for i in range(12):
        box("step", rng.choice(("stone_a", "stone_b", "stone_c")), (-1.0, i * 0.2, 0.0), (1.0, 2.4, (i + 1) * 0.1), bevel=0.01)
    for sx in (-1, 1):   # cheek walls: the stair reads as built, and a unit cannot fall off the side of the low half
        box("cheek", "stone_b", (sx * 1.0 - 0.02 if sx > 0 else -1.14, 0.0, 0.0), (1.14 if sx > 0 else -0.98, 2.4, 0.22), bevel=0.02)
    return "ramp", (2.28, 2.4, 1.2)


def quay_edge():
    """Quay edge, 4 m long: dressed stone face down to the water, a cap course and one iron bollard."""
    rng = random.Random(79)
    box("core", "mortar", (-2.0, 0.0, -2.4), (2.0, 0.9, -0.2), bevel=0.0)
    stone_face(rng, -2.0, 2.0, -2.4, -0.2, 0.0, -0.07, rows=4, cols=5)
    for i in range(4):
        box("cap", rng.choice(("stone_c", "stone_a")), (-2.0 + i + 0.012, -0.12, -0.2), (-1.0 + i - 0.012, 0.9, 0.0), bevel=0.02)
    tube("bollard", "iron", (0, 0.35, 0.0), (0, 0.35, 0.45), 0.16, 0.12, sides=8)
    tube("bollard_head", "iron", (0, 0.35, 0.45), (0, 0.35, 0.58), 0.2, 0.17, sides=8, bevel=0.02)
    return "box", (4.0, 0.9, 2.4)


def terrace_wall():
    """Retaining wall for a raised terrace, 4 m long, 1.2 m high: the quay's stone face and cap, no bollard. The
    face is at y = 0 looking to -y; the body goes back to y = 0.6 and its top is level with the terrace."""
    rng = random.Random(83)
    box("core", "mortar", (-2.0, 0.0, 0.0), (2.0, 0.6, 1.04), bevel=0.0)
    stone_face(rng, -2.0, 2.0, 0.0, 1.04, 0.0, -0.07, rows=3, cols=5)
    for i in range(4):
        box("cap", rng.choice(("stone_c", "stone_a")), (-2.0 + i + 0.012, -0.12, 1.04), (-1.0 + i - 0.012, 0.6, 1.2), bevel=0.02)
    return "box", (4.0, 0.72, 1.2)


# Twin pieces: the same collision chassis, different art, so a map can put a marine ruin in the west and a smugglers'
# wharf in the east and stay fair (collision mirrored, the look not). The chassis, in the piece's own space: an 8 m
# wall, 1.24 m deep, standing 3.2 m at both ends (x 1.4 to 4.0 each side) with a 1.2 m breach in the middle that
# a unit can shoot over. Both pieces are symmetric left/right, so a map mirrors one by turning it (yaw -> -yaw).
TWIN_END = (1.4, 4.0, 3.2)     # inner x, outer x, height
TWIN_BREACH = 1.2              # height of the middle
TWIN_HALF_DEPTH = 0.6          # art stays inside +-0.62 (the colliders' half depth)


def bastion_breach():
    """Marine bastion wall with a breach, 8 x 1.24 m: two 3.2 m stone ends with merlons, a broken 1.2 m middle."""
    rng = random.Random(89)
    x_in, x_out, top = TWIN_END
    d = TWIN_HALF_DEPTH - 0.06
    for sx in (-1, 1):
        lo_x, hi_x = sorted((sx * x_in, sx * x_out))
        # the end steps down toward the breach: whole at the outside, broken at the inside
        for a, b, h in ((x_out - 1.6, x_out, top - 0.18), (x_in + 0.5, x_out - 1.6, top - 0.38), (x_in, x_in + 0.5, top - 0.9)):
            x0, x1 = sorted((sx * a, sx * b))
            box("core", "mortar", (x0, -d, 0.0), (x1, d, h), bevel=0.0)
            rows = max(3, round(h / 0.42))
            cols = max(1, round((x1 - x0) / 0.62))
            stone_face(rng, x0, x1, 0.0, h, -d, -0.06, rows=rows, cols=cols)
            stone_face(rng, x0, x1, 0.0, h, d, 0.06, rows=rows, cols=cols)
            box("cap", rng.choice(("stone_c", "stone_a")), (x0 + 0.02, -TWIN_HALF_DEPTH, h), (x1 - 0.02, TWIN_HALF_DEPTH, h + 0.16), bevel=0.03)
        for x in (x_out - 0.45, x_out - 1.25):   # merlons on the whole part
            box("merlon", "stone_a", (sx * x - 0.32, -TWIN_HALF_DEPTH, top - 0.02), (sx * x + 0.32, TWIN_HALF_DEPTH, top + 0.5), bevel=0.04)
        stone_face(rng, -d, d, 0.0, top - 0.18, sx * x_out, sx * 0.035, rows=7, cols=2, axis="y")
    # the breach: a low run of wall, its top broken into uneven blocks
    box("core", "mortar", (-x_in, -d, 0.0), (x_in, d, TWIN_BREACH - 0.2), bevel=0.0)
    stone_face(rng, -x_in, x_in, 0.0, TWIN_BREACH - 0.2, -d, -0.06, rows=2, cols=4)
    stone_face(rng, -x_in, x_in, 0.0, TWIN_BREACH - 0.2, d, 0.06, rows=2, cols=4)
    for i, h in enumerate((0.16, 0.12, 0.18, 0.1)):
        x0 = -x_in + i * (2 * x_in / 4)
        box("broken_cap", rng.choice(("stone_a", "stone_b", "stone_c")), (x0 + 0.04, -0.5, TWIN_BREACH - 0.2), (x0 + 2 * x_in / 4 - 0.04, 0.5, TWIN_BREACH - 0.2 + h), bevel=0.03)
    return "twin", (8.0, 1.24, 3.2)


def cargo_wall():
    """Smugglers' cargo stacked on the wharf, 8 x 1.24 m: crate stacks 3.2 m high at both ends, barrels and a
    plank across them in the middle (1.2 m). The bastion breach's twin: the same collision, a different look."""
    rng = random.Random(97)
    x_in, x_out, top = TWIN_END
    d = TWIN_HALF_DEPTH - 0.02
    layer = top / 3.0
    for sx in (-1, 1):
        for col in range(2):
            a = x_in + col * (x_out - x_in) / 2
            b = a + (x_out - x_in) / 2
            x0, x1 = sorted((sx * a, sx * b))
            for row in range(3):
                z0 = row * layer
                inset = 0.04 if row < 2 else rng.uniform(0.04, 0.12)
                box("crate", rng.choice(("plank_a", "plank_b", "plank_c")), (x0 + inset, -d + inset, z0 + 0.01), (x1 - inset, d - inset, z0 + layer - 0.01), bevel=0.02)
                for zz in (z0 + 0.06, z0 + layer - 0.14):   # the frame: two dark bands round each crate
                    box("band", "wood_dark", (x0 + inset - 0.015, -d + inset - 0.015, zz), (x1 - inset + 0.015, d - inset + 0.015, zz + 0.08), bevel=0.0)
        # a canvas over the top of each stack, roped down
        x0, x1 = sorted((sx * (x_in + 0.05), sx * (x_out - 0.05)))
        box("tarp", "canvas", (x0, -d, top - 0.04), (x1, d, top + 0.04), bevel=0.02)
        box("rope", "rope", ((x0 + x1) / 2 - 0.03, -d - 0.01, top - 0.6), ((x0 + x1) / 2 + 0.03, d + 0.01, top + 0.06), bevel=0.0)
    # the middle: three barrels on end and a plank laid over them
    for i, x in enumerate((-0.9, 0.0, 0.9)):
        tube("barrel", "wood", (x, 0.02 * (i - 1), 0.0), (x, 0.02 * (i - 1), TWIN_BREACH - 0.1), 0.44, 0.44, sides=12)
        for z in (0.15, TWIN_BREACH - 0.3):
            tube("hoop", "iron", (x, 0.02 * (i - 1), z), (x, 0.02 * (i - 1), z + 0.06), 0.46, sides=12)
    box("plank", "plank_c", (-x_in + 0.05, -0.5, TWIN_BREACH - 0.1), (x_in - 0.05, 0.5, TWIN_BREACH - 0.02), bevel=0.01)
    return "twin", (8.0, 1.24, 3.2)


# Twin buildings: one closed 10 x 6 m chassis (a 4.6 m box with a navmesh footprint), two looks. The front (the
# doors) faces -y (the game's +z). A map puts the gun tower in the west and the warehouse in the east.
HALL_HALF = (5.0, 3.0)
HALL_WALL = 4.6


def bastion_tower():
    """Marine gun tower, 10 x 6 m, squat and angular: battered stone base, walls to 4.4 m with a cordon and gun
    ports, merlons to 5.0 m, one corner fallen in. A door on the front (-y)."""
    rng = random.Random(101)
    hx, hy = HALL_HALF[0] - 0.08, HALL_HALF[1] - 0.08     # the stone faces stand 0.06 proud of this
    ch = 1.15                                              # the chamfered corners: the tower reads angular
    top = 4.4
    # battered plinth: the full chassis, 0.9 m high
    box("plinth", "mortar", (-hx, -hy + ch, 0.0), (hx, hy - ch, 0.9), bevel=0.0)
    box("plinth", "mortar", (-hx + ch, -hy, 0.0), (hx - ch, hy, 0.9), bevel=0.0)
    for sy in (-1, 1):
        stone_face(rng, -hx + ch, hx - ch, 0.0, 0.9, sy * hy, sy * 0.06, rows=2, cols=10)
    for sx in (-1, 1):
        stone_face(rng, -hy + ch, hy - ch, 0.0, 0.9, sx * hx, sx * 0.06, rows=2, cols=5, axis="y")
    # the walls, set back 0.12 m above the plinth; the +x +y corner has fallen in to 2.6 m
    w, d = hx - 0.12, hy - 0.12
    def wall_block(x0, x1, y0, y1, h):
        box("core", "mortar", (x0, y0, 0.9), (x1, y1, h), bevel=0.0)
    wall_block(-w, w - 2.6, -d + ch, d - ch, top)
    wall_block(-w + ch, w - 2.6, -d, d, top)
    wall_block(w - 2.6, w, -d + ch, 0.4, top)
    wall_block(w - 2.6, w - ch, -d, 0.4, top)
    wall_block(w - 2.6, w, 0.4, d - ch, 2.6)                # the fallen corner
    wall_block(w - 2.6, w - ch, 0.4, d, 2.6)
    for sy in (-1, 1):
        stone_face(rng, -w + ch, w - 2.6 if sy > 0 else w - ch, 0.9, top, sy * d, sy * 0.06, rows=8, cols=9)
    stone_face(rng, w - 2.6, w - ch, 0.9, 2.6, d, 0.06, rows=4, cols=2)
    stone_face(rng, -d + ch, d - ch, 0.9, top, -w, -0.06, rows=8, cols=5, axis="y")
    stone_face(rng, -d + ch, 0.4, 0.9, top, w, 0.06, rows=8, cols=3, axis="y")
    stone_face(rng, 0.4, d - ch, 0.9, 2.6, w, 0.06, rows=4, cols=2, axis="y")
    # cordon and parapet (merlons) on the whole part; jagged stones on the fallen corner
    box("cordon", "stone_c", (-w - 0.1, -d - 0.1, 3.05), (w - 2.6, d + 0.1, 3.25), bevel=0.03)
    box("cordon", "stone_c", (w - 2.6, -d - 0.1, 3.05), (w + 0.1, 0.4, 3.25), bevel=0.03)
    for x in [-w + 0.5 + i * 1.05 for i in range(8)]:
        if x < w - 2.9:
            for sy in (-1, 1):
                box("merlon", "stone_a", (x - 0.32, sy * d - 0.32, top), (x + 0.32, sy * d + 0.32, top + 0.6), bevel=0.04)
    for y in (-d + 1.5, 0.0):
        box("merlon", "stone_a", (-w - 0.02, y - 0.32, top), (-w + 0.62, y + 0.32, top + 0.6), bevel=0.04)
    for i in range(7):
        x = w - 2.4 + rng.uniform(0, 2.0)
        y = 0.6 + rng.uniform(0, d - 0.9)
        sz = rng.uniform(0.35, 0.6)
        box("broken", rng.choice(("stone_a", "stone_b", "stone_c")), (x - sz / 2, y - sz / 2, 2.6), (x + sz / 2, y + sz / 2, 2.6 + sz * 0.8),
            bevel=0.03, rot=(rng.uniform(-12, 12), rng.uniform(-12, 12), rng.uniform(0, 80)))
    # gun ports with barrels looking out, a heavy door on the front, a navy banner
    for x in (-3.2, -0.6):
        for sy in (-1, 1):
            box("port", "iron", (x - 0.35, sy * d - sy * 0.05 - 0.05, 2.15), (x + 0.35, sy * d + sy * 0.02 + 0.05, 2.75), bevel=0.0)
            tube("barrel", "iron", (x, sy * d, 2.45), (x, sy * (d + 0.7), 2.47), 0.17, 0.13, sides=10)
    box("door_frame", "stone_c", (1.0, -d - 0.08, 0.0), (2.6, -d + 0.04, 2.5), bevel=0.02)
    plank_row(rng, 1.15, 2.45, -d - 0.11, -d - 0.06, 0.0, 2.3, 6, colours=("wood_dark", "plank_b"))
    for z in (0.5, 1.7):
        box("door_band", "iron", (1.15, -d - 0.125, z), (2.45, -d - 0.105, z + 0.08), bevel=0.0)
    tube("banner_pole", "wood_dark", (-w + 0.6, -d + 0.6, top), (-w + 0.6, -d + 0.6, top + 2.2), 0.06, sides=8)
    box("banner", "navy", (-w + 0.66, -d + 0.58, top + 1.2), (-w + 1.9, -d + 0.62, top + 2.1), bevel=0.0)
    return "hall", (10.0, 6.0, HALL_WALL)


def warehouse():
    """Smugglers' timber warehouse, 10 x 6 m: stone footing, plank walls to 4.2 m, double loading doors on the front
    (-y), a loft door and a hoist beam with its rope and hook at one gable, a tarred plank roof."""
    rng = random.Random(103)
    hx, hy = HALL_HALF[0] - 0.04, HALL_HALF[1] - 0.04
    eave = 4.2
    box("footing", "mortar", (-hx, -hy, 0.0), (hx, hy, 0.45), bevel=0.0)
    for sy in (-1, 1):
        stone_face(rng, -hx, hx, 0.0, 0.45, sy * hy, sy * 0.035, rows=1, cols=12)
    for sx in (-1, 1):
        stone_face(rng, -hy, hy, 0.0, 0.45, sx * hx, sx * 0.035, rows=1, cols=6, axis="y")
    w, d = hx - 0.06, hy - 0.06
    box("core", "plank_b", (-w, -d, 0.45), (w, d, eave), bevel=0.0)
    for sy in (-1, 1):   # vertical boards on the long walls
        plank_row(rng, -w, w, sy * d - 0.03 if sy > 0 else -d - 0.03, sy * d + 0.03 if sy > 0 else -d + 0.03, 0.45, eave, 26)
    for sx in (-1, 1):
        plank_row(rng, sx * w - 0.03, sx * w + 0.03, -d, d, 0.45, eave, 16, along="y")
    for sx in (-1, 0, 1):
        for sy in (-1, 1):
            x = sx * (w - 0.08)
            box("post", "wood_dark", (x - 0.11, sy * d - 0.06, 0.45), (x + 0.11, sy * d + 0.06, eave), bevel=0.012)
    for sy in (-1, 1):
        box("beam", "wood_dark", (-w, sy * d - 0.07, eave - 0.2), (w, sy * d + 0.07, eave), bevel=0.012)
    # double loading doors on the front, braced, with a crossbar
    for x0, x1 in ((-2.1, -0.05), (0.05, 2.1)):
        plank_row(rng, x0, x1, -d - 0.05, -d - 0.02, 0.45, 3.2, 6, colours=("wood_dark", "plank_a"))
        box("brace", "plank_c", (x0 + 0.1, -d - 0.06, 1.7), (x1 - 0.1, -d - 0.045, 1.85), bevel=0.0, rot=(0, 28 if x0 < 0 else -28, 0))
    box("door_frame", "wood_dark", (-2.25, -d - 0.05, 3.2), (2.25, -d - 0.01, 3.4), bevel=0.01)
    box("crossbar", "iron", (-2.0, -d - 0.07, 1.9), (2.0, -d - 0.05, 2.0), bevel=0.0)
    # the roof: ridge along x, overhanging the gables; the hoist beam out of the +x gable with its loft door
    import math
    rise = 1.9
    for sx in (-1, 1):
        for i in range(6):
            z0 = eave + i * rise / 6
            half = d * (1 - (i + 0.5) / 6)
            box("gable", "plank_a", (sx * w - 0.06, -half, z0), (sx * w + 0.06, half, z0 + rise / 6 + 0.005), bevel=0.0)
    pitch = math.degrees(math.atan2(rise, d))
    slope = math.hypot(rise, d) + 0.35
    for sy in (-1, 1):
        for r in range(7):
            t0 = r / 7
            mid_y = sy * (d + 0.28) * (1 - t0 - 0.5 / 7)
            mid_z = eave - 0.05 + rise * (t0 + 0.5 / 7) * (1 + 0.28 / d) - 0.06
            box("roof", "wood_dark" if r % 2 else "plank_b", (-w - 0.4, mid_y - slope / 14 - 0.03, mid_z - 0.05), (w + 0.4, mid_y + slope / 14 + 0.03, mid_z + 0.05),
                bevel=0.01, rot=(sy * -pitch, 0, 0))
    box("ridge", "wood_dark", (-w - 0.42, -0.12, eave + rise - 0.02), (w + 0.42, 0.12, eave + rise + 0.12), bevel=0.02)
    box("loft_door", "wood_dark", (w + 0.02, -0.6, eave - 0.1), (w + 0.07, 0.6, eave + 1.0), bevel=0.0)
    box("hoist_beam", "wood_dark", (w - 0.6, -0.14, eave + 1.15), (w + 1.5, 0.14, eave + 1.42), bevel=0.02)
    tube("hoist_rope", "rope", (w + 1.3, 0.0, eave + 1.15), (w + 1.3, 0.0, eave - 0.9), 0.03, sides=6)
    tube("pulley", "iron", (w + 1.3, -0.08, eave + 1.05), (w + 1.3, 0.08, eave + 1.05), 0.13, sides=10)
    box("hook", "iron", (w + 1.24, -0.04, eave - 1.15), (w + 1.36, 0.04, eave - 0.9), bevel=0.0)
    for x in (-3.6, 3.6):   # small high windows, lit
        box("window", "glass_warm", (x - 0.35, -d - 0.04, 2.7), (x + 0.35, -d - 0.02, 3.3), bevel=0.0)
        box("shutter", "smuggler_red", (x - 0.62, -d - 0.06, 2.65), (x - 0.38, -d - 0.035, 3.35), bevel=0.0)
        box("shutter", "smuggler_red", (x + 0.38, -d - 0.06, 2.65), (x + 0.62, -d - 0.035, 3.35), bevel=0.0)
    return "hall", (10.0, 6.0, HALL_WALL)


# Fog Harbour's pieces. Twins on one chassis each: fort_wall / river_wall (8 x 1.6 m, 4.5 m), gate_tower / fish_shop
# (4 x 4 m closed, 6.5 m), gate_span / market_roof (a 48 degree roof over a 5 m passage, from 4.2 m up),
# drawbridge / stone_bridge (a 9 x 5 m deck with 0.9 m rails, standing in a channel 1 m deep). The bell tower stands on the middle
# line; the fish stall is the twin of the marine stall by a given box. The outer side of a wall is +y.


def fort_wall():
    """Fort curtain wall, 8 m long, 1.6 m thick, 4.0 m to the wall-walk, merlons on the outer (+y) side to 4.5 m."""
    rng = random.Random(107)
    x, y = 3.95, 0.72
    box("core", "mortar", (-x, -y, 0.0), (x, y, 4.0), bevel=0.0)
    for sy in (-1, 1):
        stone_face(rng, -x, x, 0.0, 4.0, sy * y, sy * 0.06, rows=5, cols=5)
    box("walk", "stone_c", (-x, -y - 0.02, 3.9), (x, y + 0.02, 4.05), bevel=0.02)
    for i in range(6):
        cx = -x + 0.66 + i * 1.32
        box("merlon", "stone_a", (cx - 0.38, y - 0.4, 4.05), (cx + 0.38, y + 0.06, 4.5), bevel=0.03)
    box("string", "stone_b", (-x, y, 2.4), (x, y + 0.06, 2.55), bevel=0.0)
    return "wall", (8.0, 1.6, 4.5)


def river_wall():
    """Riverside warehouse backs, 8 m long, 1.6 m deep: a stone footing, timber upper walls with small windows,
    nets hung to dry on the river (+y) side, a lean-to roof edge. The fort wall's twin."""
    rng = random.Random(109)
    x, y = 3.95, 0.74
    box("footing", "mortar", (-x, -y, 0.0), (x, y, 1.5), bevel=0.0)
    for sy in (-1, 1):
        stone_face(rng, -x, x, 0.0, 1.5, sy * y, sy * 0.05, rows=2, cols=7)
    box("core", "plank_b", (-x, -y + 0.04, 1.5), (x, y - 0.04, 3.9), bevel=0.0)
    for sy in (-1, 1):
        plank_row(rng, -x, x, sy * (y - 0.04) - 0.02, sy * (y - 0.04) + 0.02, 1.5, 3.9, 14)
    for cx in (-2.6, 0.0, 2.6):
        box("post", "wood_dark", (cx - 0.1, -y - 0.01, 1.5), (cx + 0.1, y + 0.01, 3.9), bevel=0.01)
    for cx in (-1.3, 1.3):
        box("window", "glass_warm", (cx - 0.3, y - 0.03, 2.6), (cx + 0.3, y + 0.03, 3.1), bevel=0.0)
    box("roof", "slate", (-x - 0.05, -y - 0.05, 3.9), (x + 0.05, y + 0.05, 4.2), bevel=0.02)
    box("roof_ridge", "wood_dark", (-x, -0.15, 4.2), (x, 0.15, 4.45), bevel=0.02)
    box("net", "rope", (-3.2, y + 0.01, 1.95), (-0.4, y + 0.05, 3.3), bevel=0.0)
    box("net_float", "ochre", (-3.2, y + 0.02, 3.2), (-0.4, y + 0.08, 3.32), bevel=0.0)
    return "wall", (8.0, 1.6, 4.5)


def gate_tower():
    """Gatehouse tower, 4 x 4 m: stone to 6.0 m with arrow slits, merlons to 6.6 m, a navy banner on the gate side."""
    rng = random.Random(113)
    h = 1.92
    box("core", "mortar", (-h, -h, 0.0), (h, h, 6.0), bevel=0.0)
    for sy in (-1, 1):
        stone_face(rng, -h, h, 0.0, 6.0, sy * h, sy * 0.06, rows=7, cols=3)
    for sx in (-1, 1):
        stone_face(rng, -h, h, 0.0, 6.0, sx * h, sx * 0.06, rows=7, cols=3, axis="y")
    box("cap", "stone_c", (-h - 0.08, -h - 0.08, 5.9), (h + 0.08, h + 0.08, 6.08), bevel=0.03)
    for i in range(3):
        c = -h + 0.55 + i * 1.4
        for sx, sy in ((c, -h), (c, h)):
            box("merlon", "stone_a", (sx - 0.3, sy - 0.3, 6.08), (sx + 0.3, sy + 0.3, 6.6), bevel=0.03)
        for sx, sy in ((-h, c), (h, c)):
            box("merlon", "stone_a", (sx - 0.3, sy - 0.3, 6.08), (sx + 0.3, sy + 0.3, 6.6), bevel=0.03)
    for z in (2.6, 4.4):
        for sy in (-1, 1):
            box("slit", "iron", (-0.08, sy * h - 0.05, z), (0.08, sy * h + 0.07 * sy, z + 0.8), bevel=0.0)
    box("banner", "navy", (h + 0.06, -0.55, 3.0), (h + 0.1, 0.55, 5.4), bevel=0.0)
    box("banner_rod", "brass", (h + 0.02, -0.7, 5.4), (h + 0.16, 0.7, 5.5), bevel=0.0)
    return "block", (4.0, 4.0, 6.5)


def fish_shop():
    """Fishmonger's house, 4 x 4 m: a stone ground floor with a shop window, a plank upper floor, a steep slate roof to
    6.4 m, a fish sign. The gate tower's twin."""
    rng = random.Random(127)
    h = 1.94
    box("ground", "mortar", (-h, -h, 0.0), (h, h, 2.4), bevel=0.0)
    for sy in (-1, 1):
        stone_face(rng, -h, h, 0.0, 2.4, sy * h, sy * 0.04, rows=3, cols=3)
    for sx in (-1, 1):
        stone_face(rng, -h, h, 0.0, 2.4, sx * h, sx * 0.04, rows=3, cols=3, axis="y")
    box("upper", "plank_a", (-h, -h, 2.4), (h, h, 4.7), bevel=0.0)
    for sx in (-1, 1):
        plank_row(rng, sx * h - 0.02, sx * h + 0.02, -h, h, 2.4, 4.7, 8, along="y")
    for sy in (-1, 1):
        plank_row(rng, -h, h, sy * h - 0.02, sy * h + 0.02, 2.4, 4.7, 8)
    box("shop_window", "glass_warm", (-1.2, -h - 0.04, 0.9), (0.4, -h - 0.01, 1.9), bevel=0.0)
    box("shop_door", "wood_dark", (0.7, -h - 0.04, 0.0), (1.5, -h - 0.01, 2.1), bevel=0.0)
    box("sill", "stone_c", (-1.3, -h - 0.04, 0.82), (0.5, -h + 0.02, 0.9), bevel=0.0)
    import math
    rise = 1.7
    for i in range(6):
        z0 = 4.7 + i * rise / 6
        half = h * (1 - (i + 0.5) / 6)
        for sx in (-1, 1):
            box("gable", "plank_c", (sx * h - 0.05, -half, z0), (sx * h + 0.05, half, z0 + rise / 6 + 0.005), bevel=0.0)
    pitch = math.degrees(math.atan2(rise, h))
    slope = math.hypot(rise, h) + 0.2
    for sy in (-1, 1):
        for r in range(5):
            t0 = r / 5
            mid_y = sy * (h + 0.15) * (1 - t0 - 0.1)
            mid_z = 4.66 + rise * (t0 + 0.1) * (1 + 0.15 / h)
            box("roof", "slate" if r % 2 else "iron", (-h - 0.15, mid_y - slope / 10 - 0.03, mid_z - 0.05), (h + 0.15, mid_y + slope / 10 + 0.03, mid_z + 0.05),
                bevel=0.01, rot=(sy * -pitch, 0, 0))
    box("sign_arm", "iron", (-0.1, -h - 0.9, 3.0), (0.1, -h, 3.08), bevel=0.0)
    box("sign", "sea_green", (-0.05, -h - 0.85, 2.3), (0.05, -h - 0.2, 2.95), bevel=0.0)
    box("sign_fish", "fish", (-0.08, -h - 0.75, 2.5), (0.08, -h - 0.3, 2.75), bevel=0.0)
    return "block", (4.0, 4.0, 6.5)


def gate_span():
    """The gatehouse's upper room over a 5 m passage, from 4.2 m up: an arch, a raised portcullis, stone walls and a
    steep slate roof (48 degrees: nothing to stand on)."""
    rng = random.Random(131)
    w, d = 2.5, 2.0
    box("floor", "mortar", (-w, -d, 4.2), (w, d, 4.6), bevel=0.0)
    for sy in (-1, 1):
        box("wall", "mortar", (-w, min(sy * d, sy * (d - 0.3)), 4.6), (w, max(sy * d, sy * (d - 0.3)), 5.2), bevel=0.0)
        stone_face(rng, -w, w, 4.2, 5.2, sy * d, sy * 0.05, rows=2, cols=5)
        for sx in (-1, 1):   # the arch over the passage: stepped corbels from each tower and a keystone
            for step, (out, low) in enumerate(((0.0, 3.3), (0.4, 3.6), (0.8, 3.9))):
                x0, x1 = sorted((sx * (w - out), sx * (w - out - 0.4)))
                box("corbel", "stone_c" if step % 2 else "stone_a", (x0, sy * d - 0.1, low), (x1, sy * d + 0.1, 4.2), bevel=0.02)
        box("keystone", "stone_c", (-0.3, sy * d - 0.12, 3.95), (0.3, sy * d + 0.12, 4.3), bevel=0.02)
    for i in range(7):   # the raised portcullis
        x = -2.1 + i * 0.7
        box("bar", "iron", (x - 0.05, 0.4, 3.4), (x + 0.05, 0.5, 4.2), bevel=0.0)
    box("rail", "iron", (-2.2, 0.38, 3.4), (2.2, 0.52, 3.5), bevel=0.0)
    rise = 2.2
    pitch = math.degrees(math.atan2(rise, d))
    slope = math.hypot(rise, d) + 0.2
    for sy in (-1, 1):
        for r in range(5):
            t0 = r / 5
            mid_y = sy * (d + 0.1) * (1 - t0 - 0.1)
            mid_z = 5.2 + rise * (t0 + 0.1) * (1 + 0.1 / d) - 0.05
            box("roof", "slate" if r % 2 else "iron", (-w - 0.1, mid_y - slope / 10 - 0.03, mid_z - 0.05), (w + 0.1, mid_y + slope / 10 + 0.03, mid_z + 0.05),
                bevel=0.01, rot=(sy * -pitch, 0, 0))
    for sx in (-1, 1):
        for i in range(4):
            z0 = 5.2 + i * rise / 4
            half = d * (1 - (i + 0.5) / 4)
            box("gable", "stone_b", (sx * w - 0.08, -half, z0), (sx * w + 0.08, half, z0 + rise / 4), bevel=0.0)
    return "span", (5.0, 4.0, 4.2)


def market_roof():
    """The fish market's roof over its 5 m arcade, from 4.2 m up: timber beams, a slate roof (48 degrees), lanterns
    and a rack of hanging fish under it. The gate span's twin."""
    rng = random.Random(137)
    w, d = 2.5, 2.0
    for sy in (-1, 1):
        box("beam", "wood_dark", (-w, sy * d - 0.12, 4.2), (w, sy * d + 0.12, 4.55), bevel=0.02)
    for sx in (-1, 0, 1):
        box("tie", "wood_dark", (sx * 2.3 - 0.1, -d, 4.3), (sx * 2.3 + 0.1, d, 4.5), bevel=0.01)
    rise = 2.2
    pitch = math.degrees(math.atan2(rise, d))
    slope = math.hypot(rise, d) + 0.2
    for sy in (-1, 1):
        for r in range(5):
            t0 = r / 5
            mid_y = sy * (d + 0.1) * (1 - t0 - 0.1)
            mid_z = 4.55 + rise * (t0 + 0.1) * (1 + 0.1 / d) - 0.05
            box("roof", "slate" if r % 2 else "plank_b", (-w - 0.15, mid_y - slope / 10 - 0.03, mid_z - 0.05), (w + 0.15, mid_y + slope / 10 + 0.03, mid_z + 0.05),
                bevel=0.01, rot=(sy * -pitch, 0, 0))
    box("rack", "wood_dark", (-1.8, -0.06, 3.5), (1.8, 0.06, 3.6), bevel=0.0)
    for i in range(9):
        x = -1.6 + i * 0.4
        box("fish", rng.choice(("fish", "fish", "sea_green")), (x - 0.06, -0.04, 2.9 - rng.uniform(0, 0.15)), (x + 0.06, 0.04, 3.48), bevel=0.02)
    for sx in (-1, 1):
        box("lantern", "glass_warm", (sx * 1.9 - 0.12, -0.12, 3.55), (sx * 1.9 + 0.12, 0.12, 3.85), bevel=0.0)
        box("lantern_hook", "iron", (sx * 1.9 - 0.02, -0.02, 3.85), (sx * 1.9 + 0.02, 0.02, 4.25), bevel=0.0)
    return "span", (5.0, 4.0, 4.2)


# A bridge stands IN its channel: the piece's origin is on the bed of a channel BRIDGE_DECK deep, the deck's top is
# level with the banks. The map's height function owns the channel (its depth under the bridge must be BRIDGE_DECK).
BRIDGE_DECK = 1.0


def _bridge_rails(rng, colour_a, colour_b, stone):
    z = BRIDGE_DECK
    for sy in (-1, 1):
        if stone:
            box("parapet", "mortar", (-4.45, sy * 2.35 - 0.13, z), (4.45, sy * 2.35 + 0.13, z + 0.85), bevel=0.0)
            for face in (-1, 1):
                stone_face(rng, -4.45, 4.45, z, z + 0.85, sy * 2.35 + face * 0.13, face * 0.02, rows=2, cols=8)
            box("coping", "stone_c", (-4.48, sy * 2.35 - 0.15, z + 0.85), (4.48, sy * 2.35 + 0.15, z + 0.94), bevel=0.02)
        else:
            for x in (-4.3, -2.15, 0.0, 2.15, 4.3):
                box("rail_post", colour_b, (x - 0.08, sy * 2.35 - 0.08, z), (x + 0.08, sy * 2.35 + 0.08, z + 0.94), bevel=0.01)
            box("rail", colour_a, (-4.45, sy * 2.35 - 0.06, z + 0.8), (4.45, sy * 2.35 + 0.06, z + 0.92), bevel=0.01)
            box("rail_low", colour_a, (-4.45, sy * 2.35 - 0.05, z + 0.4), (4.45, sy * 2.35 + 0.05, z + 0.5), bevel=0.0)


def drawbridge():
    """The gate's drawbridge, let down over the moat: a 9 x 5 m plank deck on a pile trestle (the deck 1 m above the
    moat's bed), iron bands, timber rails, and its two chains running up to the gatehouse (+x)."""
    rng = random.Random(139)
    z = BRIDGE_DECK
    box("deck_core", "wood_dark", (-4.5, -2.5, z - 0.3), (4.5, 2.5, z - 0.06), bevel=0.0)
    plank_row(rng, -4.5, 4.5, -2.45, 2.45, z - 0.06, z, 18)
    for x in (-3.0, 0.0, 3.0):
        box("band", "iron", (x - 0.06, -2.48, z - 0.02), (x + 0.06, 2.48, z + 0.01), bevel=0.0)
    for x in (-3.4, -1.1, 1.1, 3.4):   # the trestle: a pile under each side and a cross beam, standing in the water
        for sy in (-1, 1):
            tube("pile", "wood_dark", (x, sy * 2.2, 0.0), (x, sy * 2.2, z - 0.3), 0.17, sides=8)
        box("cross_beam", "wood", (x - 0.1, -2.42, z - 0.5), (x + 0.1, 2.42, z - 0.3), bevel=0.01)
    for sy in (-1, 1):
        box("skirt", "plank_b", (-4.5, sy * 2.46 - 0.04, z - 0.3), (4.5, sy * 2.46 + 0.04, z - 0.02), bevel=0.0)
    _bridge_rails(rng, "plank_c", "wood_dark", False)
    for sy in (-1, 1):
        tube("chain", "iron", (-2.5, sy * 2.35, z + 0.94), (5.5, sy * 2.35, z + 4.3), 0.06, sides=6)
    return "bridge", (9.0, 5.0, BRIDGE_DECK)


def stone_bridge():
    """A stone bridge over the river: a 9 x 5 m paved deck (1 m above the river's bed) on three piers with pointed
    cutwaters, stone parapets. The drawbridge's twin."""
    rng = random.Random(149)
    z = BRIDGE_DECK
    box("deck", "stone_b", (-4.5, -2.5, z - 0.35), (4.5, 2.5, z), bevel=0.0)
    for i in range(9):
        box("pave", rng.choice(("stone_a", "stone_c")), (-4.5 + i + 0.02, -2.2, z - 0.02), (-3.5 + i - 0.02, 2.2, z + 0.01), bevel=0.0)
    for sy in (-1, 1):   # the arch ring on each face: a band of stones under the deck's edge
        stone_face(rng, -4.5, 4.5, z - 0.35, z, sy * 2.46, sy * 0.03, rows=1, cols=12)
    for x in (-3.0, 0.0, 3.0):
        box("pier", "mortar", (x - 0.55, -2.44, 0.0), (x + 0.55, 2.44, z - 0.35), bevel=0.0)
        for sy in (-1, 1):
            stone_face(rng, x - 0.55, x + 0.55, 0.0, z - 0.35, sy * 2.44, sy * 0.03, rows=2, cols=2)
    _bridge_rails(rng, "stone_c", "stone_b", True)
    return "bridge", (9.0, 5.0, BRIDGE_DECK)


def bell_tower():
    """The fort's bell tower, 4.5 x 4.5 m: a stone shaft to 10 m with a door, an open belfry with its bell to 12.6 m,
    a slate spire to 15.5 m and a weather vane."""
    rng = random.Random(151)
    h = 2.17
    box("core", "mortar", (-h, -h, 0.0), (h, h, 10.0), bevel=0.0)
    for sy in (-1, 1):
        stone_face(rng, -h, h, 0.0, 10.0, sy * h, sy * 0.06, rows=10, cols=3)
    for sx in (-1, 1):
        stone_face(rng, -h, h, 0.0, 10.0, sx * h, sx * 0.06, rows=10, cols=3, axis="y")
    box("cornice", "stone_c", (-h - 0.15, -h - 0.15, 9.9), (h + 0.15, h + 0.15, 10.15), bevel=0.03)
    for sx in (-1, 1):
        for sy in (-1, 1):
            box("pier", "stone_a", (sx * h - 0.45 if sx > 0 else -h, sy * h - 0.45 if sy > 0 else -h, 10.15), (h if sx > 0 else -h + 0.45, h if sy > 0 else -h + 0.45, 12.5), bevel=0.02)
    box("belfry_floor", "stone_b", (-h, -h, 10.15), (h, h, 10.3), bevel=0.0)
    tube("bell", "brass", (0, 0, 10.6), (0, 0, 11.7), 0.75, 0.4, sides=12)
    tube("bell_lip", "brass", (0, 0, 10.55), (0, 0, 10.7), 0.82, sides=12)
    box("yoke", "wood_dark", (-1.6, -0.12, 11.7), (1.6, 0.12, 11.95), bevel=0.01)
    box("belfry_top", "stone_c", (-h - 0.1, -h - 0.1, 12.5), (h + 0.1, h + 0.1, 12.8), bevel=0.03)
    for i in range(6):   # the spire: a stepped slate pyramid, square like the shaft
        half = (h + 0.1) * (1 - i / 6)
        box("spire", "slate" if i % 2 == 0 else "iron", (-half, -half, 12.8 + i * 0.42), (half, half, 12.8 + (i + 1) * 0.42 + 0.01), bevel=0.02)
    tube("vane_rod", "iron", (0, 0, 15.3), (0, 0, 16.2), 0.04, sides=6)
    box("vane", "brass", (-0.5, -0.02, 15.85), (0.5, 0.02, 16.05), bevel=0.0)
    box("door", "wood_dark", (-0.6, -h - 0.07, 0.0), (0.6, -h - 0.02, 2.3), bevel=0.01)
    box("door_arch", "stone_c", (-0.75, -h - 0.08, 2.3), (0.75, -h - 0.02, 2.55), bevel=0.01)
    for z in (4.0, 7.0):
        box("window", "glass_warm", (-0.2, -h - 0.05, z), (0.2, -h - 0.01, z + 0.9), bevel=0.0)
    return "tower", (4.5, 4.5, 12.5)


def fish_stall():
    """Fish market stall, 3 x 2 m, on the harbour stall's chassis (the same posts and counter, so one wrapper shape
    fits both): fish laid on ice in crates on the counter, a striped sea-green awning, a fish sign under it."""
    rng = random.Random(157)
    for x in (-1.4, 1.4):
        for y in (-0.9, 0.9):
            box("post", "wood_dark", (x - 0.06, y - 0.06, 0.0), (x + 0.06, y + 0.06, 2.3 if y > 0 else 2.0), bevel=0.012)
    plank_row(rng, -1.5, 1.5, -1.0, 0.2, 0.86, 0.92, 7)
    box("counter_front", "plank_b", (-1.5, -1.0, 0.25), (1.5, -0.95, 0.86), bevel=0.0)
    for i in range(3):
        x0 = -1.38 + i * 0.94
        box("crate", "plank_c", (x0, -0.9, 0.92), (x0 + 0.86, 0.1, 1.08), bevel=0.01)
        box("ice", "ice", (x0 + 0.05, -0.85, 1.02), (x0 + 0.81, 0.05, 1.1), bevel=0.0)
        for k in range(4):
            fx = x0 + 0.1 + k * 0.18
            box("fish", "fish", (fx, -0.75, 1.09), (fx + 0.12, -0.1, 1.17), bevel=0.02, rot=(0, 0, rng.uniform(-15, 15)))
    for i in range(6):   # striped awning sloping to the front
        x0 = -1.65 + i * 0.55
        box("awning", "sea_green" if i % 2 == 0 else "bone", (x0, -1.25, 2.02), (x0 + 0.55, 1.05, 2.07), bevel=0.0, rot=(8, 0, 0))
    box("sign", "sea_green", (-0.5, -1.0, 1.9), (0.5, -0.96, 2.0), bevel=0.0)
    box("sign_fish", "fish", (-0.3, -1.02, 1.92), (0.3, -0.99, 1.98), bevel=0.0)
    return "box", (3.0, 2.0, 2.2)


def net_shed():
    """Fishermen's net shed, 6 x 5 m: a stone footing, tarred plank walls to 2.8 m, a slate gable roof to 4.5 m, a
    double door on the front (-y), a net hung to dry on one gable. A cheap building (a quarter of the hut's
    triangles) for the banks and the quays."""
    rng = random.Random(163)
    w, d, eave = 3.0, 2.5, 2.8
    box("footing", "mortar", (-w, -d, 0.0), (w, d, 0.4), bevel=0.0)
    box("core", "plank_b", (-w + 0.04, -d + 0.04, 0.4), (w - 0.04, d - 0.04, eave), bevel=0.0)
    for sy in (-1, 1):
        plank_row(rng, -w, w, min(sy * d, sy * (d - 0.05)), max(sy * d, sy * (d - 0.05)), 0.4, eave, 10, colours=("wood_dark", "plank_b", "wood"))
    for sx in (-1, 1):
        plank_row(rng, min(sx * w, sx * (w - 0.05)), max(sx * w, sx * (w - 0.05)), -d, d, 0.4, eave, 8, along="y", colours=("wood_dark", "plank_b", "wood"))
    for sx in (-1, 1):
        for sy in (-1, 1):
            box("post", "wood_dark", (sx * w - 0.09, sy * d - 0.09, 0.4), (sx * w + 0.09, sy * d + 0.09, eave), bevel=0.01)
    box("door", "plank_a", (-1.1, -d - 0.04, 0.4), (1.1, -d + 0.02, 2.4), bevel=0.0)
    box("door_split", "wood_dark", (-0.04, -d - 0.05, 0.4), (0.04, -d, 2.4), bevel=0.0)
    box("door_bar", "iron", (-1.0, -d - 0.06, 1.35), (1.0, -d - 0.03, 1.45), bevel=0.0)
    box("window", "glass_warm", (1.7, -d - 0.03, 1.5), (2.3, -d + 0.02, 2.1), bevel=0.0)
    rise = 1.7
    for sx in (-1, 1):
        for i in range(4):
            z0 = eave + i * rise / 4
            half = d * (1 - (i + 0.5) / 4)
            box("gable", "plank_c", (sx * w - 0.05, -half, z0), (sx * w + 0.05, half, z0 + rise / 4 + 0.005), bevel=0.0)
    pitch = math.degrees(math.atan2(rise, d))
    slope = math.hypot(rise, d) + 0.3
    for sy in (-1, 1):
        for r in range(4):
            t0 = r / 4
            mid_y = sy * (d + 0.2) * (1 - t0 - 0.125)
            mid_z = eave - 0.04 + rise * (t0 + 0.125) * (1 + 0.2 / d)
            box("roof", "slate" if r % 2 else "iron", (-w - 0.25, mid_y - slope / 8 - 0.03, mid_z - 0.05), (w + 0.25, mid_y + slope / 8 + 0.03, mid_z + 0.05),
                bevel=0.01, rot=(sy * -pitch, 0, 0))
    box("ridge", "wood_dark", (-w - 0.27, -0.1, eave + rise - 0.02), (w + 0.27, 0.1, eave + rise + 0.1), bevel=0.01)
    box("net", "rope", (w + 0.01, -1.6, 2.0), (w + 0.045, 1.6, 3.4), bevel=0.0)
    box("net_floats", "ochre", (w + 0.01, -1.6, 3.32), (w + 0.045, 1.6, 3.42), bevel=0.0)   # the net hangs above head height
    return "shed", (6.0, 5.0, 2.8)


# Fog Harbour's identity pieces (2026-11-20): flag A is the fort's gate, flag C the fish market, and their twins must
# not look alike. gate_rack is the fish stall's twin (the harbour stall's posts and counter), fish_hall the gun
# tower's twin (the 10 x 6 m hall chassis), fish_crates the sandbags' twin and fish_barrow the hand cart that replaces
# the motor wagon at C (a map gives both of a pair one given box).


def gate_rack():
    """The gate guard's arms table, 3 x 2 m, on the harbour stall's chassis: muskets laid on the counter, small powder
    kegs, a plain navy canopy with a brass trim and a lantern under it."""
    rng = random.Random(167)
    for x in (-1.4, 1.4):
        for y in (-0.9, 0.9):
            box("post", "wood_dark", (x - 0.06, y - 0.06, 0.0), (x + 0.06, y + 0.06, 2.3 if y > 0 else 2.0), bevel=0.012)
    plank_row(rng, -1.5, 1.5, -1.0, 0.2, 0.86, 0.92, 7, colours=("wood_dark", "wood", "plank_b"))
    box("counter_front", "wood_dark", (-1.5, -1.0, 0.25), (1.5, -0.95, 0.86), bevel=0.0)
    box("counter_band", "iron", (-1.5, -1.01, 0.55), (1.5, -0.99, 0.62), bevel=0.0)
    for i, x in enumerate((-1.1, -0.75, -0.4, -0.05)):   # muskets on the counter, butts to the front
        tube("stock", "wood", (x, -0.85, 0.95), (x + 0.05, -0.2, 0.97), 0.045, 0.03, sides=6)
        tube("barrel", "iron", (x + 0.05, -0.2, 0.97), (x + 0.1, 0.15, 0.98), 0.02, sides=6)
    for x in (0.55, 1.05):   # powder kegs
        tube("keg", "plank_a", (x, -0.45, 0.92), (x, -0.45, 1.18), 0.18, 0.18, sides=10)
        for z in (0.97, 1.13):
            tube("hoop", "iron", (x, -0.45, z), (x, -0.45, z + 0.03), 0.19, sides=10)
    box("shot", "iron", (0.35, -0.2, 0.92), (0.8, 0.1, 1.05), bevel=0.02)
    for i in range(6):   # plain navy canopy, sloping to the front
        x0 = -1.65 + i * 0.55
        box("canopy", "navy", (x0, -1.25, 2.02), (x0 + 0.55, 1.05, 2.07), bevel=0.0, rot=(8, 0, 0))
    box("trim", "brass", (-1.65, -1.27, 1.93), (1.65, -1.22, 2.03), bevel=0.0)
    box("lantern", "glass_warm", (-0.12, -0.12, 1.88), (0.12, 0.12, 2.0), bevel=0.0)
    return "box", (3.0, 2.0, 2.2)


def fish_hall():
    """The fish market hall, 10 x 6 m, the gun tower's twin on the hall chassis: a stone footing, sea-green and
    bone plank walls, two wide lit shop windows under striped awnings (above head height), a slate roof with a
    lantern, a big fish sign on the front."""
    rng = random.Random(173)
    hx, hy = HALL_HALF[0] - 0.04, HALL_HALF[1] - 0.04
    eave = 3.9
    box("footing", "mortar", (-hx, -hy, 0.0), (hx, hy, 0.5), bevel=0.0)
    for sy in (-1, 1):
        stone_face(rng, -hx, hx, 0.0, 0.5, sy * hy, sy * 0.035, rows=1, cols=10)
    w, d = hx - 0.06, hy - 0.06
    box("core", "sea_green", (-w, -d, 0.5), (w, d, eave), bevel=0.0)
    for sy in (-1, 1):
        plank_row(rng, -w, w, min(sy * d, sy * (d + 0.03)), max(sy * d, sy * (d + 0.03)), 0.5, eave, 22, colours=("sea_green", "sea_green", "bone"))
    for sx in (-1, 1):
        plank_row(rng, min(sx * w, sx * (w + 0.03)), max(sx * w, sx * (w + 0.03)), -d, d, 0.5, eave, 12, along="y", colours=("sea_green", "bone"))
    for x in (-w, -1.6, 1.6, w):
        for sy in (-1, 1):
            x0, x1 = (x - 0.04, x + 0.08) if x < 0 else (x - 0.08, x + 0.04)
            box("post", "bone", (x0, sy * d - 0.05, 0.5), (x1, sy * d + 0.05, eave), bevel=0.01)
    for sy in (-1, 1):
        box("beam", "bone", (-w, sy * d - 0.05, eave - 0.18), (w, sy * d + 0.05, eave), bevel=0.01)
    for x0, x1 in ((-4.2, -1.9), (1.9, 4.2)):   # wide shop windows on the front (-y), shutters up as awnings
        box("window", "glass_warm", (x0, -d - 0.04, 1.1), (x1, -d - 0.01, 2.3), bevel=0.0)
        box("sill", "bone", (x0 - 0.1, -d - 0.05, 1.0), (x1 + 0.1, -d, 1.1), bevel=0.0)
        for i in range(5):
            xa = x0 + i * (x1 - x0) / 5
            box("awning", "sea_green" if i % 2 == 0 else "bone", (xa, -d - 1.1, 2.55), (xa + (x1 - x0) / 5, -d + 0.02, 2.6), bevel=0.0, rot=(-14, 0, 0))
    box("door", "wood_dark", (-1.1, -d - 0.05, 0.5), (1.1, -d - 0.01, 2.6), bevel=0.0)
    box("door_frame", "bone", (-1.25, -d - 0.06, 2.6), (1.25, -d - 0.01, 2.75), bevel=0.0)
    # the sign over the door: a board with a big fish on it
    box("sign_board", "wood_dark", (-1.5, -d - 0.12, 2.95), (1.5, -d - 0.04, 3.7), bevel=0.01)
    box("sign_fish", "fish", (-1.1, -d - 0.16, 3.15), (0.8, -d - 0.12, 3.5), bevel=0.02)
    box("sign_tail", "fish", (0.8, -d - 0.16, 3.05), (1.2, -d - 0.12, 3.6), bevel=0.02, rot=(0, 30, 0))
    box("sign_eye", "iron", (-0.9, -d - 0.17, 3.33), (-0.8, -d - 0.16, 3.42), bevel=0.0)
    rise = 1.8
    for sx in (-1, 1):
        for i in range(6):
            z0 = eave + i * rise / 6
            half = d * (1 - (i + 0.5) / 6)
            box("gable", "bone", (sx * w - 0.06, -half, z0), (sx * w + 0.06, half, z0 + rise / 6 + 0.005), bevel=0.0)
    pitch = math.degrees(math.atan2(rise, d))
    slope = math.hypot(rise, d) + 0.35
    for sy in (-1, 1):
        for r in range(6):
            t0 = r / 6
            mid_y = sy * (d + 0.28) * (1 - t0 - 0.5 / 6)
            mid_z = eave - 0.05 + rise * (t0 + 0.5 / 6) * (1 + 0.28 / d) - 0.06
            box("roof", "slate" if r % 2 else "iron", (-w - 0.35, mid_y - slope / 12 - 0.03, mid_z - 0.05), (w + 0.35, mid_y + slope / 12 + 0.03, mid_z + 0.05),
                bevel=0.01, rot=(sy * -pitch, 0, 0))
    box("ridge", "bone", (-w - 0.37, -0.12, eave + rise - 0.02), (w + 0.37, 0.12, eave + rise + 0.1), bevel=0.02)
    box("lantern_vent", "slate", (-0.6, -0.6, eave + rise + 0.05), (0.6, 0.6, eave + rise + 0.75), bevel=0.02)
    box("lantern_cap", "iron", (-0.75, -0.75, eave + rise + 0.75), (0.75, 0.75, eave + rise + 0.9), bevel=0.02)
    return "hall", (10.0, 6.0, HALL_WALL)


def _fish_box(rng, x, y, z, w=0.7, d=0.5, h=0.22):
    """One fish box at (x, y) standing on z: a slatted crate, ice, four fish. Returns its top."""
    box("fishbox", rng.choice(("plank_c", "plank_a")), (x - w / 2, y - d / 2, z), (x + w / 2, y + d / 2, z + h), bevel=0.0)
    box("ice", "ice", (x - w / 2 + 0.04, y - d / 2 + 0.04, z + h - 0.06), (x + w / 2 - 0.04, y + d / 2 - 0.04, z + h + 0.01), bevel=0.0)
    for k in range(3):   # a box is about 50 triangles: the stacks are many
        fx = x - w / 2 + 0.12 + k * (w - 0.24) / 2.6
        box("fish", rng.choice(("fish", "fish", "sea_green")), (fx, y - d / 2 + 0.08, z + h), (fx + 0.12, y + d / 2 - 0.08, z + h + 0.06), bevel=0.0,
            rot=(0, 0, rng.uniform(-12, 12)))
    return z + h + 0.06


def fish_crates():
    """The morning's catch on the quay, 4.6 x 2.6 m, 1.15 m high (the sandbags' twin): fish boxes stacked two and
    three high on pallets, a coil of rope, a net thrown over one stack, a basket of scales."""
    rng = random.Random(179)
    for x0 in (-2.25, 0.05):   # two pallets
        box("pallet", "wood", (x0, -1.25, 0.0), (x0 + 2.2, 1.25, 0.12), bevel=0.01)
    for x in (-1.75, -0.95, 0.55, 1.35):
        for y in (-0.8, -0.25, 0.3, 0.85):
            levels = rng.choice((2, 3, 3, 4))
            z = 0.12
            for _ in range(levels):
                if z + 0.28 > 1.13:
                    break
                z = _fish_box(rng, x, y, z, w=0.72, d=0.5, h=0.22)
    box("net", "rope", (0.15, -1.22, 0.85), (2.2, 1.22, 1.13), bevel=0.04)
    box("net_floats", "ochre", (0.15, -1.25, 1.06), (2.2, -1.18, 1.14), bevel=0.0)
    tube("rope_coil", "rope", (-2.1, 1.0, 0.12), (-2.1, 1.0, 0.3), 0.18, sides=10)
    return "box", (4.6, 2.6, 1.15)


def fish_barrow():
    """A fishmonger's hand barrow, 1.8 x 3.4 m, 1.65 m high: two cart wheels, a plank bed with low sides, fish boxes
    stacked on it under a wet net, a basket, the shafts out to the front (-y)."""
    rng = random.Random(181)
    for sx in (-1, 1):   # the wheels
        tube("wheel", "wood_dark", (sx * 0.86, 0.35, 0.5), (sx * 0.76, 0.35, 0.5), 0.5, sides=14)
        tube("hub", "iron", (sx * 0.9, 0.35, 0.5), (sx * 0.72, 0.35, 0.5), 0.1, sides=8)
    tube("axle", "iron", (-0.75, 0.35, 0.5), (0.75, 0.35, 0.5), 0.04, sides=6)
    box("bed", "plank_b", (-0.7, -1.0, 0.6), (0.7, 1.55, 0.72), bevel=0.01)
    for sx in (-1, 1):
        box("side", "plank_a", (sx * 0.7 - 0.04, -1.0, 0.72), (sx * 0.7 + 0.04, 1.55, 1.0), bevel=0.01)
    box("tail", "plank_a", (-0.7, 1.5, 0.72), (0.7, 1.55, 1.0), bevel=0.0)
    for sx in (-1, 1):   # the shafts and a prop leg
        box("shaft", "wood_dark", (sx * 0.55 - 0.04, -1.68, 0.62), (sx * 0.55 + 0.04, -1.0, 0.7), bevel=0.01, rot=(-6, 0, 0))
        box("leg", "wood_dark", (sx * 0.55 - 0.04, -1.0, 0.0), (sx * 0.55 + 0.04, -0.92, 0.62), bevel=0.0)
    z = 0.72
    for row, y in enumerate((-0.7, -0.15, 0.4, 0.95)):
        zz = z
        for _ in range(3 if row % 2 else 4):
            if zz + 0.28 > 1.6:
                break
            zz = _fish_box(rng, -0.33, y, zz, w=0.6, d=0.48, h=0.2)
        zz = z
        for _ in range(2 if row % 2 else 3):
            zz = _fish_box(rng, 0.33, y, zz, w=0.6, d=0.48, h=0.2)
    box("net", "rope", (-0.68, -0.4, 1.38), (0.05, 1.3, 1.62), bevel=0.04)
    tube("basket", "rope", (0.45, 1.25, 1.0), (0.45, 1.25, 1.3), 0.18, 0.22, sides=8)
    return "box", (1.8, 3.4, 1.65)


PIECES = (crate, barrel, low_wall, hut, pier_section, lamp_post, flag_pole_blue, flag_pole_red,
          bastion_wall, lighthouse, stall_blue, stall_red, sack_pile, fence, stone_steps, quay_edge, terrace_wall,
          bastion_breach, cargo_wall, bastion_tower, warehouse,
          fort_wall, river_wall, gate_tower, fish_shop, gate_span, market_roof, drawbridge, stone_bridge, bell_tower, fish_stall,
          net_shed, gate_rack, fish_hall, fish_crates, fish_barrow)
footprints = {}
for build in PIECES:
    name = build.__name__
    if wanted and name not in wanted:
        continue
    kit.reset()
    footprints[name] = build()
    kit.export(ROOT / "assets" / "kit" / f"{name}.glb", preview_dir / f"{name}.png" if preview_dir else None,
               view=(1.0, -1.5, 0.75))
for name, (shape, size) in footprints.items():
    print(f"FOOTPRINT {name}: {shape} {size}")
