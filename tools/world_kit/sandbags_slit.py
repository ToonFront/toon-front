"""The Sapper's wall with a firing slit (role wave, the design owner's pick a2; main's ruling T-5): 2.4 m long, 0.6 m deep,
1.6 m high, with a window through it at shot height. Writes assets/roles/sandbags_slit.glb, one mesh, one material
(kit.py PALETTE).

usage: blender -b --factory-startup --python tools/world_kit/sandbags_slit.py -- [preview_dir]

Four courses of burlap sacks to 1.21 m, a fifth course from 1.21 m to 1.41 m with the middle 0.6 m left open (the
slit: a plank sill under it, a plank lintel over it), and a top course of flat sacks on the lintel up to 1.60 m.
Main's ruling T-6 a: the view is third-person (the camera sees over the wall), so the slit sits where the GUN is: the
round's ray starts at ShotLine.gun_point, 1.31 m over the feet for every role, standing or crouched; the slit is
0.10 m under to 0.10 m over it. The game's collider is the same four boxes (scripts/roles/sandbags.gd: SLIT_LO,
SLIT_HI, SLIT_WIDE).
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import kit  # noqa: E402
from kit import box  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
preview_dir = Path(argv[0]) if argv else None

LONG, DEEP, HIGH = 2.4, 0.6, 1.6
SLIT_LO, SLIT_HI, SLIT_WIDE = 1.21, 1.41, 0.6


def sack(x0, x1, z0, z1, colour, bevel=0.08):
    box("sack", colour, (x0 + 0.02, -0.29, z0), (x1 - 0.02, 0.29, z1), bevel=bevel)
    box("seam", "burlap_dark" if colour == "burlap" else "burlap", (x0 + 0.08, -0.012, z1 - 0.015),
        (x1 - 0.08, 0.012, z1 + 0.008), bevel=0.0)


kit.reset()
COURSE = SLIT_LO / 4   # four courses under the slit
for course in range(4):   # the wall under the slit
    z = COURSE * course
    width = 0.6 if course % 2 == 0 else 0.48   # every second course has five narrower sacks: the joints break
    for i in range(round(LONG / width)):
        cx = -LONG / 2 + width * (i + 0.5)
        sack(cx - width / 2, cx + width / 2, z, z + COURSE, ("burlap", "burlap_dark", "burlap")[(i + course) % 3])
side = (LONG - SLIT_WIDE) / 2   # 0.9 m of sacks on each side of the slit
for sign in (-1, 1):
    for i in range(2):
        x0 = sign * (SLIT_WIDE / 2 + side / 2 * i)
        x1 = sign * (SLIT_WIDE / 2 + side / 2 * (i + 1))
        sack(min(x0, x1), max(x0, x1), SLIT_LO, SLIT_HI, ("burlap_dark", "burlap")[i])
box("sill", "plank_b", (-SLIT_WIDE / 2 - 0.02, -0.27, SLIT_LO - 0.03), (SLIT_WIDE / 2 + 0.02, 0.27, SLIT_LO), bevel=0.004)
box("lintel", "plank_b", (-LONG / 2 + 0.03, -0.27, SLIT_HI), (LONG / 2 - 0.03, 0.27, SLIT_HI + 0.04), bevel=0.004)
for i in range(4):   # the top course: four flat sacks on the lintel
    cx = -LONG / 2 + 0.6 * (i + 0.5)
    sack(cx - 0.3, cx + 0.3, SLIT_HI + 0.04, HIGH, ("burlap", "burlap_dark")[i % 2], bevel=0.07)

kit.export(ROOT / "assets" / "roles" / "sandbags_slit.glb", preview_dir / "sandbags_slit.png" if preview_dir else None,
           view=(1.0, -1.6, 0.45))
print(f"FOOTPRINT sandbags_slit: box ({LONG}, {DEEP}, {HIGH}) slit {SLIT_LO}-{SLIT_HI} x {SLIT_WIDE}")
