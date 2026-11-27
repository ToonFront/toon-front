"""Blender headless: render a GLB from 4 sides + above as one contact image. usage: blender -b --python view_glb.py -- in.glb out.png [px=420]"""
import math, sys
import bpy, numpy as np
from mathutils import Vector
a = sys.argv[sys.argv.index("--") + 1:]
src, out = a[0], a[1]
px = int(a[2]) if len(a) > 2 else 420
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=src)
ms = [o for o in bpy.context.scene.objects if o.type == "MESH"]
pts = np.concatenate([np.array([(o.matrix_world @ v.co)[:] for v in o.data.vertices]) for o in ms])
lo, hi = pts.min(0), pts.max(0)
ctr, L = (lo + hi) / 2, float(np.ptp(pts, axis=0).max())
for o in ms:
    for mat in o.data.materials:
        if mat and mat.use_nodes:
            img = next((n for n in mat.node_tree.nodes if n.type == "TEX_IMAGE" and "normal" not in n.image.name.lower()), None)
            if img: mat.node_tree.nodes.active = img
sc = bpy.context.scene
sc.render.engine = "BLENDER_WORKBENCH"
sh = sc.display.shading
sh.light, sh.color_type, sh.show_specular_highlight, sh.show_object_outline = "FLAT", "TEXTURE", False, True
sc.view_settings.view_transform = "Standard"
w = bpy.data.worlds.new("w"); w.color = (0.62, 0.64, 0.68); sc.world = w
sc.render.resolution_x = sc.render.resolution_y = px
cd = bpy.data.cameras.new("c"); cam = bpy.data.objects.new("c", cd); sc.collection.objects.link(cam); sc.camera = cam
cd.type = "ORTHO"; cd.ortho_scale = 1.1 * L
views = {"+X": ((math.pi / 2, 0, math.pi / 2), (3 * L, 0, 0)), "-Y(front)": ((math.pi / 2, 0, 0), (0, -3 * L, 0)), "top": ((0, 0, 0), (0, 0, 3 * L)), "+Y": ((math.pi / 2, 0, math.pi), (0, 3 * L, 0))}
tiles = []
for n, (e, off) in views.items():
    cam.rotation_euler = e; cam.location = Vector(ctr) + Vector(off)
    sc.render.filepath = out + f".{len(tiles)}.png"; bpy.ops.render.render(write_still=True); tiles.append(sc.render.filepath)
cd.type = "PERSP"; cd.lens = 50
d = Vector((1, -0.8, 0.6)).normalized() * 1.6 * L
cam.location = Vector(ctr) + d; cam.rotation_euler = (-d).to_track_quat("-Z", "Y").to_euler()
sc.render.filepath = out + ".4.png"; bpy.ops.render.render(write_still=True); tiles.append(sc.render.filepath)
print("VIEW", out, "bbox", lo.round(2).tolist(), hi.round(2).tolist())
