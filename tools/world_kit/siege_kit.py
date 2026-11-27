"""Harbour Siege's looks (M8): the carriers' kegs, the longboat and the shop board, built from boxes and tubes.
Writes assets/siege/<name>.glb (the paths scripts/siege/siege_kit.gd loads).

usage: blender -b --factory-startup --python tools/world_kit/siege_kit.py -- [preview_dir]

Game frame of every part: -Z forward, +X right, +Y up; in Blender that is +Y forward, +X right, +Z up (kit.py).
  carrier_keg  the enemy's powder keg, held in front of a carrier: its origin at the keg's middle, 0.56 m tall, a
               red band so the crew reads a carrier at range
  great_keg    the boss's keg: its origin at the keg's middle, 0.9 m tall, brass hoops, a bone cross, two fuses
  longboat     the crew's boat, beached bow first: its origin on the ground under the boat's middle, 7.2 m long,
               the bow toward -Z. The empty BoatZone (SiegeKit.BOAT_ZONE_MARK) marks the zone's centre in front of
               the bow: the game puts that empty on HarbourSiegeMode.BOAT_ZONE. A hero longboat keeps the empty.
  shop_board   the salvage board in the boat zone: its origin on the ground between the posts, 2.3 m tall, the
               face toward -Z, one brass plate for each shop item (SiegeShop.ITEMS, F1-F5)
Colours: kit.PALETTE only.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import kit  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
preview_dir = Path(argv[0]) if argv else None
BOAT_LENGTH = 7.2
ZONE_AHEAD = 7.0     # the zone's centre this far in front of the boat's middle (the boat lies on the shore)
SHOP_PLATES = 5


def g(x, y, z):
    """Game (x, y, z) -> Blender (x, -z, y)."""
    return (x, -z, y)


def gbox(name, colour, lo, hi, bevel=0.02, rot=(0, 0, 0)):
    a, b = g(*lo), g(*hi)
    return kit.box(name, colour, [min(a[i], b[i]) for i in range(3)], [max(a[i], b[i]) for i in range(3)], bevel=bevel, rot=rot)


def gtube(name, colour, start, end, r0, r1=None, sides=12, bevel=0.0):
    return kit.tube(name, colour, g(*start), g(*end), r0, r1, sides=sides, bevel=bevel)


def _keg(h, r, band, hoop, fuses):
    """A keg on end centred on the origin: bulged staves, hoops, a coloured band, a lid and its fuses."""
    lo, mid, hi = -h / 2, 0.0, h / 2
    gtube("staves_low", "wood", (0, lo, 0), (0, mid, 0), r * 0.84, r, sides=14)
    gtube("staves_high", "wood", (0, mid, 0), (0, hi, 0), r, r * 0.84, sides=14)
    for i, y in enumerate((lo + h * 0.1, hi - h * 0.1)):
        gtube(f"hoop_{i}", hoop, (0, y - h * 0.04, 0), (0, y + h * 0.04, 0), r * 0.92, sides=14)
    gtube("band", band, (0, -h * 0.09, 0), (0, h * 0.09, 0), r * 1.03, sides=14)
    gtube("lid", "wood_dark", (0, hi, 0), (0, hi + 0.02, 0), r * 0.74, sides=14)
    for i, (dx, dz) in enumerate(fuses):
        top = (dx + 0.04, hi + h * 0.28, dz + 0.02)
        gtube(f"fuse_{i}", "rope", (dx, hi + 0.02, dz), top, 0.016, sides=6)
        gtube(f"spark_{i}", "glass_warm", top, (top[0] + 0.01, top[1] + 0.04, top[2]), 0.03, 0.01, sides=6)


def carrier_keg():
    kit.reset()
    _keg(0.56, 0.24, "smuggler_red", "iron", [(0.0, 0.0)])
    # the rope sling the carrier holds it by
    gtube("sling", "rope", (-0.25, 0.1, 0.0), (0.25, 0.1, 0.0), 0.02, sides=6)


def great_keg():
    kit.reset()
    _keg(0.9, 0.4, "smuggler_red", "brass", [(-0.12, 0.05), (0.12, -0.05)])
    # a bone cross on the front and the back: the boss's mark
    for face, z in (("front", -0.41), ("back", 0.41)):
        for i, a in enumerate((35, -35)):
            gbox(f"cross_{face}_{i}", "bone", (-0.05, -0.2, z - 0.02), (0.05, 0.2, z + 0.02), bevel=0.01, rot=(0, a, 0))


def longboat():
    kit.reset()
    half = BOAT_LENGTH / 2
    # the hull: a keel and stacked strakes that narrow toward the bow (-Z) and the stern (+Z)
    gbox("keel", "wood_dark", (-0.14, 0.0, -half), (0.14, 0.22, half), bevel=0.04)
    rows = [(-half, 0.25), (-half * 0.7, 0.7), (-half * 0.3, 1.0), (half * 0.3, 1.0), (half * 0.7, 0.75), (half, 0.4)]
    for k in range(len(rows) - 1):
        (z0, w0), (z1, w1) = rows[k], rows[k + 1]
        w = (w0 + w1) / 2
        for side in (-1, 1):
            gbox(f"strake_low_{k}_{side}", "plank_a", (side * (w - 0.08), 0.2, z0), (side * w, 0.6, z1), bevel=0.03)
            gbox(f"strake_high_{k}_{side}", "plank_b", (side * (w + 0.02 - 0.08), 0.6, z0), (side * (w + 0.02), 0.95, z1), bevel=0.03)
            gbox(f"gunwale_{k}_{side}", "wood_dark", (side * (w + 0.06 - 0.12), 0.95, z0), (side * (w + 0.06), 1.03, z1), bevel=0.02)
        gbox(f"floor_{k}", "plank_c", (-w + 0.08, 0.2, z0), (w - 0.08, 0.28, z1), bevel=0.0)
    gtube("stem", "wood_dark", (0.0, 0.2, -half), (0.0, 1.35, -half - 0.25), 0.1, 0.08, sides=8)
    gbox("transom", "plank_b", (-0.42, 0.2, half - 0.08), (0.42, 1.0, half), bevel=0.03)
    for i, z in enumerate((-1.6, 0.0, 1.6)):
        gbox(f"thwart_{i}", "wood", (-0.95, 0.62, z - 0.18), (0.95, 0.7, z + 0.18), bevel=0.02)
    # oars shipped along the thwarts, the blades over the stern
    for side in (-1, 1):
        gtube(f"oar_{side}", "plank_c", (side * 0.55, 0.75, -2.2), (side * 0.6, 0.78, 2.6), 0.035, sides=6)
        gbox(f"blade_{side}", "plank_c", (side * 0.52, 0.74, 2.6), (side * 0.68, 0.8, 3.3), bevel=0.01)
    # a short mast with the crew's pennant and a lantern on the bow
    gtube("mast", "wood_dark", (0.0, 0.28, -0.6), (0.0, 3.2, -0.6), 0.07, 0.05, sides=8)
    gbox("pennant", "navy", (0.04, 2.6, -0.6), (0.08, 3.1, 0.3), bevel=0.0)
    gbox("pennant_trim", "navy_light", (0.045, 2.65, 0.15), (0.085, 3.05, 0.27), bevel=0.0)
    gtube("lantern_post", "iron", (0.0, 1.35, -half - 0.25), (0.0, 1.6, -half - 0.25), 0.02, sides=6)
    gbox("lantern", "glass_warm", (-0.09, 1.6, -half - 0.34), (0.09, 1.82, -half - 0.16), bevel=0.02)
    gbox("lantern_cap", "iron", (-0.11, 1.82, -half - 0.36), (0.11, 1.87, -half - 0.14), bevel=0.01)
    kit.marker("BoatZone", g(0.0, 0.0, -ZONE_AHEAD))


def shop_board():
    kit.reset()
    for side in (-1, 1):
        gtube(f"post_{side}", "wood_dark", (side * 0.8, 0.0, 0.0), (side * 0.8, 2.3, 0.0), 0.07, sides=8)
    gbox("board", "plank_a", (-0.75, 0.9, -0.08), (0.75, 2.0, 0.04), bevel=0.03)
    gbox("frame_top", "wood_dark", (-0.8, 2.0, -0.1), (0.8, 2.08, 0.06), bevel=0.01)
    gbox("frame_low", "wood_dark", (-0.8, 0.84, -0.1), (0.8, 0.92, 0.06), bevel=0.01)
    gbox("roof_l", "tile_a", (-0.98, 2.2, -0.3), (0.02, 2.28, 0.2), bevel=0.01, rot=(0, -12, 0))
    gbox("roof_r", "tile_b", (-0.02, 2.2, -0.3), (0.98, 2.28, 0.2), bevel=0.01, rot=(0, 12, 0))
    gbox("notice", "canvas", (-0.62, 1.55, -0.1), (0.62, 1.92, -0.08), bevel=0.0)
    # one brass plate an item, a nail-head above each
    for i in range(SHOP_PLATES):
        x = -0.6 + i * 1.2 / (SHOP_PLATES - 1)
        gbox(f"plate_{i}", "brass", (x - 0.1, 1.05, -0.11), (x + 0.1, 1.4, -0.08), bevel=0.01)
        gtube(f"nail_{i}", "iron", (x, 1.45, -0.08), (x, 1.45, -0.12), 0.015, sides=6)
    gbox("salvage_crate", "plank_c", (0.95, 0.0, -0.3), (1.45, 0.45, 0.2), bevel=0.03)
    gbox("salvage_sack", "burlap", (-1.45, 0.0, -0.25), (-0.95, 0.38, 0.2), bevel=0.08)


BUILDS = [
    ("carrier_keg", carrier_keg, (1.0, -1.6, 0.6)),
    ("great_keg", great_keg, (1.0, -1.6, 0.6)),
    ("longboat", longboat, (1.0, -1.2, 0.8)),
    ("shop_board", shop_board, (0.6, 1.6, 0.5)),
]

for name, build, view in BUILDS:
    build()
    kit.export(ROOT / "assets" / "siege" / f"{name}.glb", preview_dir / f"{name}.png" if preview_dir else None, view=view)
