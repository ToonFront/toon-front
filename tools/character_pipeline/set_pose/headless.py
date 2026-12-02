"""Set Pose without a window, through the add-on's own operators.
blender -b -P headless.py -- save <in.glb> <clip> <frame> <key.json> <bone>:<x|y|z>:<deg> ...   pose a frame, save the key
blender -b -P headless.py -- read <in.glb> <clip> <frame> <out.json> [bone ...]
read writes Blender's own pose at a frame: the bones' matrices in armature space (check_set_pose.py compares two)."""
import json
import math
import sys
from pathlib import Path

import bpy
from mathutils import Matrix

sys.path.insert(0, str(Path(__file__).resolve().parent))
import addon  # noqa: E402

mode, glb, clip, frame, out, *rest = sys.argv[sys.argv.index("--") + 1:]
bpy.ops.wm.read_factory_settings(use_empty=True)
addon.register()
s = bpy.context.scene
s.setpose_glb, s.setpose_clip = str(Path(glb).resolve()), clip
s.setpose_key = str(Path(out).resolve())
if bpy.ops.setpose.load() != {"FINISHED"}:
    sys.exit("FAIL: load")
arm = addon.armature()
s.frame_set(int(frame))
bpy.context.view_layer.update()


def pose():
    return {b.name: [list(r) for r in b.matrix] for b in arm.pose.bones}


if mode == "save":
    for spec in rest:
        bone, axis, deg = spec.rsplit(":", 2)
        pb = arm.pose.bones["mixamorig:" + bone]
        head = pb.matrix.translation.copy()
        pb.matrix = Matrix.Translation(head) @ Matrix.Rotation(math.radians(float(deg)), 4, axis.upper()) @ Matrix.Translation(-head) @ pb.matrix
        bpy.context.view_layer.update()
    if bpy.ops.setpose.save() != {"FINISHED"}:
        sys.exit("FAIL: save")
    Path(out).with_suffix(".posed.json").write_text(json.dumps(pose()))
else:
    Path(out).write_text(json.dumps(pose()))
print("SETPOSE", mode, "ok", out)
