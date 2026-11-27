extends "res://tests/lib/net_case.gd"
# M8, Harbour Siege: the seeded-run gates (GAME_DESIGN 9.3; feature siege). One child process a run (this script,
# role=run), JOBS at a time (LANES.md: 2). The player's seat is a bot (HarbourSiegeMode.adopt), so the room has no
# human and no vote extracts: every run plays to its end. Seeds are fixed (SEED0 + i): a run repeats exactly.
#
#   (no argument, TF_SIEGE_SIMS=1)   both tiers at N runs each, every gate below
#   -- tier=deckhand|bosun n=N jobs=J seed0=S    one tier, another sample (tuning); the pass bands stay the same
#   -- role=run seed=N tier=T allies=A ticks=PATH   one run: prints RUN {json}, writes the Director's per-tick log
#   shop=0 (either form)              the stand-in seat does not shop (the crew never upgrades; runs before 2026-11-24)
#
# The stand-in seat (design note 2026-11-24 00:54): allied bots never shop, but a real crew has a human who buys, so an
# all-bot crew would underrate it and the tuning would come out too easy. The player's seat (a bot here) buys like a
# simple human: STAND_IN_READ_S into each break or vote, it buys the first item it can afford on the board, top to
# bottom (SiegeShop.ITEMS order: plating, legs, chest, surgeon, hook; each item's next level), then again until none
# is affordable. Only in the sims; the RUN row lists the buys.
#
# The gates (9.3 and the brief), per run, over N = 50 runs a tier:
#   spawns    no enemy fielded in view of a crew member (60 deg of its facing, a clear sight line eyes to head) or
#             under 20 m of one: 0 in all runs (a rule the Director keeps; any one is a bug)
#   relax     each wave the crew holds to its clock (not a boss wave, not a lost one) has a RELAX window of 10 s or
#             more, one unbroken stretch of the Director's RELAX phase: 0 waves without one
#   pacing    "a Bosun run lasts 15-19 min" is a PACING gate (design note, 2026-11-23 23:34), three checks:
#             (1) the MEDIAN Bosun run lasts 15-19 min. False fail at n=50 (.runs/qpace.py, the run model with
#                 snap34's lost-try times; q = the loss rate a try): q 0.10 0.2 %, q 0.15 6.4 %, q 0.20 11 %
#             (2) every WON Bosun run lasts 15-19 min on its CLEAN time: its duration less each replayed try and the
#                 break after it (approved by 2026-11-24: a replay is the crew's own extra time; check (1)
#                 catches a tier that is too hard, this one catches wave-clock drift. On the raw duration no tuning
#                 passes, as a clean run is about 17.5 min and each replay adds 0.5-1.6 min; P(pass) 0.09 even at
#                 q 0.02). False fail: 0 % by the clocks (10 s landing, 9 waves of 60-80 s, 3 of 60, 11 breaks of
#                 20 s = 15.8-18.8 min); it goes red only when the wave clocks drift
#             (3) the Bosun win rate is below the Deckhand win rate (both tiers in one run of the suite). False fail
#                 at n=50 each: true 0.60 against 0.80 1.7 %; 0.65 against 0.80 5.6 %; 0.70 against 0.85 4.4 %
#   wins      Deckhand runs with Bosun allies win 70 % or more: 35 or more of 50. False fail: at a true 0.80,
#             Bin(50, 0.80) < 35 has 3.1 %; at 0.85, 0.2 %. The tuning aims at 0.85 or more.
#   stuck     no bot stands stuck: sim_match.gd's metric (8 s, 16 samples at 0.5 s, alive, navigating, inside
#             BotBrain.LONG_STUCK_RADIUS, off a flag and off the boat zone): 0 samples in all runs
#
# Team intensity (siege_director.gd, the header): per crew member, hurt adds damage / 80 and each enemy within 12 m
# adds 0.05 a second; it decays 0.04 a second, 0.12 with no enemy within 15 m; a downed member holds its value. The
# team's is the highest member's. The child writes it every tick: time, team intensity, Director phase.

const N := 50
const SEED0 := 8000
const RUN_CAP_S := 25.0 * 60.0
const SAMPLE_S := 0.5
const STAND_IN_READ_S := 3.0 # the seconds a human takes to read the board before the first buy of a break

## tier -> [wins, runs] (the pacing gate's check 3 compares the two tiers)
var _wins: Dictionary = {}

func run() -> void:
	if str(arg("role", "")) == "run":
		await _one_run()
		return
	if OS.get_environment("TF_SIEGE_SIMS") == "" and not _extra.has("tier") and not _extra.has("n"):
		skip("the Harbour Siege runs: spawns, relax windows, Bosun pacing, Deckhand wins, stuck", "100 runs of 15-19 min at 2 processes: run them with "
			+ "TF_SIEGE_SIMS=1 tests/run_all.sh --only siege_sims -j 1 (last results: PROGRESS.md of feature siege)")
		return
	net_setup("siege-sims")
	timeout_sec += 8.0 * 3600.0
	var tiers: Array = [str(_extra.tier)] if _extra.has("tier") else ["deckhand", "bosun"]
	for tier: String in tiers:
		await _gates(tier, await _play(tier, int(arg("n", N))))
	if _wins.has("bosun") and _wins.has("deckhand"):
		check("bosun's win rate is below deckhand's (bosun %d of %d, deckhand %d of %d)" % [_wins.bosun[0], _wins.bosun[1], _wins.deckhand[0], _wins.deckhand[1]],
			_wins.bosun[1] > 0 and _wins.deckhand[1] > 0 and float(_wins.bosun[0]) / _wins.bosun[1] < float(_wins.deckhand[0]) / _wins.deckhand[1])
	check_logs_clean()

# ---- the parent ------------------------------------------------------------------------------

## Plays `n` runs of `tier` (Deckhand with Bosun allies, Bosun with its own), `jobs` at a time; returns their RUN rows
func _play(tier: String, n: int) -> Array:
	var jobs: int = arg("jobs", 2) # LANES.md: at most 2 Godot processes in one slot
	var seed0: int = arg("seed0", SEED0)
	var allies := "bosun"
	var todo: Array = range(seed0, seed0 + n)
	var running: Array = []
	var out: Array = []
	var wall0 := Time.get_ticks_msec()
	while not todo.is_empty() or not running.is_empty():
		while running.size() < jobs and not todo.is_empty():
			var s: int = todo.pop_front()
			running.append(spawn_program("%s_%d" % [tier, s], [OS.get_executable_path(), "--headless", "--fixed-fps", "60", "--path", ProjectSettings.globalize_path("res://"),
				"--script", "res://tests/suites/siege_sims.gd", "--", "role=run", "seed=%d" % s, "tier=%s" % tier, "allies=%s" % allies,
				"ticks=%s" % work_dir.path_join("%s_%d.ticks.csv" % [tier, s]), "shop=%d" % int(arg("shop", 1))]))
		await wall_wait(1.0)
		for proc: Dictionary in running.duplicate():
			if alive(proc):
				continue
			running.erase(proc)
			var f := FileAccess.open(proc.log, FileAccess.READ)
			while f and not f.eof_reached():
				var line := f.get_line()
				if line.begins_with("RUN ") and line != "RUN null":
					out.append(JSON.parse_string(line.substr(4)))
	metric("%s_wall_s" % tier, (Time.get_ticks_msec() - wall0) / 1000.0)
	return out

func _gates(tier: String, rows: Array) -> void:
	var n: int = int(arg("n", N))
	var over := rows.filter(func(r: Dictionary) -> bool: return r.over)
	check("%s: all %d runs reported and played to their end" % [tier, n], over.size() == n, "%d reported, %d over" % [rows.size(), over.size()])
	var spawns := 0
	var bad_spawns: Array = []
	var waves := 0
	var no_relax: Array = []
	var stuck := 0
	var stuck_seen: Array = []
	var minutes: Array = []
	var wins := 0
	for r: Dictionary in rows:
		spawns += int(r.spawns)
		bad_spawns.append_array(r.bad_spawns)
		for w: Array in r.waves:
			if not w[2] and not w[3]: # [key, longest relax, lost, boss]
				waves += 1
				if w[1] < 10.0:
					no_relax.append("%d:%s %.1f s" % [r.seed, w[0], w[1]])
		stuck += int(r.stuck)
		if r.stuck > 0:
			stuck_seen.append("%d: %s" % [r.seed, r.stuck_first])
		minutes.append(r.duration / 60.0)
		if r.won:
			wins += 1
	minutes.sort()
	metric("%s_runs" % tier, rows.size())
	metric("%s_win_share" % tier, wins / maxf(1.0, rows.size()))
	metric("%s_minutes_median" % tier, percentile(minutes, 0.5) if not minutes.is_empty() else -1.0)
	metric("%s_spawns" % tier, spawns)
	print("INFO  %s run minutes, sorted: %s" % [tier, ", ".join(minutes.map(func(m: float) -> String: return "%.1f" % m))])
	print("INFO  %s lost waves a run: %s" % [tier, str(rows.map(func(r: Dictionary) -> int: return int(r.lost_waves)))])
	check("%s: no enemy fielded in view of a crew member or under 20 m (%d spawns)" % [tier, spawns], rows.size() > 0 and bad_spawns.is_empty(), str(bad_spawns.slice(0, 6)))
	check("%s: every wave held to its clock has a relax window of 10 s or more (%d waves)" % [tier, waves], waves > 0 and no_relax.is_empty(),
		"%d without: %s" % [no_relax.size(), str(no_relax.slice(0, 8))])
	check("%s: no bot stands stuck 8 s (the sims' stuck metric)" % tier, rows.size() > 0 and stuck == 0, "%d samples: %s" % [stuck, str(stuck_seen.slice(0, 4))])
	_wins[tier] = [wins, rows.size()]
	if tier == "bosun":
		var median: float = percentile(minutes, 0.5) if not minutes.is_empty() else -1.0
		check("bosun: the median run lasts 15-19 min (%.1f min, n=%d)" % [median, rows.size()], rows.size() > 0 and median >= 15.0 and median <= 19.0)
		var won_out: Array = []
		for r: Dictionary in rows.filter(func(r: Dictionary) -> bool: return r.won):
			var clean := _clean_minutes(r)
			if clean < 15.0 or clean > 19.0:
				won_out.append("%d: %.1f min clean (%.1f raw)" % [r.seed, clean, r.duration / 60.0])
		print("INFO  bosun won runs on the raw duration in 15-19 min: %d of %d" % [rows.filter(func(r: Dictionary) -> bool: return r.won and r.duration >= 900.0 and r.duration <= 1140.0).size(), wins])
		check("bosun: every won run lasts 15-19 min on its clean time (%d won)" % wins, won_out.is_empty(), str(won_out.slice(0, 6)))
	if tier == "deckhand":
		check("deckhand with Bosun allies wins 70 %% or more, 35 or more of 50 (%d of %d)" % [wins, rows.size()], rows.size() > 0 and wins >= ceili(0.7 * n))

# ---- one run (a child) -----------------------------------------------------------------------

func _one_run() -> void:
	timeout_sec = 3600.0
	var rng_seed: int = arg("seed", 1)
	var tier: String = arg("tier", "bosun")
	MatchModes.reset()
	MapRegistry.reset()
	NetBoot.options["mode"] = "siege"
	NetBoot.options["siege"] = tier
	if _extra.has("allies"):
		NetBoot.options["allies"] = str(_extra.allies)
	await boot(rng_seed)
	await frames(3)
	var m = gm.get("mode")
	if m == null or not m.has_method("adopt") or m.run == null:
		print("RUN null")
		return
	m.adopt(await replace_player_with_bot()) # no human: nobody extracts, the run plays out
	var d = m.director
	var r = m.run
	d.logging = true
	var seen := {"spawns": 0, "carriers": 0, "bad": []} # (a lambda copies a local; a dictionary is shared)
	d.fielded.connect(func(_unit: BaseCharacter, at: Vector3) -> void:
		seen.spawns += 1
		seen.carriers += 1 if SiegeKeg.of(_unit) else 0
		for c: BaseCharacter in m.crew_alive():
			var dist := Vector2(c.global_position.x - at.x, c.global_position.z - at.z).length()
			if dist < 20.0 or _in_view(c, at):
				seen.bad.append("t=%.0f %s %.1f m%s" % [gm.match_time, c.character_name, dist, " in view" if dist >= 20.0 else ""]))
	var waves: Array = []
	var relax_now := 0.0
	var relax_best := 0.0
	var was_wave := false
	var key := ""
	var boss := false
	var lost_before := 0
	var history := {}
	var stuck := 0
	var stuck_first := ""
	var sample_t := 0.0
	var dt := 1.0 / 60.0
	var flags: Array = m.siege_flags
	var shops: bool = int(arg("shop", 1)) != 0
	var shop_t := 0.0
	var buys: Array = []
	while r.phase != r.Phase.OVER and not gm.is_game_over and gm.match_time < RUN_CAP_S:
		await physics_frame
		shop_t = shop_t + dt if SiegeShop.is_open(m) else 0.0
		if shops and shop_t >= STAND_IN_READ_S:
			var pick := _stand_in_pick(m)
			if pick != &"" and SiegeShop.buy(m, pick):
				buys.append("%s@%.0f" % [pick, gm.match_time])
		var in_wave: bool = r.phase == r.Phase.WAVE
		if in_wave and not was_wave:
			key = "%d.%d" % [r.round_no, r.wave_no]
			boss = r.boss()
			relax_now = 0.0
			relax_best = 0.0
			lost_before = _lost(r)
		if in_wave:
			relax_now = relax_now + dt if d.phase == d.Phase.RELAX else 0.0
			relax_best = maxf(relax_best, relax_now)
		elif was_wave:
			waves.append([key, snappedf(relax_best, 0.1), _lost(r) > lost_before, boss])
		was_wave = in_wave
		sample_t += dt
		if sample_t >= SAMPLE_S:
			sample_t = 0.0
			var hit := _sample_stuck(m, history, flags)
			stuck += hit.size()
			if stuck_first == "" and not hit.is_empty():
				stuck_first = "t=%.0f %s" % [gm.match_time, hit[0]]
	if was_wave:
		waves.append([key, snappedf(relax_best, 0.1), _lost(r) > lost_before, boss])
	_write_ticks(str(arg("ticks", "")), d.log_rows)
	print("RUN " + JSON.stringify({"seed": rng_seed, "tier": tier, "allies": str(NetBoot.options.get("allies", "")), "over": r.phase == r.Phase.OVER,
		"won": r.won, "extracted": r.extracted, "duration": gm.match_time, "lost_waves": _lost(r), "lost_why": r.lost_why, "waves": waves, "spawns": seen.spawns, "carriers": seen.carriers,
		"bad_spawns": seen.bad.slice(0, 6), "stuck": stuck, "stuck_first": stuck_first, "revives": m.crew_lives.log_rows.size(),
		"salvage": m.salvage_earned, "buys": buys, "peak_intensity": d.log_rows.reduce(func(a: float, row: Array) -> float: return maxf(a, row[1]), 0.0)}))

## The stand-in's buy: the first item on the board (top to bottom) whose next level the crew's pot affords, or &""
func _stand_in_pick(m) -> StringName:
	for item: Dictionary in SiegeShop.ITEMS:
		if SiegeShop.can_buy(m, item.id):
			return item.id
	return &""

## A run's minutes less each replayed try and the break after it (lost_why: [wave, why, seconds into the try])
func _clean_minutes(r: Dictionary) -> float:
	var replay := 0.0
	for w: Array in r.lost_why:
		replay += float(w[2]) + SiegeTuning.BREAK_SECONDS
	return (r.duration - replay) / 60.0

func _lost(r) -> int:
	var n := 0
	for k in r.lost:
		n += int(r.lost[k])
	return n

## The suite's own sight test (siege.gd's in_view): 60 deg of the facing, a clear line eyes to head, 1.6 m up
func _in_view(c: BaseCharacter, spot: Vector3) -> bool:
	var eye := c.global_position + Vector3(0.0, 1.6, 0.0)
	var to := spot + Vector3(0.0, 1.6, 0.0) - eye
	var fwd := -c.global_basis.z
	if absf(rad_to_deg(Vector2(fwd.x, fwd.z).angle_to(Vector2(to.x, to.z)))) > 60.0:
		return false
	return c.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(eye, eye + to, 1)).is_empty()

## sim_match.gd's stuck window: 16 samples (8 s) alive and navigating, all inside LONG_STUCK_RADIUS, off a flag zone
## and off the boat zone (the crew's home). Returns a line for each unit stuck now.
func _sample_stuck(m, history: Dictionary, flags: Array) -> Array:
	var S := BotBrain.State
	var out: Array = []
	for u: BaseCharacter in characters():
		var brain := brain_of(u)
		if brain == null:
			continue
		var p := u.global_position
		if not history.has(u):
			history[u] = []
		# a crew bot kneeling by a downed mate (SiegeCrew.reviving) stands still by design and is not on its way: Bosun 8045,
		# Miller revived Pat, Dawson and Hayes one after another (3 x REVIVE_S, 9 s still) and counted as stuck (feature unstick)
		history[u].append([p, brain.current_state, not u.health_component.is_dead and u.visible, m.crew_lives != null and m.crew_lives.reviving.has(u)])
		if history[u].size() > 16:
			history[u].pop_front()
		if history[u].size() < 16:
			continue
		var h: Array = history[u]
		var nav := h.all(func(e): return e[2] and e[1] in [S.NAVIGATE, S.DECIDE_GOAL, S.TAKE_COVER] and not e[3])
		var home: bool = Vector2(p.x - m.BOAT_ZONE.x, p.z - m.BOAT_ZONE.z).length() < m.BOAT_RADIUS + 2.0
		var on_flag := flags.any(func(f): return Vector2(p.x - f.global_position.x, p.z - f.global_position.z).length() < CapturePoint.CAPTURE_RADIUS)
		var stood := h.all(func(e): return (e[0] as Vector3).distance_to(h[0][0]) < BotBrain.LONG_STUCK_RADIUS)
		if nav and stood and not home and not on_flag:
			out.append("%s team=%d at %s state=%d" % [u.character_name, u.team, str(p.snapped(Vector3.ONE * 0.1)), brain.current_state])
	return out

func _write_ticks(path: String, rows: Array) -> void:
	if path == "":
		return
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.store_line("t,intensity,phase")
	for row: Array in rows:
		f.store_line("%.2f,%.3f,%d" % row)
	f.close()
