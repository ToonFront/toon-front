extends "res://tests/lib/test_case.gd"
# Lane shareclip, main's ruling 13 (game-wide art): non-additive (BLEND_MODE_MIX) particles drew the soft dot's opaque
# black rim, so smoke and dust showed as black squares (in game and in the shared clip). Every MIX particle material's
# albedo texture must fade to transparent: corner alpha < 0.05. Additive particles keep the white -> black dot (black
# adds nothing). Checked on the FxKit material, and on every particle node of a booted match after 40 s of play.

const CORNER_MAX := 0.05
const SEED := 11

func run() -> void:
	timeout_sec = 300.0
	var mix := FxKit.emitter({"additive": false}).draw_pass_1.surface_get_material(0) as StandardMaterial3D
	var add := FxKit.emitter({"additive": true}).draw_pass_1.surface_get_material(0) as StandardMaterial3D
	check("FxKit MIX particle material blends MIX", mix != null and mix.blend_mode == BaseMaterial3D.BLEND_MODE_MIX)
	_corner("FxKit MIX particle material", mix)
	check("FxKit ADD particle material unchanged: additive, corner fades to black (alpha %.2f, luma %.2f)" % [
		_alpha_luma(add.albedo_texture).x, _alpha_luma(add.albedo_texture).y],
		add.blend_mode == BaseMaterial3D.BLEND_MODE_ADD and _alpha_luma(add.albedo_texture).y < 0.05)
	await boot(SEED)
	await sim_seconds(40.0)
	var seen := {"nodes": 0, "mix": 0, "bad": 0}
	_walk(main_node, seen)
	check("match: every MIX particle material fades to alpha 0 at the corner (%d particle nodes, %d MIX, %d bad)" % [
		seen.nodes, seen.mix, seen.bad], seen.bad == 0)
	await unboot()

func _corner(what: String, material: StandardMaterial3D) -> void:
	var al := _alpha_luma(material.albedo_texture if material else null)
	check("%s: albedo corner alpha %.3f (< %.2f)" % [what, al.x, CORNER_MAX], material != null and al.x < CORNER_MAX)

## (corner alpha, corner luma) of a soft-dot texture: from its image when the renderer gives one, else from the gradient
## at the corner (a radial fill reaches past offset 1.0 at the corners, so the last stop holds).
func _alpha_luma(tex: Texture2D) -> Vector2:
	if tex == null:
		return Vector2(1, 1)
	var img := tex.get_image()
	var c := Color.WHITE
	if img != null and not img.is_empty():
		c = img.get_pixel(0, 0)
	elif tex is GradientTexture2D:
		c = (tex as GradientTexture2D).gradient.sample(1.0)
	return Vector2(c.a, c.get_luminance())

func _walk(n: Node, seen: Dictionary) -> void:
	var material: Material = null
	if n is GPUParticles3D and (n as GPUParticles3D).draw_pass_1:
		material = (n as GPUParticles3D).draw_pass_1.surface_get_material(0)
		if material == null:
			material = (n as GPUParticles3D).material_override
	elif n is CPUParticles3D and (n as CPUParticles3D).mesh:
		material = (n as CPUParticles3D).mesh.surface_get_material(0)
		if material == null:
			material = (n as CPUParticles3D).material_override
	if n is GPUParticles3D or n is CPUParticles3D:
		seen.nodes += 1
		var sm := material as BaseMaterial3D
		if sm and sm.blend_mode == BaseMaterial3D.BLEND_MODE_MIX and sm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED \
				and sm.albedo_texture != null:
			seen.mix += 1
			if _alpha_luma(sm.albedo_texture).x >= CORNER_MAX:
				seen.bad += 1
	for c in n.get_children():
		_walk(c, seen)
