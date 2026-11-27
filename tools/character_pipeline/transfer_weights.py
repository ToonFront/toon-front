"""Blender headless: put a re-baked character mesh on the skeleton and clips of the shipped rigged GLB.

The shipped GLB (assets/characters/<name>/<name>.glb) holds the Mixamo skeleton, 7 clips and the skinned mesh `body`.
The re-bake (plan B) gives a new, static A-pose mesh of the same character. Instead of a new Mixamo round trip, the
skin weights are copied from the old mesh to the new one by nearest surface point (Data Transfer, interpolated),
the new mesh replaces `body`, and everything else (armature, clips, other objects) is kept. Check with
check_transfer.py, which poses both on three clips and compares them.

usage: blender -b --factory-startup --python transfer_weights.py -- <old_rigged.glb> <new_static.glb> <out.glb>
"""
import sys
from pathlib import Path

import bpy

old_glb, new_glb, out_glb = (Path(a).resolve() for a in sys.argv[sys.argv.index("--") + 1:][:3])

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=str(old_glb))
arm = next(o for o in bpy.context.scene.objects if o.type == "ARMATURE")
old = next(o for o in bpy.context.scene.objects if o.type == "MESH" and o.parent is arm and o.vertex_groups)
arm.data.pose_position = "REST"            # the source must be read in the bind pose, not at the first clip's pose
if arm.animation_data:
    arm.animation_data.action = None
before = set(bpy.context.scene.objects)
bpy.ops.import_scene.gltf(filepath=str(new_glb))
new = next(o for o in bpy.context.scene.objects if o not in before and o.type == "MESH")
for o in [o for o in bpy.context.scene.objects if o not in before and o is not new]:
    bpy.data.objects.remove(o)
new.parent = None
bpy.context.view_layer.update()
new.matrix_world = new.matrix_world.copy()   # keep the import's own transform

for vg in old.vertex_groups:
    new.vertex_groups.new(name=vg.name)
mod = new.modifiers.new("transfer", "DATA_TRANSFER")
mod.object = old
mod.use_vert_data = True
mod.data_types_verts = {"VGROUP_WEIGHTS"}
mod.vert_mapping = "POLYINTERP_NEAREST"
mod.layers_vgroup_select_src = "ALL"
mod.layers_vgroup_select_dst = "NAME"
bpy.context.view_layer.objects.active = new
new.select_set(True)
bpy.ops.object.modifier_apply(modifier=mod.name)

# every vertex must carry weight, sum 1 (the exporter keeps the 4 biggest and renormalises)
unweighted = sum(1 for v in new.data.vertices if sum(g.weight for g in v.groups) < 1e-6)
print(f"TRANSFER vertices={len(new.data.vertices)} unweighted={unweighted} groups={len(new.vertex_groups)}")
bpy.ops.object.vertex_group_limit_total(group_select_mode="ALL", limit=4)
bpy.ops.object.vertex_group_normalize_all(group_select_mode="ALL", lock_active=False)

name = old.name
bpy.data.objects.remove(old)
new.name = name
new.data.name = name
am = new.modifiers.new("Armature", "ARMATURE")
am.object = arm
new.parent = arm
new.matrix_parent_inverse = arm.matrix_world.inverted()
arm.data.pose_position = "POSE"
for act in bpy.data.actions:
    act.use_fake_user = True
bpy.ops.export_scene.gltf(filepath=str(out_glb), export_format="GLB", export_animations=True,
                          export_animation_mode="ACTIONS", export_force_sampling=True, export_skins=True,
                          export_image_format="JPEG", export_jpeg_quality=90)   # the shipped GLBs carry JPEG textures: 1.4 MB, not 7 MB
print(f"TRANSFER done {out_glb} actions={[a.name for a in bpy.data.actions]}")
