extends SceneTree
# The render-budget shot list of a map, made from its MapDef: from each camp, at each flag and over the whole map.
# Each view is measured (draw calls, primitives, GPU and CPU ms) and saved as a PNG. It needs a window (the headless
# engine draws nothing): run it inside a headless mutter with your own display name.
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1280x720 --wayland-display tf-maps -- \
#     sh -c 'env -u WAYLAND_DISPLAY godot --display-driver x11 --path . --script tools/map_kit/map_shots.gd -- map=<id> out=/abs/dir'
#
# Output: <out>/<id>_<shot>.png and one line a shot:
#   RENDER map=<id> shot=<name> draw_calls=<n> primitives=<n> gpu_ms=<mean> cpu_ms=<mean> frame_ms=<mean> budget=<OK|OVER>
# Budget (ART_STYLE.md, PRD): 900k primitives and 6 ms GPU a frame at 720p.
#   shots=overview,camp_blue,... picks some; settle=<s> lets the bots spread over the map first (default 20).
# Each view is measured twice: as played (the units where the match left them) and the map alone (units hidden,
# shot=<name>_map). Ten units in one view cost about 400k primitives (body, outline and four shadow cascades),
# so the map-alone line is the one a layout change moves.

const PRIMITIVE_BUDGET := 900000
const GPU_MS_BUDGET := 6.0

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
	seed(int(_args.get("seed", "1"))) # the same units in the same places every run: the numbers compare
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var def := MapRegistry.active()
	# let the match play a little so the units stand where fights happen, then freeze it (the player too)
	var player: Node = null
	for c in get_nodes_in_group("characters"):
		if c is Player:
			player = c
	if player:
		player.set_physics_process(false)
	for i in int(float(_args.get("settle", "20")) * 60.0):
		await physics_frame
	for c in get_nodes_in_group("characters"):
		c.set_physics_process(false)
		var brain: Node = c.get_node_or_null("BotBrain")
		if brain:
			brain.set_physics_process(false)
	main.get_node("HUD").set("visible", false)
	var cam := Camera3D.new()
	cam.far = 900.0
	root.add_child(cam)
	var wanted: PackedStringArray = String(_args.get("shots", "")).split(",", false)
	for shot in shot_list(def):
		if not wanted.is_empty() and not wanted.has(shot["name"]):
			continue
		cam.global_position = _clear_spot(shot["from"], shot["at"]) if shot.get("orbit", false) else shot["from"]
		cam.look_at(shot["at"])
		cam.fov = shot["fov"]
		cam.make_current()
		await _measure_and_save(def, shot["name"], out)
		for c in get_nodes_in_group("characters"):
			(c as Node3D).visible = false
		await _measure_and_save(def, shot["name"] + "_map", out, false)
		for c in get_nodes_in_group("characters"):
			(c as Node3D).visible = true
	quit(0)

## The views of a map: overview, one from each camp toward the middle, and three at each flag (eye height at the
## pole looking toward the middle of the map, the flag's set piece from 12 m, and its waterfront from outside the
## nearest wall)
static func shot_list(def: MapDef) -> Array[Dictionary]:
	var shots: Array[Dictionary] = []
	var b := def.bounds()
	var mid := Vector3(0.0, def.height(0.0, b.get_center().y), b.get_center().y)
	shots.append({"name": "overview", "from": Vector3(-0.07 * b.size.x, 0.48 * b.size.y, def.play_south + 0.18 * b.size.y), "at": Vector3(0.0, 0.0, b.get_center().y - 0.05 * b.size.y), "fov": 60.0})
	for camp: Array in [["camp_blue", def.blue_camp], ["camp_red", def.red_camp]]:
		var at: Vector3 = camp[1]
		var eye := Vector3(at.x, def.height(at.x, at.z) + 1.7, at.z)
		shots.append({"name": camp[0], "from": eye, "at": Vector3(mid.x, eye.y - 1.0, mid.z), "fov": 75.0})
	for flag in def.flags:
		var p := flag.position
		var eye := Vector3(p.x, def.height(p.x, p.z) + 1.6, p.z)
		var toward := Vector3(mid.x - p.x, 0.0, mid.z - p.z)
		if toward.length() < 1.0:
			toward = Vector3(0.0, 0.0, 1.0) # the middle flag looks south, over the map
		toward = toward.normalized()
		if flag.set_piece != Vector3.ZERO:
			# a named set piece: the eye looks at it, and the flag view stands behind the pole looking past it at the set piece
			var to_piece := Vector3(flag.set_piece.x - p.x, 0.0, flag.set_piece.z - p.z).normalized()
			shots.append({"name": "flag_%s_eye" % flag.short_name.to_lower(), "from": eye, "at": Vector3(flag.set_piece.x, eye.y + 0.6, flag.set_piece.z), "fov": 75.0})
			var behind := p - to_piece * 11.0
			behind.y = def.height(behind.x, behind.z) + 4.5
			shots.append({"name": "flag_%s" % flag.short_name.to_lower(), "from": behind, "at": p.lerp(flag.set_piece, 0.55) + Vector3(0.0, 1.5, 0.0), "fov": 70.0, "orbit": true})
		else:
			shots.append({"name": "flag_%s_eye" % flag.short_name.to_lower(), "from": eye, "at": eye + toward * 20.0 + Vector3(0.0, -0.8, 0.0), "fov": 75.0})
			# the set piece: from 12 m out on the side away from the map's middle (south for B), 4 m up
			var back := -toward if p.x != 0.0 else Vector3(0.0, 0.0, 1.0)
			var from := p + back * 12.0 + Vector3(0.0, 4.0, 0.0)
			from.y = def.height(from.x, from.z) + 4.0
			shots.append({"name": "flag_%s" % flag.short_name.to_lower(), "from": from, "at": p + Vector3(0.0, 1.5, 0.0), "fov": 70.0, "orbit": true})
		# the waterfront: from 12 m outside the nearest wall, 9 m up, looking back at the flag (a quay, a jetty, a cliff)
		var edges := [[def.play_south - p.z, Vector3(0.0, 0.0, 1.0)], [p.z - def.play_north, Vector3(0.0, 0.0, -1.0)], [def.play_half_x - absf(p.x), Vector3(signf(p.x) if p.x != 0.0 else 1.0, 0.0, 0.0)]]
		edges.sort_custom(func(a: Array, c: Array) -> bool: return a[0] < c[0])
		var out_dir: Vector3 = edges[0][1]
		var shore_from: Vector3 = p + out_dir * (float(edges[0][0]) + 12.0)
		shore_from.y = maxf(def.sea_level, def.height(shore_from.x, shore_from.z)) + 9.0
		shots.append({"name": "flag_%s_shore" % flag.short_name.to_lower(), "from": shore_from, "at": p + Vector3(0.0, 1.5, 0.0), "fov": 65.0})
	return shots

## In a town the spot 12 m from a flag may be inside a house: walk round the flag in 30 degree steps (the same
## distance and height) to the first spot with a free line to it
func _clear_spot(from: Vector3, at: Vector3) -> Vector3:
	var space := root.get_world_3d().direct_space_state
	var arm := from - at
	for step: int in [0, 1, -1, 2, -2, 3, -3, 4, -4, 5, -5, 6]:
		var spot := at + arm.rotated(Vector3.UP, deg_to_rad(30.0 * step))
		if not space.intersect_ray(PhysicsRayQueryParameters3D.create(at, spot + (spot - at).normalized() * 0.6, 1)).is_empty():
			continue
		var under := space.intersect_ray(PhysicsRayQueryParameters3D.create(spot, spot + Vector3.DOWN * 6.0, 1))
		if under.is_empty() or under["collider"] is Terrain: # not over a roof or a crate: it would fill the foreground
			return spot
	return from

func _measure_and_save(def: MapDef, shot: String, out: String, save: bool = true) -> void:
	var vp := root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	for i in 20:
		await process_frame
	var n := 90
	var cpu := 0.0
	var gpu := 0.0
	var draws := 0.0
	var prims := 0
	var t0 := Time.get_ticks_usec()
	for i in n:
		await process_frame
		cpu += RenderingServer.viewport_get_measured_render_time_cpu(vp) + RenderingServer.get_frame_setup_time_cpu()
		gpu += RenderingServer.viewport_get_measured_render_time_gpu(vp)
		draws += RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
		prims = maxi(prims, RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME))
	var frame_ms := (Time.get_ticks_usec() - t0) / 1000.0 / n
	var ok := prims <= PRIMITIVE_BUDGET and gpu / n <= GPU_MS_BUDGET
	print("RENDER map=%s shot=%s draw_calls=%d primitives=%d gpu_ms=%.2f cpu_ms=%.2f frame_ms=%.2f budget=%s" % [def.id, shot, roundi(draws / n), prims, gpu / n, cpu / n, frame_ms, "OK" if ok else "OVER"])
	if not save:
		return
	await RenderingServer.frame_post_draw
	var path := "%s/%s_%s.png" % [out, def.id, shot]
	root.get_texture().get_image().save_png(path)
	print("SHOT ", path)
