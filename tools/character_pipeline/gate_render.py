"""Blender headless: flat-lit iso render of a GLB on a transparent background (the colour gate's input; no markers, no outline).
usage: blender -b --python gate_render.py -- in.glb out.png [px=512]"""
import sys
import bpy, numpy as np
from mathutils import Vector
a = sys.argv[sys.argv.index("--") + 1:]
src, out = a[0], a[1]
px = int(a[2]) if len(a) > 2 else 512
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=src)
ms = [o for o in bpy.context.scene.objects if o.type == "MESH"]
pts = np.concatenate([np.array([(o.matrix_world @ v.co)[:] for v in o.data.vertices]) for o in ms])
ctr, L = (pts.min(0) + pts.max(0)) / 2, float(np.ptp(pts, axis=0).max())
for o in ms:
    for mat in o.data.materials:
        if mat and mat.use_nodes:
            img = next((n for n in mat.node_tree.nodes if n.type == "TEX_IMAGE" and "normal" not in n.image.name.lower()), None)
            if img:
                mat.node_tree.nodes.active = img
sc = bpy.context.scene
sc.render.engine = "BLENDER_WORKBENCH"
sh = sc.display.shading
sh.light, sh.color_type, sh.show_specular_highlight, sh.show_object_outline = "FLAT", "TEXTURE", False, False
sc.view_settings.view_transform = "Standard"
sc.render.film_transparent = True
sc.render.filter_size = 0.0
sc.render.resolution_x = sc.render.resolution_y = px
cd = bpy.data.cameras.new("c"); cam = bpy.data.objects.new("c", cd); sc.collection.objects.link(cam); sc.camera = cam
cd.type, cd.lens = "PERSP", 50
d = Vector((1, -0.8, 0.6)).normalized() * 2.4 * L
cam.location = Vector(ctr) + d
cam.rotation_euler = (-d).to_track_quat("-Z", "Y").to_euler()
sc.render.filepath = out
bpy.ops.render.render(write_still=True)
print("GATE_RENDER", out)
