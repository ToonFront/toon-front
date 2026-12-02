class_name ToonKit
extends RefCounted
# Builds and caches the toon materials that code needs (scenes point at shaders/toon.gdshader themselves).
# Every material is shared: ten Troopers and their twenty guns cost a handful of materials, not hundreds.

const TOON_SHADER: Shader = preload("res://shaders/toon.gdshader")
const OUTLINE_SHADER: Shader = preload("res://shaders/outline.gdshader")

static var _flat: Dictionary = {}       # "colour|rim" -> ShaderMaterial
static var _converted: Dictionary = {}  # content_key(source, look) -> ShaderMaterial

## A flat-colour toon material
static func flat(color: Color, rim: float = 0.0) -> ShaderMaterial:
	var key := "%s|%.2f" % [color.to_html(), rim]
	if not _flat.has(key):
		var material := ShaderMaterial.new()
		material.shader = TOON_SHADER
		material.set_shader_parameter("albedo", color)
		material.set_shader_parameter("rim_amount", rim)
		_flat[key] = material
	return _flat[key]

## The toon version of an imported material: same colour, same texture (and normal map), banded light instead
## of PBR. `look` may carry rim, boost (colour gain), gamma (dark lift), fill (shade band) and glow (the world
## kit's glowing palette row), paint (the painted layer), soften and saturation (a baked texture pulled toward
## the palette look), tint (a Color multiplied in), band (the lit edge's softness) and normal (the share of the
## normal map's strength): see toon.gdshader.
static func from_material(source: BaseMaterial3D, look: Dictionary = {}) -> ShaderMaterial:
	var key := content_key(source, look)
	if not _converted.has(key):
		var boost: float = look.get("boost", 1.0)
		var material := ShaderMaterial.new()
		material.shader = TOON_SHADER
		var tint: Color = look.get("tint", Color.WHITE)
		material.set_shader_parameter("albedo", Color(source.albedo_color.r * boost * tint.r, source.albedo_color.g * boost * tint.g, source.albedo_color.b * boost * tint.b))
		if source.albedo_texture:
			material.set_shader_parameter("albedo_tex", source.albedo_texture)
		if source.normal_enabled and source.normal_texture:
			material.set_shader_parameter("normal_tex", source.normal_texture)
			material.set_shader_parameter("normal_strength", source.normal_scale * float(look.get("normal", 1.0)))
		material.set_shader_parameter("band_soft", look.get("band", 0.05))
		material.set_shader_parameter("rim_amount", look.get("rim", 0.0))
		material.set_shader_parameter("albedo_gamma", look.get("gamma", 1.0))
		material.set_shader_parameter("shade_fill", look.get("fill", 0.0))
		material.set_shader_parameter("palette_glow", look.get("glow", 0.0))
		material.set_shader_parameter("paint", look.get("paint", 0.0))
		material.set_shader_parameter("tex_soften", look.get("soften", 0.0))
		material.set_shader_parameter("tex_saturation", look.get("saturation", 1.0))
		_converted[key] = material
	return _converted[key]

## The cache key: exactly the fields from_material reads. Keyed on the source's instance id, a per-unit copy of a
## material (role_look converts each unit's own mesh material) added an entry a match that held its textures for
## the whole session (feature leaks: 207 -> 323 entries over 3 matches). Equal sources now share one material.
static func content_key(source: BaseMaterial3D, look: Dictionary) -> String:
	var albedo_tex := source.albedo_texture.get_instance_id() if source.albedo_texture else 0
	var normal_tex := source.normal_texture.get_instance_id() if source.normal_enabled and source.normal_texture else 0
	return "%s|%d|%d|%.4f|%s" % [source.albedo_color.to_html(), albedo_tex, normal_tex, source.normal_scale, str(look)]

## Gives every surface under `root` the toon version of the material it already has (textures are kept)
static func restyle(root: Node, look: Dictionary = {}) -> void:
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		if mesh_instance.mesh == null:
			continue
		for surface in mesh_instance.mesh.get_surface_count():
			var source := mesh_instance.get_active_material(surface) as BaseMaterial3D
			if source:
				mesh_instance.set_surface_override_material(surface, from_material(source, look))

## A team-colour outline, one per unit (its colour pulses when the unit burns)
static func outline(color: Color, width_px: float) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = OUTLINE_SHADER
	material.set_shader_parameter("outline_color", color)
	material.set_shader_parameter("width_px", width_px)
	return material
