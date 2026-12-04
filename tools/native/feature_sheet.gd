extends "res://tests/lib/test_case.gd"
# Lane native, goal 5 (measure, do not adopt): what each Forward+ feature costs on one map and what it looks like.
# For every light preset (noon, dusk) and every fixed view it draws the base frame, then each feature ON by itself:
#   ssao, ssil, glow, fog (volumetric), sdfgi, voxelgi (baked at run time over the middle of the map)
# and prints, per row, the median GPU ms and frame work ms over `n` frames at the window's size, and the delta to base.
# Frames go to <out>/<light>_<view>_<feature>.png. Nothing in the game is changed; the Environment is a copy.
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1920x1080 --wayland-display nfs -- \
#     sh -c 'env -u WAYLAND_DISPLAY TF_NO_PUBLIC_SERVER=1 timeout 900 godot --display-driver x11 \
#       --rendering-method forward_plus --fullscreen --path . --script tools/native/feature_sheet.gd -- \
#       out=/abs map=cove lights=noon,dusk views=spawn,mid features=ssao,ssil,glow,fog,sdfgi,voxelgi n=90'
# Output lines: "NFS {json}" a row, a table, RESULT. Exit code = failed checks.

const ALL_FEATURES := "ssao,ssil,glow,fog,sdfgi,voxelgi"
var out := ""
var env_node: WorldEnvironment
var sun: DirectionalLight3D
var base_env: Environment
var cam: Camera3D
var rows: Array = []
var _vp: RID

func run() -> void:
	timeout_sec = float(arg("timeout", 1500.0))
	out = str(arg("out", ""))
	DirAccess.make_dir_recursive_absolute(out)
	var map_id := str(arg("map", "cove"))
	var lights := str(arg("lights", "noon,dusk")).split(",", false)
	var views := str(arg("views", "spawn,mid")).split(",", false)
	var feats := str(arg("features", ALL_FEATURES)).split(",", false)
	var n := int(arg("n", 90))
	_vp = root.get_viewport_rid()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	RenderingServer.viewport_set_measure_render_time(_vp, true)
	MapRegistry.select(StringName(map_id))
	await boot(7)
	await freeze_ai()
	for layer in main_node.find_children("*", "CanvasLayer", true, false):
		(layer as CanvasLayer).visible = false
	env_node = main_node.find_children("*", "WorldEnvironment", true, false)[0]
	sun = main_node.find_children("*", "DirectionalLight3D", true, false)[0]
	cam = Camera3D.new()
	cam.fov = 70.0
	main_node.add_child(cam)
	var p := player()
	print("STAGE map %s adapter %s method %s window %s" % [map_id, RenderingServer.get_video_adapter_name(),
		ProjectSettings.get_setting("rendering/renderer/rendering_method"), str(DisplayServer.window_get_size())])
	for light in lights:
		var preset: MapLight = load("res://data/maps/light/%s.tres" % light)
		preset.apply(sun, env_node, null, null)
		base_env = env_node.environment.duplicate()
		print("ENV %s %s" % [light, JSON.stringify(_env_state(base_env))])
		for v in views:
			_place(p, v)
			var base_ms := 0.0
			var base_work := 0.0
			for f in ["base"] + Array(feats):
				var extra: Node = _apply(f, p)
				await frames(2)
				for i in 40:
					await process_frame # SDFGI and the volumetric fog settle over frames
				var r := await _sample(n)
				if DisplayServer.get_name() != "headless": # the dummy renderer never emits frame_post_draw
					await RenderingServer.frame_post_draw
					root.get_texture().get_image().save_png(out.path_join("%s_%s_%s.png" % [light, v, f]))
				if f == "base":
					base_ms = r.gpu
					base_work = r.work
				var row := {"map": map_id, "light": light, "view": v, "feature": f, "gpu_ms": snappedf(r.gpu, 0.01), "gpu_ms_p95": snappedf(r.gpu95, 0.01),
					"work_ms": snappedf(r.work, 0.01), "d_gpu_ms": snappedf(r.gpu - base_ms, 0.01), "d_work_ms": snappedf(r.work - base_work, 0.01),
					"frames": "%s_%s_%s.png" % [light, v, f], "window": str(DisplayServer.window_get_size())}
				rows.append(row)
				print("NFS ", JSON.stringify(row))
				if extra:
					extra.queue_free()
				env_node.environment = base_env.duplicate()
	print("\n%-8s %-6s %-9s %8s %8s %8s %8s" % ["light", "view", "feature", "gpu ms", "d gpu", "work ms", "d work"])
	for r in rows:
		print("%-8s %-6s %-9s %8.2f %+8.2f %8.2f %+8.2f" % [r.light, r.view, r.feature, r.gpu_ms, r.d_gpu_ms, r.work_ms, r.d_work_ms])
	var jf := str(arg("json", ""))
	if jf != "":
		FileAccess.open(jf, FileAccess.WRITE).store_string(JSON.stringify(rows, "  "))
	var win := DisplayServer.window_get_size()
	var adapter := RenderingServer.get_video_adapter_name()
	var gpu_max := 0.0
	for r in rows:
		gpu_max = maxf(gpu_max, r.gpu_ms)
	print("INFO  renderer %s  adapter '%s'  display %s  window %s" % [ProjectSettings.get_setting("rendering/renderer/rendering_method"), adapter, DisplayServer.get_name(), str(win)])
	if str(arg("dry", "0")) == "1":
		print("WARN  dry run: window %s, gpu_ms max %.2f: NOT a GPU measure" % [str(win), gpu_max])
	else: # a run that did not draw is no measure
		check("real GPU run (window drawn, gpu_ms > 0, adapter named)", win.x > 0 and win.y > 0 and gpu_max > 0.0 and adapter != "", "window %s gpu_ms max %.2f adapter '%s' (dry=1 for a plumbing run)" % [str(win), gpu_max, adapter])
	check("feature rows", rows.size() == lights.size() * views.size() * (feats.size() + 1), "%d rows" % rows.size())

func _env_state(e: Environment) -> Dictionary:
	return {"ssao": e.ssao_enabled, "ssil": e.ssil_enabled, "glow": e.glow_enabled, "fog": e.volumetric_fog_enabled,
		"sdfgi": e.sdfgi_enabled, "tonemap": e.tonemap_mode, "bg": e.background_mode}

func _place(p: Player, view: String) -> void:
	if view == "spawn":
		cam.global_transform = p.camera.global_transform # the player's own camera, frozen
	else:
		var mid := Vector3.ZERO
		var fl := flags()
		for f in fl:
			mid += (f as Node3D).global_position
		if fl.size() > 0:
			mid /= float(fl.size())
		var far := Vector3.ZERO
		for c in team_units(BaseCharacter.Team.RED):
			far = (c as Node3D).global_position
			break
		cam.global_position = mid + Vector3.UP * 1.7
		cam.look_at(Vector3(far.x, mid.y + 1.7, far.z), Vector3.UP)
	cam.make_current()

## One feature ON over the base environment. Returns a node to free afterwards (the VoxelGI), or null.
func _apply(f: String, p: Player) -> Node:
	var e: Environment = base_env.duplicate()
	var extra: Node = null
	match f:
		"ssao":
			e.ssao_enabled = true
		"ssil":
			e.ssil_enabled = true
		"glow":
			e.glow_enabled = true
			e.glow_intensity = 0.8
			e.glow_bloom = 0.05
		"fog":
			e.volumetric_fog_enabled = true
			e.volumetric_fog_density = 0.02
			e.volumetric_fog_length = 80.0
		"sdfgi":
			e.sdfgi_enabled = true
			e.sdfgi_cascades = 4
		"voxelgi":
			var v := VoxelGI.new()
			v.size = Vector3(90, 24, 90)
			main_node.add_child(v)
			v.global_position = Vector3(0, 8, 0)
			if v.has_method("bake"):
				v.bake(main_node, false)
			print("VOXELGI baked=%s size=%s" % [str(v.data != null), str(v.size)])
			extra = v
	env_node.environment = e
	return extra

func _sample(n: int) -> Dictionary:
	var gpu: Array = []
	var work: Array = []
	var last := Time.get_ticks_usec()
	for i in n:
		await process_frame
		var now := Time.get_ticks_usec()
		work.append((now - last) / 1000.0)
		last = now
		gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(_vp))
	gpu.sort()
	work.sort()
	return {"gpu": percentile(gpu, 0.5), "gpu95": percentile(gpu, 0.95), "work": percentile(work, 0.5)}
