"""Blender headless: bind a new static showpiece body to the faction's EXISTING armature and clips, or render a GLB.

rig:    blender -b --factory-startup --python showpiece_rig.py -- rig <old_rigged.glb> <new_static.glb> <out.glb> <hints.json> <report.json>
render: blender -b --factory-startup --python showpiece_rig.py -- render <glb> <out_dir> [px=512] [clip=REST] [frame]

rig, in the old body's rest pose (Blender: z up, the figure faces -y), all positions in metres:
1. Scale the new mesh uniformly to the old body's height, feet on the old floor, and centre it on the old body by the
   shin band (z 0.12-0.38: below every apron and coat hem, and the legs carry the leg bones).
2. First pass: copy the old weights by nearest surface (Data Transfer, POLYINTERP_NEAREST, as transfer_weights.py).
   Their arm-chain and leg-chain sums are the blend weights of the fit below, so the shoulder and hip bend smoothly.
   A chain is a root bone and every descendant in the old armature (fingers and thumbs included, whatever the rig has).
3. Arm fit, per side: the hand (the last 0.17 m of the arm from the shoulder joint, the same rule on both meshes) is
   rotated about the old LeftArm/RightArm head onto the old hand's direction and stretched along the arm onto its
   distance (the concepts draw 45 degrees, the old rest pose is about 52). Leg fit, per side: a shear about the hip
   joint (z kept, the boot stays flat) moves the boot centroid onto the old boot's x and the shin band onto the old
   shin's depth when either is more than 2 cm off. The body is centred in x by the shin band and in y by the trunk.
4. Second pass: the old weights again, onto the fitted mesh.
5. Skirt rule (hint "skirt"): vertices below the hip line and farther than the old leg-tube radius from every leg
   bone (an apron or a coat hem hanging over the legs) blend to Hips + LeftUpLeg + RightUpLeg by their x across
   the skirt (Hips alone at the centre, up to `skirt_side` of a thigh at the sides), faded in over 3 cm past the tube
   and 8 cm below the hip line. Never a shin bone: a knee bend would pull the hem.
6. Rigid bits (hint "rigid": [{bone, box: [[x0,y0,z0],[x1,y1,z1]]}] in the fitted rest space): a scarf end, sash
   ends, a hanging wrench, binocular straps get weight 1 on one torso or hip bone. No new bones.
7. Every vertex weighted (an unweighted one takes its nearest weighted neighbour's weights), at most 4 influences,
   normalised; bound to the old armature; all clips kept; exported with JPEG textures (transfer_weights.py's export).

render: Workbench, flat light, texture colour, orthographic, transparent background; front (camera at -y), right
(+x), back (+y), left (-x) as <out_dir>/<view>.png, one framing (1.1 x the larger of height and width) for all four;
the rest pose unless a clip (and frame) is given.
"""
import heapq
import json
import math
import sys
from pathlib import Path

import bpy
import numpy as np
from mathutils import Matrix, Vector
from mathutils.kdtree import KDTree

A = sys.argv[sys.argv.index("--") + 1:]
MODE = A[0]
SHIN_BAND = (0.12, 0.38)
HAND_LEN = 0.17          # the hand: the last 0.17 m of the arm, measured from the fingertip toward the shoulder
ARM_SIDE_X = 0.36        # |x| beyond the trunk: only arms reach this far in the A-pose (old trunk half-width 0.24)
FOOT_Z = 0.12            # the boot: everything under this height on one side
FOOT_TOL = 0.02          # rotate a leg only when its boot (x) or its shin (y) is more than this far off the old one
TRUNK_BAND = (0.95, 1.45)  # z band of the chest and back (|x| < TRUNK_HALF_X): the depth centre the spine bones sit in
TRUNK_HALF_X = 0.2
HB_H = 1.8               # the shared hit boxes (data/skins/*.tres, as showpiece_gates.py): head sphere + torso box, unit axis
HB_HEAD_C, HB_HEAD_R = 0.936 * HB_H, 0.083 * HB_H
LEG_SEED_Z, LEG_SEED_X, LEG_SPLIT_MARGIN, LEG_ISL_FADE = 0.25, 0.06, 0.01, 0.05   # the leg-island rule (mesh-7, the leg-web lever)


def leg_islands(Vu: np.ndarray, E: np.ndarray, shin: dict) -> dict:
    """Weight-free: add the welded vertices from the floor up (union-find); the legs fuse at the height of the vertex
    whose edges first join the left shin's component to the right one's (the crotch, or a web lower down). Below that
    (minus LEG_SPLIT_MARGIN) each leg is its own island. shin[side] = seed mask (that side's shin, z < LEG_SEED_Z)."""
    n = len(Vu)
    par = list(range(n + 2))   # n = the left seed node, n + 1 = the right one
    def find(i):
        while par[i] != i:
            par[i] = par[par[i]]
            i = par[i]
        return i
    nb = [[] for _ in range(n)]
    for i, j in E.tolist():
        nb[i].append(j)
        nb[j].append(i)
    added = np.zeros(n, bool)
    z_fuse, p_fuse = float("inf"), None
    for i in np.argsort(Vu[:, 2], kind="stable").tolist():
        added[i] = True
        for s, k in (("Left", n), ("Right", n + 1)):
            if shin[s][i]:
                par[find(i)] = find(k)
        for j in nb[i]:
            if added[j]:
                a, b = find(i), find(j)
                if a != b:
                    par[a] = b
        if find(n) == find(n + 1):
            z_fuse, p_fuse = float(Vu[i, 2]), Vu[i].round(3).tolist()   # mesh-8: where the legs join (x: between? y: front/back)
            break
    z_split = z_fuse - LEG_SPLIT_MARGIN
    keep = Vu[:, 2] < z_split
    isl = {}
    for s in ("Left", "Right"):
        seen = shin[s] & keep
        todo = np.nonzero(seen)[0].tolist()
        while todo:
            for j in nb[todo.pop()]:
                if keep[j] and not seen[j]:
                    seen[j] = True
                    todo.append(j)
        isl[s] = seen
    return {"z_fuse": z_fuse, "p_fuse": p_fuse, "z_split": z_split, "isl": isl}


HB_TORSO_C, HB_TORSO_HALF = 0.426 * HB_H, np.array([0.27, 0.188, 0.853]) * HB_H / 2
HB_SOFT, HB_TRUNK_MAX, HB_HEAD_EXTRA = 0.02, 0.045, 0.015   # soft fit: out < 2 cm stays; trunk out tends to 4.5 cm (bar 5),
                                                            # head out to the old head max + 1.5 cm (bar + 2)
ARMPIT_R, ARMPIT_FADE, ARMPIT_SIGMA = 0.20, 0.05, 0.04   # mesh-8 lever 2: geodesic Gaussian smoothing near each Arm head
HIP_R = 0.28             # body-mesh-7 hint hip_smooth (default off): the same Gaussian around each UpLeg head, to this radius
SMOOTH_ITERS, SMOOTH_F = 25, 0.5   # graph-Laplacian weight smoothing after the transfer: spreads a nearest-surface seam
                                   # (armpit Spine1 -> Arm, neck -> shoulder, crotch) over several edges
P = "mixamorig:"
# A chain is a root bone and ALL its descendants in the old armature, read from the file, never a list of names: the
# smuggler rig has thumb bones (HandThumb1-4) the marine rig lacks; a named list left the thumbs out of the arm, so the
# arm fit left them behind and the hit-box fit pulled them 25 cm into the torso box (limb weight 0).
ARM_ROOT, LEG_ROOT, FOOT_ROOT, SHOULDER_ROOT = "Arm", "UpLeg", "Foot", "Shoulder"
SOLE_Z = 0.10            # the boot's footprint: everything under this height on one side
FOOT_YAW_TOL = 5.0       # turn a boot onto the old toe direction when it splays more than this many degrees apart
TOE_KEEP, TOE_ZERO = 0.04, 0.12   # toe rule (hint toe_rule, default off): toe weight kept to 4 cm behind the ball, 0 from 12 cm.
                                  # The old marine body: 0.49-0.61 at 3 cm (the ball's flex), 0.16 / 0.08 at 10 cm, its
                                  # toe > 0.05 vertices end at 11-14 cm (1 % quantile); the garment body s0 had 0.13 at 15.6 cm
# The arm-tube rule (step 4a): a round body sticks out past the OLD flank, so the old arm is its nearest surface and the
# belly rides the arm (marine_cook cheer, arms 11.1 vs bar 8.3). Strip Arm/ForeArm/Hand* (the arm chain) where a vertex
# is BOTH outside the old arm tube (p90 of old arm vertices to the chain's bone segments, faded over 3 cm) AND off the
# arm along the surface: its path along the mesh to the sure arm (|x| > ARM_SIDE_X) is GEO_RATIO times longer than the
# straight line (a flank reaches the forearm only round the armpit). The tube alone would strip real arms: the
# sapper's and the smuggler cook's upper arms sit 13-23 cm from the old bones; their surface ratio stays under 1.7.
ARM_TUBE_FADE, GEO_RATIO = 0.03, (1.6, 2.2)
SKIRT_BEFORE_SMOOTH = False   # tried True 2026-11-24: area better (cook 0.16->0.09, smuggler_lookout 0.093->0.048), lower max worse (cook 17.3->20.7)


def world_verts(o) -> np.ndarray:
    bpy.context.view_layer.update()
    ev = o.evaluated_get(bpy.context.evaluated_depsgraph_get())
    m = ev.to_mesh()
    p = np.empty(len(m.vertices) * 3)
    m.vertices.foreach_get("co", p)
    ev.to_mesh_clear()
    M = np.array(o.matrix_world)
    return p.reshape(-1, 3) @ M[:3, :3].T + M[:3, 3]


def weights(o) -> tuple[list, np.ndarray]:
    names = [g.name for g in o.vertex_groups]
    W = np.zeros((len(o.data.vertices), len(names)))
    for v in o.data.vertices:
        for g in v.groups:
            W[v.index, g.group] = g.weight
    return names, W


def set_weights(o, names: list, W: np.ndarray) -> None:
    for g in list(o.vertex_groups):
        o.vertex_groups.remove(g)
    groups = [o.vertex_groups.new(name=n) for n in names]
    for j, g in enumerate(groups):
        idx = np.nonzero(W[:, j] > 1e-6)[0]
        for i in idx:
            g.add([int(i)], float(W[i, j]), "REPLACE")


def transfer(src, dst) -> None:
    for g in list(dst.vertex_groups):
        dst.vertex_groups.remove(g)
    for vg in src.vertex_groups:
        dst.vertex_groups.new(name=vg.name)
    mod = dst.modifiers.new("transfer", "DATA_TRANSFER")
    mod.object = src
    mod.use_vert_data = True
    mod.data_types_verts = {"VGROUP_WEIGHTS"}
    mod.vert_mapping = "POLYINTERP_NEAREST"
    mod.layers_vgroup_select_src = "ALL"
    mod.layers_vgroup_select_dst = "NAME"
    bpy.ops.object.select_all(action="DESELECT")
    bpy.context.view_layer.objects.active = dst
    dst.select_set(True)
    bpy.ops.object.modifier_apply(modifier=mod.name)


def rot_between(a: np.ndarray, b: np.ndarray) -> np.ndarray:
    a, b = a / np.linalg.norm(a), b / np.linalg.norm(b)
    v, c = np.cross(a, b), float(np.dot(a, b))
    if np.linalg.norm(v) < 1e-9:
        return np.eye(3)
    K = np.array([[0, -v[2], v[1]], [v[2], 0, -v[0]], [-v[1], v[0], 0]])
    return np.eye(3) + K + K @ K / (1 + c)


def seg_dist(p: np.ndarray, a: np.ndarray, b: np.ndarray) -> np.ndarray:
    ab = b - a
    t = np.clip((p - a) @ ab / (ab @ ab), 0, 1)
    return np.linalg.norm(p - (a + t[:, None] * ab), axis=1)


def smooth(e0: float, e1: float, x: np.ndarray) -> np.ndarray:
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


def geodesic(Vu: np.ndarray, E: np.ndarray, seed: np.ndarray) -> np.ndarray:
    """Shortest path along the mesh edges from the nearest seed vertex (multi-source Dijkstra on the welded graph)."""
    import heapq
    L = np.linalg.norm(Vu[E[:, 0]] - Vu[E[:, 1]], axis=1)
    adj = [[] for _ in range(len(Vu))]
    for (i, j), l in zip(E.tolist(), L.tolist()):
        adj[i].append((j, l))
        adj[j].append((i, l))
    g = np.full(len(Vu), np.inf)
    h = [(0.0, int(i)) for i in np.nonzero(seed)[0]]
    g[seed] = 0.0
    heapq.heapify(h)
    while h:
        d, i = heapq.heappop(h)
        if d > g[i]:
            continue
        for j, l in adj[i]:
            if d + l < g[j]:
                g[j] = d + l
                heapq.heappush(h, (d + l, j))
    return g


def nearest_dist(P_: np.ndarray, Q: np.ndarray) -> np.ndarray:
    kd = KDTree(len(Q))
    for k, q in enumerate(Q):
        kd.insert(q, k)
    kd.balance()
    return np.array([kd.find(p)[2] for p in P_])


def fill_by_graph(Wu: np.ndarray, E: np.ndarray, empty: np.ndarray) -> int:
    """Rows with no weight take the mean of their weighted mesh neighbours, ring by ring (along the surface, never
    across a gap: the nearest vertex in space of a stripped flank is the arm it was stripped from)."""
    n0 = int(empty.sum())
    while empty.any():
        acc, cnt = np.zeros_like(Wu), np.zeros(len(Wu))
        for a, b in ((E[:, 0], E[:, 1]), (E[:, 1], E[:, 0])):
            ok = ~empty[b]
            np.add.at(acc, a[ok], Wu[b[ok]])
            np.add.at(cnt, a[ok], 1)
        got = empty & (cnt > 0)
        if not got.any():
            break
        Wu[got] = acc[got] / acc[got].sum(1, keepdims=True)
        empty &= ~got
    return n0 - int(empty.sum())


def hb_out(V: np.ndarray) -> tuple:
    """Distance outside the union of the head sphere and the torso box, the closest point on that union, and which part
    is closer (True = head)."""
    c = np.array([0, 0, HB_TORSO_C])
    q = c + np.clip(V - c, -HB_TORSO_HALF, HB_TORSO_HALF)
    db = np.linalg.norm(V - q, axis=1)
    h = np.array([0, 0, HB_HEAD_C])
    r = np.linalg.norm(V - h, axis=1)
    ds = np.maximum(r - HB_HEAD_R, 0)
    qs = h + (V - h) * (HB_HEAD_R / np.maximum(r, 1e-9))[:, None]
    head = ds < db
    return np.where(head, ds, db), np.where(head[:, None], np.where((r > HB_HEAD_R)[:, None], qs, V), q), head


def soft(x: np.ndarray, a: float, m: float) -> np.ndarray:
    """x below a unchanged; above it bends smoothly (slope 1 at a) toward the ceiling m."""
    return np.where(x <= a, x, a + (m - a) * np.tanh((x - a) / (m - a)))


def hand(V: np.ndarray, S: np.ndarray, sgn: int) -> dict:
    """The fingertip (the arm-side vertex farthest from the shoulder joint S, above the knee) and the hand: the
    vertices within HAND_LEN of the fingertip along the shoulder-fingertip axis."""
    side = (sgn * V[:, 0] > ARM_SIDE_X) & (V[:, 2] > 0.5)
    d = np.linalg.norm(V - S, axis=1)
    f = int(np.argmax(np.where(side, d, -1)))
    u = (V[f] - S) / d[f]
    m = side & ((V - S) @ u > d[f] - HAND_LEN)
    return {"tip": V[f], "len": float(d[f]), "centroid": V[m].mean(0), "n": int(m.sum())}


def export(path: str) -> None:
    for act in bpy.data.actions:
        act.use_fake_user = True
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", export_animations=True,
                              export_animation_mode="ACTIONS", export_force_sampling=True, export_skins=True,
                              export_image_format="JPEG", export_jpeg_quality=90)


CUT_R = 0.22   # the cut leaves the shoulder alone: inside this sphere round the Arm head (and above it) nothing is cut;
               # marine_boarder's arm becomes its own island past 0.22 (dbg_fuse.py), both marine_cook seeds stay joined at 0.26
CUT_S = 0.5    # the arm-chain isoline the cut follows (a fused elbow: the weights slide from arm to back across the bridge)


def islands_from(adj: dict, keep, seed) -> set:
    seen, todo = set(seed), list(seed)
    while todo:
        for j in adj[todo.pop()]:
            if j not in seen and keep(j):
                seen.add(j); todo.append(j)
    return seen


LEGCUT_X, LEGCUT_Y, LEGCUT_BELOW_CROTCH = 0.08, -0.03, 0.06   # the leg-web cut: between the legs (|x| < 0.08), behind
                                                             # (y > -0.03), below the OLD body's crotch minus 6 cm
LEGCUT_SHARE, LEGCUT_GARMENT_DE = 0.015, 15.0   # refuse above 1.5 % of the faces, or a front-visible face within dE 15 of the
                                                # front garment's colour (skirt bodies: the apron or coat over the crotch)


def weld_graph(V: np.ndarray, edges: np.ndarray) -> tuple:
    _, inv = np.unique(np.round(V / 1e-5).astype(np.int64), axis=0, return_inverse=True)
    inv = inv.ravel()
    nu = int(inv.max()) + 1
    E = np.unique(np.sort(inv[edges], axis=1), axis=0)
    E = E[E[:, 0] != E[:, 1]]
    Vu = np.zeros((nu, 3))
    np.add.at(Vu, inv, V)
    Vu /= np.bincount(inv, minlength=nu)[:, None]
    return Vu, E, inv


def lab(rgb: np.ndarray) -> np.ndarray:
    """sRGB (0-1, as stored in the 8-bit texture) to CIE Lab (D65)."""
    c = np.where(rgb > 0.04045, ((rgb + 0.055) / 1.055) ** 2.4, rgb / 12.92)
    xyz = c @ np.array([[0.4124, 0.3576, 0.1805], [0.2126, 0.7152, 0.0722], [0.0193, 0.1192, 0.9505]]).T / [0.9505, 1.0, 1.089]
    f = np.where(xyz > 0.008856, np.cbrt(xyz), 7.787 * xyz + 16 / 116)
    return np.stack([116 * f[:, 1] - 16, 500 * (f[:, 0] - f[:, 1]), 200 * (f[:, 1] - f[:, 2])], 1)


def cut_bridges(V: np.ndarray, W: np.ndarray, nnames: list, CH: dict, B: dict, hints: dict, src_glb: str, out_glb: str,
                Wleg: np.ndarray | None = None, z_crotch_old: float = 0.0) -> dict:
    """Fused arms (Design note 09:49 (a)): on the static input, delete the faces that straddle the arm chain's 0.5 isoline
    below the armpit (past CUT_R of the shoulder joint, by the weights the fit judges by, on the arm/leg-fitted mesh), cap
    each side's hole on its own, write the cut static mesh (the input's frame, UVs and material). Refuses (no file) when
    a hole mixes arm and trunk (a slit, not a bridge) or the cap leaves the mesh open."""
    import bmesh
    col = {n: i for i, n in enumerate(nnames)}
    r_cut = float(hints.get("cut_r", CUT_R))
    nv = len(V)
    s, fa, region = np.zeros(nv), np.zeros(nv), np.zeros(nv, bool)
    J = {}
    for k, sd in ((1, "Left"), (-1, "Right")):
        J[sd] = B[P + sd + ARM_ROOT][0]
        on = k * V[:, 0] > 0
        s[on] = sum((W[:, col[n]] for n in CH[sd][ARM_ROOT] if n in col), np.zeros(nv))[on]
        fa[on] = sum((W[:, col[n]] for n in CH[sd][ARM_ROOT][1:] if n in col), np.zeros(nv))[on]   # ForeArm and below
        region |= on & (V[:, 2] < J[sd][2]) & (np.linalg.norm(V - J[sd], axis=1) > r_cut)
    arm_on = "cut_r" in hints or bool(hints.get("arm_cut"))
    region &= arm_on
    # the leg web (mesh-7): the left/right leg-chain isoline (left minus right chain sum = 0, by the weights WITHOUT the
    # skirt rule, which puts the web on Hips), between and behind the legs, below the old crotch
    leg_on = bool(hints.get("leg_cut")) and Wleg is not None
    z_top = z_crotch_old - float(hints.get("leg_cut_below_crotch", LEGCUT_BELOW_CROTCH))   # mesh-8: one try at the top limit
    cut_x = float(hints.get("leg_cut_x", LEGCUT_X))
    if leg_on:
        lsum = {sd: sum((Wleg[:, col[n]] for n in CH[sd][LEG_ROOT] if n in col), np.zeros(nv)) for sd in ("Left", "Right")}
        dL, lt = lsum["Left"] - lsum["Right"], lsum["Left"] + lsum["Right"]
        lreg = (V[:, 2] < z_top) & (np.abs(V[:, 0]) < cut_x) & (V[:, 1] > LEGCUT_Y)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=src_glb)
    ob = next(o for o in bpy.context.scene.objects if o.type == "MESH")
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    assert len(bm.verts) == nv, (len(bm.verts), nv)
    vt, ft = bm.verts.layers.int.new("orig"), bm.faces.layers.int.new("orig")
    for v in bm.verts:
        v[vt] = v.index
    sel, lsel = set(), set()
    for f in bm.faces:
        f[ft] = f.index
        ids = [v.index for v in f.verts]
        if region[ids].any() and s[ids].min() < CUT_S <= s[ids].max():
            sel.add(f.index)
        elif leg_on and lreg[ids].all() and dL[ids].min() < 0 <= dL[ids].max() and lt[ids].mean() > 0.5:
            lsel.add(f.index)
    rep_leg = {"on": leg_on}
    if leg_on:
        # garment guard: which cut faces does the front view see (first hit of a ray from the front), and do they carry the
        # colour of the garment the front view shows over the crotch (skirt bodies)
        from mathutils.bvhtree import BVHTree
        bm.faces.ensure_lookup_table()
        tri = [[v.index for v in f.verts] for f in bm.faces]
        bvh = BVHTree.FromPolygons([Vector(p) for p in V], tri)
        def front_hit(x, z):
            h = bvh.ray_cast(Vector((x, -3.0, z)), Vector((0, 1, 0)))
            return h[2]
        uvl = bm.loops.layers.uv.active
        img = next((n.image for m in ob.data.materials if m and m.use_nodes for n in m.node_tree.nodes
                    if n.type == "TEX_IMAGE" and n.image and "normal" not in n.image.name.lower()), None)
        px = np.array(img.pixels[:]).reshape(img.size[1], img.size[0], -1)[:, :, :3] if img else None
        def colour(fi):
            uv = np.mean([l[uvl].uv[:] for l in bm.faces[fi].loops], axis=0)
            return px[int(np.clip(uv[1], 0, 1) * (px.shape[0] - 1)), int(np.clip(uv[0], 0, 1) * (px.shape[1] - 1))]
        vis = []
        for fi in lsel:
            c = V[tri[fi]].mean(0)
            if front_hit(c[0], c[2]) == fi:
                vis.append(fi)
        ref = [front_hit(x, z) for x in np.arange(-0.1, 0.101, 0.02) for z in np.arange(z_top + 0.03, z_top + 0.16, 0.02)]
        ref = [fi for fi in ref if fi is not None]
        garment = 0
        if hints.get("skirt") and px is not None and vis and ref:
            g_lab = np.median(lab(np.array([colour(fi) for fi in ref])), axis=0)
            dE = np.linalg.norm(lab(np.array([colour(fi) for fi in vis])) - g_lab, axis=1)
            garment = int((dE < LEGCUT_GARMENT_DE).sum())
            rep_leg["front_garment_lab"] = g_lab.round(1).tolist()
            # mesh-8: an open coat shows the trousers over the crotch, so the "garment" ref is the legs' own cloth. The inner
            # legs beside the web (one leg chain > 0.9, cut_x..cut_x+0.08 from the centre, behind, below the cut top): when
            # the ref has their colour, the front-visible cut faces are the inner legs, not a garment over them.
            inner = [f.index for f in bm.faces if f.index not in lsel and all(cut_x < abs(V[v.index][0]) < cut_x + 0.08 and V[v.index][1] > LEGCUT_Y
                     and z_top - 0.15 < V[v.index][2] < z_top and max(lsum["Left"][v.index], lsum["Right"][v.index]) > 0.9 for v in f.verts)]
            if inner:
                leg_lab = np.median(lab(np.array([colour(fi) for fi in inner])), axis=0)
                d_leg = float(np.linalg.norm(leg_lab - g_lab))
                rep_leg |= {"inner_leg_lab": leg_lab.round(1).tolist(), "inner_leg_faces": len(inner), "ref_vs_leg_dE": round(d_leg, 1)}
                if d_leg < LEGCUT_GARMENT_DE:
                    rep_leg["ref_is_leg"] = True   # no garment over the crotch: the front-visible cut faces are the trousers
                    garment = 0
            # a coat lining behind the legs spoils that sample (smuggler_lookout): hint leg_ref_pts = front-ray (x, z) points
            # checked by eye to hit the legs' own cloth; the code samples them and clears only on a colour match
            pts = [front_hit(x, z) for x, z in hints.get("leg_ref_pts", [])]
            pts = [fi for fi in pts if fi is not None]
            if garment and pts:
                pl = np.median(lab(np.array([colour(fi) for fi in pts])), axis=0)
                d_pts = float(np.linalg.norm(pl - g_lab))
                rep_leg |= {"leg_pts_lab": pl.round(1).tolist(), "ref_vs_leg_pts_dE": round(d_pts, 1)}
                if d_pts < LEGCUT_GARMENT_DE:
                    rep_leg["ref_is_leg"] = "leg_ref_pts"
                    garment = 0
            rep_leg["front_visible_dE_min"] = round(float(dE.min()), 1)
        share = len(lsel) / len(bm.faces)
        rep_leg |= {"z_top": round(z_top, 3), "z_crotch_old": round(z_crotch_old, 3), "faces_cut": len(lsel), "share": round(share, 4),
                    "share_bar": LEGCUT_SHARE, "front_visible": len(vis), "front_garment_faces": garment, "garment_dE_bar": LEGCUT_GARMENT_DE}
        if share > LEGCUT_SHARE:
            rep_leg["refused"] = f"the leg cut removes {share:.2%} of the faces (bar {LEGCUT_SHARE:.1%}): not a web"
        elif garment:
            rep_leg["refused"] = f"{garment} cut faces in the front view carry the front garment's colour: a garment, not a web"
        lverts = {v.index for fi in lsel for v in bm.faces[fi].verts}
        sel |= lsel
    bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=1e-6)   # the UV-seam copies: UVs are per loop and survive
    open0 = {e for e in bm.edges if len(e.link_faces) == 1}
    bmesh.ops.delete(bm, geom=[f for f in bm.faces if f[ft] in sel], context="FACES")
    holes = [e for e in bm.edges if len(e.link_faces) == 1 and e not in open0]
    adj = {}
    for e in holes:
        a, b = e.verts
        adj.setdefault(a, set()).add(b); adj.setdefault(b, set()).add(a)
    loops, done = [], set()
    for v in adj:
        if v not in done:
            comp = islands_from(adj, lambda _: True, [v]); done |= comp; loops.append(comp)
    uv = bm.loops.layers.uv.active

    def lip_ok(path: list) -> bool:
        """A new face through path[0] -> path[1] must run against the face already on that edge (consistent winding)."""
        a, b = path[0], path[1]
        e = bm.edges.get((a, b))
        if e is None or not e.link_faces:
            return True
        lp = next(l for l in e.link_faces[0].loops if l.edge == e)
        return lp.vert is b   # the old face runs b -> a, so the new one may run a -> b

    rep = {"cut_r": r_cut, "arm_on": arm_on, "faces_cut": len(sel), "holes": [], "refused": None, "leg": rep_leg}
    caps, lips_rep = [], []
    for comp in loops:
        is_leg = leg_on and any(v[vt] in lverts for v in comp)
        if is_leg:
            sv = np.array([dL[v[vt]] for v in comp])
            sidef = lambda v: dL[v[vt]] >= 0
            kind = "left" if (sv >= 0).all() else "right" if (sv < 0).all() else "mixed"
        else:
            sv = np.array([s[v[vt]] for v in comp])
            sidef = lambda v: s[v[vt]] >= CUT_S
            kind = "arm" if (sv >= CUT_S).all() else "trunk" if (sv < CUT_S).all() else "mixed"
        P_ = np.array([V[v[vt]] for v in comp])
        rep["holes"].append({"kind": kind, "leg": is_leg, "verts": len(comp), "centre": P_.mean(0).round(3).tolist(), "s": [round(float(sv.min()), 2), round(float(sv.max()), 2)]})
        if kind == "mixed":
            # A slit: the isoline runs from the armpit down the fused web and back up, so the hole is ONE loop, its arm lip
            # and trunk lip joined by two crossing edges inside the shoulder sphere. Seal each lip with its own ngon (the
            # lip + one closing edge across it) and close the 4-gon left at the armpit: arm and trunk then meet only there.
            cyc = [next(iter(comp))]
            while len(cyc) < len(comp):
                nx = [u for u in adj[cyc[-1]] if u not in cyc[-2:]]
                if not nx or (nx[0] in cyc and len(cyc) < len(comp)):
                    break
                cyc.append(nx[0])
            arm_side = [sidef(v) for v in cyc]
            cross = [i for i in range(len(cyc)) if arm_side[i] != arm_side[(i + 1) % len(cyc)]]
            rep["holes"][-1] |= {"cycle": len(cyc) == len(comp), "crossings": len(cross)}
            if len(cyc) != len(comp) or len(cross) != 2:
                rep["refused"] = "a hole is not one simple cycle with two arm/trunk crossings: no cut written"
                continue
            i0 = cross[0] + 1
            cyc = cyc[i0:] + cyc[:i0]           # starts with the first vertex after a crossing
            k = next(i for i in range(len(cyc)) if arm_side[(i0 + i) % len(arm_side)] != arm_side[i0 % len(arm_side)])
            lipA, lipB = cyc[:k], cyc[k:]       # one lip each side, both in cycle order
            lips_rep.append({"lipA": len(lipA), "lipB": len(lipB), "ends": [V[v[vt]].round(3).tolist() for v in (lipA[0], lipA[-1], lipB[0], lipB[-1])],
                             "closing_edges_exist": [bm.edges.get((lipA[0], lipA[-1])) is not None, bm.edges.get((lipB[0], lipB[-1])) is not None]})
            # a fan from a new centre vertex per lip: an ngon fill may pick a chord that is already a mesh edge (4 faces)
            new_f = []
            for lip in (lipA, lipB):
                if len(lip) < 2:
                    continue
                c = bm.verts.new(sum((v.co for v in lip), Vector()) / len(lip))
                c[vt] = -1
                fw = lip_ok(lip)
                for a, b in zip(lip, lip[1:] + lip[:1]):
                    new_f.append(bm.faces.new((a, b, c) if fw else (b, a, c)))
            quad = [lipA[-1], lipB[0], lipB[-1], lipA[0]]
            new_f.append(bm.faces.new(quad if lip_ok(quad) else quad[::-1]))
            new_f = bmesh.ops.triangulate(bm, faces=new_f)["faces"]
        else:
            edges = [e for e in holes if e.verts[0] in comp]
            new_f = bmesh.ops.holes_fill(bm, edges=edges, sides=0)["faces"]
            new_f = bmesh.ops.triangulate(bm, faces=new_f)["faces"]
        rim = next(l for v in comp for l in v.link_loops if l.face not in new_f and l.vert[vt] >= 0)
        for f in new_f:
            for l in f.loops:
                l[uv].uv = rim[uv].uv   # one rim colour for the whole cap: it sits in the elbow crease
        caps += new_f
    open1 = [e for e in bm.edges if len(e.link_faces) == 1]
    nonman = [e for e in bm.edges if len(e.link_faces) > 2]
    rep["nonmanifold_at"] = [[V[v[vt]].round(3).tolist() for v in e.verts] + [len(e.link_faces), sum(f in caps for f in e.link_faces)] for e in nonman]
    rep["lips"] = lips_rep
    rep |= {"open_edges_before": len(open0), "open_edges_after": len(open1), "nonmanifold_after": len(nonman), "cap_tris": len(caps)}
    # the island check, weight-free: past CUT_R of the shoulder joint and below it, each forearm reaches no mid-body vertex
    bm.verts.ensure_lookup_table()
    gadj = {v: {e.other_vert(v) for e in v.link_edges if e.link_faces} for v in bm.verts}
    for sd in ("Left", "Right"):
        if not arm_on:
            rep[f"island_{sd}"] = {"free": True, "arm_cut": "off"}
            continue
        keep = lambda v, sd=sd: v[vt] >= 0 and V[v[vt]][2] < J[sd][2] and np.linalg.norm(V[v[vt]] - J[sd]) > r_cut   # a cap centre joins one lip only
        seed = [v for v in bm.verts if keep(v) and fa[v[vt]] > 0.9 and (V[v[vt]][0] > 0) == (sd == "Left")]
        isl = islands_from(gadj, keep, seed)
        rep[f"island_{sd}"] = {"verts": len(isl), "free": not any(abs(V[v[vt]][0]) < 0.10 for v in isl)}
    if leg_on:
        # the legs must now be free up to the cut region's top (2 cm under it): the same union-find as the island rule
        vs = [v for v in bm.verts if v[vt] >= 0]
        k = {v: i for i, v in enumerate(vs)}
        Vc = np.array([V[v[vt]] for v in vs])
        Ec = np.array([[k[e.verts[0]], k[e.verts[1]]] for e in bm.edges if e.link_faces and e.verts[0] in k and e.verts[1] in k])
        li = leg_islands(Vc, Ec, {sd: (sg * Vc[:, 0] > LEG_SEED_X) & (Vc[:, 2] < LEG_SEED_Z) for sd, sg in (("Left", 1), ("Right", -1))})
        rep_leg |= {"z_fuse_after": round(li["z_fuse"], 3), "p_fuse_after": li["p_fuse"], "cut_x": cut_x, "free": li["z_fuse"] >= z_top - 0.02}
        if not rep_leg["free"] and not rep_leg.get("refused"):
            rep_leg["refused"] = f"the legs still fuse at z {li['z_fuse']:.3f} (< cut top {z_top:.3f} - 0.02): a web outside the cut region"
    ok = (rep["refused"] is None and len(open1) == len(open0) and not nonman and all(rep[f"island_{sd}"]["free"] for sd in ("Left", "Right"))
          and not rep_leg.get("refused"))
    rep["pass"] = ok
    if ok:
        bm.to_mesh(ob.data)
        ob.data.update()
        bpy.ops.export_scene.gltf(filepath=out_glb, export_format="GLB")
    bm.free()
    print("CUT", json.dumps(rep, default=float))
    return rep


def rig() -> None:
    old_glb, new_glb, out_glb, hints_p, rep_p = A[1:6]
    hints = json.loads(Path(hints_p).read_text()) if Path(hints_p).exists() else {}
    rep = {"hints": hints}
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=old_glb)
    arm = next(o for o in bpy.context.scene.objects if o.type == "ARMATURE")
    old = next(o for o in bpy.context.scene.objects if o.type == "MESH" and o.parent is arm and o.vertex_groups)
    arm.data.pose_position = "REST"
    if arm.animation_data:
        arm.animation_data.action = None
    Vo = world_verts(old)
    onames, Wo = weights(old)
    otop = np.array(onames)[Wo.argmax(1)]
    B = {b.name: (np.array(arm.matrix_world @ b.head_local), np.array(arm.matrix_world @ b.tail_local)) for b in arm.data.bones}

    before = set(bpy.context.scene.objects)
    bpy.ops.import_scene.gltf(filepath=new_glb)
    new = next(o for o in bpy.context.scene.objects if o not in before and o.type == "MESH")
    for o in [o for o in bpy.context.scene.objects if o not in before and o is not new]:
        bpy.data.objects.remove(o)
    new.parent = None
    bpy.ops.object.select_all(action="DESELECT")
    bpy.context.view_layer.objects.active = new
    new.select_set(True)
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    V = world_verts(new)

    # 1. height, floor, centre on the shin band
    z0o, Ho = Vo[:, 2].min(), np.ptp(Vo[:, 2])
    s = Ho / np.ptp(V[:, 2])
    V = (V - [0, 0, V[:, 2].min()]) * s + [0, 0, z0o]
    def shin(X):
        m = (X[:, 2] > SHIN_BAND[0]) & (X[:, 2] < SHIN_BAND[1])
        return (X[m, 0].min() + X[m, 0].max()) / 2
    def trunk_y(X):
        m = (X[:, 2] > TRUNK_BAND[0]) & (X[:, 2] < TRUNK_BAND[1]) & (np.abs(X[:, 0]) < TRUNK_HALF_X)
        return (np.percentile(X[m, 1], 2) + np.percentile(X[m, 1], 98)) / 2
    # x by the shin band (left-right), y by the trunk's depth centre: the spine bones sit in the trunk; the legs follow
    # in step 3 by a side-plane rotation about the hip joint
    shift = np.array([shin(Vo) - shin(V), trunk_y(Vo) - trunk_y(V)])
    V[:, :2] += shift
    head_o = np.median(Vo[Vo[:, 2] > 1.55, :2], axis=0)
    head_n = np.median(V[V[:, 2] > 1.55, :2], axis=0)
    rep["fit"] = {"scale": round(float(s), 4), "shift_xy": shift.round(4).tolist(), "height_old": round(float(Ho), 4),
                  "head_offset_xy_after_centre": (head_n - head_o).round(4).tolist()}
    new.data.vertices.foreach_set("co", V.ravel())
    new.data.update()
    V1 = V.copy()   # after step 1: the reference of the fit's total move (rig.json "fit_move", the gates' "move" cross-check)

    # 2. first pass weights -> blend weights of the arm and leg fit
    transfer(old, new)
    nnames, W1 = weights(new)
    col = {n: i for i, n in enumerate(nnames)}
    def subtree(root):
        b = arm.data.bones[root]
        return [b.name] + [c.name for c in b.children_recursive]
    CH = {sd: {r: subtree(P + sd + r) for r in (ARM_ROOT, LEG_ROOT, FOOT_ROOT, SHOULDER_ROOT)} for sd in ("Left", "Right")}
    LIMB = [n for sd in ("Left", "Right") for n in CH[sd][SHOULDER_ROOT] + CH[sd][FOOT_ROOT]]   # shoulder, arm, hand, fingers; boot
    rep["chains"] = {r: [n.replace(P + "Left", "") for n in CH["Left"][r]] for r in CH["Left"]}
    def chain(side, root):
        return sum((W1[:, col[n]] for n in CH[side][root] if n in col), np.zeros(len(V)))

    # 3. arms and legs
    for side, sgn in (("Left", 1), ("Right", -1)):
        S = B[P + side + "Arm"][0]
        ho, hn = hand(Vo, S, sgn), hand(V, S, sgn)
        R = rot_between(hn["centroid"] - S, ho["centroid"] - S)
        k = np.linalg.norm(ho["centroid"] - S) / np.linalg.norm(hn["centroid"] - S)
        u = (hn["centroid"] - S) / np.linalg.norm(hn["centroid"] - S)
        rel = V - S
        T = S + (rel + (k - 1) * np.outer(rel @ u, u)) @ R.T
        w = np.clip(chain(side, ARM_ROOT), 0, 1)[:, None]
        V = V + w * (T - V)
        ang = math.degrees(math.acos(np.clip(np.dot(hn["centroid"] - S, ho["centroid"] - S) /
                                             (np.linalg.norm(hn["centroid"] - S) * np.linalg.norm(ho["centroid"] - S)), -1, 1)))
        rep[f"arm_{side}"] = {"rot_deg": round(ang, 2), "stretch": round(float(k), 4), "hand_verts_new": hn["n"],
                              "hand_old": ho["centroid"].round(4).tolist(), "hand_new_before": hn["centroid"].round(4).tolist(),
                              "hand_new_after": hand(V, S, sgn)["centroid"].round(4).tolist(),
                              "tip_len_old": round(ho["len"], 4), "tip_len_new_before": round(hn["len"], 4)}
        J = B[P + side + "UpLeg"][0]
        def boot(X):
            m = (sgn * X[:, 0] > 0.0) & (X[:, 2] < FOOT_Z)
            return X[m].mean(0)
        bo, bn = boot(Vo), boot(V)
        leg = {"boot_old": bo.round(4).tolist(), "boot_new_before": bn.round(4).tolist(), "rot_deg": 0.0}
        # a shear about the hip joint, not a rotation: z stays, so the boot stays flat on the floor (a rotation tipped
        # the toe 1.4 cm under it)
        if abs(bn[0] - bo[0]) > FOOT_TOL:
            k = (bo[0] - bn[0]) / (J[2] - bn[2])
            w = np.clip(chain(side, LEG_ROOT), 0, 1)
            V[:, 0] += w * k * np.clip(J[2] - V[:, 2], 0, None)
            leg |= {"rot_deg": round(math.degrees(math.atan(k)), 2), "boot_new_after": boot(V).round(4).tolist()}
        def shin_c(X):   # the extent centre (p5..p95), not the median: vertex density biases a median by centimetres
            m = (sgn * X[:, 0] > 0.0) & (X[:, 2] > SHIN_BAND[0]) & (X[:, 2] < SHIN_BAND[1])
            return np.array([(np.percentile(X[m, 1], 5) + np.percentile(X[m, 1], 95)) / 2, X[m, 2].mean()])
        so, sn = shin_c(Vo), shin_c(V)
        leg |= {"shin_y_old": round(float(so[0]), 4), "shin_y_new_before": round(float(sn[0]), 4), "rot_side_deg": 0.0}
        if abs(sn[0] - so[0]) > FOOT_TOL:
            k = (so[0] - sn[0]) / (J[2] - sn[1])
            w = np.clip(chain(side, LEG_ROOT), 0, 1)
            V[:, 1] += w * k * np.clip(J[2] - V[:, 2], 0, None)
            leg |= {"rot_side_deg": round(math.degrees(math.atan(k)), 2), "shin_y_new_after": round(float(shin_c(V)[0]), 4)}
        # the boot's toe direction: a splayed boot bends across its toe on the old toe bone's axis (the stretch gate's feet)
        def yaw(X):
            m = (sgn * X[:, 0] > 0.02) & (X[:, 2] < SOLE_Z)
            P2 = X[m][:, :2]
            d = np.linalg.svd(P2 - P2.mean(0), full_matrices=False)[2][0]
            d = -d if d[1] > 0 else d
            return math.degrees(math.atan2(d[0], -d[1]))   # 0 = toe straight ahead (-y)
        yo, yn = yaw(Vo), yaw(V)
        leg |= {"yaw_old_deg": round(yo, 2), "yaw_new_before_deg": round(yn, 2)}
        if abs(yo - yn) > FOOT_YAW_TOL:
            ph = math.radians(yo - yn)          # counter-clockwise about +z through the old ankle (Foot head)
            piv = B[P + side + "Foot"][0][:2]
            R2 = np.array([[math.cos(ph), -math.sin(ph)], [math.sin(ph), math.cos(ph)]])
            w = np.clip(chain(side, FOOT_ROOT), 0, 1)[:, None]
            V[:, :2] += w * ((V[:, :2] - piv) @ R2.T + piv - V[:, :2])
            leg |= {"yaw_new_after_deg": round(yaw(V), 2)}
        rep[f"leg_{side}"] = leg
    new.data.vertices.foreach_set("co", V.ravel())
    new.data.update()

    # 4-6 as one rule chain, run twice: on the arm- and leg-fitted mesh for the weights the hit-box fit judges by (3b),
    # then on the fitted mesh for the final weights. The fit and the gates judge a vertex by the SAME weights: a belly
    # flank the raw first pass gave an arm, or a back hem it gave a shin, kept the fit off it and the gate failed it.
    legs = [B[P + sd + p] for sd in ("Left", "Right") for p in ("UpLeg", "Leg")]
    lm = np.isin(otop, [P + sd + p for sd in ("Left", "Right") for p in ("UpLeg", "Leg")])
    r_tube = float(np.percentile(np.min([seg_dist(Vo[lm], a, b) for a, b in legs], axis=0), 90))
    hips_z = float(B[P + "Hips"][0][2])
    arm_segs = {sd: [B[n] for n in CH[sd][ARM_ROOT]] for sd in ("Left", "Right")}
    am_o = {sd: np.isin(otop, CH[sd][ARM_ROOT]) for sd in ("Left", "Right")}
    r_arm = float(np.percentile(np.concatenate([np.min([seg_dist(Vo[am_o[sd]], a, b) for a, b in arm_segs[sd]], axis=0)
                                                for sd in ("Left", "Right")]), 90))
    r_arm = float(hints.get("arm_tube_r", r_arm))
    if hints.get("torso_bound"):   # 4f: the old (faction) body's own armpit is the top of the new body's torso volume
        sys.path.insert(0, str(Path(__file__).resolve().parent))
        import torso_volume as tv
        tb_segs = {sd: [B[P + sd + b] for b in ("Arm", "ForeArm", "Hand")] for sd in ("Left", "Right")}
        old.data.calc_loop_triangles()
        tb_top = tv.faction_top(tv.torso_region(Vo, np.array([t.vertices[:] for t in old.data.loop_triangles]), tb_segs)[1])

    def final_weights(V: np.ndarray) -> tuple:
        r = {}
        transfer(old, new)
        nnames, W = weights(new)
        col = {n: i for i, n in enumerate(nnames)}
        # on the WELDED graph: the file splits a vertex at every UV seam; smoothing the copies apart opens the seam when posed
        _, inv = np.unique(np.round(V / 1e-5).astype(np.int64), axis=0, return_inverse=True)
        inv = inv.ravel()
        nu = int(inv.max()) + 1
        E = np.unique(np.sort(inv[np.array([e.vertices[:] for e in new.data.edges])], axis=1), axis=0)
        E = E[E[:, 0] != E[:, 1]]
        cnt = np.bincount(inv, minlength=nu).astype(float)[:, None]
        Wu = np.zeros((nu, W.shape[1]))
        np.add.at(Wu, inv, W)
        Wu /= cnt
        Vu = np.zeros((nu, 3))
        np.add.at(Vu, inv, V)
        Vu /= cnt

        # 4a. arm tube: strip the arm chain off a flank outside the old arm tube and off the arm along the surface
        r["arm_tube"] = {"on": bool(hints.get("arm_tube", True)), "tube_radius_p90": round(r_arm, 4), "fade": ARM_TUBE_FADE,
                         "geo_ratio": list(GEO_RATIO)}
        if r["arm_tube"]["on"]:
            for sd, sg in (("Left", 1), ("Right", -1)):
                seed = sg * Vu[:, 0] > ARM_SIDE_X
                cols = [col[n] for n in CH[sd][ARM_ROOT] if n in col]
                if not seed.any() or not cols:
                    r["arm_tube"][sd] = "no seed"
                    continue
                ratio = geodesic(Vu, E, seed) / np.maximum(nearest_dist(Vu, Vu[seed]), 0.02)
                d = np.min([seg_dist(Vu, a, b) for a, b in arm_segs[sd]], axis=0)
                strip = smooth(r_arm, r_arm + ARM_TUBE_FADE, d) * smooth(*GEO_RATIO, ratio)
                s0 = Wu[:, cols].sum(1)
                Wu[:, cols] *= (1 - strip)[:, None]
                hit = (s0 > 0.05) & (strip > 0.01)
                r["arm_tube"][sd] = {"verts_stripped": int(((s0 > 0.05) & (strip > 0.99)).sum()), "verts_faded": int((hit & (strip <= 0.99)).sum()),
                                     "arm_weight_removed": round(float((s0 * strip).sum()), 2),
                                     "ratio_p90_of_arm_weighted": round(float(np.percentile(ratio[s0 > 0.05], 90)), 3),
                                     "worst_stripped": Vu[int(np.argmax(np.where(hit, s0 * strip, -1)))].round(3).tolist() if hit.any() else None}
            s = Wu.sum(1)
            empty = s < 1e-6
            Wu[~empty] /= s[~empty, None]
            r["arm_tube"]["refilled"] = fill_by_graph(Wu, E, empty)

        # 4c. leg islands (mesh-7, the leg-web lever): below the height where the legs fuse (the crotch, or a web the cut
        # removed), a vertex on the left leg's island carries no right-leg weight and is never skirt, and the other way
        # round. The nearest-surface transfer gave the inner calves both legs (they sit 0-2 cm from the centre line) and
        # rule 2 then put them on Hips: a 17-30x edge beside the shin in a jump tuck (marine_cook, smuggler_cook).
        def isl_clip(Wu: np.ndarray, li: dict) -> int:
            """Zero the other leg's chain on each leg island (faded to 0 at z_split); run before AND after the smoothing,
            which would carry it back down from the crotch."""
            for sd, other in (("Left", "Right"), ("Right", "Left")):
                m = li["isl"][sd]
                cols = [col[n] for n in CH[other][LEG_ROOT] if n in col]
                Wu[np.ix_(m, cols)] *= (1 - f_isl[m])[:, None]
            s = Wu.sum(1)
            empty = s < 1e-6
            Wu[~empty] /= s[~empty, None]
            return fill_by_graph(Wu, E, empty)

        f_isl = np.zeros(nu)
        r["leg_islands"] = {"on": bool(hints.get("leg_islands", True))}
        if r["leg_islands"]["on"]:
            # weight-free seeds: the transfer binds an inner calf 0-2 cm off the centre line to the OTHER leg (its nearest old
            # surface), so a seed by weights put the left calf in the right seed (marine_cook "fused" at 0.24 m, free to 0.6)
            shin = {sd: (sg * Vu[:, 0] > LEG_SEED_X) & (Vu[:, 2] < LEG_SEED_Z) for sd, sg in (("Left", 1), ("Right", -1))}
            li = leg_islands(Vu, E, shin)
            fz = smooth(li["z_split"], li["z_split"] - LEG_ISL_FADE, Vu[:, 2])
            for sd in ("Left", "Right"):
                f_isl[li["isl"][sd]] = fz[li["isl"][sd]]
            r["leg_islands"] |= {"z_fuse": round(li["z_fuse"], 3), "z_split": round(li["z_split"], 3), "fade": LEG_ISL_FADE,
                                 "verts": {sd: int(li["isl"][sd].sum()) for sd in ("Left", "Right")},
                                 "refilled": isl_clip(Wu, li)}

        # 4f. torso bound (body-mesh-5, hint torso_bound, default off): the TORSO VOLUME of torso_volume.py, the same region
        # the motion gate measures, carries no arm-chain weight. The nearest-surface transfer gave a round cook's flank the
        # arm (marine_cook v7363: arm weight 0.94, 19 cm from the arm bones) and a grapnel throw dragged it 0.64 m, 9.1x the
        # faction. Run before the smoothing AND after it (the 4c pattern: the smoothing carries the arm weight back in).
        # A torso vertex left with no weight takes its mesh neighbours' NON-arm weights (fill_by_graph on the arm-free copy).
        if hints.get("torso_bound"):
            new.data.calc_loop_triangles()
            tb_mask, tb_info = tv.torso_region(Vu, inv[np.array([t.vertices[:] for t in new.data.loop_triangles])], tb_segs, tb_top)
            tb_cols = [col[n] for sd in ("Left", "Right") for n in CH[sd][ARM_ROOT] if n in col]

            def tb_clip(Wu: np.ndarray) -> dict:
                a0 = Wu[tb_mask][:, tb_cols].sum(1)
                Wf = Wu.copy()
                Wf[:, tb_cols] = 0
                s = Wf.sum(1)
                empty = s < 1e-6
                Wf[~empty] /= s[~empty, None]
                n_empty = int((empty & tb_mask).sum())
                fill_by_graph(Wf, E, empty)
                Wu[tb_mask] = Wf[tb_mask]
                return {"verts_with_arm": int((a0 > 1e-6).sum()), "arm_weight_removed": round(float(a0.sum()), 2),
                        "max_arm": round(float(a0.max()), 3) if len(a0) else 0.0, "refilled": n_empty}
            r["torso_bound"] = {"on": True, "verts": int(tb_mask.sum()), "top": {s: round(v, 3) for s, v in tb_top.items()},
                                "region": {s: {k: v for k, v in i.items() if k != "tube_r_bands"} for s, i in tb_info.items()},
                                "before_smooth": tb_clip(Wu)}

        # 5. skirt (before the smoothing when SKIRT_BEFORE_SMOOTH: the smoothing then softens its edges, the floor and the
        # both-legs fade, which tore single edges 14-17x in a jump tuck)
        def skirt(V: np.ndarray, W: np.ndarray) -> np.ndarray:
            r["skirt"] = {"on": bool(hints.get("skirt")), "tube_radius_p90": round(r_tube, 4), "hip_line_z": round(hips_z, 4)}
            if hints.get("skirt"):
                d = np.min([seg_dist(V, a, b) for a, b in legs], axis=0)
                # never an arm, hand or boot vertex: the wrists hang at the hip line and the toes are far from the leg tube
                limb = sum((W[:, col[n]] for n in LIMB if n in col), np.zeros(len(V)))
                below = smooth(hips_z, hips_z - 0.08, V[:, 2]) * (1 - smooth(0.2, 0.5, limb))
                b_far = (smooth(r_tube, r_tube + 0.03, d) * below
                         * smooth(SHIN_BAND[1], SHIN_BAND[1] + 0.05, V[:, 2]))   # never below the shin band top: the heel is far from the tube
                # a hem between the legs is bound to BOTH legs (the floor above cuts it out of b_far) and tears when they split
                leg = {sd: sum((W[:, col[P + sd + p]] for p in ("UpLeg", "Leg") if P + sd + p in col), np.zeros(len(V))) for sd in ("Left", "Right")}
                b_both = smooth(0.1, 0.25, np.minimum(leg["Left"], leg["Right"])) * below * float(hints.get("skirt_both_legs", True))
                b = np.maximum(b_far, b_both) * (1 - (f_isl if len(V) == nu else f_isl[inv]))   # 4c: a leg island is never skirt
                hx = float(B[P + "Hips"][0][0])
                half = float(hints.get("skirt_half_width", 0.2))
                side_max = float(hints.get("skirt_side", 0.85))
                sx = np.clip((V[:, 0] - hx) / half, -1, 1)
                S = np.zeros_like(W)
                S[:, col[P + "LeftUpLeg"]] = np.maximum(sx, 0) * side_max
                S[:, col[P + "RightUpLeg"]] = np.maximum(-sx, 0) * side_max
                S[:, col[P + "Hips"]] = 1 - np.abs(sx) * side_max
                W = W * (1 - b[:, None]) + S * b[:, None]
                r["skirt"] |= {"limb_excluded": int(((limb > 0.5) & (smooth(r_tube, r_tube + 0.03, d) * smooth(hips_z, hips_z - 0.08, V[:, 2]) > 0.01)).sum()),
                               "verts_full": int((b > 0.99).sum()), "verts_blended": int(((b > 0.01) & (b <= 0.99)).sum()),
                               "verts_both_legs": int((b_both > 0.5).sum()), "verts_both_legs_only": int(((b_both > 0.5) & (b_far < 0.01)).sum()),
                               "half_width": half, "side_max": side_max}
            return W

        pre = bool(hints.get("skirt_before_smooth", SKIRT_BEFORE_SMOOTH))
        if pre:
            Wu = skirt(Vu, Wu)
        # 4b. smooth the weights along the mesh edges
        deg = np.bincount(E.ravel(), minlength=nu).astype(float)[:, None]
        iters = int(hints.get("smooth_iters", SMOOTH_ITERS))
        for _ in range(iters):
            acc = np.zeros_like(Wu)
            np.add.at(acc, E[:, 0], Wu[E[:, 1]])
            np.add.at(acc, E[:, 1], Wu[E[:, 0]])
            Wu = np.where(deg > 0, (1 - SMOOTH_F) * Wu + SMOOTH_F * acc / np.maximum(deg, 1), Wu)
            if hints.get("torso_bound"):   # 4f pinned: the arm weight fades OUTSIDE the torso volume, never across its edge
                tb_w = Wu[tb_mask]
                tb_w[:, tb_cols] = 0
                Wu[tb_mask] = tb_w / tb_w.sum(1, keepdims=True)
        r["smooth"] ={"iters": iters, "factor": SMOOTH_F, "verts": len(V), "welded": nu}
        # 4d. armpit smoothing by METRIC distance (mesh-8, lever 2): the edges near the Arm head are ~1 cm, so 25 graph
        # iterations leave a weight step a few cm wide and a 150-degree cheer stretches a 1 cm armpit edge 10x. A Gaussian over
        # the geodesic distance (sigma ARMPIT_SIGMA, reach 3 sigma) inside ARMPIT_R of each Arm head, faded to 0 at the rim.
        ap_on = bool(hints.get("armpit_smooth", True))
        r["armpit_smooth"] = {"on": ap_on, "sigma": ARMPIT_SIGMA, "radius": ARMPIT_R, "fade": ARMPIT_FADE}
        if ap_on:
            el = np.linalg.norm(Vu[E[:, 0]] - Vu[E[:, 1]], axis=1)
            nbr = [[] for _ in range(nu)]
            for (i, j), l in zip(E.tolist(), el.tolist()):
                nbr[i].append((j, l))
                nbr[j].append((i, l))
            reach, W0 = 3 * ARMPIT_SIGMA, Wu.copy()
            for sd in ("Left", "Right"):
                f = smooth(ARMPIT_R, ARMPIT_R - ARMPIT_FADE, np.linalg.norm(Vu - np.array(B[P + sd + ARM_ROOT][0]), axis=1))
                zone = np.nonzero(f > 1e-3)[0]
                for i in zone.tolist():
                    dist, hq = {i: 0.0}, [(0.0, i)]
                    while hq:
                        d, u = heapq.heappop(hq)
                        if d > dist[u]:
                            continue
                        for v, l in nbr[u]:
                            nd = d + l
                            if nd <= reach and nd < dist.get(v, math.inf):
                                dist[v] = nd
                                heapq.heappush(hq, (nd, v))
                    ids, ds = np.fromiter(dist.keys(), int), np.fromiter(dist.values(), float)
                    k = np.exp(-0.5 * (ds / ARMPIT_SIGMA) ** 2)
                    Wu[i] = (1 - f[i]) * W0[i] + f[i] * (k @ W0[ids]) / k.sum()
                r["armpit_smooth"][sd] = {"verts": int(len(zone)), "max_change": round(float(np.abs(Wu[zone] - W0[zone]).max()), 3) if len(zone) else 0}
        # 4d2. hip smoothing (body-mesh-7, hint hip_smooth, default off): the 4d Gaussian placed around each UpLeg head, inside
        # hip_smooth_r (HIP_R). The graph smoothing leaves a weight step on the mm edges at the back of the hip (smuggler_sapper
        # s1: one 5.7 mm edge, Hips .63/.62, RightUpLeg .15/.20) and a deep squat stretches it past the old lower bar. Limb
        # vertices (arm, hand, boot) are neither smoothed nor used as a source: the wrists hang at the hip line. One pass over
        # the union of both zones (they overlap at the crotch); the leg-island clip below runs after it.
        hs_on = bool(hints.get("hip_smooth"))
        if hs_on:   # no key when off: the default rig.json stays byte-equal
            if not ap_on:
                el = np.linalg.norm(Vu[E[:, 0]] - Vu[E[:, 1]], axis=1)
                nbr = [[] for _ in range(nu)]
                for (i, j), l in zip(E.tolist(), el.tolist()):
                    nbr[i].append((j, l))
                    nbr[j].append((i, l))
            hs_r = float(hints.get("hip_smooth_r", HIP_R))
            reach, W0 = 3 * ARMPIT_SIGMA, Wu.copy()
            src_ok = 1 - smooth(0.01, 0.1, sum((W0[:, col[n]] for n in LIMB if n in col), np.zeros(nu)))
            f = np.max([smooth(hs_r, hs_r - ARMPIT_FADE, np.linalg.norm(Vu - np.array(B[P + sd + LEG_ROOT][0]), axis=1))
                        for sd in ("Left", "Right")], axis=0) * src_ok
            zone = np.nonzero(f > 1e-3)[0]
            for i in zone.tolist():
                dist, hq = {i: 0.0}, [(0.0, i)]
                while hq:
                    d, u = heapq.heappop(hq)
                    if d > dist[u]:
                        continue
                    for v, l in nbr[u]:
                        nd = d + l
                        if nd <= reach and nd < dist.get(v, math.inf):
                            dist[v] = nd
                            heapq.heappush(hq, (nd, v))
                ids, ds = np.fromiter(dist.keys(), int), np.fromiter(dist.values(), float)
                k = np.exp(-0.5 * (ds / ARMPIT_SIGMA) ** 2) * src_ok[ids]
                Wu[i] = (1 - f[i]) * W0[i] + f[i] * (k @ W0[ids]) / k.sum()
            r["hip_smooth"] = {"on": True, "sigma": ARMPIT_SIGMA, "radius": hs_r, "fade": ARMPIT_FADE, "verts": int(len(zone)),
                                "max_change": round(float(np.abs(Wu[zone] - W0[zone]).max()), 3) if len(zone) else 0}
        if r["leg_islands"]["on"]:
            r["leg_islands"]["refilled_after_smooth"] = isl_clip(Wu, li)
        if hints.get("torso_bound"):
            r["torso_bound"]["after_smooth"] = tb_clip(Wu)
        # 4e. toe rule (garment-mesh-3, hint toe_rule, default off): the toe bends at the ball (the old ToeBase head); toe
        # weight far behind it folds the sole when the toe bends (garment marine_cook s0: ToeBase 0.13 on a sole vertex
        # 15.6 cm behind the ball, revive feet stretch 2.117 / 2.112). Along the old foot axis (Foot head -> ToeBase head,
        # xy) the toe chain keeps its weight in front of -TOE_KEEP, fades to 0 at -TOE_ZERO, and the rest goes onto Foot
        # (the foot chain sum, the boot rule of the fit and the gates, is unchanged). After every smoothing, on the welded graph.
        toe_on = bool(hints.get("toe_rule", False))
        r["toe_rule"] = {"on": toe_on, "keep": TOE_KEEP, "zero": TOE_ZERO}
        if toe_on:
            for sd in ("Left", "Right"):
                th, fh = B[P + sd + "ToeBase"][0], B[P + sd + "Foot"][0]
                ax = (th - fh)[:2] / np.linalg.norm((th - fh)[:2])
                keep = smooth(-TOE_ZERO, -TOE_KEEP, (Vu[:, :2] - th[:2]) @ ax)
                tc = [col[n] for n in subtree(P + sd + "ToeBase") if n in col]
                moved = Wu[:, tc].sum(1) * (1 - keep)
                Wu[:, tc] *= keep[:, None]
                Wu[:, col[P + sd + "Foot"]] += moved
                r["toe_rule"][sd] = {"verts": int((moved > 1e-6).sum()), "moved_max": round(float(moved.max()), 3),
                                     "toe_bones": [nnames[i] for i in tc]}
        W = Wu[inv]
        if not pre:
            W = skirt(V, W)
        r["skirt"]["before_smooth"] = pre

        # 6. rigid bits
        r["rigid"] = []
        for rb in hints.get("rigid", []):
            lo, hi = np.array(rb["box"][0]), np.array(rb["box"][1])
            m = np.all((V >= lo) & (V <= hi), axis=1)
            W[m] = 0
            W[m, col[rb["bone"]]] = 1
            r["rigid"].append({"bone": rb["bone"], "verts": int(m.sum()), "note": rb.get("note", "")})
        return nnames, col, W, r

    nnames, col, Wh, rep["weights_for_fit"] = final_weights(V)
    if MODE == "cut":   # cut <old> <clean.glb> <clean_cut.glb> <hints> <report>: the fused-arm and leg-web cut on the static input
        Wleg, zc = None, 0.0
        if hints.get("leg_cut"):
            sk = hints.pop("skirt", None)
            Wleg = final_weights(V)[2]
            if sk is not None:
                hints["skirt"] = sk
            Vuo, Eo, _ = weld_graph(Vo, np.array([e.vertices[:] for e in old.data.edges]))
            zc = leg_islands(Vuo, Eo, {sd: (sg * Vuo[:, 0] > LEG_SEED_X) & (Vuo[:, 2] < LEG_SEED_Z) for sd, sg in (("Left", 1), ("Right", -1))})["z_fuse"]
        Path(rep_p).write_text(json.dumps(cut_bridges(V, Wh, nnames, CH, B, hints, new_glb, out_glb, Wleg, zc), indent=1, default=float))
        return

    # 3b. soft hit-box fit: a body part far outside the shared hit box is pulled in toward it (the arms and boots excluded:
    # they swing out of the box in every clip and carry the grips)
    # the swinging limbs only: the Shoulder (clavicle) bone is trunk for the gate (top bone not Arm/Hand); counted as limb
    # here it kept the upper back off the pull (smuggler_cook/sapper trunk p99 0.0595/0.0541, Spine2 at the shoulder blade)
    fit_limb = [n for sd in ("Left", "Right") for n in CH[sd][ARM_ROOT] + CH[sd][FOOT_ROOT]]
    limb1 = sum((Wh[:, col[n]] for n in (fit_limb if hints.get("fit_shoulder_is_trunk", True) else LIMB) if n in col), np.zeros(len(V)))
    ov = otop
    olimb = np.array([("Arm" in t or "Hand" in t or "Shoulder" in t or "Foot" in t or "Toe" in t) for t in ov])
    do, _, hdo = hb_out(Vo)
    old_head_max = float(do[~olimb & hdo].max())
    d0, q, hd = hb_out(V)
    cap = np.where(hd, old_head_max + HB_HEAD_EXTRA, HB_TRUNK_MAX)
    a = np.where(hd, np.maximum(old_head_max + HB_HEAD_EXTRA - 0.03, 0.0), HB_SOFT)
    tgt = np.where(d0 > a, a + (cap - a) * np.tanh((d0 - a) / np.maximum(cap - a, 1e-6)), d0)
    f = (1 - smooth(0.2, 0.5, limb1)) if hints.get("hitbox_fit", True) else np.zeros(len(V))
    move = (d0 > a) & (f > 0)
    dirn = (V - q) / np.maximum(d0, 1e-9)[:, None]
    Vb = V.copy()
    V = np.where(move[:, None], V + f[:, None] * ((q + dirn * tgt[:, None]) - V), V)
    d1 = hb_out(V)[0]
    rep["hitbox_fit"] = {"on": bool(hints.get("hitbox_fit", True)), "old_head_max": round(old_head_max, 4), "verts_moved": int(move.sum()),
                         "trunk_p99_before": round(float(np.percentile(d0[(limb1 < 0.5) & ~hd], 99)), 4),
                         "trunk_p99_after": round(float(np.percentile(d1[(limb1 < 0.5) & ~hd], 99)), 4),
                         "head_max_before": round(float(d0[(limb1 < 0.5) & hd].max()), 4), "head_max_after": round(float(d1[(limb1 < 0.5) & hd].max()), 4),
                         "max_move_m": round(float(np.linalg.norm(V - Vb, axis=1).max()), 4)}
    mv = np.linalg.norm(V - Vb, axis=1)
    t1 = np.array(nnames)[Wh.argmax(1)]
    big = mv > 0.05
    i = int(mv.argmax())
    rep["hitbox_fit"] |= {"worst": {"pos_before": Vb[i].round(4).tolist(), "move": round(float(mv[i]), 4), "limb1": round(float(limb1[i]), 3),
                                    "top_bone_for_fit": str(t1[i]), "head": bool(hd[i]), "out_before": round(float(d0[i]), 4)},
                          "moved_over_5cm_by_bone": {str(b): int(c) for b, c in zip(*np.unique(t1[big], return_counts=True))}}
    new.data.vertices.foreach_set("co", V.ravel())
    new.data.update()

    mv = np.linalg.norm(V - V1, axis=1)
    i = int(mv.argmax())
    rep["fit_move"] = {"max": round(float(mv[i]), 4), "at_before": V1[i].round(4).tolist(), "at_after": V[i].round(4).tolist(),
                       "first_pass_bone": str(np.array(nnames)[W1[i].argmax()])}

    # 4-6. the final weights on the fitted mesh
    nnames, col, W, wr = final_weights(V)
    rep |= wr

    # 7. every vertex weighted, 4 influences, sum 1
    unw = W.sum(1) < 1e-6
    rep["unweighted_filled"] = int(unw.sum())
    if unw.any():
        kd = KDTree(int((~unw).sum()))
        ids = np.nonzero(~unw)[0]
        for j, i in enumerate(ids):
            kd.insert(V[i], j)
        kd.balance()
        for i in np.nonzero(unw)[0]:
            W[i] = W[ids[kd.find(V[i])[1]]]
    order = np.argsort(-W, axis=1)
    W[np.arange(len(W))[:, None], order[:, 4:]] = 0
    W /= W.sum(1, keepdims=True)
    set_weights(new, nnames, W)

    name = old.name
    bpy.data.objects.remove(old)
    new.name = name
    new.data.name = name
    am = new.modifiers.new("Armature", "ARMATURE")
    am.object = arm
    new.parent = arm
    new.matrix_parent_inverse = arm.matrix_world.inverted()
    arm.data.pose_position = "POSE"
    export(out_glb)
    rep["out"] = out_glb
    rep["actions"] = sorted(a.name for a in bpy.data.actions)
    Path(rep_p).write_text(json.dumps(rep, indent=1, default=float))
    print("RIG", json.dumps({k: rep[k] for k in ("fit", "hitbox_fit", "arm_tube", "skirt", "rigid", "unweighted_filled")}, default=float))


def render() -> None:
    src, out = A[1], Path(A[2])
    px = int(A[3]) if len(A) > 3 else 512
    clip = A[4] if len(A) > 4 else "REST"
    frame = float(A[5]) if len(A) > 5 else None
    out.mkdir(parents=True, exist_ok=True)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=src)
    sc = bpy.context.scene
    arm = next((o for o in sc.objects if o.type == "ARMATURE"), None)
    if arm:
        if clip == "REST":
            arm.data.pose_position = "REST"
        else:
            act = bpy.data.actions[clip]
            arm.animation_data_create().action = act
            lo, hi = act.frame_range
            f = frame if frame is not None else (lo + hi) / 2
            sc.frame_set(int(f), subframe=f - int(f))
    ms = [o for o in sc.objects if o.type == "MESH" and len(o.data.vertices) > 100]
    for o in sc.objects:
        if o.type == "MESH" and o not in ms:
            o.hide_render = True
    pts = np.concatenate([world_verts(o) for o in ms])
    lo, hi = pts.min(0), pts.max(0)
    ctr = (lo + hi) / 2
    L = float(max(hi[2] - lo[2], hi[0] - lo[0], hi[1] - lo[1]))
    for o in ms:
        for mat in o.data.materials:
            if mat and mat.use_nodes:
                img = next((n for n in mat.node_tree.nodes if n.type == "TEX_IMAGE" and "normal" not in n.image.name.lower()), None)
                if img:
                    mat.node_tree.nodes.active = img
    sc.render.engine = "BLENDER_WORKBENCH"
    sh = sc.display.shading
    sh.light, sh.color_type, sh.show_specular_highlight, sh.show_object_outline = "FLAT", "TEXTURE", False, False
    sc.view_settings.view_transform = "Standard"
    sc.render.film_transparent = True
    sc.render.filter_size = 0.0
    sc.render.image_settings.color_mode = "RGBA"
    sc.render.resolution_x = sc.render.resolution_y = px
    cd = bpy.data.cameras.new("c")
    cam = bpy.data.objects.new("c", cd)
    sc.collection.objects.link(cam)
    sc.camera = cam
    cd.type, cd.ortho_scale = "ORTHO", 1.1 * L
    views = {"front": ((math.pi / 2, 0, 0), (0, -3 * L, 0)), "right": ((math.pi / 2, 0, math.pi / 2), (3 * L, 0, 0)),
             "back": ((math.pi / 2, 0, math.pi), (0, 3 * L, 0)), "left": ((math.pi / 2, 0, -math.pi / 2), (-3 * L, 0, 0))}
    for v, (e, off) in views.items():
        cam.rotation_euler = e
        cam.location = Vector(ctr) + Vector(off)
        sc.render.filepath = str(out / f"{v}.png")
        bpy.ops.render.render(write_still=True)
    (out / "frame.json").write_text(json.dumps({"ctr": ctr.tolist(), "L": L, "ortho_scale": 1.1 * L, "px": px,
                                                "bbox": [lo.tolist(), hi.tolist()], "clip": clip}))
    print("RENDER", out)


{"rig": rig, "cut": rig, "render": render}[MODE]()
