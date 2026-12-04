"""Shared helpers for the scripted asset kit (Blender, headless).

Conventions, the same for every asset:
- Metres. Blender axes: +X right, +Y forward (away from the holder / into the map's -Z), +Z up. The glTF exporter
  turns Blender +Y into Godot -Z, so a part modelled along +Y points forward in the game.
- Every part is a bevelled, flat-shaded solid with one flat-colour material. The game's ToonKit.restyle() turns
  each material into the toon shader and keeps its colour.
- Named empties carry gameplay positions (muzzle, grips, attach points). marker() takes its axes in GAME space.
"""
import math
from pathlib import Path

import bmesh
import bpy
from mathutils import Matrix, Vector

PALETTE = {   # one place for the kit's colours, sRGB hex. The order is the shared palette texture: append only.
    "iron": "3b3f47", "steel": "8a9099", "brass": "c9973a", "wood": "7a4a2a", "wood_dark": "4f2f1c",
    "navy": "24427a", "navy_light": "4f74b8", "smuggler_red": "9e2f2a", "ochre": "c99a2e",
    "rubber": "22242a", "bone": "e6dcc6",
    "stone_a": "c9b38a", "stone_b": "b9a27c", "stone_c": "d6c39c", "mortar": "8c7a5e",
    "plaster": "ead9b8", "plaster_shade": "d3bf98", "plank_a": "8a6a45", "plank_b": "76583a", "plank_c": "9c7b52",
    "tile_a": "c2603c", "tile_b": "a94f32", "rope": "c8ae7a", "canvas": "e3d4b0", "glass_warm": "ffd98a",
    "leaf": "5f9e45", "leaf_dark": "3f7a3a", "sand": "d9c08a", "burlap": "b08d57", "burlap_dark": "8a6a3e",
    "slate": "5a6670", "sea_green": "2f8f7a", "ice": "cfe6ee", "fish": "aab4bc",
    "crate_wood": "bd8c52",   # the map's whole crate (scenes/props/crate.tscn albedo 0.74 0.55 0.32): its stage models match it
}
GLOW = {"glass_warm"}   # colours that light up: their faces sit in the palette's glow row (see _palette_material)


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def _linear(c: float) -> float:
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def material(name: str):
    mat = bpy.data.materials.get(name)
    if mat:
        return mat
    hexa = PALETTE[name]
    rgb = [_linear(int(hexa[i:i + 2], 16) / 255) for i in (0, 2, 4)]
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes["Principled BSDF"]
    bsdf.inputs["Base Color"].default_value = (*rgb, 1.0)
    bsdf.inputs["Roughness"].default_value = 0.8
    mat.diffuse_color = (*rgb, 1.0)   # what the preview render shows
    return mat


def _finish(bm, name: str, colour: str, bevel: float, rot=(0.0, 0.0, 0.0), at=(0.0, 0.0, 0.0), parent=None):
    if bevel > 0:
        bmesh.ops.bevel(bm, geom=list(bm.edges), offset=bevel, segments=1, affect="EDGES", profile=0.5)
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    mesh.materials.append(material(colour))
    ob = bpy.data.objects.new(name, mesh)
    ob.rotation_euler = [math.radians(a) for a in rot]
    ob.location = at
    ob.parent = parent
    bpy.context.scene.collection.objects.link(ob)
    return ob


def box(name, colour, lo, hi, bevel=0.004, rot=(0, 0, 0), parent=None):
    """Axis-aligned box from corner lo to corner hi; rot (degrees) turns it about its own centre."""
    lo, hi = Vector(lo), Vector(hi)
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    bmesh.ops.scale(bm, vec=hi - lo, verts=bm.verts)
    return _finish(bm, name, colour, bevel, rot, (lo + hi) / 2, parent)


def tube(name, colour, start, end, r0, r1=None, sides=12, bevel=0.0, parent=None):
    """Capped cone or cylinder from start to end with radius r0 at start and r1 at end."""
    start, end = Vector(start), Vector(end)
    axis = end - start
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, segments=sides, radius1=r0, radius2=r0 if r1 is None else r1,
                          depth=axis.length)
    ob = _finish(bm, name, colour, bevel, parent=parent)
    ob.rotation_mode = "QUATERNION"
    ob.rotation_quaternion = Vector((0, 0, 1)).rotation_difference(axis.normalized())
    ob.location = (start + end) / 2
    return ob


def scale_parts(factor: float):
    """Scale every mesh part about the origin (markers stay where they are put)."""
    for ob in bpy.context.scene.objects:
        if ob.type == "MESH":
            ob.location = ob.location * factor
            ob.scale = (factor, factor, factor)


def marker(name, at, forward=(0, 0, -1), up=(0, 1, 0), parent=None):
    """Named empty. `at` is in Blender space; forward (the empty's -Z) and up (its +Y) are in GAME space."""
    # The exporter maps an empty's local +Y to the game's -Z and its local +Z to the game's +Y.
    to_blender = lambda v: Vector((v[0], -v[2], v[1]))
    y = to_blender(forward).normalized()
    z = to_blender(up).normalized()
    x = y.cross(z).normalized()
    z = x.cross(y)
    ob = bpy.data.objects.new(name, None)
    ob.empty_display_size = 0.03
    ob.matrix_world = Matrix.Translation(Vector(at)) @ Matrix((x, y, z)).transposed().to_4x4()
    bpy.context.scene.collection.objects.link(ob)
    if parent:
        world = ob.matrix_world.copy()
        ob.parent = parent
        ob.matrix_world = world
    return ob


def _preview(preview: Path, lo: Vector, hi: Vector, view):
    scene = bpy.context.scene
    scene.render.engine = "BLENDER_WORKBENCH"
    scene.display.shading.light = "STUDIO"
    scene.display.shading.color_type = "MATERIAL"
    scene.display.shading.show_cavity = True
    scene.view_settings.view_transform = "Standard"
    scene.world = bpy.data.worlds.new("w")
    scene.render.resolution_x, scene.render.resolution_y = 900, 600
    centre, span = (lo + hi) / 2, max(hi - lo)
    cam_data = bpy.data.cameras.new("cam")
    cam_data.type = "ORTHO"
    cam_data.ortho_scale = span * 1.9
    cam = bpy.data.objects.new("cam", cam_data)
    scene.collection.objects.link(cam)
    cam.location = centre + Vector(view).normalized() * 50
    cam.rotation_euler = (centre - cam.location).to_track_quat("-Z", "Y").to_euler()
    scene.camera = cam
    scene.render.filepath = str(preview)
    bpy.ops.render.render(write_still=True)
    bpy.data.objects.remove(cam)


def _palette_material():
    """One material for every kit asset: a strip of colour swatches, one per PALETTE entry, in two equal rows.

    A face's U picks the colour. Its V picks the row: game UV.y 0.75 is a plain surface, 0.25 is a glowing one
    (GLOW). One material cannot carry emission for some faces only, so the row is the flag; the game's kit
    shader lights faces with UV.y < 0.5. A reader that ignores the row still shows the right colour.
    """
    names = list(PALETTE)
    swatch = 16
    img = bpy.data.images.new("kit_palette", swatch * len(names), 2 * swatch)
    pixels = []
    for _ in range(2 * swatch):
        for name in names:
            rgb = [int(PALETTE[name][i:i + 2], 16) / 255 for i in (0, 2, 4)]
            pixels.extend([*rgb, 1.0] * swatch)
    img.pixels = pixels
    img.pack()
    mat = bpy.data.materials.new("kit_palette")
    mat.use_nodes = True
    tex = mat.node_tree.nodes.new("ShaderNodeTexImage")
    tex.image = img
    tex.interpolation = "Closest"
    bsdf = mat.node_tree.nodes["Principled BSDF"]
    bsdf.inputs["Roughness"].default_value = 0.8
    mat.node_tree.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    # Blender V is the game's 1 - V
    return mat, {name: ((i + 0.5) / len(names), 0.75 if name in GLOW else 0.25) for i, name in enumerate(names)}


def export(dst: Path, preview: Path | None = None, view=(1.0, -1.6, 0.6)):
    """Write the scene as one GLB: all parts joined into ONE mesh with ONE material (the palette strip), so an
    asset is one draw call and equal assets batch. Empties stay as nodes. With `preview`, also a PNG to look at."""
    dst.parent.mkdir(parents=True, exist_ok=True)
    bpy.context.view_layer.update()   # matrix_world of freshly made parts
    meshes = [ob for ob in bpy.context.scene.objects if ob.type == "MESH"]
    lo = Vector([min((ob.matrix_world @ Vector(c))[i] for ob in meshes for c in ob.bound_box) for i in range(3)])
    hi = Vector([max((ob.matrix_world @ Vector(c))[i] for ob in meshes for c in ob.bound_box) for i in range(3)])
    if preview:
        _preview(preview, lo, hi, view)
    mat, column = _palette_material()
    for ob in meshes:
        uv = column[ob.data.materials[0].name]
        layer = ob.data.uv_layers.new(name="UVMap")
        for loop in layer.data:
            loop.uv = uv
        ob.data.materials.clear()
        ob.data.materials.append(mat)
    bpy.ops.object.select_all(action="DESELECT")
    for ob in meshes:
        ob.select_set(True)
    bpy.context.view_layer.objects.active = meshes[0]
    bpy.ops.object.join()
    joined = bpy.context.view_layer.objects.active
    joined.name = joined.data.name = dst.stem
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    tris = sum(len(p.vertices) - 2 for p in joined.data.polygons)
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.export_scene.gltf(filepath=str(dst), export_format="GLB", export_apply=True, export_yup=True)
    print(f"KIT wrote {dst.name}: {tris} tris, {len(meshes)} parts, size x={hi.x - lo.x:.2f} y={hi.y - lo.y:.2f} "
          f"z={hi.z - lo.z:.2f} m, {dst.stat().st_size / 1024:.0f} KB")
