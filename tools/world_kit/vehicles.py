"""The mule cart (M13) and its keg mine, built from boxes and tubes. Writes assets/vehicles/<name>.glb.

usage: blender -b --factory-startup --python tools/world_kit/vehicles.py -- [preview_dir]

A chunky toon mule and a two-wheeled cart, in parts the game animates in code (scripts/vehicles/mule_cart.gd): the
mule's body, one leg (used four times, swung at the hip), the cart in each team's colours, one wheel (used twice,
rolled on its hub) and the keg. Every part is one GLB: one mesh, one material (kit.export).

Game frame of the cart (the origin is on the ground under the cart's middle): -Z forward toward the mule, +X right,
+Y up. In Blender that is +Y forward, +X right, +Z up (kit.py). The numbers the game reads match these:
  the mule's hips at y 1.02, z -1.25 and -2.05, x +-0.22 (LEG_HIPS); a leg hangs 1.0 m from its origin
  the wheels' hubs at y 0.48, z 0.85, x +-0.78 (WHEEL_AT, WHEEL_RADIUS 0.48)
  the seats: the driver's board at y 0.95, z 0.05; the bed floor at y 0.85 (SEAT_OFFSETS)
The body the game collides with is a capsule along the cart from z -2.9 to 1.7, 1.36 m wide (BODY_LENGTH, BODY_RADIUS,
BODY_CENTER): the art stays inside it but for the mule's muzzle and the wheel hubs.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import kit  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
preview_dir = Path(argv[0]) if argv else None
COAT = "burlap_dark"     # the mule's coat
MANE = "wood_dark"


def g(x, y, z):
    """Game (x, y, z) -> Blender (x, -z, y)."""
    return (x, -z, y)


def gbox(name, colour, lo, hi, bevel=0.02, rot=(0, 0, 0)):
    """A box between two game-space corners."""
    a, b = g(*lo), g(*hi)
    return kit.box(name, colour, [min(a[i], b[i]) for i in range(3)], [max(a[i], b[i]) for i in range(3)], bevel=bevel, rot=rot)


def gtube(name, colour, start, end, r0, r1=None, sides=12, bevel=0.0):
    return kit.tube(name, colour, g(*start), g(*end), r0, r1, sides=sides, bevel=bevel)


def mule_body():
    """The mule without its legs: barrel body, neck, a big head with long ears, harness collar. About 1.9 m long."""
    kit.reset()
    gbox("barrel", COAT, (-0.27, 0.92, -2.22), (0.27, 1.48, -1.08), bevel=0.12)
    gbox("belly", "plank_a", (-0.22, 0.88, -2.0), (0.22, 1.0, -1.3), bevel=0.06)
    gbox("rump", COAT, (-0.28, 1.0, -1.25), (0.28, 1.5, -1.02), bevel=0.1)
    gbox("neck", COAT, (-0.17, 1.25, -2.48), (0.17, 1.8, -2.12), bevel=0.08, rot=(-28, 0, 0))
    gbox("mane", MANE, (-0.06, 1.55, -2.42), (0.06, 1.9, -2.18), bevel=0.03, rot=(-28, 0, 0))
    gbox("head", COAT, (-0.17, 1.62, -2.95), (0.17, 1.98, -2.45), bevel=0.09)
    gbox("muzzle", "bone", (-0.15, 1.58, -3.08), (0.15, 1.82, -2.82), bevel=0.07)
    gbox("nostril_l", "rubber", (-0.1, 1.68, -3.09), (-0.05, 1.74, -3.06), bevel=0.0)
    gbox("nostril_r", "rubber", (0.05, 1.68, -3.09), (0.1, 1.74, -3.06), bevel=0.0)
    for side in (-1, 1):
        gbox(f"eye_{side}", "rubber", (side * 0.175 - 0.012, 1.84, -2.78), (side * 0.175 + 0.012, 1.91, -2.68), bevel=0.0)
        # the long ears that make it a mule, tipped back and out
        gbox(f"ear_{side}", COAT, (side * 0.11 - 0.05, 1.92, -2.6), (side * 0.11 + 0.05, 2.32, -2.5), bevel=0.03, rot=(14, side * -12, 0))
        gbox(f"ear_in_{side}", "plaster_shade", (side * 0.11 - 0.03, 1.98, -2.615), (side * 0.11 + 0.03, 2.26, -2.6), bevel=0.0, rot=(14, side * -12, 0))
    gbox("collar", "rope", (-0.3, 1.0, -2.2), (0.3, 1.52, -2.08), bevel=0.05)
    gbox("blanket", "canvas", (-0.3, 1.36, -1.75), (0.3, 1.5, -1.35), bevel=0.03)
    gtube("tail", MANE, (0.0, 1.38, -1.02), (0.0, 0.85, -0.92), 0.05, 0.08, sides=8)


def mule_leg():
    """One leg from the hip (the origin) down to the hoof, 1.0 m. The game swings it about the hip."""
    kit.reset()
    gbox("thigh", COAT, (-0.09, -0.5, -0.1), (0.09, 0.08, 0.1), bevel=0.05)
    gbox("shin", COAT, (-0.065, -0.92, -0.07), (0.065, -0.45, 0.07), bevel=0.03)
    gbox("hoof", "rubber", (-0.08, -1.0, -0.09), (0.08, -0.9, 0.08), bevel=0.02)


def cart_body(team_colour, trim):
    """The cart: a plank bed on an axle, two shafts to the mule's collar, the driver's board, a team pennant."""
    kit.reset()
    gbox("bed_floor", "plank_a", (-0.62, 0.7, -0.3), (0.62, 0.84, 1.72), bevel=0.02)
    gbox("side_l", "plank_b", (-0.66, 0.84, -0.25), (-0.56, 1.2, 1.72), bevel=0.02)
    gbox("side_r", "plank_b", (0.56, 0.84, -0.25), (0.66, 1.2, 1.72), bevel=0.02)
    gbox("stripe_l", team_colour, (-0.675, 0.98, -0.2), (-0.655, 1.1, 1.67), bevel=0.0)
    gbox("stripe_r", team_colour, (0.655, 0.98, -0.2), (0.675, 1.1, 1.67), bevel=0.0)
    gbox("tailboard", "plank_c", (-0.56, 0.84, 1.62), (0.56, 1.12, 1.72), bevel=0.02)
    gbox("frontboard", "plank_c", (-0.56, 0.84, -0.3), (0.56, 1.25, -0.2), bevel=0.02)
    gbox("driver_board", "wood", (-0.5, 0.86, -0.2), (0.5, 0.95, 0.3), bevel=0.02)
    gbox("bench", "wood_dark", (-0.52, 1.18, -0.28), (0.52, 1.26, -0.18), bevel=0.01)
    gtube("axle", "iron", (-0.72, 0.48, 0.85), (0.72, 0.48, 0.85), 0.05, sides=8)
    gbox("axle_block", "wood_dark", (-0.5, 0.48, 0.7), (0.5, 0.72, 1.0), bevel=0.02)
    for side in (-1, 1):
        # the shafts run forward to the collar at the mule's shoulders
        gtube(f"shaft_{side}", "wood", (side * 0.4, 0.82, -0.25), (side * 0.32, 1.12, -2.05), 0.045, 0.04, sides=8)
        gtube(f"trace_{side}", "rope", (side * 0.33, 1.1, -2.0), (side * 0.3, 1.2, -2.15), 0.025, sides=6)
    # the team pennant on the back corner: navy for the Bluejackets, red for the Smugglers
    gtube("pole", "wood_dark", (0.56, 1.2, 1.66), (0.56, 2.25, 1.66), 0.03, sides=8)
    gbox("pennant", team_colour, (0.57, 1.82, 1.66), (0.6, 2.2, 2.15), bevel=0.0)
    gbox("pennant_trim", trim, (0.575, 1.86, 2.02), (0.605, 2.16, 2.12), bevel=0.0)
    # cargo: a crate and a sack in the bed's front corner (low: riders stand behind them)
    gbox("crate", "plank_c", (-0.5, 0.84, -0.15), (-0.16, 1.08, 0.2), bevel=0.02)
    gbox("sack", "burlap", (0.14, 0.84, -0.14), (0.46, 1.04, 0.16), bevel=0.07)


def cart_wheel():
    """A wheel in the game's y-z plane, its hub at the origin: a dark rim, a lighter disc, a hub and six spokes."""
    kit.reset()
    gtube("rim", "wood_dark", (-0.05, 0.0, 0.0), (0.05, 0.0, 0.0), 0.48, sides=14)
    gtube("disc", "plank_a", (-0.055, 0.0, 0.0), (0.055, 0.0, 0.0), 0.38, sides=14)
    gtube("tyre", "iron", (-0.04, 0.0, 0.0), (0.04, 0.0, 0.0), 0.495, sides=14)
    gtube("hub", "iron", (-0.09, 0.0, 0.0), (0.09, 0.0, 0.0), 0.08, sides=8)
    for i in range(3):
        gbox(f"spoke_{i}", "wood_dark", (-0.06, -0.035, -0.4), (0.06, 0.035, 0.4), bevel=0.0, rot=(-i * 60, 0, 0))


def keg():
    """A powder keg on end, its origin at the bottom: staves, iron hoops, a fuse. 0.5 m tall."""
    kit.reset()
    gtube("staves", "wood", (0.0, 0.0, 0.0), (0.0, 0.25, 0.0), 0.2, 0.24, sides=12)
    gtube("staves_top", "wood", (0.0, 0.25, 0.0), (0.0, 0.5, 0.0), 0.24, 0.2, sides=12)
    for y in (0.06, 0.44):
        gtube(f"hoop_{y}", "iron", (0.0, y - 0.025, 0.0), (0.0, y + 0.025, 0.0), 0.225, sides=12)
    gtube("hoop_mid", "iron", (0.0, 0.225, 0.0), (0.0, 0.275, 0.0), 0.245, sides=12)
    gtube("lid", "wood_dark", (0.0, 0.5, 0.0), (0.0, 0.52, 0.0), 0.18, sides=12)
    gtube("fuse", "rope", (0.0, 0.52, 0.0), (0.05, 0.68, 0.03), 0.015, sides=6)
    gtube("spark", "glass_warm", (0.05, 0.68, 0.03), (0.055, 0.71, 0.033), 0.025, sides=6)


BUILDS = [
    ("mule_body", mule_body, (1.0, -1.6, 0.6)),
    ("mule_leg", mule_leg, (1.0, -1.6, 0.6)),
    ("cart_body_blue", lambda: cart_body("navy", "navy_light"), (1.0, 1.6, 0.8)),
    ("cart_body_red", lambda: cart_body("smuggler_red", "ochre"), (1.0, 1.6, 0.8)),
    ("cart_wheel", cart_wheel, (1.0, -0.3, 0.2)),
    ("keg", keg, (1.0, -1.6, 0.6)),
]

for name, build, view in BUILDS:
    build()
    kit.export(ROOT / "assets" / "vehicles" / f"{name}.glb", preview_dir / f"{name}.png" if preview_dir else None, view=view)
