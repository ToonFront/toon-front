"""Blender headless: TRELLIS.2 GLB -> game-ready static mesh.

Decimating the textured mesh directly smears the texture: the atlas has thousands of UV charts, and a collapse
across a welded seam interpolates between unrelated charts. So: take the watertight skin from solidify.py,
decimate THAT, unwrap it with xatlas, then bake base colour and a normal map from the untouched raw mesh onto it.

usage: blender -b --factory-startup --python clean_mesh.py -- <in.glb> <solid.glb> <out_stem> [target_tris=20000] [height=1.8] [tex=2048]
Writes <out_stem>.glb, <out_stem>_mixamo.obj (bare welded geometry for the Mixamo auto-rigger) and <out_stem>_tex/*.png.
"""
import os
import sys
from pathlib import Path

import bpy
import numpy as np
from mathutils import Vector

argv = sys.argv[sys.argv.index("--") + 1:]
src = Path(argv[0]).resolve()
solid_src = Path(argv[1]).resolve()
out_stem = Path(argv[2]).resolve()
target_tris = int(argv[3]) if len(argv) > 3 else 20000
height = float(argv[4]) if len(argv) > 4 else 1.8
tex_size = int(argv[5]) if len(argv) > 5 else 2048
out_stem.parent.mkdir(parents=True, exist_ok=True)
tex_dir = out_stem.parent / f"{out_stem.name}_tex"
tex_dir.mkdir(exist_ok=True)

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=str(src), merge_vertices=True)
meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]
bpy.ops.object.select_all(action="DESELECT")
for o in meshes:
    o.select_set(True)
bpy.context.view_layer.objects.active = meshes[0]
if len(meshes) > 1:
    bpy.ops.object.join()
hi = bpy.context.view_layer.objects.active
hi.name = "hi"
bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
for other in [o for o in bpy.context.scene.objects if o is not hi]:
    bpy.data.objects.remove(other)


def tri_count(o) -> int:
    o.data.calc_loop_triangles()
    return len(o.data.loop_triangles)


def only(*objs, active):
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = active


def island_labels(mesh) -> np.ndarray:
    n = len(mesh.vertices)
    parent = np.arange(n)
    edges = np.empty(len(mesh.edges) * 2, dtype=np.int64)
    mesh.edges.foreach_get("vertices", edges)

    def find(i):
        root = i
        while parent[root] != root:
            root = parent[root]
        while parent[i] != root:
            parent[i], i = root, parent[i]
        return root

    for a, b in edges.reshape(-1, 2):
        ra, rb = find(a), find(b)
        if ra != rb:
            parent[ra] = rb
    return np.array([find(i) for i in range(n)])


mesh = hi.data
print(f"CLEAN in: verts={len(mesh.vertices)} tris={tri_count(hi)}")

# Debris: cluster islands whose bounding boxes touch within 2% of the model size; keep the biggest cluster.
labels = island_labels(mesh)
co = np.empty(len(mesh.vertices) * 3)
mesh.vertices.foreach_get("co", co)
co = co.reshape(-1, 3)
ids, inverse, counts = np.unique(labels, return_inverse=True, return_counts=True)
k = len(ids)
lo_bb = np.full((k, 3), np.inf)
hi_bb = np.full((k, 3), -np.inf)
np.minimum.at(lo_bb, inverse, co)
np.maximum.at(hi_bb, inverse, co)
gap = 0.02 * float((co.max(0) - co.min(0)).max())
cluster = np.full(k, -1)
for seed in np.argsort(-counts):
    if cluster[seed] != -1:
        continue
    cluster[seed] = seed
    frontier = [seed]
    while frontier:
        i = frontier.pop()
        touch = np.all((lo_bb <= hi_bb[i] + gap) & (hi_bb >= lo_bb[i] - gap), axis=1) & (cluster == -1)
        for j in np.nonzero(touch)[0]:
            cluster[j] = seed
            frontier.append(j)
cluster_ids, cluster_inv = np.unique(cluster, return_inverse=True)
keep = cluster_ids[np.argmax(np.bincount(cluster_inv, weights=counts))]
drop_vert = cluster[inverse] != keep
print(f"CLEAN islands={k} clusters={len(cluster_ids)} debris_verts={int(drop_vert.sum())}")
if drop_vert.any():
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(mesh)
    bm.verts.ensure_lookup_table()
    bmesh.ops.delete(bm, geom=[bm.verts[i] for i in np.nonzero(drop_vert)[0]], context="VERTS")
    bm.to_mesh(mesh)
    bm.free()

# Scale to game height, feet on the ground plane, centred (before the bake, so both meshes share one space).
bb = [Vector(v) for v in hi.bound_box]
zmin, zmax = min(v.z for v in bb), max(v.z for v in bb)
scale = height / (zmax - zmin)
cx = (min(v.x for v in bb) + max(v.x for v in bb)) / 2
cy = (min(v.y for v in bb) + max(v.y for v in bb)) / 2
hi_offset = Vector((-cx * scale, -cy * scale, -zmin * scale))
hi.location = hi_offset
hi.scale = (scale,) * 3
only(hi, active=hi)
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

# Low-poly source: the watertight outer skin from solidify.py (same glTF frame as the raw mesh, so the same
# scale and offset line the two up). A collapse decimate on the raw mesh crumples it (layered, non-manifold),
# and Blender's voxel remesh turns it into a genus-1100 sponge that no unwrapper can chart.
before = set(bpy.context.scene.objects)
bpy.ops.import_scene.gltf(filepath=str(solid_src), merge_vertices=True)
lo = next(o for o in bpy.context.scene.objects if o not in before and o.type == "MESH")
only(lo, active=lo)
bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
for extra in [o for o in bpy.context.scene.objects if o not in before and o is not lo]:
    bpy.data.objects.remove(extra)
lo.name = "body"
lo.data.materials.clear()
while lo.data.uv_layers:
    lo.data.uv_layers.remove(lo.data.uv_layers[0])
lo.location = hi_offset
lo.scale = (scale,) * 3
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)


def genus(o) -> float:
    m = o.data
    return 1 - (len(m.vertices) - len(m.edges) + len(m.polygons)) / 2


print(f"CLEAN solid: tris={tri_count(lo)} genus={genus(lo):.0f}")
tris = tri_count(lo)
if tris > target_tris:
    mod = lo.modifiers.new("decimate", "DECIMATE")
    mod.ratio = target_tris / tris
    bpy.ops.object.modifier_apply(modifier=mod.name)
bpy.ops.object.mode_set(mode="EDIT")
bpy.ops.mesh.select_all(action="SELECT")
bpy.ops.mesh.delete_loose()
bpy.ops.mesh.select_all(action="SELECT")
bpy.ops.mesh.normals_make_consistent(inside=False)
bpy.ops.mesh.quads_convert_to_tris()
bpy.ops.object.mode_set(mode="OBJECT")
# Blender's Smart UV shatters this surface (3-4k charts at 20k tris, even on a smoothed copy), and the bake
# then bleeds at every chart edge. xatlas makes proper charts. It keeps face and corner order, so its UVs map
# straight onto the existing loops. Appended (not prepended) so Blender's own numpy stays in charge.
sys.path.append(str(Path(__file__).resolve().parent / ".venv/lib/python3.13/site-packages"))
import xatlas

me = lo.data
v = np.empty(len(me.vertices) * 3, dtype=np.float32)
me.vertices.foreach_get("co", v)
f = np.empty(len(me.polygons) * 3, dtype=np.uint32)
me.polygons.foreach_get("vertices", f)
atlas = xatlas.Atlas()
atlas.add_mesh(v.reshape(-1, 3), f.reshape(-1, 3))
pack = xatlas.PackOptions()
pack.resolution = tex_size
pack.padding = 6
atlas.generate(xatlas.ChartOptions(), pack)
_, x_indices, x_uvs = atlas[0]
uv_layer = me.uv_layers.new(name="UVMap")
uv_layer.data.foreach_set("uv", x_uvs[x_indices.reshape(-1)].astype(np.float32).reshape(-1))
print(f"CLEAN uv: charts={atlas.chart_count} utilisation={atlas.utilization:.2f}")
bpy.ops.object.shade_smooth()

# High-poly material -> emission, so the bake reads raw base colour whatever its metallic map says.
for mat in hi.data.materials:
    nt = mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    out_node = next(n for n in nt.nodes if n.type == "OUTPUT_MATERIAL")
    colour_src = bsdf.inputs["Base Color"].links[0].from_socket
    emit = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(colour_src, emit.inputs["Color"])
    nt.links.new(emit.outputs["Emission"], out_node.inputs["Surface"])

# The image-to-mesh export is a thin double wall. On some models (all six toon animals) its outer wall comes out
# black and only the inner wall carries the colour; the bake's rays stop at the outer wall. When a large share
# of the raw faces is black, drop those faces so the rays reach the coloured wall 1-2 voxels behind. A real
# black detail (an eye, an outline) is black on both walls, so it stays black.
src_img = colour_src.node.image if getattr(colour_src.node, "image", None) else None
if src_img is not None and hi.data.uv_layers.active is not None:
    w, h = src_img.size
    tex = np.empty(w * h * 4, dtype=np.float32)
    src_img.pixels.foreach_get(tex)
    tex = tex.reshape(h, w, 4)[:, :, :3].max(axis=2)
    hm = hi.data
    uv = np.empty(len(hm.loops) * 2, dtype=np.float32)
    hm.uv_layers.active.data.foreach_get("uv", uv)
    uv = uv.reshape(-1, 2) % 1.0
    loop_dark = tex[(uv[:, 1] * (h - 1)).astype(int), (uv[:, 0] * (w - 1)).astype(int)] < 0.06
    starts = np.empty(len(hm.polygons), dtype=np.int32)
    totals = np.empty(len(hm.polygons), dtype=np.int32)
    hm.polygons.foreach_get("loop_start", starts)
    hm.polygons.foreach_get("loop_total", totals)
    face_dark = np.logical_and.reduceat(loop_dark, starts)
    share = float(face_dark.mean())
    print(f"CLEAN raw black faces: {share:.2f}")
    if share > 0.25:
        only(hi, active=hi)
        hm.vertices.foreach_set("select", np.zeros(len(hm.vertices), dtype=bool))
        hm.edges.foreach_set("select", np.zeros(len(hm.edges), dtype=bool))
        hm.polygons.foreach_set("select", face_dark)
        bpy.ops.object.mode_set(mode="EDIT")
        bpy.ops.mesh.select_mode(type="FACE")
        bpy.ops.mesh.delete(type="FACE")
        bpy.ops.object.mode_set(mode="OBJECT")
        print(f"CLEAN stripped the black outer wall ({int(face_dark.sum())} faces)")

mat = bpy.data.materials.new("soldier")
mat.use_nodes = True
nt = mat.node_tree
bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
bsdf.inputs["Roughness"].default_value = 0.75
bsdf.inputs["Metallic"].default_value = 0.0
lo.data.materials.append(mat)
images = {}
for key, colourspace in (("albedo", "sRGB"), ("normal", "Non-Color")):
    img = bpy.data.images.new(f"{out_stem.name}_{key}", tex_size, tex_size, alpha=False)
    img.colorspace_settings.name = colourspace
    node = nt.nodes.new("ShaderNodeTexImage")
    node.image = img
    images[key] = (img, node)

scene = bpy.context.scene
scene.render.engine = "CYCLES"
scene.cycles.device = "CPU"
scene.cycles.samples = 4
bake = scene.render.bake
bake.use_selected_to_active = True
bake.cage_extrusion = 0.02 * height
bake.max_ray_distance = 0.04 * height
bake.margin = 12
only(hi, lo, active=lo)
for key, bake_type in (("albedo", "EMIT"), ("normal", "NORMAL")):
    img, node = images[key]
    nt.nodes.active = node
    bpy.ops.object.bake(type=bake_type)
    img.filepath_raw = str(tex_dir / f"{out_stem.name}_{key}.png")
    img.file_format = "PNG"
    img.save()
    if key == "albedo":
        # The image-to-mesh model now and then returns a near-black texture on a good shape (6 of 6 toon animals
        # with seed 0, fine with seed 7). A screenshot shows it late; this number shows it here.
        px = np.empty(tex_size * tex_size * 4, dtype=np.float32)
        img.pixels.foreach_get(px)
        mean = float(px.reshape(-1, 4)[:, :3].mean())
        print(f"CLEAN albedo mean={mean:.3f}")
        if mean < float(os.environ.get("MIN_ALBEDO", "0.09")):  # good props measure 0.13-0.35, bad ones 0.001-0.08
            sys.exit(f"clean_mesh.py: the baked colour is too dark (mean {mean:.3f}). The raw mesh has a bad "
                     "texture: delete build/<name>/raw.glb and build again with another seed (SEED=7 build_prop.sh ...)")
    print(f"CLEAN baked {key} -> {img.filepath_raw}")

nt.links.new(images["albedo"][1].outputs["Color"], bsdf.inputs["Base Color"])
nmap = nt.nodes.new("ShaderNodeNormalMap")
nt.links.new(images["normal"][1].outputs["Color"], nmap.inputs["Color"])
nt.links.new(nmap.outputs["Normal"], bsdf.inputs["Normal"])

bpy.data.objects.remove(hi)
bb = [Vector(v) for v in lo.bound_box]
size = [max(v[i] for v in bb) - min(v[i] for v in bb) for i in range(3)]
print(f"CLEAN out: verts={len(lo.data.vertices)} tris={tri_count(lo)} size x={size[0]:.2f} y={size[1]:.2f} z={size[2]:.2f}")

only(lo, active=lo)
bpy.ops.export_scene.gltf(filepath=str(out_stem.with_suffix(".glb")), export_format="GLB")
# For the Mixamo auto-rigger: geometry only, welded, in centimetres. It refused the textured FBX of this mesh
# ("Unknown error while generating motion") and rigged this file at once; merge_mixamo.py moves its weights back.
mixamo_obj = out_stem.with_name(out_stem.name + "_mixamo.obj")
bpy.ops.wm.obj_export(filepath=str(mixamo_obj), export_selected_objects=True, global_scale=100.0,
                      export_uv=False, export_normals=False, export_materials=False,
                      forward_axis="NEGATIVE_Z", up_axis="Y")
for p in (out_stem.with_suffix(".glb"), mixamo_obj):
    print(f"CLEAN wrote {p} ({p.stat().st_size / 1e6:.2f} MB)")
