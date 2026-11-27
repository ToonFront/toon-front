extends "res://tests/lib/net_case.gd"
# Escort in whole bot matches (feature escort; GAME_DESIGN 10 Featured, D22): seeded 5 v 5 bot matches on the Cove, each
# in its own process, one at a time (with this parent that is 2 Godot processes: the slot rule of LANES.md).
#   (no argument)    the parent: plays `sims` matches (seeds 1..N) and judges them together
#   -- match=N       one match (the child): prints one ESCORTMATCH line
#   -- from=K        the parent plays seeds K..K+sims-1 (a run split over two slots; default 1)
#   -- judge=a,b     judge the MATCH lines of these parent logs together (the parts of a split run), play nothing
#   -- clock=off     the calibration switch: no attack ends on the clock, so each attack gives its whole push time
#                    and the time at each flag ("legs"); the clock numbers are chosen from these (PROGRESS.md)
# The sims play round 2 out whole (EscortMode.play_out), so every match gives two whole attacks, one a side, on mirror
# routes; the match's real length is EscortMode.decided_at (the time the rule ended it). What is judged:
#   - attack success (a delivery) 40-60 %: the 95 % interval of the pooled rate overlaps 0.40-0.60 (design note,
#     2026-11-23: the interval-overlap rule, n >= 20 matches). With 40 attacks it fails only at 10 or fewer, or 30 or
#     more, deliveries: a build whose true rate sits on the band's edge (0.40) fails 3.5 % of the time (binomial; a build at 0.50 fails 0.2 %).
#   - the cart never leaves its route: off the route at most 0.05 m in every 0.1 s sample of every match
#   - the bots push and defend: in every attack the attackers had the cart in reach PUSHED_MIN of its push time or more,
#     and the defenders contested it at some time
#   - no stuck bot: no STUCK_S window in which a living bot out of a fight, walking to an escort spot 3 m or more away,
#     moved less than 1 m
#   - the match length (decided_at) inside LENGTH_BAND for LENGTH_SHARE of the matches (see PROGRESS.md)

const MATCH_CAP_S: float = 20.0 * 60.0
const SUCCESS_BAND := Vector2(0.40, 0.60)
const PUSHED_MIN: float = 0.35
const STUCK_S: int = 10
const LENGTH_BAND := Vector2(10.0 * 60.0, 20.0 * 60.0) # the Featured row of GAME_DESIGN 10
const LENGTH_SHARE: float = 0.8

func run() -> void:
	if _extra.has("match"):
		await _one_match(int(arg("match", 1)))
		return
	if _extra.has("judge"):
		_judge_logs(str(arg("judge", "")).split(","))
		return
	var sims: int = arg("sims", 20)
	var first: int = arg("from", 1)
	timeout_sec = float(arg("timeout", 9000.0))
	net_setup("escort-sim")
	var done: Array = []
	for s in range(first, first + sims):
		var args := [OS.get_executable_path(), "--headless", "--fixed-fps", "60", "--path",
			ProjectSettings.globalize_path("res://"), "--script", "res://tests/suites/escort_sim.gd", "--", "match=%d" % s]
		if str(arg("clock", "on")) == "off":
			args.append("clock=off")
		var proc := spawn_program("escort_%d" % s, args)
		while alive(proc):
			await wall_wait(1.0)
		done.append({"seed": s, "proc": proc})
	var matches: Array = []
	for job: Dictionary in done:
		var f := FileAccess.open(job.proc.log, FileAccess.READ)
		var found = null
		while f != null and not f.eof_reached():
			var line := f.get_line()
			if line.begins_with("ESCORTMATCH "):
				found = JSON.parse_string(line.substr(12))
		if found is Dictionary:
			matches.append(found)
			print("MATCH %s" % JSON.stringify(found))
		else:
			check("match seed %d finished and reported" % job.seed, false, job.proc.log)
	_judge(matches, done.size())

## The parts of a split run judged together: the MATCH lines of each parent log
func _judge_logs(paths: Array) -> void:
	var matches: Array = []
	for path: String in paths:
		var f := FileAccess.open(path, FileAccess.READ)
		check("the part's log is there (%s)" % path, f != null)
		while f != null and not f.eof_reached():
			var line := f.get_line()
			if line.begins_with("MATCH "):
				matches.append(JSON.parse_string(line.substr(6)))
	_judge(matches, matches.size())

func _judge(matches: Array, played: int) -> void:
	var attacks := 0
	var delivered := 0
	var worst_off := 0.0
	var lazy: Array = []
	var uncontested: Array = []
	var stuck: Array = []
	var lengths: Array = []
	var inside := 0
	var blue_wins := 0
	for m: Dictionary in matches:
		worst_off = maxf(worst_off, float(m.max_off_route))
		stuck.append_array(m.stuck)
		var real := float(m.decided_s)
		lengths.append(real / 60.0)
		if real >= LENGTH_BAND.x and real <= LENGTH_BAND.y:
			inside += 1
		if int(m.winner) == 0:
			blue_wins += 1
		for a: Dictionary in m.attacks:
			attacks += 1
			if bool(a.done):
				delivered += 1
			if float(a.pushed_s) < PUSHED_MIN * float(a.push_s):
				lazy.append("seed %d team %d: %.0f of %.0f s" % [int(m.seed), int(a.team), float(a.pushed_s), float(a.push_s)])
			if float(a.contested_s) <= 0.0:
				uncontested.append("seed %d team %d" % [int(m.seed), int(a.team)])
	var rate := delivered / maxf(1.0, attacks)
	var half := 1.96 * sqrt(rate * (1.0 - rate) / maxf(1.0, attacks))
	metric("matches", matches.size())
	metric("attacks", attacks)
	metric("attack_success", rate)
	metric("blue_win_share", blue_wins / maxf(1.0, matches.size()))
	metric("length_mean_min", mean(lengths))
	lengths.sort()
	metric("length_min_min", lengths[0] if not lengths.is_empty() else -1.0)
	metric("length_max_min", lengths.back() if not lengths.is_empty() else -1.0)
	print("match lengths (min): ", ", ".join(lengths.map(func(x: float) -> String: return "%.1f" % x)))
	check("every match played to its end and reported (%d of %d)" % [matches.size(), played], matches.size() == played and played > 0)
	check("attack success 40-60 %%: %d of %d attacks delivered (%.2f, 95 %% interval %.2f-%.2f overlaps %.2f-%.2f)" % [delivered, attacks, rate, rate - half, rate + half, SUCCESS_BAND.x, SUCCESS_BAND.y],
		attacks >= 2 and rate + half >= SUCCESS_BAND.x and rate - half <= SUCCESS_BAND.y)
	check("the cart never leaves its route (at most 0.05 m off it in every sample)", worst_off <= 0.05, "%.3f m" % worst_off)
	check("the attackers push: the cart in their reach %d %% of every attack's push time or more" % roundi(PUSHED_MIN * 100.0), lazy.is_empty(), "short: %s" % str(lazy))
	check("the defenders defend: every attack was contested at some time", uncontested.is_empty(), "never: %s" % str(uncontested))
	check("no stuck bot: no %d s with a living bot out of a fight 3 m or more from its spot moving less than 1 m" % STUCK_S, stuck.is_empty(), str(stuck.slice(0, 6)))
	check("the match length (the rule's end) is %.0f-%.0f min in %d %% of the matches or more: %d of %d" % [LENGTH_BAND.x / 60.0, LENGTH_BAND.y / 60.0, roundi(LENGTH_SHARE * 100.0), inside, matches.size()],
		not matches.is_empty() and inside >= ceili(LENGTH_SHARE * matches.size()))

# ---- one match (the child) -----------------------------------------------------------------------

func _one_match(rng_seed: int) -> void:
	timeout_sec = 3000.0 # the 20 min cap in game time, slower than the wall under a full machine
	var clock_off := str(arg("clock", "on")) == "off"
	MapRegistry.reset()
	NetBoot.options["mode"] = "escort"
	await boot(rng_seed)
	await replace_player_with_bot()
	var m = gm.get("mode")
	if m == null or m.call("id") != &"escort":
		check("the match plays escort", false, str(m.call("id") if m else "none"))
		return
	m.set("play_out", true)
	var attacks := [_attack(0), _attack(1)]
	var worst_off := 0.0
	var stuck: Array = []
	var trail := {} # BotBrain -> [positions of the last STUCK_S + 1 seconds]
	var stuck_now := {}
	var frame := 0
	var cap := roundi(MATCH_CAP_S * 60.0)
	while not gm.is_game_over and frame < cap:
		await physics_frame
		frame += 1
		if frame % 6 != 0:
			continue
		var r: int = m.get("round_index")
		var cart: Node3D = m.get("cart")
		worst_off = maxf(worst_off, float(m.get("route").call("off_route", cart.global_position)))
		if int(m.get("phase")) == 1:
			var a: Dictionary = attacks[r]
			if clock_off:
				m.set("clock", 9999.0)
			while a.legs.size() < int(m.get("passed")):
				a.legs.append(snappedf(a.push_s, 0.1))
			a.push_s += 0.1
			if int(m.get("pushers")) > 0:
				a.pushed_s += 0.1
			if bool(m.get("contested")):
				a.contested_s += 0.1
			if m.get("in_overtime") == true:
				a.overtime_s += 0.1
		if frame % 60 != 0:
			continue
		for u: BaseCharacter in characters():
			var brain := brain_of(u)
			if brain == null:
				continue
			var list: Array = trail.get(brain, [])
			var goal: Vector3 = m.call("goal_of", brain)
			var walking: bool = not u.health_component.is_dead and brain.current_state == BotBrain.State.DECIDE_GOAL and goal != Vector3.INF \
				and Vector2(goal.x - u.global_position.x, goal.z - u.global_position.z).length() >= 3.0
			if not walking:
				trail.erase(brain)
				stuck_now.erase(brain)
				continue
			list.append(u.global_position)
			if list.size() > STUCK_S + 1:
				list.pop_front()
			trail[brain] = list
			if list.size() == STUCK_S + 1 and (list[0] as Vector3).distance_to(list.back()) < 1.0:
				if not stuck_now.has(brain):
					stuck_now[brain] = true
					stuck.append({"seed": rng_seed, "unit": String(u.name), "team": u.team, "round": r, "t": roundi(frame / 60.0), "at": "%.1f,%.1f,%.1f" % [u.global_position.x, u.global_position.y, u.global_position.z],
						"goal": "%.1f,%.1f,%.1f" % [goal.x, goal.y, goal.z], "cart_s": snappedf(float(m.get("s")), 0.1)})
			else:
				stuck_now.erase(brain)
	var results: Array = m.get("results")
	for i in 2:
		attacks[i].done = bool(results[i].done)
		attacks[i].time = float(results[i].time)
		attacks[i].best = float(results[i].best)
		attacks[i].end = str(results[i].get("end", ""))
	var row := {"seed": rng_seed, "duration_s": frame / 60.0, "ended": gm.is_game_over, "decided_s": float(m.get("decided_at")) if float(m.get("decided_at")) >= 0.0 else frame / 60.0,
		"winner": int(m.get("winner")), "length_m": float(m.get("route").call("length")), "attacks": attacks, "max_off_route": worst_off, "stuck": stuck}
	print("ESCORTMATCH " + JSON.stringify(row))
	check("the match ends by the escort rule", gm.is_game_over, "%.0f s" % (frame / 60.0))

func _attack(team: int) -> Dictionary:
	return {"team": team, "done": false, "time": 0.0, "best": 0.0, "push_s": 0.0, "pushed_s": 0.0, "contested_s": 0.0, "overtime_s": 0.0, "end": "", "legs": []}
