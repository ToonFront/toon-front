"""Blender headless: the measures behind the showpiece body gates, for ONE rigged GLB (a new body or the old faction body).

usage: blender -b --factory-startup --python showpiece_gates.py -- <rigged.glb> <out.json> [frames_per_clip=12] [static_input.glb old_rigged.glb]
Writes <out.json> (the numbers) and <out>.npz (the idle pose for the silhouette gate: verts + tris, Blender frame).

Measured, all in metres in the armature's frame (Blender: z up, the figure faces -y):
- height: rest-pose bounding box (z max - z min) and the floor (z min).
- hitbox: the shared hit boxes of data/skins/{blue,red}.tres at fit_height_m 1.8 (head sphere at 0.936 h, radius 0.083 h;
  torso box centred at 0.426 h, size (0.27, 0.853, 0.188) h, both on the unit's axis). Per rest-pose vertex that is
  NOT an arm or boot vertex (arm: its biggest weight on an arm or hand bone; boot: its foot-chain weights sum to
  FOOT_CHAIN or more, the rig fit's half line), the distance outside the union of the two.
- weights: unweighted vertices, the worst |sum - 1|, the most influences, read back from the file as the game reads it.
- stretch: per clip, frames_per_clip frames evenly over the clip (ends included); per edge (rest length >= 4 mm) the
  length ratio posed / rest; the clip's max and p99.9, and the bone that carries the worst edge.
- hands: per side, the rest-pose centroid of the vertices whose biggest weight is on the hand chain, and the p90 distance
  of those vertices from the hand bone's head (the glove size).
- seams: the file splits a vertex at every UV seam (copies at one rest position); per clip the largest posed distance
  between copies of one point. Above 1 mm a seam opens and the inside shows through; the edge stretch cannot see it.
- bones: rest head and tail of every bone (the "no hand moves" gate compares them with the old file).
- move (only with the static input the rig started from): how far the rig's fit moved each rest-pose vertex, per region.
  The two files share the triangle order (the rig changes positions only), so triangle i matches triangle i, its corners
  by the best of the 3 turns. The input is placed by the rig's step 1, exactly (old height about the floor, x by the
  shin band, y by the trunk depth). The bar per region is measured against the OLD rig: every fit moves a part onto
  the old body's matching part (an arm onto the old arm, a boot onto the old boot and toe line, a belly into the hit
  box round the old trunk). The gap of a region is its widest distance from an input vertex to the nearest old vertex
  of the same region; a turned part's matching point lies up to about twice that away (a splayed toe turned onto the
  old toe line sits beside the old boot), so the bar is 2 x the gap + 3 cm. A part the fit moves by the wrong rule (a
  thumb outside a named limb list, pulled 25 cm into the torso box while the arms' widest gap was 7.5 cm) fails here,
  though every other gate passes it.
"""
import json
import sys
from pathlib import Path

import bmesh
import bpy
import numpy as np

a = sys.argv[sys.argv.index("--") + 1:]
src, out = Path(a[0]), Path(a[1])
nframes = int(a[2]) if len(a) > 2 else 12
ref = Path(a[3]) if len(a) > 3 else None
old_ref = Path(a[4]) if len(a) > 4 else None
MOVE_K, MOVE_MARGIN = 2.0, 0.03
H = 1.8
HEAD_C, HEAD_R = 0.936 * H, 0.083 * H
TORSO_C, TORSO_HALF = 0.426 * H, np.array([0.27, 0.188, 0.853]) * H / 2   # Blender x, y (depth), z (up)
FOOT_CHAIN = 0.35

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=str(src))
arm = next(o for o in bpy.context.scene.objects if o.type == "ARMATURE")
body = next(o for o in bpy.context.scene.objects if o.type == "MESH" and o.parent is arm and o.vertex_groups)
names = [g.name for g in body.vertex_groups]
me = body.data
nv = len(me.vertices)
W = np.zeros((nv, len(names)))
for v in me.vertices:
    for g in v.groups:
        W[v.index, g.group] = g.weight
edges = np.array([e.vertices[:] for e in me.edges])
tris = []
bm = bmesh.new()
bm.from_mesh(me)
for f in bmesh.ops.triangulate(bm, faces=bm.faces[:])["faces"]:
    tris.append([v.index for v in f.verts])
bm.free()
tris = np.array(tris)


def evaluated() -> np.ndarray:
    bpy.context.view_layer.update()
    dg = bpy.context.evaluated_depsgraph_get()
    ev = body.evaluated_get(dg)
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
res = {"file": str(src), "verts": nv, "tris": int(len(tris))}
res["height"] = {"z_min": round(float(rest[:, 2].min()), 4), "z_max": round(float(rest[:, 2].max()), 4),
                 "height": round(float(np.ptp(rest[:, 2])), 4),
                 "bbox": [rest.min(0).round(4).tolist(), rest.max(0).round(4).tolist()]}

top = np.array(names)[W.argmax(1)]
is_arm = np.array([("Arm" in t or "Hand" in t) for t in top])
is_foot = np.array([("Foot" in t or "Toe" in t) for t in top])
# distance outside the union of the head sphere and the torso box (0 inside either)
d_head = np.maximum(np.linalg.norm(rest - [0, 0, HEAD_C], axis=1) - HEAD_R, 0)
q = np.abs(rest - [0, 0, TORSO_C]) - TORSO_HALF
d_box = np.linalg.norm(np.maximum(q, 0), axis=1)
d = np.minimum(d_head, d_box)
# the boot by its foot-chain sum, not its top bone: a heel the shin outweighs by a hair (foot 0.45) is boot; the rig's
# hit-box fit leaves a vertex alone from limb weight 0.5 and pulls it fully from 0.2, half at FOOT_CHAIN: the same line
foot_sum = W[:, [i for i, n in enumerate(names) if "Foot" in n or "Toe" in n]].sum(1)
is_boot = foot_sum >= FOOT_CHAIN
sel = ~is_arm & ~is_boot
worst = int(np.argmax(np.where(sel, d, -1)))
is_head = np.array([("Head" in t or "Neck" in t) for t in top])
trunk = sel & ~is_head
wt = int(np.argmax(np.where(trunk, d, -1)))
res["hitbox"] = {"max_out": round(float(d[sel].max()), 4), "p99_out": round(float(np.percentile(d[sel], 99)), 4),
                 "share_out_5cm": round(float((d[sel] > 0.05).mean()), 5), "worst_vertex": rest[worst].round(3).tolist(),
                 "worst_bone": str(top[worst]), "verts_measured": int(sel.sum()),
                 "max_out_incl_feet": round(float(d[~is_arm].max()), 4),
                 "head_max_out": round(float(d[sel & is_head].max()), 4),
                 "trunk_max_out": round(float(d[trunk].max()), 4), "trunk_p99_out": round(float(np.percentile(d[trunk], 99)), 4),
                 "trunk_worst_vertex": rest[wt].round(3).tolist(), "trunk_worst_bone": str(top[wt]),
                 "boot_rule": f"foot chain sum >= {FOOT_CHAIN}", "boot_by_chain_not_top": int((is_boot & ~is_foot).sum()),
                 "boot_by_chain_not_top_z_max": round(float(rest[is_boot & ~is_foot, 2].max()), 4) if (is_boot & ~is_foot).any() else None,
                 "trunk_p99_by_top_bone": round(float(np.percentile(d[~is_arm & ~is_foot & ~is_head], 99)), 4)}

s = W.sum(1)
res["weights"] = {"unweighted": int((s < 1e-6).sum()), "max_sum_err": round(float(np.abs(s - 1).max()), 6),
                  "max_influences": int((W > 0).sum(1).max())}

hands = {}
for side in ("Left", "Right"):
    m = np.array([t.startswith(f"mixamorig:{side}Hand") for t in top])
    hb = arm.data.bones[f"mixamorig:{side}Hand"]
    head = np.array(arm.matrix_world @ hb.head_local)
    hands[side] = {"verts": int(m.sum()), "centroid": rest[m].mean(0).round(4).tolist() if m.any() else None,
                   "p90_from_wrist": round(float(np.percentile(np.linalg.norm(rest[m] - head, axis=1), 90)), 4) if m.any() else None}
res["hands"] = hands
res["bones"] = {b.name: [[round(float(x), 5) for x in arm.matrix_world @ b.head_local], [round(float(x), 5) for x in arm.matrix_world @ b.tail_local]]
                for b in arm.data.bones}

L0 = np.linalg.norm(rest[edges[:, 0]] - rest[edges[:, 1]], axis=1)
ok = L0 >= 0.004
# regions by the edge's first vertex's biggest bone: lower = hips, thighs, shins (the skirt zone), feet, torso, head, arms
def region(t: str) -> str:   # garment-mesh-7: a garment's own bones (Cloth_*) are the garment region, judged by the garment gates
    return ("garment" if t.startswith("Cloth_") else "arms" if ("Arm" in t or "Hand" in t or "Shoulder" in t) else "head" if ("Head" in t or "Neck" in t) else
            "feet" if ("Foot" in t or "Toe" in t) else "lower" if ("Hips" in t or "Leg" in t) else "torso")
reg_v = np.array([region(t) for t in top])
REG_E = {k: (reg_v[edges[:, 0]] == k)[ok] for k in ("arms", "head", "feet", "lower", "torso") + (("garment",) if (reg_v == "garment").any() else ())}
T0 = np.linalg.norm(rest[tris[:, [1, 2, 0]]] - rest[tris], axis=2)
TA = 0.5 * np.linalg.norm(np.cross(rest[tris[:, 1]] - rest[tris[:, 0]], rest[tris[:, 2]] - rest[tris[:, 0]]), axis=1)
TB = reg_v[tris[:, 0]] != "garment"   # the area row measures the body; a garment's own triangles are judged by garment_area
_, first, inv = np.unique(np.round(rest / 1e-5).astype(np.int64), axis=0, return_index=True, return_inverse=True)
seam_a = np.nonzero(first[inv.ravel()] != np.arange(nv))[0]
seam_b = first[inv.ravel()][seam_a]          # each split copy against the first copy of its point
seam = {}
arm.data.pose_position = "POSE"
ad = arm.animation_data_create()
stretch = {}
idle_pose = None
for act in sorted(bpy.data.actions, key=lambda x: x.name):
    ad.action = act
    lo, hi = act.frame_range
    worst_r, all_r, worst_at, reg_max, area_out = 0.0, [], None, {}, []
    for f in np.linspace(lo, hi, nframes):
        bpy.context.scene.frame_set(int(f), subframe=float(f - int(f)))
        p = evaluated()
        if act.name == "idle" and idle_pose is None:
            idle_pose = p
        r = np.linalg.norm(p[edges[:, 0]] - p[edges[:, 1]], axis=1)[ok] / L0[ok]
        if len(seam_a):
            seam[act.name] = max(seam.get(act.name, 0.0), float(np.linalg.norm(p[seam_a] - p[seam_b], axis=1).max()))
        all_r.append(r)
        for reg, m in REG_E.items():
            if m.any():
                reg_max[reg] = max(reg_max.get(reg, 0.0), float(r[m].max()))
        tr = np.linalg.norm(p[tris[:, [1, 2, 0]]] - p[tris], axis=2) / np.maximum(T0, 1e-9)
        area_out.append(float(TA[(tr.max(1) > 1.6) & TB].sum() / TA[TB].sum()))
        i = int(np.argmax(r))
        if r[i] > worst_r:
            e = edges[ok][i]
            worst_r, worst_at = float(r[i]), {"frame": round(float(f), 2), "bone": str(top[e[0]]), "rest_xyz": rest[e[0]].round(3).tolist()}
    allr = np.concatenate(all_r)
    stretch[act.name] = {"max": round(worst_r, 3), "p999": round(float(np.percentile(allr, 99.9)), 3), "worst": worst_at,
                         "region_max": {k: round(v, 3) for k, v in reg_max.items()}, "area_over_1_6": round(max(area_out), 4)}
res["stretch"] = stretch
res["stretch_max"] = round(max(v["max"] for v in stretch.values()), 3)
res["stretch_p999_max"] = round(max(v["p999"] for v in stretch.values()), 3)
res["stretch_region_max"] = {k: round(max(v["region_max"].get(k, 0) for v in stretch.values()), 3) for k in REG_E}
res["stretch_area_max"] = round(max(v["area_over_1_6"] for v in stretch.values()), 4)
res["clips"] = sorted(stretch)
res["seams"] = {"split_verts": int(len(seam_a)), "max_open_m": round(max(seam.values(), default=0.0), 5),
                "per_clip": {k: round(v, 5) for k, v in seam.items()}}
def import_mesh(path: Path, rest_pose: bool):
    """World vertices (the rest pose for a skinned file), triangles in file order, the mesh object."""
    before = set(bpy.context.scene.objects)
    bpy.ops.import_scene.gltf(filepath=str(path))
    new = [o for o in bpy.context.scene.objects if o not in before]
    am = next((o for o in new if o.type == "ARMATURE"), None)
    ob = next(o for o in new if o.type == "MESH" and (am is None or (o.parent is am and o.vertex_groups)))
    if am is not None and rest_pose:
        am.data.pose_position = "REST"
        if am.animation_data:
            am.animation_data.action = None
    bpy.context.view_layer.update()
    ev = ob.evaluated_get(bpy.context.evaluated_depsgraph_get())
    mm = ev.to_mesh()
    v = np.empty(len(mm.vertices) * 3)
    mm.vertices.foreach_get("co", v)
    ev.to_mesh_clear()
    M = np.array(ob.matrix_world)
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    t = np.array([[x.index for x in f.verts] for f in bmesh.ops.triangulate(bm, faces=bm.faces[:])["faces"]])
    bm.free()
    return v.reshape(-1, 3) @ M[:3, :3].T + M[:3, 3], t, ob


if ref is not None and old_ref is not None:
    X, rt, _ = import_mesh(ref, False)
    Vo, _, ob = import_mesh(old_ref, True)
    if len(rt) != len(tris):
        res["move"] = {"error": f"triangle counts differ: input {len(rt)}, rigged {len(tris)}"}
    else:
        # showpiece_rig.py step 1, exactly: scale to the old height about the floor, x by the shin band, y by the trunk depth
        def shin(Y):
            m = (Y[:, 2] > 0.12) & (Y[:, 2] < 0.38)
            return (Y[m, 0].min() + Y[m, 0].max()) / 2
        def trunk_y(Y):
            m = (Y[:, 2] > 0.95) & (Y[:, 2] < 1.45) & (np.abs(Y[:, 0]) < 0.2)
            return (np.percentile(Y[m, 1], 2) + np.percentile(Y[m, 1], 98)) / 2
        X = (X - [0, 0, X[:, 2].min()]) * (np.ptp(Vo[:, 2]) / np.ptp(X[:, 2])) + [0, 0, Vo[:, 2].min()]
        X[:, :2] += [shin(Vo) - shin(X), trunk_y(Vo) - trunk_y(X)]
        # corners: the turn of each input triangle that lies closest to the rigged one
        turns = [rt[:, [i, (i + 1) % 3, (i + 2) % 3]] for i in range(3)]
        cost = np.array([np.linalg.norm(X[tu] - rest[tris], axis=2).sum(1) for tu in turns])
        rc = np.choose(cost.argmin(0)[:, None], turns)
        X0 = np.zeros((nv, 3))
        X0[tris.ravel()] = X[rc.ravel()]
        mv = np.linalg.norm(rest - X0, axis=1)
        # the gap: per input vertex, the distance to the nearest old vertex of its region
        on = [gg.name for gg in ob.vertex_groups]
        ow = np.zeros((len(Vo), len(on)))
        for v in ob.data.vertices:
            for gg in v.groups:
                ow[v.index, gg.group] = gg.weight
        oreg = np.array([region(t_) for t_ in np.array(on)[ow.argmax(1)]])
        from mathutils.kdtree import KDTree
        gap = np.zeros(nv)
        reg_max, worst, bar, gmax = {}, {}, {}, {}
        for rg in ("arms", "head", "feet", "lower", "torso"):
            mo_, mn = oreg == rg, reg_v == rg
            if not (mo_.any() and mn.any()):
                continue
            kd = KDTree(int(mo_.sum()))
            for j, c in enumerate(Vo[mo_]):
                kd.insert(c, j)
            kd.balance()
            for i in np.nonzero(mn)[0]:
                gap[i] = kd.find(X0[i])[2]
            i = int(np.argmax(np.where(mn, mv, -1)))
            reg_max[rg] = round(float(mv[i]), 4)
            worst[rg] = {"rest_xyz": rest[i].round(3).tolist(), "bone": str(top[i]), "gap_here": round(float(gap[i]), 4)}
            gmax[rg] = round(float(gap[mn].max()), 4)
            bar[rg] = round(MOVE_K * gmax[rg] + MOVE_MARGIN, 4)
        res["move"] = {"region_max": reg_max, "worst": worst, "gap_max": gmax, "bar": bar,
                       "bar_rule": f"{MOVE_K} x the region's widest gap to the old rig + {MOVE_MARGIN} m",
                       "p50": round(float(np.median(mv)), 5), "turns_used": np.bincount(cost.argmin(0), minlength=3).tolist()}
np.savez_compressed(out.with_suffix(".npz"), idle=idle_pose if idle_pose is not None else rest, rest=rest, tris=tris)
out.write_text(json.dumps(res, indent=1))
print("GATES", json.dumps({k: res[k] for k in ("height", "hitbox", "weights", "stretch_max", "stretch_p999_max", "stretch_region_max", "stretch_area_max", "seams") + (("move",) if "move" in res else ())}))
