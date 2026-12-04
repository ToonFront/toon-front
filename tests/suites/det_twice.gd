extends "res://tests/lib/test_case.gd"
# Lane tools T-11 (2026-12-03): the same seed twice in one process must give equal MATCH lines.
# gags_tools' control (gags on against gags on again, seed 11) differed after 40 s on the branch head and not on the
# base. This suite plays gags_tools' own sequence in one process (Cove, the player swapped for a bot; seeds 7, 11, 23
# with the world gags on then off, then seed 11 on twice: the control) and compares the control's two runs: every
# unit's position and health and both tickets every 5 s. It prints a MATCH line per run (a hash of the values rounded
# to 1 mm / 0.01 HP) and the first field that differs at full precision, exact and at gags_tools' 1 mm tolerance.
# The check is gags_tools' own bar (1 mm, 0.001 HP); the exact verdict is printed beside it.

const WORLD_PATH := "res://scripts/gags/world_gags.gd"
const SEEDS: Array[int] = [7, 11, 23]
const CONTROL_SEED: int = 11
const SECS: float = 60.0

func run() -> void:
	MapRegistry.select(&"cove")
	var world: Script = load(WORLD_PATH) if ResourceLoader.exists(WORLD_PATH) else null
	for s in SEEDS:
		for on: bool in [true, false]:
			var r: Dictionary = await _run(world, s, on)
			print("MATCH seed %d gags %s %s" % [s, "on" if on else "off", r["line"]])
	var a: Dictionary = await _run(world, CONTROL_SEED, true)
	print("MATCH control A seed %d %s" % [CONTROL_SEED, a["line"]])
	var b: Dictionary = await _run(world, CONTROL_SEED, true)
	print("MATCH control B seed %d %s" % [CONTROL_SEED, b["line"]])
	var exact := _first_diff(a, b, 0.0)
	var tol := _first_diff(a, b, 0.001)
	print("INFO  control exact: %s" % ("identical" if exact == "" else exact))
	check("control: seed %d with the gags on, played twice after gags_tools' 6 runs, is the same %d s (1 mm, 0.001 HP, tickets every 5 s)" % [CONTROL_SEED, int(SECS)],
		tol == "", "identical" if tol == "" else tol)

func _run(world: Script, seed_n: int, on: bool) -> Dictionary:
	if world:
		world.set("enabled", on)
	await boot(seed_n)
	await replace_player_with_bot()
	await stage()
	var names: Array = []
	for c: BaseCharacter in characters():
		names.append(str(c.character_name))
	var samples: Array = []
	var rounded: Array = []
	for k in int(SECS / 5.0):
		await sim_seconds(5.0)
		var row: Array = []
		for c: BaseCharacter in characters():
			row.append([c.global_position, c.health_component.current_hp])
			rounded.append([(c.global_position * 1000.0).round(), roundf(c.health_component.current_hp * 100.0)])
		row.append([gm.blue_tickets, gm.red_tickets])
		rounded.append([gm.blue_tickets, gm.red_tickets])
		samples.append(row)
	await unboot()
	if world:
		world.set("enabled", true)
	return {"samples": samples, "names": names, "line": var_to_str(rounded).sha256_text().substr(0, 16)}

## A subclass stages something after the boot (det_stuck: bots pressed into a wall)
func stage() -> void:
	pass

## The first differing field, at full precision; "" when every field is within `tol` (0 = exact)
func _first_diff(a: Dictionary, b: Dictionary, tol: float) -> String:
	if a["names"] != b["names"]:
		return "unit order differs: %s vs %s" % [str(a["names"]), str(b["names"])]
	for k in a["samples"].size():
		var ra: Array = a["samples"][k]
		var rb: Array = b["samples"][k]
		if ra.size() != rb.size():
			return "after %d s: %d vs %d rows" % [(k + 1) * 5, ra.size(), rb.size()]
		for j in ra.size() - 1:
			var who: String = a["names"][j] if j < a["names"].size() else "?"
			var pa: Vector3 = ra[j][0]
			var pb: Vector3 = rb[j][0]
			var d := pa.distance_to(pb)
			if d > tol or (tol == 0.0 and pa != pb):
				return "after %d s: unit %d %s position (%.9f, %.9f, %.9f) vs (%.9f, %.9f, %.9f), %.9f m apart" % [(k + 1) * 5, j, who,
					pa.x, pa.y, pa.z, pb.x, pb.y, pb.z, d]
			var ha: float = ra[j][1]
			var hb: float = rb[j][1]
			if absf(ha - hb) > tol or (tol == 0.0 and ha != hb):
				return "after %d s: unit %d %s hp %.9f vs %.9f" % [(k + 1) * 5, j, who, ha, hb]
		if ra.back() != rb.back():
			return "after %d s: tickets %s vs %s" % [(k + 1) * 5, str(ra.back()), str(rb.back())]
	return ""
