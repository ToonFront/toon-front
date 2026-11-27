"""The three D20 main weapons that have no model yet (GAME_DESIGN 5): blunderbuss, long rifle, keg mortar.
Writes assets/weapons/arms_<id>.glb, one for each RoleCombat weapon id; data/weapons/<id>.tres names it as model_scene.

usage: blender -b --factory-startup --python tools/world_kit/arms.py -- [preview_dir]

Same conventions as weapons.py: the gun points along +Y with its origin at the top of the pistol grip, the parts are
modelled at real size and scaled by CHUNKY, and the grip markers are placed after the scale. Every gun here puts its
grips where the two skin guns put theirs (right palm on the grip, left palm under the fore-end about 0.25 m ahead):
the arms are proven to reach those, so the hold limits (1 cm / 2 cm, reach 0.97) carry over. What tells the three
apart is the part ahead of the left hand and the stock behind it: a short gun with a wide bell (blunderbuss, the
Boarder: close), a long slim barrel with a scope (long rifle, the Lookout: far), a fat short tube with a keg in its
mouth (keg mortar, the Sapper: lobbed). Colours: kit.PALETTE only.
Nodes the game reads: MuzzlePoint, Hold/RightGrip, Hold/LeftGrip.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import bpy  # noqa: E402
import kit  # noqa: E402

CHUNKY = 1.2
ROOT = Path(__file__).resolve().parents[2]
RIGHT_AT = (0.0, -0.054, -0.042)   # after the scale; the skin blunderbuss's grips
LEFT_AT = (-0.02, 0.190, -0.008)
argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
preview_dir = Path(argv[0]) if argv else None


def holds(muzzle_at):
    hold = bpy.data.objects.new("Hold", None)
    bpy.context.scene.collection.objects.link(hold)
    kit.marker("RightGrip", RIGHT_AT, forward=(0, 0.25, -1), up=(1, 0, 0), parent=hold)
    kit.marker("LeftGrip", LEFT_AT, forward=(0.35, 0, -1), up=(0, -1, 0), parent=hold)
    kit.marker("MuzzlePoint", muzzle_at)


def stock(wood, butt_metal, butt_y=-0.30):
    """Butt, wrist, pistol grip, lock and trigger guard: the part both hands' reach depends on, the same on every gun."""
    kit.box("stock_butt", wood, (-0.022, butt_y, -0.060), (0.022, -0.17, 0.060), bevel=0.012, rot=(-9, 0, 0))
    kit.box("butt_plate", butt_metal, (-0.024, butt_y - 0.015, -0.082), (0.024, butt_y + 0.002, 0.046), bevel=0.004,
            rot=(-9, 0, 0))
    kit.box("stock_wrist", wood, (-0.019, -0.19, -0.020), (0.019, -0.03, 0.055), bevel=0.012, rot=(-18, 0, 0))
    kit.box("grip", wood, (-0.019, -0.065, -0.085), (0.019, -0.015, 0.020), bevel=0.012, rot=(-22, 0, 0))
    kit.box("lock_body", wood, (-0.026, -0.06, 0.0), (0.026, 0.14, 0.072), bevel=0.008)
    kit.box("lock_plate", "iron", (0.024, -0.03, 0.022), (0.031, 0.10, 0.066), bevel=0.003)
    kit.box("hammer", "iron", (0.026, -0.020, 0.062), (0.036, 0.004, 0.118), bevel=0.003, rot=(-24, 0, 0))
    kit.box("trigger_guard", "brass", (-0.006, -0.010, -0.040), (0.006, 0.075, -0.030), bevel=0.002)


def blunderbuss():
    """The Boarder's blunderbuss: short, dark wood, an iron barrel ending in a wide brass bell. 0.78 m after the scale,
    the shortest gun a unit holds (the skin guns are 0.96-0.97 m)."""
    kit.reset()
    stock("wood_dark", "iron", butt_y=-0.26)
    kit.box("fore_end", "wood_dark", (-0.025, 0.14, 0.000), (0.025, 0.25, 0.050), bevel=0.010)
    kit.tube("barrel", "iron", (0, -0.02, 0.066), (0, 0.27, 0.066), 0.022, 0.026, sides=10)
    kit.tube("band", "brass", (0, 0.19, 0.052), (0, 0.21, 0.052), 0.036, sides=10)
    kit.tube("bell", "brass", (0, 0.26, 0.066), (0, 0.372, 0.066), 0.027, 0.078, sides=14)
    kit.tube("bell_rim", "brass", (0, 0.362, 0.066), (0, 0.379, 0.066), 0.083, sides=14, bevel=0.003)
    kit.tube("bore", "rubber", (0, 0.365, 0.066), (0, 0.381, 0.066), 0.064, sides=14)
    kit.scale_parts(CHUNKY)
    holds(muzzle_at=(0, 0.455, 0.079))


def long_rifle():
    """The Lookout's long rifle: a long slim octagonal barrel in a full-length stock, a brass scope. 1.31 m after the scale."""
    kit.reset()
    stock("wood", "brass", butt_y=-0.32)
    kit.box("patchbox", "brass", (0.021, -0.29, -0.020), (0.025, -0.20, 0.040), bevel=0.002, rot=(-9, 0, 0))
    kit.box("fore_stock", "wood", (-0.020, 0.14, 0.000), (0.020, 0.66, 0.046), bevel=0.008)
    kit.tube("barrel", "iron", (0, -0.02, 0.060), (0, 0.76, 0.060), 0.015, 0.013, sides=8)
    kit.tube("ramrod", "wood_dark", (0, 0.16, 0.012), (0, 0.74, 0.012), 0.005, sides=6)
    kit.tube("nose_cap", "brass", (0, 0.645, 0.042), (0, 0.665, 0.042), 0.026, sides=8)
    kit.box("front_sight", "brass", (-0.003, 0.735, 0.073), (0.003, 0.750, 0.086), bevel=0.001)
    kit.box("scope_mount_rear", "iron", (-0.006, -0.01, 0.070), (0.006, 0.01, 0.100), bevel=0.002)
    kit.box("scope_mount_front", "iron", (-0.006, 0.17, 0.070), (0.006, 0.19, 0.100), bevel=0.002)
    kit.tube("scope", "brass", (0, -0.06, 0.110), (0, 0.24, 0.110), 0.017, 0.019, sides=10)
    kit.tube("scope_eye", "brass", (0, -0.075, 0.110), (0, -0.055, 0.110), 0.021, sides=10, bevel=0.002)
    kit.tube("scope_lens", "navy_light", (0, 0.238, 0.110), (0, 0.244, 0.110), 0.016, sides=10)
    kit.scale_parts(CHUNKY)
    holds(muzzle_at=(0, 0.912, 0.072))


def keg_mortar():
    """The Sapper's hand mortar: a fat short brass tube over a dark stock, a small iron-hooped keg in its mouth.
    0.92 m after the scale; the tube is 16 cm across."""
    kit.reset()
    stock("wood_dark", "iron")
    kit.box("fore_end", "wood_dark", (-0.026, 0.14, 0.000), (0.026, 0.30, 0.052), bevel=0.010)
    kit.tube("breech", "brass", (0, 0.04, 0.080), (0, 0.18, 0.090), 0.030, 0.040, sides=12)
    kit.tube("tube", "brass", (0, 0.17, 0.092), (0, 0.42, 0.092), 0.058, 0.064, sides=14)
    kit.tube("band_rear", "iron", (0, 0.20, 0.092), (0, 0.22, 0.092), 0.064, sides=14, bevel=0.002)
    kit.tube("band_front", "iron", (0, 0.37, 0.092), (0, 0.39, 0.092), 0.068, sides=14, bevel=0.002)
    kit.tube("muzzle_rim", "iron", (0, 0.41, 0.092), (0, 0.432, 0.092), 0.071, sides=14, bevel=0.003)
    kit.tube("bore", "rubber", (0, 0.414, 0.092), (0, 0.434, 0.092), 0.054, sides=14)
    kit.tube("keg", "plank_a", (0, 0.39, 0.092), (0, 0.452, 0.092), 0.040, 0.042, sides=12)
    kit.tube("keg_hoop", "iron", (0, 0.436, 0.092), (0, 0.444, 0.092), 0.044, sides=12)
    kit.tube("keg_lid", "plank_b", (0, 0.451, 0.092), (0, 0.456, 0.092), 0.036, sides=12)
    kit.tube("fuse", "rope", (0, 0.455, 0.105), (0, 0.475, 0.118), 0.004, sides=5)
    kit.scale_parts(CHUNKY)
    holds(muzzle_at=(0, 0.548, 0.110))


for build in (blunderbuss, long_rifle, keg_mortar):
    build()
    name = f"arms_{build.__name__}"
    kit.export(ROOT / "assets" / "weapons" / f"{name}.glb",
               preview_dir / f"{name}.png" if preview_dir else None)
