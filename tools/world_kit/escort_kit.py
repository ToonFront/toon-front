"""The comeback wagon (D22, feature escort): the mule cart's armoured flagship, built from boxes and tubes.
Writes assets/vehicles/comeback_wagon_<part>.glb.

usage: blender -b --factory-startup --python tools/world_kit/escort_kit.py -- [preview_dir]

The wagon drives as the mule cart and keeps the cart's mule, legs and wheels (vehicles.py); these are its own parts,
each one GLB (kit.export joins a part into one mesh), placed by scripts/vehicles/comeback_wagon.gd (PARTS) under its
"Hull" node with the names the game reads:
  Deck     (one a team)  the plank bed, gunwales with the team stripe, the driver's bench, three gunners' stools
  Prow                   a pointed plank bow at the front of the bed, an iron cap and a ram
  SkirtL/R (one file)    plank armour skirts down the sides that hide the wheels (their lower edge at y 0.14, the
                         hubs at 0.48); the left one is the right one mirrored
  Mast                   a short mast between the side gunners with a yard
  Pennant  (one a team)  the team's long pennant at the masthead

Game frame (as vehicles.py): the origin on the ground under the cart's middle, -Z forward toward the mule, +X right,
+Y up. The seats the game uses (WAGON_SEATS): the driver at y 0.95, z 0.05; gunners at x -+0.5, y 1.0, z 0.85 and at
x 0, y 1.15, z 1.5. The armour's hit box is 1.8 x 1.2 x 2.6 m centred at y 0.8, z 0.55: the skirts sit on its sides.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import kit  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
preview_dir = Path(argv[0]) if argv else None


def g(x, y, z):
    """Game (x, y, z) -> Blender (x, -z, y)."""
    return (x, -z, y)


def gbox(name, colour, lo, hi, bevel=0.02, rot=(0, 0, 0)):
    a, b = g(*lo), g(*hi)
    return kit.box(name, colour, [min(a[i], b[i]) for i in range(3)], [max(a[i], b[i]) for i in range(3)], bevel=bevel, rot=rot)


def gtube(name, colour, start, end, r0, r1=None, sides=12, bevel=0.0):
    return kit.tube(name, colour, g(*start), g(*end), r0, r1, sides=sides, bevel=bevel)


def deck(team_colour, trim):
    """The bed: floor, gunwales with the team stripe, a rear rail, the driver's bench and three stools."""
    kit.reset()
    gbox("floor", "plank_a", (-0.7, 0.72, -0.35), (0.7, 0.86, 1.8))
    for side in (-1, 1):
        x0, x1 = sorted((side * 0.62, side * 0.72))
        gbox(f"gunwale_{side}", "plank_b", (x0, 0.86, -0.3), (x1, 1.18, 1.8))
        s0, s1 = sorted((side * 0.725, side * 0.745))
        gbox(f"stripe_{side}", team_colour, (s0, 1.0, -0.25), (s1, 1.12, 1.75), bevel=0.0)
        gbox(f"cap_{side}", trim, (x0 - 0.01, 1.18, -0.3), (x1 + 0.01, 1.22, 1.8), bevel=0.005)
    gbox("rear_rail", "plank_c", (-0.62, 0.86, 1.72), (0.62, 1.3, 1.82))
    gbox("bench", "wood_dark", (-0.4, 0.86, -0.1), (0.4, 0.95, 0.25))
    for i, (x, y, z) in enumerate(((-0.5, 1.0, 0.85), (0.5, 1.0, 0.85), (0.0, 1.15, 1.5))):
        gtube(f"stool_leg_{i}", "wood_dark", (x, 0.86, z), (x, y - 0.04, z), 0.05, sides=8)
        gtube(f"stool_{i}", "wood", (x, y - 0.06, z), (x, y, z), 0.17, sides=10)
    gtube("axle", "iron", (-0.74, 0.48, 0.85), (0.74, 0.48, 0.85), 0.05, sides=8)
    gbox("axle_block", "wood_dark", (-0.5, 0.48, 0.7), (0.5, 0.72, 1.0))
    for side in (-1, 1):
        gtube(f"shaft_{side}", "wood", (side * 0.4, 0.82, -0.6), (side * 0.32, 1.12, -2.05), 0.05, 0.045, sides=8)


def prow():
    """A pointed plank bow ahead of the bed (two plates meeting at the stem), an iron cap and a short ram."""
    kit.reset()
    # each plate is turned about its own centre, which sits halfway between the bed's front corner and the stem
    for side in (-1, 1):
        cx, cz = side * 0.36, -0.62
        gbox(f"bow_{side}", "plank_b", (cx - 0.05, 0.3, cz - 0.4), (cx + 0.05, 1.22, cz + 0.4), bevel=0.01, rot=(0, 0, -side * 50))
        gbox(f"bow_band_{side}", "iron", (cx - 0.06, 0.95, cz - 0.4), (cx + 0.06, 1.03, cz + 0.4), bevel=0.0, rot=(0, 0, -side * 50))
    gtube("stem", "iron", (0.0, 0.3, -0.92), (0.0, 1.3, -0.92), 0.06, sides=8)
    gtube("ram", "iron", (0.0, 0.55, -0.92), (0.0, 0.55, -1.15), 0.09, 0.03, sides=8)


def skirt():
    """The right side's plank armour: four planks from y 0.14 to 1.16, iron bands, rivets. Hides the wheel."""
    kit.reset()
    planks = ("plank_a", "plank_b", "plank_c", "plank_b")
    for i, colour in enumerate(planks):
        y0 = 0.14 + i * 0.255
        gbox(f"plank_{i}", colour, (0.8, y0, -0.4), (0.9, y0 + 0.25, 1.82), bevel=0.015)
    for z in (-0.3, 0.5, 1.2, 1.72):
        gbox(f"band_{z}", "iron", (0.895, 0.16, z - 0.04), (0.92, 1.14, z + 0.04), bevel=0.0)
        for y in (0.3, 0.7, 1.05):
            gtube(f"rivet_{z}_{y}", "steel", (0.915, y, z), (0.94, y, z), 0.02, sides=6)


def mast():
    """A short mast between the side gunners, a yard across, a crow's band."""
    kit.reset()
    gtube("mast", "wood_dark", (0.0, 0.86, 0.45), (0.0, 2.75, 0.45), 0.06, 0.045, sides=10)
    gtube("yard", "wood", (-0.45, 2.4, 0.45), (0.45, 2.4, 0.45), 0.03, sides=8)
    gtube("band", "iron", (0.0, 1.95, 0.45), (0.0, 2.0, 0.45), 0.065, sides=10)
    gtube("cap", "brass", (0.0, 2.75, 0.45), (0.0, 2.82, 0.45), 0.06, sides=10)


def pennant(team_colour, trim):
    """The team's long pennant from the masthead toward the stern, in two tapering pieces and a trim."""
    kit.reset()
    gbox("pennant_a", team_colour, (-0.012, 2.42, 0.5), (0.012, 2.72, 1.0), bevel=0.0)
    gbox("pennant_b", team_colour, (-0.012, 2.47, 1.0), (0.012, 2.67, 1.4), bevel=0.0)
    gbox("pennant_trim", trim, (-0.016, 2.5, 1.25), (0.016, 2.64, 1.4), bevel=0.0)


BUILDS = [
    ("comeback_wagon_deck_blue", lambda: deck("navy", "navy_light"), (1.0, 1.6, 0.8)),
    ("comeback_wagon_deck_red", lambda: deck("smuggler_red", "ochre"), (1.0, 1.6, 0.8)),
    ("comeback_wagon_prow", prow, (1.0, -1.6, 0.6)),
    ("comeback_wagon_skirt", skirt, (1.6, 0.2, 0.4)),
    ("comeback_wagon_mast", mast, (1.0, 1.6, 0.8)),
    ("comeback_wagon_pennant_blue", lambda: pennant("navy", "navy_light"), (1.6, 0.4, 0.4)),
    ("comeback_wagon_pennant_red", lambda: pennant("smuggler_red", "ochre"), (1.6, 0.4, 0.4)),
]

for name, build, view in BUILDS:
    build()
    kit.export(ROOT / "assets" / "vehicles" / f"{name}.glb", preview_dir / f"{name}.png" if preview_dir else None, view=view)
