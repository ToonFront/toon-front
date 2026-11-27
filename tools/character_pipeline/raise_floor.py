"""Raise the inside floor of an open hull (a boat, a tub) so a flat water plane does not show inside it.

usage: blender -b --factory-startup --python raise_floor.py -- <in.glb> <out.glb> <floor_m>

Every vertex that lies lower than <floor_m> above the lowest point and faces up (or is seen from straight above)
moves up to that height. The outside of a hull that widens upward faces down, so it keeps its shape; the floor
under a seat faces up, so it moves with the rest.
An image-to-mesh boat comes out with its floor a few centimetres above the keel; afloat with a 0.3 m draught the
sea would stand inside it.
"""
import sys

import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree

src, dst, floor = sys.argv[sys.argv.index("--") + 1:]
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=src, merge_vertices=True)
moved = 0
for ob in [o for o in bpy.data.objects if o.type == "MESH"]:
    me, world = ob.data, ob.matrix_world
    points = [world @ v.co for v in me.vertices]
    tree = BVHTree.FromPolygons(points, [p.vertices for p in me.polygons])
    low, top = min(p.z for p in points), max(p.z for p in points) + 1.0
    level = low + float(floor)
    for v, at in zip(me.vertices, points):
        if at.z >= level:
            continue
        hit = tree.ray_cast(Vector((at.x, at.y, top)), Vector((0, 0, -1)))[0]
        faces_up = (world.to_3x3() @ v.normal).normalized().z > 0.05
        if faces_up or (hit is not None and hit.z - at.z < 0.01):
            v.co = world.inverted() @ Vector((at.x, at.y, level))
            moved += 1
    me.update()
print(f"FLOOR raised {moved} vertices to {float(floor):.2f} m above the lowest point")
bpy.ops.export_scene.gltf(filepath=dst, export_format="GLB")
