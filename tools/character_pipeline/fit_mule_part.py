# exec'd by fit_vehicle.py for part == "mule": scale to the stand-in mule, then cut the legs off at the hip plane.
import bmesh

x_half = MULE["x"]; y_lo, y_hi = -MULE["y"][0], -MULE["y"][1]      # Blender y: tail .. head
z_hi = MULE["z"][1]
W = V.copy()
# ground: the feet; scale per axis to the stand-in's bbox (hint "uniform": keep proportions, size by height)
W[:, 2] -= W[:, 2].min()
sx, sy, sz = (2 * x_half) / np.ptp(W[:, 0]), (y_hi - y_lo) / np.ptp(W[:, 1]), z_hi / np.ptp(W[:, 2])
uniform = bool(hints.get("uniform"))
if uniform:
    sx = sy = sz = sz
if hints.get("x_like_y"):       # the donkey's width (ears, harness) is not the stand-in box's: keep its proportions to the length
    sx = sy
W[:, 0] = (W[:, 0] - (W[:, 0].min() + W[:, 0].max()) / 2) * sx
if uniform:   # centre on the stand-in's length; the hitch end is the install lane's to move
    W[:, 1] = (W[:, 1] - (W[:, 1].min() + W[:, 1].max()) / 2) * sy + (y_lo + y_hi) / 2
else:
    W[:, 1] = (W[:, 1] - W[:, 1].min()) * sy + y_lo
W[:, 2] *= sz
setv(W)
ext = np.ptp(W, axis=0)
checks["scale_xyz"] = [round(float(sx), 3), round(float(sy), 3), round(float(sz), 3)]
tgt = np.array([2 * x_half, y_hi - y_lo, z_hi])
gate("size", bool(abs(ext[2] - tgt[2]) / tgt[2] < 0.05) if uniform else bool(np.all(np.abs(ext[1:] - tgt[1:]) / tgt[1:] < 0.05)), size_m=ext.round(3).tolist(), target_m=tgt.round(3).tolist(),
     width_vs_stand_in_pct=round(float(ext[0] / tgt[0] * 100 - 100), 1))   # length and height are gated; width: ears + harness, reported
gate("feet_on_ground", abs(float(W[:, 2].min())) < 0.02, lowest_z=round(float(W[:, 2].min()), 4))

def surface_points(n=250000):
    me.calc_loop_triangles()
    tri = np.empty(len(me.loop_triangles) * 3, dtype=np.int64)
    me.loop_triangles.foreach_get("vertices", tri)
    tri = tri.reshape(-1, 3)
    v = verts()
    a, b, c = v[tri[:, 0]], v[tri[:, 1]], v[tri[:, 2]]
    area = np.linalg.norm(np.cross(b - a, c - a), axis=1) / 2
    rng = np.random.default_rng(1)
    i = rng.choice(len(tri), n, p=area / area.sum())
    r1, r2 = rng.random(n), rng.random(n)
    f = r1 + r2 > 1
    r1[f], r2[f] = 1 - r1[f], 1 - r2[f]
    return a[i] + r1[:, None] * (b[i] - a[i]) + r2[:, None] * (c[i] - a[i])


def components(Q, cell=0.012):
    """Connected clusters of 2D points on a grid (8-neighbour): list of cell counts and centres."""
    cells = {}
    for q in np.floor(Q[:, :2] / cell).astype(int):
        cells[tuple(q)] = cells.get(tuple(q), 0) + 1
    cells = {k: v for k, v in cells.items() if v >= 2}
    seen, out = set(), []
    for k in cells:
        if k in seen:
            continue
        stack, comp = [k], []
        seen.add(k)
        while stack:
            c = stack.pop(); comp.append(c)
            for dx in (-1, 0, 1):
                for dy in (-1, 0, 1):
                    nb = (c[0] + dx, c[1] + dy)
                    if nb in cells and nb not in seen:
                        seen.add(nb); stack.append(nb)
        out.append((len(comp), (np.mean([c[0] for c in comp]) + 0.5) * cell, (np.mean([c[1] for c in comp]) + 0.5) * cell))
    return out


# the cut: the highest slab where the body has split into four legs (the belly hangs below the stand-in's hip height)
if "cut_z" in hints:
    cut = hints["cut_z"]
else:
    P_ = surface_points()
    cut = None
    for zc in np.arange(1.15, 0.5, -0.01):
        comps = [c for c in components(P_[np.abs(P_[:, 2] - zc) < 0.008]) if c[0] >= 6]
        if len(comps) >= 4:
            cut = round(float(zc - 0.03), 3)
            notes["leg_split_at_z"] = round(float(zc), 3)
            break
    cut = cut or MULE_LEG_HIPS[0][2]


def clone(nm):
    o = ob.copy(); o.data = ob.data.copy(); o.name = nm
    bpy.context.scene.collection.objects.link(o)
    return o


def bisect_keep(o, keep_above):
    bpy.ops.object.select_all(action="DESELECT")
    o.select_set(True)
    bpy.context.view_layer.objects.active = o
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.bisect(plane_co=(0, 0, cut), plane_no=(0, 0, 1), use_fill=True, clear_inner=keep_above is True, clear_outer=keep_above is False)
    bpy.ops.object.mode_set(mode="OBJECT")


def fix_cap_uv(o):
    """The fill faces have no UV: give each the texel of a neighbouring vertex's first non-cap loop (one flat colour)."""
    m = o.data
    uvl = m.uv_layers.active
    capv = {v.index for v in m.vertices if abs(v.co.z - cut) < 1e-4}
    keep = {}
    for poly in m.polygons:
        if not all(vi in capv for vi in poly.vertices):
            for li in poly.loop_indices:
                keep.setdefault(m.loops[li].vertex_index, tuple(uvl.data[li].uv))
    for poly in m.polygons:
        if all(vi in capv for vi in poly.vertices):
            for li in poly.loop_indices:
                uvl.data[li].uv = keep.get(m.loops[li].vertex_index, (0.5, 0.5))


upper = clone(name + "_body")
bisect_keep(upper, True)       # keeps z >= cut
lower = clone(name + "_lower")
bisect_keep(lower, False)      # keeps z <= cut
bpy.data.objects.remove(ob)
fix_cap_uv(upper); fix_cap_uv(lower)
# split the lower part into loose pieces
bpy.ops.object.select_all(action="DESELECT")
lower.select_set(True)
bpy.context.view_layer.objects.active = lower
bpy.ops.object.mode_set(mode="EDIT")
bpy.ops.mesh.select_all(action="SELECT")
bpy.ops.mesh.separate(type="LOOSE")
bpy.ops.object.mode_set(mode="OBJECT")
pieces = [o for o in bpy.context.scene.objects if o.type == "MESH" and o.name.startswith(name + "_lower")]
info = []
for o in pieces:
    P = np.array([(o.matrix_world @ v.co)[:] for v in o.data.vertices])
    capc = P[np.abs(P[:, 2] - cut) < 1e-4]
    info.append({"obj": o, "n": len(P), "top": capc.mean(0) if len(capc) else None, "h": float(P[:, 2].max() - P[:, 2].min())})
legs, spare = [None] * 4, []
cand = [i for i in info if i["top"] is not None and i["h"] > 0.3]
for k, hip in enumerate(MULE_LEG_HIPS):
    free = [i for i in cand if all(i is not l for l in legs if l)]
    if free:
        best = min(free, key=lambda i: np.linalg.norm(i["top"][:2] - np.array(hip[:2])))
        legs[k] = best
spare = [i for i in info if all(i is not l for l in legs if l)]
checks["legs_found"] = sum(1 for l in legs if l)
gate("four_legs", checks["legs_found"] == 4)
# pieces that are not legs (a tail tip, a hoof speck) go back into the body
for i in spare:
    i["obj"].select_set(True)
bpy.ops.object.select_all(action="DESELECT")
for i in spare:
    i["obj"].select_set(True)
upper.select_set(True)
bpy.context.view_layer.objects.active = upper
if spare:
    bpy.ops.object.join()
body = bpy.context.view_layer.objects.active
body.name = name + "_body"
bm_ = body.data
leg_objs, pivots = [], []
for k, l in enumerate(legs):
    if not l:
        continue
    o = l["obj"]
    top = l["top"].copy()
    for v in o.data.vertices:
        v.co -= Vector(top)
    o.location = (0, 0, 0)
    o.name = f"{name}_leg{k}"
    pivots.append([round(float(a), 4) for a in top])
    leg_objs.append(o)
body_glb = out_dir / f"{name}_body.glb"
export(body_glb, [body])
leg_files = []
for o in leg_objs:
    f = out_dir / f"{o.name}.glb"
    export(f, [o]); leg_files.append(f.name)
notes["cut_z"] = cut
notes["leg_pivots_blender_xyz"] = pivots
notes["stand_in_hips_blender_xyz"] = [list(h) for h in MULE_LEG_HIPS]
notes["leg_files"] = leg_files
notes["pivot_off_cm"] = [round(float(np.linalg.norm(np.array(p) - np.array(h))) * 100, 1) for p, h in zip(pivots, MULE_LEG_HIPS)]
notes["leg_lengths_m"] = [round(float(cut - 0.0), 3)]
notes["cut_vs_stand_in_hip_z_cm"] = round((cut - MULE_LEG_HIPS[0][2]) * 100, 1)
# total tris = body + legs
body_t = sum(len(p.vertices) - 2 for p in body.data.polygons)
leg_t = [sum(len(p.vertices) - 2 for p in o.data.polygons) for o in leg_objs]
checks["tris_body"], checks["tris_legs"] = body_t, leg_t
# re-assemble everything in the body frame for the checks, the sheet and the glb of the whole mule
for o, top in zip(leg_objs, pivots):
    o.location = Vector(top)
bpy.context.view_layer.update()
allv = [np.array([(o.matrix_world @ v.co)[:] for v in o.data.vertices]) for o in [body] + leg_objs]
Wall = np.concatenate(allv)
checks["feet_z_after_cut"] = round(float(Wall[:, 2].min()), 4)
bpy.ops.object.select_all(action="DESELECT")
for o in [body] + leg_objs:
    o.select_set(True)
bpy.context.view_layer.objects.active = body
tri_total = body_t + sum(leg_t)
export(out_dir / f"{name}.glb", [body] + leg_objs)   # the assembled mule, for the sheet and a quick look
me = body.data
ob = body
for o in leg_objs:   # sheet: join into the body so the view code sees one mesh
    pass
bpy.ops.object.join()
ob = bpy.context.view_layer.objects.active
me = ob.data
tris_of = lambda: tri_total   # the budget covers all parts
L = float(np.ptp(Wall, axis=0).max())
