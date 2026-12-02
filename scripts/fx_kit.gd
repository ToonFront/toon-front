class_name FxKit
extends RefCounted
# Shared meshes, textures and materials for the effects (tracers, flashes, sparks, status particles).
# Everything is built once in code and cached; no art asset is involved.

const GLOW_SHADER: Shader = preload("res://shaders/fx_glow.gdshader")

static var _soft_dot: GradientTexture2D = null
static var _soft_dot_alpha: GradientTexture2D = null
static var _fade_ramp: GradientTexture1D = null
static var _quad: QuadMesh = null
static var _tracer_mesh: ArrayMesh = null
static var _glow: Dictionary = {}
static var _particle_mats: Dictionary = {}

## The playback of a polyphonic voice (AudioStreamPolyphonic), started again first if a hush stopped it (lane fuse:
## the finale's quiet beat stops every playing player, and a stopped player has no playback: "Player is inactive").
## Null when the player is outside the tree.
static func voice(player: Node) -> AudioStreamPlaybackPolyphonic:
	if not player.is_inside_tree():
		return null
	if not player.get("playing"):
		player.call("play")
	return player.call("get_stream_playback") as AudioStreamPlaybackPolyphonic

## A white disc that falls off to black at the rim (for additive blending: black adds nothing)
static func soft_dot() -> Texture2D:
	if _soft_dot == null:
		_soft_dot = _radial([Color.WHITE, Color(0.55, 0.55, 0.55), Color.BLACK])
	return _soft_dot

## A white disc that fades to transparent at the rim (for mixed blending: a black rim draws as an opaque black square)
static func soft_dot_alpha() -> Texture2D:
	if _soft_dot_alpha == null:
		_soft_dot_alpha = _radial([Color.WHITE, Color(1, 1, 1, 0.55), Color(1, 1, 1, 0)])
	return _soft_dot_alpha

static func _radial(colors: Array) -> GradientTexture2D:
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.35, 1.0])
	gradient.colors = PackedColorArray(colors)
	var tex := GradientTexture2D.new()
	tex.gradient = gradient
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(0.5, 0.0)
	tex.width = 64
	tex.height = 64
	return tex

## Opaque to transparent over a particle's life
static func fade_ramp() -> Texture2D:
	if _fade_ramp == null:
		var gradient := Gradient.new()
		gradient.offsets = PackedFloat32Array([0.0, 0.6, 1.0])
		gradient.colors = PackedColorArray([Color.WHITE, Color(1, 1, 1, 0.8), Color(1, 1, 1, 0)])
		_fade_ramp = GradientTexture1D.new()
		_fade_ramp.gradient = gradient
	return _fade_ramp

static func quad() -> QuadMesh:
	if _quad == null:
		_quad = QuadMesh.new()
		_quad.size = Vector2.ONE
	return _quad

## Two crossed quads one unit long down -Z (tail at the origin, head at z = -1); UV.x runs tail to head
static func tracer_mesh() -> ArrayMesh:
	if _tracer_mesh == null:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for axis: Vector3 in [Vector3.RIGHT, Vector3.UP]:
			var side: Vector3 = axis * 0.5
			var corners: Array = [[-side, Vector2(0, 0)], [side, Vector2(0, 1)], [side + Vector3.FORWARD, Vector2(1, 1)], [-side + Vector3.FORWARD, Vector2(1, 0)]]
			for index: int in [0, 1, 2, 0, 2, 3]:
				st.set_uv(corners[index][1])
				st.add_vertex(corners[index][0])
		_tracer_mesh = st.commit()
	return _tracer_mesh

## The additive glow material; one per combination of its switches, tinted per instance.
## taper = a tracer streak (bright head, fading tail); dot_shape = a soft disc that faces the camera.
static func glow(taper: bool, energy: float, dot_shape: bool) -> ShaderMaterial:
	var key := "%s|%.1f|%s" % [taper, energy, dot_shape]
	if not _glow.has(key):
		var material := ShaderMaterial.new()
		material.shader = GLOW_SHADER
		material.set_shader_parameter("taper", taper)
		material.set_shader_parameter("energy", energy)
		if dot_shape:
			material.set_shader_parameter("shape_tex", soft_dot())
			material.set_shader_parameter("billboard", true)
		_glow[key] = material
	return _glow[key]

## A glow material of a node's own: a copy of the shared one, so the node can set its `tint`. The pools are
## small and fixed (tracers, impact flashes, one muzzle flash a weapon), and each node was its own draw call
## already, so the copies cost no draw calls.
static func own_glow(taper: bool, energy: float, dot_shape: bool) -> ShaderMaterial:
	return glow(taper, energy, dot_shape).duplicate() as ShaderMaterial

## Sets the colour of a node that wears its own glow material
static func tint(node: GeometryInstance3D, colour: Color) -> void:
	(node.material_override as ShaderMaterial).set_shader_parameter("tint", colour)

## Billboard material for particle quads; the particle's own colour is the tint
static func particle_material(additive: bool) -> StandardMaterial3D:
	if not _particle_mats.has(additive):
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.vertex_color_use_as_albedo = true
		material.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		material.billboard_keep_scale = true
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD if additive else BaseMaterial3D.BLEND_MODE_MIX
		material.albedo_texture = soft_dot() if additive else soft_dot_alpha()
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
		_particle_mats[additive] = material
	return _particle_mats[additive]

## A small one-shot or looping emitter of soft dots. `config` keys: amount, lifetime, one_shot, explosiveness,
## color, direction, spread, speed (Vector2 min/max), gravity (Vector3), size (Vector2 min/max), box (Vector3),
## additive, local.
static func emitter(config: Dictionary) -> GPUParticles3D:
	var process := ParticleProcessMaterial.new()
	process.direction = config.get("direction", Vector3.UP)
	process.spread = config.get("spread", 30.0)
	var speed: Vector2 = config.get("speed", Vector2(1.0, 2.0))
	process.initial_velocity_min = speed.x
	process.initial_velocity_max = speed.y
	process.gravity = config.get("gravity", Vector3(0, -9.8, 0))
	var size: Vector2 = config.get("size", Vector2(0.05, 0.1))
	process.scale_min = size.x
	process.scale_max = size.y
	process.color = config.get("color", Color.WHITE)
	process.color_ramp = fade_ramp()
	if config.has("box"):
		process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
		process.emission_box_extents = config["box"]
	var particles := GPUParticles3D.new()
	particles.process_material = process
	particles.amount = config.get("amount", 8)
	particles.lifetime = config.get("lifetime", 0.4)
	particles.one_shot = config.get("one_shot", true)
	particles.explosiveness = config.get("explosiveness", 0.9 if particles.one_shot else 0.0)
	particles.local_coords = config.get("local", false)
	particles.emitting = false
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mesh := QuadMesh.new()
	mesh.size = Vector2.ONE
	mesh.material = particle_material(config.get("additive", true))
	particles.draw_pass_1 = mesh
	return particles
