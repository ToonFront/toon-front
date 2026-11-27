"""Reference poses for the clips suite (feature clips, 2026-11-23): tests/clips_poses.json.

usage: blender -b --factory-startup --python clip_poses.py -- <out.json> <shipped marine.glb> <shipped smuggler.glb>
  the shipped GLBs: the base build's (git show 5724064:assets/characters/<skin>/<skin>.glb). Sources as merge_clips.py.

old   each old clip of the shipped GLB at 8 whole frames: hands, elbows (the forearm bone's head) and head in model
      space (glTF axes = Godot's). The suite holds the merged GLB's old clips to these (a merge must not move them).
new   each new clip's download pose drawn with the shipped rig's bone lengths: per bone the download's direction from
      its parent, the shipped length (the marine's download has arms 11 cm longer than the rig it lands on, so its raw
      positions cannot match), the hips scaled by the two hip heights. Hips-relative across the ground (x, z): the merge
      takes the travel out and centres a one-shot. Frames: every 3rd of the window the merge keeps, and only the part it
      does not bend: a loop's last 35 % is eased onto its first pose (merge_mixamo.py), revive's back half is its
      forward half played backwards. The index finger's base shows a hand's roll (a twisted hand moves it)."""
import json
import os
import sys
from pathlib import Path

import bpy
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
from gltf_pose import Glb  # noqa: E402

P = Path(os.environ.get("TF_PIPELINE", "tools/character_pipeline"))
args = sys.argv[sys.argv.index("--") + 1:]
OUT, SHIPPED = Path(args[0]), {"marine": Path(args[1]), "smuggler": Path(args[2])}
OLD_BONES = ["LeftHand", "RightHand", "LeftForeArm", "RightForeArm", "Head"]
NEW_BONES = OLD_BONES + ["LeftHandIndex1", "RightHandIndex1"]
PRE = "mixamorig:"
# game clip -> (download first frame of the window, last frame kept unbent): merge_clips.py EXTRA, less the eased part
NEW = {"victory": (79, 79 + int((139 - 79) * 0.65)), "drive": (74, 74 + int((149 - 74) * 0.65)),
       "carry": (2, 2 + int((42 - 2) * 0.65)), "revive": (16, 61), "cheer": (1, 88)}


def fbx_positions(path):
    """{bone: [[x, y, z] per frame]} in glTF axes (x, z, -y), metres; the first frame; the bones' rest positions"""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.fps = 30
    bpy.ops.import_scene.fbx(filepath=str(path))
    arm = next(ob for ob in bpy.data.objects if ob.type == "ARMATURE")
    lo, hi = (int(round(v)) for v in arm.animation_data.action.frame_range)
    out = {pb.name: [] for pb in arm.pose.bones}
    for f in range(lo, hi + 1):
        scene.frame_set(f)
        for pb in arm.pose.bones:
            h = arm.matrix_world @ pb.head
            out[pb.name].append([h.x, h.z, -h.y])
    rest = {b.name: (lambda h: [h.x, h.z, -h.y])(arm.matrix_world @ b.head_local) for b in arm.data.bones}
    return out, lo, rest


def drawn_on(glb, pos, f, ratio):
    """The download's pose at frame index f with the shipped rig's bone lengths (forward from the hips)"""
    rest = glb.positions()
    names = [n.get("name") for n in glb.nodes]
    parent = {names[c]: names[p] for c, p in glb.parent.items()}
    out = {}

    def at(b):
        if b not in out:
            p = parent.get(b)
            if b == PRE + "Hips" or p not in pos:
                out[b] = np.array(pos[b][f]) * ratio
            else:
                d = np.array(pos[b][f]) - np.array(pos[p][f])
                out[b] = at(p) + d / max(np.linalg.norm(d), 1e-9) * np.linalg.norm(rest[b] - rest[p])
        return out[b]
    for b in pos:
        if b in rest:
            at(b)
    return out


def flat(p, hips):
    return [round(float(v), 5) for v in p - np.array([hips[0], 0.0, hips[2]])]


res = {"bones_old": OLD_BONES, "bones_new": NEW_BONES, "skins": {}}
for skin, shipped in SHIPPED.items():
    glb = Glb(shipped)
    old = {}
    for clip in glb.clip_names():
        keys = round(glb.length(clip) * 30)
        frames = sorted({max(1, round(keys * i / 7)) for i in range(8)})
        rows = []
        for k in frames:
            p = glb.positions(clip, k / 30)
            rows.append([[round(float(v), 5) for v in p[PRE + b]] for b in OLD_BONES])
        old[clip] = {"t": [k / 30 for k in frames], "pos": rows}
    new = {}
    for clip, (first, last) in NEW.items():
        pos, lo, rest = fbx_positions(P / "build" / "clips" / skin / f"{clip}.fbx")
        ratio = glb.positions()[PRE + "Hips"][1] / rest[PRE + "Hips"][1]
        ts, rows = [], []
        for fr in range(first, last + 1, 3):
            ref = drawn_on(glb, pos, fr - lo, ratio)
            ts.append((fr - first + 1) / 30)   # the merged clip's key k sits at k / 30 s
            rows.append([flat(ref[PRE + b], ref[PRE + "Hips"]) for b in NEW_BONES])
        new[clip] = {"t": ts, "pos": rows, "frames": [first, last]}
    res["skins"][skin] = {"old": old, "new": new}
OUT.write_text(json.dumps(res, separators=(",", ":")))
print("CLIP_POSES wrote", OUT, {s: (len(v["old"]), len(v["new"])) for s, v in res["skins"].items()})
