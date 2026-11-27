"""Blender headless: Workbench renders (texture colour) of a rigged GLB at the middle of some clips, side-on and front.

usage: blender -b --factory-startup --python render_posed.py -- <rigged.glb> <out_stem> [clip ...]   (default walk death)
Writes <out_stem>_<clip>_{front,side}.png. A quick look that the skin, texture and clips survived an export."""
import sys

import bpy
from mathutils import Vector

a = sys.argv[sys.argv.index("--") + 1:]
glb, stem, clips = a[0], a[1], a[2:] or ["walk", "death"]
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=glb)
sc = bpy.context.scene
sc.render.engine = "BLENDER_WORKBENCH"
sc.display.shading.light = "FLAT"
sc.display.shading.color_type = "TEXTURE"
sc.render.resolution_x = sc.render.resolution_y = 384
sc.render.film_transparent = True
sc.render.image_settings.color_mode = "RGBA"
cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
cam.data.type = "ORTHO"
cam.data.ortho_scale = 2.6
sc.collection.objects.link(cam)
sc.camera = cam
arm = next(o for o in sc.objects if o.type == "ARMATURE")
acts = {x.name: x for x in bpy.data.actions}
for clip in clips:
    arm.animation_data_create().action = acts[clip]
    lo, hi = acts[clip].frame_range
    sc.frame_set(int((lo + hi) / 2))
    for view, loc, rot in (("front", (0, -6, 1.0), (1.5708, 0, 0)), ("side", (6, 0, 1.0), (1.5708, 0, 1.5708))):
        cam.location, cam.rotation_euler = Vector(loc), rot
        sc.render.filepath = f"{stem}_{clip}_{view}.png"
        bpy.ops.render.render(write_still=True)
