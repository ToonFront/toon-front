# Blender, background: bake ambient occlusion of a character GLB's body at rest. Called by retone.py.
# These bodies have inside-out patches (the Smuggler boarder's left arm, the Marine's emblem): their AO is taken inside
# the body and comes out black. So the bake runs twice, as it is and turned inside out, and each texel keeps the lighter.
import sys
import bpy
import numpy as np
src, out = sys.argv[sys.argv.index("--") + 1:]
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=src)
sc = bpy.context.scene
sc.render.engine = "CYCLES"
sc.cycles.device = "CPU"
sc.cycles.samples = 48
sc.world = bpy.data.worlds.new("w")
sc.world.light_settings.distance = 0.35
body = max((o for o in sc.objects if o.type == "MESH"), key=lambda o: len(o.data.polygons))
for a in sc.objects:
    if a.type == "ARMATURE":
        a.data.pose_position = "REST"
img = bpy.data.images.new("ao", 1024, 1024)
for slot in body.material_slots:
    nodes = slot.material.node_tree.nodes
    t = nodes.new("ShaderNodeTexImage")
    t.image = img
    nodes.active = t
for o in sc.objects:
    o.select_set(o == body)
bpy.context.view_layer.objects.active = body
sc.render.bake.margin = 8
if "custom_normal" in body.data.attributes:
    body.data.attributes.remove(body.data.attributes["custom_normal"])
best = None
for turn in range(2):
    if turn:
        body.data.flip_normals()
    bpy.ops.object.bake(type="AO")
    px = np.empty(1024 * 1024 * 4, np.float32)
    img.pixels.foreach_get(px)
    best = px if best is None else np.maximum(best, px)
img.pixels.foreach_set(best)
img.filepath_raw = out
img.file_format = "PNG"
img.save()
print("BAKED", out, body.name, len(body.data.polygons), tuple(body.dimensions))
