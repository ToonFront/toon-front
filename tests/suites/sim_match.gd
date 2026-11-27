extends "res://tests/lib/test_case.gd"
# One whole match played by the AI, with instruments attached. Run it with several seeds; tests/report.py averages them.
#   -- seed=N scenario=bots|afk|human max_minutes=20
#   bots: the player slot is a fifth blue bot (5 v 5, a fair fight)
#   afk:  the human stands still at the blue spawn (4 bots + a sitting duck vs 5 bots)
#   human: the offline setup, one human side against bots: the player's seat is an Easy bot (a stand-in for a person
#          new to the game, between afk and a Normal bot); its 4 mates and the 5 enemies are the usual Normal bots
#   tier=easy|normal|hard: the offline difficulty setting, the room's tier for every bot (default normal). human with
#          tier=easy is the beginner's offline Easy setting: the Easy seat, 4 Easy mates, 5 Easy enemies

const S := BotBrain.State
# the map's walls stand at its MapDef's play bounds; a unit past them (plus its own width) is out (set in run())
var MAX_X := 0.0
var MAX_Z := 0.0

var t0 := 0
var kills := {0: 0, 1: 0}          # by killer's team
var deaths := {0: 0, 1: 0}
var death_times: Array = []        # [team, time]
var shots := {0: 0, 1: 0}
var hit_n := {0: 0, 1: 0}
var head_n := {0: 0, 1: 0}
var hit_dist: Array = []
var kill_dist: Array = []
var ttk: Array = []
var first_dmg := {}
var engage_dist: Array = []        # distance to the target when a bot enters COMBAT
var combat_dist: Array = []        # distance while in COMBAT (sampled)
var state_samples := {}                 # BotBrain.State -> samples (filled for every state in run())
var flips: Array = []              # [time, flag id, new owner, old owner]
var owner_time := {}               # flag id -> {0: s, 1: s, 2: s}
var stuck_events := 0
var stuck_seconds := 0.0
var stuck_reports := 0
var stuck_seen := {}
var walk_backs := 0 # windows that end where they started but left the stuck radius on the way (not stuck: reported)
var walk_back_reports := 0
var out_of_bounds := 0
var bad_numbers := 0
var tickets_log: Array = []
var death_zone := {0: [0, 0, 0], 1: [0, 0, 0]}   # victim team -> deaths in the west / middle / east third of the map

func now() -> float:
	return (Engine.get_physics_frames() - t0) / 60.0

func run() -> void:
	timeout_sec = 560.0
	var rng_seed: int = arg("seed", 1)
	var scenario: String = arg("scenario", "bots")
	if scenario == "afk":
		suite_name = "sim_match_afk" # keep the sitting-duck numbers apart from the fair 5 v 5 numbers
	elif scenario == "human":
		suite_name = "sim_match_human"
	var max_minutes: float = arg("max_minutes", 20.0)
	for state in S.values():
		state_samples[state] = 0
	GameSettings.set_difficulty(arg("tier", "normal"))
	await boot(rng_seed)
	var net0 := [BotPinNet.fires, BotPinNet.bot_ticks] # feature pinbot: the pin net's rate, report-only
	var def := MapRegistry.active()
	MAX_X = def.play_half_x + 1.0
	MAX_Z = maxf(-def.play_north, def.play_south) + 1.0
	print("MAP ", def.id)
	# the map's own design targets for the fair 5 v 5: tests/report.py judges the means against these
	for key: String in def.sim_targets if scenario == "bots" else {}:
		var lo := snappedf(def.sim_targets[key].x, 0.001)
		var hi := snappedf(def.sim_targets[key].y, 0.001)
		print("TARGET %s.%s %s %s %s: %s %s..%s" % [suite_name, key, lo, hi, def.id, key.replace("_", " "), lo, hi])
	if scenario in ["bots", "human"]:
		var seat := await replace_player_with_bot()
		if scenario == "human":
			brain_of(seat).difficulty = load("res://data/bots/easy.tres")
	var units := characters()
	var fl := flags()
	for f in fl:
		owner_time[f.point_id] = {0: 0.0, 1: 0.0, 2: 0.0}
		f.ownership_changed.connect(func(n, o): flips.append([now(), f.point_id, n, o]))
	for u in units:
		_instrument(u)
	var start_tickets := [gm.blue_tickets, gm.red_tickets]
	var wall0 := Time.get_ticks_msec()
	t0 = Engine.get_physics_frames()

	var history := {}   # unit -> Array of [pos, state, alive]
	var last_state := {}
	var max_frames := int(max_minutes * 60.0 * 60.0)
	var frame := 0
	while not gm.is_game_over and frame < max_frames:
		await physics_frame
		frame += 1
		if frame % 3 == 0:
			for u in units:
				var brain := brain_of(u)
				if brain == null or u.health_component.is_dead:
					last_state[u] = -1
					continue
				var st: int = brain.current_state
				if st == S.COMBAT and last_state.get(u, -1) != S.COMBAT and brain.current_target:
					engage_dist.append(u.global_position.distance_to(brain.current_target.global_position))
				last_state[u] = st
		if frame % 30 == 0:
			var tnow := frame / 60.0
			for f in fl:
				owner_time[f.point_id][int(f.current_owner)] += 0.5
			for u in units:
				var p: Vector3 = u.global_position
				if not (is_finite(p.x) and is_finite(p.y) and is_finite(p.z)):
					bad_numbers += 1
					continue
				if absf(p.x) > MAX_X or absf(p.z) > MAX_Z or p.y < -2.0 or p.y > 25.0:
					out_of_bounds += 1
				var brain := brain_of(u)
				if brain == null:
					continue
				var alive: bool = not u.health_component.is_dead
				state_samples[brain.current_state] += 1 if alive else 0
				if alive and brain.current_state == S.COMBAT and brain.current_target:
					combat_dist.append(p.distance_to(brain.current_target.global_position))
				if not history.has(u):
					history[u] = []
				history[u].append([p, brain.current_state, alive, brain.target_flag.point_id.substr(0, 1) if brain.target_flag else "-"])
				if history[u].size() > 16:
					history[u].pop_front()
				if history[u].size() == 16:
					var h: Array = history[u]
					var all_nav := h.all(func(e): return e[2] and e[1] in [S.NAVIGATE, S.DECIDE_GOAL, S.TAKE_COVER])
					var in_zone := fl.any(func(f): return Vector2(p.x - f.global_position.x, p.z - f.global_position.z).length() < CapturePoint.CAPTURE_RADIUS)
					# standing = every sample of the window within the contract's stuck radius (B8); a bot that walked off
					# and came back to the same spot (re-tasked, or dodging) moved, and is counted apart (walk_backs)
					var stood := h.all(func(e): return (e[0] as Vector3).distance_to(h[0][0]) < BotBrain.LONG_STUCK_RADIUS)
					if all_nav and not in_zone and (h[15][0] as Vector3).distance_to(h[0][0]) < 1.0 and not stood:
						walk_backs += 1
						if walk_back_reports < 6:
							walk_back_reports += 1
							print("WALKBACK t=%.0f %s team=%d state=%d hist=%s" % [tnow, u.character_name, u.team, brain.current_state,
								str(h.map(func(e): return "%.1f,%.1f %s" % [e[0].x, e[0].z, e[3]]))])
					if all_nav and not in_zone and stood:
						stuck_events += 1
						stuck_seconds += 0.5
						if stuck_reports < 6 and not stuck_seen.has(u):
							stuck_seen[u] = true
							stuck_reports += 1
							var nav: NavigationAgent3D = brain.nav_agent
							print("STUCK t=%.0f %s team=%d pos=%s state=%d flag=%s nav_target=%s nav_finished=%s next=%s reachable=%s hp=%.0f" % [
								tnow, u.character_name, u.team, str(p), brain.current_state, brain.target_flag.point_id if brain.target_flag else "-",
								str(nav.target_position), str(nav.is_navigation_finished()), str(nav.get_next_path_position()), str(nav.is_target_reachable()), u.health_component.current_hp])
							var cols := []
							for ci in u.get_slide_collision_count():
								var col: KinematicCollision3D = u.get_slide_collision(ci)
								cols.append("%s n=%s" % [(col.get_collider() as Node).get_path(), str(col.get_normal())])
							print("      vel=%s floor=%s wall=%s collisions=%s hist=%s" % [str(u.velocity), u.is_on_floor(), u.is_on_wall(), str(cols), str((history[u] as Array).map(func(e): return "%.1f,%.1f" % [e[0].x, e[0].z]))])
			if frame % 900 == 0:
				tickets_log.append([tnow, gm.blue_tickets, gm.red_tickets])

	var t_end := frame / 60.0
	var wall := (Time.get_ticks_msec() - wall0) / 1000.0
	var winner := -1
	if gm.is_game_over:
		winner = 1 if gm.winner_is_blue else 0
	# the end of the match (scripts/arc/): final stand, overtime, cap, Play of the Match; tests/arc_checks.py reads it
	var arc := (main_node.get_node("MatchArc") as MatchArc).summary()
	var respawned := [0, 0]
	for d in death_times:
		if d[1] + 5.0 <= t_end:
			respawned[d[0]] += 1
	var bleed := [start_tickets[0] - gm.blue_tickets - respawned[0], start_tickets[1] - gm.red_tickets - respawned[1]]

	var hits_all: int = hit_n[0] + hit_n[1]
	var shots_all: int = shots[0] + shots[1]
	var tn := ttk.duplicate()
	tn.sort()
	var hd := hit_dist.duplicate()
	hd.sort()
	var ed := engage_dist.duplicate()
	ed.sort()
	var cd := combat_dist.duplicate()
	cd.sort()
	var kd := kill_dist.duplicate()
	kd.sort()
	var total_states := 0
	for k in state_samples:
		total_states += state_samples[k]

	metric("duration_s", t_end)
	metric("winner_blue", 1.0 if winner == 1 else 0.0)
	metric("ended", 1.0 if winner >= 0 else 0.0)
	metric("kills_blue", kills[0])
	metric("kills_red", kills[1])
	metric("kills_total", kills[0] + kills[1])
	metric("kills_per_minute", (kills[0] + kills[1]) / maxf(0.1, t_end / 60.0))
	metric("bleed_tickets_blue", bleed[0])
	metric("bleed_tickets_red", bleed[1])
	metric("tickets_left_winner", maxf(gm.blue_tickets, gm.red_tickets))
	metric("shots_total", shots_all)
	metric("accuracy", hits_all / maxf(1.0, shots_all))
	metric("headshot_share", (head_n[0] + head_n[1]) / maxf(1.0, hits_all))
	metric("ttk_median_s", percentile(tn, 0.5))
	metric("ttk_p10_s", percentile(tn, 0.1))
	metric("ttk_p90_s", percentile(tn, 0.9))
	metric("hit_distance_median_m", percentile(hd, 0.5))
	metric("kill_distance_median_m", percentile(kd, 0.5))
	metric("engage_distance_median_m", percentile(ed, 0.5))
	metric("engage_distance_p10_m", percentile(ed, 0.1))
	metric("engage_distance_p90_m", percentile(ed, 0.9))
	metric("combat_distance_median_m", percentile(cd, 0.5))
	for tm in [0, 1]:
		var dz: Array = death_zone[tm]
		var dtot: float = maxf(1.0, dz[0] + dz[1] + dz[2])
		metric("deaths_%s_west_share" % ("blue" if tm == 0 else "red"), dz[0] / dtot)
		metric("deaths_%s_middle_share" % ("blue" if tm == 0 else "red"), dz[1] / dtot)
		metric("deaths_%s_east_share" % ("blue" if tm == 0 else "red"), dz[2] / dtot)
	metric("flag_flips", flips.size())
	metric("first_flip_s", flips[0][0] if flips.size() > 0 else -1.0)
	var blue_share := 0.0
	var red_share := 0.0
	for id in owner_time:
		var tot: float = owner_time[id][0] + owner_time[id][1] + owner_time[id][2]
		metric("flag_%s_blue_share" % id, owner_time[id][1] / maxf(1.0, tot))
		metric("flag_%s_red_share" % id, owner_time[id][2] / maxf(1.0, tot))
		blue_share += owner_time[id][1] / maxf(1.0, tot) / 3.0
		red_share += owner_time[id][2] / maxf(1.0, tot) / 3.0
	metric("flag_time_share_blue", blue_share)
	metric("flag_time_share_red", red_share)
	metric("state_share_combat", state_samples[S.COMBAT] / maxf(1.0, total_states))
	metric("state_share_navigate", state_samples[S.NAVIGATE] / maxf(1.0, total_states))
	metric("state_share_retreat", state_samples[S.RETREAT_BANDAGE] / maxf(1.0, total_states))
	metric("state_share_hold_zone", state_samples[S.HOLD_ZONE] / maxf(1.0, total_states))
	metric("state_share_take_cover", state_samples[S.TAKE_COVER] / maxf(1.0, total_states))
	metric("stuck_events", stuck_events)
	metric("stuck_seconds", stuck_seconds)
	metric("walk_back_samples", walk_backs)
	var net_fires: int = BotPinNet.fires - net0[0]
	var bot_min: float = (BotPinNet.bot_ticks - net0[1]) / (60.0 * Engine.physics_ticks_per_second)
	print("PIN_NET fires %d in %.1f bot-minutes: %.2f per 10 bot-minutes (spec: at most 1)" % [net_fires, bot_min, 10.0 * net_fires / maxf(bot_min, 0.01)])
	metric("pin_net_fires", net_fires)
	metric("pin_net_fires_per_10_bot_min", 10.0 * net_fires / maxf(bot_min, 0.01))
	# bot contract B8: bots moved on unseen after 5 s stuck (a stuck bug the sim would otherwise count shows here)
	metric("unseen_recoveries", units.reduce(func(n: int, u: Node) -> int: return n + (brain_of(u).recoveries if is_instance_valid(u) and brain_of(u) else 0), 0))
	metric("out_of_bounds_samples", out_of_bounds)
	metric("sim_speedup_x", t_end / maxf(0.01, wall))
	print("MATCH " + JSON.stringify({"seed": rng_seed, "scenario": scenario, "duration": t_end, "winner": winner,
		"tickets": [gm.blue_tickets, gm.red_tickets], "kills": [kills[0], kills[1]], "flips": flips.size(), "tickets_log": tickets_log, "map": def.id, "arc": arc}))
	var wagon_line := Comeback.sim_line(main_node) # "" unless wagon= is given (tests/suites/wagon_sim.gd)
	if wagon_line != "":
		print(wagon_line)

	# ---------- health checks every match must pass ----------
	check("the match ends by tickets, not by the %d-minute cap or the %d-minute sim stop (no stalemate)" % [int(MatchArc.TIME_CAP_SECONDS / 60.0), int(max_minutes)], winner >= 0 and not arc.time_cap, "%.0f s played" % t_end)
	check("nobody left the map, fell through the floor or went NaN", out_of_bounds == 0 and bad_numbers == 0, "%d out-of-bounds samples, %d NaN" % [out_of_bounds, bad_numbers])
	check("fights happened: at least 10 kills in the match", kills[0] + kills[1] >= 10, "%d kills" % (kills[0] + kills[1]))
	check("both teams fired and both teams scored hits", shots[0] > 50 and shots[1] > 50 and hit_n[0] > 10 and hit_n[1] > 10, "shots %s hits %s" % [str(shots), str(hit_n)])
	check("every flag changed hands at least once (the map gets played end to end)", fl.all(func(f): return flips.any(func(e): return e[1] == f.point_id)), str(flips.map(func(e): return e[1]).size()) + " flips")
	check("no bot stands stuck for 8 s on its way to a flag", stuck_events == 0, "%d stuck samples (%.0f s)" % [stuck_events, stuck_seconds])
	between("the match lasts 4 to 12 minutes (roadmap red flags: faster = bleed too harsh, slower = stalemates)", t_end / 60.0, 4.0, 12.0, " min")
	check("tickets never went negative and always add up", gm.blue_tickets >= 0 and gm.red_tickets >= 0)
	between("bots start fights at a sane distance (median 5 - 25 m)", percentile(ed, 0.5), 5.0, 25.0, " m")

func _instrument(u: BaseCharacter) -> void:
	var team: int = u.team
	u.health_component.damage_taken.connect(func(amount, is_head, attacker):
		if not first_dmg.has(u):
			first_dmg[u] = now()
		if attacker is BaseCharacter and amount >= 12.0:
			var a: BaseCharacter = attacker
			hit_n[a.team] += 1
			head_n[a.team] += int(is_head)
			hit_dist.append(a.global_position.distance_to(u.global_position)))
	u.health_component.health_changed.connect(func(cur, mx):
		if cur >= mx:
			first_dmg.erase(u))
	u.health_component.died.connect(func(killer):
		deaths[team] += 1
		death_times.append([team, now()])
		death_zone[team][0 if u.global_position.x < -16.0 else (2 if u.global_position.x > 16.0 else 1)] += 1
		if first_dmg.has(u):
			ttk.append(now() - first_dmg[u])
			first_dmg.erase(u)
		if killer is BaseCharacter:
			kills[(killer as BaseCharacter).team] += 1
			kill_dist.append((killer as BaseCharacter).global_position.distance_to(u.global_position)))
	for w in u.weapons:
		w.shot_fired.connect(func(_b): shots[team] += 1)
