extends "res://tests/lib/test_case.gd"
# Feature install (2026-11-24): the LOOK shot of the role bodies. Opens a real window (not headless), stands one unit of
# each role of a faction side by side in idle (Roles.ORDER, left to right), and saves one picture per faction:
#   godot --path . --script tools/install/look_roles.gd -- out=/abs/dir
# Output: <out>/look_<faction>.png and one LOOK line per faction with each unit's mesh and clip.
# Feature install2: all 4 roles (it was the boarder beside a cook).

const SPACING_M: float = 1.2

func run() -> void:
	var out: String = _extra.get("out", "")
	if out == "":
		push_error("look_roles: out=/abs/dir is required")
		fails += 1
		return
	DirAccess.make_dir_recursive_absolute(out)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.55, 0.7, 0.85)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.8, 0.8, 0.8)
	env.environment.ambient_light_energy = 0.6
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50.0, 30.0, 0.0)
	root.add_child(sun)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(60.0, 60.0)
	ground.mesh = plane
	root.add_child(ground)
	ground.position.x = 10.0
	var floor_body := StaticBody3D.new()
	var floor_shape := CollisionShape3D.new()
	floor_shape.shape = BoxShape3D.new()
	(floor_shape.shape as BoxShape3D).size = Vector3(60.0, 1.0, 60.0)
	floor_body.add_child(floor_shape)
	root.add_child(floor_body)
	floor_body.position = Vector3(10.0, -0.5, 0.0)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.current = true
	for team in [BaseCharacter.Team.BLUE, BaseCharacter.Team.RED]:
		var skin := load(CharacterVisual.TEAM_SKIN_PATHS[team]) as CharacterSkin
		var tag := skin.model_path.get_file().get_basename()
		var x := 20.0 * float(team)
		var units: Array[BaseCharacter] = []
		var n := Roles.ORDER.size()
		for k in n:
			var u := lone_character(team, Vector3(x + (float(k) - 0.5 * float(n - 1)) * SPACING_M, 0.0, 0.0))
			Roles.assign(u, Roles.ORDER[k])
			u.rotation.y = float(_extra.get("yaw", "180")) * PI / 180.0
			units.append(u)
		cam.global_position = Vector3(x, 1.3, 4.6)
		cam.look_at(Vector3(x, 0.9, 0.0))
		for i in 45: # the controllers' step: gravity puts each unit on the floor, so it idles instead of falling
			for u in units:
				u.step_movement(Vector3.ZERO, 1.0 / 60.0)
			await physics_frame
		var img := root.get_viewport().get_texture().get_image()
		var path := out.path_join("look_%s.png" % tag)
		img.save_png(path)
		var parts := []
		for k in n:
			parts.append("%s (%s; %s)" % [Roles.ORDER[k], _mesh_of(units[k]), _clip_of(units[k])])
		print("LOOK %s %s, left to right: %s -> %s" % [tag, img.get_size(), ", ".join(parts), path])
		for u in units:
			u.queue_free()
		await frames(2)

func _mesh_of(u: BaseCharacter) -> String:
	for mi in u.find_children("*", "MeshInstance3D", true, false):
		if (mi as MeshInstance3D).skin != null and (mi as MeshInstance3D).mesh != null:
			return "%d verts" % (mi as MeshInstance3D).mesh.surface_get_array_len(0)
	return "no skinned mesh"

func _clip_of(u: BaseCharacter) -> String:
	var ap := u.visual.animation_player if u.visual else null
	return "%s, floor %s" % [ap.current_animation if ap else "-", u.is_on_floor()]
