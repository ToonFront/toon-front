extends "res://tests/lib/test_case.gd"
# The map kit's data layer: the registry (which maps exist, which one is played, the rotation), every MapDef is
# complete and sane, and a match booted on a map takes its flags, camps, tickets, flank lanes, light and ground
# from that map's data. The geometry checks of every map are in static_lint; one map's terrain in map_terrain.

func run() -> void:
	# ---------- the registry ----------
	var ids := MapRegistry.ids()
	var seen := {}
	for id in ids:
		seen[id] = true
	check("the registry lists every map once, the Cove first (the default map)", ids.size() >= 1 and seen.size() == ids.size() and ids[0] == &"cove", str(ids))
	for id in MapRegistry.all_ids(): # the conquest rotation and the Quick maps (MapRegistry.QUICK)
		var def := MapRegistry.get_def(id)
		var conquest := MatchModes.plays(def, MatchModes.CONQUEST) # else an Arena: the Quick modes, no conquest flags
		var scene := load(def.scene) as PackedScene if def and ResourceLoader.exists(def.scene) else null
		var root_state := scene.get_state() if scene else null
		var root_script: Variant = null
		if root_state:
			for i in root_state.get_node_property_count(0):
				if root_state.get_node_property_name(0, i) == &"script":
					root_script = root_state.get_node_property_value(0, i)
		check("%s: its data names a scene whose root is a MapRoot" % id, root_script is Script and (root_script as Script).resource_path == "res://scripts/map_root.gd", def.scene if def else "no data")
		var flag_ids := def.flags.map(func(f: MapFlag) -> StringName: return f.id)
		var radii_ok := def.flags.all(func(f: MapFlag) -> bool: return is_equal_approx(f.radius, CapturePoint.CAPTURE_RADIUS))
		if not conquest:
			check("%s: an Arena: no conquest flags, the Quick modes only, and something to fight over (the hill's spots)" % id, def.flags.is_empty() and not MatchModes.modes_of(def).has(MatchModes.CONQUEST) and not MatchModes.objective_points(def).is_empty())
		else: check("%s: three flags alpha, bravo, charlie, west to east, each zone the capture point's radius (%.1f m)" % [id, CapturePoint.CAPTURE_RADIUS],
			flag_ids == [&"alpha", &"bravo", &"charlie"] and def.flags[0].position.x < def.flags[1].position.x and def.flags[1].position.x < def.flags[2].position.x and radii_ok, str(flag_ids))
		check("%s: a name, a one-line pitch, a light preset, tickets, sim targets" % id, def.display_name != "" and def.pitch != "" and def.light != null and def.light.environment != null
			and def.tickets >= 50 and def.sim_targets.has("duration_s") and def.sim_targets.has("engage_distance_median_m") and def.sim_targets.has("winner_blue") and def.sim_targets.has("stuck_events"))
		var area := def.area_per_player(10)
		metric("%s_area_per_player_m2" % id, area)
		if conquest:
			between("%s: 1,300 to 2,000 m2 of map a player at 5 v 5 (PRD 3.2)" % id, area, 1300.0, 2000.0, " m2")
		else:
			between("%s: 180 to 300 m2 of map a player at 5 v 5 (the Arena rung, GAME_DESIGN 10)" % id, area, 180.0, 300.0, " m2")
		var terrain_inside := def.mesh_min.x <= -def.play_half_x - 4.5 and def.mesh_max.x >= def.play_half_x + 4.5 and def.mesh_min.y <= def.play_north - 4.5 and def.mesh_max.y >= def.play_south + 4.5
		var triangles := (def.mesh_max.x - def.mesh_min.x) * (def.mesh_max.y - def.mesh_min.y) * 2
		check("%s: the terrain mesh reaches 4.5 m past every wall and stays inside its triangle budget" % id, terrain_inside and triangles <= def.triangle_budget, "%d triangles, budget %d" % [triangles, def.triangle_budget])
		check("%s: the camps mirror each other and stand inside the walls" % id, def.red_camp.is_equal_approx(Vector3(-def.blue_camp.x, def.blue_camp.y, def.blue_camp.z)) and absf(def.blue_camp.x) < def.play_half_x - 2.0)
		var named := def.ambient_zones.filter(func(z: MapSpot) -> bool: return z.name != &"" and z.radius > 0.0)
		check("%s: named ambient zones for sound (at least 4, each with a radius)" % id, named.size() == def.ambient_zones.size() and named.size() >= 4, str(def.ambient_zones.map(func(z: MapSpot) -> StringName: return z.name)))
		var light := def.light
		check("%s: the light's sun stands inside the preset's own range (%.0f to %.0f deg)" % [id, light.sun_elevation_range.x, light.sun_elevation_range.y],
			light.sun_elevation_deg() >= light.sun_elevation_range.x and light.sun_elevation_deg() <= light.sun_elevation_range.y and light.sun_elevation_range.x >= 12.0, "%.1f deg" % light.sun_elevation_deg())
	# the next map of the rotation, and back
	var first := MapRegistry.select(ids[0])
	var second := MapRegistry.rotate()
	var back := first
	for i in ids.size() - 1:
		back = MapRegistry.rotate()
	check("the rotation walks every map and comes back to the first", second.id == ids[1 % ids.size()] and back.id == ids[0] if ids.size() > 1 else second.id == ids[0])
	MapRegistry.reset()
	# the player's setting picks the first map (the command line, used by the suites, still wins over it)
	var on_command_line := Array(OS.get_cmdline_user_args()).any(func(a: String) -> bool: return a.begins_with("map="))
	GameSettings.map_id = String(ids[ids.size() - 1])
	MapRegistry.reset()
	var by_setting := MapRegistry.active().id
	GameSettings.map_id = "no_such_map"
	MapRegistry.reset()
	var by_default := MapRegistry.active().id
	GameSettings.map_id = ""
	MapRegistry.reset()
	if on_command_line:
		skip("the map setting picks the first map", "a map= on the command line wins over the setting")
	else:
		check("the map setting picks the first map; an unknown id falls back to the first of the rotation", by_setting == ids[ids.size() - 1] and by_default == ids[0], "%s, %s" % [by_setting, by_default])
	check("the light preset tool points a sun where it is asked (25 deg up, bearing 120)", is_equal_approx(snappedf(rad_to_deg(asin(MapLight.basis_toward(25.0, 120.0).z.y)), 0.01), 25.0)
		and MapLight.basis_toward(25.0, 120.0).z.x > 0.0 and MapLight.basis_toward(25.0, 120.0).z.z > 0.0)

	# ---------- a match on each map takes its data ----------
	for id in MapRegistry.all_ids():
		MapRegistry.select(id)
		await boot(3)
		await freeze_ai()
		var def := MapRegistry.active()
		var map := main_node.get_node_or_null("Map") as MapRoot
		check("%s: Main loads the active map's scene as its second child, \"Map\"" % id, map != null and map.get_index() == 1 and map.def == def and map.scene_file_path == def.scene)
		var placed := true
		for flag_def in def.flags:
			var point := flag(String(flag_def.id))
			placed = placed and point != null and point.global_position.is_equal_approx(flag_def.position) and point.point_name == flag_def.name and point.short_name == flag_def.short_name
		check("%s: every flag stands where the data says, with its name and letter" % id, placed and flags().size() == def.flags.size())
		check("%s: the camps are the data's (the match spawns there)" % id, gm.base_position(BaseCharacter.Team.BLUE).is_equal_approx(def.blue_camp) and gm.base_position(BaseCharacter.Team.RED).is_equal_approx(def.red_camp))
		check("%s: the match starts with the map's tickets (less the five spawns), and the HUD's bars are full at that number" % id, gm.starting_tickets == def.tickets and gm.blue_tickets == def.tickets - 5
			and is_equal_approx((main_node.get_node("HUD") as HUD).blue_progress_bar.max_value, def.tickets))
		var sun := map.get_node("Sun") as DirectionalLight3D
		var env := (map.get_node("WorldEnvironment") as WorldEnvironment).environment
		check("%s: the sun, sky and fog are the map's light preset" % id, sun.global_transform.basis.z.dot(def.light.sun_basis.z.normalized()) > 0.9999 and sun.light_color == def.light.sun_color and env == def.light.environment)
		var ground := (map.get_node("NavigationRegion3D/Ground/MeshInstance3D") as MeshInstance3D).get_active_material(0) as ShaderMaterial
		var told := def.ground_params.keys().all(func(k: String) -> bool: return ground.get_shader_parameter(k) == def.ground_params[k])
		check("%s: the ground shader carries the map's own numbers" % id, told, str(def.ground_params.keys()))
		await unboot()
	MapRegistry.reset()
	check("after a visit to every map the registry is back on the default", MapRegistry.active().id == &"cove")
