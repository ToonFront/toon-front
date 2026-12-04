extends "res://tests/lib/test_case.gd"
# Lane tools T-10 (main's ruling): the determinism suite's run 2 and run 3 (one seed) part after 30 s. This probe plays
# the same three matches and keeps EVERY physics frame (not one in 300), then names the first frame, unit and field that
# differ between run 2 and run 3, with the role tools standing at that frame. Usage:
#   godot --headless --fixed-fps 60 --path . --script tests/measure/det_probe.gd -- [seconds=40]

const GROUPS := [&"role_sandbags", &"role_stew_pots", &"kit_keg_mines", &"role_field_kitchens"]

func frame_state() -> Dictionary:
	var units := {}
	for u: BaseCharacter in characters():
		var st: Variant = Roles.state(u)
		units[u.name] = {
			"pos": u.global_position, "vel": u.velocity, "hp": u.health_component.current_hp,
			"ammo": u.current_weapon.current_ammo, "role": str((st.get(&"role") as RoleDef).id) if st != null and st.get(&"role") != null else "", "uses": int(st.get(&"tool_uses")) if st != null else 0,
			"yaw": u.global_rotation.y,
		}
	var tools := {}
	for g: StringName in GROUPS:
		var at: Array = []
		for n: Node in get_nodes_in_group(g):
			at.append((n as Node3D).global_position if n is Node3D else Vector3.ZERO)
		tools[g] = at
	return {"units": units, "tools": tools, "tickets": [gm.blue_tickets, gm.red_tickets]}

func run() -> void:
	timeout_sec = 900.0
	var secs := int(arg("seconds", "40"))
	var runs: Array = []
	for pass_no in 3:
		await boot(4242)
		await replace_player_with_bot()
		var trace: Array = []
		for i in secs * 60:
			await physics_frame
			trace.append(frame_state())
		runs.append(trace)
		await unboot()
	var a: Array = runs[1]
	var b: Array = runs[2]
	for k in mini(a.size(), b.size()):
		var diffs: Array = []
		for name: String in a[k].units:
			var ua: Dictionary = a[k].units[name]
			var ub: Dictionary = b[k].units.get(name, {})
			if ub.is_empty():
				diffs.append("%s missing in run 3" % name)
				continue
			for f: String in ua:
				var same: bool = (ua[f] as Vector3).distance_to(ub[f]) < 0.0001 if ua[f] is Vector3 else ua[f] == ub[f]
				if not same:
					diffs.append("%s (%s) %s: %s vs %s" % [name, ua.role, f, ua[f], ub[f]])
		if a[k].tickets != b[k].tickets:
			diffs.append("tickets %s vs %s" % [a[k].tickets, b[k].tickets])
		for g: StringName in GROUPS:
			if str(a[k].tools[g]) != str(b[k].tools[g]):
				diffs.append("group %s: %s vs %s" % [g, a[k].tools[g], b[k].tools[g]])
		if not diffs.is_empty():
			print("PROBE first difference at frame %d (%.3f s): %d fields" % [k, (k + 1) / 60.0, diffs.size()])
			for d: String in diffs.slice(0, 12):
				print("PROBE   " + d)
			print("PROBE tools at that frame (run 2): %s" % [a[k].tools])
			print("PROBE tools 60 frames earlier (run 2): %s / (run 3): %s" % [a[maxi(0, k - 60)].tools, b[maxi(0, k - 60)].tools])
			check("probe: run 2 and run 3 agree every frame", false, "first difference at %.3f s" % [(k + 1) / 60.0])
			return
	check("probe: run 2 and run 3 agree every frame", true, "%d frames" % a.size())
