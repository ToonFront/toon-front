extends "res://tests/lib/test_case.gd"
# Lane sky (2026-12-01): a sun that moves over a match, by the match clock, and clouds that drift with it.
# Presentation only. Every check prints what decided it. Fails on the base build 3489222: the sun stands still
# (0.0 deg between second 0 and second 300), there is no sun path to call, the replay's clock is not followed;
# no preset has cloud shade and no shader reads it.

const SUN_PATH := "res://scripts/sky/sun_path.gd"
const PRESETS := ["noon", "dusk", "fog_morning"]
const MOVE_300_S := 4.0 ## degrees of sun the eye can see turn in five minutes (shadows swing visibly)
const MOST_STEP_DEG := 0.12 ## the most one step may turn the sun (shimmer: tools/sky/shimmer.gd measured it)
const SAME := 0.01 ## degrees: a node's transform round trip (the noon preset's basis is written to 4 decimals)

func run() -> void:
	timeout_sec = 400.0
	var sp: GDScript = load(SUN_PATH) if ResourceLoader.exists(SUN_PATH) else null
	check("a sun path exists (scripts/sky/sun_path.gd)", sp != null, "missing: the sun is a fixed preset basis")
	if sp:
		_pure(sp)
	_clouds_declared()
	for map_id: StringName in [&"cove", &"lighthouse"]:
		await _live(sp, map_id)

## The path alone: inside the range, moving, in small steps, the same at the same second
func _pure(sp: GDScript) -> void:
	for id: String in PRESETS:
		var light: MapLight = load("res://data/maps/light/%s.tres" % id)
		var lo := 90.0
		var hi := -90.0
		var most_step := 0.0
		var steps := 0
		var prev: Vector3 = sp.basis_at(light, 0.0).z
		for i in int(light.sun_travel_s * 2.0) + 1:
			var e: float = sp.elevation_at(light, float(i))
			lo = minf(lo, e)
			hi = maxf(hi, e)
			var z: Vector3 = sp.basis_at(light, float(i)).z
			if not z.is_equal_approx(prev):
				steps += 1
				most_step = maxf(most_step, rad_to_deg(z.angle_to(prev)))
			prev = z
		var travel := rad_to_deg((sp.basis_at(light, 0.0).z as Vector3).angle_to(sp.basis_at(light, light.sun_travel_s).z))
		check("%s: the sun stays inside %.0f to %.0f deg over two travel times" % [id, light.sun_elevation_range.x, light.sun_elevation_range.y],
			lo >= light.sun_elevation_range.x - 0.01 and hi <= light.sun_elevation_range.y + 0.01, "elevation %.2f to %.2f" % [lo, hi])
		check("%s: the sun travels 8 deg or more over a match (%.0f s)" % [id, light.sun_travel_s], travel >= 8.0, "%.1f deg" % travel)
		check("%s: second 0 is the adopted look's own sun" % id, (sp.basis_at(light, 0.0) as Basis).is_equal_approx(light.sun_basis), str(sp.basis_at(light, 0.0)))
		check("%s: the sun moves in steps of %.2f deg or less, at most one each %.1f s" % [id, MOST_STEP_DEG, light.sun_step_s],
			most_step <= MOST_STEP_DEG and steps <= int(light.sun_travel_s / light.sun_step_s) + 1, "%d steps, the largest %.3f deg" % [steps, most_step])
		var again: MapLight = load("res://data/maps/light/%s.tres" % id).duplicate()
		var same := true
		for t: float in [0.0, 1.9, 2.0, 61.3, 299.99, 300.0, 777.7, 5000.0]:
			same = same and (sp.basis_at(light, t) as Basis) == (sp.basis_at(again, t) as Basis)
		check("%s: the same match second gives the same sun, bit for bit (server, client, replay call one function)" % id, same)

## The cloud shade is declared once (a global set and one function every lit surface calls), and fog has none
func _clouds_declared() -> void:
	var globals := ProjectSettings.has_setting("shader_globals/sky_cloud") and ProjectSettings.has_setting("shader_globals/sky_cloud_tex")
	var inc := FileAccess.get_file_as_string("res://shaders/toon_light.gdshaderinc")
	var callers := []
	for path: String in ["res://shaders/toon.gdshader", "res://shaders/ground.gdshader", "res://shaders/wildlife.gdshader"]:
		var light_fn := FileAccess.get_file_as_string(path).get_slice("void light()", 1)
		if light_fn.contains("DIFFUSE_LIGHT -= sky_cloud_cut(") and light_fn.contains("LIGHT_IS_DIRECTIONAL"):
			callers.append(path.get_file())
	check("cloud shade: the sky_ globals exist, one function in toon_light.gdshaderinc, toon, ground and wildlife call it in light()",
		globals and inc.contains("vec3 sky_cloud_cut(") and callers.size() == 3, "globals %s, callers %s" % [globals, callers])
	# the web boots from the BOOT pack; a texture named in [shader_globals] is in the MATCH pack and never loads there
	var tex_path := str((ProjectSettings.get_setting("shader_globals/sky_cloud_tex", {}) as Dictionary).get("value", "?"))
	var driver_src := FileAccess.get_file_as_string("res://scripts/sky/sky_driver.gd")
	check("cloud tile: project.godot names no file (the web boot cannot load it), the driver sets sky_cloud_tex with the match",
		tex_path == "" and driver_src.contains("global_shader_parameter_set(CLOUD_TEX, CLOUD_NOISE)"), "project value '%s'" % tex_path)
	var shade := {}
	for id: String in PRESETS:
		shade[id] = (load("res://data/maps/light/%s.tres" % id) as MapLight).get("cloud_shade")
	# S-R1/S-R2 (2026-12-01): the shipped value is the highest that keeps every view's readability within the
	# probe's noise of clear sky (python3 tools/sky/cloud_readable.py <light> cloud<NN> <3 shot dirs>): noon 0.20.
	# 0.40 / 0.35 failed it. Dusk fails teams apart at every visible level (sun_far -0.18 dE at 0.05, allowance 0.15)
	# and darkens the ground under 3 % at 0.10: off (0) until main rules otherwise. 0.1 is the least that shows.
	var dusk_ok := is_zero_approx(float(shade["dusk"])) or (float(shade["dusk"]) >= 0.1 and float(shade["dusk"]) <= 0.2)
	check("cloud shade on noon (0.1 to 0.2 of the sun: S-R1), dusk 0 or 0.1 to 0.2, none in fog_morning", shade["noon"] != null and float(shade["noon"]) >= 0.1 and float(shade["noon"]) <= 0.2
		and dusk_ok and is_zero_approx(float(shade["fog_morning"])), str(shade))

## The live map: the sun follows the match clock, a playing replay's clock wins, the sea's glint follows
func _live(sp: GDScript, map_id: StringName) -> void:
	MapRegistry.select(map_id)
	await boot(1)
	await freeze_ai()
	var map := main_node.get_node_or_null("Map")
	var sun := map.get_node_or_null("Sun") as DirectionalLight3D if map else null
	var light: MapLight = MapRegistry.active().light
	if not check("%s: the map has a Sun and a light preset" % map_id, sun != null and light != null):
		await unboot()
		return
	gm.match_time = 0.0
	await frames(2)
	var z0 := sun.global_transform.basis.z
	gm.match_time = 300.0
	await frames(2)
	var z1 := sun.global_transform.basis.z
	var turned := rad_to_deg(z0.angle_to(z1))
	check("%s (%s): the sun turns %.0f deg or more between second 0 and second 300" % [map_id, light.resource_path.get_file(), MOVE_300_S], turned >= MOVE_300_S, "%.2f deg" % turned)
	if sp:
		var worst := 0.0
		for t: float in [0.0, 37.3, 301.9, 599.0, 1500.0]:
			gm.match_time = t
			await frames(2)
			worst = maxf(worst, rad_to_deg(sun.global_transform.basis.z.angle_to((sp.basis_at(light, gm.match_time) as Basis).z)))
		check("%s: the sun on the match clock is the path's sun at that second" % map_id, worst <= SAME, "worst %.5f deg" % worst)
		# a replay that plays shows its own second; when it stops, the match's clock again
		gm.match_time = 400.0
		var replay := ReplayPlayer.new()
		main_node.add_child(replay)
		replay.set_process(false)
		replay.time = 123.4
		replay.playing = true
		await frames(2)
		var off_replay := rad_to_deg(sun.global_transform.basis.z.angle_to((sp.basis_at(light, 123.4) as Basis).z))
		replay.playing = false
		await frames(2)
		var off_match := rad_to_deg(sun.global_transform.basis.z.angle_to((sp.basis_at(light, gm.match_time) as Basis).z))
		check("%s: a playing replay shows its own second's sun (123.4 s while the match is at 400 s), then the match's" % map_id,
			off_replay <= SAME and off_match <= SAME, "replay off %.4f deg, match off %.4f deg" % [off_replay, off_match])
		replay.queue_free()
		# the clouds drift by the same clock, at the preset's own strength (none in the fog)
		var driver := sun.get_node_or_null("SkyDriver")
		gm.match_time = 250.0
		await frames(2)
		var cloud: Vector4 = driver.get("_cloud") if driver else Vector4(-1, -1, -1, -1)
		var want: Vector2 = sp.cloud_offset(light, gm.match_time)
		if light.get("cloud_shade") != null and is_zero_approx(float(light.get("cloud_shade"))):
			check("%s: the preset has no cloud shade, and the global holds none" % map_id, driver != null and cloud == Vector4.ZERO, "global %s" % cloud)
		else:
			check("%s: the cloud shade drifts by the match clock at the preset's strength (%s)" % [map_id, str(light.get("cloud_shade"))],
				light.get("cloud_shade") != null and float(light.get("cloud_shade")) > 0.0 and is_equal_approx(cloud.w, float(light.get("cloud_shade"))) and Vector2(cloud.x, cloud.y).distance_to(want) < 0.05,
				"global %s, path offset %s" % [cloud, want])
	var sea_mesh := map.get("sea") as MeshInstance3D
	var sea := sea_mesh.get_active_material(0) as ShaderMaterial if sea_mesh else null
	if sea:
		var dir: Vector3 = sea.get_shader_parameter("sun_dir")
		check("%s: the sea's glint follows the sun" % map_id, dir.normalized().angle_to(sun.global_transform.basis.z) <= deg_to_rad(0.01),
			"%.3f deg apart" % rad_to_deg(dir.normalized().angle_to(sun.global_transform.basis.z)))
	await unboot()
	await frames(2)
	MapRegistry.reset()
