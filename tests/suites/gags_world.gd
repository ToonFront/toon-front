extends "res://tests/lib/net_case.gd"
# Lane gags (showpiece pillar 2 "The world joins in", rubric B6 level 3): the Cove has KINDS_BAR world gag kinds, and
# each of them acts in SHARE_BAR of the matches or more. A match is a whole bot match (the player's seat is a fifth
# blue bot, 5 v 5) on the Cove, one child process a match (this script, role=match), `jobs` at a time (LANES.md: 2).
# Seeds are fixed (SEED0 + i). A kind "acts" when the world gag node (group "world_gags", scripts/gags/world_gags.gd)
# logs it AND a viewer saw it (WorldGags.is_seen: within 40 m of the camera, or of a bot facing it; main's ruling 3);
# the hat gull (scripts/charm/hat_gull.gd) counts as a kind when it starts a flight.
#
#   (no argument)          the quick sample: N_QUICK matches        -- full=1   the gate sample: N_FULL matches
#   -- clear=0             the old counter: a gag behind a wall counts as seen (ruling 12a fail-first)
#   -- n=N jobs=J seed0=S  another sample (the bars stay)           -- role=match seed=N   one match: prints MATCH {json}
#
# Sample size (a correct build must fail under 5 % of the time; the kinds are tuned to act in 60 % of matches or more):
#   quick: N_QUICK = 20, a kind needs >= 6 (0.30). At a true 0.60, Bin(20, 0.6) < 6 is 0.16 %; over 10 kinds 1.6 %.
#   gate:  N_FULL = 40, a kind needs >= 12 (0.30). At a true 0.60, Bin(40, 0.6) < 12 is 0.004 %.
# Each match also prints where the units were (HEAT: 4 m cells, unit-seconds) and where shots ended (HITS), so a spot
# can be put where the fight goes. The check reads the node, not the sounds or the art: the look is on the LOOK sheet.

const KINDS_BAR := 10
const SHARE_BAR := 0.30
const N_QUICK := 20
const N_FULL := 40
const SEED0 := 9100
const CELL_M := 4.0

func run() -> void:
	if str(arg("role", "")) == "match":
		await _one_match()
		return
	timeout_sec = 14000.0 # the parent waits for every match (the watchdog's 240 s default stopped the first base run)
	net_setup("gags")
	var gate := str(arg("full", "0")) == "1"
	var n: int = arg("n", N_FULL if gate else N_QUICK)
	var rows := await _play(n)
	var acted := {} # kind -> matches a viewer saw it act in (main's ruling 3: only a seen act counts)
	var fired := {} # kind -> matches it acted in, seen or not (the trigger fired)
	var heat := {}
	var hits := {}
	for row: Dictionary in rows:
		for kind: String in (row["seen"] as Dictionary):
			if int(row["seen"][kind]) > 0:
				acted[kind] = int(acted.get(kind, 0)) + 1
		for kind: String in (row.get("fired", {}) as Dictionary):
			if int(row["fired"][kind]) > 0:
				fired[kind] = int(fired.get(kind, 0)) + 1
		for cell: String in (row["heat"] as Dictionary):
			heat[cell] = float(heat.get(cell, 0.0)) + float(row["heat"][cell])
		for cell: String in (row["hits"] as Dictionary):
			hits[cell] = float(hits.get(cell, 0.0)) + float(row["hits"][cell])
	_print_top("HEAT", heat, rows.size())
	_print_top("HITS", hits, rows.size())
	var need := ceili(SHARE_BAR * float(rows.size()) - 0.0001)
	var passing := PackedStringArray()
	var all := PackedStringArray()
	var kinds: Array = acted.keys()
	for row: Dictionary in rows:
		for kind: String in (row["kinds"] as Array):
			if not kinds.has(kind):
				kinds.append(kind)
	kinds.sort()
	for kind: String in kinds:
		var got := int(acted.get(kind, 0))
		all.append("%s %d seen/%d fired" % [kind, got, int(fired.get(kind, got))])
		metric("acted_%s" % kind, float(got) / maxf(1.0, float(rows.size())))
		if got >= need:
			passing.append(kind)
	metric("kinds_passing", passing.size())
	check("world gags: %d kinds act in >= %d %% of %d Cove bot matches (bar %d kinds, each >= %d matches): %s" % [passing.size(),
		roundi(SHARE_BAR * 100.0), rows.size(), KINDS_BAR, need, ", ".join(all)],
		rows.size() >= mini(n, N_QUICK) and passing.size() >= KINDS_BAR, "matches read %d of %d" % [rows.size(), n])

func _print_top(tag: String, cells: Dictionary, matches: int) -> void:
	var keys := cells.keys()
	keys.sort_custom(func(a: String, b: String) -> bool: return float(cells[a]) > float(cells[b]))
	var out := PackedStringArray()
	for k: String in keys.slice(0, 40):
		out.append("%s=%.0f" % [k, float(cells[k]) / maxf(1.0, float(matches))])
	print("%s (per match, cell centre x,z) %s" % [tag, " ".join(out)])

## Plays `n` matches, `jobs` at a time; returns their MATCH rows
func _play(n: int) -> Array:
	var jobs: int = arg("jobs", 2)
	var seed0: int = arg("seed0", SEED0)
	var todo: Array = range(seed0, seed0 + n)
	var running: Array = []
	var out: Array = []
	var wall0 := Time.get_ticks_msec()
	while not todo.is_empty() or not running.is_empty():
		while running.size() < jobs and not todo.is_empty():
			var s: int = todo.pop_front()
			running.append(spawn_program("gags_%d" % s, [OS.get_executable_path(), "--headless", "--fixed-fps", "60", "--path",
				ProjectSettings.globalize_path("res://"), "--script", "res://tests/suites/gags_world.gd", "--", "role=match", "seed=%d" % s, "clear=%s" % str(arg("clear", "1"))]))
		await wall_wait(0.5)
		for proc: Dictionary in running.duplicate():
			if alive(proc):
				continue
			running.erase(proc)
			var f := FileAccess.open(proc.log, FileAccess.READ)
			while f and not f.eof_reached():
				var line := f.get_line()
				if line.begins_with("MATCH {"):
					out.append(JSON.parse_string(line.substr(6)))
	metric("wall_s", (Time.get_ticks_msec() - wall0) / 1000.0)
	return out

func _cell(p: Vector3) -> String:
	return "%d,%d" % [roundi(floorf(p.x / CELL_M) * CELL_M + CELL_M * 0.5), roundi(floorf(p.z / CELL_M) * CELL_M + CELL_M * 0.5)]

func _one_match() -> void:
	timeout_sec = 1500.0
	var world: Script = load("res://scripts/gags/world_gags.gd") if ResourceLoader.exists("res://scripts/gags/world_gags.gd") else null
	if world and str(arg("clear", "1")) == "0":
		world.set("need_clear", false) # ruling 12a: the old counter (no wall test), for the fail-first line
	var rng_seed: int = arg("seed", 1)
	FrontProfile.use_memory()
	MapRegistry.select(&"cove")
	await boot(rng_seed)
	await replace_player_with_bot()
	var heat := {}
	var hits := {}
	var hooked := {}
	var on_hit := func(_from: Vector3, to: Vector3, _n: Vector3, _s: int, _b: bool) -> void:
		var k := _cell(to)
		hits[k] = float(hits.get(k, 0.0)) + 1.0
	var gull := get_first_node_in_group("hat_gull")
	var flights := 0
	var was := false
	var cap := 20 * 60 * 60
	var frame := 0
	while not gm.is_game_over and frame < cap:
		await physics_frame
		frame += 1
		if gull:
			var now := str(gull.get("state")) == "fly"
			if now and not was:
				flights += 1
			was = now
		if frame % 30 != 0:
			continue
		for c: BaseCharacter in characters():
			for w: WeaponBase in c.weapons:
				if w and not hooked.has(w.get_instance_id()):
					hooked[w.get_instance_id()] = true
					w.shot_resolved.connect(on_hit)
			if c.health_component and not c.health_component.is_dead:
				var k := _cell(c.global_position)
				heat[k] = float(heat.get(k, 0.0)) + 0.5
	var seen := {"hat_gull": flights}
	var fired := {}
	var kinds: Array = ["hat_gull"]
	var node := get_first_node_in_group("world_gags")
	if node:
		var got: Dictionary = node.get("seen")
		for kind in got:
			seen[String(kind)] = int(got[kind])
		var all_acts: Dictionary = node.get("fired")
		for kind in all_acts:
			fired[String(kind)] = int(all_acts[kind])
		for kind in node.call("kinds"):
			if not kinds.has(String(kind)):
				kinds.append(String(kind))
	print("MATCH " + JSON.stringify({"seed": rng_seed, "map": String(MapRegistry.active().id), "ended": gm.is_game_over,
		"duration": gm.match_time, "winner_blue": gm.is_game_over and gm.winner_is_blue and not gm.is_draw, "seen": seen, "fired": fired, "kinds": kinds,
		"heat": heat, "hits": hits}))
