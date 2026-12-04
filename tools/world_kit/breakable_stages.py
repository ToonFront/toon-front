"""Cover that wears down in stages (lane breakable, destruction spec v1, 2026-12-03): the new stage models of the Cove's
three cover kinds, built from boxes in the kit's palette. S0 is the map's own prop and S1 keeps it (with wear marks);
the S3 wall is tools/world_kit/breakables.py's low_wall_damaged. This file makes the rest:

  crate     S2 crate_cracked  (top 1.5 m)   S3 crate_gutted (1.1 m)   S4 crate_ruin (0.3 m: pallet base + plank pile)
  low_wall  S2 low_wall_notched (0.9 m)                               S4 low_wall_ruin (0.4 m: a rubble strip, no stub)
  sandbags  S2 sandbags_slumped (0.9 m)   S3 sandbags_burst (0.6 m)   S4 sandbags_ruin (0.25 m: a sand mound, flat sacks)

The top of each model is the stage's cover_m in data/breakables/cove.tres (the collider is a box that high, the suite
checks the mesh top within 0.12 m). Every ruin stays inside the whole prop's footprint (the navmesh is never re-baked).
Writes assets/props/breakables/<name>.glb (one mesh, one material each).

usage: blender -b --factory-startup --python tools/world_kit/breakable_stages.py -- [preview_dir]
"""
import random
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import kit  # noqa: E402
from breakables import ROOT, _course, _sack, gbox, preview_dir  # noqa: E402

PLANKS = ("crate_wood", "crate_wood", "plank_c")  # the whole crate's own wood colour first, so S0..S4 read as one crate (LOOK 2026-12-03)
SACKS = ("mortar", "burlap_dark", "mortar")  # grey-brown: the map's whole heap (a TRELLIS model) is grey-brown, not yellow burlap


def _side_boards(top, skip=(), ragged=None):
    """The crate's four plank sides (1.5 m wide, boards 0.28 m) up to `top`; `skip` holds (side, row) boards that are
    gone; `ragged` maps (side, row) to a shorter board length (a snapped board)."""
    ragged = ragged or {}
    rows = int(top / 0.3 + 0.999)
    for side in range(4):
        for row in range(rows):
            if (side, row) in skip:
                continue
            y0, y1 = row * 0.3 + 0.01, min(row * 0.3 + 0.29, top)
            if y1 - y0 < 0.06:
                continue
            length = ragged.get((side, row), 1.42)
            a, b = -0.71, -0.71 + length
            colour = PLANKS[(side + row) % 3]
            if side == 0:
                gbox(f"s{side}_{row}", colour, (a, y0, -0.75), (b, y1, -0.69), bevel=0.012)
            elif side == 1:
                gbox(f"s{side}_{row}", colour, (-b, y0, 0.69), (-a, y1, 0.75), bevel=0.012)
            elif side == 2:
                gbox(f"s{side}_{row}", colour, (-0.75, y0, -b), (-0.69, y1, -a), bevel=0.012)
            else:
                gbox(f"s{side}_{row}", colour, (0.69, y0, a), (0.75, y1, b), bevel=0.012)


def _posts(tops):
    for i, ((sx, sz), top) in enumerate(zip(((-1, -1), (1, -1), (-1, 1), (1, 1)), tops)):
        x0, x1 = sorted((sx * 0.76, sx * 0.6))
        z0, z1 = sorted((sz * 0.76, sz * 0.6))
        gbox(f"post_{i}", "wood_dark", (x0, 0.0, z0), (x1, top, z1), bevel=0.01)


def crate_cracked():
    """The whole crate with its first wounds: two side boards gone and one snapped (the dark inside shows), a lid board
    lifted and split, the posts whole."""
    kit.reset()
    gbox("inside", "wood_dark", (-0.68, 0.0, -0.68), (0.68, 1.4, 0.68), bevel=0.0)
    _side_boards(1.5, skip={(0, 2), (1, 3)}, ragged={(0, 3): 0.8, (2, 1): 1.0})
    _posts((1.5, 1.5, 1.5, 1.5))
    for i in range(5):
        if i == 2:
            continue
        z0 = -0.72 + i * 0.29
        gbox(f"lid_{i}", PLANKS[i % 3], (-0.72, 1.4, z0), (0.72, 1.48, z0 + 0.27), bevel=0.012)
    gbox("lid_split", "plank_b", (-0.7, 1.42, -0.14), (0.1, 1.49, 0.12), bevel=0.01, tilt=-4)
    gbox("hanging", "plank_c", (-0.55, 0.38, -0.82), (0.45, 0.6, -0.76), bevel=0.01, tilt=12)


def crate_gutted():
    """Open on top and torn down one side: the plank sides stand to about 0.9-1.1 m with gaps, the posts snapped at
    uneven heights, broken boards fallen inside."""
    kit.reset()
    gbox("floor", "wood_dark", (-0.68, 0.0, -0.68), (0.68, 0.12, 0.68), bevel=0.0)
    _side_boards(0.9, skip={(0, 2), (3, 1), (3, 2)}, ragged={(1, 2): 0.9, (2, 2): 1.1, (0, 1): 1.0})
    _posts((1.1, 0.95, 1.05, 0.8))
    gbox("in_a", "plank_a", (-0.5, 0.12, -0.3), (0.55, 0.2, -0.1), bevel=0.01, turn=22, tilt=18)
    gbox("in_b", "plank_c", (-0.45, 0.14, 0.15), (0.5, 0.22, 0.35), bevel=0.01, turn=-30)
    gbox("in_c", "plank_b", (-0.2, 0.3, -0.5), (0.0, 0.38, 0.45), bevel=0.01, turn=8, tilt=-25)
    gbox("leaning", "plank_b", (0.5, 0.0, -0.4), (0.58, 1.05, -0.18), bevel=0.01, tilt=10)


def crate_ruin():
    """What a crate leaves: its pallet base on the ground and a pile of broken planks on it, 0.3 m at most."""
    kit.reset()
    rng = random.Random(83)
    for i, z in enumerate((-0.6, 0.0, 0.6)):
        gbox(f"skid_{i}", "wood_dark", (-0.72, 0.0, z - 0.07), (0.72, 0.09, z + 0.07), bevel=0.01)
    for i in range(6):
        x0 = -0.7 + i * 0.245
        gbox(f"deck_{i}", PLANKS[i % 3], (x0, 0.09, -0.72), (x0 + 0.22, 0.13, 0.72), bevel=0.01)
    for i in range(8):
        x, z = rng.uniform(-0.45, 0.45), rng.uniform(-0.45, 0.45)
        length, width = rng.uniform(0.55, 1.0), rng.uniform(0.12, 0.2)
        y = 0.13 + 0.035 * (i % 4)
        gbox(f"plank_{i}", PLANKS[i % 3], (x - length / 2, y, z - width / 2), (x + length / 2, y + 0.04, z + width / 2),
             bevel=0.008, turn=rng.uniform(0, 180), tilt=rng.uniform(-6, 6))
    gbox("post_a", "wood_dark", (-0.3, 0.18, -0.05), (0.35, 0.28, 0.06), bevel=0.01, turn=35)


def low_wall_notched():
    """Three whole courses to 0.84 m and the top course knocked out in the middle: stones at both ends to 0.98 m."""
    kit.reset()
    gbox("mortar", "mortar", (-1.47, 0.0, -0.32), (1.47, 0.82, 0.32), bevel=0.0)
    _course(0.0, 0.28, -1.5, 1.5, -0.35, 0.35, 0.0, "c0")
    _course(0.28, 0.56, -1.5, 1.5, -0.35, 0.35, 0.3, "c1")
    _course(0.56, 0.84, -1.5, 1.5, -0.35, 0.35, 0.0, "c2", skip=(2,))
    _course(0.84, 0.98, -1.5, 1.5, -0.35, 0.35, 0.3, "c3", skip=(2, 3))
    gbox("chip_a", "stone_c", (-0.05, 0.56, -0.3), (0.3, 0.7, 0.05), bevel=0.025, turn=18)
    gbox("fallen", "stone_b", (0.1, 0.0, 0.42), (0.55, 0.16, 0.66), bevel=0.025, turn=-24)


def low_wall_ruin():
    """The wall's stones spilled along its line, no stub: a mortar-dust bed and 8 chunks on a ridge to 0.4 m."""
    kit.reset()
    rng = random.Random(97)
    gbox("dust", "mortar", (-1.45, 0.0, -0.33), (1.45, 0.05, 0.33), bevel=0.0)
    gbox("ridge", "mortar", (-1.2, 0.0, -0.2), (1.2, 0.16, 0.2), bevel=0.05)
    for i in range(8):
        x = -1.3 + 2.6 * (i + 0.5) / 8 + rng.uniform(-0.08, 0.08)
        z = rng.uniform(-0.12, 0.12)
        sx, sz = rng.uniform(0.3, 0.45), rng.uniform(0.22, 0.3)
        y0 = 0.05 if i % 2 else 0.12
        sy = rng.uniform(0.2, 0.26) if i % 3 == 1 else rng.uniform(0.12, 0.18)
        gbox(f"chunk_{i}", ("stone_a", "stone_b", "stone_c")[i % 3], (x - sx / 2, y0, z - sz / 2), (x + sx / 2, y0 + sy, z + sz / 2),
             bevel=0.03, turn=rng.uniform(0, 180), tilt=rng.uniform(-10, 10))


def sandbags_slumped():
    """Three courses of sacks over the heap's footprint, the top course sagging into a hole the blast or the rounds
    tore: 0.86 m at the high ends."""
    kit.reset()
    rng = random.Random(71)
    gbox("sand", "sand", (-2.0, 0.0, -1.4), (2.0, 0.22, 1.4), bevel=0.08)
    n = 0
    for course, (y, rows) in enumerate(((0.0, (-1.25, -0.75, -0.25, 0.25, 0.75, 1.25)), (0.28, (-1.0, -0.5, 0.0, 0.5, 1.0)), (0.56, (-0.75, -0.25, 0.25, 0.75)))):
        for row, z in enumerate(rows):
            shift = 0.4 if (row + course) % 2 else 0.0
            for col in range(5):
                x = -1.6 + col * 0.8 + shift
                if x > 1.75:
                    continue
                if course == 2 and (abs(x) < 0.5 or (row, col) in ((0, 3), (3, 1))):
                    continue  # the tear in the top course
                sag = -0.08 if course == 2 and abs(x) < 1.0 else 0.0
                _sack(f"c{course}_{n}", x, y + sag, z, turn=rng.uniform(-8, 8), colour=SACKS[(row + col + course) % 3])
                n += 1
    for i, (x, z, turn) in enumerate(((0.0, -0.2, 25), (-0.1, 0.45, -40))):
        _sack(f"slump_{i}", x, 0.5, z, turn=turn, colour="burlap_dark", height=0.18)


def sandbags_burst():
    """Two courses of sacks to 0.6 m, the top course burst open in six places, sand spilled round the foot."""
    kit.reset()
    rng = random.Random(59)
    gbox("sand", "sand", (-2.0, 0.0, -1.4), (2.0, 0.24, 1.4), bevel=0.08)
    n = 0
    for course, (y, rows) in enumerate(((0.0, (-1.25, -0.75, -0.25, 0.25, 0.75, 1.25)), (0.3, (-1.0, -0.5, 0.0, 0.5, 1.0)))):
        for row, z in enumerate(rows):
            for col in range(5):
                if course == 1 and (row, col) in ((0, 1), (1, 3), (2, 2), (3, 0), (4, 3), (2, 4)):
                    continue  # the burst ones
                x = -1.6 + col * 0.8 + (0.4 if (row + course) % 2 else 0.0)
                if x > 1.75:
                    continue
                _sack(f"c{course}_{n}", x, y, z, turn=rng.uniform(-10, 10), colour=SACKS[(row + col + course) % 3])
                n += 1
    for i, (x, z, turn) in enumerate(((0.0, 0.0, 30), (-1.6, -0.5, -20), (0.8, 1.0, 65))):
        _sack(f"burst_{i}", x, 0.3, z, turn=turn, colour="burlap_dark", height=0.12)


def sandbags_ruin():
    """A low mound of spilled sand over the heap's footprint, a few burst sacks lying flat on it: 0.25 m at most."""
    kit.reset()
    rng = random.Random(67)
    gbox("bed", "sand", (-1.95, 0.0, -1.35), (1.95, 0.07, 1.35), bevel=0.04)
    for i, (x, z, sx, sz, top, turn) in enumerate(((-0.7, -0.3, 2.0, 1.5, 0.16, 12), (0.7, 0.35, 2.1, 1.6, 0.14, -18),
                                                   (0.0, 0.0, 1.6, 1.2, 0.2, 4))):
        gbox(f"mound_{i}", "sand", (x - sx / 2, 0.0, z - sz / 2), (x + sx / 2, top, z + sz / 2), bevel=0.06, turn=turn)
    for i in range(6):
        x, z = rng.uniform(-1.4, 1.4), rng.uniform(-0.9, 0.9)
        _sack(f"flat_{i}", x, 0.13 if abs(x) < 0.8 else 0.06, z, turn=rng.uniform(0, 180), colour=SACKS[i % 3], height=0.1)


BUILDS = [
    ("crate_cracked", crate_cracked, (1.0, -1.6, 0.9)),
    ("crate_gutted", crate_gutted, (1.0, -1.6, 1.0)),
    ("crate_ruin", crate_ruin, (1.0, -1.6, 1.2)),
    ("low_wall_notched", low_wall_notched, (1.0, -1.6, 0.9)),
    ("low_wall_ruin", low_wall_ruin, (1.0, -1.6, 1.2)),
    ("sandbags_slumped", sandbags_slumped, (1.0, -1.6, 0.9)),
    ("sandbags_burst", sandbags_burst, (1.0, -1.6, 0.9)),
    ("sandbags_ruin", sandbags_ruin, (1.0, -1.6, 1.2)),
]

for name, build, view in BUILDS:
    build()
    kit.export(ROOT / "assets" / "props" / "breakables" / f"{name}.glb", preview_dir / f"{name}.png" if preview_dir else None, view=view)
