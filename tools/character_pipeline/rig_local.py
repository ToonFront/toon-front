"""Blender headless: A-pose humanoid GLB -> skinned GLB with three clips (idle, walk, jump). No external service.

Joints come from the front silhouette of the mesh (crotch, armpits, neck, arm axis, feet), bones carry Mixamo
names so a later Mixamo/Godot retarget can map them, weights are Blender's bone-heat (needs the watertight mesh
that clean_mesh.py produces), and the clips are procedural: keyed in armature space, converted per bone.

Assumes: Z up, feet at z=0, facing -Y, arms down-and-out (A-pose), legs apart.
usage: blender -b --factory-startup --python rig_local.py -- <in.glb> <out.glb> [debug_png_stem]
"""
import math
import sys
from pathlib import Path

import bpy
import numpy as np
from mathutils import Quaternion, Vector

argv = sys.argv[sys.argv.index("--") + 1:]
src = Path(argv[0]).resolve()
dst = Path(argv[1]).resolve()
debug = Path(argv[2]).resolve() if len(argv) > 2 else None
FPS = 30

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.context.scene.render.fps = FPS
bpy.ops.import_scene.gltf(filepath=str(src), merge_vertices=True)  # bone heat needs the welded, watertight mesh
body = next(o for o in bpy.context.scene.objects if o.type == "MESH")
bpy.context.view_layer.objects.active = body
body.select_set(True)
bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
for o in [o for o in bpy.context.scene.objects if o is not body]:
    bpy.data.objects.remove(o)

# ---- surface samples -> front silhouette -------------------------------------------------------------
me = body.data
me.calc_loop_triangles()
co = np.empty(len(me.vertices) * 3)
me.vertices.foreach_get("co", co)
co = co.reshape(-1, 3)
tri = np.empty(len(me.loop_triangles) * 3, dtype=np.int64)
me.loop_triangles.foreach_get("vertices", tri)
tri = co[tri.reshape(-1, 3)]
rng = np.random.default_rng(7)
area = np.linalg.norm(np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0]), axis=1)
pick = rng.choice(len(tri), 600000, p=area / area.sum())
u, v = rng.random(len(pick)), rng.random(len(pick))
flip = u + v > 1
u[flip], v[flip] = 1 - u[flip], 1 - v[flip]
pts = tri[pick, 0] + u[:, None] * (tri[pick, 1] - tri[pick, 0]) + v[:, None] * (tri[pick, 2] - tri[pick, 0])

H = float(pts[:, 2].max())
PX = H / 360.0
x0 = float(pts[:, 0].min()) - 2 * PX
cols = int((pts[:, 0].max() - x0) / PX) + 3
rows = int(H / PX) + 2
mask = np.zeros((rows, cols), dtype=bool)
mask[(pts[:, 2] / PX).astype(int), ((pts[:, 0] - x0) / PX).astype(int)] = True
c0 = int((0.0 - x0) / PX)


def runs(row: int, max_gap: int = 3):
    xs = np.nonzero(mask[row])[0]
    if len(xs) == 0:
        return []
    breaks = np.nonzero(np.diff(xs) > max_gap)[0]
    starts = np.r_[xs[0], xs[breaks + 1]]
    ends = np.r_[xs[breaks], xs[-1]]
    return [(int(s), int(e)) for s, e in zip(starts, ends) if e - s >= 2]


def to_x(col: float) -> float:
    return x0 + (col + 0.5) * PX


def to_z(row: float) -> float:
    return (row + 0.5) * PX


def central(row: int):
    return next((r for r in runs(row) if r[0] <= c0 <= r[1]), None)


def stable(pred, start: int, stop: int, need: int = 4):
    streak = 0
    for row in range(start, stop):
        streak = streak + 1 if pred(row) else 0
        if streak == need:
            return row - need + 1
    raise RuntimeError("landmark not found")


crotch = stable(lambda r: central(r) is not None, int(0.2 * rows), int(0.7 * rows))
armpit = stable(lambda r: len(runs(r)) == 1, crotch + int(0.1 * rows), rows - 5)
neck = min(range(armpit + int(0.05 * rows), rows - int(0.08 * rows)),
           key=lambda r: (central(r)[1] - central(r)[0]) if central(r) else 10 ** 6)
print(f"RIG landmarks: H={H:.3f} crotch_z={to_z(crotch):.3f} armpit_z={to_z(armpit):.3f} neck_z={to_z(neck):.3f}")


def depth_at(x: float, z: float, radius: float = 0.05) -> float:
    near = (np.abs(pts[:, 0] - x) < radius) & (np.abs(pts[:, 2] - z) < radius)
    return float((pts[near, 1].min() + pts[near, 1].max()) / 2) if near.any() else 0.0


def P(x: float, z: float) -> Vector:
    return Vector((x, depth_at(x, z), z))


J = {}
hips_z = to_z(crotch) + 0.055 * H
neck_z = to_z(neck)
span = neck_z - hips_z
J["Hips"] = P(0, hips_z)
J["Spine"] = P(0, hips_z + 0.20 * span)
J["Spine1"] = P(0, hips_z + 0.45 * span)
J["Spine2"] = P(0, hips_z + 0.70 * span)
J["Neck"] = P(0, neck_z - 0.02 * H)
J["Head"] = P(0, neck_z + 0.02 * H)
J["HeadTop_End"] = Vector((0, J["Head"].y, H))

for side, sign in (("Left", 1), ("Right", -1)):
    # Arm: the outer run on this side, from the hand's lowest row up to the armpit.
    # Below the crotch a side holds a leg run and, further out, the hand: the arm is the outermost run, and
    # only while a second run sits inside it (otherwise the leg itself would be read as the arm).
    arm_px = []
    for row in range(crotch - int(0.2 * rows), armpit):
        side_runs = [r for r in runs(row) if ((r[0] + r[1]) / 2 - c0) * sign > 0 and not (r[0] <= c0 <= r[1])]
        if not side_runs or (central(row) is None and len(side_runs) < 2):
            continue
        s, e = max(side_runs, key=lambda r: abs((r[0] + r[1]) / 2 - c0))
        arm_px.append((to_x((s + e) / 2), to_z(row), (e - s) * PX))
    arm_px = np.array(arm_px)
    slope, intercept = np.polyfit(arm_px[:, 1], arm_px[:, 0], 1)  # x as a function of z
    shoulder_z = to_z(armpit) + 0.5 * float(np.median(arm_px[:, 2])) * 0.7
    shoulder = Vector((slope * shoulder_z + intercept, 0, shoulder_z))
    tip_z = float(arm_px[:, 1].min())
    tip = Vector((slope * tip_z + intercept, 0, tip_z))
    for name, t in (("Arm", 0.0), ("ForeArm", 0.36), ("Hand", 0.68), ("Hand_End", 1.0)):
        p = shoulder.lerp(tip, t)
        J[f"{side}{name}"] = P(p.x, p.z)
    J[f"{side}Shoulder"] = Vector((sign * 0.025 * H, J["Spine2"].y, shoulder_z - 0.01 * H))

    # Leg: the run on this side below the crotch.
    def leg_x(z: float) -> float:
        row = int(z / PX)
        side_runs = [r for r in runs(row) if ((r[0] + r[1]) / 2 - c0) * sign > 0]
        inner = min(side_runs, key=lambda r: abs((r[0] + r[1]) / 2 - c0))
        return to_x((inner[0] + inner[1]) / 2)

    up_z = to_z(crotch) - 0.01 * H
    ankle_z = 0.058 * H
    knee_z = ankle_z + 0.50 * (up_z - ankle_z)
    J[f"{side}UpLeg"] = P(leg_x(up_z - 0.03 * H), up_z + 0.03 * H)
    J[f"{side}Leg"] = P(leg_x(knee_z), knee_z)
    ankle = P(leg_x(ankle_z + 0.02 * H), ankle_z)
    J[f"{side}Foot"] = ankle
    foot = (np.abs(pts[:, 0] - ankle.x) < 0.07 * H) & (pts[:, 2] < 0.05 * H)
    toe_y = float(pts[foot, 1].min())
    J[f"{side}ToeBase"] = Vector((ankle.x, ankle.y + 0.6 * (toe_y - ankle.y), 0.02 * H))
    J[f"{side}Toe_End"] = Vector((ankle.x, toe_y, 0.02 * H))

for k in ("Hips", "LeftArm", "LeftForeArm", "LeftHand", "LeftUpLeg", "LeftLeg", "LeftFoot", "Head"):
    print(f"RIG joint {k}: ({J[k].x:.3f}, {J[k].y:.3f}, {J[k].z:.3f})")

# ---- armature -------------------------------------------------------------------------------------------
BONES = [("Hips", None, "Spine"), ("Spine", "Hips", "Spine1"), ("Spine1", "Spine", "Spine2"),
         ("Spine2", "Spine1", "Neck"), ("Neck", "Spine2", "Head"), ("Head", "Neck", "HeadTop_End")]
for s in ("Left", "Right"):
    BONES += [(f"{s}Shoulder", "Spine2", f"{s}Arm"), (f"{s}Arm", f"{s}Shoulder", f"{s}ForeArm"),
              (f"{s}ForeArm", f"{s}Arm", f"{s}Hand"), (f"{s}Hand", f"{s}ForeArm", f"{s}Hand_End"),
              (f"{s}UpLeg", "Hips", f"{s}Leg"), (f"{s}Leg", f"{s}UpLeg", f"{s}Foot"),
              (f"{s}Foot", f"{s}Leg", f"{s}ToeBase"), (f"{s}ToeBase", f"{s}Foot", f"{s}Toe_End")]
PREFIX = "mixamorig:"

arm_data = bpy.data.armatures.new("Armature")
rig = bpy.data.objects.new("Armature", arm_data)
bpy.context.scene.collection.objects.link(rig)
bpy.context.view_layer.objects.active = rig
bpy.ops.object.mode_set(mode="EDIT")
for name, parent, tail in BONES:
    b = arm_data.edit_bones.new(PREFIX + name)
    b.head, b.tail = J[name], J[tail]
    if parent:
        b.parent = arm_data.edit_bones[PREFIX + parent]
        b.use_connect = (b.head - b.parent.tail).length < 1e-5
bpy.ops.object.mode_set(mode="OBJECT")

bpy.ops.object.select_all(action="DESELECT")
body.select_set(True)
rig.select_set(True)
bpy.context.view_layer.objects.active = rig
bpy.ops.object.parent_set(type="ARMATURE_AUTO")
weighted = sum(1 for vert in body.data.vertices if any(g.weight > 0 for g in vert.groups))
print(f"RIG skin: bones={len(BONES)} weighted_verts={weighted}/{len(body.data.vertices)}")
if weighted < 0.9 * len(body.data.vertices):
    raise RuntimeError("bone-heat weighting failed for most of the mesh")
if weighted < len(body.data.vertices):
    # Bone heat skips vertices it cannot see from any bone (deep folds). Give each the weights of its
    # nearest weighted neighbour, or it stays at the rest position while the limb moves away.
    from mathutils import kdtree
    verts = body.data.vertices
    done = [vert for vert in verts if any(g.weight > 0 for g in vert.groups)]
    tree = kdtree.KDTree(len(done))
    for i, vert in enumerate(done):
        tree.insert(vert.co, i)
    tree.balance()
    for vert in verts:
        if any(g.weight > 0 for g in vert.groups):
            continue
        _, i, _ = tree.find(vert.co)
        for g in done[i].groups:
            if g.weight > 0:
                body.vertex_groups[g.group].add([vert.index], g.weight, "REPLACE")
    print(f"RIG skin: filled {len(verts) - weighted} unweighted vertices from their nearest neighbour")

# ---- procedural clips -------------------------------------------------------------------------------------
REST = {b.name[len(PREFIX):]: b.matrix_local.to_3x3() for b in arm_data.bones}
DIR = {n: (J[t] - J[n]).normalized() for n, _, t in BONES}
FWD, BACK, UP, OUT_L = Vector((0, -1, 0)), Vector((0, 1, 0)), Vector((0, 0, 1)), Vector((1, 0, 0))
for pb in rig.pose.bones:
    pb.rotation_mode = "QUATERNION"


def swing(bone: str, toward: Vector, degrees: float) -> Quaternion:
    """Rotation (armature space) that tips the bone's rest direction toward `toward`."""
    axis = DIR[bone].cross(toward)
    return Quaternion(axis.normalized(), math.radians(degrees)) if axis.length > 1e-6 else Quaternion()


def twist(axis: Vector, degrees: float) -> Quaternion:
    return Quaternion(axis, math.radians(degrees))


def key(frame: int, rotations: dict, hips_offset: Vector = Vector()):
    for pb in rig.pose.bones:
        name = pb.name[len(PREFIX):]
        q = rotations.get(name, Quaternion())
        r = REST[name]
        pb.rotation_quaternion = (r.inverted() @ q.to_matrix() @ r).to_quaternion()
        pb.keyframe_insert("rotation_quaternion", frame=frame)
    hips = rig.pose.bones[PREFIX + "Hips"]
    hips.location = REST["Hips"].inverted() @ hips_offset
    hips.keyframe_insert("location", frame=frame)


def pose_idle(t: float) -> tuple:
    s = math.sin(2 * math.pi * t)
    rot = {"Spine1": swing("Spine1", BACK, 1.5 * s), "Spine2": swing("Spine2", BACK, 1.0 * s),
           "Head": twist(UP, 4 * math.sin(2 * math.pi * t + 1.0)),
           # Arms hang close to the body with the forearms raised: a ready stance. The rest A-pose held as an
           # idle reads as a mannequin next to the walk (seen in the first in-game pass).
           "LeftArm": swing("LeftArm", -UP, 38 + 1.5 * s), "RightArm": swing("RightArm", -UP, 38 + 1.5 * s),
           "LeftForeArm": swing("LeftForeArm", FWD, 55), "RightForeArm": swing("RightForeArm", FWD, 55)}
    return rot, Vector((0, 0, -0.004 * H * (0.5 + 0.5 * s)))


def pose_walk(t: float) -> tuple:
    """A jog cycle: t in [0,1). Left leg forward at t=0, arms opposite."""
    a = 2 * math.pi * t
    rot = {"Hips": twist(UP, 6 * math.sin(a)), "Spine": swing("Spine", FWD, 7),
           "Spine2": twist(UP, -9 * math.sin(a)), "Head": twist(UP, 3 * math.sin(a))}
    for side, phase in (("Left", 0.0), ("Right", math.pi)):
        s, c = math.sin(a + phase), math.cos(a + phase)
        thigh = 32 * c                                   # forward at c=+1
        knee = 18 + 62 * max(0.0, -s) ** 1.3 + 14 * max(0.0, c)   # folds while the leg swings through
        rot[f"{side}UpLeg"] = swing(f"{side}UpLeg", FWD, thigh)
        rot[f"{side}Leg"] = swing(f"{side}Leg", BACK, knee)
        rot[f"{side}Foot"] = swing(f"{side}Foot", UP, 10 * c)
        # Arm: dropped toward the body, then pitched about the lateral axis, opposite to its own leg.
        rot[f"{side}Arm"] = twist(OUT_L, 30 * c) @ swing(f"{side}Arm", -UP, 28)
        rot[f"{side}ForeArm"] = swing(f"{side}ForeArm", FWD, 62 - 14 * c)
    bob = -0.022 * H + 0.016 * H * abs(math.sin(a))
    return rot, Vector((0, 0, bob))


def pose_jump(t: float) -> tuple:
    k = min(1.0, t * 2.5)
    k = k * k * (3 - 2 * k)
    rot = {"Spine": swing("Spine", FWD, 6 * k), "Head": swing("Head", BACK, 6 * k)}
    for side, lift, bend in (("Left", 38, 62), ("Right", 12, 38)):
        rot[f"{side}UpLeg"] = swing(f"{side}UpLeg", FWD, lift * k)
        rot[f"{side}Leg"] = swing(f"{side}Leg", BACK, bend * k)
        rot[f"{side}Foot"] = swing(f"{side}Foot", -UP, 18 * k)
        rot[f"{side}Arm"] = swing(f"{side}Arm", UP, 18 * k)
        rot[f"{side}ForeArm"] = swing(f"{side}ForeArm", FWD, 30 * k)
    return rot, Vector()


CLIPS = (("idle", pose_idle, 60, True), ("walk", pose_walk, 20, True), ("jump", pose_jump, 12, False))
rig.animation_data_create()
for name, fn, frames, loop in CLIPS:
    action = bpy.data.actions.new(name)
    rig.animation_data.action = action
    last = frames if loop else frames - 1
    for f in range(frames + (1 if loop else 0)):
        rot, off = fn(f / frames if loop else f / max(1, last))
        key(f, rot, off)
    track = rig.animation_data.nla_tracks.new()
    track.name = name
    rig.animation_data.action = None
    track.strips.new(name, 0, action)
    track.mute = True

# ---- deformation check renders ---------------------------------------------------------------------------
if debug:
    scene = bpy.context.scene
    scene.render.engine = "BLENDER_WORKBENCH"
    scene.display.shading.light = "FLAT"
    scene.display.shading.color_type = "TEXTURE"
    scene.view_settings.view_transform = "Standard"
    scene.world = bpy.data.worlds.new("w")
    scene.render.resolution_x, scene.render.resolution_y = 420, 560
    cam_data = bpy.data.cameras.new("cam")
    cam_data.type = "ORTHO"
    cam_data.ortho_scale = H * 1.25
    cam = bpy.data.objects.new("cam", cam_data)
    scene.collection.objects.link(cam)
    scene.camera = cam
    shots = (("rest", None, 0, 0), ("idle", pose_idle, 0.25, 0), ("walk_a", pose_walk, 0.0, 90),
             ("walk_b", pose_walk, 0.25, 90), ("walk_c", pose_walk, 0.5, 35), ("jump", pose_jump, 1.0, 35))
    for label, fn, t, deg in shots:
        rot, off = fn(t) if fn else ({}, Vector())
        for pb in rig.pose.bones:
            n = pb.name[len(PREFIX):]
            r = REST[n]
            pb.rotation_quaternion = (r.inverted() @ rot.get(n, Quaternion()).to_matrix() @ r).to_quaternion()
        rig.pose.bones[PREFIX + "Hips"].location = REST["Hips"].inverted() @ off
        a = math.radians(deg)
        cam.location = Vector((math.sin(a) * 5, -math.cos(a) * 5, H / 2))
        cam.rotation_euler = (math.radians(90), 0, a)
        scene.render.filepath = str(debug.with_name(f"{debug.name}_{label}.png"))
        bpy.ops.render.render(write_still=True)
    for pb in rig.pose.bones:
        pb.rotation_quaternion = Quaternion()
        pb.location = Vector()

dst.parent.mkdir(parents=True, exist_ok=True)
bpy.ops.object.select_all(action="SELECT")
bpy.ops.export_scene.gltf(filepath=str(dst), export_format="GLB", export_animations=True,
                          export_animation_mode="NLA_TRACKS", export_frame_range=False,
                          export_force_sampling=True, export_skins=True,
                          export_image_format="JPEG", export_jpeg_quality=90)
print(f"RIG wrote {dst} ({dst.stat().st_size / 1e6:.2f} MB) clips={[c[0] for c in CLIPS]}")
