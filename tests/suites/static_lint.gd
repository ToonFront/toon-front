extends "res://tests/lib/test_case.gd"
# The project as data: every scene and script loads, no dangling references, controls and layers as designed,
# audio and models sane, and for every map of the rotation: floor, walls and navmesh without holes, collision
# mirrored west/east, the test suites' spots clear, a building in sight of every flag, the light rules.

const MapProbe := preload("res://tests/lib/map_probe.gd")
## The headland count: a side is sea when its waterline lies this close past the wall (and a flag sees that sea)
const SEA_NEAR_M := 12.0

func files(dir: String, ext: String) -> Array:
	var out: Array = []
	var d := DirAccess.open(dir)
	if d == null:
		return out
	d.list_dir_begin()
	var name := d.get_next()
	while name != "":
		if d.current_is_dir():
			if not name.begins_with("."):
				out.append_array(files(dir.path_join(name), ext))
		elif name.ends_with(ext):
			out.append(dir.path_join(name))
		name = d.get_next()
	return out

func text_of(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	return f.get_as_text() if f else ""

func run() -> void:
	# ---------- scenes and scripts load ----------
	var scenes := files("res://scenes", ".tscn")
	var scripts := files("res://scripts", ".gd")
	var data_files := files("res://data", ".tres")
	var shaders := files("res://shaders", ".gdshader") + files("res://shaders", ".gdshaderinc")
	metric("data_file_count", data_files.size())
	metric("shader_count", shaders.size())
	metric("scene_count", scenes.size())
	metric("script_count", scripts.size())
	var bad_scenes := []
	for path in scenes:
		var packed := load(path) as PackedScene
		if packed == null or not packed.can_instantiate():
			bad_scenes.append(path)
	check("every .tscn loads as a PackedScene", bad_scenes.is_empty(), str(bad_scenes))
	var bad_scripts := []
	for path in scripts:
		var sc := load(path) as GDScript
		if sc == null or not sc.can_instantiate():
			bad_scripts.append(path)
	check("every .gd compiles", bad_scripts.is_empty(), str(bad_scripts))

	var bad_data := []
	for path in data_files:
		if load(path) == null:
			bad_data.append(path)
	check("every data file (.tres) loads", bad_data.is_empty() and data_files.size() >= 8, "%d files, bad: %s" % [data_files.size(), str(bad_data)])
	# One key, one action: two lanes bound F to the role tool and to the cart's get-on (merge of 2026-11-23).
	var by_key := {}
	for action in InputMap.get_actions():
		if String(action).begins_with("ui_"):
			continue
		for ev in InputMap.action_get_events(action):
			if ev is InputEventKey:
				var code: int = ev.physical_keycode if ev.physical_keycode != 0 else ev.keycode
				by_key[code] = by_key.get(code, []) + [String(action)]
	var shared_keys := []
	for code in by_key:
		if by_key[code].size() > 1:
			shared_keys.append("%s: %s" % [OS.get_keycode_string(code), ", ".join(by_key[code])])
	check("no key is bound to two game actions (project.godot input map)", shared_keys.is_empty(), str(shared_keys))

	# ---------- references ----------
	# A skin's model is optional by design: CharacterVisual wears the first skin whose model is on disk (the soldier
	# model is delivered separately). Every other path must exist, and at least one skin must be wearable.
	var optional := {}
	var wearable := 0
	var loaded := 0
	for skin_path in CharacterVisual.SKIN_PATHS:
		var skin := load(skin_path) as CharacterSkin
		if skin:
			loaded += 1
			optional[skin.model_path] = true # two skins may wear the same model (a team whose own is not made yet)
			wearable += int(skin.exists())
	for path in CineClips.ACTING_PATHS: # the story shorts' Mixamo acting library: procedural gestures stand in until it is made
		optional[path] = true
	for path in MatchLoader.WEB_BUILD_PATHS: # the web build's manifest, pack rules and export presets (feature webload)
		optional[path] = true
	check("every skin file loads and at least one skin's model is on disk", loaded == CharacterVisual.SKIN_PATHS.size() and wearable >= 1, "%d of %d wearable" % [wearable, loaded])
	# The two teams wear different models, but the same body: height, hit boxes and aim point are equal, so a
	# silhouette can never change the balance.
	var blue_skin := load(CharacterVisual.TEAM_SKIN_PATHS[BaseCharacter.Team.BLUE]) as CharacterSkin
	var red_skin := load(CharacterVisual.TEAM_SKIN_PATHS[BaseCharacter.Team.RED]) as CharacterSkin
	var unequal := []
	for field in ["fit_height_m", "head_center", "head_radius", "body_center", "body_size", "aim_height"]:
		if blue_skin == null or red_skin == null or blue_skin.get(field) != red_skin.get(field):
			unequal.append("%s: %s / %s" % [field, blue_skin.get(field) if blue_skin else "?", red_skin.get(field) if red_skin else "?"])
	check("the two team skins are the same body: equal fit_height_m, head_center, head_radius, body_center, body_size, aim_height", unequal.is_empty() and blue_skin.fit_height_m > 0.0,
		"blue %.2f m, head %.3f r %.3f, body %.3f %s, aim %.2f; differ: %s" % [blue_skin.fit_height_m, blue_skin.head_center, blue_skin.head_radius, blue_skin.body_center, blue_skin.body_size, blue_skin.aim_height, str(unequal)])
	var worn_blue := CharacterVisual.pick_skin(BaseCharacter.Team.BLUE)
	var worn_red := CharacterVisual.pick_skin(BaseCharacter.Team.RED)
	check("each team wears its own skin when its model is installed, else the installed one: never humans against robots",
		worn_blue != null and worn_red != null and worn_blue.exists() and worn_red.exists() and worn_blue.repaint_in_team_colours == worn_red.repaint_in_team_colours
		and (not blue_skin.exists() or worn_blue == blue_skin) and (not red_skin.exists() or worn_red == red_skin)
		and CharacterVisual.SKIN_PATHS.has(CharacterVisual.TEAM_SKIN_PATHS[BaseCharacter.Team.BLUE]) and CharacterVisual.SKIN_PATHS.has(CharacterVisual.TEAM_SKIN_PATHS[BaseCharacter.Team.RED]),
		"blue wears %s, red wears %s" % [worn_blue.model_path if worn_blue else "nothing", worn_red.model_path if worn_red else "nothing"])
	var missing := []
	# a private asset file (data/private_assets.txt) is absent in a public clone before tools/fetch_assets.sh: a
	# reference to one is judged only where the files are installed; every other path is judged everywhere
	var private := PrivateAssets.paths()
	var private_refs := 0
	var rx := RegEx.create_from_string("res://[A-Za-z0-9_./\\-]+")
	for path in scenes + scripts + data_files + shaders + ["res://project.godot"]:
		for m in rx.search_all(text_of(path)):
			var ref: String = m.get_string()
			if ref.ends_with("/") or ref.ends_with(".") or optional.has(ref):
				continue
			if private.has(ref) and not PrivateAssets.installed(ref):
				private_refs += 1
				continue
			if not (FileAccess.file_exists(ref) or DirAccess.dir_exists_absolute(ref) or ResourceLoader.exists(ref)):
				missing.append("%s -> %s" % [path, ref])
	check("every res:// path named in a scene, script, data file, shader or project.godot exists", missing.is_empty(),
		"%s; references to absent private asset files not judged here: %d" % [str(missing), private_refs])
	if private_refs > 0: # where the files are installed, the check above judges these references too
		skip("every res:// path to a private asset file exists (%d references)" % private_refs, PrivateAssets.reason())
	# the web build draws with the Compatibility renderer, which has no instance uniforms: a shader that declares
	# one does not compile there (the muzzle flashes, tracers and hit sparks once did)
	var per_instance := []
	for path in shaders:
		for line in text_of(path).split("\n"):
			if line.strip_edges().begins_with("instance uniform") or line.contains(" instance uniform "):
				per_instance.append(path)
				break
	check("no shader declares an instance uniform (the Compatibility renderer of the web build rejects them)", per_instance.is_empty() and shaders.size() >= 6, "%d shaders; with one: %s" % [shaders.size(), str(per_instance)])

	# models point at their palette texture
	var glb_missing := []
	for path in files("res://assets", ".glb"):
		var b := FileAccess.get_file_as_bytes(path)
		var json_len := b.decode_u32(12)
		var json = JSON.parse_string(b.slice(20, 20 + json_len).get_string_from_utf8())
		for img in (json.get("images", []) if json is Dictionary else []):
			var uri: String = img.get("uri", "")
			if uri != "" and not uri.begins_with("data:") and not FileAccess.file_exists(path.get_base_dir().path_join(uri)):
				glb_missing.append("%s -> %s" % [path.get_file(), uri])
	check("every model's external texture exists (Kenney colormap.png)", glb_missing.is_empty(), str(glb_missing))

	# every shader is used by a scene, a script, a data file or another shader
	var users_text := ""
	for path in scenes + scripts + data_files + shaders:
		users_text += text_of(path) + "\n"
	var unused_shaders := []
	for path in shaders:
		if users_text.count(path) == 0:
			unused_shaders.append(path.get_file())
	check("no orphaned shader", unused_shaders.is_empty() and shaders.size() >= 5, str(unused_shaders))

	# every script is used, and game code does not print
	var all_text := ""
	# a map's data file names its map script (data/maps/<id>.tres); a tool (tools/**/*.gd) is an entry point too
	for path in scenes + scripts + data_files + files("res://tools", ".gd"):
		all_text += text_of(path) + "\n"
	var unused := []
	for path in scripts:
		var src := text_of(path)
		var cname := ""
		for line in src.split("\n"):
			if line.begins_with("class_name "):
				cname = line.substr(11).strip_edges()
				break
		var by_path := all_text.count(path.get_file()) > 0
		var by_class := cname != "" and (all_text.count(cname) - src.count(cname)) > 0
		if not by_path and not by_class:
			unused.append(path.get_file())
	check("no orphaned script (each is a scene script or a named class something uses)", unused.is_empty(), str(unused))
	var prints := []
	for path in scripts:
		var n := 0
		for line in text_of(path).split("\n"):
			if line.strip_edges().begins_with("print(") or line.strip_edges().begins_with("print_debug("):
				n += 1
		if n > 0:
			prints.append("%s x%d" % [path.get_file(), n])
	check("game scripts contain no stray print() debugging", prints.is_empty(), str(prints))
	var classes := {}
	var dup := []
	for path in scripts:
		for line in text_of(path).split("\n"):
			if line.begins_with("class_name "):
				var cn := line.substr(11).strip_edges()
				if classes.has(cn):
					dup.append(cn)
				classes[cn] = path
	check("every class_name is unique", dup.is_empty(), str(dup))

	# ---------- project settings and the input map ----------
	check("main scene is the front door (scenes/front/front_door.tscn, which hands over to scenes/main.tscn) and both exist", ProjectSettings.get_setting("application/run/main_scene") == "res://scenes/front/front_door.tscn" and ResourceLoader.exists("res://scenes/front/front_door.tscn") and ResourceLoader.exists("res://scenes/main.tscn"))
	check("design size 1280 x 720 with canvas_items stretching", ProjectSettings.get_setting("display/window/size/viewport_width") == 1280 and ProjectSettings.get_setting("display/window/size/viewport_height") == 720 and ProjectSettings.get_setting("display/window/stretch/mode") == "canvas_items")
	check("physics gravity 9.8 and 60 physics ticks", ProjectSettings.get_setting("physics/3d/default_gravity") == 9.8 and Engine.physics_ticks_per_second == 60)
	var layer_names := ["Environment", "BlueTeam", "RedTeam", "Hitboxes", "CaptureZones"]
	var layers_ok := true
	for i in layer_names.size():
		layers_ok = layers_ok and ProjectSettings.get_setting("layer_names/3d_physics/layer_%d" % (i + 1)) == layer_names[i]
	check("physics layers 1-5 are named Environment, BlueTeam, RedTeam, Hitboxes, CaptureZones", layers_ok)

	var expect_keys := {"move_forward": KEY_W, "move_backward": KEY_S, "move_left": KEY_A, "move_right": KEY_D, "jump": KEY_SPACE,
		"reload": KEY_R, "weapon_1": KEY_1, "weapon_2": KEY_2, "ability_bandage": KEY_E, "ability_blazing": KEY_Q, "scoreboard": KEY_TAB, "pause": KEY_ESCAPE}
	var wrong := []
	for action in expect_keys:
		var ev := InputEventKey.new()
		ev.keycode = expect_keys[action]
		ev.physical_keycode = expect_keys[action]
		ev.pressed = true
		if not InputMap.has_action(action) or not InputMap.action_has_event(action, ev):
			wrong.append(action)
	check("keyboard map: WASD, Space, R, 1, 2, E, Q, Tab, Esc", wrong.is_empty(), str(wrong))
	var shoot := InputEventMouseButton.new()
	shoot.button_index = MOUSE_BUTTON_LEFT
	shoot.pressed = true
	var aim := InputEventMouseButton.new()
	aim.button_index = MOUSE_BUTTON_RIGHT
	aim.pressed = true
	check("mouse map: left = shoot, right = aim", InputMap.action_has_event("shoot", shoot) and InputMap.action_has_event("aim", aim))
	# a real synthetic key press travels all the way to the action
	var w := InputEventKey.new()
	w.keycode = KEY_W
	w.physical_keycode = KEY_W
	w.pressed = true
	Input.parse_input_event(w)
	await frames(2)
	check("a synthetic W key press reaches the move_forward action", Input.is_action_pressed("move_forward"))
	w.pressed = false
	Input.parse_input_event(w)
	await frames(2)
	check("and its release clears it", not Input.is_action_pressed("move_forward"))
	var unused_actions := []
	var all_scripts_text := ""
	for path in scripts:
		all_scripts_text += text_of(path)
	for action in InputMap.get_actions():
		if str(action).begins_with("ui_"):
			continue
		if all_scripts_text.count('"%s"' % action) == 0:
			unused_actions.append(str(action))
	if not unused_actions.is_empty():
		known_issue("input action(s) are bound but no script reads them", str(unused_actions))

	# ---------- audio ----------
	var audio := files("res://assets/audio", ".wav") + files("res://assets/audio", ".ogg")
	# twelve Kenney / first-pass sounds plus the eight synthesized by tools/make_game_sounds.py
	check("at least twenty sound files in the project (the eight synthesized game sounds included)", audio.size() >= 20 and ["footstep", "land", "impact_world", "impact_body", "kill_confirm", "ui_click", "respawn", "sea_loop"].all(func(n): return FileAccess.file_exists("res://assets/audio/%s.wav" % n)), str(audio.size()))
	for path in audio:
		var stream := load(path) as AudioStream
		if stream == null:
			check("sound %s loads" % path.get_file(), false)
			continue
		var length := stream.get_length()
		between("sound %s is between 0.03 and 12 s" % path.get_file(), length, 0.03, 12.0, " s")
		var wav := stream as AudioStreamWAV
		if wav and wav.format == AudioStreamWAV.FORMAT_16_BITS:
			var peak := 0
			var data := wav.data
			for i in range(0, data.size() - 1, 2):
				var v := absi(data.decode_s16(i))
				if v > peak:
					peak = v
			var level := peak / 32767.0
			metric("peak_" + path.get_file().get_basename(), level)
			between("sound %s is audible but not clipping (peak 0.05 - 0.99)" % path.get_file(), level, 0.05, 0.99)

	# ---------- the mix: buses, limiter, where each kind of sound goes ----------
	var bus_names := []
	for i in AudioServer.bus_count:
		bus_names.append(str(AudioServer.get_bus_name(i)))
	check("audio buses: Master, World, Weapons, UI, Ambience, Voice", bus_names == ["Master", "World", "Weapons", "UI", "Ambience", "Voice"], str(bus_names))
	check("the Master bus ends in a hard limiter (ten guns at once cannot clip the output)", AudioServer.get_bus_effect_count(0) >= 1 and AudioServer.get_bus_effect(0, AudioServer.get_bus_effect_count(0) - 1) is AudioEffectHardLimiter and AudioServer.is_bus_effect_enabled(0, AudioServer.get_bus_effect_count(0) - 1))
	check("gunfire runs through the World bus's compressor (Weapons -> World -> Master)", str(AudioServer.get_bus_send(AudioServer.get_bus_index("Weapons"))) == "World" and AudioServer.get_bus_effect(AudioServer.get_bus_index("World"), 0) is AudioEffectCompressor)
	check("the ambience sits well under the fight (at least 10 dB down)", AudioServer.get_bus_volume_db(AudioServer.get_bus_index("Ambience")) <= -10.0)
	check("the project theme is set and loads", ProjectSettings.get_setting("gui/theme/custom") == "res://data/ui/theme.tres" and load("res://data/ui/theme.tres") is Theme)

	# the headland rule fails first: a synthetic map that says headland but whose flags see the sea on one side only
	var one_side := headland_verdict({"north": true, "south": true, "west": true, "east": true}, {"a": ["south"], "b": ["south"], "c": ["south"]})
	check("the headland rule fails a map that says headland and sees the sea on one side (synthetic case)", one_side["sea_sides"] < 3 and one_side["short"] == ["a", "b", "c"], str(one_side))
	var one_flag := headland_verdict({"north": true, "south": true, "west": true, "east": true}, {"a": ["west", "south"], "b": ["north", "east"], "c": ["east"]})
	check("the headland rule fails a headland whose one flag sees the sea on one side only (synthetic case)", one_flag["sea_sides"] >= 3 and one_flag["short"] == ["c"], str(one_flag))
	# ---------- every map: floor, walls, navmesh, mirror, test spots, a building at each flag, light ----------
	for map_id in MapRegistry.all_ids(): # the conquest rotation and the Quick maps
		MapRegistry.select(map_id)
		await lint_map(MapRegistry.active())
		await unboot()
	MapRegistry.reset()

## One map's checks; every label starts with the map's id
func lint_map(def: MapDef) -> void:
	var id := String(def.id)
	var conquest := MatchModes.plays(def, MatchModes.CONQUEST) # else an Arena (the Quick modes): no conquest flags
	await boot(51)
	await freeze_ai()
	if CartDepot.of(): # the rides move: this lint checks the map's own geometry (feature cart, M13)
		CartDepot.of().clear()
		await frames(2)
	var map: MapRoot = main_node.get_node("Map")
	var space := main_node.get_viewport().world_3d.direct_space_state
	var bounds := def.bounds()
	var holes := []
	var tested := 0
	for ix in range(ceili(bounds.position.x) + 1, floori(bounds.end.x), 4):
		for iz in range(ceili(bounds.position.y) + 1, floori(bounds.end.y), 4):
			tested += 1
			var q := PhysicsRayQueryParameters3D.create(Vector3(ix, 30, iz), Vector3(ix, -5, iz), 1)
			var hit := space.intersect_ray(q)
			if hit.is_empty():
				holes.append(Vector2(ix, iz))
	check("%s: no holes in the floor: a ray down from every 4 m grid point lands on something" % id, holes.is_empty() and tested > (300 if conquest else 100), "%d of %d points" % [holes.size(), tested])
	var escapes := []
	var middle := Vector3(bounds.get_center().x, def.height(bounds.get_center().x, bounds.get_center().y) + 1.0, bounds.get_center().y)
	for dir in [Vector3.RIGHT, Vector3.LEFT, Vector3.FORWARD, Vector3.BACK]:
		var q2 := PhysicsRayQueryParameters3D.create(middle, middle + dir * 200.0, 1)
		var h2 := space.intersect_ray(q2)
		if h2.is_empty():
			escapes.append(dir)
	check("%s: the map is closed: walls stop a ray in all four directions" % id, escapes.is_empty(), str(escapes))

	# the navmesh: every walkable 2 m cell is reachable from both camps, and none lies inside scenery
	var region: NavigationRegion3D = map.get_node("NavigationRegion3D")
	var nav_map := region.get_navigation_map()
	metric("%s_navmesh_polygons" % id, region.navigation_mesh.get_polygon_count())
	var total := 0
	var island := []
	var pockets := []
	for ix in range(ceili(bounds.position.x) + 1, floori(bounds.end.x), 2):
		for iz in range(ceili(bounds.position.y) + 1, floori(bounds.end.y), 2):
			var closest := NavigationServer3D.map_get_closest_point(nav_map, Vector3(ix, def.height(ix, iz) + 0.5, iz))
			if Vector2(closest.x - ix, closest.z - iz).length() > 0.3:
				continue # nothing walkable here (a building, a wall). 0.3 m, not 1 m: beside a wall the nearest navmesh is a
				# step away on the ground, and the surface above the cell is the wall's top, which read as a pocket
			# the surface a player would stand on at this spot (the navmesh floats 0.5 m above it)
			var surface := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(ix, 40, iz), Vector3(ix, -5, iz), 1))
			if surface.is_empty() or absf(closest.y - (surface.position.y + 0.5)) > 0.7:
				# something is over this cell. Under a gate or an arcade a unit has air to stand in: a floor like any
				# other (it must be reachable, below). Inside a solid building it has none: a pocket.
				if surface.is_empty() or not MapProbe.standing_room(space, Vector3(ix, closest.y - 0.5, iz)):
					pockets.append("(%d, %d) under %s" % [ix, iz, (surface["collider"] as Node).name if not surface.is_empty() else "nothing"])
					continue
			total += 1
			for camp: Vector3 in [def.blue_camp, def.red_camp]:
				var path := NavigationServer3D.map_get_path(nav_map, camp, closest, true)
				if path.size() < 2 or path[path.size() - 1].distance_to(closest) > 1.0:
					island.append(Vector2(ix, iz))
					break
	metric("%s_navmesh_surface_cells" % id, total)
	metric("%s_navmesh_reachable_pct" % id, 100.0 * (total - island.size()) / maxf(1.0, total))
	metric("%s_navmesh_pocket_cells" % id, pockets.size())
	check("%s: the navmesh covers the map (2 x 2 m cells)" % id, total > bounds.get_area() / 4.0 * 0.6, "%d cells, map %.0f m2" % [total, bounds.get_area()])
	check("%s: every walkable cell is reachable from both camps (100 %%, no navmesh islands)" % id, island.is_empty(), "%d unreachable of %d: %s" % [island.size(), total, str(island.slice(0, 6))])
	check("%s: no pocket cells: no navmesh inside a building, a wall or a hill" % id, pockets.is_empty(), "%d: %s" % [pockets.size(), str(pockets.slice(0, 6))])
	# the navmesh is mirrored too: a half-metre cell walkable in the west is walkable in the east (the bake is not
	# exactly symmetric at the edge of a piece; a whole slot or pocket on one side is what this catches)
	var cells_half := 0
	var lopsided := 0
	for ix in range(1, floori(def.play_half_x * 2.0)):
		for iz in range(ceili(def.play_north * 2.0) + 1, floori(def.play_south * 2.0)):
			var x := ix * 0.5 + 0.25
			var z := iz * 0.5 + 0.25
			var w := NavigationServer3D.map_get_closest_point(nav_map, Vector3(-x, def.height(-x, z) + 0.5, z))
			var e := NavigationServer3D.map_get_closest_point(nav_map, Vector3(x, def.height(x, z) + 0.5, z))
			cells_half += 1
			lopsided += int((Vector2(w.x + x, w.z - z).length() < 0.2) != (Vector2(e.x - x, e.z - z).length() < 0.2))
	metric("%s_navmesh_mirror_differs_pct" % id, 100.0 * lopsided / maxf(1.0, cells_half))
	check("%s: the navmesh is mirrored west/east (under 1.5 %% of half-metre cells differ)" % id, lopsided * 100.0 / maxf(1.0, cells_half) < 1.5, "%d of %d cells" % [lopsided, cells_half])
	for camp: Vector3 in [def.blue_camp, def.red_camp]:
		var snap := NavigationServer3D.map_get_closest_point(nav_map, camp)
		check("%s: camp %s sits on the navmesh (within 1 m)" % [id, str(camp)], Vector2(snap.x - camp.x, snap.z - camp.z).length() < 1.0 and absf(snap.y - camp.y) < 1.5)
	var fl := flags()
	var linked := true
	for a in fl:
		for b in fl:
			if a != b:
				var pth := NavigationServer3D.map_get_path(nav_map, a.global_position, b.global_position, true)
				linked = linked and pth.size() > 1 and pth[pth.size() - 1].distance_to(b.global_position) < 2.5
	if conquest:
		check("%s: all three flags connect to each other in both directions" % id, linked and fl.size() == 3)
	# every path a bot can be given must keep the capsule (r 0.4) clear of walls, with a hand's breadth to spare
	var fat := CapsuleShape3D.new()
	fat.radius = 0.5
	fat.height = 1.8
	var tight := []
	var probes := 0
	var routes: Array = []
	# the ground itself (a hillside, a bluff) is not a wall: only what stands on it counts
	var not_walls: Array[RID] = [(map.get_node("NavigationRegion3D/Ground") as CollisionObject3D).get_rid()]
	for body in map.get_node("Bedrock").find_children("*", "CollisionObject3D", true, false) if map.has_node("Bedrock") else []:
		not_walls.append((body as CollisionObject3D).get_rid())
	var points: Array = MatchModes.objective_points(def).map(func(p: Array) -> Vector3: return p[1]) # the flags, or the hill's spots
	for a: Vector3 in points:
		routes.append([def.blue_camp, a])
		routes.append([def.red_camp, a])
		for b: Vector3 in points:
			if a != b:
				routes.append([a, b])
	for route in routes:
		var pts := NavigationServer3D.map_get_path(nav_map, route[0], route[1], true)
		for i in range(1, pts.size()):
			var seg_len: float = pts[i - 1].distance_to(pts[i])
			var steps := maxi(1, ceili(seg_len / 0.5))
			for k in steps + 1:
				var at: Vector3 = pts[i - 1].lerp(pts[i], float(k) / steps)
				if def.slope_deg(at.x, at.z) > 4.0 or def.slope_deg(at.x + 0.6, at.z) > 4.0 or def.slope_deg(at.x - 0.6, at.z) > 4.0 or def.slope_deg(at.x, at.z + 0.6) > 4.0 or def.slope_deg(at.x, at.z - 0.6) > 4.0:
					continue # on a hillside a vertical capsule scrapes the slope itself; this check is about walls
				var q3 := PhysicsShapeQueryParameters3D.new()
				q3.shape = fat
				# the navmesh floats 0.5 m above the floor; lift the capsule a hand's breadth so slopes do not count as walls
				q3.transform = Transform3D(Basis.IDENTITY, Vector3(at.x, at.y - 0.5 + 1.05, at.z))
				q3.collision_mask = 1
				q3.exclude = not_walls
				probes += 1
				if not space.intersect_shape(q3, 1).is_empty():
					tight.append("(%.1f, %.1f)" % [at.x, at.z])
	metric("%s_navmesh_path_probes" % id, probes)
	metric("%s_navmesh_path_tight_spots" % id, tight.size())
	check("%s: every navmesh path keeps a 0.5 m wide capsule clear of the walls (no corner scraping)" % id, tight.is_empty() and probes > 300, "%d of %d probes overlap, e.g. %s" % [tight.size(), probes, str(tight.slice(0, 5))])
	var off_ground := fl.filter(func(f: CapturePoint) -> bool: return absf(f.global_position.y - def.height(f.global_position.x, f.global_position.z)) > 0.06)
	check("%s: every flag stands on the ground under it" % id, off_ground.is_empty(), str(off_ground.map(func(f: CapturePoint) -> String: return f.point_id)))
	if def.id == &"cove":
		check("cove: the Bravo flag stands on the hilltop, 3.8 m up, and the pier flag at ground level", absf(flag("bravo").global_position.y - 3.8) < 0.01 and flag("alpha").global_position.y < 0.2)

	# ---------- the set pieces are where the fights are: stand at a flag and you see a building ----------
	for f: CapturePoint in fl:
		var seen := MapProbe.seen_building(space, f.global_position, map, 25.0)
		check("%s: standing at flag %s (eye 1.6 m) you see a building within 25 m" % [id, f.short_name], not seen.is_empty(),
			"%s at %.1f m" % [seen.get("name", "none"), float(seen.get("distance", -1.0))])
	# each flag is its own place: what a player at A sees is not what a player at C sees (twin pieces share their
	# collision, not their look), and a flag's named set piece is in sight from its pole
	# (seen_kinds weighs each kind by how much of the view it fills; a twin pair counts as two kinds)
	var all_round := {}
	var toward_piece := {}
	for flag_def: MapFlag in def.flags:
		all_round[flag_def.short_name] = MapProbe.seen_kinds(space, flag_def.position, map, 25.0)
		if flag_def.set_piece != Vector3.ZERO:
			toward_piece[flag_def.short_name] = MapProbe.seen_kinds(space, flag_def.position, map, 25.0, flag_def.set_piece - flag_def.position, 37.5)
	metric("%s_flag_a_c_alike_all_round" % id, MapProbe.kinds_alike(all_round.get("A", {}), all_round.get("C", {})))
	if toward_piece.has("A") and toward_piece.has("C"):
		# the view a player gets from the pole toward the flag's set piece (the eye shot's 75 degree view): A and C
		# must not show the same things (Fog Harbour before its identity pass, looking at the middle: 0.89 alike, the same two
		# red-roof cottages and sandbags from both; after, toward the gate and the market arcade: 0.01)
		var alike := MapProbe.kinds_alike(toward_piece["A"], toward_piece["C"])
		metric("%s_flag_a_c_alike" % id, alike)
		check("%s: flags A and C look different from the pole toward their set pieces (under 0.35 alike by what fills the view)" % id, alike < 0.35,
			"%.2f alike; A sees %s; C sees %s" % [alike, str(toward_piece["A"]), str(toward_piece["C"])])
	for flag_def: MapFlag in def.flags:
		if flag_def.set_piece == Vector3.ZERO:
			continue
		var pole := flag_def.position + Vector3(0.0, MapProbe.EYE_HEIGHT, 0.0)
		var hit_piece := space.intersect_ray(PhysicsRayQueryParameters3D.create(pole, flag_def.set_piece, 1))
		var reach_m: float = pole.distance_to(flag_def.set_piece) if hit_piece.is_empty() else pole.distance_to(hit_piece["position"])
		check("%s: from flag %s's pole (eye 1.6 m) its set piece is in sight" % [id, flag_def.short_name], reach_m >= pole.distance_to(flag_def.set_piece) - 1.5,
			"the line stops %.1f m short, at %s" % [pole.distance_to(flag_def.set_piece) - reach_m, (hit_piece["collider"] as Node).name if not hit_piece.is_empty() else "-"])
	# a map that says it is a headland (MapDef.headland; main's ruling, feature covemap 2026-11-25: said by the map, never
	# guessed from the terrain): from every flag the sea is in sight on at least two sides, and the geometry agrees (3 or
	# more sides whose waterline lies within SEA_NEAR_M past the wall's middle AND that a flag sees at eye height).
	# A map that does not say headland gets no sea check (the Cove: its west and east edges are cliffs by design).
	if def.headland:
		var invisible: Array[RID] = [] # the boundary walls stop units, not eyes
		for body in map.get_node("Boundary").find_children("*", "CollisionObject3D", true, false):
			invisible.append((body as CollisionObject3D).get_rid())
		var mid_z := (def.play_north + def.play_south) * 0.5
		var near := {
			"north": _sea_past(def, Vector2(0.0, def.play_north), Vector2(0.0, -1.0), float(-def.mesh_min.y)) <= SEA_NEAR_M,
			"south": _sea_past(def, Vector2(0.0, def.play_south), Vector2(0.0, 1.0), float(def.mesh_max.y)) <= SEA_NEAR_M,
			"west": _sea_past(def, Vector2(-def.play_half_x, mid_z), Vector2(-1.0, 0.0), float(-def.mesh_min.x)) <= SEA_NEAR_M,
			"east": _sea_past(def, Vector2(def.play_half_x, mid_z), Vector2(1.0, 0.0), float(def.mesh_max.x)) <= SEA_NEAR_M}
		var sees := {}
		for f: CapturePoint in fl:
			var eye := f.global_position + Vector3(0.0, MapProbe.EYE_HEIGHT, 0.0)
			var sides: Array[String] = []
			# a fan of nine rays a side (40 degrees each way), each to the sea 160 m out: a side counts when one gets there
			for side: Array in [["north", -PI / 2.0], ["south", PI / 2.0], ["west", PI], ["east", 0.0]]:
				for k in 9:
					var angle: float = side[1] + deg_to_rad(-40.0 + k * 10.0)
					var ray := PhysicsRayQueryParameters3D.create(eye, Vector3(eye.x + cos(angle) * 160.0, def.sea_level, eye.z + sin(angle) * 160.0), 1)
					ray.exclude = invisible
					if space.intersect_ray(ray).is_empty():
						sides.append(side[0])
						break
			sees[f.point_id] = sides
		var verdict := headland_verdict(near, sees)
		print("HEADLAND %s near=%s seen=%s sea_sides=%d" % [id, str(near), str(sees), verdict["sea_sides"]])
		check("%s: the map says headland and the sea lies past 3 or more of its sides, in sight from a flag" % id, verdict["sea_sides"] >= 3, "%d sides: near %s, seen %s" % [verdict["sea_sides"], str(near), str(sees)])
		for f: CapturePoint in fl:
			check("%s: from flag %s (eye 1.6 m) the sea is in sight on at least two sides (a headland)" % [id, f.short_name], not (verdict["short"] as Array).has(f.point_id), str(sees[f.point_id]))
	# a bridge stands in its channel (its wrapper says how high its deck is and how long): the deck is level with
	# both banks, so a unit walks on and off it without a step
	for node in region.find_children("*", "StaticBody3D", true, false):
		if not node.has_meta("bridge_deck"):
			continue
		var bridge := node as Node3D
		var deck_y: float = bridge.global_position.y + float(node.get_meta("bridge_deck"))
		var along: Vector3 = bridge.global_transform.basis.x.normalized() * (float(node.get_meta("bridge_length")) * 0.5 + 0.25)
		var steps: Array[float] = []
		for end: Vector3 in [bridge.global_position + along, bridge.global_position - along]:
			steps.append(absf(def.height(end.x, end.z) - deck_y))
		check("%s: bridge %s: its deck is level with both banks (within 8 cm)" % [id, node.name], steps.max() <= 0.08, "steps of %.2f and %.2f m" % [steps[0], steps[1]])
	var blocked := MapProbe.blocked_spots(space, def)
	check("%s: the test suites' unit spots are clear (a 0.45 m capsule stands on the ground in each)" % id, blocked.is_empty() and not def.test_spots.is_empty(), "%d blocked: %s" % [blocked.size(), str(blocked.slice(0, 5))])

	# ---------- west and east: the same collision footprints ----------
	var west: Array[Rect2] = []
	var east: Array[Rect2] = []
	var names := {}
	for fp in MapProbe.footprints(map):
		var rect: Rect2 = fp["rect"]
		var at := (fp["body"] as Node3D).global_position
		if absf(at.x) <= def.mirror_exempt_half.x and absf(at.z) <= def.mirror_exempt_half.y:
			continue # inside the exempt middle (the Cove's old quay: pier at A, bastion at C; static_lint's cover pairs hold it)
		if absf(rect.get_center().x) < 0.05:
			if absf(rect.position.x + rect.end.x) > 0.05:
				names[rect] = fp["name"] # stands on the middle line but is not symmetric
			continue
		(west if rect.get_center().x < 0.0 else east).append(rect)
		names[rect] = fp["name"]
	var unmatched := []
	for rect in west:
		var twin := Rect2(Vector2(-rect.end.x, rect.position.y), rect.size)
		if not east.any(func(other: Rect2) -> bool: return other.position.distance_to(twin.position) <= 0.07 and other.size.distance_to(twin.size) <= 0.07):
			unmatched.append(names[rect])
	check("%s: every collision footprint in the west has its mirror image in the east, within 5 cm" % id, unmatched.is_empty() and west.size() == east.size() and west.size() >= 20,
		"%d west, %d east; without a twin: %s" % [west.size(), east.size(), str(unmatched.slice(0, 6))])

	# ---------- the look: one lighting rig, sea, sky ----------
	var env: Environment = (map.get_node("WorldEnvironment") as WorldEnvironment).environment
	check("%s: the sky is a procedural sky and the ambient light comes from it" % id, env.background_mode == Environment.BG_SKY and env.sky != null and env.sky.sky_material is ProceduralSkyMaterial and env.ambient_light_source == Environment.AMBIENT_SOURCE_SKY)
	# distance fog: on, and a fight stays readable in it. At 20 m it takes under a fifth of a unit's colour (the
	# exponential presets' old limit, density under 0.01, is the same number); a map may be much foggier far away.
	var fog_near := MapProbe.fog_share(env, 20.0)
	var fog_far := MapProbe.fog_share(env, 150.0)
	metric("%s_fog_share_at_20m" % id, fog_near)
	metric("%s_fog_share_at_150m" % id, fog_far)
	check("%s: filmic tonemap, glow on but only for what is brighter than lit ground (threshold >= 1.5), distance fog on and under 20 %% at 20 m" % id,
		env.tonemap_mode == Environment.TONE_MAPPER_FILMIC and env.glow_enabled and env.glow_hdr_threshold >= 1.5 and env.fog_enabled and env.fog_density > 0.0 and fog_near < 0.2 and fog_far > fog_near,
		"fog takes %.0f %% at 20 m, %.0f %% at 150 m" % [fog_near * 100.0, fog_far * 100.0])
	check("%s: the costly screen-space effects stay off on this integrated-GPU target (SSAO, SSR, SSIL, SDFGI, volumetric fog)" % id,
		not env.ssao_enabled and not env.ssr_enabled and not env.ssil_enabled and not env.sdfgi_enabled and not env.volumetric_fog_enabled)
	var lights := map.find_children("*", "DirectionalLight3D", true, false)
	var sun: DirectionalLight3D = lights[0] if lights.size() == 1 else null
	check("%s: one sun: warm, shadows on, four cascades" % id, sun != null and sun.light_color.r > sun.light_color.b + 0.1 and sun.shadow_enabled and sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS)
	var to_sun: Vector3 = sun.global_transform.basis.z
	var sun_range := def.light.sun_elevation_range
	between("%s: the sun stands inside its preset's range above the horizon (noon 35-60: readable shadows; dusk lower)" % id, rad_to_deg(asin(to_sun.y)), sun_range.x, sun_range.y, " deg")
	# the ground casts shadows unless the map is level where units walk (then its shadow passes are wasted triangles)
	var relief := Vector2(INF, -INF)
	for ix in range(ceili(bounds.position.x), floori(bounds.end.x) + 1, 2):
		for iz in range(ceili(bounds.position.y), floori(bounds.end.y) + 1, 2):
			relief = Vector2(minf(relief.x, def.height(ix, iz)), maxf(relief.y, def.height(ix, iz)))
	var ground_mesh := map.get_node("NavigationRegion3D/Ground/MeshInstance3D") as MeshInstance3D
	var casts := ground_mesh.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	check("%s: the ground casts shadows, or the map is level where units walk (under 1.5 m of relief)" % id, casts == def.ground_casts_shadows and (casts or relief.y - relief.x <= 1.5),
		"casts %s, relief %.1f m" % [casts, relief.y - relief.x])
	var sea: MeshInstance3D = map.get_node("Scenery/Sea")
	var sea_material := sea.get_active_material(0) as ShaderMaterial
	check("%s: the sea lies below the ground and reaches past the camera's far plane" % id, sea.global_position.y < -0.2 and is_equal_approx(sea.global_position.y, def.sea_level) and (sea.mesh as PlaneMesh).size.x >= 1800.0)
	check("%s: the sea's glints point at the sun in the sky" % id, (sea_material.get_shader_parameter("sun_dir") as Vector3).is_equal_approx(to_sun))
	# the map tells the sea where its shore is: the waterline in the south (the terrain meets sea level there), and
	# on every other side where the ground goes under the sea (a headland); a cliff side reaches the terrain's edge
	var half: Vector2 = sea_material.get_shader_parameter("quay_half") if sea_material.get_shader_parameter("quay_half") != null else Vector2.ZERO
	var centre: Vector2 = sea_material.get_shader_parameter("quay_centre") if sea_material.get_shader_parameter("quay_centre") != null else Vector2.ZERO
	var shore := Vector2(centre.x + half.x, centre.y + half.y)
	var north_z := centre.y - half.y
	var north_ok := absf(def.height(0.0, north_z) - def.sea_level) < 0.03 or is_equal_approx(north_z, -shore.y)
	check("%s: the sea knows the shore (its foam follows the waterline south, and north where there is sea)" % id, absf(def.height(0.0, shore.y) - def.sea_level) < 0.03 and shore.y > def.play_south and shore.x >= def.play_half_x and north_ok,
		"shore at z %.2f and %.2f (ground %.2f m there, sea %.2f m), x %.0f" % [shore.y, north_z, def.height(0.0, shore.y), def.sea_level, shore.x])
	var scenery_bodies := map.get_node("Scenery").find_children("*", "CollisionObject3D", true, false)
	check("%s: scenery is only scenery: nothing in it collides" % id, scenery_bodies.is_empty(), str(scenery_bodies.size()))
	var standard := []
	for node in map.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.name in ["FlagMesh", "ZoneRing", "Lantern"]:
			continue # the flag cloth and the zone ring are state colours, the lantern glows
		for surface in mi.mesh.get_surface_count():
			if not mi.get_active_material(surface) is ShaderMaterial:
				standard.append(str(map.get_path_to(mi)))
	check("%s: every surface of the map uses one of the game's own shaders (toon, ground, sea): no default grey PBR" % id, standard.is_empty(), str(standard.slice(0, 5)))

	# ---------- cover: mirrored west / east, so neither team gets the better ground ----------
	var cover := map.get_node("NavigationRegion3D/Cover")
	var unpaired := []
	var pairs := 0
	for west_node in cover.get_children():
		if not str(west_node.name).ends_with("West"):
			continue
		var east_node := cover.get_node_or_null(str(west_node.name).trim_suffix("West") + "East") as Node3D
		var w3 := west_node as Node3D
		var turned := east_node != null and absf(angle_difference(east_node.rotation.y, -w3.rotation.y)) > 0.001
		if turned:
			# the twin's art may face another way (a shop front toward its square) when its collision is still the
			# mirror image: a square block
			var w_rect := MapProbe.ground_rect(w3)
			var e_rect := MapProbe.ground_rect(east_node)
			turned = w_rect.size.x <= 0.0 or Vector2(-w_rect.end.x, w_rect.position.y).distance_to(e_rect.position) > 0.05 or w_rect.size.distance_to(e_rect.size) > 0.05
		if east_node == null or not east_node.position.is_equal_approx(Vector3(-w3.position.x, w3.position.y, w3.position.z)) or turned:
			unpaired.append(str(west_node.name))
		else:
			pairs += 1
	check("%s: every cover prop on the west half has its mirror image on the east half" % id, unpaired.is_empty() and pairs >= 12, "%d pairs, unpaired: %s" % [pairs, str(unpaired)])
	var blue_base: Vector3 = map.get_node("Bases/BlueBase").global_position
	var red_base: Vector3 = map.get_node("Bases/RedBase").global_position
	check("%s: the two bases mirror each other" % id, red_base.is_equal_approx(Vector3(-blue_base.x, blue_base.y, blue_base.z)))
	if conquest: check("%s: flags A and C mirror each other across the middle, B is on the axis" % id, absf(flag("alpha").global_position.x + flag("charlie").global_position.x) < 0.01 and absf(flag("alpha").global_position.z - flag("charlie").global_position.z) < 0.01 and absf(flag("bravo").global_position.x) < 0.01)
	var blocked_spawns := []
	var probe_shape := CapsuleShape3D.new()
	probe_shape.radius = 0.45
	probe_shape.height = 1.8
	for unit in characters():
		var q4 := PhysicsShapeQueryParameters3D.new()
		q4.shape = probe_shape
		q4.transform = Transform3D(Basis.IDENTITY, unit.global_position + Vector3(0, 1.0, 0))
		q4.collision_mask = 1
		if not space.intersect_shape(q4, 1).is_empty():
			blocked_spawns.append(unit.character_name)
	check("%s: no unit spawns inside cover or a wall" % id, blocked_spawns.is_empty(), str(blocked_spawns))


## The headland rule as a pure function, for a map that says headland: near = {side: the sea lies within SEA_NEAR_M
## past that wall}, seen = {flag: the sides whose sea it sees}. "sea_sides" counts the sides near AND seen from some
## flag (a headland needs 3 or more); "short" lists the flags that see fewer than two sides.
static func headland_verdict(near: Dictionary, seen: Dictionary) -> Dictionary:
	var sea_sides := 0
	for side: String in ["north", "south", "west", "east"]:
		if near.get(side, false) and seen.values().any(func(sides: Array) -> bool: return sides.has(side)):
			sea_sides += 1
	var short: Array = seen.keys().filter(func(k: Variant) -> bool: return (seen[k] as Array).size() < 2)
	return {"sea_sides": sea_sides, "short": short}

## How far past the wall (from `from`, outwards along `out`) the ground first goes under the sea; INF when it never
## does before `limit` (map_root.gd _waterline, measured from the wall)
static func _sea_past(def: MapDef, from: Vector2, out: Vector2, limit: float) -> float:
	var at := from
	while def.height(at.x, at.y) > def.sea_level:
		if absf(at.dot(out)) >= limit:
			return INF
		at += out * 0.05
	return (at - from).length()
