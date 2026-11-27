extends "res://tests/lib/test_case.gd"
# Feature webbudget (2026-11-24): the per-body texture LOOK. One role body, seen from the player's own camera (pivot
# 1.45 m, shoulder 0.65 m, arm 3 m, FOV 75: scenes/characters/player.tscn) at 1080p, once per texture size. For each
# size the body's albedo and normal maps are made the way the web import makes them: the source resized with cubic
# filtering (the importer's process/size_limit) and round-tripped through WebP lossy 0.8 (compress/mode=1). The pose is
# frozen, so two frames differ only in the textures. It needs a real renderer (not --headless); run it with the web's
# renderer:
#   godot --rendering-method gl_compatibility --resolution 640x360 --path . --script tools/web/look_body_tex.gd -- \
#     out=/abs/dir [role=boarder] [team=0] [sizes=2048,1024,768,512,768n512] [height=1080] [only=res://assets/characters/]
#     [arm=3.0] [fov=75] [shoulder=0.65]
# Output: <out>/<view>_<size>.png for view back (the own figure) and front (a figure facing you at 3 m), the first size
# twice (<view>_<size>r.png: the noise floor) and <view>_empty.png (no figure: the mask). tools/web/look_compare.py
# reads them.

func run() -> void:
	var out: String = _extra.get("out", "")
	if out == "":
		push_error("look_body_tex: out=/abs/dir is required")
		fails += 1
		return
	DirAccess.make_dir_recursive_absolute(out)
	var sizes := String(_extra.get("sizes", "2048,1024,768,512")).split(",") # "768" both maps, "768n512" albedo 768, normal 512
	var h := int(_extra.get("height", "1080"))
	var vp := SubViewport.new()
	vp.size = Vector2i(h * 16 / 9, h)
	vp.msaa_3d = Viewport.MSAA_4X # project.godot anti_aliasing/quality/msaa_3d=2
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.55, 0.7, 0.85)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.8, 0.8, 0.8)
	env.environment.ambient_light_energy = 0.6
	vp.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50.0, 30.0, 0.0)
	vp.add_child(sun)
	var ground := MeshInstance3D.new()
	ground.mesh = PlaneMesh.new()
	(ground.mesh as PlaneMesh).size = Vector2(60.0, 60.0)
	vp.add_child(ground)
	var floor_body := StaticBody3D.new()
	var floor_shape := CollisionShape3D.new()
	floor_shape.shape = BoxShape3D.new()
	(floor_shape.shape as BoxShape3D).size = Vector3(60.0, 1.0, 60.0)
	floor_body.add_child(floor_shape)
	vp.add_child(floor_body)
	floor_body.position = Vector3(0.0, -0.5, 0.0)
	var cam := Camera3D.new()
	cam.fov = float(_extra.get("fov", "75"))
	cam.near = 0.08
	vp.add_child(cam)
	cam.current = true
	# The own camera: the unit faces -Z, the arm sits 0.65 m to its right and 3 m behind, level (aiming: arm=2.1
	# fov=65 shoulder=0.48, camera_rig.gd ADS_*)
	var arm := float(_extra.get("arm", "3.0"))
	var shoulder := float(_extra.get("shoulder", "0.65"))
	cam.global_position = Vector3(shoulder, 1.45, arm)
	cam.look_at(Vector3(shoulder, 1.45, 0.0))
	var team := int(_extra.get("team", "0")) as BaseCharacter.Team
	var role := StringName(_extra.get("role", "boarder"))
	var u := lone_character(team, Vector3.ZERO)
	Roles.assign(u, role)
	for i in 45: # gravity puts the unit on the floor, so it idles instead of falling
		u.step_movement(Vector3.ZERO, 1.0 / 60.0)
		await physics_frame
	u.process_mode = Node.PROCESS_MODE_DISABLED # the pose freezes: frames differ only in their textures
	var slots := _texture_slots(u, _extra.get("only", "res://assets/characters/"))
	if slots.is_empty():
		print("FAIL  look_body_tex: no albedo_tex/normal_tex on the %s body" % role)
		fails += 1
		return
	var head := u.global_position + Vector3(0.0, head_height(u) + 0.12, 0.0)
	var fig_px := cam.unproject_position(u.global_position).y - cam.unproject_position(head).y
	print("LOOK body %s team %d: %d texture slots, figure about %.0f px high of %d (own camera, arm %.1f m, FOV %.0f)" % [role, team, slots.size(), fig_px, h, arm, cam.fov])
	var made := {}
	for view: String in ["back", "front"]:
		u.rotation.y = 0.0 if view == "back" else PI
		var shots := Array(sizes)
		shots.insert(1, sizes[0] + "r")
		for shot: String in shots:
			var pair := shot.trim_suffix("r").split("n")
			for slot: Dictionary in slots:
				var n := int(pair[0]) if slot.param == "albedo_tex" or pair.size() == 1 else int(pair[1])
				var key := "%s|%d" % [slot.path, n]
				if not made.has(key):
					made[key] = _web_texture(slot.source, n)
				slot.material.set_shader_parameter(slot.param, made[key])
			await _save(vp, out.path_join("%s_%s.png" % [view, shot]))
		u.visible = false
		await _save(vp, out.path_join("%s_empty.png" % view))
		u.visible = true
	for slot: Dictionary in slots:
		print("LOOK slot %s %s <- %s (%dx%d source, from %s)" % [slot.mesh, slot.param, slot.path, slot.source.get_width(), slot.source.get_height(), slot.branch])
	passes += 1

func _save(vp: SubViewport, path: String) -> void:
	for i in 3:
		await RenderingServer.frame_post_draw
	vp.get_texture().get_image().save_png(path)

# Every albedo_tex / normal_tex of the unit's toon materials, each on its own copy of the material (ToonKit shares
# converted materials between units), with the full-size source image
func _texture_slots(u: BaseCharacter, only: String) -> Array[Dictionary]:
	var slots: Array[Dictionary] = []
	for node in u.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null or not mi.is_visible_in_tree():
			continue
		for s in mi.mesh.get_surface_count():
			var mat := mi.get_active_material(s) as ShaderMaterial
			if mat == null:
				continue
			var copy: ShaderMaterial = null
			for param: String in ["albedo_tex", "normal_tex"]:
				var tex := mat.get_shader_parameter(param) as Texture2D
				if tex == null or not tex.resource_path.begins_with(only):
					continue # the held gun and the kit palette keep their own textures
				if copy == null:
					copy = mat.duplicate() as ShaderMaterial
					mi.set_surface_override_material(s, copy)
				var src: Image = null
				var branch := "the source file"
				if tex.resource_path.get_extension() in ["jpg", "png", "webp"] and FileAccess.file_exists(tex.resource_path):
					src = Image.load_from_file(ProjectSettings.globalize_path(tex.resource_path))
				if src == null:
					src = tex.get_image()
					branch = "the imported texture"
				if src.is_compressed():
					src.decompress()
				src.clear_mipmaps()
				slots.append({"mesh": mi.name, "material": copy, "param": param, "path": tex.resource_path, "source": src, "branch": branch})
	return slots

# The texture the web import makes at size limit n: cubic resize, then WebP lossy 0.8, mipmaps
func _web_texture(src: Image, n: int) -> ImageTexture:
	var img := src.duplicate() as Image
	if img.get_width() > n or img.get_height() > n:
		var k := float(n) / float(maxi(img.get_width(), img.get_height()))
		img.resize(maxi(1, int(img.get_width() * k)), maxi(1, int(img.get_height() * k)), Image.INTERPOLATE_CUBIC)
	var webp := Image.new()
	webp.load_webp_from_buffer(img.save_webp_to_buffer(true, 0.8))
	webp.generate_mipmaps()
	return ImageTexture.create_from_image(webp)
