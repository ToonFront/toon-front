"""Feature charm's kit props (GAME_DESIGN 4.1, the Saltwhistle running jokes). Writes assets/charm/<name>.glb, one mesh
and one material each (kit.export). Not assets/kit: that folder holds world-kit pieces, each with a wrapper scene
and colliders (kit_pieces), and these props have no collider.

usage: blender -b --factory-startup --python tools/world_kit/charm_kit.py -- [preview_dir] [name ...]

  tax_board   the Governor's Tax Notice board, one at every camp: two posts, a plank backboard, a pitched cap and a
              blank paper sheet with brass nails and a brass seal. The game writes the notice on the paper (Label3D,
              scripts/charm/tax_board.gd), so the paper here is blank. It is big on purpose: the Tax is pompous, and the
              notice must read from the spawn point (tests/suites/charm_tax.gd: body text 14 px on a 720-px view from
              about 9 m). Origin at the feet, centred; the paper faces Blender -Y, which is the game's +Z.

The paper rectangle is the contract with tax_board.gd (PAPER_* there): x -1.55..1.55, z 0.90..3.05, front at y -0.07.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import kit  # noqa: E402
from kit import box, tube  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
preview_dir = Path(argv[0]) if argv else None
wanted = set(argv[1:])

PAPER_X = 1.55            # half width
PAPER_Z = (0.90, 3.05)    # bottom, top
PAPER_FRONT = -0.07       # the paper's face (Blender y); the backboard's face is at -0.05


def tax_board():
    # two posts, sunk 0.3 m so uneven ground does not show a gap
    for side in (-1, 1):
        x = side * (PAPER_X + 0.14)
        box(f"post_{side}", "wood_dark", (x - 0.08, -0.08, -0.30), (x + 0.08, 0.08, 3.40), bevel=0.012)
    # the plank backboard: four planks, a hair apart in shade
    lo, hi = PAPER_Z[0] - 0.12, PAPER_Z[1] + 0.12
    step = (hi - lo) / 4.0
    for i, colour in enumerate(("plank_a", "plank_b", "plank_c", "plank_a")):
        box(f"plank_{i}", colour, (-PAPER_X - 0.10, -0.05, lo + i * step), (PAPER_X + 0.10, 0.05, lo + (i + 1) * step - 0.01),
            bevel=0.008)
    # a cross rail behind, tying the posts
    box("rail", "wood_dark", (-PAPER_X - 0.14, 0.05, 1.55), (PAPER_X + 0.14, 0.13, 1.71), bevel=0.01)
    # the pitched cap: two slanted boards, one each side of the ridge, sloping down to the front and the back
    for side in (-1, 1):
        y = side * 0.17
        box(f"cap_{side}", "tile_b", (-PAPER_X - 0.32, y - 0.2, 3.36), (PAPER_X + 0.32, y + 0.2, 3.44), bevel=0.01,
            rot=(-side * 28.0, 0, 0))
    box("ridge", "wood_dark", (-PAPER_X - 0.34, -0.05, 3.48), (PAPER_X + 0.34, 0.05, 3.56), bevel=0.01)
    # the paper (blank: the game writes on it) and its nails
    box("paper", "canvas", (-PAPER_X, PAPER_FRONT, PAPER_Z[0]), (PAPER_X, -0.05, PAPER_Z[1]), bevel=0.0)
    for x in (-PAPER_X + 0.08, PAPER_X - 0.08):
        for z in (PAPER_Z[0] + 0.08, PAPER_Z[1] - 0.08):
            tube(f"nail_{x:.1f}_{z:.1f}", "brass", (x, PAPER_FRONT, z), (x, PAPER_FRONT - 0.03, z), 0.035, sides=8)
    # the Governor's seal, bottom right of the paper
    tube("seal", "brass", (PAPER_X - 0.32, PAPER_FRONT, PAPER_Z[0] + 0.16), (PAPER_X - 0.32, PAPER_FRONT - 0.025, PAPER_Z[0] + 0.16),
         0.13, sides=16)
    tube("seal_ribbon", "tile_a", (PAPER_X - 0.38, PAPER_FRONT, PAPER_Z[0] + 0.06), (PAPER_X - 0.42, PAPER_FRONT - 0.01, PAPER_Z[0] - 0.12),
         0.035, sides=6)


JOBS = {"tax_board": tax_board}

for name, make in JOBS.items():
    if wanted and name not in wanted:
        continue
    kit.reset()
    make()
    kit.export(ROOT / "assets" / "charm" / f"{name}.glb", preview_dir / f"{name}.png" if preview_dir else None,
               view=(0.6, -1.8, 0.35))
