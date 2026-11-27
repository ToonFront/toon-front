"""Blender headless: a clean hero-vehicle mesh -> a game-ready GLB in the kit's convention, with its fit checks.

usage: blender -b --factory-startup --python fit_vehicle.py -- <clean.glb> <out_dir> <name> [hints.json]
Writes <out_dir>/<name>.glb (+ <name>_leg<i>.glb and <name>_body.glb for a mule), <name>_fit.json and views/*.png
(markers as spheres). Never reads a game file; the stand-in numbers below are copied from the kit
(tools/world_kit/vehicles.py, scripts/vehicles/mule_cart.gd), game frame (-Z forward, +Y up) -> Blender (+Y forward, +Z up):
  game (x, y, z) -> Blender (x, -z, y)
Each part is oriented (hint rot_z, degrees), warped piecewise-linearly per axis through landmarks found in the mesh,
and exported with its markers as empties. A hint file per name: rot_z, and part-specific keys (see PARTS below).
"""
import json
import math
import sys
from pathlib import Path

import bpy
import numpy as np
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

argv = sys.argv[sys.argv.index("--") + 1:]
src, out_dir, name = Path(argv[0]).resolve(), Path(argv[1]).resolve(), argv[2]
hints = (json.loads(Path(argv[3]).read_text()) if len(argv) > 3 and Path(argv[3]).exists() else {}).get(name, {})
part = name.split("_", 1)[1]
TRIS_MAX = {"cart": 6000, "wheel": 1200, "mule": 8000, "wagon": 9000, "longboat": 6000}[part]
out_dir.mkdir(parents=True, exist_ok=True)

# ---- stand-in numbers (Blender frame)
WHEEL_R, WHEEL_W = 0.49, 0.18                       # cart_wheel.glb: 0.965 x 0.99 across, 0.18 wide
CART_X, CART_Y, CART_Z = 0.72, (-1.72, 0.50), (0.43, 1.26)   # axle ends; bed rear..front(+ a 0.2 m shaft stub); axle bottom..bed top
AXLE = (-0.85, 0.48)                                # wheel hub y, z (game z 0.85, y 0.48)
SEATS = {"Seat0": (0.0, -0.05, 0.95), "Seat1": (-0.42, -1.0, 0.85), "Seat2": (0.42, -1.0, 0.85)}
MULE = {"x": 0.30, "y": (-0.841, -3.09), "z": (0.0, 2.319)}   # half width, game z range (negated below), ground..ear tips
MULE_LEG_HIPS = [(-0.22, 1.25, 1.02), (0.22, 1.25, 1.02), (-0.22, 2.05, 1.02), (0.22, 2.05, 1.02)]  # Blender x, y, z (hind, hind, fore, fore)

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=str(src), merge_vertices=True)
meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]
bpy.ops.object.select_all(action="DESELECT")
for o in meshes:
    o.select_set(True)
bpy.context.view_layer.objects.active = meshes[0]
if len(meshes) > 1:
    bpy.ops.object.join()
ob = bpy.context.view_layer.objects.active
bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
for o in [o for o in bpy.context.scene.objects if o is not ob]:
    bpy.data.objects.remove(o)
ob.name = name
me = ob.data
checks, notes = {}, {}


def verts():
    v = np.empty(len(me.vertices) * 3)
    me.vertices.foreach_get("co", v)
    return v.reshape(-1, 3)


def setv(V):
    me.vertices.foreach_set("co", np.ascontiguousarray(V, dtype=np.float32).ravel())
    me.update()


def interp(x, src_m, dst_m):
    """Piecewise-linear map through the landmarks; beyond the ends the end segments' slope continues."""
    s, d = np.asarray(src_m, float), np.asarray(dst_m, float)
    o = np.argsort(s)
    s, d = s[o], d[o]
    y = np.interp(x, s, d)
    lo, hi = x < s[0], x > s[-1]
    y[lo] = d[0] + (x[lo] - s[0]) * (d[1] - d[0]) / (s[1] - s[0])
    y[hi] = d[-1] + (x[hi] - s[-1]) * (d[-1] - d[-2]) / (s[-1] - s[-2])
    return y


def rotz(V, deg):
    a = math.radians(deg)
    R = np.array([[math.cos(a), -math.sin(a), 0], [math.sin(a), math.cos(a), 0], [0, 0, 1]])
    return V @ R.T


def bvh():
    me.update()
    return BVHTree.FromObject(ob, bpy.context.evaluated_depsgraph_get())


def drop(tree, x, y, top):
    """First hit of a ray straight down from above: (point, normal) or None."""
    hit = tree.ray_cast(Vector((x, y, top)), Vector((0, 0, -1)), 50.0)
    return (np.array(hit[0]), np.array(hit[1])) if hit[0] is not None else None


def flatness(tree, p, r=0.08, n=12):
    """Spread (max-min) of the surface height around p, and the normal's z at p, from rays dropped from 0.5 m above."""
    zs = []
    for i in range(n):
        a = 2 * math.pi * i / n
        h = tree.ray_cast(Vector((p[0] + r * math.cos(a), p[1] + r * math.sin(a), p[2] + 0.5)), Vector((0, 0, -1)), 2.0)
        if h[0] is not None:
            zs.append(h[0][2])
    return (max(zs) - min(zs)) if zs else 9.0


def texel_near(P):
    """The UV of the loop nearest to point P (Blender frame), to colour added geometry from the model's own texture."""
    uvl = me.uv_layers.active
    best, bd = (0.5, 0.5), 9e9
    co = verts()
    d = np.linalg.norm(co - np.asarray(P), axis=1)
    vi = int(np.argmin(d))
    for poly in me.polygons:
        if vi in poly.vertices:
            for li in poly.loop_indices:
                if me.loops[li].vertex_index == vi:
                    return tuple(uvl.data[li].uv)
    return best


def carve_and_floor(box, floor_z, uv_at):
    """Delete the faces whose centre is inside box (x0,x1,y0,y1,z_above) and lay a flat floor quad at floor_z over it."""
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(me)
    x0, x1, y0, y1, za = box
    dele = [f for f in bm.faces if x0 <= f.calc_center_median().x <= x1 and y0 <= f.calc_center_median().y <= y1 and f.calc_center_median().z > za]
    bmesh.ops.delete(bm, geom=dele, context="FACES")
    vs = [bm.verts.new(c) for c in ((x0, y0, floor_z), (x1, y0, floor_z), (x1, y1, floor_z), (x0, y1, floor_z))]
    f = bm.faces.new(vs)
    f.normal_update()
    if f.normal.z < 0:
        f.normal_flip()
    uvl = bm.loops.layers.uv.active
    for l in f.loops:
        l[uvl].uv = uv_at
    bm.to_mesh(me)
    bm.free()
    me.update()
    return len(dele)


def tris_of():
    return sum(len(p.vertices) - 2 for p in me.polygons)


def empty(nm, at, parent=None):
    e = bpy.data.objects.new(nm, None)
    e.empty_display_size = 0.05
    e.location = Vector(at)
    bpy.context.scene.collection.objects.link(e)
    return e


def export(path, objs):
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.ops.export_scene.gltf(filepath=str(path), export_format="GLB", use_selection=True, export_apply=True, export_yup=True,
                              export_image_format="JPEG", export_jpeg_quality=90)


def node_roundtrip(path, expect):
    """Max abs error (m) of the exported nodes' translations against the Blender-frame positions given."""
    b = path.read_bytes()
    j = json.loads(b[20:20 + int.from_bytes(b[12:16], "little")])
    node = {n["name"]: n.get("translation", [0, 0, 0]) for n in j["nodes"]}
    return max(max(abs(node[k][0] - p[0]), abs(node[k][1] - p[2]), abs(node[k][2] + p[1])) for k, p in expect.items())


if hints.get("albedo_png"):    # Lab-recoloured albedo from colour_gate.recolour (hero_vehicles.py recolour), same size as the embedded one
    for mat in me.materials:
        img = next((n.image for n in mat.node_tree.nodes if n.type == "TEX_IMAGE" and "normal" not in n.image.name.lower()), None) if mat.use_nodes else None
        if img:
            new = bpy.data.images.load(str(Path(hints["albedo_png"]).resolve()))
            assert tuple(new.size) == tuple(img.size), (new.size, img.size)
            px = np.empty(len(new.pixels), dtype=np.float32)
            new.pixels.foreach_get(px)
            img.pixels.foreach_set(px)
            img.pack()
            notes["albedo_png"] = hints["albedo_png"]
if hints.get("albedo_gain"):
    for mat in me.materials:
        img = next((n.image for n in mat.node_tree.nodes if n.type == "TEX_IMAGE" and "normal" not in n.image.name.lower()), None) if mat.use_nodes else None
        if img:
            px = np.empty(len(img.pixels), dtype=np.float32)
            img.pixels.foreach_get(px)
            px = px.reshape(-1, 4)
            px[:, :3] = np.clip(px[:, :3] * hints["albedo_gain"], 0, 1)
            img.pixels.foreach_set(px.ravel())
            img.pack()
            notes["albedo_gain"] = hints["albedo_gain"]
V = rotz(verts(), hints.get("rot_z", 0.0))
markers = {}
extra_files = {}
gate_names = []


def gate(k, ok, **vals):
    checks.update(vals)
    checks[k] = "PASS" if ok else "FAIL"
    gate_names.append(k)


# ===================================================================== wheel
if part == "wheel":
    c = V - V.mean(0)
    axis = np.linalg.svd(c[np.random.default_rng(1).choice(len(c), min(len(c), 60000), replace=False)], full_matrices=False)[2][2]
    if axis[0] < 0:
        axis = -axis
    tilt = min(math.degrees(math.acos(min(1.0, abs(axis[i])))) for i in range(3))   # off the nearest cardinal axis: the raw wheel's lean
    # rotate the fitted axis onto +X (Rodrigues)
    v = np.cross(axis, [1.0, 0, 0]); s = np.linalg.norm(v); cth = axis @ [1.0, 0, 0]
    if s > 1e-9:
        K = np.array([[0, -v[2], v[1]], [v[2], 0, -v[0]], [-v[1], v[0], 0]])
        R = np.eye(3) + K + K @ K * ((1 - cth) / s ** 2)
        V = V @ R.T
    # the rim is the widest ring in y,z: centre on the bbox of the YZ plane, centre the hub along X by the bbox
    ctr = np.array([(V[:, 0].min() + V[:, 0].max()) / 2, (V[:, 1].min() + V[:, 1].max()) / 2, (V[:, 2].min() + V[:, 2].max()) / 2])
    V = V - ctr
    V[:, 1] *= WHEEL_R / (np.ptp(V[:, 1]) / 2)   # also rounds a slightly oval rim
    V[:, 2] *= WHEEL_R / (np.ptp(V[:, 2]) / 2)
    V[:, 0] *= WHEEL_W / np.ptp(V[:, 0])
    setv(V)
    r = (np.ptp(V[:, 1]) + np.ptp(V[:, 2])) / 4
    gate("radius", abs(r - WHEEL_R) / WHEEL_R < 0.05, radius_m=round(float(r), 4), stand_in_radius_m=WHEEL_R, tilt_before_deg=round(tilt, 2))
    gate("width", abs(np.ptp(V[:, 0]) - WHEEL_W) / WHEEL_W < 0.05, width_m=round(float(np.ptp(V[:, 0])), 4), stand_in_width_m=WHEEL_W)
    gate("hub_centred", all(abs((V[:, i].min() + V[:, i].max()) / 2) < 0.01 for i in range(3)),
         hub_offset_m=round(float(np.linalg.norm([(V[:, i].min() + V[:, i].max()) / 2 for i in range(3)])), 4))
    gate("axis_on_x", abs(np.ptp(V[:, 0]) - WHEEL_W) < 0.01 and np.ptp(V[:, 1]) > 0.9 and np.ptp(V[:, 2]) > 0.9)
    L = 1.0

# ===================================================================== cart
elif part == "cart":
    xm = np.abs(V[:, 0]).max()
    zmin, zmax = V[:, 2].min(), V[:, 2].max()
    # stub detection: outermost vertices (the axle ends), low down, clustered along y; the rear cluster is the axle
    low = (np.abs(V[:, 0]) > hints.get("stub_x_share", 0.93) * xm) & (V[:, 2] < zmin + hints.get("stub_z_share", 0.45) * (zmax - zmin))
    S = V[low]
    stub = None
    if len(S) > 30:
        ys = np.sort(S[:, 1])
        gap = np.argmax(np.diff(ys))
        split = (ys[gap] + ys[gap + 1]) / 2
        groups = [S[S[:, 1] < split], S[S[:, 1] >= split]]
        groups = [g for g in groups if len(g) > 10]
        g = groups[0] if hints.get("rear_axle", "low_y") == "low_y" else groups[-1]
        stub = (float((g[:, 1].min() + g[:, 1].max()) / 2), float((g[:, 2].min() + g[:, 2].max()) / 2), len(groups))
    notes["stub_found"] = stub
    ymin, ymax = V[:, 1].min(), V[:, 1].max()
    x = V[:, 0] * (CART_X / xm)
    ymap_s = [ymin, ymax]; ymap_d = [CART_Y[0], CART_Y[1]]
    if stub is not None:
        ymap_s.insert(1, stub[0]); ymap_d.insert(1, AXLE[0])
    if "seat0_cushion_y" in hints:   # raw (oriented, unscaled) y of the driver cushion's centre -> Seat0's y
        ymap_s.append(hints["seat0_cushion_y"]); ymap_d.append(SEATS["Seat0"][1])
        o_ = np.argsort(ymap_s); ymap_s = [ymap_s[i] for i in o_]; ymap_d = [ymap_d[i] for i in o_]
    y = interp(V[:, 1], ymap_s, ymap_d)
    W = np.stack([x, y, V[:, 2]], 1)
    setv(W)
    if "carve" in hints:          # the smuggler's cargo and tarp cover the shooters' seats: take it out and lay a deck
        cv = hints["carve"]
        uvf = texel_near(tuple(cv.get("texel_at", (0.0, cv["y"][0] + 0.2, cv["floor_z"]))))
        notes["carved_faces"] = carve_and_floor((-cv["x"], cv["x"], cv["y"][0], cv["y"][1], cv["above"]), cv["floor_z"], uvf)
        W = verts()
    tree = bvh()
    for xx in (0.0, 0.42):
        notes[f"profile_x{xx}"] = [[round(float(yy), 2), (round(float(h[0][2]), 2) if (h := drop(tree, xx, yy, 3.0)) is not None else None)] for yy in np.arange(-1.7, 0.51, 0.1)]
    hit = {k: drop(tree, p[0], p[1], 3.0) for k, p in SEATS.items()}
    zs = {k: float(h[0][2]) for k, h in hit.items()}
    zmin = float(W[:, 2].min()); zmax = float(W[:, 2].max())
    zsrc = [zmin, zs["Seat1"], zmax]; zdst = [CART_Z[0], SEATS["Seat1"][2], CART_Z[1]]
    if stub is not None and zsrc[0] + 0.02 < stub[1] < zs["Seat1"] - 0.02:
        zsrc.insert(1, stub[1]); zdst.insert(1, AXLE[1])
    if zs["Seat0"] > zs["Seat1"] + 0.03 and zs["Seat0"] < zmax - 0.02:
        zsrc.insert(-1, zs["Seat0"]); zdst.insert(-1, SEATS["Seat0"][2])
    W[:, 2] = interp(W[:, 2], zsrc, zdst)
    setv(W)
    tree = bvh()
    notes["z_landmarks"] = [[round(float(a), 3), round(float(b), 3)] for a, b in zip(zsrc, zdst)]
    notes["y_landmarks"] = [[round(float(a), 3), round(float(b), 3)] for a, b in zip(ymap_s, ymap_d)]
    if hints.get("synth_axle"):   # no real axle ends on this hero: add the stand-in's axle (a plain bar, the hero's own dark texel)
        import bmesh
        bm = bmesh.new(); bm.from_mesh(me)
        res = bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=10, radius1=0.05, radius2=0.05, depth=2 * CART_X,
                                    matrix=Matrix.Translation((0, AXLE[0], AXLE[1])) @ Matrix.Rotation(math.pi / 2, 4, "Y"))
        uvl = bm.loops.layers.uv.active
        uvd = texel_near((0.0, AXLE[0], AXLE[1] - 0.1))
        for f in {f for v in res["verts"] for f in v.link_faces}:
            for l in f.loops:
                l[uvl].uv = uvd
        bm.to_mesh(me); bm.free(); me.update()
        W = verts()
    ext = np.ptp(W, axis=0)
    tgt = np.array([2 * CART_X, CART_Y[1] - CART_Y[0], CART_Z[1] - CART_Z[0]])
    gate("size", bool(np.all(np.abs(ext - tgt) / tgt < 0.05)), size_m=ext.round(3).tolist(), target_m=tgt.round(3).tolist())
    # axle stubs: re-detect on the warped mesh
    lowW = (np.abs(W[:, 0]) > 0.93 * CART_X) & (W[:, 2] < CART_Z[0] + 0.45 * (CART_Z[1] - CART_Z[0]))
    if lowW.sum() > 10:
        Sw = W[lowW]
        near = Sw[np.abs(Sw[:, 1] - AXLE[0]) < 0.25]
        if len(near) > 5:
            c = np.array([(near[:, 1].min() + near[:, 1].max()) / 2, (near[:, 2].min() + near[:, 2].max()) / 2])
            checks["axle_stub_centre_yz"] = c.round(3).tolist()
            gate("axle", float(np.linalg.norm(c - np.array(AXLE))) < 0.05, axle_off_cm=round(float(np.linalg.norm(c - np.array(AXLE))) * 100, 1))
        else:
            gate("axle", False, axle_off_cm="no stub near the wheel centre")
    else:
        gate("axle", False, axle_off_cm="no stub")
    # seats
    worst = 0.0
    for k, p in SEATS.items():
        h = drop(tree, p[0], p[1], 3.0)
        pos = np.array([p[0], p[1], float(h[0][2])]) if h is not None else np.array(p)
        d = float(np.linalg.norm(pos - np.array(p)))
        # the brief's own test: a ray from 0.5 m above the marker hits the mesh within 15 cm of the marker
        r = tree.ray_cast(Vector((p[0], p[1], p[2] + 0.5)), Vector((0, 0, -1)), 5.0)
        dd = (r[0] - Vector(p)).length if r[0] is not None else 9.0
        checks[f"{k}_ray_cm"] = round(dd * 100, 1)
        checks[f"{k}_spread_cm"] = round(flatness(tree, np.array(p)) * 100, 1)
        worst = max(worst, dd)
        markers[k] = p
    gate("seats", worst < 0.15, seats_worst_cm=round(worst * 100, 1))
    gate("ground", W[:, 2].min() > -0.02, lowest_z=round(float(W[:, 2].min()), 3))
    L = max(ext)

# ===================================================================== wagon
elif part == "wagon":
    L_T = hints.get("length", 2.83)    # 1.4 x the cart bed's 2.02 m
    ymin, ymax = V[:, 1].min(), V[:, 1].max()
    s = L_T / (ymax - ymin)
    W = V * s
    W[:, 0] -= (W[:, 0].min() + W[:, 0].max()) / 2
    W[:, 1] -= W[:, 1].min() + hints.get("y_rear", 1.8)  # rear end at -y_rear... shifted below
    W[:, 2] -= W[:, 2].min() - 0.0
    setv(W)
    tree = bvh()
    ext = np.ptp(W, axis=0)
    cands = hints.get("seats_xy", {"Seat0": (0.0, 0.5), "Seat1": (-0.4, -0.4), "Seat2": (0.4, -0.4), "Seat3": (0.0, -1.0)})
    worst = 0.0
    for k, (sx, sy) in cands.items():
        h = drop(tree, sx, sy, W[:, 2].max() + 1.0)
        p = np.array([sx, sy, float(h[0][2])])
        r = tree.ray_cast(Vector((p[0], p[1], p[2] + 0.5)), Vector((0, 0, -1)), 5.0)
        dd = (r[0] - Vector(p)).length if r[0] is not None else 9.0
        checks[f"{k}_ray_cm"] = round(dd * 100, 1); checks[f"{k}_normal_z"] = round(float(h[1][2]), 2)
        checks[f"{k}_spread_cm"] = round(flatness(tree, p) * 100, 1)
        worst = max(worst, dd)
        markers[k] = tuple(float(a) for a in p)
    gate("seats", worst < 0.15, seats_worst_cm=round(worst * 100, 1))
    gate("size", abs(ext[1] - L_T) / L_T < 0.05, size_m=ext.round(3).tolist(), target_length_m=L_T)
    gate("ground", W[:, 2].min() > -0.02, lowest_z=round(float(W[:, 2].min()), 3))
    L = max(ext)

# ===================================================================== longboat
elif part == "longboat":
    L_T = 6.5
    ymin, ymax = V[:, 1].min(), V[:, 1].max()
    s = L_T / (ymax - ymin)
    W = V * s
    W[:, 0] -= (W[:, 0].min() + W[:, 0].max()) / 2
    W[:, 1] -= (W[:, 1].min() + W[:, 1].max()) / 2
    # waterline: the hull's rim (gunwale) sits at z=0.55 above it; the keel hangs below. waterline z = 0
    wl = hints.get("waterline_share", 0.62)         # share of the hull height, from the keel, where the water stands
    side = np.abs(W[:, 0]) > 0.6 * W[:, 0].max()                       # the gunwale rim: the hull's sides, not the bow gun
    hull_h = float(W[side, 2].max() - W[:, 2].min())
    notes["hull_height_m"] = round(hull_h, 3)
    W[:, 2] -= W[:, 2].min() + wl * hull_h
    setv(W)
    tree = bvh()
    ext = np.ptp(W, axis=0)
    gate("size", abs(ext[1] - L_T) / L_T < 0.05, size_m=ext.round(3).tolist(), target_length_m=L_T)
    # bow: the gun end (hint bow_sign +1 = +Y). Muzzle = the foremost 8 cm of the barrel part (the gun is on the centre line)
    bs = hints.get("bow_sign", 1.0)
    bow_y = W[:, 1].max() if bs > 0 else W[:, 1].min()
    near_gun = W[(np.abs(W[:, 0]) < 0.3) & (W[:, 2] > W[:, 2].max() - 0.45) & ((W[:, 1] - bow_y) * bs > -hints.get("gun_zone", 1.1))]
    muzzle = np.array([0.0, float(near_gun[:, 1].max() if bs > 0 else near_gun[:, 1].min()), float(np.median(near_gun[:, 2]))]) if len(near_gun) else None
    notes["gun_vertices"] = int(len(near_gun))
    if muzzle is not None:
        markers["MuzzlePoint"] = tuple(muzzle)
    benches = hints.get("bench_y", [1.9, 0.7, -0.5, -1.7])
    stern_sign = -bs
    # Seat0 at the stern, Seat1..3 on benches toward the bow; each placed on the hull's floor/thwart under a drop ray
    seat_y = [stern_sign * 2.4] + [stern_sign * (2.4 - (i + 1) * hints.get("bench_step", 1.25)) for i in range(3)]
    if "seat_y" in hints:      # explicit thwart centres (Blender y, stern first)
        seat_y = hints["seat_y"]
    worst = 0.0
    for i, sy in enumerate(seat_y):
        h = drop(tree, 0.0, sy, W[:, 2].max() + 1.0)
        p = np.array([0.0, sy, float(h[0][2])])
        r = tree.ray_cast(Vector((p[0], p[1], p[2] + 0.5)), Vector((0, 0, -1)), 5.0)
        dd = (r[0] - Vector(p)).length if r[0] is not None else 9.0
        checks[f"Seat{i}_ray_cm"] = round(dd * 100, 1); checks[f"Seat{i}_spread_cm"] = round(flatness(tree, p) * 100, 1)
        worst = max(worst, dd)
        markers[f"Seat{i}"] = tuple(float(a) for a in p)
    gate("seats", worst < 0.15, seats_worst_cm=round(worst * 100, 1))
    gate("muzzle", muzzle is not None, muzzle_bow_dist_m=round(float(abs(bow_y - muzzle[1])), 3) if muzzle is not None else None)
    markers["Waterline"] = (0.0, 0.0, 0.0)
    L = max(ext)

# ===================================================================== mule
elif part == "mule":
    exec(open(Path(__file__).with_name("fit_mule_part.py")).read())

# ---- final: tris, markers, export, sheet
tris = tris_of()
gate("tris", tris <= TRIS_MAX, tris=tris, tris_budget=TRIS_MAX)
if part != "mule":
    objs = [ob] + [empty(k, (p[0], p[1], p[2])) for k, p in markers.items()]
    glb = out_dir / f"{name}.glb"
    export(glb, objs)
    rt = node_roundtrip(glb, {k: p for k, p in markers.items()}) if markers else 0.0
    gate("export", rt < 0.002, export_roundtrip_mm=round(rt * 1000, 3))
checks["glb_mb"] = round((out_dir / f"{name}.glb").stat().st_size / 1e6, 2) if (out_dir / f"{name}.glb").exists() else None
W = verts()
result = {"name": name, "bbox_m": {a: [round(float(W[:, i].min()), 3), round(float(W[:, i].max()), 3)] for i, a in enumerate("xyz")},
          "markers_blender_xyz": {k: [round(float(a), 4) for a in p] for k, p in markers.items()}, "notes": notes, "checks": checks,
          "result": "PASS" if all(checks[g] == "PASS" for g in gate_names) else "FAIL", "gates": gate_names}
(out_dir / f"{name}_fit.json").write_text(json.dumps(result, indent=1))
print("FIT", json.dumps({g: checks[g] for g in gate_names}))

# ---- sheet views (not exported): markers as spheres
sc = bpy.context.scene
for o in [o for o in sc.objects if o.type == "EMPTY"]:
    bpy.data.objects.remove(o)
for o in [o for o in sc.objects if o is not ob and o.name.startswith(name + "_leg")]:
    pass
palette = {"Seat0": (1, 0.1, 0.1), "Seat1": (0.1, 0.3, 1), "Seat2": (0.1, 0.9, 0.2), "Seat3": (0.9, 0.9, 0.1), "MuzzlePoint": (1, 0.4, 0.9), "Waterline": (0, 0.9, 0.9)}
for k, p in markers.items():
    bpy.ops.mesh.primitive_uv_sphere_add(radius=0.05 if part == "longboat" else 0.035, location=tuple(p), segments=16, ring_count=8)
    sp = bpy.context.active_object
    sp.name = "mk_" + k
    m = bpy.data.materials.new(k)
    m.diffuse_color = (*palette.get(k, (1, 0.5, 0)), 1)
    sp.data.materials.append(m)
    sp.show_in_front = True
for mat in me.materials:
    if mat.use_nodes:
        img = next((n for n in mat.node_tree.nodes if n.type == "TEX_IMAGE" and "normal" not in n.image.name.lower()), None)
        if img:
            mat.node_tree.nodes.active = img
sc.render.engine = "BLENDER_WORKBENCH"
sh = sc.display.shading
sh.light, sh.color_type, sh.show_specular_highlight, sh.show_object_outline = "FLAT", "TEXTURE", False, True
sc.view_settings.view_transform = "Standard"
world = bpy.data.worlds.new("w")
world.color = (0.62, 0.64, 0.68)
sc.world = world
sc.render.resolution_x, sc.render.resolution_y = 600, 420
cd = bpy.data.cameras.new("cam")
cd.type = "ORTHO"
cam = bpy.data.objects.new("cam", cd)
sc.collection.objects.link(cam)
sc.camera = cam
ctr = np.array([(W[:, i].min() + W[:, i].max()) / 2 for i in range(3)])
Lw = float(np.ptp(W, axis=0).max())
cd.ortho_scale = max(1.15 * Lw, 0.6)
(out_dir / "views").mkdir(exist_ok=True)
for vn, (eul, off) in {"side": ((math.pi / 2, 0, math.pi / 2), (3 * Lw, 0, 0)), "top": ((0, 0, 0), (0, 0, 3 * Lw)), "front": ((math.pi / 2, 0, math.pi), (0, 3 * Lw, 0))}.items():
    cam.rotation_euler = eul
    cam.location = Vector(ctr) + Vector(off)
    sc.render.filepath = str(out_dir / "views" / f"{vn}.png")
    bpy.ops.render.render(write_still=True)
cd.type = "PERSP"
cd.lens = 50
d = Vector((1.0, -0.8, 0.6)).normalized() * 2.4 * Lw
cam.location = Vector(ctr) + d
cam.rotation_euler = (-d).to_track_quat("-Z", "Y").to_euler()
sc.render.filepath = str(out_dir / "views" / "iso.png")
bpy.ops.render.render(write_still=True)
print("FIT done", result["result"])
