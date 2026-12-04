"""Cover that breaks (lane breakable, 2026-12-02): the damaged and the gone look of the Cove's three cover kinds,
built from boxes in the kit's palette. Writes assets/props/breakables/<kind>_<state>.glb (one mesh, one material each).

usage: blender -b --factory-startup --python tools/world_kit/breakables.py -- [preview_dir]

Game frame: the origin on the ground under the prop's middle, +Y up; x and z are the prop's own box axes
(scripts/world/breakables.gd puts the mesh at the foot centre of the prop's collider box). Sizes of the whole props:
  crate     1.5 x 1.5 x 1.5 m  (scenes/props/crate.tscn)         damaged top at 0.75 m
  low_wall  3.0 x 1.1 x 0.7 m  (scenes/props/low_wall.tscn)      damaged top at 0.70 m
  sandbags  4.2 x 1.2 x 3.0 m  (scenes/hero_props/sandbags.tscn) damaged top at 0.60 m
The damaged top is the kind's `low_m` in data/breakables/<map>.tres: the damaged collider is a box of that height, so
the mesh fills the footprint to that height (a crouched unit is covered, a standing one is not). Gone is rubble no
higher than 0.18 m: it blocks nothing, and it stays to the end of the match.
"""
import random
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


def gbox(name, colour, lo, hi, bevel=0.02, turn=0.0, tilt=0.0):
    """A box from lo to hi in the game frame; `turn` spins it about the up axis, `tilt` leans it (degrees)."""
    a, b = g(*lo), g(*hi)
    return kit.box(name, colour, [min(a[i], b[i]) for i in range(3)], [max(a[i], b[i]) for i in range(3)], bevel=bevel,
                   rot=(tilt, 0, turn))


def crate_damaged():
    """The lower half of the crate: the plank walls stand to 0.6 m, the corner posts are snapped at uneven heights
    (the tallest at 0.75 m), broken boards lie in it."""
    kit.reset()
    gbox("body", "plank_c", (-0.72, 0.0, -0.72), (0.72, 0.6, 0.72))
    gbox("foot_band", "plank_b", (-0.75, 0.0, -0.75), (0.75, 0.14, 0.75))
    for i, (sx, sz, top) in enumerate(((-1, -1, 0.75), (1, -1, 0.66), (-1, 1, 0.7), (1, 1, 0.75))):
        x0, x1 = sorted((sx * 0.75, sx * 0.61))
        z0, z1 = sorted((sz * 0.75, sz * 0.61))
        gbox(f"post_{i}", "wood_dark", (x0, 0.0, z0), (x1, top, z1), bevel=0.01)
    gbox("rim_n", "plank_b", (-0.61, 0.52, -0.75), (0.2, 0.68, -0.69), bevel=0.01)
    gbox("rim_s", "plank_b", (-0.3, 0.5, 0.69), (0.61, 0.66, 0.75), bevel=0.01)
    gbox("rim_w", "plank_b", (-0.75, 0.5, -0.61), (-0.69, 0.7, 0.35), bevel=0.01)
    gbox("rim_e", "plank_b", (0.69, 0.52, -0.1), (0.75, 0.66, 0.61), bevel=0.01)
    gbox("board_a", "plank_a", (-0.55, 0.6, -0.2), (0.5, 0.65, -0.02), bevel=0.01, turn=24)
    gbox("board_b", "plank_b", (-0.4, 0.62, 0.15), (0.6, 0.67, 0.33), bevel=0.01, turn=-17)
    gbox("board_c", "wood_dark", (-0.1, 0.6, -0.55), (0.08, 0.72, 0.4), bevel=0.01, turn=58, tilt=8)


def crate_gone():
    """A bed of broken boards on the ground, a little wider than the crate stood."""
    kit.reset()
    rng = random.Random(31)
    gbox("bed", "plank_b", (-0.7, 0.0, -0.6), (0.65, 0.04, 0.7), bevel=0.01, turn=7)
    for i in range(9):
        x, z = rng.uniform(-0.75, 0.75), rng.uniform(-0.75, 0.75)
        length, width = rng.uniform(0.5, 1.1), rng.uniform(0.12, 0.2)
        y = 0.04 + 0.04 * (i % 3)
        gbox(f"board_{i}", ("plank_c", "plank_a", "plank_b")[i % 3], (x - length / 2, y, z - width / 2),
             (x + length / 2, y + 0.05, z + width / 2), bevel=0.01, turn=rng.uniform(0, 180))
    for i, (x, z) in enumerate(((-0.8, -0.7), (0.78, 0.74), (0.7, -0.8))):
        gbox(f"post_{i}", "wood_dark", (x - 0.35, 0.0, z - 0.07), (x + 0.35, 0.14, z + 0.07), bevel=0.01, turn=rng.uniform(0, 180))


def _course(y0, y1, x0, x1, z0, z1, shift, tag, block=0.6, skip=()):
    x, i = x0 - shift, 0
    while x < x1 - 0.01:
        lo, hi = max(x, x0), min(x + block, x1)
        if i not in skip and hi - lo > 0.08:
            gbox(f"{tag}_{i}", ("stone_a", "stone_b", "stone_c")[(i + int(y0 * 10)) % 3], (lo + 0.012, y0, z0), (hi - 0.012, y1, z1), bevel=0.025)
        x += block
        i += 1


def low_wall_damaged():
    """Two whole courses of stone to 0.56 m and what is left of the third: blocks to 0.7 m with gaps."""
    kit.reset()
    gbox("mortar", "mortar", (-1.47, 0.0, -0.32), (1.47, 0.54, 0.32), bevel=0.0)
    _course(0.0, 0.28, -1.5, 1.5, -0.35, 0.35, 0.0, "c0")
    _course(0.28, 0.56, -1.5, 1.5, -0.35, 0.35, 0.3, "c1")
    _course(0.56, 0.7, -1.5, 1.5, -0.35, 0.35, 0.0, "c2", skip=(1, 3))
    gbox("loose_a", "stone_b", (-0.85, 0.56, -0.3), (-0.45, 0.68, 0.1), bevel=0.025, turn=28)
    gbox("loose_b", "stone_c", (0.4, 0.56, -0.05), (0.75, 0.66, 0.3), bevel=0.025, turn=-35)


def low_wall_gone():
    """The wall's stones spilled along its line: a low bed of mortar dust and loose blocks."""
    kit.reset()
    rng = random.Random(47)
    gbox("dust", "mortar", (-1.55, 0.0, -0.5), (1.55, 0.03, 0.5), bevel=0.0)
    for i in range(12):
        x, z = -1.5 + 3.0 * (i + 0.5) / 12 + rng.uniform(-0.1, 0.1), rng.uniform(-0.55, 0.55)
        sx, sz, sy = rng.uniform(0.3, 0.55), rng.uniform(0.22, 0.34), rng.uniform(0.1, 0.17)
        gbox(f"stone_{i}", ("stone_a", "stone_b", "stone_c")[i % 3], (x - sx / 2, 0.01, z - sz / 2), (x + sx / 2, 0.01 + sy, z + sz / 2),
             bevel=0.025, turn=rng.uniform(0, 180))


def _sack(name, x, y, z, turn=0.0, colour="burlap", length=0.78, depth=0.44, height=0.3):
    gbox(name, colour, (x - length / 2, y, z - depth / 2), (x + length / 2, y + height, z + depth / 2), bevel=0.1, turn=turn)


def sandbags_damaged():
    """Two courses of sacks over the heap's footprint (4.2 x 3 m) to 0.6 m, the top course with holes, spilled sand."""
    kit.reset()
    rng = random.Random(59)
    gbox("sand", "sand", (-2.0, 0.0, -1.4), (2.0, 0.26, 1.4), bevel=0.08)
    n = 0
    for row, z in enumerate((-1.25, -0.75, -0.25, 0.25, 0.75, 1.25)):
        shift = 0.4 if row % 2 else 0.0
        for col in range(5):
            x = -1.6 + col * 0.8 + shift
            if x > 1.75:
                continue
            _sack(f"low_{n}", x, 0.0, z, turn=rng.uniform(-6, 6), colour="burlap" if (row + col) % 3 else "burlap_dark")
            n += 1
    for row, z in enumerate((-1.0, -0.5, 0.0, 0.5, 1.0)):
        for col in range(5):
            if (row, col) in ((0, 1), (1, 3), (2, 2), (3, 0), (4, 3), (2, 4)):   # the blast's holes
                continue
            x = -1.6 + col * 0.8 + (0.0 if row % 2 else 0.4)
            if x > 1.75:
                continue
            _sack(f"top_{n}", x, 0.3, z, turn=rng.uniform(-10, 10), colour="burlap_dark" if (row + col) % 4 == 0 else "burlap")
            n += 1


def sandbags_gone():
    """Burst sacks lying flat in a spread of sand."""
    kit.reset()
    rng = random.Random(61)
    for i, (x, z, sx, sz, turn) in enumerate(((-0.9, -0.5, 2.2, 1.7, 14), (0.8, 0.4, 2.4, 1.9, -22), (0.2, -0.7, 1.8, 1.2, 38),
                                              (-0.7, 0.7, 1.9, 1.3, -40), (0.0, 0.0, 2.0, 1.6, 5))):
        top = 0.05 if i < 4 else 0.1
        gbox(f"sand_{i}", "sand", (x - sx / 2, 0.0, z - sz / 2), (x + sx / 2, top, z + sz / 2), bevel=0.04, turn=turn)
    for i in range(9):
        x, z = rng.uniform(-1.8, 1.8), rng.uniform(-1.25, 1.25)
        _sack(f"flat_{i}", x, 0.04, z, turn=rng.uniform(0, 180), colour="burlap" if i % 3 else "burlap_dark", height=0.13)


BUILDS = [
    ("crate_damaged", crate_damaged, (1.0, -1.6, 0.9)),
    ("crate_gone", crate_gone, (1.0, -1.6, 1.2)),
    ("low_wall_damaged", low_wall_damaged, (1.0, -1.6, 0.9)),
    ("low_wall_gone", low_wall_gone, (1.0, -1.6, 1.2)),
    ("sandbags_damaged", sandbags_damaged, (1.0, -1.6, 0.9)),
    ("sandbags_gone", sandbags_gone, (1.0, -1.6, 1.2)),
]

if __name__ == "__main__":  # breakable_stages.py imports the helpers above without building
    for name, build, view in BUILDS:
        build()
        kit.export(ROOT / "assets" / "props" / "breakables" / f"{name}.glb", preview_dir / f"{name}.png" if preview_dir else None, view=view)
