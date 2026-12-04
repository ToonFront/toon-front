extends "res://tests/lib/test_case.gd"
# Frame time of the native desktop build (lane native, 2026-12-03): the counterpart of tools/web/frame_time.mjs.
# Windowed Forward+ on the machine's own GPU; vsync OFF and the frame cap OFF, so the frame interval IS the work per
# frame (a frame that fits 60 fps is one under 16.7 ms). For every map it measures fixed views (the match is frozen:
# bots stand where they spawned, so a view differs from the next by the camera and nothing else) and one match course
# (the player replaced by a bot, a live match, the player's own camera).
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1920x1080 --wayland-display nft -- \
#     sh -c 'env -u WAYLAND_DISPLAY TF_NO_PUBLIC_SERVER=1 timeout 900 godot --display-driver x11 \
#       --rendering-method forward_plus --fullscreen --path . --script tools/native/native_frame_time.gd -- \
#       maps=cove,arena views=spawn,mid,over seconds=6 course=20 out=/abs/nft.json [scale=1.0] [plant=cpu|gpu]'
#
#   maps     comma list of map ids (arena cove fog_harbour lighthouse), default all four
#   views    spawn = the player's own camera at its spawn; mid = head height at the middle of the flags, looking at the
#            far base; over = 14 m above the player's spawn, looking at the middle of the flags
#   seconds  measured seconds a view (after a 2 s warm-up); course = seconds of the live match (0 = none)
#   scale    Viewport.scaling_3d_scale for the run (render scale; default: what the game set)
#   res      WxH of the window (default: what the window is)
#   budget   ms: a view or the course whose p95 is over it prints FAIL (default 0 = report only)
#   trace    1 = a per-frame trace (row["trace"], see Probe) for the rows in only= (labels like lighthouse/spawn,fog_harbour/course; default all); a map with no wanted row is not booted
#   plant    spike_cpu / spike_stall = plant_ms of busy work / of sleep (outside the script phase) in every plant_every-th frame (default 10): the trace classifier's fail-first
#   plant    cpu = plant_ms (default 12) of busy work in every frame; gpu = 4x the pixels (scale capped at 2.0) plus 8x MSAA. A planted run must
#            move its number: that is this tool's fail-first.
# It prints one "NFT {json}" line a view, a table, the REPORT-ONLY bar lines (work p50 <= 9.8 ms, p95 <= 16.7 ms per row; they gate
# nothing), and "RESULT". proc_ms = TIME_PROCESS + TIME_PHYSICS_PROCESS, which Godot 4.3 updates ONCE A SECOND as the MAX of that second:
# a machine-to-machine hint only (the CPU part a headless run, paced at 144 fps with work_ms floored at 6.9 ms, still shows).
# The per-frame split is the trace (trace=1, see Probe), classified by tools/native/spike_class.py.
# Exit code = number of failed checks.
# Nothing here changes a game file. The GPU column reads 0 in a headless run (the dummy renderer draws nothing).

const ALL_MAPS := "arena,cove,fog_harbour,lighthouse"
const WARM_S := 2.0
# REPORT-ONLY native bars (main's ruling 2026-12-03 23:08): the laptop numbers, all rows. Printed as PASS/FAIL with the tag
# REPORT-ONLY; they gate nothing (no check(), no exit code) until the CPU factor of a min-spec PC is checked. Never loosen.
const BAR_P50_MS := 9.8
const BAR_P95_MS := 16.7
var BUSY_MS := 12.0

var rows: Array = []
var _vp: RID
var _plant := ""
var _trace := false
var _st: TraceState
var _probes: Array = []
var _only: PackedStringArray = []   # row labels to measure (empty = all); a map with no wanted row is not booted
const SCLK_PATH := "/sys/class/drm/card1/device/pp_dpm_sclk"   # read-only GPU clock states (the one marked * is the current)

func _plant_gpu() -> void:
	# Godot caps scaling_3d_scale at 2.0 (4x the pixels): add 8x MSAA on top so the plant costs well over a 60 fps frame
	root.scaling_3d_scale = minf(2.0, root.scaling_3d_scale * 2.45)
	RenderingServer.viewport_set_msaa_3d(root.get_viewport_rid(), RenderingServer.VIEWPORT_MSAA_8X)

func run() -> void:
	timeout_sec = float(arg("timeout", 1500.0))
	_plant = str(arg("plant", ""))
	BUSY_MS = float(arg("plant_ms", BUSY_MS))
	var maps := str(arg("maps", ALL_MAPS)).split(",", false)
	var views := str(arg("views", "spawn,mid,over")).split(",", false)
	var secs := float(arg("seconds", 6.0))
	var course := float(arg("course", 20.0))
	var budget := float(arg("budget", 0.0))
	_trace = str(arg("trace", "0")) == "1"
	_only = str(arg("only", "")).split(",", false)
	_vp = root.get_viewport_rid()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	RenderingServer.viewport_set_measure_render_time(_vp, true)
	if _extra.has("res"):
		var wh := str(_extra["res"]).split("x")
		root.size = Vector2i(int(wh[0]), int(wh[1]))
	for m in maps:
		var want_views := false
		for v in views:
			want_views = want_views or _wanted("%s/%s" % [m, v])
		if want_views:
			await _measure_views(m, views, secs, budget)
		if course > 0.0 and _wanted("%s/course" % m):
			MapRegistry.select(StringName(m))
			await boot(7)
			if _extra.has("scale"):
				root.scaling_3d_scale = float(_extra["scale"])
			if _plant == "gpu":
				_plant_gpu()
			await replace_player_with_bot()
			rows.append(await _measure("%s/course" % m, m, "course", course, budget, true))
			await unboot()
	_finish()

func _wanted(label: String) -> bool:
	return _only.is_empty() or _only.has(label)

func _measure_views(m: String, views: PackedStringArray, secs: float, budget: float) -> void:
	MapRegistry.select(StringName(m))
	await boot(7)
	await _frame()
	if _extra.has("scale"):
		root.scaling_3d_scale = float(_extra["scale"])
	if _plant == "gpu":
		_plant_gpu()
	await freeze_ai()
	await frames(10)
	var p := player()
	for v in views:
		if not _wanted("%s/%s" % [m, v]):
			continue
		var cam := _view_camera(p, v)
		if cam:
			cam.make_current()
		rows.append(await _measure("%s/%s" % [m, v], m, v, secs, budget))
		if cam:
			cam.queue_free()
	await unboot()

func _finish() -> void:
	_table()
	_report_only_bars()
	_real_gpu_gate()
	var out := str(arg("out", ""))
	if out != "":
		var f := FileAccess.open(out, FileAccess.WRITE)
		f.store_string(JSON.stringify(rows, "  "))
	check("rows measured", rows.size() > 0, "%d rows" % rows.size())

## The REPORT-ONLY bars: one line a row and a summary. Not a check(): it never changes the exit code.
func _report_only_bars() -> void:
	var ok := 0
	for r in rows:
		var p50_ok: bool = r["work_ms_p50"] <= BAR_P50_MS
		var p95_ok: bool = r["work_ms_p95"] <= BAR_P95_MS
		r["report_only_pass"] = p50_ok and p95_ok
		ok += 1 if r["report_only_pass"] else 0
		print("REPORT-ONLY %s  %-22s p50 %.2f (bar %.1f) %s  p95 %.2f (bar %.1f) %s" % ["PASS" if r["report_only_pass"] else "FAIL", r["label"],
			r["work_ms_p50"], BAR_P50_MS, "ok" if p50_ok else "OVER", r["work_ms_p95"], BAR_P95_MS, "ok" if p95_ok else "OVER"])
	print("REPORT-ONLY bars (p50 <= %.1f ms, p95 <= %.1f ms): %d of %d rows PASS. Gates nothing: main's ruling 2026-12-03." % [BAR_P50_MS, BAR_P95_MS, ok, rows.size()])

## A run that did not draw is no measure: window (0, 0) or a GPU time of 0 FAILS (dry=1 only for a plumbing run, which
## prints WARN and never a PASS). Prints the renderer and the adapter it ran on.
func _real_gpu_gate() -> void:
	var win := DisplayServer.window_get_size()
	var adapter := RenderingServer.get_video_adapter_name()
	print("INFO  renderer %s  adapter '%s'  display %s  window %s" % [ProjectSettings.get_setting("rendering/renderer/rendering_method"), adapter, DisplayServer.get_name(), str(win)])
	var gpu_max := 0.0
	for r in rows:
		gpu_max = maxf(gpu_max, r["gpu_ms_p50"])
	var real := win.x > 0 and win.y > 0 and gpu_max > 0.0 and adapter != ""
	if str(arg("dry", "0")) == "1":
		print("WARN  dry run: window %s, gpu_ms max %.2f, adapter '%s': NOT a GPU measure" % [str(win), gpu_max, adapter])
		return
	check("real GPU run (window drawn, gpu_ms > 0, adapter named)", real, "window %s gpu_ms max %.2f adapter '%s' (add dry=1 for a plumbing run)" % [str(win), gpu_max, adapter])

func _frame() -> void:
	await process_frame

## A fixed camera for a view, or null (spawn = the game's own).
func _view_camera(p: Player, view: String) -> Camera3D:
	if view == "spawn":
		return null
	var fl := flags()
	var mid := Vector3.ZERO
	for f in fl:
		mid += (f as Node3D).global_position
	if fl.size() > 0:
		mid /= float(fl.size())
	var cam := Camera3D.new()
	cam.fov = 70.0
	main_node.add_child(cam)
	if view == "mid":
		var far := Vector3.ZERO
		for c in team_units(BaseCharacter.Team.RED):
			far = (c as Node3D).global_position
			break
		cam.global_position = mid + Vector3.UP * 1.7
		cam.look_at(Vector3(far.x, mid.y + 1.7, far.z), Vector3.UP)
	else: # over
		cam.global_position = p.global_position + Vector3.UP * 14.0
		cam.look_at(mid, Vector3.UP)
	return cam

func _busy() -> void:
	var t0 := Time.get_ticks_usec()
	while (Time.get_ticks_usec() - t0) < int(BUSY_MS * 1000.0):
		pass

## `secs` of real frames after a warm-up; one row of numbers.
func _measure(label: String, map_id: String, view: String, secs: float, budget: float, live: bool = false) -> Dictionary:
	var dt: Array = []   # frame interval, ms (vsync off: the work of the frame)
	var gpu: Array = []
	var cpur: Array = []
	var proc: Array = []   # script + physics time of the frame, ms (the CPU part that a headless run keeps)
	var calls: Array = []
	var prims: Array = []
	var last := Time.get_ticks_usec()
	var t_start := last
	var trace: Array = []   # per measured frame: [t s, dt, gpu, cpu_render, script, physics (0 when no step ran), other] ms, see Probe
	var traced := _trace
	var sclk_before := _sclk() if traced else ""
	if traced:
		_add_probes()
		await process_frame   # the probes are in the tree from the next frame
		_st.phys_us = -1
	var m1_prev := Time.get_ticks_usec()
	var spike_n := 0
	var warm_end := last + int(WARM_S * 1.0e6)
	var end := warm_end + int(secs * 1.0e6)
	while Time.get_ticks_usec() < end:
		await process_frame
		var now := Time.get_ticks_usec()   # taken BEFORE the plant, so a plant lands in the next interval and in the script phase of this frame
		if _plant == "cpu":
			_busy()
		elif _plant == "spike_cpu":
			spike_n += 1
			if spike_n % int(arg("plant_every", 10)) == 0:
				_busy()
		if live:
			gm.blue_tickets = maxi(gm.blue_tickets, 100)
			gm.red_tickets = maxi(gm.red_tickets, 100)
		if now >= warm_end:
			dt.append((now - last) / 1000.0)
			gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(_vp))
			proc.append((Performance.get_monitor(Performance.TIME_PROCESS) + Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)) * 1000.0)
			cpur.append(RenderingServer.viewport_get_measured_render_time_cpu(_vp))
			if traced:
				var script_ms := maxf(0.0, (_st.last_us - m1_prev) / 1000.0)
				var phys_ms := 0.0 if _st.phys_us < 0 else maxf(0.0, (now - _st.phys_us) / 1000.0)
				var dtm: float = (now - last) / 1000.0
				trace.append([snappedf((now - t_start) / 1.0e6 - WARM_S, 0.001), snappedf(dtm, 0.01), snappedf(gpu[-1], 0.01), snappedf(cpur[-1], 0.01),
					snappedf(script_ms, 0.01), snappedf(phys_ms, 0.01), snappedf(maxf(0.0, dtm - script_ms - phys_ms), 0.01)])
			calls.append(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
			prims.append(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
		if traced:
			_st.phys_us = -1
		m1_prev = now
		last = now
	var sclk_after := _sclk() if traced else ""
	if traced:
		_drop_probes()
	dt.sort()
	gpu.sort()
	cpur.sort()
	proc.sort()
	calls.sort()
	var win := DisplayServer.window_get_size()
	var scale := root.scaling_3d_scale
	var row := {
		"label": label, "map": map_id, "view": view, "frames": dt.size(),
		"work_ms_p50": snappedf(percentile(dt, 0.5), 0.01), "work_ms_p95": snappedf(percentile(dt, 0.95), 0.01),
		"work_ms_p99": snappedf(percentile(dt, 0.99), 0.01),
		"fps": snappedf(1000.0 / maxf(mean(dt), 0.001), 0.1),
		"gpu_ms_p50": snappedf(percentile(gpu, 0.5), 0.01), "gpu_ms_p95": snappedf(percentile(gpu, 0.95), 0.01),
		"cpu_render_ms_p50": snappedf(percentile(cpur, 0.5), 0.01),
		"proc_ms_p50": snappedf(percentile(proc, 0.5), 0.01), "proc_ms_p95": snappedf(percentile(proc, 0.95), 0.01),
		"draw_calls_p50": int(percentile(calls, 0.5)), "primitives_p50": int(percentile(prims, 0.5)),
		"window": "%dx%d" % [win.x, win.y], "render_scale": snappedf(scale, 0.001),
		"render_px": "%dx%d" % [roundi(win.x * scale), roundi(win.y * scale)],
		"method": str(ProjectSettings.get_setting("rendering/renderer/rendering_method")),
		"adapter": RenderingServer.get_video_adapter_name(), "plant": _plant,
	}
	if traced:
		if str(arg("plant_tracedrop", "0")) == "1" and trace.size() > 0:
			trace.pop_front()   # plant: the count check below must FAIL
		row["trace"] = trace   # NOT row["frames"]: that key is the frame COUNT
		row["trace_cols"] = ["t_s", "dt_ms", "gpu_ms", "cpu_render_ms", "script_ms", "physics_ms", "other_ms"]
		row["sclk_before"] = sclk_before
		row["sclk_after"] = sclk_after
		check("%s trace has one entry a frame" % label, trace.size() == int(row["frames"]), "%d trace entries, %d frames" % [trace.size(), int(row["frames"])])
	print("NFT ", JSON.stringify(row))
	if budget > 0.0:
		check("%s p95 under %.1f ms" % [label, budget], row["work_ms_p95"] <= budget,
			"work p50 %.2f p95 %.2f p99 %.2f ms, %.1f fps" % [row["work_ms_p50"], row["work_ms_p95"], row["work_ms_p99"], row["fps"]])
	return row

## Probes for the per-frame trace. Godot 4.3's TIME_PROCESS and TIME_PHYSICS_PROCESS monitors are the MAX of the last second
## (updated once a second: found 2026-12-04, they sat unchanged for about 144 frames), so they say nothing about one frame. The
## trace brackets the tree's own phases with three Nodes instead:
##   first (process_priority -1e6): in a step's _physics_process it stamps P = the start of the first physics step of this iteration
##   last  (process_priority +1e6): in _process it stamps L = the end of the script phase of this frame
##   stall (process_priority +1e6+1, plant=spike_stall only): sleeps AFTER L, i.e. outside the script phase, like a driver stall
## A frame's trace entry then splits dt (signal to signal) into: script = L - the frame's own signal (the PREVIOUS frame's process
## phase, as dt is), physics = this signal - P (steps and the node code of every step in this iteration; 0 when no step ran),
## other = dt - script - physics (flush, render submit, present, the GPU wait, the compositor, the OS).
class TraceState extends RefCounted:
	var last_us := 0
	var phys_us := -1
	var stall_every := 0
	var stall_ms := 0
	var n := 0

class Probe extends Node:
	var st: TraceState
	var kind := "first"
	func _process(_d: float) -> void:
		if kind == "last":
			st.last_us = Time.get_ticks_usec()
		elif kind == "stall" and st.stall_every > 0:
			st.n += 1
			if st.n % st.stall_every == 0:
				OS.delay_msec(st.stall_ms)
	func _physics_process(_d: float) -> void:
		if kind == "first" and st.phys_us < 0:
			st.phys_us = Time.get_ticks_usec()

func _add_probes() -> void:
	_st = TraceState.new()
	if _plant == "spike_stall":
		_st.stall_every = int(arg("plant_every", 10))
		_st.stall_ms = int(BUSY_MS)
	for k in ["first", "last", "stall"]:
		var pr := Probe.new()
		pr.st = _st
		pr.kind = k
		pr.process_priority = {"first": -1000000, "last": 1000000, "stall": 1000001}[k]
		pr.name = "NftProbe_" + k
		root.add_child(pr)
		_probes.append(pr)

func _drop_probes() -> void:
	for pr in _probes:
		pr.queue_free()
	_probes.clear()

## The current state line of the GPU core clock (the one marked *), read-only. "" when the file is not there.
func _sclk() -> String:
	var f := FileAccess.open(SCLK_PATH, FileAccess.READ)
	if f == null:
		return ""
	var cur := ""
	while not f.eof_reached():
		var l := f.get_line()
		if l.ends_with("*"):
			cur = l.strip_edges()
	return cur

func _table() -> void:
	print("\n%-22s %7s %7s %7s %6s %7s %7s %6s  %s" % ["view", "p50", "p95", "p99", "fps", "gpu50", "gpu95", "calls", "px (scale)"])
	for r in rows:
		print("%-22s %7.2f %7.2f %7.2f %6.1f %7.2f %7.2f %6d  %s (%.2f)" % [r["label"], r["work_ms_p50"], r["work_ms_p95"], r["work_ms_p99"],
			r["fps"], r["gpu_ms_p50"], r["gpu_ms_p95"], r["draw_calls_p50"], r["render_px"], r["render_scale"]])
