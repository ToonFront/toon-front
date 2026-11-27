"""Blender headless: a clean hero-weapon mesh -> a game-ready gun GLB in the kit's convention, with its fit checks.

usage: blender -b --factory-startup --python fit_weapon.py -- <clean.glb> <out_dir> <name> [hints.json]
Writes <out_dir>/<name>.glb, <out_dir>/<name>_fit.json (checks, markers, numbers) and <out_dir>/views/{side,top,front,iso}.png
(flat-lit Workbench views with the markers as spheres: red RightGrip, blue LeftGrip, green MuzzlePoint).

Convention (tools/world_kit/weapons.py): the gun points along +Y (Blender), up is +Z, origin near the top of the pistol
grip, nodes MuzzlePoint, Hold/RightGrip, Hold/LeftGrip. Steps: (1) find the barrel axis (PCA, then a line fitted to the
slice centroids of the muzzle end, three rounds) and turn it onto +Y with the model's up on +Z; (2) scale to the kit gun's
length; (3) put the right palm where the kit gun's right palm is (the arms are proven to reach it), on the geometric grip;
(4) the muzzle at the mouth of the barrel; (5) the left palm under the fore-end, 0.25 m from the right palm. A
two-handed gun gets both grips, the pistol only RightGrip. Hints per gun (build/weapons/fit_hints.json): flip (muzzle
end the other way), roll (degrees about the barrel), grip_window ([from, to] as a share of the length from the butt),
left_y (absolute y of the left palm).
Never reads a game file but the kit GLBs (through fit_weapon_kit.py); writes only under <out_dir>.
"""
import json
import math
import sys
from pathlib import Path

import bpy
import numpy as np
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from fit_weapon_kit import kit_reference  # noqa: E402

argv = sys.argv[sys.argv.index("--") + 1:]
src, out_dir, name = Path(argv[0]).resolve(), Path(argv[1]).resolve(), argv[2]
hints = (json.loads(Path(argv[3]).read_text()) if len(argv) > 3 and Path(argv[3]).exists() else {}).get(name, {})
weapon = name.split("_", 1)[1]
ref = kit_reference(name)
two_handed = weapon != "pistol"
TRIS_MAX = 2500 if weapon == "pistol" else 4000
# long rifle: the butt's heel hangs as low as the wrist, so the window starts past it (the kit rifle's palm is at 0.27).
# keg mortar: the keg's belly is deeper than the grip, so the window ends before the keg.
# pepperbox: the drum hangs lowest, so the palm takes the WRIST (the thinnest slice) behind the trigger, not the deepest.
GRIP_WINDOW = {"blunderbuss": (0.15, 0.45), "long_rifle": (0.20, 0.32), "pepperbox": (0.22, 0.38),
               "keg_mortar": (0.12, 0.32), "pistol": (0.18, 0.30)}[weapon]
GRIP_RULE = {"pepperbox": "thinnest"}.get(weapon, "deepest")
FRONT = 0.55   # the share of the length, from the butt, where the barrel-only part starts
TUBE_AXIS = weapon == "keg_mortar"   # a fat keg: slice centroids are ill-posed, the side wall's normals give the axis
MOUTH_DEPTH = {"pepperbox": 0.04}.get(weapon, 0.012)   # a barrel cluster: the tips are not flush, take all six
GRIP_SPAN = 0.25   # m between the palms: what the arms can hold
out_dir.mkdir(parents=True, exist_ok=True)

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=str(src), merge_vertices=True)
meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]
bpy.ops.object.select_all(action="DESELECT")
for o in meshes:
    o.select_set(True)
bpy.context.view_layer.objects.active = meshes[0]
if len(meshes) > 1:
    bpy.ops.object.join()
gun = bpy.context.view_layer.objects.active
bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
for o in [o for o in bpy.context.scene.objects if o is not gun]:
    bpy.data.objects.remove(o)
gun.name = name
me = gun.data


def verts() -> np.ndarray:
    v = np.empty(len(me.vertices) * 3)
    me.vertices.foreach_get("co", v)
    return v.reshape(-1, 3)


def surface_points(n=150000, seed=1, normals=False):
    """Area-weighted random points on the surface (the mesh has long and short triangles); with normals=True also the
    unit normal of each point's triangle."""
    me.calc_loop_triangles()
    tri = np.empty(len(me.loop_triangles) * 3, dtype=np.int64)
    me.loop_triangles.foreach_get("vertices", tri)
    tri = tri.reshape(-1, 3)
    v = verts()
    a, b, c = v[tri[:, 0]], v[tri[:, 1]], v[tri[:, 2]]
    area = np.linalg.norm(np.cross(b - a, c - a), axis=1) / 2
    rng = np.random.default_rng(seed)
    i = rng.choice(len(tri), n, p=area / area.sum())
    r1, r2 = rng.random(n), rng.random(n)
    flip = r1 + r2 > 1
    r1[flip], r2[flip] = 1 - r1[flip], 1 - r2[flip]
    P = a[i] + r1[:, None] * (b[i] - a[i]) + r2[:, None] * (c[i] - a[i])
    if not normals:
        return P
    N = np.cross(b[i] - a[i], c[i] - a[i])
    return P, N / np.linalg.norm(N, axis=1, keepdims=True)


def fit_tube_axis(a: np.ndarray, front: float = 0.35, rounds: int = 5) -> np.ndarray:
    """A fat tube (the keg): the side wall's normals are perpendicular to its axis, so the axis is the direction least
    seen in the normals of the front part. End faces and the handle (normal near the axis) are left out each round."""
    P, N = surface_points(normals=True)
    c0 = P.mean(0)
    for _ in range(rounds):
        t = (P - c0) @ a
        sel = (t > t.min() + front * np.ptp(t)) & (np.abs(N @ a) < 0.6)
        d = np.linalg.eigh(N[sel].T @ N[sel])[1][:, 0]
        a = d if d @ a > 0 else -d
    return a


def transform(m: Matrix) -> None:
    gun.matrix_world = m @ gun.matrix_world
    bpy.ops.object.select_all(action="DESELECT")
    gun.select_set(True)
    bpy.context.view_layer.objects.active = gun
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)


def fit_axis(S: np.ndarray, a: np.ndarray, front: float = 0.55, rounds: int = 3) -> np.ndarray:
    """Refine the barrel direction: a line through the slice centroids of the muzzle end (a points to the muzzle)."""
    c0 = S.mean(0)
    for _ in range(rounds):
        t = (S - c0) @ a
        lo, hi = t.min(), t.max()
        edges = np.linspace(lo + front * (hi - lo), hi, 16)
        cents = np.array([S[(t >= e0) & (t < e1)].mean(0) for e0, e1 in zip(edges[:-1], edges[1:])
                          if ((t >= e0) & (t < e1)).sum() > 50])
        d = np.linalg.svd(cents - cents.mean(0))[2][0]
        a = d if d @ a > 0 else -d
    return a


S = surface_points()
c0 = S.mean(0)
vt = np.linalg.svd(S - c0, full_matrices=False)[2]
a = vt[0]
# which end is the muzzle: bigger cross-section for the guns with a bell, a tube or a cluster; the smaller for the
# slim long rifle and the pistol (its barrel is slimmer than the butt and the grip); a hint overrides
t = (S - c0) @ a
u, w = vt[1], vt[2]
span = t.max() - t.min()
ends = []
for sel in (t > t.max() - 0.12 * span, t < t.min() + 0.12 * span):
    P = S[sel]
    ends.append(np.ptp(P @ u) * np.ptp(P @ w))
muzzle_big = weapon not in ("long_rifle", "pistol")
if (ends[0] > ends[1]) != muzzle_big:
    a = -a
if hints.get("flip"):
    a = -a
a = fit_tube_axis(a) if TUBE_AXIS else fit_axis(S, a, FRONT)
up = np.array([0.0, 0.0, 1.0])
up = up - (up @ a) * a
up /= np.linalg.norm(up)
x = np.cross(a, up)
R = np.array([x, a, up])   # rows: new x, y, z in the old frame
if hints.get("roll"):
    th = math.radians(hints["roll"])
    Rr = np.array([[math.cos(th), 0, -math.sin(th)], [0, 1, 0], [math.sin(th), 0, math.cos(th)]])
    R = Rr @ R
transform(Matrix(R.tolist()).to_4x4())
S = surface_points()
a2 = fit_tube_axis(np.array([0.0, 1.0, 0.0])) if TUBE_AXIS else fit_axis(S, np.array([0.0, 1.0, 0.0]), FRONT)
print(f"FIT axis residual after turn: {math.degrees(math.acos(min(1, a2[1]))):.2f} deg")

# length: the kit gun's
L0 = S[:, 1].max() - S[:, 1].min()
k = ref["length"] / L0
transform(Matrix.Diagonal((k, k, k, 1.0)))
S = surface_points()
ymin, ymax = S[:, 1].min(), S[:, 1].max()
L = ymax - ymin

# bore: where the muzzle-end slices sit
front = S[S[:, 1] > ymin + 0.55 * L]
bx, bz = np.median(front[:, 0]), np.median(front[:, 2])


def lowest(S, y, half=0.015, xr=0.08):
    p = S[(np.abs(S[:, 1] - y) < half) & (np.abs(S[:, 0] - bx) < xr)]
    return p


# right palm: the deepest hanging part (the grip) in the window behind the middle
w0, w1 = hints.get("grip_window", GRIP_WINDOW)
ys = np.arange(ymin + w0 * L, ymin + w1 * L, 0.01)
if "grip_y" in hints:
    ys = np.array([ymin + hints["grip_y"]])
depth = np.array([bz - (lowest(S, y)[:, 2].min() if len(lowest(S, y)) else bz) for y in ys])
if GRIP_RULE == "thinnest":   # the wrist: the slice with the least height (a missing slice never wins)
    depth = np.array([-np.ptp(lowest(S, y)[:, 2]) if len(lowest(S, y)) > 20 else -9.0 for y in ys])
gy = float(ys[int(np.argmax(depth))])
sl = lowest(S, gy)
zlow = sl[:, 2].min()
gx = float(sl[sl[:, 2] < zlow + 0.12][:, 0].mean())
gz = float(zlow + 0.06)
g = np.array([gx, gy, gz])
if weapon == "pistol" and "grip_y" not in hints:
    # a pistol grip slants down and back, so its deepest slice is the butt cap. The palm goes on the grip's centre line,
    # 45 % of the way up from the butt's bottom to the bore (the middle of the hand, under the frame); the rear third of
    # the length leaves the trigger guard out
    rear = S[(S[:, 1] < ymin + 0.33 * L) & (np.abs(S[:, 0] - bx) < 0.08)]
    zb = rear[:, 2].min()
    gz = float(zb + 0.45 * (bz - zb))
    band = rear[np.abs(rear[:, 2] - gz) < 0.01]
    g = np.array([float(band[:, 0].mean()), float((band[:, 1].min() + band[:, 1].max()) / 2), gz])
shift = np.array(ref["right"]) - g
transform(Matrix.Translation(Vector(shift)))
S = surface_points()
ymin, ymax = S[:, 1].min(), S[:, 1].max()
right = np.array(ref["right"], dtype=float)
bx, bz = bx + shift[0], bz + shift[2]

# muzzle: the centre of the mouth (the foremost MOUTH_DEPTH: 1.2 cm, 4 cm for a barrel cluster); the independent estimate is the mean of the foremost 3 cm
mouth = S[S[:, 1] > ymax - MOUTH_DEPTH]
muzzle = np.array([(mouth[:, 0].max() + mouth[:, 0].min()) / 2, ymax, (mouth[:, 2].max() + mouth[:, 2].min()) / 2])
mouth_est = S[S[:, 1] > ymax - 0.03].mean(0)   # lateral centre of the foremost 3 cm: a second estimate of the mouth

# left palm: under the fore-end, GRIP_SPAN from the right palm
left = None
def left_at(yl):
    sl = lowest(S, yl, 0.02, 0.1)
    if len(sl) < 20:
        return None
    zl = sl[:, 2].min()
    xl = float(sl[sl[:, 2] < zl + 0.05][:, 0].mean()) - 0.02
    # a deep hanging part (a fore-grip, a belly, a drum) is gripped at its middle; a flat fore-end, and the keg's broad
    # bottom, from below
    hang = bz - zl
    return np.array([xl, yl, zl + 0.055 if hang > 0.13 and weapon != "keg_mortar" else zl - 0.004])


if two_handed:
    if "left_y" in hints:
        left = left_at(hints["left_y"])
    else:
        # the point on a 5 mm grid ahead of the right palm whose 3D distance is nearest GRIP_SPAN (a deep drum makes the
        # distance jump, and a fixed-point loop on y then bounces onto the trigger guard)
        # distance, plus how far the palm sits outside the surface (the round edge of a drum)
        cands = [p for p in map(left_at, np.arange(right[1] + 0.08, right[1] + GRIP_SPAN + 0.005, 0.005)) if p is not None]
        bvh0 = BVHTree.FromObject(gun, bpy.context.evaluated_depsgraph_get())

        def outside(p) -> float:
            loc, nrm, _, dist = bvh0.find_nearest(Vector(p))
            return 0.0 if loc is not None and (Vector(p) - loc).dot(nrm) < 0 else float(dist)
        left = min(cands, key=lambda p: abs(float(np.linalg.norm(p - right)) - GRIP_SPAN) + outside(p))

# ---- checks
bvh = BVHTree.FromObject(gun, bpy.context.evaluated_depsgraph_get())


def hull_dist(p) -> float:
    """Distance to the surface in metres, 0 inside the mesh."""
    loc, nrm, _, dist = bvh.find_nearest(Vector(p))
    return 0.0 if loc is not None and (Vector(p) - loc).dot(nrm) < 0 else float(dist)


me.calc_loop_triangles()
tris = len(me.loop_triangles)
checks = {}
checks["muzzle_on_mouth_cm"] = round(float(np.linalg.norm(muzzle[[0, 2]] - mouth_est[[0, 2]])) * 100, 2)
checks["muzzle"] = "PASS" if checks["muzzle_on_mouth_cm"] <= 3.0 else "FAIL"
checks["right_in_hull_cm"] = round(hull_dist(right) * 100, 2)
checks["grips_in_hull"] = "PASS" if hull_dist(right) <= 0.02 else "FAIL"
if two_handed:
    checks["left_in_hull_cm"] = round(hull_dist(left) * 100, 2)
    if hull_dist(left) > 0.02:
        checks["grips_in_hull"] = "FAIL"
    checks["grip_spacing_m"] = round(float(np.linalg.norm(left - right)), 4)
    checks["spacing"] = "PASS" if abs(checks["grip_spacing_m"] - GRIP_SPAN) <= 0.02 else "FAIL"
checks["length_m"] = round(float(ymax - ymin), 4)
checks["length_vs_kit_pct"] = round((ymax - ymin) / ref["length"] * 100 - 100, 2)
checks["length"] = "PASS" if abs(checks["length_vs_kit_pct"]) <= 3.0 else "FAIL"
checks["barrel_off_axis_deg"] = round(math.degrees(math.acos(min(1, a2[1]))), 2)
checks["barrel_straight"] = "PASS" if checks["barrel_off_axis_deg"] <= 1.5 else "FAIL"
checks["tris"] = tris
checks["tris_ok"] = "PASS" if tris <= TRIS_MAX else "FAIL"

# ---- export in the kit's convention (marker(): axes given in game space)


def marker(nm, at, forward, up, parent=None):
    to_b = lambda v: Vector((v[0], -v[2], v[1]))
    y = to_b(forward).normalized()
    z = to_b(up).normalized()
    xx = y.cross(z).normalized()
    z = xx.cross(y)
    ob = bpy.data.objects.new(nm, None)
    ob.empty_display_size = 0.03
    ob.matrix_world = Matrix.Translation(Vector(at)) @ Matrix((xx, y, z)).transposed().to_4x4()
    bpy.context.scene.collection.objects.link(ob)
    if parent:
        world = ob.matrix_world.copy()
        ob.parent = parent
        ob.matrix_world = world
    return ob


hold = bpy.data.objects.new("Hold", None)
bpy.context.scene.collection.objects.link(hold)
marker("RightGrip", right, forward=(0, 0.25, -1), up=(1, 0, 0), parent=hold)
if two_handed:
    marker("LeftGrip", left, forward=(0.35, 0, -1), up=(0, -1, 0), parent=hold)
marker("MuzzlePoint", muzzle, forward=(0, 0, -1), up=(0, 1, 0))
glb = out_dir / f"{name}.glb"
bpy.ops.object.select_all(action="SELECT")
bpy.ops.export_scene.gltf(filepath=str(glb), export_format="GLB", export_apply=True, export_yup=True,
                          export_image_format="JPEG", export_jpeg_quality=90)
b = glb.read_bytes()
j = json.loads(b[20:20 + int.from_bytes(b[12:16], "little")])
node = {n["name"]: n.get("translation") for n in j["nodes"]}
expect = {"MuzzlePoint": (muzzle[0], muzzle[2], -muzzle[1]), "RightGrip": (right[0], right[2], -right[1])}
rt = max(abs(node[n][i] - expect[n][i]) for n in expect for i in range(3))
checks["export_roundtrip_mm"] = round(rt * 1000, 3)
checks["export"] = "PASS" if rt < 0.002 else "FAIL"
checks["glb_mb"] = round(glb.stat().st_size / 1e6, 2)
gates = [v for kx, v in checks.items() if v in ("PASS", "FAIL")]
result = {"name": name, "kit_gun": ref["stem"], "kit_length_m": round(ref["length"], 4), "hints": hints,
          "markers_blender_xyz": {"RightGrip": right.round(4).tolist(), "MuzzlePoint": muzzle.round(4).tolist(),
                                  **({"LeftGrip": left.round(4).tolist()} if two_handed else {})},
          "kit_markers_blender_xyz": {k2: (list(np.round(v, 4)) if v is not None else None) for k2, v in
                                      (("RightGrip", ref["right"]), ("LeftGrip", ref["left"]), ("MuzzlePoint", ref["muzzle"]))},
          "left_vs_kit_left_cm": round(float(np.linalg.norm(left - np.array(ref["left"]))) * 100, 1) if two_handed and ref["left"] else None,
          "bbox_m": {"x": [round(float(S[:, 0].min()), 3), round(float(S[:, 0].max()), 3)],
                     "y": [round(float(ymin), 3), round(float(ymax), 3)], "z": [round(float(S[:, 2].min()), 3), round(float(S[:, 2].max()), 3)]},
          "checks": checks, "result": "PASS" if all(v == "PASS" for v in gates) else "FAIL"}
(out_dir / f"{name}_fit.json").write_text(json.dumps(result, indent=1))
print("FIT", json.dumps(checks))

# ---- sheet views (not exported): markers as spheres
sc = bpy.context.scene
for obj in [o for o in bpy.context.scene.objects if o.type == "EMPTY"]:
    bpy.data.objects.remove(obj)
for nm, p, col in (("RightGrip", right, (1, 0.1, 0.1)), ("LeftGrip", left, (0.1, 0.3, 1)), ("MuzzlePoint", muzzle, (0.1, 0.9, 0.2))):
    if p is None:
        continue
    bpy.ops.mesh.primitive_uv_sphere_add(radius=0.016, location=tuple(p), segments=16, ring_count=8)
    s = bpy.context.active_object
    s.name = "mk_" + nm
    m = bpy.data.materials.new(nm)
    m.diffuse_color = (*col, 1)
    s.data.materials.append(m)
    s.show_in_front = True
for mat in gun.data.materials:   # Workbench "texture" colour reads the active image node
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
cam_data = bpy.data.cameras.new("cam")
cam_data.type = "ORTHO"
cam = bpy.data.objects.new("cam", cam_data)
sc.collection.objects.link(cam)
sc.camera = cam
ctr = np.array([(S[:, i].min() + S[:, i].max()) / 2 for i in range(3)])
cam_data.ortho_scale = max(1.15 * L, 0.6)
(out_dir / "views").mkdir(exist_ok=True)
views = {"side": ((math.pi / 2, 0, math.pi / 2), (3, 0, 0)), "top": ((0, 0, math.pi / 2), (0, 0, 3)),
         "front": ((math.pi / 2, 0, math.pi), (0, 3, 0))}
for vn, (eul, off) in views.items():
    cam.rotation_euler = eul
    cam.location = Vector(ctr) + Vector(off)
    sc.render.filepath = str(out_dir / "views" / f"{vn}.png")
    bpy.ops.render.render(write_still=True)
cam_data.type = "PERSP"
cam_data.lens = 50
d = Vector((1.0, -0.55, 0.5)).normalized() * (1.5 * max(L, 0.45))
cam.location = Vector(ctr) + d
cam.rotation_euler = (-d).to_track_quat("-Z", "Y").to_euler()
sc.render.filepath = str(out_dir / "views" / "iso.png")
bpy.ops.render.render(write_still=True)
print("FIT done", result["result"])
