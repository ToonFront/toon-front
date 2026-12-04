extends "res://tests/lib/net_case.gd"
# Squad orders and the scripted commander (scripts/command/).
#   (no argument)   the quick part: the order data, obedience (check A), stickiness and cost of the commander, the
#                   player's order wheel, the HUD line, the minimap marker, the touch button, no wheel online
#   -- check=b      check B, the commander is worth having: seeded bot matches on the Cove, one side commanded and
#                   the other not, the same seeds with the sides swapped (seeds=N -> 2N matches, 4 at a time).
#                   The bar is B_WIN_SHARE, 30 of 48. tests/run_all.sh plays seeds=24 (48 matches), in the full suite
#                   only (not --quick, about 40 minutes). False-fail line (binomial, P(wins < 30 of 48)): a build whose
#                   true share is 75 % fails 1.8 % of the time, 70 % fails 10 %; a useless commander (50 %) passes 5.6 %.
#                   At 24 matches the two seed halves of one build read 12 and 19 of 24 (feature botwire, variant D):
#                   24 matches cannot tell two variants apart.

const S := BotBrain.State
const K := SquadOrder.Kind
## Check B's bar: 30 of 48 matches (15 of 24 before; 0.6 of 24 rounded up to the same 15)
const B_WIN_SHARE: float = 0.625

func run() -> void:
	if str(arg("check", "")) == "b":
		_uncommanded_is_the_old_game()
		await _check_b()
		return
	_order_data()
	await _check_a()
	await _plans()
	await _live_commanders()
	await _wheel_and_hud()
	await _touch_button()
	await _roles()
	SquadCommand.mode_override = ""

# ---- helpers ---------------------------------------------------------------------------------

const PARK := Vector3(55.0, 0.05, 30.0)
const PARK_WEST := Vector3(-55.0, 0.05, 30.0)
const NEAR_BASE: Array[Vector3] = [Vector3(-46.0, 0.05, 3.0), Vector3(-50.0, 0.05, 8.0), Vector3(-55.0, 0.05, 10.0), Vector3(-55.0, 0.05, 4.0)]

func command() -> SquadCommand:
	return main_node.get_node_or_null("SquadCommand") as SquadCommand

# Parks every unit in a far corner with its brain off and the flags frozen: a check wakes exactly whom it needs
func park_all(corner: Vector3 = PARK) -> void:
	var i := 0
	for c in characters():
		c.set_physics_process(false)
		var brain := brain_of(c)
		if brain:
			brain.order = null
			brain.set_physics_process(false)
		if c.health_component.is_dead:
			c.health_component.reset()
			c.reset_for_respawn()
		c.health_component.max_hp = 100.0
		c.health_component.reset()
		c.collision_layer = BaseCharacter.TEAM_LAYER[c.team]
		place(c, corner + Vector3(0, 0, -i * 1.5))
		i += 1
	for f in flags():
		f.set_process(false)
	await frames(3)

func wake(c: BaseCharacter, at: Vector3, order: SquadOrder = null) -> BotBrain:
	place(c, at)
	var brain := brain_of(c)
	brain.reset()
	brain.order = order
	brain.set_physics_process(true)
	return brain

func own(point_id: String, flag_owner: CapturePoint.OwnerTeam) -> void:
	var f := flag(point_id)
	f.current_owner = flag_owner
	f.capture_progress = 100.0 if flag_owner == CapturePoint.OwnerTeam.BLUE else (-100.0 if flag_owner == CapturePoint.OwnerTeam.RED else 0.0)

func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

func out_of_combat(brain: BotBrain) -> bool:
	return brain.current_state in [S.DECIDE_GOAL, S.NAVIGATE, S.HOLD_ZONE]

# ---- the order set ---------------------------------------------------------------------------

func _order_data() -> void:
	var round_trip := true
	for kind in K.values():
		var order := SquadOrder.make(kind, 2, 7)
		var by_dict := SquadOrder.from_dict(JSON.parse_string(JSON.stringify(order.to_dict())))
		var by_bytes := SquadOrder.from_bytes(order.to_bytes())
		round_trip = round_trip and SquadOrder.same(order, by_dict) and SquadOrder.same(order, by_bytes) and by_dict.kind == kind and by_bytes.flag == 2 and by_bytes.unit == 7
	check("the order set is HOLD, PUSH, FLANK, FOLLOW, DEFEND, TAKE_FLAG and NONE; an order is a kind, a flag index and a unit id, and survives JSON and 3 bytes",
		round_trip and K.size() == 7 and SquadOrder.make(K.DEFEND, 1).to_bytes().size() == 3 and SquadOrder.from_dict({"kind": "defend", "flag": 1}).kind == K.DEFEND)
	check("no order and NONE are the same order; an unknown kind reads as NONE; orders differ by kind, flag or unit",
		SquadOrder.same(null, SquadOrder.make(K.NONE)) and SquadOrder.from_dict({"kind": "dance"}).kind == K.NONE and SquadOrder.from_bytes(PackedByteArray([99, 0, 0])).kind == K.NONE
		and not SquadOrder.same(SquadOrder.make(K.DEFEND, 0), SquadOrder.make(K.DEFEND, 1)) and not SquadOrder.same(SquadOrder.make(K.FOLLOW, -1, 1), SquadOrder.make(K.FOLLOW, -1, 2))
		and not SquadOrder.same(SquadOrder.make(K.PUSH), null))

# ---- check A: obedience ------------------------------------------------------------------------

func _check_a() -> void:
	SquadCommand.mode_override = "off" # nobody commands: every order below is this check's own
	await boot(71)
	var cmd := command()
	var blues: Array = team_units(BaseCharacter.Team.BLUE).filter(func(c): return not c is Player)
	var reds: Array = team_units(BaseCharacter.Team.RED)
	var alpha := flag("alpha")
	var bravo := flag("bravo")
	var charlie := flag("charlie")
	var zone := CapturePoint.CAPTURE_RADIUS + 1.5
	check("commander=off: the match has its chain of command but no commander, and no bot has an order",
		cmd != null and cmd.commanders.is_empty() and cmd.mode == "off" and characters().all(func(c): return brain_of(c) == null or brain_of(c).order == null))
	await sim_seconds(1.0) # the navigation map is up
	await park_all()

	# NONE is today's choice: the same seed, the same bot, the same place gives the same flag and the same route
	var picks: Array = []
	for variant in 3:
		await park_all()
		seed(9000) # (a woken bot rolls its zone spot)
		var chooser := wake(blues[0], NEAR_BASE[0], [null, SquadOrder.make(K.NONE), null][variant])
		chooser.flag_bias.clear()
		seed(9001)
		if variant == 2:
			chooser.evaluate_and_pick_flag() # the old code path, called directly
		else:
			await frames(1)
		picks.append([chooser.target_flag, chooser._route.duplicate(), chooser.current_state, randi()])
	check("NONE reproduces today's choice: with no order, and with the order NONE, the bot picks the flag and the route its own evaluate_and_pick_flag picks, and draws the same random numbers",
		picks[0] == picks[2] and picks[1] == picks[2] and picks[2][0] != null, "%s / %s / %s" % [str(picks[0]), str(picks[1]), str(picks[2])])

	# DEFEND, and the control: the same bot at the same flag without the order walks away
	for with_order: bool in [false, true]:
		await park_all()
		own("alpha", CapturePoint.OwnerTeam.BLUE)
		own("bravo", CapturePoint.OwnerTeam.NEUTRAL)
		own("charlie", CapturePoint.OwnerTeam.NEUTRAL)
		var guard: BaseCharacter = blues[0]
		var brain := wake(guard, NEAR_BASE[0] if with_order else alpha.global_position + Vector3(2.0, 0.0, 2.0), SquadOrder.make(K.DEFEND, 0) if with_order else null)
		var foe: BaseCharacter = reds[0]
		var arrived_at := -1.0
		var first_arrival := -1.0
		var deaths := 0
		var was_dead := false
		var counted := 0
		var inside := 0
		var fought := 0
		var foe_hp_low := 100.0
		var foe_killers: Array = [] # who landed the attacker's fatal blow (the died signal's attacker)
		if with_order:
			foe.health_component.died.connect(func(killer: Node) -> void: foe_killers.append(killer))
		for i in int(40.0 * 60.0):
			await physics_frame
			var t := i / 60.0
			var dist := flat(guard.global_position, alpha.global_position)
			if arrived_at < 0.0 and dist <= CapturePoint.CAPTURE_RADIUS:
				arrived_at = t
				first_arrival = t if first_arrival < 0.0 else first_arrival
			deaths += int(guard.health_component.is_dead and not was_dead)
			was_dead = guard.health_component.is_dead
			if with_order and i == 12 * 60:
				# an attacker comes for the flag: the defender has to fight it and go back to its post
				foe.health_component.max_hp = 60.0
				wake(foe, Vector3(-10.0, 0.05, -26.0), SquadOrder.make(K.TAKE_FLAG, 0))
				foe.health_component.reset()
				if arg("plant", "") == "nofight":
					brain.set_physics_process(false) # planted fault: a defender that does nothing when the attacker comes
			if guard.health_component.is_dead:
				arrived_at = -1.0 # (a respawn starts a new life: it counts again from its arrival)
				continue
			fought += int(brain.current_state == S.COMBAT)
			foe_hp_low = minf(foe_hp_low, foe.health_component.current_hp)
			if arrived_at >= 0.0 and out_of_combat(brain):
				counted += 1
				inside += int(dist <= zone)
			if not with_order and t >= 15.0:
				break
		var share := inside / maxf(1.0, counted)
		if with_order:
			metric("defend_share_in_zone", share)
			metric("defend_arrival_s", first_arrival)
			check("DEFEND: the bot is inside the flag's zone (7.5 m + 1.5 m) for at least 90 %% of its living, out-of-combat time after it arrives", arrived_at >= 0.0 and counted > 600 and share >= 0.9,
				"%.1f %% of %.0f s, arrived after %.1f s, died %d time(s)" % [share * 100.0, counted / 60.0, first_arrival, deaths])
			# Main's ruling (2026-12-03): a fight WON faster than the time bar is still a defence. Old bar: fought > 30 frames
			# and the attacker hurt. New: (fought > 30 frames OR the DEFENDER landed the attacker's KO) and the attacker hurt.
			# A KO by a third unit does not count (died's attacker must be the guard).
			var guard_ko: bool = foe_killers.has(guard)
			check("a bot under DEFEND still fights what it sees: it went into combat with the attacker and hurt it (over 30 frames in combat, or it KO'd the attacker itself)", (fought > 30 or guard_ko) and foe_hp_low < 60.0,
				"%d frames in combat, the attacker down to %.0f hp of 60; KO by the defender %s (%d KO, by a third unit: %s)" % [fought, foe_hp_low, str(guard_ko), foe_killers.size(), str(foe_killers.any(func(k): return k != guard))])
		else:
			check("the control bites: the same bot at the same flag WITHOUT the order leaves it (under 50 %% of the time in the zone)", counted > 300 and share < 0.5, "%.1f %% of %.0f s" % [share * 100.0, counted / 60.0])

	# FOLLOW, TAKE_FLAG, PUSH and HOLD side by side on a quiet map: five Crimsons, everybody else parked in the west
	await park_all(PARK_WEST)
	own("alpha", CapturePoint.OwnerTeam.NEUTRAL)
	own("bravo", CapturePoint.OwnerTeam.NEUTRAL)
	own("charlie", CapturePoint.OwnerTeam.RED)
	var leader: BaseCharacter = reds[0]
	var follower: BaseCharacter = reds[1]
	var taker: BaseCharacter = reds[2]
	var pusher: BaseCharacter = reds[3]
	var holder: BaseCharacter = reds[4]
	var leader_brain := wake(leader, Vector3(46.0, 0.05, 3.0), SquadOrder.make(K.TAKE_FLAG, 1))
	var follow_brain := wake(follower, Vector3(50.0, 0.05, 8.0), SquadOrder.make(K.FOLLOW, -1, cmd.id_of(leader)))
	var take_brain := wake(taker, Vector3(55.0, 0.05, 10.0), SquadOrder.make(K.TAKE_FLAG, 0))
	var push_brain := wake(pusher, Vector3(55.0, 0.05, 4.0), SquadOrder.make(K.PUSH))
	var hold_at := Vector3(5.0, 0.05, -27.0)
	var hold_brain := wake(holder, hold_at, SquadOrder.make(K.HOLD)) # no flag of its team within 25 m: it holds where it stands
	var joined := false
	var follow_counted := 0
	var follow_near := 0
	var worst_gap := 0.0
	var take_reached := -1.0
	var push_target: CapturePoint = null
	var hold_drift := 0.0
	for i in int(45.0 * 60.0):
		await physics_frame
		var t := i / 60.0
		if i == 18 * 60:
			leader_brain.order = SquadOrder.make(K.TAKE_FLAG, 2) # the leader turns round: the follower turns with it
		if i == 60:
			push_target = push_brain.target_flag
		var gap := flat(follower.global_position, leader.global_position)
		joined = joined or gap <= OrderGoal.FOLLOW_START
		if joined and out_of_combat(follow_brain) and t < 34.0:
			follow_counted += 1
			follow_near += int(gap <= 8.0)
			worst_gap = maxf(worst_gap, gap)
		if take_reached < 0.0 and flat(taker.global_position, alpha.global_position) < CapturePoint.CAPTURE_RADIUS and take_brain.current_state == S.HOLD_ZONE:
			take_reached = t
		if t < 8.0:
			hold_drift = maxf(hold_drift, flat(holder.global_position, hold_at))
		if take_reached >= 0.0 and t >= 34.0:
			break
	var follow_share := follow_near / maxf(1.0, follow_counted)
	metric("follow_share_within_8m", follow_share)
	metric("follow_worst_gap_m", worst_gap)
	metric("take_flag_reach_s", take_reached)
	check("FOLLOW: after it first arrives the bot is within 8 m of its leader for at least 90 %% of the time (the leader walks to B, turns and walks back to C)",
		joined and follow_counted > 900 and follow_share >= 0.9, "%.1f %% of %.0f s, widest gap %.1f m" % [follow_share * 100.0, follow_counted / 60.0, worst_gap])
	check("TAKE_FLAG: the bot reaches the zone of the flag it was named (A, the far one) and holds there", take_reached > 0.0 and take_brain.target_flag == alpha, "after %.1f s" % take_reached)
	check("PUSH: the bot goes for the nearest flag its team does not hold (B; C is its own)", push_target == bravo, str(push_target.point_id if push_target else "-"))
	check("HOLD with no flag of its team near: the bot stays where it stands (under 1.5 m of drift in 8 s) and stands guard", hold_drift < 1.5 and hold_brain.current_state == S.HOLD_ZONE, "%.2f m" % hold_drift)

	# FLANK: one Crimson from its own side to A, down a side lane
	await park_all(PARK_WEST)
	var flanker: BaseCharacter = reds[0]
	var flank_brain := wake(flanker, Vector3(55.0, 0.05, 4.0), SquadOrder.make(K.FLANK, 0))
	var flank_reached := -1.0
	var flank_lane := 0.0
	var lane_z := MapRegistry.active().flank_lane_z
	for i in int(45.0 * 60.0):
		await physics_frame
		flank_lane = maxf(flank_lane, absf(flanker.global_position.z))
		if flat(flanker.global_position, alpha.global_position) < CapturePoint.CAPTURE_RADIUS and flank_brain.current_state == S.HOLD_ZONE:
			flank_reached = i / 60.0
			break
	metric("flank_reach_s", flank_reached)
	check("FLANK: the bot reaches its flag down a side lane (it gets within 6 m of the lane at z = +/-%.0f on the way)" % lane_z, flank_reached > 0.0 and flank_lane >= lane_z - OrderGoal.LANE_NEAR,
		"after %.1f s, farthest out z = %.1f" % [flank_reached, flank_lane])

	# HOLD near a held flag goes to it; and under an order the bot still fights, and still retreats to bandage
	await park_all()
	own("bravo", CapturePoint.OwnerTeam.RED)
	hold_brain = wake(holder, Vector3(-17.0, 0.05, 6.0), SquadOrder.make(K.HOLD)) # 17 m from B, which is its team's now
	await sim_seconds(0.2)
	var held_flag := hold_brain.target_flag
	await park_all()
	# D20: a role bot fights in its home band (RoleBot), so the soldier is a bot whose band holds the 14 m of this lane
	var in_band: Array = blues.filter(func(c: BaseCharacter) -> bool:
		var band: Vector2 = RoleBot._home(c)
		return band == Vector2.ZERO or (band.x <= 14.0 and 14.0 <= band.y))
	var soldier: BaseCharacter = in_band[0] if not in_band.is_empty() else blues[0]
	var soldier_brain := wake(soldier, Vector3(-8.0, 0.05, -28.0), SquadOrder.make(K.HOLD))
	soldier.rotation.y = -PI / 2.0 # facing +X, along the open lane
	var target: BaseCharacter = reds[0]
	place(target, Vector3(6.0, 0.05, -28.0))
	target.health_component.max_hp = 1.0e5
	target.health_component.reset()
	var in_combat_after := -1.0
	for i in 180:
		await physics_frame
		if in_combat_after < 0.0 and soldier_brain.current_state == S.COMBAT:
			in_combat_after = i / 60.0
	var hurt: float = 1.0e5 - target.health_component.current_hp
	soldier.health_component.current_hp = 20.0
	soldier.bandage_cooldown_timer = 0.0
	await frames(3)
	var retreats := soldier_brain.current_state == S.RETREAT_BANDAGE and soldier.bandage_ticks_remaining > 0
	check("HOLD within 25 m of a flag its team holds: the bot holds at that flag", held_flag == bravo, str(held_flag.point_id if held_flag else "-"))
	check("under an order the bot (%s, its band holds 14 m) still fights what it sees (in combat within 1 s, the enemy hurt) and still breaks off to bandage when it is hurt" % str(RoleBot._home(soldier)),
		in_combat_after >= 0.0 and in_combat_after < 1.0 and hurt > 20.0 and retreats, "combat after %.2f s, %.0f damage dealt, retreat %s" % [in_combat_after, hurt, str(retreats)])
	await unboot()

# ---- NONE is the game before the commanders, as a whole process -------------------------------------

# commander=off: nobody gives an order. The first minute of seeds 1 and 2 must be the minute recorded on the tree
# before the commanders existed (tests/net_offline_baseline.json, one_minute_uncommanded).
func _uncommanded_is_the_old_game() -> void:
	var f := FileAccess.open("res://tests/net_offline_baseline.json", FileAccess.READ)
	var base: Dictionary = JSON.parse_string(f.get_as_text()) if f else {}
	if not check("the offline baseline has the uncommanded minutes", base.has("one_minute_uncommanded") and base.one_minute_uncommanded.size() >= 2):
		return
	for key: String in base.one_minute_uncommanded:
		var want: Dictionary = base.one_minute_uncommanded[key]
		var out: Array = []
		OS.execute(OS.get_executable_path(), ["--headless", "--fixed-fps", "60", "--path", ProjectSettings.globalize_path("res://"), "--script",
			"res://tests/suites/sim_match.gd", "--", "seed=%d" % want.seed, "scenario=bots", "max_minutes=1", "map=cove", "commander=off"], out, true)
		var got = null
		for line in str(out[0]).split("\n"):
			if line.begins_with("MATCH "):
				got = JSON.parse_string(line.substr(6))
		check("commander=off, %s: with no orders the first minute is the minute of the game before the commanders (tickets, kills, flag flips, the ticket curve)" % key.replace("_", " "),
			got != null and got.tickets == want.tickets and got.kills == want.kills and got.flips == want.flips and got.tickets_log == want.tickets_log, "%s vs %s" % [str(got), str(want)])

# ---- check B ---------------------------------------------------------------------------------

# One sim_match process a match (the existing sim harness, as fast as the CPU allows), `jobs` at a time
func _check_b() -> void:
	var seeds: int = arg("seeds", 6)
	var jobs: int = arg("jobs", 4)
	timeout_sec = 300.0 + seeds * 2 * 300.0 / maxf(1.0, jobs) # a match takes up to about 300 s of wall time under load
	net_setup("commander-b")
	var todo: Array = []
	for rng_seed in range(1, seeds + 1):
		for side: String in ["blue", "red"]:
			todo.append({"seed": rng_seed, "side": side})
	var running: Array = []
	var done: Array = []
	while not todo.is_empty() or not running.is_empty():
		while running.size() < jobs and not todo.is_empty():
			var job: Dictionary = todo.pop_front()
			job["proc"] = spawn_program("match_%s_%d" % [job.side, job.seed], [OS.get_executable_path(), "--headless", "--fixed-fps", "60", "--path", ProjectSettings.globalize_path("res://"),
				"--script", "res://tests/suites/sim_match.gd", "--", "seed=%d" % job.seed, "scenario=bots", "map=cove", "commander=%s" % job.side])
			running.append(job)
		await wall_wait(1.0)
		for job: Dictionary in running.duplicate():
			if not alive(job.proc):
				running.erase(job)
				done.append(job)
	var wins := 0
	var played := 0
	var margin := 0.0
	var lines: Array = []
	for job: Dictionary in done:
		var result = null
		var f := FileAccess.open(job.proc.log, FileAccess.READ)
		while f and not f.eof_reached():
			var line := f.get_line()
			if line.begins_with("MATCH "):
				result = JSON.parse_string(line.substr(6))
		if result == null:
			lines.append("%s seed %d: no result" % [job.side, job.seed])
			continue
		played += 1
		var commanded_won: bool = (job.side == "blue" and result.winner == 1) or (job.side == "red" and result.winner == 0)
		wins += int(commanded_won)
		margin += (result.tickets[0] - result.tickets[1]) * (1.0 if job.side == "blue" else -1.0)
		lines.append("%s %d: %s %d-%d in %.0f s" % [job.side, job.seed, "won" if commanded_won else "LOST", result.tickets[0], result.tickets[1], result.duration])
	lines.sort()
	print("INFO  commanded side, seed: result, tickets blue-red: " + "; ".join(lines))
	check_logs_clean() # (a script error in a match would make it a match without the commander)
	var share := wins / maxf(1.0, played)
	metric("commanded_win_share", share)
	metric("matches", played)
	metric("commanded_ticket_margin_mean", margin / maxf(1.0, played))
	check("all %d matches of check B were played to the end" % (seeds * 2), played == seeds * 2 and seeds * 2 >= 12, "%d played" % played)
	var bar := ceili(B_WIN_SHARE * seeds * 2)
	check("a commanded team beats an uncommanded one in at least %d of %d seeded matches on the Cove (seeds 1-%d, each side commanded once)" % [bar, seeds * 2, seeds],
		wins >= bar, "%d of %d won (%.0f %%)" % [wins, played, share * 100.0])

# ---- the scripted commander's plan ---------------------------------------------------------------

func kinds_of(plan: Dictionary, kind: SquadOrder.Kind, flag_index: int = -2) -> Array:
	var done := resolved(plan)
	return done.keys().filter(func(id): return done[id].kind == kind and (flag_index == -2 or done[id].flag == flag_index))

# What each bot of a plan sets out to do: a Cook that follows a mate who takes a flag takes it with that mate (orders
# map to roles, scripts/roles/role_orders.gd)
func resolved(plan: Dictionary) -> Dictionary:
	var done := {}
	for id in plan:
		var lead: SquadOrder = plan.get(plan[id].unit, null) if plan[id].kind == K.FOLLOW else null
		done[id] = lead if lead and lead.kind == K.TAKE_FLAG else plan[id]
	return done

# The plan is a pure reading of the map: units are stood where a situation needs them, nobody moves
func _plans() -> void:
	SquadCommand.mode_override = "both"
	await boot(72)
	var cmd := command()
	await sim_seconds(0.5)
	await park_all()
	var blues: Array = team_units(BaseCharacter.Team.BLUE).filter(func(c): return not c is Player)
	var reds: Array = team_units(BaseCharacter.Team.RED)
	var commander: ScriptedCommander = cmd.commanders[BaseCharacter.Team.BLUE]
	var squad: Array = blues.map(func(c): return [cmd.id_of(c), c, brain_of(c)])
	var far_away := func() -> void:
		commander.forget() # no standing orders: each situation is planned from a clean slate
		for i in reds.size():
			place(reds[i], Vector3(60.0 + i * 3.0, 0.05, 20.0))
		for i in blues.size():
			place(blues[i], NEAR_BASE[i])
		place(player(), Vector3(-60.0, 0.05, 26.0))
	check("default: a scripted commander for each team, and unit ids are the spawn order (the player 0, the Bluejackets 1-4, the Crimsons 5-9)",
		cmd.mode == "both" and cmd.commanders.size() == 2 and cmd.id_of(player()) == 0 and blues.all(func(c): return cmd.id_of(c) >= 1 and cmd.id_of(c) <= 4)
		and reds.all(func(c): return cmd.id_of(c) >= 5) and cmd.unit(cmd.id_of(reds[2])) == reds[2] and cmd.unit(99) == null)

	# a threatened flag keeps one defender, the rest go for one objective together
	far_away.call()
	own("alpha", CapturePoint.OwnerTeam.BLUE)
	own("bravo", CapturePoint.OwnerTeam.NEUTRAL)
	own("charlie", CapturePoint.OwnerTeam.NEUTRAL)
	place(reds[0], Vector3(-13.0, 0.05, -8.0)) # 15 m from A
	var plan := commander._plan(squad)
	var defenders := kinds_of(plan, K.DEFEND, 0)
	var nearest: BaseCharacter = blues[0]
	for c: BaseCharacter in blues:
		if flat(c.global_position, flag("alpha").global_position) < flat(nearest.global_position, flag("alpha").global_position):
			nearest = c
	var sappers := blues.filter(func(c): return Roles.is_role(c, &"sapper")) # orders map to roles: Sappers hold (scripts/roles/)
	nearest = sappers[0] if not sappers.is_empty() else nearest
	check("an enemy 15 m from a flag the team holds: exactly one bot defends it, the Sapper (else the one nearest to it); the other three take one flag together (B, the nearer open one)",
		defenders.size() == 1 and defenders[0] == cmd.id_of(nearest) and kinds_of(plan, K.TAKE_FLAG, 1).size() == 3 and commander.objective == 1 and commander.stance == "attack", str(plan.values().map(func(o): return o.to_dict())))
	place(reds[0], Vector3(60.0, 0.05, 20.0))
	plan = commander._plan(squad)
	check("no threat: nobody is left behind, all four go for the objective", kinds_of(plan, K.DEFEND).is_empty() and kinds_of(plan, K.TAKE_FLAG, 1).size() == 4)

	# the direct route is contested: one of the squad goes down a side lane
	place(reds[1], Vector3(0.0, 3.85, 8.0)) # two defenders at B
	place(reds[2], Vector3(2.0, 3.85, 6.0))
	plan = commander._plan(squad)
	check("two defenders at the objective (the direct route is contested): one attacker is sent down a side lane (FLANK), the others still go straight", commander.stance == "flank"
		and kinds_of(plan, K.FLANK, 1).size() == ScriptedCommander.FLANKERS and kinds_of(plan, K.TAKE_FLAG, 1).size() == 4 - ScriptedCommander.FLANKERS,
		str(plan.values().map(func(o): return o.to_dict())))

	# the flag that most improves the bleed, not the nearest one
	far_away.call()
	own("alpha", CapturePoint.OwnerTeam.RED)
	own("bravo", CapturePoint.OwnerTeam.RED)
	own("charlie", CapturePoint.OwnerTeam.NEUTRAL)
	for i in blues.size():
		place(blues[i], Vector3(20.0 + i * 2.0, 0.05, -27.0)) # 20 m from C, 40 m from B
	commander.objective = -1
	plan = commander._plan(squad)
	check("the enemy holds two flags and bleeds the team: the squad goes for one of those (it stops the bleed), not for the neutral flag beside it", commander.objective in [0, 1] and kinds_of(plan, K.TAKE_FLAG, 2).is_empty(),
		"objective %d" % commander.objective)

	# outnumbered at the objective: regroup at the nearest flag held
	far_away.call()
	own("alpha", CapturePoint.OwnerTeam.BLUE)
	own("bravo", CapturePoint.OwnerTeam.RED)
	own("charlie", CapturePoint.OwnerTeam.RED)
	place(reds[0], Vector3(0.0, 3.85, 8.0))
	place(reds[1], Vector3(2.0, 3.85, 6.0))
	place(reds[2], Vector3(28.0, 0.05, -10.0))
	place(reds[3], Vector3(30.0, 0.05, -8.0))
	place(blues[0], Vector3(-17.0, 0.05, 6.0))
	for i in range(1, blues.size()):
		(blues[i] as BaseCharacter).health_component.is_dead = true
	commander.objective = -1
	plan = commander._plan(squad)
	check("one attacker up against two defenders at each open flag: the squad regroups, all four are sent to the flag the team holds", commander.stance == "regroup" and kinds_of(plan, K.DEFEND, 0).size() == 4,
		"%s %s" % [commander.stance, str(plan.values().map(func(o): return o.to_dict()))])
	for i in blues.size():
		(blues[i] as BaseCharacter).health_component.is_dead = false
		place(blues[i], Vector3(-17.0 - i * 2.0, 0.05, 6.0))
	plan = commander._plan(squad)
	check("with the squad up again (four against two) it attacks", commander.stance in ["attack", "flank"] and kinds_of(plan, K.DEFEND).is_empty(), commander.stance)

	# every flag held: guard them
	far_away.call()
	own("bravo", CapturePoint.OwnerTeam.BLUE)
	own("charlie", CapturePoint.OwnerTeam.BLUE)
	plan = commander._plan(squad)
	check("every flag held: the whole squad guards the front flag together (C, nearest the enemy's camp)", commander.stance == "guard" and kinds_of(plan, K.DEFEND, 2).size() == 4,
		str(plan.values().map(func(o): return o.to_dict())))
	for c: BaseCharacter in reds:
		c.health_component.is_dead = false

	# a bot on its way to a flag is not called back
	far_away.call()
	own("alpha", CapturePoint.OwnerTeam.BLUE)
	own("bravo", CapturePoint.OwnerTeam.RED)
	own("charlie", CapturePoint.OwnerTeam.RED)
	for i in blues.size():
		commander.orders[cmd.id_of(blues[i])] = SquadOrder.make(K.TAKE_FLAG, 1) if i < 2 else null
	place(blues[0], Vector3(-17.0, 0.05, 6.0))
	place(blues[1], Vector3(-15.0, 0.05, 6.0))
	for i in 4:
		place(reds[i], Vector3(cos(i * 1.5) * 3.0, 3.85, 6.0 + sin(i * 1.5) * 3.0)) # four defenders at B
	(blues[3] as BaseCharacter).health_component.is_dead = true
	plan = commander._plan(squad)
	check("two bots are on their way to B, one more is up at the camp and one is down, four enemies hold B: the two keep going (nobody is marched out and called back), the others wait at the flag the team holds",
		commander.stance == "regroup" and plan[cmd.id_of(blues[0])].kind == K.TAKE_FLAG and plan[cmd.id_of(blues[1])].kind == K.TAKE_FLAG and kinds_of(plan, K.DEFEND, 0).size() == 2,
		"%s %s" % [commander.stance, str(plan.values().map(func(o): return o.to_dict()))])
	(blues[3] as BaseCharacter).health_component.is_dead = false
	plan = commander._plan(squad)
	check("... and when the one that was down is up again, the two that waited go as the next wave (four against four)", resolved(plan).values().all(func(o): return o.kind in [K.TAKE_FLAG, K.FLANK] and o.flag == 1),
		"%s %s" % [commander.stance, str(plan.values().map(func(o): return o.to_dict()))])

	# a lost home flag comes before the objective beyond it (feature botwire probe: a squad walked past it to B for minutes)
	far_away.call()
	for point_id: String in ["alpha", "bravo", "charlie"]:
		own(point_id, CapturePoint.OwnerTeam.RED)
	commander.objective = 1
	plan = commander._plan(squad)
	check("the objective is B and the enemy takes A, the flag on the way from the camp: the next objective is A (the keep margin does not hold B over a nearer flag)",
		commander.objective == 0 and kinds_of(plan, K.TAKE_FLAG, 0).size() + kinds_of(plan, K.FLANK, 0).size() == 4, "objective %d %s" % [commander.objective, str(plan.values().map(func(o): return o.to_dict()))])

	# the threat rule reaches bots under a standing order (feature botwire probe: 14 of 17 home flags lost undefended fell
	# while every living bot marched to B)
	far_away.call()
	own("alpha", CapturePoint.OwnerTeam.BLUE)
	own("bravo", CapturePoint.OwnerTeam.RED)
	own("charlie", CapturePoint.OwnerTeam.RED)
	commander.objective = 1
	commander.clock = 100.0
	var home_at: Vector3 = flag("alpha").global_position
	var b_at: Vector3 = flag("bravo").global_position
	var across := Vector3(b_at.z - home_at.z, 0.0, home_at.x - b_at.x).normalized()
	for i in blues.size():
		commander.orders[cmd.id_of(blues[i])] = SquadOrder.make(K.TAKE_FLAG, 1)
		place(blues[i], b_at + across * (i * 2.0 - 3.0))
	place(reds[0], home_at + across * 15.0) # 15 m from A, on the far side from B
	var guard: BaseCharacter = sappers[0] if not sappers.is_empty() else null
	if guard == null:
		guard = blues[0]
		for c: BaseCharacter in blues:
			if flat(c.global_position, home_at) < flat(guard.global_position, home_at):
				guard = c
	var guard_id := cmd.id_of(guard)
	plan = commander._plan(squad)
	var marchers: Array = blues.filter(func(c): return c != guard).map(func(c): return cmd.id_of(c))
	check("all four march to B under standing orders and an enemy comes 15 m from the home flag A: exactly one turns to defend A at once, the Sapper (else the one nearest A); the other three keep their orders for B",
		kinds_of(plan, K.DEFEND, 0) == [guard_id] and marchers.all(func(id): return plan[id].kind == K.TAKE_FLAG and plan[id].flag == 1),
		"A-B %.0f m %s" % [flat(home_at, b_at), str(plan.values().map(func(o): return o.to_dict()))])
	commander.orders[guard_id] = plan[guard_id] # as think gives it
	place(reds[0], Vector3(60.0, 0.05, 20.0))
	commander.clock += ScriptedCommander.GUARD_SECONDS - 4.0
	plan = commander._plan(squad)
	var held_on: bool = plan[guard_id].kind == K.DEFEND and plan[guard_id].flag == 0
	commander.clock += 5.0
	plan = commander._plan(squad)
	var back: SquadOrder = resolved(plan)[guard_id]
	check("the enemy leaves A: its defender stays on A until no enemy has been near for %.0f s (no flip-flop), then joins the attack on B" % ScriptedCommander.GUARD_SECONDS,
		held_on and back.kind in [K.TAKE_FLAG, K.FLANK] and back.flag == 1, "held %s, then %s" % [held_on, str(back.to_dict())])
	await unboot()

# ---- two commanders in a live match --------------------------------------------------------------

func _live_commanders() -> void:
	SquadCommand.mode_override = "both"
	await boot(73)
	await replace_player_with_bot()
	var cmd := command()
	var blue: ScriptedCommander = cmd.commanders[BaseCharacter.Team.BLUE]
	var red: ScriptedCommander = cmd.commanders[BaseCharacter.Team.RED]
	var same_frame := 0
	var ordered_after := -1.0
	var think_times := {0: [], 1: []}
	var last := [blue.thinks, red.thinks]
	var first_orders: int = characters().filter(func(c): return brain_of(c) != null and brain_of(c).order != null and brain_of(c).order.kind != K.NONE).size()
	var seconds := 60.0
	for i in int(seconds * 60.0):
		await physics_frame
		var thought := [blue.thinks != last[0], red.thinks != last[1]]
		same_frame += int(thought[0] and thought[1])
		for team in 2:
			if thought[team]:
				think_times[team].append(gm.match_time)
		last = [blue.thinks, red.thinks]
		if ordered_after < 0.0 and characters().all(func(c): return brain_of(c) != null and brain_of(c).order != null and brain_of(c).order.kind != K.NONE):
			ordered_after = gm.match_time
	var gaps: Array = []
	for team in 2:
		for k in range(1, think_times[team].size()):
			gaps.append(think_times[team][k] - think_times[team][k - 1])
	gaps.sort()
	var limits := ScriptedCommander.THINK_LIMITS
	check("both commanders think every 2 to 4 s (the map's own interval, inside those limits), and never in the same frame", same_frame == 0 and gaps.size() > 30 and gaps[0] >= limits.x - 0.01 and gaps.back() <= limits.y + 0.02
		and blue.think_seconds.x >= limits.x and blue.think_seconds.y <= limits.y and blue.think_seconds == red.think_seconds,
		"%d + %d thinks in %.0f s, gaps %.2f..%.2f s, %d shared frames" % [blue.thinks, red.thinks, seconds, gaps[0] if not gaps.is_empty() else 0.0, gaps.back() if not gaps.is_empty() else 0.0, same_frame])
	check("the nine bots on the field at the start have their orders in the first frames; a bot that joins later (the test's fifth Bluejacket) has one by the next think",
		first_orders == 9 and ordered_after >= 0.0 and ordered_after <= ScriptedCommander.THINK_LIMITS.y + 0.1, "%d at once, all ten after %.2f s" % [first_orders, ordered_after])
	# sticky: no bot gets a different order within 6 s, unless the flag its order named changed owner
	var shortest := INF
	var forced := 0
	var changes := 0
	for commander: ScriptedCommander in [blue, red]:
		var last_change := {}
		for change: Array in commander.changes:
			changes += 1
			if last_change.has(change[1]):
				if change[3] != "":
					forced += 1
				else:
					shortest = minf(shortest, change[0] - last_change[change[1]])
			last_change[change[1]] = change[0]
	metric("order_changes_per_bot_minute", changes / 10.0 / (seconds / 60.0))
	metric("order_min_seconds_between_changes", shortest)
	check("orders are sticky: no living bot got a different order within %.0f s of its last one, except when the flag it named changed owner (a bot that fell gets the order for its next life at once)" % ScriptedCommander.STICKY_SECONDS,
		changes >= 10 and shortest >= ScriptedCommander.STICKY_SECONDS, "%d changes in %.0f s (%d of them early: a flag changed owner, or the bot had fallen), shortest gap otherwise %.1f s" % [changes, seconds, forced, shortest])
	var cost := cmd.cost_ms_per_frame()
	metric("commander_ms_per_frame", cost)
	metric("commander_ms_per_think", cmd.spent_usec / 1000.0 / maxf(1.0, blue.thinks + red.thinks))
	check("both commanders together cost under 0.05 ms a physics frame (the server's budget is 0.25 vCPU a match: 4 ms a frame)", cost < 0.05,
		"%.4f ms a frame over %d frames, %.3f ms a think" % [cost, cmd.frames, cmd.spent_usec / 1000.0 / maxf(1.0, blue.thinks + red.thinks)])
	await unboot()
	# the switch
	for mode: String in ["blue", "red"]:
		SquadCommand.mode_override = mode
		await boot(74)
		await sim_seconds(1.0)
		var team: int = BaseCharacter.Team.BLUE if mode == "blue" else BaseCharacter.Team.RED
		var led := team_units(team).filter(func(c): return brain_of(c) != null)
		var unled := team_units(1 - team).filter(func(c): return brain_of(c) != null)
		check("commander=%s: only that team has a commander and only its bots have orders" % mode, command().commanders.keys() == [team]
			and led.all(func(c): return brain_of(c).order != null and brain_of(c).order.kind != K.NONE) and unled.all(func(c): return brain_of(c).order == null))
		await unboot()

# ---- the player's order wheel, the HUD line, the minimap marker ------------------------------------

func key(code: Key, pressed: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = pressed
	Input.parse_input_event(ev)

func mouse_move(relative: Vector2) -> void:
	var ev := InputEventMouseMotion.new()
	ev.relative = relative
	Input.parse_input_event(ev)

func finger(index: int, at: Vector2, pressed: bool) -> void:
	var ev := InputEventScreenTouch.new()
	ev.index = index
	ev.position = at
	ev.pressed = pressed
	Input.parse_input_event(ev)

func drag(index: int, at: Vector2) -> void:
	var ev := InputEventScreenDrag.new()
	ev.index = index
	ev.position = at
	Input.parse_input_event(ev)

func squad_orders(team: BaseCharacter.Team) -> Array:
	return team_units(team).filter(func(c): return brain_of(c) != null).map(func(c): return brain_of(c).order)

func all_are(orders: Array, kind: SquadOrder.Kind, flag_index: int = -1, unit_id: int = -1) -> bool:
	return orders.size() == 4 and orders.all(func(o): return o != null and o.kind == kind and o.flag == flag_index and o.unit == unit_id)

func pick(wheel: OrderWheel, choice: int) -> void:
	wheel.open()
	wheel.point(OrderWheel.segment_direction(choice) * 80.0)
	wheel.release()

func _wheel_and_hud() -> void:
	SquadCommand.mode_override = ""
	await boot(75)
	var cmd := command()
	var hud: HUD = main_node.get_node("HUD")
	var wheel := hud.get_node_or_null("OrderWheel") as OrderWheel
	var line := hud.get_node_or_null("SquadLine") as Label
	var minimap := (main_node.get_node("FeelLayer") as FeelLayer).minimap
	var p := player()
	var blue_team := BaseCharacter.Team.BLUE
	if not check("offline: the HUD has the order wheel (closed) and the squad line, and the input map has the action on the C key", wheel != null and line != null and not wheel.is_open and not wheel.visible
			and InputMap.has_action("squad_orders") and cmd.wheel == wheel):
		return
	p.force_mouse_focus = true
	await sim_seconds(1.0)
	check("at the start the squad is on Auto: the line says so, the scripted commander leads the four Bluejackets, the minimap marks nothing",
		line.text == "[C] Squad: Auto" and line.visible and minimap.ordered_flag == null and squad_orders(blue_team).all(func(o): return o != null and o.kind != K.NONE), line.text)
	var picks: Array = []
	wheel.picked.connect(func(choice: int) -> void: picks.append(choice))

	# the key opens it within a frame; the game goes on; the look moves the pointer, not the view
	var clock: float = gm.match_time
	key(KEY_C, true)
	await frames(1)
	var open_in_one := wheel.is_open and wheel.visible
	await frames(30)
	check("holding C opens the wheel within one frame, and the game does not pause (the match clock runs on)", open_in_one and not paused and gm.match_time - clock > 0.45, "open %s, clock +%.2f s" % [str(open_in_one), gm.match_time - clock])
	check("the wheel is drawn round the middle of the screen (its rectangle is the whole 1280 x 720 canvas) and fits on it", wheel.get_global_rect().is_equal_approx(Rect2(0, 0, 1280, 720)) and OrderWheel.RADIUS * 2.0 < 720.0 * 0.6,
		str(wheel.get_global_rect()))
	var yaw := p.rotation.y
	mouse_move(Vector2(60.0, 0.0))
	await frames(2)
	check("while it is open the look input moves the wheel's pointer and not the view; a move to the right is on Push", wheel.pointer.is_equal_approx(Vector2(60.0, 0.0)) and p.rotation.y == yaw and wheel.selected() == OrderWheel.Choice.PUSH,
		"pointer %s, segment %d" % [wheel.pointer, wheel.selected()])
	key(KEY_C, false)
	await frames(2)
	var not_held := flags().filter(func(f): return f.current_owner != CapturePoint.OwnerTeam.BLUE)
	not_held.sort_custom(func(a, b): return flat(a.global_position, p.global_position) < flat(b.global_position, p.global_position))
	check("letting go confirms: the wheel closes, all four Bluejacket bots get PUSH, no Crimson does, the line reads \"Squad: Push\" and the minimap marks the nearest flag not held",
		not wheel.is_open and not wheel.visible and picks == [OrderWheel.Choice.PUSH] and all_are(squad_orders(blue_team), K.PUSH) and not squad_orders(BaseCharacter.Team.RED).any(func(o): return o != null and o.kind == K.PUSH)
		and line.text == "[C] Squad: Push" and minimap.ordered_flag == not_held[0], "%s, marked %s" % [line.text, str(minimap.ordered_flag)])
	mouse_move(Vector2(60.0, 0.0))
	await frames(2)
	check("with the wheel closed the mouse turns the view again", p.rotation.y != yaw)

	# every segment
	var where := OrderWheel.LABELS.size() == 7
	for choice in OrderWheel.LABELS.size():
		where = where and OrderWheel.segment_at(OrderWheel.segment_direction(choice) * 80.0) == choice
	check("the wheel has seven segments (Auto, Follow me, Push, Flank, Defend, Take, Hold) and a dead zone in the middle", where and OrderWheel.segment_at(Vector2(5.0, 5.0)) == -1
		and OrderWheel.LABELS == ["Auto", "Follow me", "Push", "Flank", "Defend", "Take", "Hold"])
	pick(wheel, OrderWheel.Choice.FOLLOW_ME)
	check("Follow me: the four bots FOLLOW the player's unit; no flag is marked", all_are(squad_orders(blue_team), K.FOLLOW, -1, cmd.id_of(p)) and line.text == "[C] Squad: Follow me" and cmd.marked_flag() == null, line.text)
	var nearest_any := flags()
	nearest_any.sort_custom(func(a, b): return flat(a.global_position, p.global_position) < flat(b.global_position, p.global_position))
	var index_of := func(f: CapturePoint) -> int: return flags().find(f)
	pick(wheel, OrderWheel.Choice.DEFEND)
	await frames(2)
	check("Defend: the four bots DEFEND the flag nearest the player; the line names it and the minimap marks it", all_are(squad_orders(blue_team), K.DEFEND, index_of.call(nearest_any[0]))
		and line.text == "[C] Squad: Defend %s" % nearest_any[0].short_name and minimap.ordered_flag == nearest_any[0], line.text)
	pick(wheel, OrderWheel.Choice.FLANK)
	check("Flank: the four bots FLANK the nearest flag not held", all_are(squad_orders(blue_team), K.FLANK, index_of.call(not_held[0])) and line.text == "[C] Squad: Flank %s" % not_held[0].short_name, line.text)
	var far_flag: CapturePoint = flag("charlie")
	p.rotation.y = yaw_towards(p.global_position, far_flag.global_position)
	await frames(2)
	pick(wheel, OrderWheel.Choice.TAKE)
	await frames(2)
	check("Take: the four bots TAKE_FLAG the flag in the crosshair's direction (the player looks at C, the far one)", all_are(squad_orders(blue_team), K.TAKE_FLAG, index_of.call(far_flag))
		and line.text == "[C] Squad: Take C" and minimap.ordered_flag == far_flag, line.text)
	p.rotation.y = yaw_towards(p.global_position, p.global_position + Vector3(-10.0, 0.0, 0.0)) # looking at no flag
	await frames(2)
	pick(wheel, OrderWheel.Choice.TAKE)
	check("Take while looking at no flag: the nearest flag not held", all_are(squad_orders(blue_team), K.TAKE_FLAG, index_of.call(not_held[0])), line.text)
	pick(wheel, OrderWheel.Choice.HOLD)
	await frames(2)
	check("Hold: the four bots HOLD", all_are(squad_orders(blue_team), K.HOLD) and line.text == "[C] Squad: Hold" and minimap.ordered_flag == null, line.text)

	# the player's order stands against the scripted commander until Auto
	var blue: ScriptedCommander = cmd.commanders[blue_team]
	var red: ScriptedCommander = cmd.commanders[BaseCharacter.Team.RED]
	var thinks := [blue.thinks, red.thinks]
	await sim_seconds(10.0)
	check("a player order overrides the scripted commander for the own team: 10 s on the four bots still HOLD and the Bluejacket commander has not thought; the Crimson one has",
		all_are(squad_orders(blue_team), K.HOLD) and blue.thinks == thinks[0] and red.thinks >= thinks[1] + 2, "blue thinks +%d, red +%d" % [blue.thinks - thinks[0], red.thinks - thinks[1]])
	pick(wheel, OrderWheel.Choice.AUTO)
	await frames(3)
	var back := team_units(blue_team).filter(func(c): return brain_of(c) != null).all(func(c): return brain_of(c).order != null and brain_of(c).order == blue.orders.get(cmd.id_of(c)) and brain_of(c).order.kind != K.HOLD)
	check("Auto gives the squad back: within 3 frames the commander has thought and every bot carries its order; the line reads Auto", back and blue.thinks == thinks[0] + 1 and line.text == "[C] Squad: Auto" and minimap.ordered_flag == null, line.text)

	# a tap repeats the last order; a long press with no pointing does nothing
	pick(wheel, OrderWheel.Choice.DEFEND)
	pick(wheel, OrderWheel.Choice.AUTO)
	pick(wheel, OrderWheel.Choice.DEFEND)
	var before := picks.size()
	pick(wheel, OrderWheel.Choice.AUTO)
	wheel.last_choice = OrderWheel.Choice.DEFEND
	before = picks.size()
	key(KEY_C, true)
	await frames(6)
	key(KEY_C, false)
	await frames(2)
	var tapped: bool = picks.size() == before + 1 and picks.back() == OrderWheel.Choice.DEFEND and all_are(squad_orders(blue_team), K.DEFEND, index_of.call(nearest_any[0]))
	before = picks.size()
	key(KEY_C, true)
	await frames(40)
	key(KEY_C, false)
	await frames(2)
	check("a short tap of the key (0.1 s) repeats the last order; a long press (0.67 s) with no pointing changes nothing", tapped and picks.size() == before and cmd.player_choice == OrderWheel.Choice.DEFEND,
		"tap %s, picks after the long press %d (was %d)" % [str(tapped), picks.size(), before])

	# the line: the HUD's own font size and colour, on screen, clear of the health block and the minimap
	var view := Rect2(0, 0, 1280, 720)
	var line_rect := line.get_global_rect()
	var ascii := true
	for i in line.text.length():
		ascii = ascii and line.text.unicode_at(i) < 128
	check("the squad line uses the weapon label's font size and colour, is one short line, sits on screen and covers neither the health block nor the minimap",
		line.get_theme_font_size("font_size") == hud.weapon_label.get_theme_font_size("font_size") and line.get_theme_color("font_color") == hud.weapon_label.get_theme_color("font_color")
		and view.encloses(line_rect) and not line_rect.intersects((hud.get_node("BottomLeft") as Control).get_global_rect()) and not line_rect.intersects(minimap.get_global_rect())
		and line.text.length() <= 28 and ascii and line.mouse_filter == Control.MOUSE_FILTER_IGNORE and wheel.mouse_filter == Control.MOUSE_FILTER_IGNORE, "%s at %s" % [line.text, line_rect])
	check("the minimap's order marker is drawn in the player's own arrow colour, outside the flag's rings", Minimap.order_marker_radius() > Minimap.FLAG_RADIUS + 5.0 and Minimap.ORDER_COLOR == Color(1.0, 0.95, 0.55))
	pick(wheel, OrderWheel.Choice.AUTO)

# ---- the touch button ------------------------------------------------------------------------------

func _touch_button() -> void:
	var cmd := command()
	var wheel := cmd.wheel
	var touch: TouchControls = main_node.get_node("TouchControls")
	var line: Label = cmd.hud_line
	finger(0, Vector2(200.0, 500.0), true) # the first finger shows the touch layer
	await frames(2)
	finger(0, Vector2(200.0, 500.0), false)
	await frames(2)
	if not check("on touch the layer has an ORD button", touch.active and touch.controls.has(&"orders") and TouchControls.LABELS[&"orders"] == "ORD"):
		return
	var centre: Vector2 = touch.controls[&"orders"]["centre"]
	var radius: float = touch.controls[&"orders"]["radius"]
	var canvas := Rect2(Vector2.ZERO, root.get_visible_rect().size)
	var clear := true
	for other: StringName in touch.controls:
		if other != &"orders":
			clear = clear and centre.distance_to(touch.controls[other]["centre"]) >= radius + (touch.controls[other]["radius"] as float)
	var hud: HUD = main_node.get_node("HUD")
	var box := Rect2(centre - Vector2(radius, radius), Vector2(radius, radius) * 2.0)
	check("the ORD button is inside the safe area (by the edge margin), in the lower half, as large as the other buttons, and touches no other button, the ammo readout or the ability bars",
		canvas.grow(-TouchControls.EDGE_MARGIN).encloses(box) and centre.y > canvas.size.y * 0.5 and is_equal_approx(radius, touch.controls[&"reload"]["radius"]) and clear
		and not box.intersects((hud.get_node("BottomRight") as Control).get_global_rect()) and not box.intersects((hud.get_node("BottomCenter") as Control).get_global_rect()),
		"centre %s radius %.0f on %s" % [centre, radius, canvas.size])
	var picks: Array = []
	wheel.picked.connect(func(choice: int) -> void: picks.append(choice))
	finger(3, centre, true)
	await frames(2)
	var opened := wheel.is_open and touch.held_by(3) == &"orders"
	var toward := OrderWheel.segment_direction(OrderWheel.Choice.FOLLOW_ME) * 70.0
	drag(3, centre + toward * 0.5)
	await frames(1)
	drag(3, centre + toward)
	await frames(2)
	var pointed := wheel.pointer.is_equal_approx(toward) and wheel.selected() == OrderWheel.Choice.FOLLOW_ME
	var yaw := player().rotation.y
	finger(3, centre + toward, false)
	await frames(2)
	check("the ORD button works the wheel with one thumb: press opens it, the drag from the button points, the lift confirms (Follow me), and the view did not turn",
		opened and pointed and picks == [OrderWheel.Choice.FOLLOW_ME] and not wheel.is_open and all_are(squad_orders(BaseCharacter.Team.BLUE), K.FOLLOW, -1, cmd.id_of(player())) and player().rotation.y == yaw,
		"opened %s, pointed %s, picks %s" % [str(opened), str(pointed), str(picks)])
	await frames(2)
	check("on touch the squad line names the touch button, not the key", line.text == "[ORD] Squad: Follow me", line.text)
	finger(4, centre, true)
	await frames(3)
	finger(4, centre, false)
	await frames(2)
	check("a tap on ORD repeats the last order", picks == [OrderWheel.Choice.FOLLOW_ME, OrderWheel.Choice.FOLLOW_ME], str(picks))
	await unboot()

# ---- who has a wheel, who has commanders ----------------------------------------------------------------

func _roles() -> void:
	SquadCommand.mode_override = ""
	for role: GameManager.NetRole in [GameManager.NetRole.CLIENT, GameManager.NetRole.SERVER]:
		paused = false
		seed(76)
		main_node = load(MAIN_SCENE).instantiate()
		(main_node.get_node("GameManager") as GameManager).net_role = role
		root.add_child(main_node)
		gm = main_node.get_node("GameManager")
		await frames(5)
		var hud: HUD = main_node.get_node("HUD")
		var touch: TouchControls = main_node.get_node("TouchControls")
		if role == GameManager.NetRole.CLIENT:
			finger(0, Vector2(200.0, 500.0), true)
			await frames(2)
			finger(0, Vector2(200.0, 500.0), false)
			key(KEY_C, true)
			await frames(3)
			var wheels := main_node.find_children("*", "OrderWheel", true, false) + root.find_children("OrderWheel", "", true, false)
			check("an online client has no chain of command, no order wheel, no squad line and no ORD button, and the C key opens nothing (orders are not in the protocol)",
				command() == null and hud.get_node_or_null("OrderWheel") == null and hud.get_node_or_null("SquadLine") == null and wheels.is_empty()
				and touch.active and not touch.controls.has(&"orders") and touch.orders == null and touch.controls.size() == TouchControls.BUTTONS.size() - 1)
			key(KEY_C, false)
			await frames(2)
			var mouse := InputEventMouseButton.new() # a real mouse button: the touch layer steps back
			mouse.button_index = MOUSE_BUTTON_MIDDLE
			mouse.pressed = true
			Input.parse_input_event(mouse)
			await frames(2)
		else:
			await sim_seconds(1.0)
			var cmd := command()
			check("the match server has both scripted commanders and no wheel: after a second all ten bots have an order",
				cmd != null and cmd.commanders.size() == 2 and cmd.wheel == null and hud.get_node_or_null("OrderWheel") == null and characters().size() == 10
				and characters().all(func(c): return brain_of(c).order != null and brain_of(c).order.kind != K.NONE))
		await unboot()
