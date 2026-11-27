"""Textured mesh + Mixamo rig + Mixamo clips -> one skinned, animated GLB with fixed clip names.

usage: blender -b --python merge_mixamo.py -- <clean.glb> <mixamo character.fbx> <clips dir> <out.glb> [debug_png_stem]

Mixamo gets a bare welded OBJ of the mesh (clean_mesh.py writes it) and returns the same vertices with a skeleton
and weights. This script moves those weights onto the textured mesh by position, renames each Mixamo take (they
are all called "mixamo.com") to the name the game asks for, brings the clips from centimetres to metres, and
removes the forward drift of the looping clips so the game moves the body, not the clip.
"""
import math
import sys
from pathlib import Path

import bpy
from mathutils import Matrix, Vector
from mathutils.kdtree import KDTree

# game clip name -> (Mixamo file stem, loops). A file that is missing is reported and skipped; the game falls back.
CLIPS = {
    "idle": ("idle aiming", True),
    "walk": ("run forward", True),
    "back": ("run backward", True),
    "strafe_l": ("run left", True),
    "strafe_r": ("run right", True),
    "jump": ("jump", True),
    "death": ("death from front headshot", False),
}
FPS = 30
WELD_TOLERANCE_M = 0.003   # a textured vertex further than this from every Mixamo vertex means two different meshes
PREFIX = "mixamorig:"

argv = sys.argv[sys.argv.index("--") + 1:]
body_path, char_path, clips_dir, dst = Path(argv[0]), Path(argv[1]), Path(argv[2]), Path(argv[3])
debug = Path(argv[4]) if len(argv) > 4 else None

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.render.fps = FPS


def only(*objects, active=None):
    bpy.ops.object.select_all(action="DESELECT")
    for ob in objects:
        ob.select_set(True)
    bpy.context.view_layer.objects.active = active or objects[0]


def imported(importer, **kwargs):
    before = set(bpy.data.objects)
    importer(**kwargs)
    return [ob for ob in bpy.data.objects if ob not in before]


def apply_rot_scale(*objects):
    only(*objects)
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)


def fcurves_of(action):
    try:
        return [fc for layer in action.layers for strip in layer.strips for bag in strip.channelbags for fc in bag.fcurves]
    except AttributeError:  # Blender before slotted actions
        return list(action.fcurves)


def bounds(ob):
    pts = [ob.matrix_world @ v.co for v in ob.data.vertices]
    return Vector(min(p[i] for p in pts) for i in range(3)), Vector(max(p[i] for p in pts) for i in range(3))


# ---- the textured mesh -----------------------------------------------------------------------------------
body = next(ob for ob in imported(bpy.ops.import_scene.gltf, filepath=str(body_path), merge_vertices=True)
            if ob.type == "MESH")
apply_rot_scale(body)

# ---- Mixamo's rigged copy --------------------------------------------------------------------------------
parts = imported(bpy.ops.import_scene.fbx, filepath=str(char_path))
rig = next(ob for ob in parts if ob.type == "ARMATURE")
skin = next(ob for ob in parts if ob.type == "MESH")
cm_to_m = rig.scale.x   # Mixamo works in centimetres; Blender shows that as an armature scaled by 0.01
rig.animation_data_clear()   # the download carries a one-frame take that holds a T-pose
apply_rot_scale(rig, skin)

lo_b, hi_b = bounds(body)
lo_s, hi_s = bounds(skin)
gap = max((lo_b - lo_s).length, (hi_b - hi_s).length)
if gap > 0.02:
    sys.exit(f"MERGE the two meshes do not overlap: textured {tuple(lo_b)}..{tuple(hi_b)} vs Mixamo {tuple(lo_s)}..{tuple(hi_s)}")

tree = KDTree(len(skin.data.vertices))
for v in skin.data.vertices:
    tree.insert(skin.matrix_world @ v.co, v.index)
tree.balance()
groups = {g.index: body.vertex_groups.new(name=g.name) for g in skin.vertex_groups}
worst = 0.0
for v in body.data.vertices:
    _, index, dist = tree.find(body.matrix_world @ v.co)
    worst = max(worst, dist)
    for g in skin.data.vertices[index].groups:
        groups[g.group].add([v.index], g.weight, "REPLACE")
if worst > WELD_TOLERANCE_M:
    sys.exit(f"MERGE weights cannot move by position: worst vertex distance {worst * 1000:.1f} mm")
bpy.data.objects.remove(skin)
body.parent = rig
body.matrix_parent_inverse = rig.matrix_world.inverted()
body.modifiers.new("Armature", "ARMATURE").object = rig

head = {b.name[len(PREFIX):]: rig.matrix_world @ b.head_local for b in rig.data.bones}
H = hi_b.z - lo_b.z
arm = (head["LeftForeArm"] - head["LeftArm"]).length + (head["LeftHand"] - head["LeftForeArm"]).length
half_width = abs(head["LeftArm"].x - head["RightArm"].x) / 2
print(f"MERGE rig: bones={len(rig.data.bones)} height={H:.3f} m, weights moved with worst distance {worst * 1000:.2f} mm")
print(f"MERGE reach: shoulder_to_wrist={arm:.3f} m ({arm / H:.3f} x height), shoulder_half_width={half_width:.3f} m "
      f"({half_width / H:.3f} x height)")

# ---- clips -----------------------------------------------------------------------------------------------
hips_rest = rig.data.bones[PREFIX + "Hips"].matrix_local.to_3x3()
hips_path = f'pose.bones["{PREFIX}Hips"].location'
rig.animation_data_create()
written = []
for name, (stem, loops) in CLIPS.items():
    src = clips_dir / f"{stem}.fbx"
    if not src.exists():
        print(f"MERGE clip {name}: no file '{src.name}', skipped")
        continue
    temp = imported(bpy.ops.import_scene.fbx, filepath=str(src))
    donor = next(ob for ob in temp if ob.type == "ARMATURE")
    action = donor.animation_data.action
    action.name = name
    curves = fcurves_of(action)
    for fc in curves:   # bone offsets are stored in the donor's centimetres
        if fc.data_path.endswith(".location"):
            for kp in fc.keyframe_points:
                kp.co.y *= cm_to_m
                kp.handle_left.y *= cm_to_m
                kp.handle_right.y *= cm_to_m
    axes = sorted((fc for fc in curves if fc.data_path == hips_path), key=lambda fc: fc.array_index)
    start, end = action.frame_range

    def hips_at(frame: float) -> Vector:   # armature space
        return hips_rest @ Vector([fc.evaluate(frame) for fc in axes])

    restored = 0
    if loops:
        # Some downloads lose the closing key of a loop: the bone curves stop one frame before `end` while the hips
        # curves reach it (measured: the marine's "run forward", 210 of 220 curves). The missing key is the first
        # key again. Put it back; bending the last frames onto the first pose instead pushed a foot 5.7 cm
        # through the floor.
        by_bone = {}
        for fc in curves:
            if len(fc.keyframe_points) > 1:
                by_bone.setdefault(fc.data_path, []).append(fc)
        for path, group in by_bone.items():
            keys = [sorted(fc.keyframe_points, key=lambda kp: kp.co.x) for fc in group]
            if max(ks[-1].co.x for ks in keys) > end - 0.5:
                continue
            sign = 1.0
            if path.endswith("rotation_quaternion") and len(group) == 4:   # stay on the last key's side of q / -q
                sign = -1.0 if sum(ks[0].co.y * ks[-1].co.y for ks in keys) < 0 else 1.0
            closing = [sign * ks[0].co.y for ks in keys]
            if path == hips_path and len(group) == 3:
                # the hips also travel: the closing key is the first pose moved on by one more frame of that travel
                last_key = max(ks[-1].co.x for ks in keys)
                group, keys = zip(*sorted(zip(group, keys), key=lambda pair: pair[0].array_index))
                first_at = hips_rest @ Vector([ks[0].co.y for ks in keys])
                run = (hips_rest @ Vector([ks[-1].co.y for ks in keys]) - first_at).to_2d()
                if run.length > 0.3:
                    along = run.normalized() * run.length * (end - start) / (last_key - start)
                    first_at = first_at + Vector((along.x, along.y, 0.0))
                closing = list(hips_rest.inverted() @ first_at)
            for fc, ks, value in zip(group, keys, closing):
                fc.keyframe_points.insert(end, value, options={"FAST"}).interpolation = ks[-1].interpolation
                fc.update()
                restored += 1

    travel = (hips_at(end) - hips_at(start)).to_2d()
    if loops:   # keep sway and bob, remove the travel: the game moves the body
        per_frame = travel / max(1.0, end - start)
        whole = range(int(start), int(end) + 1)
        centre = sum(((hips_at(f).to_2d() - per_frame * (f - start)) for f in whole), Vector((0.0, 0.0))) / len(whole)
        back = hips_rest.inverted()
        moves = []
        for i, fc in enumerate(axes):   # read every key before the first write: evaluate() sees the edits
            for kp in fc.keyframe_points:
                p = hips_at(kp.co.x)
                shift = per_frame * (kp.co.x - start) + centre
                moves.append((kp, (back @ Vector((p.x - shift.x, p.y - shift.y, p.z)))[i] - kp.co.y))
        for kp, delta in moves:
            kp.co.y += delta
            kp.handle_left.y += delta
            kp.handle_right.y += delta
    seam_deg, seam_bone = 0.0, ""
    if loops:
        # Close what is left so the wrap has no pop: ease each curve's end-minus-start error in over the last third
        # of the clip. Not over the whole clip: that bends every pose in the middle by half the error.
        window = max(2.0, (end - start) * 0.35)
        by_path = {}
        for fc in curves:
            by_path.setdefault(fc.data_path, []).append(fc)
        for path, group in by_path.items():
            first = [fc.evaluate(start) for fc in group]
            last = [fc.evaluate(end) for fc in group]
            sign = 1.0
            if path.endswith("rotation_quaternion") and len(group) == 4:
                dot = sum(a * b for a, b in zip(first, last))
                sign = -1.0 if dot < 0 else 1.0   # q and -q are the same rotation: close onto the nearer one
                norm = math.sqrt(sum(a * a for a in first) * sum(b * b for b in last))
                angle = math.degrees(2 * math.acos(min(1.0, abs(dot) / norm))) if norm > 1e-6 else 0.0
                if angle > seam_deg:
                    seam_deg, seam_bone = angle, path.split('"')[1][len(PREFIX):]
            for fc, a, b in zip(group, first, last):
                error = b - sign * a
                # some curves stop a frame before `end`; a curve without keys has nothing to close
                last_key = max((kp.co.x for kp in fc.keyframe_points), default=end)
                for kp in fc.keyframe_points:
                    u = min(1.0, max(0.0, (kp.co.x - (last_key - window)) / window))
                    delta = -error * u * u * (3.0 - 2.0 * u)
                    kp.co.y += delta
                    kp.handle_left.y += delta
                    kp.handle_right.y += delta
    for fc in curves:
        fc.update()
    strip_track = rig.animation_data.nla_tracks.new()
    strip_track.name = name
    strip = strip_track.strips.new(name, int(start), action)
    if hasattr(strip, "action_slot") and action.slots:
        strip.action_slot = action.slots[0]
    strip_track.mute = True
    for ob in temp:
        bpy.data.objects.remove(ob)
    written.append(name)
    print(f"MERGE clip {name:9s} <- '{stem}': {(end - start) / FPS:.2f} s, "
          f"hips travel {travel.length:.2f} m {'removed' if loops else 'kept'}"
          + (f", closing key restored on {restored} curves" if restored else "")
          + (f", loop seam {seam_deg:.1f} deg at {seam_bone} closed" if loops and seam_deg > 0.05 else ""))

# ---- pose check renders ----------------------------------------------------------------------------------
if debug:
    scene.render.engine = "BLENDER_WORKBENCH"
    scene.display.shading.light = "FLAT"
    scene.display.shading.color_type = "TEXTURE"
    scene.view_settings.view_transform = "Standard"
    scene.world = bpy.data.worlds.new("w")
    scene.render.resolution_x, scene.render.resolution_y = 420, 560
    cam_data = bpy.data.cameras.new("cam")
    cam_data.type = "ORTHO"
    cam_data.ortho_scale = H * 1.35
    cam = bpy.data.objects.new("cam", cam_data)
    scene.collection.objects.link(cam)
    scene.camera = cam
    for strip_track in rig.animation_data.nla_tracks:
        strip = strip_track.strips[0]
        strip_track.mute = False
        strip_track.is_solo = True
        for label, at, deg in (("a", 0.25, 0), ("b", 0.6, 90)):
            scene.frame_set(int(strip.frame_start + (strip.frame_end - strip.frame_start) * at))
            a = math.radians(deg)
            cam.location = Vector((math.sin(a) * 5, -math.cos(a) * 5, H / 2))
            cam.rotation_euler = (math.radians(90), 0, a)
            scene.render.filepath = str(debug.with_name(f"{debug.name}_{strip_track.name}_{label}.png"))
            bpy.ops.render.render(write_still=True)
        strip_track.is_solo = False
        strip_track.mute = True
    scene.frame_set(0)

dst.parent.mkdir(parents=True, exist_ok=True)
only(rig, body, active=rig)
bpy.ops.export_scene.gltf(filepath=str(dst), export_format="GLB", use_selection=True, export_animations=True,
                          export_animation_mode="NLA_TRACKS", export_frame_range=False,
                          export_force_sampling=True, export_skins=True,
                          export_image_format="JPEG", export_jpeg_quality=90)
print(f"MERGE wrote {dst} ({dst.stat().st_size / 1e6:.2f} MB) clips={written}")
