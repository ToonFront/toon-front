class_name WebPerfProbe
extends Node
# Where a slow device's frame goes (feature mobile, 2026-11-25; GAME_DESIGN 14.1, the weak-laptop gate). Off unless the
# page's address has perf=1 (DeviceClass adds it to the match): tools/web/frame_time.mjs --query perf=1 measures with it.
# After a warm-up it runs phases of PHASE_S seconds. Each phase turns ONE part off, measures, and turns it on again:
#   base      nothing off
#   no_hud    the HUD layer: hidden and not processed
#   no_bots   every BotBrain's physics process (the bots stand still: their nav, aim and decisions stop)
#   no_anim   every AnimationMixer (the characters' and the props' animation)
#   no_3d     the 3D draw (the viewport's disable_3d: the scene still simulates)
#   base2     nothing off again (drift check)
# Per phase it prints one console line "[perf] phase=<name> ...": the frame interval (mean and p95, ms), the engine's
# process, physics and navigation monitors (ms, mean), and the physics steps a frame. A part's cost is base minus the
# phase without it. Removing a part removes what it causes too (still bots move less, so physics costs less): read
# each difference as "this part and what it drives".

const PHASE_S := 12.0
const SETTLE_S := 2.0
const PHASES: Array[String] = ["base", "no_hud", "no_bots", "no_anim", "no_3d", "base2"]

var warm_s := 25.0
var _t := 0.0
var _phase := -1
var _phase_t := 0.0
var _last_us := 0
var _last_phys := 0
var _rows: Array = []
var _undo: Array = [] # [object, property, value]
## perf=mem: no phases; every MEM_EVERY_S the engine's object counts, and the node kinds that grew since the first
## sample (a leak hunt: the wasm heap grew 120.6 -> 173.7 MB from 60 s to 180 s of a phone match)
var mem_only := false
## perf=steps (feature mobile step 4, the physics step cap): no phases; every STEPS_EVERY_S the sim speed (physics steps
## a second, of 60), the frames a second and the cap, one console line "[steps] ..."
var steps_only := false
const STEPS_EVERY_S := 5.0
var _steps_t := 0.0
var _steps_from := [0, 0, 0] # [usec, physics frames, process frames]
const MEM_EVERY_S := 15.0
var _mem_t := 0.0
var _kinds0: Dictionary = {}
## perf=look (feature mobile step 3 tiles): the same frame on every build and device. LOOK_WAIT_S after the match's camera
## exists the tree pauses and the HUD hides; look=spawn keeps the player's own view, look=close puts a camera 2.5 m
## from the nearest crate-sized mesh (0.5-4 m) at its middle height. Prints "[look] ready ..." once frozen.
var look := ""
const LOOK_WAIT_S := 6.0
var _look_t := -1.0
## look_match=N: freeze in the Nth match of the session (a soak build plays match -> door -> match: main's GL id check,
## a tile after the second match must equal a first match's tile of the same map)
var look_match := 1
var _matches := 0
var _gm_id := 0

## Adds the probe under the tree root when the page asked for it (web only; one line in DeviceClass.apply_detected)
static func attach_if_asked(viewport: Viewport) -> void:
	if not OS.has_feature("web"):
		return
	var q := str(JavaScriptBridge.eval("location.search", true))
	if not q.contains("perf=1") and not q.contains("perf=mem") and not q.contains("perf=look") and not q.contains("perf=steps"):
		return
	var probe := WebPerfProbe.new()
	probe.mem_only = q.contains("perf=mem")
	probe.steps_only = q.contains("perf=steps")
	if q.contains("perf=look"):
		probe.look = "close" if q.contains("look=close") else "spawn"
		probe.process_mode = Node.PROCESS_MODE_ALWAYS
		# look_before=1: the phone as the release drew it (pixel ratio 1, full textures), for before/after tiles
		if q.contains("look_before=1"):
			var dc: Variant = load("res://scripts/device_class.gd") # untyped: DeviceClass loads this script (no cycle)
			dc.phone_packs_override = 0
			JavaScriptBridge.eval(dc.PIXEL_RATIO_CAP_JS % "1", true)
	var lm := RegEx.create_from_string("look_match=(\\d+)").search(q)
	if lm:
		probe.look_match = int(lm.get_string(1))
	var m := RegEx.create_from_string("perf_warm=(\\d+)").search(q)
	if m:
		probe.warm_s = float(m.get_string(1))
	viewport.add_child.call_deferred(probe)

func _process(delta: float) -> void:
	if look != "":
		_look_step(delta)
		return
	if steps_only:
		_steps_step(delta)
		return
	var now := Time.get_ticks_usec()
	var phys := Engine.get_physics_frames()
	if _last_us > 0 and _phase >= 0 and _phase_t >= SETTLE_S:
		_rows.append([(now - _last_us) / 1000.0, Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
			Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
			Performance.get_monitor(Performance.TIME_NAVIGATION_PROCESS) * 1000.0, phys - _last_phys])
	_last_us = now
	_last_phys = phys
	_t += delta
	_phase_t += delta
	if mem_only:
		_mem_t += delta
		if _mem_t >= MEM_EVERY_S:
			_mem_t = 0.0
			_mem_report()
		return
	if _phase < 0:
		if _t >= warm_s:
			_start(0)
		return
	if _phase_t >= PHASE_S:
		_report()
		_restore()
		if _phase + 1 < PHASES.size():
			_start(_phase + 1)
		else:
			print_rich("[perf] done")
			queue_free()

func _start(i: int) -> void:
	_phase = i
	_phase_t = 0.0
	_rows.clear()
	var root := get_tree().current_scene
	match PHASES[i]:
		"no_hud":
			var hud := root.get_node_or_null("HUD") if root else null
			if hud:
				_off(hud, "process_mode", Node.PROCESS_MODE_DISABLED)
				_off(hud, "visible", false)
		"no_bots":
			for n in _all(root):
				if n.get_script() and (n.get_script() as Script).resource_path == "res://scripts/bot_brain.gd": # untyped: no BotBrain dependency from DeviceClass
					_off(n, "process_mode", Node.PROCESS_MODE_DISABLED)
		"no_anim":
			for n in _all(root):
				if n is AnimationMixer and n.active:
					_off(n, "active", false)
		"no_3d":
			_off(get_viewport(), "disable_3d", true)

func _off(o: Object, prop: String, v: Variant) -> void:
	_undo.append([o, prop, o.get(prop)])
	o.set(prop, v)

func _restore() -> void:
	for u in _undo:
		if is_instance_valid(u[0]):
			u[0].set(u[1], u[2])
	_undo.clear()

func _all(n: Node) -> Array[Node]:
	var out: Array[Node] = []
	if n:
		out.append(n)
		for c in n.get_children():
			out.append_array(_all(c))
	return out

func _report() -> void:
	var n := _rows.size()
	if n == 0:
		print_rich("[perf] phase=%s frames=0" % PHASES[_phase])
		return
	var iv: Array = _rows.map(func(r: Array) -> float: return r[0])
	iv.sort()
	var mean := func(k: int) -> float: return _rows.reduce(func(a: float, r: Array) -> float: return a + float(r[k]), 0.0) / n
	print_rich("[perf] phase=%s frames=%d interval_mean=%.1f interval_p95=%.1f process=%.1f physics_step=%.1f nav=%.1f steps=%.2f" % [
		PHASES[_phase], n, mean.call(0), iv[mini(n - 1, int(0.95 * n))], mean.call(1), mean.call(2), mean.call(3), mean.call(4)])

func _mem_report() -> void:
	var kinds := {}
	for n in _all(get_tree().root):
		var k: String = n.get_class()
		if n.get_script():
			k = (n.get_script() as Script).resource_path.get_file()
		kinds[k] = int(kinds.get(k, 0)) + 1
	if _kinds0.is_empty():
		_kinds0 = kinds
	var grew: Array = []
	for k in kinds:
		var d: int = int(kinds[k]) - int(_kinds0.get(k, 0))
		if d != 0:
			grew.append([d, k])
	grew.sort_custom(func(a: Array, b: Array) -> bool: return absi(a[0]) > absi(b[0]))
	print_rich("[perf] mem t=%d objects=%d nodes=%d orphans=%d resources=%d static_mb=%.1f grew=%s" % [int(_t),
		Performance.get_monitor(Performance.OBJECT_COUNT), Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
		Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT), Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT),
		Performance.get_monitor(Performance.MEMORY_STATIC) / 1e6, str(grew.slice(0, 8))])

func _steps_step(delta: float) -> void:
	_steps_t += delta
	if _steps_t < STEPS_EVERY_S:
		return
	_steps_t = 0.0
	var now := [Time.get_ticks_usec(), Engine.get_physics_frames(), Engine.get_process_frames()]
	if _steps_from[0] > 0:
		var s: float = (now[0] - _steps_from[0]) / 1e6
		print_rich("[steps] sim=%.1f fps=%.1f cap=%d match=%s" % [(now[1] - _steps_from[1]) / s, (now[2] - _steps_from[2]) / s,
			Engine.max_physics_steps_per_frame, get_tree().current_scene != null and get_tree().current_scene.has_node("GameManager")])
	_steps_from = now

func _look_step(delta: float) -> void:
	var scene := get_tree().current_scene
	var gm := scene.get_node_or_null("GameManager") if scene else null
	if gm and gm.get_instance_id() != _gm_id:
		_gm_id = gm.get_instance_id()
		_matches += 1
	if look_match > 1 and _matches < look_match:
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null or _look_t == -2.0:
		return
	_look_t = maxf(_look_t, 0.0) + delta
	if _look_t < LOOK_WAIT_S:
		return
	_look_t = -2.0
	get_tree().paused = true
	var root := get_tree().current_scene
	var hud := root.get_node_or_null("HUD") if root else null
	if hud:
		hud.visible = false
	var at := cam.global_transform
	var what := "player view"
	if look == "close":
		var best: MeshInstance3D = null
		var best_d := INF
		for n in _all(root):
			if n is MeshInstance3D and n.is_visible_in_tree():
				var box: AABB = n.global_transform * n.get_aabb()
				var big := box.size[box.get_longest_axis_index()]
				var d := box.get_center().distance_to(at.origin)
				if big >= 0.5 and big <= 4.0 and box.size.y >= 0.4 and d < best_d and d > 1.0:
					best = n
					best_d = d
		if best:
			var c: Vector3 = (best.global_transform * best.get_aabb()).get_center()
			var away := at.origin - c
			away.y = 0.0
			away = away.normalized() if away.length() > 0.01 else Vector3.BACK
			var close_cam := Camera3D.new()
			close_cam.fov = cam.fov
			root.add_child(close_cam)
			close_cam.global_position = c + away * 2.5 + Vector3.UP * 0.3
			close_cam.look_at(c, Vector3.UP)
			close_cam.current = true
			what = "%s at 2.5 m (%s)" % [best.name, str(best.get_aabb().size.snapped(Vector3.ONE * 0.01))]
	print_rich("[look] ready view=%s match=%d %s" % [look, _matches, what])
