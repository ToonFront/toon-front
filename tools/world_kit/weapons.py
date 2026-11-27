"""The two faction long guns, built from parts. Writes assets/weapons/<name>.glb.

usage: blender -b --factory-startup --python tools/world_kit/weapons.py -- [preview_dir]

Each gun points along +Y with its origin at the top of the pistol grip, so the game mounts it by the grip.
The parts are modelled at real size and then scaled by CHUNKY: at real size the gun disappears behind a toon
character's gloves. The grip markers are placed after the scale, 0.25 m apart, because that spacing is what the
arms can hold; the left hand sits just behind the fore-end and 2 cm inboard.
Nodes the game reads: MuzzlePoint, Hold/RightGrip, Hold/LeftGrip (palm centres; marker -Z = finger direction,
+Y = back of the hand). The right hand wraps the grip from the right; the left hand cups the fore-end from below.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import bpy  # noqa: E402
import kit  # noqa: E402

CHUNKY = 1.2
ROOT = Path(__file__).resolve().parents[2]
argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
preview_dir = Path(argv[0]) if argv else None


def holds(right_at, left_at, muzzle_at):
    hold = bpy.data.objects.new("Hold", None)
    bpy.context.scene.collection.objects.link(hold)
    kit.marker("RightGrip", right_at, forward=(0, 0.25, -1), up=(1, 0, 0), parent=hold)
    kit.marker("LeftGrip", left_at, forward=(0.35, 0, -1), up=(0, -1, 0), parent=hold)
    kit.marker("MuzzlePoint", muzzle_at)


def carbine():
    """Marine carbine: short, boxy, navy furniture on dark metal. 0.96 m after the scale."""
    kit.reset()
    kit.box("receiver", "iron", (-0.026, -0.10, 0.0), (0.026, 0.17, 0.085))
    kit.box("top_rail", "steel", (-0.012, -0.08, 0.085), (0.012, 0.15, 0.098), bevel=0.002)
    kit.box("optic_body", "navy", (-0.020, -0.03, 0.098), (0.020, 0.07, 0.140), bevel=0.006)
    kit.tube("optic_lens", "navy_light", (0, 0.068, 0.119), (0, 0.074, 0.119), 0.013)
    kit.box("stock_tube", "iron", (-0.014, -0.25, 0.030), (0.014, -0.10, 0.062), bevel=0.003)
    kit.box("stock", "navy", (-0.022, -0.29, -0.045), (0.022, -0.21, 0.085), bevel=0.008)
    kit.box("butt_pad", "rubber", (-0.024, -0.305, -0.050), (0.024, -0.288, 0.088), bevel=0.004)
    kit.box("grip", "navy", (-0.019, -0.060, -0.115), (0.019, -0.012, 0.004), bevel=0.007, rot=(-14, 0, 0))
    kit.box("trigger_guard", "iron", (-0.006, -0.012, -0.045), (0.006, 0.060, -0.036), bevel=0.002)
    kit.box("magazine", "steel", (-0.016, 0.062, -0.150), (0.016, 0.118, 0.004), bevel=0.005, rot=(10, 0, 0))
    kit.box("handguard", "navy", (-0.029, 0.17, 0.006), (0.029, 0.40, 0.076), bevel=0.008)
    kit.box("handguard_vent", "iron", (-0.031, 0.20, 0.030), (0.031, 0.37, 0.050), bevel=0.002)
    kit.tube("barrel", "iron", (0, 0.40, 0.043), (0, 0.475, 0.043), 0.012)
    kit.tube("muzzle_brake", "steel", (0, 0.455, 0.043), (0, 0.495, 0.043), 0.019, sides=8, bevel=0.003)
    kit.box("front_sight", "iron", (-0.004, 0.375, 0.076), (0.004, 0.395, 0.108), bevel=0.001)
    kit.scale_parts(CHUNKY)
    holds(right_at=(0.0, -0.043, -0.062), left_at=(-0.02, 0.205, -0.005), muzzle_at=(0, 0.596, 0.052))


def blunderbuss():
    """Smuggler blunderbuss carbine: one long wooden stock, iron barrel, brass bell muzzle. 0.97 m after the scale."""
    kit.reset()
    kit.box("stock_butt", "wood", (-0.022, -0.30, -0.060), (0.022, -0.17, 0.060), bevel=0.012, rot=(-9, 0, 0))
    kit.box("butt_plate", "brass", (-0.024, -0.315, -0.082), (0.024, -0.298, 0.046), bevel=0.004, rot=(-9, 0, 0))
    kit.box("stock_wrist", "wood", (-0.019, -0.19, -0.020), (0.019, -0.03, 0.055), bevel=0.012, rot=(-18, 0, 0))
    kit.box("grip", "wood", (-0.019, -0.065, -0.085), (0.019, -0.015, 0.020), bevel=0.012, rot=(-22, 0, 0))
    kit.box("lock_body", "wood", (-0.026, -0.06, 0.0), (0.026, 0.14, 0.072), bevel=0.008)
    kit.box("lock_plate", "iron", (0.024, -0.03, 0.022), (0.031, 0.10, 0.066), bevel=0.003)
    kit.box("hammer", "iron", (0.026, -0.020, 0.062), (0.036, 0.004, 0.118), bevel=0.003, rot=(-24, 0, 0))
    kit.box("flint_pan", "brass", (0.024, 0.045, 0.060), (0.040, 0.085, 0.074), bevel=0.003)
    kit.box("trigger_guard", "brass", (-0.006, -0.010, -0.040), (0.006, 0.075, -0.030), bevel=0.002)
    kit.box("fore_end", "wood", (-0.025, 0.14, 0.000), (0.025, 0.36, 0.050), bevel=0.010)
    kit.tube("barrel", "iron", (0, -0.02, 0.066), (0, 0.39, 0.066), 0.020, 0.023, sides=10)
    kit.tube("band_rear", "brass", (0, 0.165, 0.050), (0, 0.185, 0.050), 0.034, sides=10)
    kit.tube("band_front", "brass", (0, 0.315, 0.050), (0, 0.335, 0.050), 0.034, sides=10)
    kit.tube("bell", "brass", (0, 0.385, 0.066), (0, 0.475, 0.066), 0.024, 0.052, sides=12)
    kit.tube("bell_rim", "brass", (0, 0.468, 0.066), (0, 0.482, 0.066), 0.056, sides=12, bevel=0.003)
    kit.tube("bore", "rubber", (0, 0.470, 0.066), (0, 0.484, 0.066), 0.040, sides=12)
    kit.scale_parts(CHUNKY)
    holds(right_at=(0.0, -0.054, -0.042), left_at=(-0.02, 0.190, -0.008), muzzle_at=(0, 0.582, 0.079))


for build in (carbine, blunderbuss):
    build()
    name = build.__name__
    kit.export(ROOT / "assets" / "weapons" / f"{name}.glb",
               preview_dir / f"{name}.png" if preview_dir else None)
