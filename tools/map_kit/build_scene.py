#!/usr/bin/env python3
"""Builds a map scene (.tscn) from a layout file: you author the west half, the east half is made by mirroring.

usage: python3 tools/map_kit/build_scene.py tools/map_kit/layouts/<id>.json

A layout is JSON (see layouts/lighthouse.json):
  "scene":   where to write the scene, relative to the project ("scenes/environment/map_<id>.tscn")
  "def":     the map's data file ("res://data/maps/<id>.tres"): the bounds and the sea level are read from it
  "west":    pieces on the west half (x < 0). Each becomes <name>West, and its twin <name>East at (-x, z) turned
             to -yaw. A twin may wear other art ("east_scene") only with the same collision: both get
             "collider_from": 3 (KitPiece GIVEN_BOX) and the same "given_box" [x, y, z] unless the two scenes are
             twin kit pieces with one chassis (bastion_breach / cargo_wall).
  "middle":  pieces on the middle line (x = 0): they must be symmetric themselves (a lighthouse, a box)
  "dressing":art outside the play area (boats, piers in the sea, rocks): never mirrored, never on the navmesh
  "scenery": far rocks on the horizon, [name, x, z, yaw, width, height, depth] (no collision): a flat-topped
             island, or with an 8th field "stack" a sea stack (a tall tapering rock pillar with a tuft on top)
  "wildlife": the Wildlife node's places (scripts/wildlife.gd: gull_circles, gull_perches, beach_half_x,
             beach_z, hen_yard, parrot_perch, fish_water)
  "tufts":   grass tufts at the foot of walls: [[x0, z0, x1, z1], ...] (the ground shader takes 8)
  "draw_distance": {scene: metres} small dressing is not drawn from further away (KitPiece.draw_distance): the
             render budget's lever, a crate across the map costs triangles and shows as a few pixels
A piece: {"name", "scene" ("kit/crate" = res://scenes/kit/crate.tscn, "hero/cannon", "env/district_hall"),
          "at": [x, z], "yaw": degrees, "props": {KitPiece property: value}, "east_scene", "east_props", "east_yaw"}
          "east_yaw" turns the east twin's ART another way than the mirror would (a shop front toward its square):
          only for a piece whose collider is the same after that turn (a square block); static_lint's mirror
          check fails anything else.
Pieces stand on the terrain at load (scripts/map_root.gd), so a layout gives x and z only.
"""
import json
import math
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCENE_DIRS = {"kit": "res://scenes/kit/", "hero": "res://scenes/hero_props/", "env": "res://scenes/environment/", "props": "res://scenes/props/"}
# Twin kit pieces that share one collision chassis: a west/east pair of them needs no given box
TWINS = {frozenset({"kit/bastion_breach", "kit/cargo_wall"}), frozenset({"kit/flag_pole_blue", "kit/flag_pole_red"}), frozenset({"kit/stall_blue", "kit/stall_red"}), frozenset({"kit/bastion_tower", "kit/warehouse"}),
         frozenset({"kit/fort_wall", "kit/river_wall"}), frozenset({"kit/gate_tower", "kit/fish_shop"}), frozenset({"kit/gate_span", "kit/market_roof"}),
         frozenset({"kit/drawbridge", "kit/stone_bridge"}), frozenset({"kit/stall_blue", "kit/fish_stall"}), frozenset({"kit/stall_red", "kit/fish_stall"}),
         frozenset({"kit/bastion_tower", "kit/fish_hall"}), frozenset({"kit/gate_rack", "kit/fish_stall"}), frozenset({"kit/gate_rack", "kit/stall_blue"})}
GIVEN_BOX = 3   # KitPiece.ColliderFrom.GIVEN_BOX


def num(v: float) -> str:
    v = round(float(v), 5)
    if v == 0:
        return "0"
    return str(int(v)) if v == int(v) else repr(v)


def transform(x: float, y: float, z: float, yaw_deg: float = 0.0) -> str:
    c, s = math.cos(math.radians(yaw_deg)), math.sin(math.radians(yaw_deg))
    c, s = round(c, 5), round(s, 5)
    return "Transform3D(%s, 0, %s, 0, 1, 0, %s, 0, %s, %s, %s, %s)" % (num(c), num(s), num(-s), num(c), num(x), num(y), num(z))


def value(v) -> str:
    """A JSON value as Godot text: [x, y, z] -> Vector3, [r, g, b, a] (key ends in tint/color) -> Color"""
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return num(v)
    if isinstance(v, list) and len(v) == 3:
        return "Vector3(%s)" % ", ".join(num(c) for c in v)
    if isinstance(v, list) and len(v) == 4:
        return "Color(%s)" % ", ".join(num(c) for c in v)
    if isinstance(v, list) and len(v) == 2:
        return "Vector2(%s)" % ", ".join(num(c) for c in v)
    return '"%s"' % v


def read_def(def_path: str) -> dict:
    text = (ROOT / def_path.replace("res://", "")).read_text()
    out = {}
    for key in ("play_half_x", "play_north", "play_south", "sea_level"):
        m = re.search(r"^%s = (-?[\d.]+)" % key, text, re.M)
        out[key] = float(m.group(1)) if m else None
    for key in ("mesh_min", "mesh_max"):
        m = re.search(r"^%s = Vector2i\((-?\d+), (-?\d+)\)" % key, text, re.M)
        out[key] = (int(m.group(1)), int(m.group(2)))
    return out


def mirrored(layout: dict) -> list:
    """The west pieces and their east twins, then the middle pieces: [(name, scene, x, z, yaw, props)]"""
    out = []
    far = layout.get("draw_distance", {})
    for p in layout.get("west", []):
        x, z = p["at"]
        if x >= 0:
            sys.exit(f"west piece {p['name']} stands at x = {x}: the west half is x < 0")
        yaw = p.get("yaw", 0.0)
        west_scene, east_scene = p["scene"], p.get("east_scene", p["scene"])
        west_props, east_props = dict(p.get("props", {})), dict(p.get("east_props", p.get("props", {})))
        if west_scene != east_scene and frozenset({west_scene, east_scene}) not in TWINS:
            # two looks, one obstacle: the same box on both
            if "given_box" not in west_props:
                sys.exit(f"{p['name']}: {west_scene} and {east_scene} differ; give it a \"given_box\" so both collide the same")
            for props in (west_props, east_props):
                props["collider_from"] = GIVEN_BOX
                props["given_box"] = west_props["given_box"]
        for sc, props in ((west_scene, west_props), (east_scene, east_props)):
            if sc in far and "draw_distance" not in props:
                props["draw_distance"] = far[sc]
        out.append((p["name"] + "West", west_scene, x, z, yaw, west_props))
        out.append((p["name"] + "East", east_scene, -x, z, p.get("east_yaw", -yaw), east_props))
    for p in layout.get("middle", []):
        x, z = p["at"]
        if abs(x) > 1e-6:
            sys.exit(f"middle piece {p['name']} stands at x = {x}: the middle line is x = 0")
        out.append((p["name"], p["scene"], 0.0, z, p.get("yaw", 0.0), dict(p.get("props", {}))))
    return out


def build(layout_path: Path) -> Path:
    layout = json.loads(layout_path.read_text())
    d = read_def(layout["def"])
    pieces = mirrored(layout)
    dressing = [(p["name"], p["scene"], p["at"][0], p["at"][1], p.get("yaw", 0.0), dict(p.get("props", {})), p.get("y")) for p in layout.get("dressing", [])]
    scenes = sorted({p[1] for p in pieces} | {p[1] for p in dressing})
    ext = ['[ext_resource type="Script" path="res://scripts/map_root.gd" id="1_root"]',
           f'[ext_resource type="Resource" path="{layout["def"]}" id="2_def"]',
           '[ext_resource type="Script" path="res://scripts/terrain.gd" id="3_terrain"]',
           '[ext_resource type="Script" path="res://scripts/wildlife.gd" id="4_wildlife"]',
           '[ext_resource type="Shader" path="res://shaders/ground.gdshader" id="5_ground"]',
           '[ext_resource type="Shader" path="res://shaders/sea.gdshader" id="6_sea"]',
           '[ext_resource type="Shader" path="res://shaders/toon.gdshader" id="7_toon"]']
    ids = {}
    for i, sc in enumerate(scenes):
        kind, name = sc.split("/", 1)
        ids[sc] = f"s{i}_{name}"
        ext.append(f'[ext_resource type="PackedScene" path="{SCENE_DIRS[kind]}{name}.tscn" id="{ids[sc]}"]')
    half_x, north, south, sea = d["play_half_x"], d["play_north"], d["play_south"], d["sea_level"]
    (mx0, mz0), (mx1, mz1) = d["mesh_min"], d["mesh_max"]
    width, depth = 2 * half_x + 3.0, south - north + 2.0
    sub = f'''[sub_resource type="NavigationMesh" id="NavigationMesh_map"]
agent_height = 2.0
agent_radius = 0.75
geometry_parsed_geometry_type = 1
cell_size = 0.25
cell_height = 0.25
agent_max_climb = 0.5
agent_max_slope = 45.0
region_min_size = 12.0

[sub_resource type="FastNoiseLite" id="FastNoiseLite_detail"]
noise_type = 1
seed = 3
frequency = 0.02
fractal_octaves = 3

[sub_resource type="NoiseTexture2D" id="NoiseTexture2D_detail"]
width = 256
height = 256
seamless = true
noise = SubResource("FastNoiseLite_detail")

[sub_resource type="ShaderMaterial" id="ShaderMaterial_ground"]
shader = ExtResource("5_ground")
shader_parameter/noise_tex = SubResource("NoiseTexture2D_detail")

[sub_resource type="ShaderMaterial" id="ShaderMaterial_sea"]
shader = ExtResource("6_sea")
shader_parameter/noise_tex = SubResource("NoiseTexture2D_detail")

[sub_resource type="PlaneMesh" id="PlaneMesh_sea"]
material = SubResource("ShaderMaterial_sea")
size = Vector2(2400, 2400)

[sub_resource type="ShaderMaterial" id="ShaderMaterial_cliff"]
shader = ExtResource("7_toon")
shader_parameter/albedo = Color(0.44, 0.34, 0.28, 1)
shader_parameter/stripe_period = 3.2
shader_parameter/stripe_axis = Vector3(0, 1, 0)
shader_parameter/stripe_dark = 0.16

[sub_resource type="ShaderMaterial" id="ShaderMaterial_green"]
shader = ExtResource("7_toon")
shader_parameter/albedo = Color(0.4, 0.58, 0.3, 1)

[sub_resource type="CylinderMesh" id="CylinderMesh_cliff"]
material = SubResource("ShaderMaterial_cliff")
top_radius = 0.72
bottom_radius = 1.0
height = 1.0
radial_segments = 9
rings = 1

[sub_resource type="CylinderMesh" id="CylinderMesh_cliff_top"]
material = SubResource("ShaderMaterial_green")
top_radius = 0.6
bottom_radius = 0.74
height = 1.0
radial_segments = 9
rings = 1

[sub_resource type="CylinderMesh" id="CylinderMesh_stack"]
material = SubResource("ShaderMaterial_cliff")
top_radius = 0.42
bottom_radius = 1.0
height = 1.0
radial_segments = 7
rings = 2

[sub_resource type="BoxShape3D" id="BoxShape3D_wall_ns"]
size = Vector3({num(width)}, 12, 1)

[sub_resource type="BoxShape3D" id="BoxShape3D_wall_ew"]
size = Vector3(1, 12, {num(depth)})

[sub_resource type="BoxShape3D" id="BoxShape3D_bedrock"]
size = Vector3({num(mx1 - mx0 + 4)}, 1, {num(mz1 - mz0 + 6)})
'''
    tufts = layout.get("tufts", [])
    nodes = [f'''[node name="{layout["root_name"]}" type="Node3D"]
script = ExtResource("1_root")
def = ExtResource("2_def")
tuft_from = PackedVector2Array({", ".join(num(c) for t in tufts for c in t[:2])})
tuft_to = PackedVector2Array({", ".join(num(c) for t in tufts for c in t[2:])})

[node name="WorldEnvironment" type="WorldEnvironment" parent="."]

[node name="Sun" type="DirectionalLight3D" parent="."]

[node name="NavigationRegion3D" type="NavigationRegion3D" parent="."]
navigation_mesh = SubResource("NavigationMesh_map")

[node name="Ground" type="StaticBody3D" parent="NavigationRegion3D"]
collision_mask = 0
script = ExtResource("3_terrain")
material = SubResource("ShaderMaterial_ground")

[node name="Cover" type="Node3D" parent="NavigationRegion3D"]
''']
    for name, sc, x, z, yaw, props in pieces:
        lines = [f'[node name="{name}" parent="NavigationRegion3D/Cover" instance=ExtResource("{ids[sc]}")]', f"transform = {transform(x, 0, z, yaw)}"]
        lines += [f"{k} = {value(v)}" for k, v in sorted(props.items())]
        nodes.append("\n".join(lines) + "\n")
    nodes.append(f'''[node name="Boundary" type="Node3D" parent="."]

[node name="WallNorth" type="StaticBody3D" parent="Boundary"]
transform = {transform(0, 6, north - 0.5)}
collision_mask = 0

[node name="CollisionShape3D" type="CollisionShape3D" parent="Boundary/WallNorth"]
shape = SubResource("BoxShape3D_wall_ns")

[node name="WallSouth" type="StaticBody3D" parent="Boundary"]
transform = {transform(0, 6, south + 0.5)}
collision_mask = 0

[node name="CollisionShape3D" type="CollisionShape3D" parent="Boundary/WallSouth"]
shape = SubResource("BoxShape3D_wall_ns")

[node name="WallWest" type="StaticBody3D" parent="Boundary"]
transform = {transform(-half_x - 0.5, 6, (north + south) / 2)}
collision_mask = 0

[node name="CollisionShape3D" type="CollisionShape3D" parent="Boundary/WallWest"]
shape = SubResource("BoxShape3D_wall_ew")

[node name="WallEast" type="StaticBody3D" parent="Boundary"]
transform = {transform(half_x + 0.5, 6, (north + south) / 2)}
collision_mask = 0

[node name="CollisionShape3D" type="CollisionShape3D" parent="Boundary/WallEast"]
shape = SubResource("BoxShape3D_wall_ew")

[node name="Bases" type="Node3D" parent="."]

[node name="Flags" type="Node3D" parent="."]

[node name="Dressing" type="Node3D" parent="."]
''')
    for name, sc, x, z, yaw, props, y in dressing:
        lines = [f'[node name="{name}" parent="Dressing" instance=ExtResource("{ids[sc]}")]', f"transform = {transform(x, y if y is not None else 0, z, yaw)}"]
        lines += [f"{k} = {value(v)}" for k, v in sorted(props.items())]
        nodes.append("\n".join(lines) + "\n")
    wl = layout.get("wildlife", {})
    wl_lines = ['[node name="Wildlife" type="Node3D" parent="."]', 'script = ExtResource("4_wildlife")']
    for key in ("gull_circles", "gull_perches"):
        if key in wl:
            wl_lines.append(f"{key} = PackedVector3Array({', '.join(num(c) for p in wl[key] for c in p)})")
    for key in ("beach_half_x",):
        if key in wl:
            wl_lines.append(f"{key} = {num(wl[key])}")
    for key in ("beach_z",):
        if key in wl:
            wl_lines.append(f"{key} = Vector2({num(wl[key][0])}, {num(wl[key][1])})")
    for key in ("hen_yard", "fish_water"):
        if key in wl:
            wl_lines.append(f"{key} = Rect2({', '.join(num(c) for c in wl[key])})")
    if "parrot_perch" in wl:
        wl_lines.append(f"parrot_perch = Vector3({', '.join(num(c) for c in wl['parrot_perch'])})")
    nodes.append("\n".join(wl_lines) + "\n")
    nodes.append(f'''[node name="Scenery" type="Node3D" parent="."]

[node name="Sea" type="MeshInstance3D" parent="Scenery"]
transform = {transform(0, sea, 0)}
mesh = SubResource("PlaneMesh_sea")
cast_shadow = 0
''')
    for row in layout.get("scenery", []):
        name, x, z, yaw, w, h, dpt = row[:7]
        stack = len(row) > 7 and row[7] == "stack"
        top_w, top_d, top_y = (w * 0.44, dpt * 0.44, h + 0.3) if stack else (w * 0.98, dpt * 0.988, h + 0.55)
        nodes.append(f'''[node name="{name}" type="Node3D" parent="Scenery"]
transform = {transform(x, sea, z, yaw)}

[node name="Rock" type="MeshInstance3D" parent="Scenery/{name}"]
transform = Transform3D({num(w)}, 0, 0, 0, {num(h)}, 0, 0, 0, {num(dpt)}, 0, {num(h / 2)}, 0)
mesh = SubResource("{"CylinderMesh_stack" if stack else "CylinderMesh_cliff"}")

[node name="Top" type="MeshInstance3D" parent="Scenery/{name}"]
transform = Transform3D({num(top_w)}, 0, 0, 0, {"0.8" if stack else "1.3"}, 0, 0, 0, {num(top_d)}, 0, {num(top_y)}, 0)
mesh = SubResource("CylinderMesh_cliff_top")
''')
    nodes.append('''[node name="Bedrock" type="Node3D" parent="."]

[node name="Slab" type="StaticBody3D" parent="Bedrock"]
transform = Transform3D(1, 0, 0, 0, 1, 0, 0, 0, 1, 0, -2.6, 0)
collision_mask = 0

[node name="CollisionShape3D" type="CollisionShape3D" parent="Bedrock/Slab"]
shape = SubResource("BoxShape3D_bedrock")
''')
    steps = len(ext) + sub.count("[sub_resource") + 1
    text = f"[gd_scene load_steps={steps} format=3]\n\n" + "\n".join(ext) + "\n\n" + sub + "\n" + "\n".join(nodes)
    out = ROOT / layout["scene"]
    out.write_text(text)
    west = sum(1 for p in pieces if p[0].endswith("West"))
    print(f"MAPKIT wrote {out.relative_to(ROOT)}: {west} west pieces + {west} mirrored east twins, "
          f"{len(pieces) - 2 * west} on the middle line, {len(dressing)} dressing, {len(layout.get('scenery', []))} far rocks")
    return out


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    build(Path(sys.argv[1]))
