extends SceneTree
# GPU tiles of the frames that tests/suites/cove_frames.gd measured (its out=<file>.json), from the same cameras, plus
# the map's overview. One RENDER line a tile: draw calls, primitives, GPU ms (the units are hidden: this is the map).
# It needs a window, as map_shots.gd does:
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1280x720 --wayland-display tf-cove -- \
#     sh -c 'env -u WAYLAND_DISPLAY timeout 240 godot --display-driver x11 --path . --script tools/map_kit/frame_shots.gd -- \
#       map=cove frames=/abs/frames.json out=/abs/dir [pick=name,name] [save=/abs/cameras.json]'
#
# Without pick= it takes the sheet set: the overview, one spawn frame a team, one 60 m frame a flag and four match
# frames spread over the list. save= writes the cameras it used, so a later run shoots the same ones after the map
# changed (frames=<that file> pick=all). own=charlie:red holds that flag for the shot. Then: python3 tools/map_kit/sheet.py <dir> <sheet.png> <title>

const MapShots := preload("res://tools/map_kit/map_shots.gd")

var _args := {}

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.split("=", true, 1)
		if kv.size() == 2:
			_args[kv[0]] = kv[1]
	GameSettings.config_path = ""
	_run()

func _run() -> void:
	var out: String = _args.get("out", "user://")
	DirAccess.make_dir_recursive_absolute(out)
	await process_frame
	seed(1)
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var def := MapRegistry.active()
	for i in 30:
		await physics_frame
	for c in get_nodes_in_group("characters"):
		c.set_physics_process(false)
		var brain: Node = c.get_node_or_null("BotBrain")
		if brain:
			brain.set_physics_process(false)
		(c as Node3D).visible = false
	main.get_node("HUD").set("visible", false)
	# own=charlie:red shows that flag held (its ring and cloth in the team's colour), for a close-up of a ring
	if _args.has("own"):
		var parts := String(_args["own"]).split(":")
		for f in get_nodes_in_group("capture_points"):
			var point := f as CapturePoint
			if point.point_id == parts[0]:
				var red := parts[1] == "red"
				point.set_process(false)
				point.current_owner = CapturePoint.OwnerTeam.RED if red else CapturePoint.OwnerTeam.BLUE
				point.capture_progress = -100.0 if red else 100.0
				point.update_visuals()
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(_args.get("frames", "")))
	var frames: Array = data["frames"]
	var chosen: Array = []
	var pick: String = _args.get("pick", "")
	if pick == "all":
		chosen = frames
	elif pick != "":
		var names := pick.split(",", false)
		chosen = frames.filter(func(f: Dictionary) -> bool: return names.has(f["name"]))
	else:
		chosen = _sheet_set(def, frames)
	var cam := Camera3D.new()
	cam.far = 900.0
	root.add_child(cam)
	cam.make_current()
	for f: Dictionary in chosen:
		cam.global_transform = Transform3D(Basis(_v(f["x"]), _v(f["y"]), _v(f["z"])), _v(f["origin"]))
		cam.fov = float(f.get("fov", data.get("fov", 75.0)))
		await _measure_and_save(def, f["name"], out)
	if _args.has("save"):
		var file := FileAccess.open(_args["save"], FileAccess.WRITE)
		file.store_string(JSON.stringify({"map": String(def.id), "fov": data.get("fov", 75.0), "frames": chosen}, " "))
		file.close()
	quit(0)

func _v(a: Array) -> Vector3:
	return Vector3(a[0], a[1], a[2])

func _sheet_set(def: MapDef, frames: Array) -> Array:
	var out: Array = []
	var over: Dictionary = MapShots.shot_list(def)[0]
	var t := Transform3D(Basis.IDENTITY, over["from"]).looking_at(over["at"], Vector3.UP)
	out.append({"name": "00_overview", "kind": "overview", "fov": over["fov"], "origin": [t.origin.x, t.origin.y, t.origin.z],
		"x": [t.basis.x.x, t.basis.x.y, t.basis.x.z], "y": [t.basis.y.x, t.basis.y.y, t.basis.y.z], "z": [t.basis.z.x, t.basis.z.y, t.basis.z.z]})
	var spawns := frames.filter(func(f: Dictionary) -> bool: return f["kind"] == "spawn")
	spawns.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["origin"][0] < b["origin"][0])
	if not spawns.is_empty():
		out.append(spawns[0])
		out.append(spawns[spawns.size() - 1])
	var flags_done := {}
	for f: Dictionary in frames:
		if f["kind"] == "flag60":
			var flag: String = String(f["name"]).get_slice("_", 1)
			if not flags_done.has(flag):
				flags_done[flag] = true
				out.append(f)
	var matches := frames.filter(func(f: Dictionary) -> bool: return f["kind"] == "match")
	for share: float in [0.07, 0.31, 0.58, 0.83]:
		if not matches.is_empty():
			out.append(matches[int(share * matches.size())])
	return out

func _measure_and_save(def: MapDef, shot: String, out: String) -> void:
	var vp := root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	for i in 12:
		await process_frame
	var n := 40
	var gpu := 0.0
	var draws := 0.0
	var prims := 0
	for i in n:
		await process_frame
		gpu += RenderingServer.viewport_get_measured_render_time_gpu(vp)
		draws += RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
		prims = maxi(prims, RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME))
	print("RENDER map=%s shot=%s draw_calls=%d primitives=%d gpu_ms=%.2f budget=%s" % [def.id, shot, roundi(draws / n), prims, gpu / n, "OK" if prims <= MapShots.PRIMITIVE_BUDGET else "OVER"])
	await RenderingServer.frame_post_draw
	var path := "%s/%s.png" % [out, shot]
	root.get_texture().get_image().save_png(path)
	print("SHOT ", path)
