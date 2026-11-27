"""Blender headless: the clip-top measure behind the body gate "clip top" (design note 19:37 2026-11-24, after lane
install2 found a weight bleed the 7 gates missed: marine_cook's top in sandbag 1.21 m against the faction's 1.11 m).

usage: blender -b --factory-startup --python clip_top.py -- <rigged.glb> <out.json> [<clips.glb>]
Writes per action (sorted by name) the frame in the middle of its range ((lo + hi) / 2, as install.gd seeks length * 0.5)
and the highest posed vertex there (world z, metres; the armature stands on z = 0), plus the rest top.
<clips.glb>: pose the body with THAT file's actions (the faction body's: the game plays the faction clips on every
body). The body's own exported actions end on whole frames (death 0-68 against the faction's 0-69.6), so its own middle
frame is 0.8 frame early: in the fall of death that alone moved every body's top 6.5-9 cm.
garment.clip_top() compares two of these files (the new body and the old faction body on the same clips): bar 5 cm.
Design note 20:01 2026-11-24: the verdict is on "top_head", the top of the verts whose summed Head + Neck (+ HeadTop_End)
weight is > 0.5 (head accessories count); "top" (whole body) stays as data. A plain body's deeper torso and bigger arms
are allowed (the round build is the cook's cue; the hitbox gate guards volume): without the head rule the sandbag top
measured the back of a bent-over body (cook +0.095 m with no arm vertex).
"""
import json
import sys
from pathlib import Path

import bpy
import numpy as np

a = sys.argv[sys.argv.index("--") + 1:]
src, out = Path(a[0]), Path(a[1])

bpy.ops.wm.read_factory_settings(use_empty=True)
clips = None
if len(a) > 2:
    bpy.ops.import_scene.gltf(filepath=a[2])
    clips = {act.name: act for act in bpy.data.actions}
    for act in clips.values():
        act.use_fake_user = True
    for o in list(bpy.context.scene.objects):
        bpy.data.objects.remove(o, do_unlink=True)
bpy.ops.import_scene.gltf(filepath=str(src))
arm = next(o for o in bpy.context.scene.objects if o.type == "ARMATURE")
body = next(o for o in bpy.context.scene.objects if o.type == "MESH" and o.parent is arm and o.vertex_groups)
HG = {g.index for g in body.vertex_groups if g.name.split(":")[-1] in ("Head", "Neck", "HeadTop_End")}
HEADV = np.array([i for i, v in enumerate(body.data.vertices) if sum(g.weight for g in v.groups if g.group in HG) > 0.5])


def evaluated() -> np.ndarray:
    bpy.context.view_layer.update()
    ev = body.evaluated_get(bpy.context.evaluated_depsgraph_get())
    m = ev.to_mesh()
    p = np.empty(len(m.vertices) * 3)
    m.vertices.foreach_get("co", p)
    ev.to_mesh_clear()
    p = p.reshape(-1, 3)
    M = np.array(body.matrix_world)
    return p @ M[:3, :3].T + M[:3, 3]


arm.data.pose_position = "REST"
if arm.animation_data:
    arm.animation_data.action = None
rest = evaluated()
res = {"head_verts": len(HEADV), "file": str(src), "clips_from": a[2] if clips else "own", "verts": len(rest), "rest_top": round(float(rest[:, 2].max()), 4), "clips": {}}
arm.data.pose_position = "POSE"
ad = arm.animation_data_create()
for t in ad.nla_tracks:
    t.mute = True
for act in sorted((clips or {x.name: x for x in bpy.data.actions}).values(), key=lambda x: x.name):
    ad.action = act
    if ad.action_slot is None and len(act.slots):
        ad.action_slot = act.slots[0]
    lo, hi = act.frame_range
    f = (lo + hi) / 2
    bpy.context.scene.frame_set(int(f), subframe=float(f - int(f)))
    p = evaluated()
    i = int(p[:, 2].argmax())
    w = sorted(((g.weight, body.vertex_groups[g.group].name) for g in body.data.vertices[i].groups), reverse=True)[:3]
    j = int(HEADV[p[HEADV, 2].argmax()])
    res["clips"][act.name] = {"top_head": round(float(p[j, 2]), 4), "head_vert": j, "head_at": p[j].round(3).tolist(), "slot": ad.action_slot.identifier if ad.action_slot else None, "frame": round(float(f), 3), "top": round(float(p[i, 2]), 4), "at": p[i].round(3).tolist(),
                              "vert": i, "rest": rest[i].round(3).tolist(), "weights": {n: round(x, 3) for x, n in w}}
out.write_text(json.dumps(res, indent=1))
print("CLIP_TOP", src.name, {k: (v["top_head"], v["top"]) for k, v in res["clips"].items()}, flush=True)
