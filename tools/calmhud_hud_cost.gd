extends "res://tests/lib/test_case.gd"
# Where the HUD's frame time goes, native, with a real renderer (lane calmhud, goal 7 diagnosis). The web probe
# (scripts/web_perf_probe.gd, phase no_hud) gives the whole HUD's cost on the 4x proxy; this splits it by the HUD's
# children. Each phase hides and stops ONE HUD child for PHASE_S seconds; its cost is the base minus that phase.
# A live bot match (no freeze), the same seed each run. Needs a real renderer, so run it in a headless mutter:
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1366x768 --wayland-display calmhud-cost -- \
#     sh -c 'env -u WAYLAND_DISPLAY timeout 900 godot --display-driver x11 --fullscreen --path . \
#       --script tools/calmhud_hud_cost.gd -- loops=2'
#
# Prints "COST <child> interval=<ms> process=<ms>" per phase and "COST hud_all ..." for the whole HUD off.

const PHASE_S := 6.0
const SETTLE_S := 1.0

func run() -> void:
	timeout_sec = 900.0
	# the frame must not wait for vsync or a fixed rate, or every phase reads 16.6 ms (agent 3's first run did)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	await boot(7)
	await sim_seconds(6.0)
	print("COSTSETUP vsync=%d max_fps=%d" % [DisplayServer.window_get_vsync_mode(), Engine.max_fps])
	var hud := main_node.get_node("HUD")
	var names: Array = ["base", "hud_all"]
	for c in hud.get_children():
		if c is CanvasItem:
			names.append(str(c.name))
	names.append("base2")
	var res: Dictionary = {}
	for loop in int(arg("loops", 1)):
		for n: String in names:
			var undo: Array = []
			if n == "hud_all":
				undo.append([hud, "visible", hud.visible]); undo.append([hud, "process_mode", hud.process_mode])
				hud.visible = false
				hud.process_mode = Node.PROCESS_MODE_DISABLED
			elif n.begins_with("base"):
				pass
			else:
				var c := hud.get_node(n) as CanvasItem
				undo.append([c, "visible", c.visible]); undo.append([c, "process_mode", c.process_mode])
				c.visible = false
				c.process_mode = Node.PROCESS_MODE_DISABLED
			var m := await _measure()
			for u: Array in undo:
				(u[0] as Object).set(u[1], u[2])
			var acc: Array = res.get(n, [])
			acc.append(m)
			res[n] = acc
	for n: String in names:
		var iv: Array = res[n].map(func(m: Array) -> float: return m[0])
		var pr: Array = res[n].map(func(m: Array) -> float: return m[1])
		print("COST %s interval=%.2f process=%.2f" % [n, mean(iv), mean(pr)])
	check("hud cost phases measured", true)
	await unboot()

## [mean frame interval ms, mean process ms] over PHASE_S after SETTLE_S
func _measure() -> Array:
	var t0 := Time.get_ticks_usec()
	while Time.get_ticks_usec() - t0 < SETTLE_S * 1e6:
		await frames(1)
	var n := 0
	var proc := 0.0
	var start := Time.get_ticks_usec()
	while Time.get_ticks_usec() - start < PHASE_S * 1e6:
		await frames(1)
		proc += Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
		n += 1
	return [(Time.get_ticks_usec() - start) / 1000.0 / maxf(1.0, n), proc / maxf(1.0, n)]
