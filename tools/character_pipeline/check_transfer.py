"""Blender headless: pose the shipped rigged GLB and the weight-transferred GLB on the same clips and compare.

For the rest pose and the middle frame of each clip given (default walk, jump, death), the skinned vertices of both
meshes are evaluated and the surface distance is measured both ways (new point to nearest old point and back), in
metres. The rest value is the shape difference of the two meshes; a clip's value well above it means the weights
bend the new mesh differently from the old one. Also lists the clips of both files.
Prints one JSON line, "TRANSFER_CHECK {...}": per pose mean and p95; PASS when every clip's p95 is at most
the rest p95 + 0.03 m and the clip lists and clip lengths match.

usage: blender -b --factory-startup --python check_transfer.py -- <old_rigged.glb> <new_rigged.glb> [clip ...]
"""
import json
import sys

import bpy
import numpy as np
from mathutils.kdtree import KDTree

args = sys.argv[sys.argv.index("--") + 1:]
old_glb, new_glb, clips = args[0], args[1], (args[2:] or ["walk", "jump", "death"])


def posed(path):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=path)
    arm = next(o for o in bpy.context.scene.objects if o.type == "ARMATURE")
    body = next(o for o in bpy.context.scene.objects if o.type == "MESH" and o.parent is arm and o.vertex_groups)
    acts = {a.name: a for a in bpy.data.actions}
    out = {}
    for pose in ["rest"] + clips:
        if pose == "rest":
            arm.data.pose_position = "REST"
        else:
            arm.data.pose_position = "POSE"
            arm.animation_data_create().action = acts[pose]
            lo, hi = acts[pose].frame_range
            bpy.context.scene.frame_set(int((lo + hi) / 2))
        bpy.context.view_layer.update()
        me = bpy.data.meshes.new_from_object(body.evaluated_get(bpy.context.evaluated_depsgraph_get()))
        out[pose] = np.array([body.matrix_world @ v.co for v in me.vertices])
    return out, sorted(acts), {a.name: round(a.frame_range[1] - a.frame_range[0]) for a in acts.values()}   # lengths: the export starts at 0, the Mixamo import at 0.8


def one_way(a, b):
    kd = KDTree(len(b))
    for i, p in enumerate(b):
        kd.insert(p, i)
    kd.balance()
    return np.array([kd.find(p)[2] for p in a])


old, old_acts, old_rng = posed(old_glb)
new, new_acts, new_rng = posed(new_glb)
res = {}
for pose in old:
    d = np.concatenate([one_way(new[pose], old[pose]), one_way(old[pose], new[pose])])
    res[pose] = {"mean": round(float(d.mean()), 4), "p95": round(float(np.percentile(d, 95)), 4)}
moved = {c: round(float(np.abs(old[c] - old["rest"]).max()), 3) for c in clips}   # the clip must move the mesh, or the check is blind
ok_len = all(abs(old_rng[k] - new_rng.get(k, -9)) <= 1 for k in old_rng)
ok = all(moved[c] > 0.05 for c in clips) and all(res[c]["p95"] <= res["rest"]["p95"] + 0.03 for c in clips) and old_acts == new_acts and ok_len   # the export rounds a clip up to a whole frame
print("TRANSFER_CHECK " + json.dumps({"pose": res, "clips_match": old_acts == new_acts, "lengths_match": ok_len, "old_lengths": old_rng, "new_lengths": new_rng, "old_max_move_m": moved,
                                      "result": "PASS" if ok else "FAIL"}))
