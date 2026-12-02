extends "res://tests/lib/test_case.gd"
# Lane look: the look study's fixed scene. One Marine, one Smuggler and one hero prop on the Cove's sand, seen from a
# fixed camera, in a light preset, the sun on their fronts and the sun behind them, near and at game range. Every
# variant of a JSON file is drawn from the same frozen frame, so two pictures differ by the variant and nothing else.
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1920x1080 --wayland-display look-study -- \
#     sh -c 'env -u WAYLAND_DISPLAY TF_NO_PUBLIC_SERVER=1 timeout 900 godot --display-driver x11 --rendering-method \
#       gl_compatibility --fullscreen --path . --script tools/look_study.gd -- out=/abs variants=/abs/v.json light=noon'
#
# variants: {"name": {"unit": {uniform: value}, "prop": {...}, "outline": px, "env": {property: value}, "sun": {...},
#   "shader": "res://..gdshader text path"}}; "base" = {} . "gain" multiplies albedo.
# Output: <out>/<light>_<view>_<variant>.png, plus _id (who is where) and _raw (the texture, unlit, linear). Also prints
# "COST {json}": the median GPU ms of each variant in the near view when cost=1. It changes no game file.

const STRIP := Vector3(-20.0, 0.1, -25.0)
const TOON := preload("res://shaders/toon.gdshader")
var out := ""
var cam: Camera3D
var env_node: WorldEnvironment
var sun: DirectionalLight3D
var units: Array = []
var prop: Node3D
var mats := {}       # ShaderMaterial -> "unit" | "prop"
var kept := {}       # ShaderMaterial -> {uniform: value} of the game
var outlines: Array = []
var bodies: Array = []

func run() -> void:
	timeout_sec = 880.0
	out = str(arg("out", ""))
	var light := str(arg("light", "noon"))
	var variants: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(str(arg("variants", ""))))
	var only := str(arg("views", "sun_near,shade_near,sun_far,shade_far")).split(",")
	DirAccess.make_dir_recursive_absolute(out)
	await boot(5)
	await freeze_ai()
	var p := player()
	for layer in main_node.find_children("*", "CanvasLayer", true, false):
		(layer as CanvasLayer).visible = false
	for c in characters():
		c.visible = false
		c.global_position += Vector3.UP * 60.0
		c.set_physics_process(false)
	env_node = main_node.find_children("*", "WorldEnvironment", true, false)[0]
	sun = main_node.find_children("*", "DirectionalLight3D", true, false)[0]
	var preset: MapLight = load("res://data/maps/light/%s.tres" % light)
	preset.apply(sun, env_node, null, null)
	env_node.environment = env_node.environment.duplicate()
	cam = Camera3D.new()
	cam.fov = 50.0
	main_node.add_child(cam)
	cam.make_current()
	for team in [BaseCharacter.Team.BLUE, BaseCharacter.Team.RED]:
		for u in team_units(team):
			if not u is Player:
				units.append(u)
				break
	for u in units:
		Roles.assign(u, StringName(str(arg("role", "cook")))) # cook: the base body of the team, as its concept
	await frames(8)
	prop = (load("res://scenes/hero_props/%s.tscn" % str(arg("prop", "fish_cart"))) as PackedScene).instantiate()
	main_node.add_child(prop)
	for u in units:
		u.visible = true
		var vis: Node = u.find_children("*", "CharacterVisual", true, false)[0] if not u.find_children("*", "CharacterVisual", true, false).is_empty() else u.get("visual")
		for n in vis.get("model").find_children("RolePropMount", "", true, false):
			n.visible = false
		collect(vis.get("model"), "unit")
		outlines.append(vis.get("_outline"))
		bodies.append((vis.get("model").find_child("body", true, false) as MeshInstance3D).get_active_material(0))
		var ap := vis.get("animation_player") as AnimationPlayer
		vis.set_process(false)
		vis.set_physics_process(false)
		if ap:
			ap.play(&"idle")
			ap.seek(0.4, true)
		if u.weapon_holder:
			u.weapon_holder.visible = false # the face is the subject
	collect(prop, "prop")
	print("STAGE units %s mats %d prop %s renderer %s" % [str(units.map(func(u): return [u.character_name, u.global_position])), mats.size(), prop.name, RenderingServer.get_video_adapter_name()])
	RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), true)
	for view: String in only:
		await stage(view)
		await id_pass(light, view)
		for name: String in variants:
			apply(variants[name])
			await frames(4)
			await shot("%s_%s_%s" % [light, view, name])
			if str(arg("cost", "0")) == "1":
				var ms: Array = []
				for i in 90:
					await RenderingServer.frame_post_draw
					ms.append(RenderingServer.viewport_get_measured_render_time_gpu(root.get_viewport_rid()))
				ms.sort()
				print("COST ", JSON.stringify({"light": light, "view": view, "variant": name, "gpu_ms": snappedf(percentile(ms, 0.5), 0.001)}))
			restore()
	check("look study shots", true)
	await unboot()

func collect(node: Node, kind: String) -> void:
	for n in node.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var m := mi.get_active_material(s) as ShaderMaterial
			if m and m.shader == TOON and not mats.has(m):
				mats[m] = kind
				var d := {}
				for k in m.shader.get_shader_uniform_list():
					d[k.name] = m.get_shader_parameter(k.name)
				kept[m] = d
				print("MAT %s %s rim %s gamma %s fill %s albedo %s soften %s paint %s normal %s tex %s" % [kind, mi.get_path(), d.rim_amount, d.albedo_gamma, d.shade_fill, d.albedo, d.tex_soften, d.paint, d.normal_strength, d.albedo_tex.get_size() if d.albedo_tex else "none"])

func stage(view: String) -> void:
	paused = false
	var ahead := Vector3(1, 0, 0) if view.begins_with("sun") else Vector3(-1, 0, 0)
	if str(arg("light", "noon")) == "dusk": # the dusk sun stands toward -basis.z: front-lit means looking away from it
		var s := sun.global_transform.basis.z
		s.y = 0.0
		ahead = -s.normalized() if view.begins_with("sun") else s.normalized()
	var side := ahead.cross(Vector3.UP).normalized()
	var metres := 2.9 if view.ends_with("near") else 14.0
	cam.global_position = ground(STRIP) + Vector3.UP * 1.55
	cam.look_at(cam.global_position + ahead * 10.0 - Vector3.UP * (1.6 if view.ends_with("near") else 0.4))
	cam.fov = 50.0 if view.ends_with("near") else 60.0
	if view.ends_with("vista"):
		cam.global_position += Vector3.UP * 2.6 - ahead * 4.0
		cam.look_at(cam.global_position + ahead * 10.0 - Vector3.UP * 1.1)
		cam.fov = 72.0
		metres = 9.0
	for i in 2:
		var at := ground(STRIP + ahead * metres + side * (-0.55 + 1.05 * i - 0.5))
		units[i].global_position = at
		units[i].rotation.y = yaw_towards(at, cam.global_position)
	prop.global_position = ground(STRIP + ahead * (metres + 1.6) + side * 1.9)
	prop.rotation.y = 0.6
	await sim_seconds(0.4)
	for u in units:
		u.velocity = Vector3.ZERO
	paused = true
	await frames(3)

func ground(at: Vector3) -> Vector3:
	var res := root.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3.UP * 5.0, at - Vector3.UP * 20.0, 1))
	return res.position if not res.is_empty() else at

func id_pass(light: String, view: String) -> void:
	var e := env_node.environment
	var keep := e.duplicate()
	env_node.environment = keep
	keep.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	keep.adjustment_enabled = false
	keep.fog_enabled = false
	keep.glow_enabled = false
	var ids := [Color(1, 0, 0), Color(0, 1, 0)]
	for pass_name in ["id", "raw"]:
		var over := {}
		for i in 2:
			var vis: Node = units[i].find_children("*", "CharacterVisual", true, false)[0]
			for n in vis.get("model").find_children("*", "MeshInstance3D", true, false):
				over[n] = [n.material_override, n.material_overlay]
				n.material_overlay = null
				n.material_override = unlit(ids[i] if pass_name == "id" else Color.WHITE, null if pass_name == "id" else tex_of(n))
		for n in prop.find_children("*", "MeshInstance3D", true, false):
			over[n] = [n.material_override, n.material_overlay]
			n.material_override = unlit(Color(0, 0, 1) if pass_name == "id" else Color.WHITE, null if pass_name == "id" else tex_of(n))
		await frames(4)
		await shot("%s_%s_%s" % [light, view, pass_name])
		for n in over:
			n.material_override = over[n][0]
			n.material_overlay = over[n][1]
	env_node.environment = e

func tex_of(n: MeshInstance3D) -> Texture2D:
	var m := n.get_active_material(0) as ShaderMaterial
	return m.get_shader_parameter("albedo_tex") if m else null

func unlit(c: Color, tex: Texture2D) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.disable_fog = true
	m.albedo_color = c
	m.albedo_texture = tex
	return m

var _env_kept: Environment
var _sun_kept := {}
func apply(v: Dictionary) -> void:
	_env_kept = env_node.environment
	env_node.environment = _env_kept.duplicate()
	for k: String in v.get("env", {}):
		env_node.environment.set(k, val(v.env[k]))
	for k: String in v.get("sun", {}):
		_sun_kept[k] = sun.get(k)
		sun.set(k, val(v.sun[k]))
	for m: ShaderMaterial in mats:
		if v.has("shader"):
			m.shader = variant_shader(str(v.shader))
			for k in kept[m]:
				m.set_shader_parameter(k, kept[m][k])
		for k: String in v.get(mats[m], {}):
			m.set_shader_parameter(k, val(v[mats[m]][k]))
		if v.has("gain") and mats[m] == "unit":
			var a: Color = kept[m].albedo
			m.set_shader_parameter("albedo", Color(a.r * v.gain, a.g * v.gain, a.b * v.gain))
	for o: ShaderMaterial in outlines:
		if o and v.has("outline"):
			o.set_shader_parameter("width_px", float(v.outline))
		if o and v.has("outline_shader"):
			o.shader = variant_shader(str(v.outline_shader))
	for i in 2:
		if v.has("tex"):
			var img := Image.load_from_file(str(v.tex[i]))
			img.generate_mipmaps()
			bodies[i].set_shader_parameter("albedo_tex", ImageTexture.create_from_image(img))

var _shaders := {}
func variant_shader(path: String) -> Shader:
	if not _shaders.has(path):
		var s := Shader.new()
		s.code = FileAccess.get_file_as_string(path)
		_shaders[path] = s
	return _shaders[path]

func val(x: Variant) -> Variant:
	return Color(x[0], x[1], x[2]) if x is Array and x.size() >= 3 else x

func restore() -> void:
	env_node.environment = _env_kept
	for k in _sun_kept:
		sun.set(k, _sun_kept[k])
	_sun_kept = {}
	for m: ShaderMaterial in mats:
		m.shader = TOON
		for k in kept[m]:
			m.set_shader_parameter(k, kept[m][k])
	for o: ShaderMaterial in outlines:
		if o:
			o.shader = load("res://shaders/outline.gdshader")
			o.set_shader_parameter("width_px", 2.0)

func shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out.path_join(name + ".png"))
