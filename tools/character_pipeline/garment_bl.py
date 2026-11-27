"""Blender headless side of garment.py: a long garment (apron, long coat) as its own thin surface over a body with real legs.

usage: blender -b --factory-startup --python garment_bl.py -- <mode> ...
  classify <glb> <hints.json> <out_dir>                 the garment faces of a FUSED body by colour (debug renders + npz)
  shell    <fused.glb> <hints.json> <out.glb> <rep.json> cut the garment's outer shell from the fused body (rest pose)
  dress    <body.glb> <shell.glb> <hints.json> <out.glb> <rep.json>   fit + weight the shell, join it into the body mesh
  gates    <glb> <out.json> [frames=12] [hints.json]    the two garment gates: clearance and garment stretch
  render   <glb> <out_dir> <px> <clip|REST> <frame> <view...>         textured views (front back right left below)

All positions in metres in the armature's frame (Blender: z up, the figure faces -y), the old faction rest pose.
The garment is the faces of the material named "garment*" (a dressed body), or, in a fused body that has none, the faces
whose albedo lies within GARMENT_DE of the garment colour sampled by front rays at the hint points (the classifier
branch: every report says which branch decided).
"""
import json
import math
import sys
from pathlib import Path

import bpy
import numpy as np
from mathutils import Quaternion, Vector
from mathutils.bvhtree import BVHTree

A = sys.argv[sys.argv.index("--") + 1:]
MODE = A[0]
P = "mixamorig:"
LEG_BONES = [P + s + b for s in ("Left", "Right") for b in ("UpLeg", "Leg")]
GARMENT_DE = 14.0          # Lab distance of a face's albedo to the garment reference (the classifier branch)
GARMENT_REF_XZ = [(0.0, 0.55), (0.05, 0.5), (-0.05, 0.5), (0.0, 0.45)]   # default front-ray points: the hem's centre


# ---------------------------------------------------------------- common

def load(path: str):
    """Import a GLB; return (armature or None, the skinned body mesh or the largest mesh)."""
    before = set(bpy.context.scene.objects)
    bpy.ops.import_scene.gltf(filepath=str(path))
    new = [o for o in bpy.context.scene.objects if o not in before]
    arm = next((o for o in new if o.type == "ARMATURE"), None)
    ms = [o for o in new if o.type == "MESH"]
    ob = max([o for o in ms if arm is not None and o.parent is arm and o.vertex_groups] or ms, key=lambda o: len(o.data.vertices))
    return arm, ob


def rest_pose(arm) -> None:
    if arm is not None:
        arm.data.pose_position = "REST"
        if arm.animation_data:
            arm.animation_data.action = None


def evaluated(ob) -> np.ndarray:
    bpy.context.view_layer.update()
    ev = ob.evaluated_get(bpy.context.evaluated_depsgraph_get())
    m = ev.to_mesh()
    p = np.empty(len(m.vertices) * 3)
    m.vertices.foreach_get("co", p)
    ev.to_mesh_clear()
    M = np.array(ob.matrix_world)
    return p.reshape(-1, 3) @ M[:3, :3].T + M[:3, 3]


def tris_of(me) -> tuple:
    """Triangles (vertex ids), their material index and their corner loops (for UVs), in loop-triangle order."""
    me.calc_loop_triangles()
    n = len(me.loop_triangles)
    t = np.empty(n * 3, dtype=np.int64)
    me.loop_triangles.foreach_get("vertices", t)
    lp = np.empty(n * 3, dtype=np.int64)
    me.loop_triangles.foreach_get("loops", lp)
    mi = np.empty(n, dtype=np.int64)
    me.loop_triangles.foreach_get("material_index", mi)
    return t.reshape(-1, 3), mi, lp.reshape(-1, 3)


def weights(ob) -> tuple:
    names = [g.name for g in ob.vertex_groups]
    W = np.zeros((len(ob.data.vertices), len(names)))
    for v in ob.data.vertices:
        for g in v.groups:
            W[v.index, g.group] = g.weight
    return names, W


def lab(rgb: np.ndarray) -> np.ndarray:
    """sRGB (0-1, as stored in the 8-bit texture) to CIE Lab (D65); the same as showpiece_rig.lab."""
    c = np.where(rgb > 0.04045, ((rgb + 0.055) / 1.055) ** 2.4, rgb / 12.92)
    xyz = c @ np.array([[0.4124, 0.3576, 0.1805], [0.2126, 0.7152, 0.0722], [0.0193, 0.1192, 0.9505]]).T / [0.9505, 1.0, 1.089]
    f = np.where(xyz > 0.008856, np.cbrt(xyz), 7.787 * xyz + 16 / 116)
    return np.stack([116 * f[:, 1] - 16, 500 * (f[:, 0] - f[:, 1]), 200 * (f[:, 1] - f[:, 2])], 1)


def albedo(ob, slot: int = 0):
    mat = ob.data.materials[slot] if len(ob.data.materials) > slot else None
    img = next((n.image for n in (mat.node_tree.nodes if mat and mat.use_nodes else []) if n.type == "TEX_IMAGE" and n.image
                and "normal" not in n.image.name.lower()), None)
    return None if img is None else np.array(img.pixels[:]).reshape(img.size[1], img.size[0], -1)[:, :, :3]


def tri_colour(me, lp: np.ndarray, px: np.ndarray) -> np.ndarray:
    """The albedo (sRGB 0-1) at each triangle's UV centroid and its 3 corners pulled 1/3 in, averaged."""
    uv = np.empty(len(me.loops) * 2)
    me.uv_layers.active.data.foreach_get("uv", uv)
    uv = uv.reshape(-1, 2)[lp]                       # (n, 3, 2)
    c = uv.mean(1, keepdims=True)
    pts = np.concatenate([c, c + (uv - c) * (2 / 3)], 1)   # (n, 4, 2)
    h, w = px.shape[:2]
    iy = np.clip((pts[..., 1] % 1.0) * (h - 1), 0, h - 1).astype(int)
    ix = np.clip((pts[..., 0] % 1.0) * (w - 1), 0, w - 1).astype(int)
    return px[iy, ix].mean(1)


def weld(V: np.ndarray) -> np.ndarray:
    """Vertex -> welded point id (the file splits a vertex at every UV seam)."""
    _, inv = np.unique(np.round(V / 1e-5).astype(np.int64), axis=0, return_inverse=True)
    return inv.ravel()


def tri_adjacency(T: np.ndarray, wid: np.ndarray) -> list:
    """Triangles sharing a welded edge."""
    from collections import defaultdict
    by_edge = defaultdict(list)
    Tw = wid[T]
    for i, (a, b, c) in enumerate(Tw.tolist()):
        for e in ((a, b), (b, c), (c, a)):
            by_edge[(min(e), max(e))].append(i)
    adj = [[] for _ in range(len(T))]
    for fs in by_edge.values():
        for i in fs:
            adj[i].extend(j for j in fs if j != i)
    return adj


def grow(adj: list, keep: np.ndarray, seed) -> np.ndarray:
    out = np.zeros(len(adj), bool)
    todo = [int(s) for s in seed if keep[s]]
    out[todo] = True
    while todo:
        for j in adj[todo.pop()]:
            if keep[j] and not out[j]:
                out[j] = True
                todo.append(j)
    return out


def bones(arm, posed: bool) -> dict:
    """Bone name -> (head, tail) in world space, posed or rest."""
    M = np.array(arm.matrix_world)
    def w(p):
        return M[:3, :3] @ np.array(p) + M[:3, 3]
    if posed:
        return {pb.name: (w(pb.head), w(pb.tail)) for pb in arm.pose.bones}
    return {b.name: (w(b.head_local), w(b.tail_local)) for b in arm.data.bones}


def seg_closest(p: np.ndarray, a: np.ndarray, b: np.ndarray) -> np.ndarray:
    ab = b - a
    t = np.clip((p - a) @ ab / (ab @ ab), 0, 1)
    return a + t[:, None] * ab


def front_hits(V: np.ndarray, T: np.ndarray, pts) -> list:
    bvh = BVHTree.FromPolygons([Vector(p) for p in V], T.tolist())
    out = []
    for x, z in pts:
        h = bvh.ray_cast(Vector((x, -3.0, z)), Vector((0, 1, 0)))
        if h[2] is not None:
            out.append(int(h[2]))
    return out


def classify(ob, V: np.ndarray, T: np.ndarray, lp: np.ndarray, hints: dict) -> tuple:
    """The classifier branch: garment triangles of a fused body by albedo colour, grown from the front reference hits
    over the mesh, small enclosed non-garment patches (stains, the tie strings) filled. Returns (mask, report)."""
    px = albedo(ob)
    col = lab(tri_colour(ob.data, lp, px))
    pts = [tuple(p) for p in hints.get("garment_ref_xz", GARMENT_REF_XZ)]
    ref = front_hits(V, T, pts)
    g_lab = col[ref]                                   # every reference hit is a garment colour (shading, stains)
    de = np.linalg.norm(col[:, None, :] - g_lab[None], axis=2).min(1)
    bar = float(hints.get("garment_de", GARMENT_DE))
    zc = V[T].mean(1)[:, 2]
    cand = (de < bar) & (zc < float(hints.get("garment_z_max", 9.0)))
    wid = weld(V)
    adj = tri_adjacency(T, wid)
    g = grow(adj, cand, ref)
    # enclosed patches: a non-garment component whose every neighbour outside it is garment, under HOLE_MAX triangles
    hole_max = int(hints.get("garment_hole_max", 400))
    seen = g.copy()
    filled = 0
    for s in range(len(T)):
        if seen[s]:
            continue
        comp = grow(adj, ~g, [s])
        seen |= comp
        ids = np.nonzero(comp)[0]
        border = {j for i in ids for j in adj[i] if not comp[j]}
        if len(ids) <= hole_max and border and all(g[j] for j in border):
            g[ids] = True
            filled += len(ids)
    rep = {"branch": "classifier (no garment material): albedo within dE %.0f of the front reference" % bar,
           "ref_xz": pts, "ref_tris": len(ref), "ref_lab": g_lab.round(1).tolist(), "cand_tris": int(cand.sum()),
           "garment_tris": int(g.sum()), "holes_filled_tris": filled}
    return g, rep


def garment_mask(ob, V, T, mi, lp, hints) -> tuple:
    mats = [m.name if m else "" for m in ob.data.materials]
    gi = [i for i, n in enumerate(mats) if n.lower().startswith("garment")]
    if gi:
        return np.isin(mi, gi), {"branch": f"material {[mats[i] for i in gi]}", "garment_tris": int(np.isin(mi, gi).sum())}
    return classify(ob, V, T, lp, hints)


# ---------------------------------------------------------------- render

VIEWS = {"front": ((math.pi / 2, 0, 0), (0, -1, 0)), "right": ((math.pi / 2, 0, math.pi / 2), (1, 0, 0)),
         "back": ((math.pi / 2, 0, math.pi), (0, 1, 0)), "left": ((math.pi / 2, 0, -math.pi / 2), (-1, 0, 0)),
         "below": ((math.pi, 0, 0), (0, 0, -1)), "back_low": ((math.pi / 2 + 0.6, 0, math.pi), (0, 1, -0.68))}


def render_views(out: Path, px: int, views: list, color_type: str = "TEXTURE", frame_pts: np.ndarray | None = None) -> None:
    sc = bpy.context.scene
    ms = [o for o in sc.objects if o.type == "MESH" and len(o.data.vertices) > 100 and not o.hide_render]
    for o in sc.objects:
        if o.type == "MESH" and o not in ms:
            o.hide_render = True
    pts = frame_pts if frame_pts is not None else np.concatenate([evaluated(o) for o in ms])
    lo, hi = pts.min(0), pts.max(0)
    ctr, L = (lo + hi) / 2, float(np.ptp(pts, axis=0).max())
    for o in ms:
        for mat in o.data.materials:
            if mat and mat.use_nodes:
                img = next((n for n in mat.node_tree.nodes if n.type == "TEX_IMAGE" and n.image and "normal" not in n.image.name.lower()), None)
                if img:
                    mat.node_tree.nodes.active = img
    sc.render.engine = "BLENDER_WORKBENCH"
    sh = sc.display.shading
    sh.light, sh.color_type, sh.show_specular_highlight, sh.show_object_outline = "FLAT", color_type, False, False
    sc.view_settings.view_transform = "Standard"
    sc.render.film_transparent = True
    sc.render.filter_size = 0.0
    sc.render.image_settings.color_mode = "RGBA"
    sc.render.resolution_x = sc.render.resolution_y = px
    cd = bpy.data.cameras.new("c")
    cam = bpy.data.objects.new("c", cd)
    sc.collection.objects.link(cam)
    sc.camera = cam
    cd.type, cd.ortho_scale, cd.clip_end = "ORTHO", 1.1 * L, 100 * L
    out.mkdir(parents=True, exist_ok=True)
    for v in views:
        e, d = VIEWS[v]
        cam.rotation_euler = e
        cam.location = Vector(ctr) + 3 * L * Vector(d).normalized()
        sc.render.filepath = str(out / f"{v}.png")
        bpy.ops.render.render(write_still=True)


def set_clip(arm, clip: str, frame: float | None) -> None:
    if arm is None:
        return
    if clip == "REST":
        rest_pose(arm)
        return
    arm.data.pose_position = "POSE"
    act = bpy.data.actions[clip]
    arm.animation_data_create().action = act
    lo, hi = act.frame_range
    f = frame if frame is not None else (lo + hi) / 2
    bpy.context.scene.frame_set(int(f), subframe=f - int(f))


def render() -> None:
    src, out, px, clip = A[1], Path(A[2]), int(A[3]), A[4]
    frame = None if A[5] in ("-", "mid") else float(A[5])
    views = A[6:] or ["front", "back", "right", "below"]
    bpy.ops.wm.read_factory_settings(use_empty=True)
    arm, ob = load(src)
    set_clip(arm, clip, frame)
    render_views(out, px, views)
    print("RENDER", out)


# ---------------------------------------------------------------- classify (debug)

def classify_mode() -> None:
    src, hints, out = A[1], json.loads(Path(A[2]).read_text()) if Path(A[2]).exists() else {}, Path(A[3])
    bpy.ops.wm.read_factory_settings(use_empty=True)
    arm, ob = load(src)
    rest_pose(arm)
    V = evaluated(ob)
    T, mi, lp = tris_of(ob.data)
    g, rep = classify(ob, V, T, lp, hints)
    out.mkdir(parents=True, exist_ok=True)
    np.savez_compressed(out / "classify.npz", V=V, T=T, g=g)
    (out / "classify.json").write_text(json.dumps(rep, indent=1))
    print("CLASSIFY", json.dumps(rep))
    # debug render: garment red, body grey (material colours, flat)
    me = ob.data
    red = bpy.data.materials.new("dbg_garment"); red.diffuse_color = (0.9, 0.1, 0.1, 1)
    grey = bpy.data.materials.new("dbg_body"); grey.diffuse_color = (0.55, 0.55, 0.6, 1)
    me.materials.clear(); me.materials.append(grey); me.materials.append(red)
    tri_g = np.zeros(len(me.polygons), bool)
    lt = me.loop_triangles
    pi = np.empty(len(lt), dtype=np.int64)
    lt.foreach_get("polygon_index", pi)
    tri_g[pi[g]] = True
    me.polygons.foreach_set("material_index", tri_g.astype(np.int32))
    me.update()
    render_views(out, 512, ["front", "back", "right", "below"], "MATERIAL")



# ---------------------------------------------------------------- shell (method 2a)

SHELL_T = 0.008          # the shell's thickness, inward (a thin apron or coat; the rim closes it)
SHELL_BACK_NY = 0.35     # front-only garments (an apron): a face whose normal points more than this to the back is not the garment
SHELL_DOWN_NZ = -0.5     # a face whose normal points this far down is the hem's underside, welded to the shins
SHELL_BEHIND = 0.0       # front-only: below the hip line, a face this far behind its nearest leg bone (+y) is the leg web
SHELL_WELD_MARGIN = 0.01 # a garment face nearer a shin bone than the body's own shin radius + 1 cm is the weld itself


def tri_normals(V: np.ndarray, T: np.ndarray) -> np.ndarray:
    n = np.cross(V[T[:, 1]] - V[T[:, 0]], V[T[:, 2]] - V[T[:, 0]])
    return n / np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-12)


def leg_dist(X: np.ndarray, B: dict, names: list) -> np.ndarray:
    return np.min([np.linalg.norm(X - seg_closest(X, *B[n]), axis=1) for n in names], axis=0)


def shell() -> None:
    """Cut the garment's OUTER shell from a fused rigged body (rest pose): the garment faces by colour, minus the faces
    that point to the back (front-only garments), the hem's underside and the faces welded to the shins; the largest
    piece left, solidified SHELL_T inward. Writes a static GLB (material "garment", the fused body's texture)."""
    src, hints, out, rep_p = A[1], json.loads(Path(A[2]).read_text()) if Path(A[2]).exists() else {}, A[3], Path(A[4])
    bpy.ops.wm.read_factory_settings(use_empty=True)
    arm, ob = load(src)
    rest_pose(arm)
    V = evaluated(ob)
    T, mi, lp = tris_of(ob.data)
    g, rep = classify(ob, V, T, lp, hints)
    B = bones(arm, False)
    N, C = tri_normals(V, T), V[T].mean(1)
    names, W = weights(ob)
    col = {n: i for i, n in enumerate(names)}
    shins = [P + "LeftLeg", P + "RightLeg"]
    # the body's own shin radius: non-garment vertices on a shin bone, between the boot top and the hem
    gv = np.zeros(len(V), bool)
    gv[T[g].ravel()] = True
    top = np.array(names)[W.argmax(1)]
    sh = np.isin(top, shins) & ~gv & (V[:, 2] > 0.18) & (V[:, 2] < 0.32)
    r_shin = float(np.percentile(leg_dist(V[sh], B, shins), 90)) if sh.any() else 0.07
    keep = g.copy()
    drop = {}
    if hints.get("garment_front_only", True):
        m = keep & (N[:, 1] > SHELL_BACK_NY); drop["back_facing"] = int(m.sum()); keep &= ~m
        # the fused web between the thighs at the back (grey trouser faces the colour test also picks, main 12:26):
        # below the hip line, a face behind its nearest leg bone's centre line is not on a front-only garment
        legs = [P + s + b for s in ("Left", "Right") for b in ("UpLeg", "Leg")]
        cs = np.stack([seg_closest(C, *B[n]) for n in legs])
        near = cs[np.linalg.norm(cs - C[None], axis=2).argmin(0), np.arange(len(C))]
        m = keep & (C[:, 2] < float(B[P + "Hips"][0][2])) & (C[:, 1] > near[:, 1] + SHELL_BEHIND)
        drop["behind_legs"] = int(m.sum()); keep &= ~m
    if "garment_open_front" in hints:
        # a coat tail (Design note 18:51): the front stays open, no garment in front of the thighs. A face whose centre
        # lies more than this (m) in front (-y) of its nearest leg bone's centre line is the coat's front, not the tail.
        legs = [P + s + b for s in ("Left", "Right") for b in ("UpLeg", "Leg")]
        cs = np.stack([seg_closest(C, *B[n]) for n in legs])
        near = cs[np.linalg.norm(cs - C[None], axis=2).argmin(0), np.arange(len(C))]
        m = keep & (C[:, 1] < near[:, 1] - float(hints["garment_open_front"]))
        drop["open_front"] = int(m.sum()); keep &= ~m
    # the hem only (below the knee): a belly overhang also faces down and is cloth
    m = keep & (N[:, 2] < SHELL_DOWN_NZ) & (C[:, 2] < float(B[P + "LeftLeg"][0][2])); drop["hem_underside"] = int(m.sum()); keep &= ~m
    m = keep & (leg_dist(C, B, shins) < r_shin + SHELL_WELD_MARGIN); drop["welded_to_shins"] = int(m.sum()); keep &= ~m
    # the largest piece left
    adj = tri_adjacency(T, weld(V))
    best = np.zeros(len(T), bool)
    seen = ~keep
    for s0 in np.nonzero(keep)[0]:
        if seen[s0]:
            continue
        comp = grow(adj, keep, [s0])
        seen |= comp
        if comp.sum() > best.sum():
            best = comp
    drop["small_pieces"] = int((keep & ~best).sum())
    keep = best
    # a new object with the kept polygons, rest positions, the fused body's material renamed "garment"
    me = ob.data
    pi = np.empty(len(me.loop_triangles), dtype=np.int64)
    me.loop_triangles.foreach_get("polygon_index", pi)
    pk = np.zeros(len(me.polygons), bool)
    np.logical_or.at(pk, pi, keep)
    pbad = np.zeros(len(me.polygons), bool)
    np.logical_or.at(pbad, pi, ~keep)
    pk &= ~pbad
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(me)
    for v, co in zip(bm.verts, V):
        v.co = co
    bm.faces.ensure_lookup_table()
    bmesh.ops.delete(bm, geom=[f for f in bm.faces if not pk[f.index]], context="FACES")
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
    gme = bpy.data.meshes.new("garment")
    bm.to_mesh(gme)
    bm.free()
    gob = bpy.data.objects.new("garment", gme)
    bpy.context.scene.collection.objects.link(gob)
    mat = me.materials[0].copy()
    mat.name = "garment"
    gme.materials.clear()
    gme.materials.append(mat)
    gob.vertex_groups.clear()
    sol = gob.modifiers.new("solid", "SOLIDIFY")
    sol.thickness, sol.offset, sol.use_rim, sol.use_even_offset = float(hints.get("shell_t", SHELL_T)), -1.0, True, True
    bpy.ops.object.select_all(action="DESELECT")
    bpy.context.view_layer.objects.active = gob
    gob.select_set(True)
    bpy.ops.object.modifier_apply(modifier=sol.name)
    for o in list(bpy.context.scene.objects):
        if o is not gob:
            bpy.data.objects.remove(o)
    GV = evaluated(gob)
    rep |= {"drop": drop, "r_shin": round(r_shin, 4), "kept_tris": int(keep.sum()), "shell_verts": len(GV),
            "shell_polys": len(gme.polygons), "thickness": sol.thickness if False else float(hints.get("shell_t", SHELL_T)),
            "bbox": [GV.min(0).round(3).tolist(), GV.max(0).round(3).tolist()]}
    bpy.ops.export_scene.gltf(filepath=out, export_format="GLB", export_image_format="JPEG", export_jpeg_quality=90,
                              use_selection=False)
    rep_p.write_text(json.dumps(rep, indent=1))
    print("SHELL", json.dumps(rep))


# ---------------------------------------------------------------- dress: fit, weights, join

CLEAR_MIN = 0.012        # at rest the garment's inner wall stays at least this far outside the body (pushed out along the body normal)
LEG_DROP = 0.12          # below the hip line the thigh share fades in over this height
SMOOTH_IT = 20           # graph smoothing of the garment weights (over the shell's welded surface)


SLIT_GAP = 0.006         # the slit's width at rest: each panel's cut edge 3 mm toward its own side, tapered to 0 over
                         #   SLIT_TAPER below the slit top. A slit is an opening by design; with no width its two edges
                         #   would be copies at one rest position, and the seams gate (made for UV seams) would read
                         #   the designed opening as a seam that opens.
SLIT_TAPER = 0.03
SLIT_BLEND = 0.04        # below the slit top the panel's own thigh share fades in over this height (the waist band blend)
SLIT_SMOOTH = 6          # the slit's weight smoothing: 20 iterations (SMOOTH_IT) would widen the narrow band blend ~3x
# Clean hem (Design note 20:25 2026-11-24, step 2; hint hem_clean, default off): the TRELLIS shell's hem is ragged (spikes
# below, slits up into the cloth). The lookout shell is 13 closed pieces: 3 overlapping panels and small fragments (the
# spikes, pocket flaps). The hint cuts every piece at one height, closes each cut with a flat cap (normals down, UVs and
# material from the cloth beside each corner) and deletes the small pieces (< HEM_BIG of the verts) that reach below the
# cut + HEM_FRAG, so the hem is one straight edge. hem_clean true = auto: the lowest height, scanned up in HEM_STEP, where
# every big piece the plane crosses is cut in ONE closed loop (a slit or a spike adds one) and the big pieces' cut spans
# >= HEM_SPAN of their width; plus HEM_MARGIN. A number = that height (m).
HEM_STEP = 0.005
HEM_SPAN = 0.9
HEM_MARGIN = 0.005
HEM_BIG = 0.05
HEM_FRAG = 0.05
# Clean top (Design note 21:27 2026-11-24; hint top_clean, default off): the shell's TOP edge under the jacket hem is ragged
# too (lookout: teeth up to 0.899, notches down to ~0.867); the jacket's light hem trim shows through the notches as specks
# in back views. hem_clean's cut, mirrored: scan UP from the floor in TOP_STEP while every big piece is one loop and the
# cut spans >= HEM_SPAN of the big pieces' width in their top TOP_BAND (a waist is narrower than a hem); the cut goes
# TOP_MARGIN under the last clean section (under the lowest notch), never under the floor. Caps face up; only the small
# pieces that lie wholly above the cut - HEM_FRAG are deleted (a taller one, a side flap, is cut like the panels).
# The floor = the cloth hinge cloth_z[0] (the jacket hem's lowest point): a lower cut opens a gap between jacket and tail,
# so a floor section that is not clean, or a number under the floor, raises. Not a scan DOWN from the top: there each
# piece is one loop on its highest tooth (the lookout cut at 0.8954 kept every notch). 1 mm steps and a 2 mm margin:
# hem_clean's 5 + 5 mm overshoot the floor by a step. top_clean true = auto, a number = that height (m).
TOP_STEP = 0.001
TOP_MARGIN = 0.002
TOP_BAND = 0.05


def hem_pieces(bm) -> list:
    """The connected pieces of bm as lists of verts, largest first."""
    seen, out = set(), []
    for v0 in bm.verts:
        if v0 in seen:
            continue
        st, c = [v0], []
        seen.add(v0)
        while st:
            v = st.pop()
            c.append(v)
            for e in v.link_edges:
                w = e.other_vert(v)
                if w not in seen:
                    seen.add(w)
                    st.append(w)
        out.append(c)
    return sorted(out, key=len, reverse=True)


def hem_section(bm, z: float, lay, big: set) -> tuple:
    """At height z (bm untouched): (largest number of closed loops in one big piece, x width of the big pieces' cut)."""
    import bmesh
    b2 = bm.copy()
    ly = b2.verts.layers.int[lay.name]
    cut = bmesh.ops.bisect_plane(b2, geom=b2.verts[:] + b2.edges[:] + b2.faces[:], dist=1e-6, plane_co=(0, 0, z),
                                 plane_no=(0, 0, 1))["geom_cut"]
    es = [e for e in cut if isinstance(e, bmesh.types.BMEdge) and e.verts[0][ly] in big]
    par: dict = {}
    def root(i):   # noqa: E306
        while par.setdefault(i, i) != i:
            i = par[i]
        return i
    for e in es:
        par[root(e.verts[0])] = root(e.verts[1])
    loops: dict = {}
    for v in list(par):
        loops.setdefault(v[ly], set()).add(root(v))
    xs = [v.co.x for e in es for v in e.verts]
    n, w = max((len(s) for s in loops.values()), default=0), (max(xs) - min(xs)) if xs else 0.0
    b2.free()
    return n, w


def hem_clean(gob, hint, top: bool = False, floor: float | None = None) -> dict:
    """Hint hem_clean (see the constants), or with top=True hint top_clean (see TOP_STEP). Returns the report."""
    import bmesh
    me = gob.data
    bm = bmesh.new()
    bm.from_mesh(me)
    lay = bm.verts.layers.int.new("hem_piece")
    pcs = hem_pieces(bm)
    for k, c in enumerate(pcs):
        for v in c:
            v[lay] = k
    big = {k for k, c in enumerate(pcs) if len(c) >= HEM_BIG * len(bm.verts)}
    bz = [v.co.z for k in big for v in pcs[k]]
    bx = [v.co.x for k in big for v in pcs[k]]
    width, scan = max(bx) - min(bx), []
    if top:
        tx = [v.co.x for k in big for v in pcs[k] if v.co.z >= max(bz) - TOP_BAND]
        width = max(tx) - min(tx)
    if hint is True and top:
        z = floor
        while z < max(bz):
            n, w = hem_section(bm, z, lay, big)
            scan.append([round(z, 4), n, round(w / width, 3)])
            if n != 1 or w < HEM_SPAN * width:
                break
            z += TOP_STEP
        if len(scan) < 2:
            raise RuntimeError(f"top_clean: the section at the floor {floor} is not clean, scan {scan}")
        h = max(z - TOP_STEP - TOP_MARGIN, floor)
    elif hint is True:
        z = min(bz) + HEM_STEP
        while z < max(bz):
            n, w = hem_section(bm, z, lay, big)
            scan.append([round(z, 3), n, round(w / width, 3)])
            if n == 1 and w >= HEM_SPAN * width:
                break
            z += HEM_STEP
        else:
            raise RuntimeError(f"hem_clean: no clean section, scan {scan}")
        h = z + HEM_MARGIN
    else:
        h = float(hint)
    if top and floor is not None and h < floor:
        raise RuntimeError(f"top_clean: cut z {h:.4f} under the floor {floor} (the jacket hem): a gap opens, scan {scan}")
    nv, nf = len(bm.verts), len(bm.faces)
    if top:
        frag = [c for k, c in enumerate(pcs) if k not in big and min(v.co.z for v in c) > h - HEM_FRAG]
    else:
        frag = [c for k, c in enumerate(pcs) if k not in big and min(v.co.z for v in c) < h + HEM_FRAG]
    bmesh.ops.delete(bm, geom=[v for c in frag for v in c], context="VERTS")
    bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], dist=1e-6, plane_co=(0, 0, h),
                           plane_no=(0, 0, 1), clear_inner=not top, clear_outer=top)
    bnd = [e for e in bm.edges if e.is_boundary]
    cap = bmesh.ops.holes_fill(bm, edges=bnd, sides=0)["faces"]
    cap = bmesh.ops.triangulate(bm, faces=cap)["faces"]
    capset, uv, flipped = set(cap), bm.loops.layers.uv.active, 0
    for f in cap:
        f.normal_update()
        if (f.normal.z < 0) if top else (f.normal.z > 0):
            bmesh.ops.reverse_faces(bm, faces=[f])
            flipped += 1
        for lp in f.loops:
            l2 = next((x for x in lp.vert.link_loops if x.face not in capset), None)
            if l2 is not None:
                f.material_index = l2.face.material_index
                if uv is not None:
                    lp[uv].uv = l2[uv].uv
    bad = sum(not e.is_manifold for e in bm.edges)
    bm.verts.layers.int.remove(lay)
    bm.to_mesh(me)
    bm.free()
    me.update()
    return {"z": round(h, 4), "auto": hint is True, "scan": scan, "pieces": [len(c) for c in pcs], "big": sorted(big),
            "frag_deleted": [len(c) for c in frag], "verts": [nv, len(me.vertices)], "faces": [nf, len(me.polygons)],
            "cut_edges": len(bnd), "cap_tris": len(cap), "cap_flipped": flipped, "nonmanifold_after": bad}


def slit_cut(gob, cx: float, top: float, gap: float) -> tuple:
    """Cut the shell along x = cx below z = top into a left panel (+x, LeftUpLeg) and a right panel (-x); above top the
    waist band stays one piece. A face's side is its centre's. Returns (side per vertex: +1 left, -1 right, 0 band or
    the cut's top point; report)."""
    import bmesh
    me = gob.data
    bm = bmesh.new()
    bm.from_mesh(me)
    lay = bm.faces.layers.int.new("side")
    for f in bm.faces:
        c = f.calc_center_median()
        f[lay] = 0 if c.z >= top else (1 if c.x > cx else -1)
    # a cut point: a welded position touched by faces of both panels (topological edges, or copies at a UV seam)
    key = lambda co: (round(co.x / 1e-5), round(co.y / 1e-5), round(co.z / 1e-5))   # noqa: E731
    sides: dict = {}
    for v in bm.verts:
        sides.setdefault(key(v.co), set()).update(f[lay] for f in v.link_faces)
    cut_pts = {k for k, s in sides.items() if 1 in s and -1 in s and 0 not in s}
    cut = [e for e in bm.edges if len(e.link_faces) == 2 and {f[lay] for f in e.link_faces} == {1, -1}]
    bmesh.ops.split_edges(bm, edges=cut)
    side = np.zeros(len(bm.verts), dtype=int)
    mixed = 0
    for v in bm.verts:
        s = {f[lay] for f in v.link_faces}
        side[v.index] = 1 if s == {1} else -1 if s == {-1} else 0
        mixed += int(1 in s and -1 in s and 0 not in s)
        if side[v.index] and key(v.co) in cut_pts:
            v.co.x += side[v.index] * gap / 2 * min(max((top - v.co.z) / SLIT_TAPER, 0.0), 1.0)
    bm.to_mesh(me)
    bm.free()
    me.update()
    return side, {"cx": round(cx, 4), "top": round(top, 4), "gap": gap, "cut_edges": len(cut), "cut_points": len(cut_pts),
                  "verts_mixed_after_split": mixed, "verts": {"left": int((side == 1).sum()), "right": int((side == -1).sum()),
                                                              "band": int((side == 0).sum())}}


# ---------------------------------------------------------------- garment bones (Design note 19:24 2026-11-24): method A
# The garment gets its OWN bones: hinge chains rooted on Hips, never the thighs (Overwatch's bone-driven pose, Kawaii
# SyncBone; garment/research). dress rule "bones" adds them, skins the shell to them (the band above the hinge to
# Hips/Spine only), and a per-frame solver turns each chain out of the legs; the solve is keyed into every clip and the
# exporter bakes it (export_force_sampling). Godot plays plain bone keys. Every later garment uses the same chains.
CLOTH_CHAINS = [["BL", 35.0, 0.0], ["BR", -35.0, 0.0], ["SL", 80.0, 0.0], ["SR", -80.0, 0.0]]
                              # chain, angle round the hips in degrees (0 = straight back, + = left, +x), swing direction
                              # (default: the chain's own angle). ALL chains swing straight back on ONE shared axis, so the
                              # neighbour coupling holds every column of every pair and no seam can part: swung along +-35 deg the
                              # back hems part sideways (m7_r1: area 0.22); side chains swinging sideways (+-80) roll out up to
                              # 70 deg in the kneel of death and tear their corners (m8_c3: area 0.277), and a back chain that
                              # follows that roll (the "mirror" DOF) tears the centre seam instead (m9_d1: area 0.318, worst
                              # stretch at x -0.02). On one axis all 17 lookout clips pass (garment-mesh-9 m9_d4: area <= 0.027,
                              # stretch <= 3.9, clearance A <= 0.0098); the side chains are there for the side hem's own lift
CLOTH_Z = [0.86, 0.73, 0.60]  # the hinge (lookout: the jacket hem, hemz 0.86-0.89) and the inner joints; the last bone ends at the hem
CLOTH_PICK = 12.0             # shell points within this angle of a chain place its joints (mid-shell: the hinge lies on the shell)
CLOTH_BLEND = 0.03            # below the hinge the chain share fades in over this height (near the hinge axis, so the fold barely stretches)
CLOTH_SMOOTH = 4              # weight smoothing iterations (the chain shares are smooth already; 20 would blur the hinge)
DRIVE_K = 0.5                 # a chain root turns with DRIVE_K x the larger thigh swing in its plane. The research probe used 0.8;
                              # 0.5 is what the coupled solve passes with (garment-mesh-8/9): the solver adds what the legs need
CLOTH_CLEAR = 0.01            # the solver's target, on the gates' own rays: the leg surface >= this before each garment vertex (A),
                              # the garment >= this beyond each covered leg vertex (B)
CLOTH_CLAMP = [70.0, 25.0, 25.0]  # upper clamp per level, degrees from the parent (no flip-up); the lower limit is 0 (never inside rest).
                              # A lower bone bends at most 25 deg against its parent: at 60 the back tails curled up while the side
                              # chains did not, and the hem corners between them tore (garment-mesh-7 m7_r4: area 0.18-0.27 in back/death/revive)
CLOTH_ORDER = "root"          # which bone of a failing vertex's chain takes the need: "root" = the hinge first, a lower bone only once
                              # the ones above it are at their clamp (the swing comes from the hips); "deep" = the deepest effective bone
CLOTH_NBR = 1.6               # neighbour coupling: the per-triangle edge ratio the garment area gate counts (> 1.6). At each level the
                              # angle gap between neighbouring chains is capped at (NBR - 1) x hem chord / lever below that joint: the worst
                              # case, the gap's hem offset along the hem edge (1 + offset / chord <= NBR). The perpendicular case
                              # (sqrt(NBR^2 - 1), caps 29-42 deg) measured area 0.106 in back at gap = cap (m8_c2). The lagging chain is raised, never the
                              # leader lowered, so clearance only improves. 0 = off
CLOTH_DOF2 = True             # a chain that swings sideways (a side chain) also gets a back swing at its root, on the back chains' axis:
                              # the lagging neighbour is raised in the LEADER's direction. Raised on its own sideways axis it parts from
                              # a back chain swung up (garment-mesh-8 m8_c1: back/death/revive hem corners x5.8, area 0.23-0.30)
CLOTH_RISK = 0.25             # only garment vertices this near a leg bone are ray-tested (thigh radius ~0.1 + REACH)
CLOTH_WIN = 2                 # frames: per track the upper envelope (max) then the mean over +-CLOTH_WIN, so never below a frame's own need
CLOTH_IT = 40                 # solver iterations per frame
CLOTH_EFF = 0.03              # m/rad: a bone pushes a vertex only if a radian moves it >= this along the vertex's ray (30 deg: 1.6 cm).
                              # Below it rotation cannot clear the vertex (within reach of the hinge, on the U's sides, the band):
                              # it leaves the push target and is reported (garment-mesh-7: such vertices drove the roots to the clamp)
CLOTH_EPS = 0.001             # a residual under this is met (ray noise); a bump must cut its bone's worst residual by this or the bone stops
# Coat polish (garment-mesh-11, design note after mesh-10), each a hint, default off:
#   cloth_drape true: per frame after the solve, the lower bones of a raised chain bend its segments back toward world gravity,
#     each at most its level's clamp below 0 (-25 deg) and never past the segment's rest tilt (the chain's summed angle >= 0);
#     a chain keeps that only while no gate ray gets worse than max(its target, before) (halved per round, else none).
#   cloth_raise_cap <deg>: the coupling raises a side chain (an end of the neighbour order: one neighbour) at most this far
#     above its own need (the angle its own vertices and the drive asked for); a chain is never lowered below that need.
#   cloth_rate <deg/frame>: per chain and column the smallest track >= the solution whose change per frame is <= this
#     (only raises, so the clearance holds; cyclic when the clip is a cycle, by LOOP_TOL / LOOP_STEP).
LOOP_TOL = 0.01               # m: the body's first and last frame this close = a cycle whose last frame repeats the first (period n - 1)
LOOP_STEP = 1.5               # the body's last-to-first distance <= this x its largest frame-to-frame step = a cycle of period n (the game
                              # loops every clip but death/cheer/defeated; back and walk: last-to-first 0.20 m, one normal frame step)
MASK_REACH = 0.03            # hint garment_mask: a torso vertex at or above the hinge is under the band when the line along its normal
MASK_IN = 0.01                # meets the shell from MASK_IN inside to MASK_REACH outside the body (the band rides Hips/Spine like the
                              # belly, so it covers it in every frame; a shell cut from a fitted body lies ON its surface: m10_a1 found
                              # 154 points with the ray started at the surface)


def cloth_key(hints: dict):
    """Angle round the hips -> the order of the chains. Hint cloth_open = the garment's opening in degrees (an apron: 0, open
    at the back): angles count from it, so the chains of a garment that crosses the front (+-180) stay neighbours and the
    shares between them stay continuous. Absent: the angle itself (the coat, open in front)."""
    o = hints.get("cloth_open")
    return (lambda a: a) if o is None else (lambda a: (np.asarray(a, float) - float(o)) % 360)


def mask_hidden(body, GV: np.ndarray, gob, hints: dict) -> tuple:
    """Hint garment_mask (Design note 19:24 step 4, the cosmetics standard): the body faces fully hidden under the band.
    A body vertex is hidden when its Hips/Spine share >= 0.5, it lies at or above the hinge (cloth_z[0]), and the ray along
    its normal meets the shell from MASK_IN inside to MASK_REACH outside; a face goes when all its vertices and all their welded neighbours are
    hidden (one ring of margin at the band's edge). Returns (polygon mask, loop-triangle mask) of the body."""
    mk = hints["garment_mask"] if isinstance(hints["garment_mask"], dict) else {}
    reach, z0, d_in = float(mk.get("reach", MASK_REACH)), float(mk.get("z_min", hints.get("cloth_z", CLOTH_Z)[0])), float(mk.get("in", MASK_IN))
    me = body.data
    V = evaluated(body)
    T, _, _ = tris_of(me)
    wid = weld(V)
    nu = int(wid.max()) + 1
    Tw = wid[T]
    fn = np.cross(V[T[:, 1]] - V[T[:, 0]], V[T[:, 2]] - V[T[:, 0]])
    N = np.zeros((nu, 3))
    for j in range(3):
        np.add.at(N, Tw[:, j], fn)
    N /= np.maximum(np.linalg.norm(N, axis=1, keepdims=True), 1e-12)
    names, W = weights(body)
    tor = W[:, [i for i, n in enumerate(names) if n in (P + "Hips", P + "Spine", P + "Spine1", P + "Spine2")]].sum(1)
    Pu = np.zeros((nu, 3)); Pu[wid] = V
    ok = np.zeros(nu, bool); ok[wid] = (tor >= 0.5) & (V[:, 2] >= z0)
    ST, _, _ = tris_of(gob.data)
    sb = BVHTree.FromPolygons([Vector(p) for p in GV], ST.tolist())
    hid = np.array([bool(ok[u]) and sb.ray_cast(Vector(Pu[u] - N[u] * d_in), Vector(N[u]), reach + d_in)[0] is not None for u in range(nu)])
    bad = np.zeros(nu, bool)
    for a_, b_ in ((0, 1), (1, 2), (2, 0)):
        np.logical_or.at(bad, Tw[:, a_], ~hid[Tw[:, b_]])
        np.logical_or.at(bad, Tw[:, b_], ~hid[Tw[:, a_]])
    hid2 = hid & ~bad
    pm = np.array([all(hid2[wid[v]] for v in p.vertices) for p in me.polygons])
    pi = np.empty(len(me.loop_triangles), dtype=np.int64)
    me.loop_triangles.foreach_get("polygon_index", pi)
    return pm, pm[pi], {"reach": reach, "in": d_in, "z_min": z0, "hidden_points": int(hid.sum()), "after_margin": int(hid2.sum()),
                        "faces_masked": int(pm.sum()), "faces": len(pm)}


def cloth_rig(arm, gob, U: np.ndarray, B: dict, hints: dict) -> dict:
    """Add the chains to the armature (parent Hips; joints on the shell at the chain's angle) and an empty vertex group
    per chain bone on the shell. U = the shell's welded points (world)."""
    hx, hy = float(B[P + "Hips"][0][0]), float(B[P + "Hips"][0][1])
    phi = np.degrees(np.arctan2(U[:, 0] - hx, U[:, 1] - hy))
    zs = [float(z) for z in hints.get("cloth_z", CLOTH_Z)]
    Mi = np.linalg.inv(np.array(arm.matrix_world))
    chains = []
    for name, ph, *sw in hints.get("cloth_chains", CLOTH_CHAINS):
        Q = U[np.abs((phi - ph + 180) % 360 - 180) < CLOTH_PICK]
        J = []
        for z in zs + [min(float(Q[:, 2].min()), zs[-1] - 0.05)]:
            q = Q[np.abs(Q[:, 2] - z) < 0.02]
            q = q if len(q) else Q[np.argsort(np.abs(Q[:, 2] - z))[:5]]
            J.append([float(q[:, 0].mean()), float(q[:, 1].mean()), z])
        sw = float(sw[0]) if sw else float(ph)
        o = np.array([math.sin(math.radians(sw)), math.cos(math.radians(sw)), 0.0])   # the swing direction, horizontal
        chains.append({"name": name, "phi": float(ph), "swing": sw, "joints": np.array(J), "out": o, "axis": np.cross(o, [0.0, 0.0, 1.0]),
                       "bones": [f"Cloth_{name}_{j + 1}" for j in range(len(zs))]})
    bpy.ops.object.select_all(action="DESELECT")
    bpy.context.view_layer.objects.active = arm
    arm.select_set(True)
    bpy.ops.object.mode_set(mode="EDIT")
    eb = arm.data.edit_bones
    for c in chains:
        par = eb[P + "Hips"]
        for j, b in enumerate(c["bones"]):
            e = eb.new(b)
            e.head = Vector(Mi[:3, :3] @ c["joints"][j] + Mi[:3, 3])
            e.tail = Vector(Mi[:3, :3] @ c["joints"][j + 1] + Mi[:3, 3])
            e.parent, e.use_connect, e.use_deform = par, j > 0, True
            par = e
    bpy.ops.object.mode_set(mode="OBJECT")
    for c in chains:
        for b in c["bones"]:
            gob.vertex_groups.new(name=b)
    return {"chains": chains, "z0": zs[0], "phi": phi}


def cloth_weights(U: np.ndarray, gb: dict, col: dict, Wu: np.ndarray, hints: dict) -> tuple:
    """The chain shares: linear in angle between neighbouring chains (all on the outer chain beyond it), along a chain
    linear between the bones' midpoints; faded in over CLOTH_BLEND below the hinge. The band keeps the body's weights
    with the thigh share moved to Hips (the band rides Hips/Spine only)."""
    key = cloth_key(hints)
    ch = sorted(gb["chains"], key=lambda c: key(c["phi"]))
    ps = np.array([key(c["phi"]) for c in ch])
    S = np.zeros_like(Wu)
    for i, c in enumerate(ch):
        wp = np.interp(key(gb["phi"]), ps, np.eye(len(ch))[i]) if len(ch) > 1 else np.ones(len(U))
        mids = (c["joints"][:-1, 2] + c["joints"][1:, 2]) / 2
        for j, b in enumerate(c["bones"]):
            S[:, col[b]] += wp * np.interp(-U[:, 2], -mids, np.eye(len(mids))[j])
    t = np.clip((gb["z0"] - U[:, 2]) / float(hints.get("cloth_blend", CLOTH_BLEND)), 0, 1)
    for s in ("Left", "Right"):
        Wu[:, col[P + "Hips"]] += Wu[:, col[P + s + "UpLeg"]]
        Wu[:, col[P + s + "UpLeg"]] = 0
    return S, t * t * (3 - 2 * t), Wu


def _rot(a: np.ndarray, th: float) -> np.ndarray:
    K = np.array([[0, -a[2], a[1]], [a[2], 0, -a[0]], [-a[1], a[0], 0]])
    return np.eye(3) + math.sin(th) * K + (1 - math.cos(th)) * K @ K


def cloth_solve(arm, body, BT: np.ndarray, gob, X0: np.ndarray, W: np.ndarray, names: list, gb: dict, hints: dict) -> dict:
    """Per clip and frame: the chain angles (theta[chain, level], radians, from the parent) that clear the legs on the
    gates' own rays. Start: the roots at DRIVE_K x the larger thigh swing in the chain's plane, the rest at 0. A vertex
    fails when its signed residual (A: leg surface minus garment along the ray from the leg bone; B: leg vertex minus
    garment) exceeds its target: -clear, or its own REST residual when it sits closer than that at rest. Each failing
    vertex steps the deepest bone of its own chain (at or above its own level) that moves it >= CLOTH_EFF m/rad along its
    ray, by residual/eff (the smallest extra, from the numeric Jacobian); with no such bone it leaves the push target and
    is reported. A bump that does not cut its bone's worst residual by CLOTH_EPS is undone and the bone stops. Angles in
    [0, clamp]. Smoothed per track (upper envelope + mean), re-solved upward from the smooth values, then keyed."""
    Mw = np.array(arm.matrix_world)
    col = {n: i for i, n in enumerate(names)}
    ch, nl = gb["chains"], len(gb["chains"][0]["bones"])
    clamp = np.radians(np.array(hints.get("cloth_clamp", CLOTH_CLAMP), float)[:nl])
    clear, k, risk = float(hints.get("cloth_clear", CLOTH_CLEAR)), float(hints.get("drive_k", DRIVE_K)), CLOTH_RISK
    cb = [[col[b] for b in c["bones"]] for c in ch]
    cw = np.stack([W[:, cb[i]] for i in range(len(ch))], 1).reshape(len(W), -1)
    has = np.nonzero(cw.sum(1) > 1e-6)[0]
    own = cw.argmax(1)
    cloth = {b for c in ch for b in c["bones"]}
    hip = col[P + "Hips"]
    used = sorted(set(np.nonzero(W.sum(0) > 0)[0].tolist()) - {col[b] for b in cloth} | {hip})
    X0h = np.c_[X0, np.ones(len(X0))]
    w3 = lambda p: Mw[:3, :3] @ np.array(p) + Mw[:3, 3]   # noqa: E731
    heads = np.array([[w3(arm.data.bones[b].head_local) for b in c["bones"]] for c in ch])     # (nch, nl, 3)
    axes = [Mw[:3, :3] @ c["axis"] / np.linalg.norm(Mw[:3, :3] @ c["axis"]) for c in ch]
    outs = [Mw[:3, :3] @ c["out"] for c in ch]
    rest_inv = {i: np.linalg.inv(Mw @ np.array(arm.data.bones[names[i]].matrix_local)) for i in used}
    GT, _, _ = tris_of(gob.data)
    GTl, BTl = GT.tolist(), BT.tolist()
    lever0 = np.array([np.linalg.norm(X0[i] - heads[own[i] // nl, own[i] % nl]) for i in range(len(X0))])
    B0 = bones(arm, False)
    up = np.array([0.0, 0.0, 1.0])
    Rh0 = (Mw @ np.array(arm.data.bones[P + "Hips"].matrix_local))[:3, :3]
    d0 = {s: B0[P + s + "UpLeg"][1] - B0[P + s + "UpLeg"][0] for s in ("Left", "Right")}
    swing0 = [{s: math.atan2(d0[s] @ o, -(d0[s] @ up)) for s in d0} for o in outs]
    root_first = hints.get("cloth_order", CLOTH_ORDER) == "root"
    nbr = float(hints.get("cloth_nbr", CLOTH_NBR))
    key = cloth_key(hints)
    po = sorted(range(len(ch)), key=lambda c_: key(ch[c_]["phi"]))   # neighbours in angle round the hips, counted from the opening
    pairs = []
    # columns of theta per chain: 0 = the root's back swing (dof2) or its own swing, 1 = the root's own sideways swing
    # (dof2 side chains only; else dead), 1 + j = bone j >= 1 on the chain's own axis
    dof2 = bool(hints.get("cloth_dof2", CLOTH_DOF2))
    side = [dof2 and abs(c["swing"]) > 1e-6 for c in ch]
    xb = Mw[:3, :3] @ np.array([1.0, 0.0, 0.0]); xb /= np.linalg.norm(xb)   # the back chains' axis (swing 0: cross(+y, +z))
    ax0 = [xb if dof2 else axes[c_] for c_ in range(len(ch))]
    nc = nl + 1
    clampC = np.array([[clamp[0], clamp[0] if side[c_] else 0.0, *clamp[1:]] for c_ in range(len(ch))])
    alive = clampC > 0
    dcol = [1 if side[c_] else 0 for c_ in range(len(ch))]   # the drive (own swing plane) acts on this column
    lvl = [0, 0] + list(range(1, nl))                           # column -> bone level
    for a, b in zip(po, po[1:]) if nbr > 1 else []:
        chord = float(np.linalg.norm(ch[a]["joints"][-1] - ch[b]["joints"][-1]))
        lev = [(ch[a]["joints"][j, 2] - ch[a]["joints"][-1, 2] + ch[b]["joints"][j, 2] - ch[b]["joints"][-1, 2]) / 2 for j in range(nl)]
        cp = np.array([(nbr - 1) * chord / max(float(lev[lvl[q]]), 1e-3) for q in range(nc)])
        same = abs(ch[a]["swing"] - ch[b]["swing"]) < 1e-6   # a column couples only where both chains turn on one axis
        pairs.append((a, b, cp, np.array([q == 0 and dof2 or same for q in range(nc)]) & alive[a] & alive[b]))
    caps = {f"{ch[a]['name']}-{ch[b]['name']}": [round(math.degrees(x), 1) if mm else None for x, mm in zip(cp, m)] for a, b, cp, m in pairs}
    print("CLOTHCAP", json.dumps({"nbr": nbr, "order": "root" if root_first else "deep", "dof2": dof2, "cap_deg": caps}), flush=True)

    rcap = hints.get("cloth_raise_cap")
    ends = {po[0], po[-1]} if rcap is not None else set()   # the side chains: one neighbour each

    def couple(th, oneed=None):
        """Raise each lagging chain to within the cap of its neighbour, per column (never lower the leader). Hint
        cloth_raise_cap: a side chain is raised at most to its own need (oneed) + the cap."""
        if oneed is None or not ends:
            for _ in range(len(pairs)):
                for a, b, cp, m in pairs:
                    th[a] = np.where(m, np.maximum(th[a], th[b] - cp), th[a])
                    th[b] = np.where(m, np.maximum(th[b], th[a] - cp), th[b])
            return th
        ceil = np.full(th.shape, np.inf)
        for c_ in ends:
            ceil[c_] = oneed[c_] + math.radians(float(rcap))
        for _ in range(len(pairs)):
            for a, b, cp, m in pairs:
                th[a] = np.where(m, np.maximum(th[a], np.minimum(th[b] - cp, ceil[a])), th[a])
                th[b] = np.where(m, np.maximum(th[b], np.minimum(th[a] - cp, ceil[b])), th[b])
        return th

    def hinge(p, a, th):
        H = np.eye(4); R = _rot(a, th); H[:3, :3] = R; H[:3, 3] = p - R @ p
        return H

    def skin(Sb, th):
        cols, mats = list(used), [Sb[i] for i in used]
        for c_ in range(len(ch)):
            S = Sb[hip] @ hinge(heads[c_, 0], ax0[c_], th[c_, 0]) @ hinge(heads[c_, 0], axes[c_], th[c_, 1])
            cols.append(cb[c_][0]); mats.append(S)
            for j in range(1, nl):
                S = S @ hinge(heads[c_, j], axes[c_], th[c_, j + 1])
                cols.append(cb[c_][j]); mats.append(S)
        return np.einsum("vb,bij,vj->vi", W[:, cols], np.stack(mats), X0h)[:, :3]

    def near(X, segs):
        cs = np.stack([seg_closest(X, a, b) for a, b in segs])
        d = np.linalg.norm(cs - X[None], axis=2)
        return cs[d.argmin(0), np.arange(len(X))], d.min(0)

    # covered leg vertices at rest (gate B's set, same rule)
    bn, bW = weights(body)
    legw = bW[:, [bn.index(n) for n in LEG_BONES if n in bn]].sum(1)
    BV0 = evaluated(body)
    segs0 = [B0[n] for n in LEG_BONES]
    li = np.nonzero(legw >= 0.5)[0]
    c0, _ = near(BV0[li], segs0)
    g0 = BVHTree.FromPolygons([Vector(p) for p in X0], GTl)
    covered = []
    for i, c in zip(li, c0):
        d = BV0[i] - c; L = np.linalg.norm(d)
        if L > 1e-6 and g0.ray_cast(Vector(BV0[i] + d / L * 1e-4), Vector(d / L), COVER_REACH)[0] is not None:
            covered.append(i)
    covered = np.array(covered, dtype=np.int64)
    # the targets: -clear, or the vertex's own REST residual when it sits closer than clear at rest (a tight shell)
    bvh0 = BVHTree.FromPolygons([Vector(p) for p in BV0], BTl)
    tA = np.full(len(X0), -clear)
    cz0, dz0 = near(X0[has], segs0)
    for i, c, dz in zip(has, cz0, dz0):
        d = X0[i] - c; L = float(np.linalg.norm(d))
        h = bvh0.ray_cast(Vector(c), Vector(d / L), L + REACH) if dz < risk and L > 1e-6 else (None,)
        if h[0] is not None:
            tA[i] = max(-clear, h[3] - L)
    tB = np.full(len(covered), -clear)
    cB0, _ = near(BV0[covered], segs0)
    for k_, (p, c) in enumerate(zip(BV0[covered], cB0)):
        d = p - c; L = float(np.linalg.norm(d))
        h = g0.ray_cast(Vector(c), Vector(d / L), L + clear) if L > 1e-6 else (None,)
        if h[0] is not None:
            tB[k_] = max(-clear, L - h[3])

    def frame_data():
        pbs = arm.pose.bones
        Sb = {i: Mw @ np.array(pbs[names[i]].matrix) @ rest_inv[i] for i in used}
        Bx = bones(arm, True)
        Rd = Rh0 @ (Mw @ np.array(pbs[P + "Hips"].matrix))[:3, :3].T      # posed world -> the hips' rest frame
        drive = np.zeros(len(ch))
        for c_, o in enumerate(outs):
            for s in ("Left", "Right"):
                d = Rd @ (Bx[P + s + "UpLeg"][1] - Bx[P + s + "UpLeg"][0])
                drive[c_] = max(drive[c_], k * (math.atan2(d @ o, -(d @ up)) - swing0[c_][s]))
        return Sb, evaluated(body).astype(np.float32), [Bx[n] for n in LEG_BONES], drive

    def resid(X, bvh, segs, P_, cP):
        """Signed residuals on the gates' rays: vertex -> (s, ray dir); covered leg vertex -> (s, ray dir, garment vertex)."""
        rA, rB = {}, {}
        cz, dz = near(X[has], segs)
        for i, c in zip(has[dz < risk], cz[dz < risk]):
            d = X[i] - c; L = float(np.linalg.norm(d))
            h = bvh.ray_cast(Vector(c), Vector(d / L), L + REACH) if L > 1e-6 else (None,)
            if h[0] is not None:
                rA[i] = (h[3] - L, d / L)
        gbvh = BVHTree.FromPolygons([Vector(p) for p in X], GTl)
        for k_, (p, c) in enumerate(zip(P_, cP)):
            d = p - c; L = float(np.linalg.norm(d))
            h = gbvh.ray_cast(Vector(c), Vector(d / L), L + clear) if L > 1e-6 else (None,)
            if h[0] is not None:
                t_ = GT[h[2]]
                rB[k_] = (L - h[3], d / L, int(t_[np.argmax(cw[t_].sum(1))]))
        return rA, rB

    def solve(fd, th, oneed=None):
        """-> (theta, report, own need). The own need: the angle each bone's own vertices (and the drive) asked for, for
        the hint cloth_raise_cap; it starts from the given oneed (the second pass: the first pass's, smoothed)."""
        Sb, BV, segs, drive = fd
        bvh = BVHTree.FromPolygons([Vector(p) for p in BV.astype(float)], BTl)
        th = th.copy()
        oneed = np.zeros_like(th) if oneed is None else oneed.copy()
        for c_ in range(len(ch)):
            th[c_, dcol[c_]] = max(th[c_, dcol[c_]], drive[c_])
            oneed[c_, dcol[c_]] = max(oneed[c_, dcol[c_]], min(drive[c_], clampC[c_, dcol[c_]]))
        cpl = (lambda t: couple(t, oneed)) if ends else couple   # noqa: E731
        th = cpl(np.clip(th, 0, clampC))
        P_ = BV[covered].astype(float)
        cP, _ = near(P_, segs)
        frozen, last, prev, push = np.zeros(th.shape, bool), {}, th.copy(), {}
        for it in range(CLOTH_IT + 1):
            X = skin(Sb, th)
            rA, rB = resid(X, bvh, segs, P_, cP)
            over =lambda kind, key: (rA[key][0] - tA[key] if key in rA else -9.0) if kind == "A" else \
                (rB[key][0] - tB[key] if key in rB else -9.0)   # noqa: E731
            undo = [b for b, (keys, worst) in last.items() if max(over(*q) for q in keys) > worst - CLOTH_EPS]
            for c_, j in undo:   # that bump did not help its own vertices: back, and the bone stops
                th[c_, j], frozen[c_, j] = prev[c_, j], True
            th = cpl(th) if undo else th
            last = {}
            if undo and it < CLOTH_IT:
                continue
            fail = [("A", i, v[1], i) for i, v in rA.items() if v[0] - tA[i] > CLOTH_EPS] + \
                   [("B", k_, v[1], v[2]) for k_, v in rB.items() if v[0] - tB[k_] > CLOTH_EPS]
            st = {"sA": max([v[0] for v in rA.values()], default=-9.0), "sB": max([v[0] for v in rB.values()], default=-9.0),
                  "unmet": 0.0, "out": [], "frozen": int(frozen.sum()), "push": push}
            if not fail:
                break
            J = []
            for c_ in range(len(ch)):
                for j in range(nc):
                    t2 = th.copy(); t2[c_, j] += 0.01
                    J.append((skin(Sb, t2) - X) / 0.01 if alive[c_, j] else np.zeros_like(X))
            J = np.stack(J).reshape(len(ch), nc, len(X), 3)
            need = np.zeros_like(th)
            for kind, key, n, i in fail:
                c_, jo = divmod(int(own[i]), nl)
                e = J[c_, :, i] @ n
                cand = [j for j in (range(jo + 2) if root_first else range(jo + 1, -1, -1)) if alive[c_, j] and e[j] >= CLOTH_EFF and not frozen[c_, j]]
                j = next((j for j in cand if not root_first or th[c_, j] < clampC[c_, j] - 1e-6), cand[0] if cand else None)
                r = over(kind, key)
                if j is None:   # out of rotation's reach: reported, not pushed
                    st["out"].append((r, kind, int(i), float(e.max()), (rA[key] if kind == "A" else rB[key])[0]))
                    continue
                st["unmet"] = max(st["unmet"], r)
                need[c_, j] = max(need[c_, j], r / float(e[j]) + math.radians(0.5))
                if r / float(e[j]) > push.get((c_, j), (0.0,))[0]:   # debug (cloth_trace): the vertex that asks most of a column
                    push[(c_, j)] = (r / float(e[j]), kind, int(i), float(e[j]))
                keys, worst = last.get((c_, j), ([], -9.0))
                last[(c_, j)] = (keys + [(kind, key)], max(worst, r))
            oneed = np.maximum(oneed, np.where(need > 0, np.minimum(th + need, clampC), oneed))
            nth = cpl(np.minimum(th + need, clampC))
            last = {b: v for b, v in last.items() if nth[b] > th[b] + 1e-9}
            if not last or it == CLOTH_IT:
                break
            prev, th = th.copy(), nth
        return th, st, oneed

    def drape(fd, th, oneed):
        """Hint cloth_drape (see the constants): per chain, the lower bones turn each segment toward world gravity, at most
        clamp[level] below 0 and never past its rest tilt; kept only while no gate ray gets worse than max(target, before)."""
        Sb, BV, segs, _ = fd
        D, gd = np.zeros_like(th), np.array([0.0, 0.0, -1.0])
        for c_ in range(len(ch)):
            t, J = th[c_].copy(), ch[c_]["joints"]
            R = Sb[hip][:3, :3] @ _rot(ax0[c_], t[0]) @ _rot(axes[c_], t[1])
            cum = t[0]
            for j in range(1, nl):
                a = R @ axes[c_]; a = a / np.linalg.norm(a)
                v = R @ _rot(axes[c_], t[j + 1]) @ (J[j + 1] - J[j])
                vp, gp = v - (v @ a) * a, gd - (gd @ a) * a
                dl = math.atan2(float(a @ np.cross(vp, gp)), float(vp @ gp))
                t[j + 1] = min(t[j + 1], max(t[j + 1] + dl, -clamp[j], -cum))
                cum += t[j + 1]
                R = R @ _rot(axes[c_], t[j + 1])
            D[c_] = t - th[c_]
        if not D.any():
            return th, 0
        bvh = BVHTree.FromPolygons([Vector(p) for p in BV.astype(float)], BTl)
        P_ = BV[covered].astype(float)
        cP, _ = near(P_, segs)

        def overs(t):
            rA, rB = resid(skin(Sb, t), bvh, segs, P_, cP)
            return {("A", i): (v[0] - tA[i], i) for i, v in rA.items()} | {("B", k_): (v[0] - tB[k_], v[2]) for k_, v in rB.items()}
        o0, f = overs(th), np.ones(len(ch))
        for r_ in range(8):
            t = couple(th + f[:, None] * D, oneed) if ends else couple(th + f[:, None] * D)
            bad = {int(own[i]) // nl for key, (v, i) in overs(t).items() if v > max(o0.get(key, (-9.0,))[0], 0.0) + CLOTH_EPS}
            if not bad:
                return t, r_ + 1
            for c_ in bad:
                f[c_] = f[c_] / 2 if f[c_] > 0.2 else 0.0
            if not f.any():
                break
        return th, -1

    def rate(T, fds):
        """Hint cloth_rate: per chain and column the smallest track >= T that changes <= rate per frame (cyclic for a loop)."""
        r, n = math.radians(float(hints["cloth_rate"])), len(T)
        ld = float(np.abs(fds[0][1] - fds[-1][1]).max())
        sm_ = max((float(np.abs(a[1] - b[1]).max()) for a, b in zip(fds, fds[1:])), default=0.0)
        per = n - 1 if ld < LOOP_TOL else n if ld <= LOOP_STEP * sm_ else 0
        i = np.arange(n)
        d = np.abs(i[:, None] - i[None]).astype(float)
        if per and n > 2:
            d = np.minimum(d, per - d)
        return (T[None] - r * d[:, :, None, None]).max(1), {"wrap_m": round(ld, 4), "step_max_m": round(sm_, 4), "period": per}

    ad = arm.animation_data_create()
    arm.data.pose_position = "POSE"
    sol, rep = {}, {}
    for act in sorted(bpy.data.actions, key=lambda x: x.name):
        ad.action = act
        lo, hi = act.frame_range
        frames = list(range(int(lo), int(hi) + 1))
        fds, T1, P1, O1 = [], [], [], []
        for f in frames:
            bpy.context.scene.frame_set(f)
            fds.append(frame_data())
            T1.append((r1 := solve(fds[-1], np.zeros((len(ch), nc))))[0]); P1.append(r1[1].get("push", {})); O1.append(r1[2])
        T1 = np.array(T1)
        n, w = len(frames), int(hints.get("cloth_win", CLOTH_WIN))
        sm_ = lambda T: (lambda e: np.array([e[max(0, i - w):i + w + 1].mean(0) for i in range(n)]))(  # noqa: E731
            np.array([T[max(0, i - w):i + w + 1].max(0) for i in range(n)]))
        sm = sm_(T1)
        out = [solve(fd, t, o) for fd, t, o in zip(fds, sm, sm_(np.array(O1)))] if ends else [solve(fd, t) for fd, t in zip(fds, sm)]
        T2 = np.array([o[0] for o in out])
        polish = {}
        if hints.get("cloth_drape"):
            dr = [drape(fd, t, o[2]) for fd, t, o in zip(fds, T2, out)]
            T2 = np.array([x[0] for x in dr])
            polish["drape_rounds"] = {str(k): sum(x[1] == k for x in dr) for k in sorted({x[1] for x in dr})}
            polish["lower_min_deg"] = round(float(np.degrees(T2[:, :, 2:].min())), 1)
        if hints.get("cloth_rate") is not None:
            T2, polish["loop"] = rate(T2, fds)
        for c_, c in enumerate(ch):
            for j, b in enumerate(c["bones"]):
                pb = arm.pose.bones[b]
                pb.rotation_mode = "QUATERNION"
                loc = lambda w: (lambda v: v / np.linalg.norm(v))(np.array(arm.data.bones[b].matrix_local)[:3, :3].T @ np.linalg.inv(Mw[:3, :3]) @ w)  # noqa: E731
                al, a0 = loc(axes[c_]), loc(ax0[c_])
                for f, t in zip(frames, T2[:, c_]):
                    q = Quaternion(Vector(al), float(t[j + 1] if j else t[1]))
                    pb.rotation_quaternion = Quaternion(Vector(a0), float(t[0])) @ q if j == 0 else q
                    pb.keyframe_insert("rotation_quaternion", frame=f, group=b)
        sol[act.name] = (frames, T2)
        if act.name in hints.get("cloth_trace", []):   # debug: per-frame angles (degrees, chain x column)
            for f, t, o in zip(frames, T2, P1):
                pu = [[ch[c_]["name"], j, round(math.degrees(v[0])), v[1], X0[v[2]].round(3).tolist(), round(float(lever0[v[2]]), 3), round(v[3], 3)]
                      for (c_, j), v in sorted(o.items())]
                print("CLOTHTRACE", act.name, f, json.dumps(np.degrees(t).round(0).astype(int).tolist()), json.dumps(pu), flush=True)
        rep[act.name] = {"frames": n, "drive_max_deg": round(math.degrees(max(fd[3].max() for fd in fds)), 1),
                         "theta_max_deg": np.degrees(T2.max(0)).round(1).tolist(),
                         "at_clamp_frames": int(((T2 >= clampC[None] - 1e-6) & alive[None]).any((1, 2)).sum())}
        sts = [o[1] for o in out]
        root = np.stack([T2[:, c_, dcol[c_]] for c_ in range(len(ch))], 1)
        extra = np.degrees(root - np.array([fd[3] for fd in fds]))
        wo = max(((o, f) for st, f in zip(sts, frames) for o in st["out"]), default=None, key=lambda x: x[0][0])
        rep[act.name] |= {
            "clamp_share": round(rep[act.name]["at_clamp_frames"] / n, 3),
            "root_clamp_share": round(float((T2[:, :, :2] >= clampC[None, :, :2] - 1e-6).any((1, 2)).mean()), 3),
            "root_extra_deg": {"max": round(float(extra.max()), 1), "mean": round(float(extra.mean()), 1)},
            "signed_A_max": round(max(st["sA"] for st in sts), 4), "signed_B_max": round(max(st["sB"] for st in sts), 4),
            "unmet_max": round(max(st["unmet"] for st in sts), 4), "frozen_max": max(st["frozen"] for st in sts),
            "out_max": max(len(st["out"]) for st in sts),
            "out_worst": None if wo is None else {
                "frame": wo[1], "kind": wo[0][1], "over_target": round(wo[0][0], 4), "signed": round(wo[0][4], 4),
                "eff": round(wo[0][3], 4), "rest_xyz": X0[wo[0][2]].round(3).tolist(),
                "own": ch[int(own[wo[0][2]]) // nl]["bones"][int(own[wo[0][2]]) % nl], "lever": round(float(lever0[wo[0][2]]), 3)}}
        if polish:
            rep[act.name]["polish"] = polish
        print("CLOTH", act.name, json.dumps(rep[act.name]), flush=True)
    for c in ch:
        for b in c["bones"]:
            arm.pose.bones[b].rotation_quaternion = (1, 0, 0, 0)
    rest_pose(arm)
    return {"clips": rep, "covered_leg_verts": int(len(covered)), "skin": skin, "frame_data": frame_data, "sol": sol,
            "nbr_cap_deg": caps, "order": "root" if root_first else "deep",
            "chains": {c["name"]: {"phi": c["phi"], "swing": c["swing"], "joints": np.round(c["joints"], 3).tolist()} for c in ch}}


def cloth_check(arm, body, ng: int, cs: dict) -> dict:
    """The subject ran: Blender's own skinning of the joined garment at keyed frames equals the solver's (worst |diff|)."""
    ad = arm.animation_data_create()
    arm.data.pose_position = "POSE"
    worst = 0.0
    for name in ("walk", "revive", "drive", "jump"):
        if name not in cs["sol"]:
            continue
        ad.action = bpy.data.actions[name]
        frames, T = cs["sol"][name]
        for fi in (0, len(frames) // 2, len(frames) - 1):
            bpy.context.scene.frame_set(frames[fi])
            Sb = cs["frame_data"]()[0]
            worst = max(worst, float(np.abs(evaluated(body)[-ng:] - cs["skin"](Sb, T[fi])).max()))
    rest_pose(arm)
    return {"lbs_vs_blender_max_m": round(worst, 6)}


def export(path: str) -> None:
    for act in bpy.data.actions:
        act.use_fake_user = True
    # the exporter samples the EVALUATED pose: an armature left in REST (rest_pose() for the fit) exports every clip as
    # 2 constant keys, and every clip gate then measures a still body (known-bad 2 passed with all zeros that way)
    for o in bpy.context.scene.objects:
        if o.type == "ARMATURE":
            o.data.pose_position = "POSE"
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", export_animations=True,
                              export_animation_mode="ACTIONS", export_force_sampling=True, export_skins=True,
                              export_image_format="JPEG", export_jpeg_quality=90)


def dress() -> None:
    """The shell over a rigged body: (1) pushed out to CLEAR_MIN outside the body at rest (the push smoothed over the
    shell), (2) weighted: the body's weights by nearest surface, then below the hip line blended toward the garment
    rule (hint garment_rule): "legs" = LeftUpLeg/RightUpLeg by x across the thighs (the centre on both thighs, half
    each), "hips" = the old skirt rule's centre (Hips at the centre), "rigid_hips" = all on Hips (the known-bad case);
    (3) joined into the body mesh as its own material, every clip kept."""
    body_glb, shell_glb, hints, out, rep_p = A[1], A[2], json.loads(Path(A[3]).read_text()) if Path(A[3]).exists() else {}, A[4], Path(A[5])
    bpy.ops.wm.read_factory_settings(use_empty=True)
    arm, body = load(body_glb)
    rest_pose(arm)
    BV = evaluated(body)
    BT, _, _ = tris_of(body.data)
    B = bones(arm, False)
    before = set(bpy.context.scene.objects)
    bpy.ops.import_scene.gltf(filepath=shell_glb)
    gob = next(o for o in bpy.context.scene.objects if o not in before and o.type == "MESH")
    gob.parent = None
    bpy.ops.object.select_all(action="DESELECT")
    bpy.context.view_layer.objects.active = gob
    gob.select_set(True)
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    rep = {"hints": hints}
    rule = hints.get("garment_rule", "legs")
    if hints.get("hem_clean"):   # Design note 20:25 step 2: one straight hem (see HEM_STEP)
        rep["hem"] = hem_clean(gob, hints["hem_clean"])
    if hints.get("top_clean"):   # Design note 21:27: one straight top edge under the jacket hem (see TOP_STEP)
        rep["top"] = hem_clean(gob, hints["top_clean"], top=True, floor=float(hints.get("cloth_z", CLOTH_Z)[0]))
    lx = float(B[P + "LeftUpLeg"][0][0] + B[P + "LeftUpLeg"][1][0]) / 2
    rx = float(B[P + "RightUpLeg"][0][0] + B[P + "RightUpLeg"][1][0]) / 2
    if rule == "slit":   # Design note 18:36, option (b): two panels, each on its own thigh, one waist band
        top = float(hints.get("slit_top", (B[P + "LeftUpLeg"][0][2] + B[P + "RightUpLeg"][0][2]) / 2))
        pside, rep["slit"] = slit_cut(gob, (lx + rx) / 2, top, float(hints.get("slit_gap", SLIT_GAP)))
    GV = evaluated(gob)
    hid_t = None
    if "garment_mask" in hints:   # the body faces fully hidden under the band (mask_hidden); deleted after the push
        hid_p, hid_t, rep["mask"] = mask_hidden(body, GV, gob, hints)
    # (1) push out
    bvh = BVHTree.FromPolygons([Vector(p) for p in BV], BT.tolist())
    c_min = float(hints.get("clear_min", CLEAR_MIN))
    push = np.zeros_like(GV)
    for i, p in enumerate(GV):
        loc, nrm, ti, dist = bvh.find_nearest(Vector(p))
        if loc is None or (hid_t is not None and hid_t[ti]):   # over a masked face the shell stays where it is (tight)
            continue
        d = np.array(p) - np.array(loc)
        s = float(np.dot(d, np.array(nrm)))
        signed = dist if s >= 0 else -dist
        if signed < c_min:
            push[i] = np.array(nrm) * (c_min - signed)
    gw = weld(GV)
    gme = gob.data
    E = np.array([e.vertices[:] for e in gme.edges])
    Ew = np.unique(np.sort(gw[E], axis=1), axis=0)
    Ew = Ew[Ew[:, 0] != Ew[:, 1]]
    nu = int(gw.max()) + 1
    cnt = np.bincount(gw, minlength=nu).astype(float)[:, None]
    def to_u(X):
        U = np.zeros((nu, X.shape[1])); np.add.at(U, gw, X); return U / cnt
    def lap(U, it, keep_max=False):
        for _ in range(it):
            acc, k = np.zeros_like(U), np.zeros(len(U))
            for a_, b_ in ((Ew[:, 0], Ew[:, 1]), (Ew[:, 1], Ew[:, 0])):
                np.add.at(acc, a_, U[b_]); np.add.at(k, a_, 1)
            m = k > 0
            new = U.copy()
            new[m] = 0.5 * U[m] + 0.5 * acc[m] / k[m, None]
            U = np.maximum(U, new) if keep_max else new
        return U
    Pu = to_u(push)
    mag = np.linalg.norm(Pu, axis=1)
    # spread the push so the shell moves as a cloth, never less than its own need
    Ps = lap(Pu, 10)
    ms = np.linalg.norm(Ps, axis=1)
    Ps = np.where((ms < mag)[:, None] & (ms[:, None] > 1e-9), Ps * (mag / np.maximum(ms, 1e-9))[:, None], np.where(ms[:, None] > 1e-9, Ps, Pu))
    GV2 = GV + Ps[gw]
    gme.vertices.foreach_set("co", GV2.ravel())
    gme.update()
    rep["push"] = {"clear_min": c_min, "verts_pushed": int((mag > 1e-5).sum()), "max_push": round(float(mag.max()), 4),
                   "p90_push_of_pushed": round(float(np.percentile(mag[mag > 1e-5], 90)), 4) if (mag > 1e-5).any() else 0.0}
    if hid_t is not None:   # delete the masked faces and their loose vertices; the rest of dress sees the masked body
        import bmesh
        bm = bmesh.new()
        bm.from_mesh(body.data)
        bm.faces.ensure_lookup_table()
        bmesh.ops.delete(bm, geom=[bm.faces[int(i)] for i in np.nonzero(hid_p)[0]], context="FACES_ONLY")
        bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
        bm.to_mesh(body.data)
        bm.free()
        body.data.update()
        BT, _, _ = tris_of(body.data)
        rep["mask"]["body_verts_left"] = len(body.data.vertices)
    # (2) weights: nearest body surface, then the garment rule below the hip line
    for g_ in list(gob.vertex_groups):
        gob.vertex_groups.remove(g_)
    for vg in body.vertex_groups:
        gob.vertex_groups.new(name=vg.name)
    # transfer from a rest-pose copy of the body without the armature (the body data is the bind pose)
    mod = gob.modifiers.new("t", "DATA_TRANSFER")
    mod.object = body
    mod.use_vert_data = True
    mod.data_types_verts = {"VGROUP_WEIGHTS"}
    mod.vert_mapping = "POLYINTERP_NEAREST"
    mod.layers_vgroup_select_src = "ALL"
    mod.layers_vgroup_select_dst = "NAME"
    bpy.ops.object.select_all(action="DESELECT")
    bpy.context.view_layer.objects.active = gob
    gob.select_set(True)
    bpy.ops.object.modifier_apply(modifier=mod.name)
    if rule == "bones":   # Design note 19:24: the garment's own bones
        gb = cloth_rig(arm, gob, to_u(GV2), B, hints)
    names, W = weights(gob)
    col = {n: i for i, n in enumerate(names)}
    hips = B[P + "Hips"][0]
    hx, hz = float(hips[0]), float(hips[2])
    U = to_u(GV2)
    Wu = to_u(W)
    t = np.clip((hz - U[:, 2]) / float(hints.get("leg_drop", LEG_DROP)), 0, 1)
    fz = t * t * (3 - 2 * t)                        # 0 at the hip line, 1 from LEG_DROP below
    k = float(hints.get("leg_max", 1.0))
    S = np.zeros_like(Wu)
    keep = []   # leg bones a rule may keep on the garment (by default none below the thigh)
    if rule == "rigid_hips":
        S[:, col[P + "Hips"]] = 1.0
    elif rule == "slit":
        # each panel on its own thigh chain; the band (and the cut's top point) keeps the body's weights; the panel's
        # share fades in over slit_blend below the slit top. slit_knee > 0: that share of the panel moves from UpLeg
        # to the same side's Leg, faded in over SLIT_TAPER below the knee (default 0: the panel follows the thigh).
        su = to_u(pside[:, None].astype(float))[:, 0]
        su = np.where(np.abs(su) > 0.999, np.sign(su), 0.0)          # copies of one point on two sides: band
        t = np.clip((top - U[:, 2]) / float(hints.get("slit_blend", SLIT_BLEND)), 0, 1)
        fz = t * t * (3 - 2 * t) * (su != 0)
        kn = float(hints.get("slit_knee", 0.0))
        for s_, sn in ((1, "Left"), (-1, "Right")):
            m = su == s_
            knee_z = float(B[P + sn + "Leg"][0][2])
            fk = kn * np.clip((knee_z - U[m, 2]) / SLIT_TAPER, 0, 1)
            S[m, col[P + sn + "UpLeg"]] = 1 - fk
            S[m, col[P + sn + "Leg"]] = fk
            keep += [col[P + sn + "Leg"]] if kn > 0 else []
        rep["slit"] |= {"blend": float(hints.get("slit_blend", SLIT_BLEND)), "knee_share": kn,
                        "points": {"left": int((su == 1).sum()), "right": int((su == -1).sum()), "band": int((su == 0).sum())}}
    elif rule == "bones":
        S, fz, Wu = cloth_weights(U, gb, col, Wu, hints)
    else:
        sx = np.clip((U[:, 0] - (lx + rx) / 2) / ((lx - rx) / 2), -1, 1)   # -1 on the right thigh's line, +1 on the left
        if rule == "legs":
            S[:, col[P + "LeftUpLeg"]] = (1 + sx) / 2 * k
            S[:, col[P + "RightUpLeg"]] = (1 - sx) / 2 * k
            S[:, col[P + "Hips"]] = 1 - k
        else:   # "hips": the old skirt rule (Hips alone at the centre, up to side_max of a thigh at the sides)
            side = float(hints.get("skirt_side", 0.85))
            S[:, col[P + "LeftUpLeg"]] = np.maximum(sx, 0) * side
            S[:, col[P + "RightUpLeg"]] = np.maximum(-sx, 0) * side
            S[:, col[P + "Hips"]] = 1 - np.abs(sx) * side
    Wu = Wu * (1 - fz[:, None]) + S * fz[:, None]
    # never a shin, foot or arm bone on the garment (a knee bend would pull the hem; a hand would drag the apron)
    bad = [i for n, i in col.items() if any(x in n for x in ("Leg", "Foot", "Toe", "Arm", "Hand")) and "UpLeg" not in n and i not in keep]
    lost = Wu[:, bad].sum(1)
    Wu[:, bad] = 0
    Wu[:, col[P + "Hips"]] += lost
    Wu = lap(Wu, int(hints.get("garment_smooth", {"slit": SLIT_SMOOTH, "bones": CLOTH_SMOOTH}.get(rule, SMOOTH_IT))))
    # 4 influences, sum 1
    idx = np.argsort(-Wu, axis=1)[:, 4:]
    np.put_along_axis(Wu, idx, 0, axis=1)
    Wu /= Wu.sum(1, keepdims=True)
    W = Wu[gw]
    for vg in list(gob.vertex_groups):
        gob.vertex_groups.remove(vg)
    groups = [gob.vertex_groups.new(name=n) for n in names]
    for j, g_ in enumerate(groups):
        for i in np.nonzero(W[:, j] > 1e-6)[0]:
            g_.add([int(i)], float(W[i, j]), "REPLACE")
    rep["weights"] = {"rule": rule, "leg_max": k, "leg_drop": float(hints.get("leg_drop", LEG_DROP)), "hip_z": round(hz, 4),
                      "thigh_x": [round(lx, 4), round(rx, 4)], "shin_arm_weight_moved_to_hips": round(float(lost.sum()), 2),
                      "top_bones": {n: int((np.array(names)[W.argmax(1)] == n).sum()) for n in set(np.array(names)[W.argmax(1)])}}
    if rule == "bones":
        cs = cloth_solve(arm, body, BT, gob, GV2, W, names, gb, hints)
    # (3) join into the body; the garment keeps its own material
    gm = gme.materials[0]
    gm.name = "garment"
    bpy.ops.object.select_all(action="DESELECT")
    gob.select_set(True)
    body.select_set(True)
    bpy.context.view_layer.objects.active = body
    bpy.ops.object.join()
    rep["joined"] = {"verts": len(body.data.vertices), "materials": [m.name for m in body.data.materials]}
    if rule == "bones":
        rep["cloth"] = {k: v for k, v in cs.items() if k not in ("skin", "frame_data", "sol")} | cloth_check(arm, body, len(GV2), cs)
    export(out)
    rep_p.write_text(json.dumps(rep, indent=1, default=float))
    print("DRESS", json.dumps(rep, default=float))


# ---------------------------------------------------------------- gates: clearance + garment stretch

ZONE_R = 0.35            # a garment vertex below the hip line within this distance of a leg bone is in the leg zone
REACH = 0.15             # a ray from the leg bone past a garment vertex looks this far on for the leg's surface
MOVED_MIN = 0.01         # precondition: every clip moves some body vertex at least this far (a still export: 0.0)
COVER_REACH = 0.25       # a leg vertex is covered at rest when the ray from its bone through it meets the garment within this


def gates() -> None:
    src, out = A[1], Path(A[2])
    nframes = int(A[3]) if len(A) > 3 else 12
    hints = json.loads(Path(A[4]).read_text()) if len(A) > 4 and Path(A[4]).exists() else {}
    bpy.ops.wm.read_factory_settings(use_empty=True)
    arm, ob = load(src)
    rest_pose(arm)
    V0 = evaluated(ob)
    T, mi, lp = tris_of(ob.data)
    g, grep_ = garment_mask(ob, V0, T, mi, lp, hints)
    names, W = weights(ob)
    col = {n: i for i, n in enumerate(names)}
    B0 = bones(arm, False)
    hz = float(B0[P + "Hips"][0][2])
    gv = np.zeros(len(V0), bool); gv[T[g].ravel()] = True
    bv = np.zeros(len(V0), bool); bv[T[~g].ravel()] = True
    legw = W[:, [col[n] for n in LEG_BONES if n in col]].sum(1)
    zone = gv & (V0[:, 2] < hz - 0.02) & (leg_dist(V0, B0, LEG_BONES) < ZONE_R)
    legv = bv & ~gv & (legw >= 0.5)
    Tg, Tb = T[g], T[~g]

    def nearest_leg_point(X, Bx):
        cs = np.stack([seg_closest(X, *Bx[n]) for n in LEG_BONES])          # (4, n, 3)
        d = np.linalg.norm(cs - X[None], axis=2)
        return cs[d.argmin(0), np.arange(len(X))]

    def cast(bvh, o, d, dist):
        h = bvh.ray_cast(Vector(o), Vector(d), dist)
        return None if h[0] is None else float(h[3])

    # covered leg vertices at rest: the ray from the leg bone through the vertex meets the garment just beyond it
    Pg0 = BVHTree.FromPolygons([Vector(p) for p in V0], Tg.tolist())
    li = np.nonzero(legv)[0]
    c0 = nearest_leg_point(V0[li], B0)
    covered = []
    for i, c in zip(li, c0):
        d = V0[i] - c; L = np.linalg.norm(d)
        if L < 1e-6:
            continue
        h = cast(Pg0, V0[i] + d / L * 1e-4, d / L, COVER_REACH)
        if h is not None:
            covered.append(i)
    covered = np.array(covered, dtype=np.int64)
    zi = np.nonzero(zone)[0]
    # garment edges and triangles for the stretch
    Eg = np.unique(np.sort(np.concatenate([Tg[:, [0, 1]], Tg[:, [1, 2]], Tg[:, [2, 0]]]), axis=1), axis=0)
    L0 = np.linalg.norm(V0[Eg[:, 0]] - V0[Eg[:, 1]], axis=1)
    ok = L0 >= 0.004
    Eg, L0 = Eg[ok], L0[ok]
    T0 = np.linalg.norm(V0[Tg[:, [1, 2, 0]]] - V0[Tg], axis=2)
    TA = 0.5 * np.linalg.norm(np.cross(V0[Tg[:, 1]] - V0[Tg[:, 0]], V0[Tg[:, 2]] - V0[Tg[:, 0]]), axis=1)

    def measure(Pv, Bx, tag):
        bvh_b = BVHTree.FromPolygons([Vector(p) for p in Pv], Tb.tolist())
        bvh_g = BVHTree.FromPolygons([Vector(p) for p in Pv], Tg.tolist())
        # A: a garment vertex inside the leg (or no leg surface under it at all)
        cz = nearest_leg_point(Pv[zi], Bx)
        dA = np.zeros(len(zi)); miss = np.zeros(len(zi), bool)
        for k_, (i, c) in enumerate(zip(zi, cz)):
            d = Pv[i] - c; L = float(np.linalg.norm(d))
            if L < 1e-6:
                continue
            h = cast(bvh_b, c, d / L, L + REACH)
            if h is None:
                miss[k_] = True
            else:
                dA[k_] = h - L
        # B: a covered leg vertex past the garment's inner wall
        dB = np.zeros(len(covered))
        if len(covered):
            cc = nearest_leg_point(Pv[covered], Bx)
            for k_, (i, c) in enumerate(zip(covered, cc)):
                d = Pv[i] - c; L = float(np.linalg.norm(d))
                if L < 1e-6:
                    continue
                h = cast(bvh_g, c, d / L, L)
                if h is not None:
                    dB[k_] = L - h
        r = np.linalg.norm(Pv[Eg[:, 0]] - Pv[Eg[:, 1]], axis=1) / L0
        tr = np.linalg.norm(Pv[Tg[:, [1, 2, 0]]] - Pv[Tg], axis=2) / np.maximum(T0, 1e-9)
        area = float(TA[tr.max(1) > 1.6].sum() / TA.sum())
        return dA, miss, dB, r, area

    res = {"file": src, "garment": grep_, "zone_verts": int(len(zi)), "leg_verts": int(legv.sum()), "covered_leg_verts": int(len(covered)),
           "hip_z": round(hz, 4), "zone_r": ZONE_R, "reach": REACH, "cover_reach": COVER_REACH, "garment_edges": int(len(Eg)),
           "garment_area_m2": round(float(TA.sum()), 4)}
    clips = {}

    def record(name, f, Pv, Bx):
        dA, miss, dB, r, area = measure(Pv, Bx, name)
        c = clips.setdefault(name, {"A_max": 0.0, "A_at": None, "missing_max": 0, "B_max": 0.0, "B_at": None,
                                    "stretch_max": 0.0, "stretch_at": None, "area_over_1_6": 0.0})
        if len(dA) and dA.max() > c["A_max"]:
            j = int(dA.argmax()); c["A_max"] = round(float(dA[j]), 4); c["A_at"] = {"frame": f, "rest_xyz": V0[zi[j]].round(3).tolist()}
        if int(miss.sum()) > c["missing_max"]:
            j = int(np.nonzero(miss)[0][0])
            c["missing_max"] = int(miss.sum()); c["missing_at"] = {"frame": f, "first_rest_xyz": V0[zi[j]].round(3).tolist(),
                                                                  "share": round(float(miss.mean()), 3)}
        if len(dB) and dB.max() > c["B_max"]:
            j = int(dB.argmax()); c["B_max"] = round(float(dB[j]), 4); c["B_at"] = {"frame": f, "rest_xyz": V0[covered[j]].round(3).tolist()}
        if r.max() > c["stretch_max"]:
            j = int(r.argmax()); c["stretch_max"] = round(float(r[j]), 3); c["stretch_at"] = {"frame": f, "rest_xyz": V0[Eg[j, 0]].round(3).tolist()}
        c["area_over_1_6"] = max(c["area_over_1_6"], round(area, 4))
        return dA, dB

    record("REST", "rest", V0, B0)
    arm.data.pose_position = "POSE"
    ad = arm.animation_data_create()
    worst_frames = {}
    for act in sorted(bpy.data.actions, key=lambda x: x.name):
        ad.action = act
        lo, hi = act.frame_range
        wf = (0.0, None)
        moved = 0.0
        for f in np.linspace(lo, hi, nframes):
            bpy.context.scene.frame_set(int(f), subframe=float(f - int(f)))
            Pv = evaluated(ob)
            moved = max(moved, float(np.linalg.norm(Pv[bv] - V0[bv], axis=1).max()))
            dA, dB = record(act.name, round(float(f), 2), Pv, bones(arm, True))
            m = max(dA.max() if len(dA) else 0, dB.max() if len(dB) else 0)
            if m >= wf[0]:
                wf = (float(m), round(float(f), 2))
        worst_frames[act.name] = wf[1]
        clips[act.name]["body_moved_max"] = round(moved, 4)
    # precondition: the subject ran. Every clip must move the body (a clip exported from a REST armature is 2 constant
    # keys: the gates then measure a still body and pass with zeros). Bar: some body vertex moves >= MOVED_MIN.
    still = [c for c, v in clips.items() if c != "REST" and v["body_moved_max"] < MOVED_MIN]
    res["precondition"] = {"pass": bool(len(clips) > 1 and not still), "clips": len(clips) - 1, "still_clips": still,
                           "rule": f"every clip moves some body vertex >= {MOVED_MIN} m from rest"}
    res["clips"] = clips
    res["worst_frame"] = worst_frames
    res["clearance_A_max"] = max(c["A_max"] for c in clips.values())
    res["clearance_B_max"] = max(c["B_max"] for c in clips.values())
    res["missing_max"] = max(c["missing_max"] for c in clips.values())
    res["garment_stretch_max"] = max(c["stretch_max"] for c in clips.values())
    res["garment_area_over_1_6"] = max(c["area_over_1_6"] for c in clips.values())
    out.write_text(json.dumps(res, indent=1))
    print("GGATES", json.dumps({k: res[k] for k in ("garment", "zone_verts", "covered_leg_verts", "clearance_A_max", "clearance_B_max",
                                                     "missing_max", "garment_stretch_max", "garment_area_over_1_6")}))


def toe() -> None:
    """toe <glb> <out.json> <zero_m>: the toe rule's check (showpiece_rig hint toe_rule, TOE_ZERO). Per side, the vertices
    more than zero_m behind the ball (the ToeBase head, along the foot axis Foot head -> ToeBase head, xy) that carry any
    toe-chain weight (ToeBase and its children). PASS = none on either side. Also the sole subset (z < 0.10) and the worst."""
    glb, out, zero = A[1], Path(A[2]), float(A[3])
    arm, ob = load(glb)
    rest_pose(arm)
    names, W = weights(ob)
    V = evaluated(ob)
    B = bones(arm, posed=False)
    res = {"file": glb, "zero_m": zero, "rule": f"no toe-chain weight > 0 more than {zero} m behind the ToeBase head"}
    for sd in ("Left", "Right"):
        th, fh = B[P + sd + "ToeBase"][0], B[P + sd + "Foot"][0]
        ax = (th - fh)[:2] / np.linalg.norm((th - fh)[:2])
        s = (V[:, :2] - th[:2]) @ ax
        root = arm.data.bones[P + sd + "ToeBase"]
        tn = {root.name} | {c.name for c in root.children_recursive}
        tw = W[:, [i for i, n in enumerate(names) if n in tn]].sum(1)
        bad = (s < -zero) & (tw > 0)
        i = int(np.argmax(np.where(s < -zero, tw, -1)))
        res[sd] = {"toe_verts": int((tw > 0).sum()), "behind": int(bad.sum()), "behind_sole": int((bad & (V[:, 2] < 0.10)).sum()),
                   "worst": {"toe_w": round(float(tw[i]), 3), "s": round(float(s[i]), 3), "rest": V[i].round(3).tolist()}}
    res["pass"] = all(res[sd]["behind"] == 0 for sd in ("Left", "Right"))
    out.write_text(json.dumps(res, indent=1))
    print("TOE", "PASS" if res["pass"] else "FAIL", json.dumps({sd: res[sd] for sd in ("Left", "Right")}), flush=True)


{"render": render, "classify": classify_mode, "shell": shell, "dress": dress, "gates": gates, "toe": toe}[MODE]()
