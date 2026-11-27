"""Blender headless: import a GLB, print mesh stats, render a 4-view contact sheet.

usage: blender -b --factory-startup --python inspect_glb.py -- <glb> <out_png>
"""
import math
import sys
from pathlib import Path

import bpy
from mathutils import Vector

argv = sys.argv[sys.argv.index("--") + 1:]
glb = Path(argv[0]).resolve()
out_png = Path(argv[1]).resolve()

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=str(glb))
meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]


def islands(mesh) -> int:
    parent = list(range(len(mesh.vertices)))

    def find(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i

    for e in mesh.edges:
        a, b = find(e.vertices[0]), find(e.vertices[1])
        if a != b:
            parent[a] = b
    return len({find(i) for i in range(len(parent))})


lo = Vector((1e9,) * 3)
hi = Vector((-1e9,) * 3)
for o in meshes:
    m = o.data
    m.calc_loop_triangles()
    print(f"STAT {o.name}: verts={len(m.vertices)} tris={len(m.loop_triangles)} "
          f"islands={islands(m)} materials={len(m.materials)} uv={len(m.uv_layers)}")
    for v in o.bound_box:
        w = o.matrix_world @ Vector(v)
        lo = Vector(map(min, lo, w))
        hi = Vector(map(max, hi, w))
size = hi - lo
center = (hi + lo) / 2
print(f"STAT bbox size x={size.x:.3f} y={size.y:.3f} z={size.z:.3f}  min_z={lo.z:.3f}")
print("STAT armatures:", len([o for o in bpy.context.scene.objects if o.type == 'ARMATURE']),
      "images:", [(i.name, tuple(i.size)) for i in bpy.data.images])

scene = bpy.context.scene
scene.render.engine = "BLENDER_WORKBENCH"
scene.display.shading.light = "STUDIO"
scene.display.shading.color_type = "TEXTURE"
scene.render.film_transparent = False
scene.view_settings.view_transform = "Standard"
scene.world = bpy.data.worlds.new("w")
scene.render.resolution_x = 512
scene.render.resolution_y = 640
scene.render.image_settings.file_format = "PNG"

cam_data = bpy.data.cameras.new("cam")
cam_data.type = "ORTHO"
cam_data.ortho_scale = max(size) * 1.15
cam = bpy.data.objects.new("cam", cam_data)
scene.collection.objects.link(cam)
scene.camera = cam

dist = max(size) * 3
tiles = []
for name, deg in (("front", 0), ("right", 90), ("back", 180), ("three_q", 35), ("flat", 0)):
    scene.display.shading.light = "FLAT" if name == "flat" else "STUDIO"
    a = math.radians(deg)
    cam.location = center + Vector((math.sin(a) * dist, -math.cos(a) * dist, 0))
    cam.rotation_euler = (math.radians(90), 0, a)
    path = out_png.with_name(f"{out_png.stem}_{name}.png")
    scene.render.filepath = str(path)
    bpy.ops.render.render(write_still=True)
    tiles.append(path)
print("TILES", *tiles)
