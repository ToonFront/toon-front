"""The Deadeye's knife (lane deadeye, Slip Away): a small boarding knife, shown in the hand while the cloak runs.
Writes assets/roles/knife.glb, one mesh, one material (the kit's palette strip).

usage: blender -b --factory-startup --python tools/world_kit/knife.py -- [preview_dir]

Modelled along the game's forward: origin in the grip, the blade points along Blender +Y (the game's -Z after the
export), +Z up. 0.34 m long: a blade of 0.2 m that reads at 6 m, a brass guard, a wood grip, an iron pommel.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import kit  # noqa: E402
from kit import box, tube  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
preview_dir = Path(argv[0]) if argv else None

kit.reset()
tube("grip", "wood_dark", (0.0, -0.10, 0.0), (0.0, 0.0, 0.0), 0.017, 0.015, sides=8)
tube("pommel", "iron", (0.0, -0.125, 0.0), (0.0, -0.10, 0.0), 0.021, 0.019, sides=8)
box("guard", "brass", (-0.045, 0.0, -0.014), (0.045, 0.016, 0.014), bevel=0.003)
box("blade", "steel", (-0.004, 0.016, -0.02), (0.004, 0.16, 0.02), bevel=0.002)
tube("tip", "steel", (0.0, 0.16, 0.0), (0.0, 0.215, 0.006), 0.02, 0.002, sides=4)
box("spine", "bone", (-0.005, 0.02, 0.014), (0.005, 0.15, 0.021), bevel=0.0)   # the light edge that reads at range
kit.export(ROOT / "assets" / "roles" / "knife.glb", preview_dir / "knife.png" if preview_dir else None, view=(1.0, -0.6, 0.5))
