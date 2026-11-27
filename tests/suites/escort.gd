extends "res://tests/lib/test_case.gd"
# Escort (GAME_DESIGN 10, Featured; part of M15 pulled before gate POP by D22, 2026-11-23): the unit checks of the mode
# on the Cove. Units are frozen (their own logic off) and placed by hand, so each rule is measured alone: the registry,
# the setup, the push speeds, the contest, the rollback and its floor, the checkpoint time, the route, the round
# switch, the forward respawn, the early end of round 2, the winner rule and the packet. The bots and whole matches
# are escort_sim's.
#   -- part=all|registry|rules|rounds|overtime|net|bots|setup|menu   (default all)
#
# The mode is looked up at run time (load by path), so on a build without it the suite still runs and fails.

const MODES_PATH := "res://scripts/modes/match_modes.gd"
const MODE_PATH := "res://scripts/modes/escort_mode.gd"
const NET_PATH := "res://scripts/modes/escort_net.gd"
const MAP := &"cove"
const T := BaseCharacter.Team

var MM = null # MatchModes (untyped: called by name)
var EM = null # the EscortMode script, or null on a build without it
var EN = null # the EscortNet script

func run() -> void:
	timeout_sec = float(arg("timeout", 600.0))
	var part: String = arg("part", "all")
	MM = load(MODES_PATH)
	EM = load(MODE_PATH) if ResourceLoader.exists(MODE_PATH) else null
	EN = load(NET_PATH) if ResourceLoader.exists(NET_PATH) else null
	if part in ["all", "registry"]:
		registry()
	if EM == null:
		check("the escort mode exists (scripts/modes/escort_mode.gd)", false, "not on this build: every rule below is unchecked")
		return
	if part in ["all", "rules"]:
		await rules()
	if part in ["all", "rounds"]:
		await rounds()
	if part in ["all", "overtime"]:
		await overtime()
	if part in ["all", "net"]:
		winner_rule()
		await packet()
	if part in ["all", "bots"]:
		await bots()
	if part in ["all", "setup"]:
		await setup_play()
	if part in ["all", "menu"]:
		await role_menu()

# ---- helpers ---------------------------------------------------------------------------------

func boot_escort(rng_seed: int) -> void:
	MM.reset()
	MapRegistry.reset()
	NetBoot.options["mode"] = "escort"
	await boot(rng_seed)
	await frames(3)

func mode():
	return gm.get("mode") if gm else null

func is_escort() -> bool:
	var m = mode()
	return m != null and m.call("id") == &"escort"

## Units stand still (their own logic and their brains off); the flags keep running, so the mode's own freeze is tested
func freeze_units() -> void:
	for c in characters():
		c.set_physics_process(false)
		var brain := brain_of(c)
		if brain:
			brain.set_physics_process(false)
	await frames(2)

## Every unit to the camp farther from the cart: nobody in reach of it
func park_all() -> void:
	var cart: Node3D = mode().get("cart")
	var west: Vector3 = gm.base_position(T.BLUE)
	var east: Vector3 = gm.base_position(T.RED)
	var far := west if cart.global_position.distance_to(west) > cart.global_position.distance_to(east) else east
	var i := 0
	for c: BaseCharacter in characters():
		place(c, far + Vector3(float(i % 5) * 1.2 - 2.4, 0.5, float(i / 5) * 1.5 - 0.75))
		i += 1

## A unit of `team` stands beside the cart, `side` metres to its left (negative: right), `along` metres back
func beside_cart(unit: BaseCharacter, side: float, along: float = 0.0) -> void:
	var m = mode()
	var route = m.get("route")
	var at: float = maxf(0.0, float(m.get("s")) - along)
	place(unit, route.call("at", at) + route.call("side_at", at) * side + Vector3(0.0, 0.5, 0.0))

func units_of(team: int) -> Array:
	return characters().filter(func(c: BaseCharacter) -> bool: return c.team == team and not c.health_component.is_dead)

func skip_setup() -> void:
	var m = mode()
	m.set("phase_time", float(m.get("SETUP_S")) + 1.0)
	await frames(2)

## Pushes with `n` attackers for `seconds` and returns the metres the cart moved
func push_for(n: int, seconds: float, defenders: int = 0) -> float:
	var m = mode()
	park_all()
	var atk: Array = units_of(int(m.get("attackers")))
	var dfn: Array = units_of(1 - int(m.get("attackers")))
	for i in n:
		beside_cart(atk[i], 1.6 if i % 2 == 0 else -1.6, 0.0)
	for i in defenders:
		beside_cart(dfn[i], 1.6 if i % 2 == 1 else -1.6, -1.5)
	await frames(1)
	var before: float = m.get("s")
	await sim_seconds(seconds)
	return float(m.get("s")) - before

# ---- the registry --------------------------------------------------------------------------------

func registry() -> void:
	var featured: Variant = MM.get("FEATURED")
	var cove := MapRegistry.get_def(MAP)
	check("Escort is a Featured mode: listed in FEATURED, not in ORDER (the Quick and public list stays conquest, tdm, koth)",
		featured is Array and (featured as Array).has(&"escort") and MM.ids() == [&"conquest", &"tdm", &"koth"],
		"ORDER %s, FEATURED %s" % [str(MM.ids()), str(featured)])
	check("Escort plays on the Cove only (one Small map), and the Cove still opens on conquest",
		MM.maps_for(&"escort") == [MAP] and MM.modes_of(cove)[0] == &"conquest",
		"maps %s; the Cove's modes %s" % [str(MM.maps_for(&"escort")), str(MM.modes_of(cove))])

# ---- the push rules ---------------------------------------------------------------------------------

func rules() -> void:
	await boot_escort(5)
	var m = mode()
	check("mode=escort plays Escort on the Cove", is_escort() and MapRegistry.active().id == MAP,
		"mode %s on %s" % [m.call("id") if m else &"none", MapRegistry.active().id])
	if not is_escort():
		for label in ["setup", "one cart, no team carts", "push speeds", "contest", "rollback", "checkpoint time", "rollback floor", "route", "tickets and flags"]:
			check("escort rule: " + label, false, "no escort mode on this build")
		await unboot()
		return
	await sim_seconds(2.0)
	var carts := get_nodes_in_group("mule_carts").filter(func(c: Node) -> bool: return is_instance_valid(c) and not c.is_queued_for_deletion())
	check("one cart on the field: the escort cart; the team carts and kegs are gone", carts.size() == 1 and carts[0] == m.get("cart"),
		"%d carts" % carts.size())
	await freeze_units()
	park_all()
	var route = m.get("route")
	check("setup: the cart stands and the clock does not run for the first %.0f s" % float(m.get("SETUP_S")),
		int(m.get("phase")) == 0 and is_zero_approx(float(m.get("s"))) and is_equal_approx(float(m.get("clock")), float(m.get("CLOCK_START"))),
		"phase %d, s %.2f, clock %.1f" % [m.get("phase"), m.get("s"), m.get("clock")])
	# a blue unit on flag A while the clock is stopped: the flags are frozen in escort
	var a_flag: CapturePoint = flags()[0]
	place(units_of(0)[0], a_flag.global_position + Vector3(0.0, 0.5, 0.0))
	await skip_setup()
	await sim_seconds(6.0)
	check("the flags are only checkpoints: a unit alone on one for 6 s takes nothing, and the tickets stay at %d" % int(m.call("tickets", MapRegistry.active())),
		a_flag.current_owner == CapturePoint.OwnerTeam.NEUTRAL and is_zero_approx(a_flag.capture_progress) and gm.blue_tickets == gm.red_tickets
		and gm.blue_tickets == int(m.call("tickets", MapRegistry.active())), "owner %d, progress %.1f, tickets %d/%d" % [a_flag.current_owner, a_flag.capture_progress, gm.blue_tickets, gm.red_tickets])
	var speeds: Array = m.get("PUSH_SPEEDS")
	var got := []
	for n in [1, 2, 3]:
		got.append(await push_for(n, 2.0) / 2.0)
	check("push: the cart moves %.2f / %.2f / %.2f m/s with 1 / 2 / 3 attackers in reach (+/- 0.03)" % [speeds[0], speeds[1], speeds[2]],
		absf(got[0] - speeds[0]) <= 0.03 and absf(got[1] - speeds[1]) <= 0.03 and absf(got[2] - speeds[2]) <= 0.03,
		"%.3f / %.3f / %.3f" % got)
	var contested := await push_for(3, 1.5, 1)
	check("contest: one defender in reach stops three attackers (the cart does not move)", absf(contested) < 0.001, "%.3f m" % contested)
	park_all()
	var before: float = m.get("s")
	await sim_seconds(float(m.get("ROLLBACK_AFTER")) - 1.0)
	var held := float(m.get("s")) - before
	await sim_seconds(3.0)
	var back := float(m.get("s")) - before
	check("rollback: left alone the cart waits %.0f s, then rolls back %.1f m/s" % [float(m.get("ROLLBACK_AFTER")), float(m.get("ROLLBACK_SPEED"))],
		absf(held) < 0.001 and back < 0.0 and absf(-back - 2.0 * float(m.get("ROLLBACK_SPEED"))) <= 0.1, "held %.3f m, then %.3f m in 3 s" % [held, back])
	# the first checkpoint
	var cps: Array = m.get("checkpoints")
	m.set("s", float(cps[0]) - 0.3)
	var clock_before: float = m.get("clock")
	await push_for(3, 1.0)
	var gained := float(m.get("clock")) - clock_before
	check("checkpoint: passing flag A adds %.0f s to the clock" % float(m.get("CHECKPOINT_BONUS")),
		int(m.get("passed")) == 1 and absf(gained - (float(m.get("CHECKPOINT_BONUS")) - 1.0)) <= 0.1, "passed %d, clock %+.2f s in 1 s" % [m.get("passed"), gained])
	park_all()
	await sim_seconds(float(m.get("ROLLBACK_AFTER")) + 6.0)
	check("rollback floor: the cart never rolls back behind the last checkpoint passed", float(m.get("s")) >= float(cps[0]) - 0.001,
		"s %.2f, checkpoint %.2f" % [m.get("s"), cps[0]])
	# the route: the cart stands on it at every distance
	var worst := 0.0
	var worst_yaw := 0.0
	var cart: Node3D = m.get("cart")
	var x := 0.0
	while x < float(route.call("length")) - 0.25: # (the end itself delivers: rounds() checks it)
		m.set("s", x)
		m.set("passed", 0)
		await frames(1)
		worst = maxf(worst, float(route.call("off_route", cart.global_position)))
		worst_yaw = maxf(worst_yaw, absf(angle_difference(cart.rotation.y, float(route.call("yaw_at", float(m.get("s")))))))
		x += 0.5
	check("the cart never leaves its route: off the route at most 0.05 m and turned at most 1 deg from it, every 0.5 m of %.0f m" % float(route.call("length")),
		worst <= 0.05 and rad_to_deg(worst_yaw) <= 1.0, "%.3f m, %.2f deg" % [worst, rad_to_deg(worst_yaw)])
	await unboot()

# ---- rounds, respawn, the end --------------------------------------------------------------------------

## The forward spawn after B (design note 10:10, 2026-11-24): a passed checkpoint counts as a held flag, so an attacker
## that dies after B comes back at a forward point near B: on the route, on the attackers' side of B and within 12 m of
## it, 20 m or more from the defenders' camp (the siege rule), and out of the defenders' camp's sight (a head-height ray
## from the camp to it meets the world). It prints which spawn decided it.
const FORWARD_NEAR_B := 12.0
const FORWARD_FROM_CAMP := 20.0

func _forward_after_b(m, route, cps: Array) -> void:
	var label := "after B an attacker comes back at the forward point: on the route, 0-%.0f m behind B, %.0f m or more from the defenders' camp, out of its sight" % [FORWARD_NEAR_B, FORWARD_FROM_CAMP]
	m.set("s", float(cps[1]) + 1.0)
	await push_for(1, 0.2)
	var atk: Array = units_of(int(m.get("attackers")))
	var unit: BaseCharacter = atk[atk.size() - 1]
	unit.health_component.take_damage(unit.health_component.current_hp + 1000.0, false, null)
	var waited := 0.0
	while unit.health_component.is_dead and waited < 20.0:
		await sim_seconds(0.5)
		waited += 0.5
	var pos := unit.global_position
	var s_at: float = route.call("nearest_s", pos)
	var off: float = route.call("off_route", pos)
	var camp: Vector3 = gm.base_position(1 - int(m.get("attackers")))
	var own: Vector3 = gm.base_position(int(m.get("attackers")))
	var to_camp := Vector2(pos.x - camp.x, pos.z - camp.z).length()
	var head := Vector3(0.0, 1.6, 0.0)
	var query := PhysicsRayQueryParameters3D.create(camp + head, Vector3(pos.x, camp.y, pos.z) + head, 1)
	var seen: bool = unit.get_world_3d().direct_space_state.intersect_ray(query).is_empty()
	var behind := float(cps[1]) - s_at
	var spawn := "the forward point"
	if Vector2(pos.x - own.x, pos.z - own.z).length() <= 8.0:
		spawn = "the attackers' camp"
	elif off > 2.0:
		spawn = "off the route (a flag or elsewhere)"
	print("ESCORT forward spawn after B: %s, route s %.1f (B %.1f, %.1f m behind it), %.1f m off the route, %.1f m from the defenders' camp, seen from it %s, %.1f s dead" % [
		spawn, s_at, float(cps[1]), behind, off, to_camp, str(seen), waited])
	check(label, not unit.health_component.is_dead and off <= 2.0 and behind >= -0.5 and behind <= FORWARD_NEAR_B and to_camp >= FORWARD_FROM_CAMP and not seen,
		"%s: %.1f m behind B, %.1f m off the route, %.1f m from the defenders' camp, seen %s" % [spawn, behind, off, to_camp, str(seen)])
	unit.set_physics_process(false)

func rounds() -> void:
	await boot_escort(7)
	var m = mode()
	if not is_escort():
		for label in ["delivery ends round 1", "the round switch", "forward respawn", "round 2 ends once decided"]:
			check("escort rounds: " + label, false, "no escort mode on this build")
		await unboot()
		return
	await freeze_units()
	await skip_setup()
	var route = m.get("route")
	var cps: Array = m.get("checkpoints")
	# the forward respawn: after flag A, an attacker comes back 10 m behind it
	m.set("s", float(cps[0]) + 1.0)
	await push_for(1, 0.2)
	var blue: BaseCharacter = units_of(0)[1]
	blue.health_component.take_damage(blue.health_component.current_hp + 1000.0, false, null)
	var waited := 0.0
	while blue.health_component.is_dead and waited < 20.0:
		await sim_seconds(0.5)
		waited += 0.5
	var spot: Vector3 = route.call("at", maxf(0.0, float(cps[0]) - float(m.get("RESPAWN_BEHIND"))))
	var off := Vector2(blue.global_position.x - spot.x, blue.global_position.z - spot.z).length()
	check("an attacker comes back %.0f m behind the last checkpoint passed (within 2 m of the route there)" % float(m.get("RESPAWN_BEHIND")),
		not blue.health_component.is_dead and off <= 2.0, "%.1f m from it after %.1f s" % [off, waited])
	blue.set_physics_process(false)
	await _forward_after_b(m, route, cps)
	# delivery ends round 1; Red attacks the mirror route from its own camp
	m.set("s", float(route.call("length")) - 0.3)
	m.set("passed", 2)
	await push_for(2, 1.0)
	var results: Array = m.get("results")
	var r_route = m.get("route")
	var home := true
	for c: BaseCharacter in characters():
		if not c.health_component.is_dead and Vector2(c.global_position.x - gm.base_position(c.team).x, c.global_position.z - gm.base_position(c.team).z).length() > 6.0:
			home = false
	check("delivery ends round 1 (done, its time kept); round 2: Red attacks the mirror route from s 0 in setup, the clock back at its start",
		bool(results[0].get("done", false)) and float(results[0].get("time", 0.0)) > 0.0 and int(m.get("round_index")) == 1 and int(m.get("attackers")) == 1
		and is_zero_approx(float(m.get("s"))) and int(m.get("phase")) == 0 and float(r_route.points[0].x) > 0.0
		and is_equal_approx(float(m.get("clock")), float(m.get("CLOCK_START"))), "results %s, round %d, attackers %d, s %.2f, phase %d" % [str(results), m.get("round_index"), m.get("attackers"), m.get("s"), m.get("phase")])
	check("the round switch sends every living unit home to its camp", home)
	await unboot()

	# round 2 ends as soon as it is decided: Blue did not deliver, Red passes Blue's distance
	await boot_escort(9)
	m = mode()
	await freeze_units()
	await skip_setup()
	m.set("s", 20.0)
	m.set("clock", 0.05)
	await push_for(0, 0.5)
	var r1_best: float = (m.get("results") as Array)[0].get("best", -1.0)
	await skip_setup()
	m.set("s", r1_best - 0.2)
	await push_for(2, 1.0)
	check("time out ends round 1 without delivery; in round 2 Red wins the moment it passes Blue's furthest point (%.1f m)" % r1_best,
		absf(r1_best - 20.0) <= 0.05 and gm.is_game_over and not gm.winner_is_blue and gm.blue_tickets == 0 and int(m.get("winner")) == 1,
		"over %s, blue won %s, tickets %d/%d, winner %d" % [gm.is_game_over, gm.winner_is_blue, gm.blue_tickets, gm.red_tickets, m.get("winner")])
	await unboot()

# ---- the capped overtime (design note 10:12, 2026-11-24) ------------------------------------------------
# GAME_DESIGN principle 10 and 7.x ("the flag is in play"), the payload genre's rule: at 0 on the clock the attack goes on
# while a living attacker touches the cart (stands within PUSH_REACH of its axis); it ends when none does, or after the
# overtime cap (30 s an attack). The cause is on screen (the clock shows OVERTIME). Each case prints the branch that
# decided it: "push" (the clock still runs), "overtime" (at 0, an attacker on the cart), "attack over (<why>)".
const MATCH_CEILING_S := 20.0 * 60.0 # the Featured row's top (GAME_DESIGN 10)

func _branch(m, round_before: int) -> String:
	if int(m.get("round_index")) != round_before or int(m.get("phase")) != 1:
		var r: Dictionary = (m.get("results") as Array)[round_before]
		return "attack over (%s)" % str(r.get("end", "no end reason on this build"))
	return "overtime" if float(m.get("clock")) <= 0.0 else "push"

func overtime() -> void:
	await boot_escort(13)
	var m = mode()
	var labels := ["clock at 0 with an attacker on the cart", "the cap ends the overtime", "the attacker steps off", "the ceiling"]
	if not is_escort():
		for label in labels:
			check("escort overtime: " + label, false, "no escort mode on this build")
		await unboot()
		return
	var cap = m.get("OVERTIME_CAP")
	var cap_s: float = float(cap) if cap != null else 0.0
	# the ceiling, from the constants: two attacks of setup + every second the clock can give + the overtime cap
	var ceiling := 2.0 * (float(m.get("SETUP_S")) + float(m.get("CLOCK_START")) + 2.0 * float(m.get("CHECKPOINT_BONUS")) + cap_s)
	print("ESCORT ceiling: 2 x (%.0f + %.0f + 2 x %.0f + %s) = %.0f s (%.1f min)" % [float(m.get("SETUP_S")), float(m.get("CLOCK_START")),
		float(m.get("CHECKPOINT_BONUS")), "%.0f" % cap_s if cap != null else "no overtime cap", ceiling, ceiling / 60.0])
	check("the longest match, from the constants (2 x (setup + clock + 2 checkpoints + overtime cap)), is %.0f min or less and has an overtime cap" % (MATCH_CEILING_S / 60.0),
		cap != null and cap_s > 0.0 and ceiling <= MATCH_CEILING_S, "%.0f s, cap %s" % [ceiling, str(cap)])
	await freeze_units()
	await skip_setup()
	var cps: Array = m.get("checkpoints")
	# case 1: round 1, the clock runs out while one attacker pushes
	m.set("s", 1.0)
	m.set("clock", 0.5)
	var moved := await push_for(1, 3.0)
	var branch := _branch(m, 0)
	var label := m.get("_label") as Label
	var shown := label.text if label else "no clock label"
	print("ESCORT overtime, case 1 (an attacker on the cart, 2.5 s past 0): %s; round %d, phase %d, clock %.1f, overtime %s s, moved %.2f m, clock label \"%s\"" % [
		branch, m.get("round_index"), m.get("phase"), m.get("clock"), str(m.get("overtime")), moved, shown.replace("\n", " / ")])
	check("clock at 0 with an attacker on the cart: the attack goes on in overtime, the cart still moves, the clock shows OVERTIME",
		branch == "overtime" and moved > 0.5 and shown.contains("OVERTIME"), "%s, moved %.2f m, label %s" % [branch, moved, shown])
	# case 2: the attacker stays on (frozen units do not walk: it is put beside the moving cart each 0.25 s; ot1 left it
	# behind, out of reach after 6 s, and printed "overtime_off"): the cap ends the attack (round 1 -> round 2)
	var pusher: BaseCharacter = units_of(0)[0]
	var lasted := 2.5
	while _branch(m, 0) == "overtime" and lasted < cap_s + 5.0:
		beside_cart(pusher, 1.6)
		await sim_seconds(0.25)
		lasted += 0.25
	branch = _branch(m, 0)
	var s_end: float = float((m.get("results") as Array)[0].get("best", 0.0))
	print("ESCORT overtime, case 2 (the attacker stays on): %s after %.2f s past 0 (cap %.0f s); cart at %.1f m (flag A at %.1f m: no checkpoint time in the case)" % [
		branch, lasted, cap_s, s_end, float(cps[0])])
	check("with an attacker on the cart the cap ends the overtime: the attack is over at most %.0f s after 0" % cap_s,
		branch == "attack over (overtime_cap)" and lasted <= cap_s + 0.5 and lasted >= cap_s - 0.5 and s_end < float(cps[0]),
		"%s after %.2f s" % [branch, lasted])
	# case 3: round 2 (played out), an attacker on the cart at 0, then it steps off: the attack ends at once
	m.set("play_out", true)
	await skip_setup()
	m.set("s", 1.0)
	m.set("clock", 0.5)
	await push_for(1, 2.0)
	var in_ot := _branch(m, 1)
	park_all()
	await sim_seconds(0.5)
	branch = _branch(m, 1)
	print("ESCORT overtime, case 3 (round 2: on the cart at 0, then off): %s, then %s 0.5 s after it stepped off; game over %s" % [in_ot, branch, str(gm.is_game_over)])
	check("the attacker steps off in overtime: the attack ends at once (no attacker on the cart)",
		in_ot == "overtime" and branch == "attack over (overtime_off)" and gm.is_game_over, "%s, then %s" % [in_ot, branch])
	await unboot()

# ---- the winner rule and the packet ----------------------------------------------------------------------

func winner_rule() -> void:
	var cases := [
		[{"done": true, "time": 300.0, "best": 111.0}, {"done": true, "time": 280.0, "best": 111.0}, 1],
		[{"done": true, "time": 280.0, "best": 111.0}, {"done": true, "time": 300.0, "best": 111.0}, 0],
		[{"done": true, "time": 300.0, "best": 111.0}, {"done": true, "time": 300.0, "best": 111.0}, -1],
		[{"done": true, "time": 470.0, "best": 111.0}, {"done": false, "time": 480.0, "best": 110.0}, 0],
		[{"done": false, "time": 480.0, "best": 110.0}, {"done": true, "time": 479.0, "best": 111.0}, 1],
		[{"done": false, "time": 480.0, "best": 50.0}, {"done": false, "time": 480.0, "best": 60.0}, 1],
		[{"done": false, "time": 480.0, "best": 60.0}, {"done": false, "time": 480.0, "best": 50.0}, 0],
		[{"done": false, "time": 480.0, "best": 50.0}, {"done": false, "time": 360.0, "best": 50.0}, -1],
	]
	var wrong := []
	for c: Array in cases:
		if int(EM.decide(c[0], c[1])) != int(c[2]):
			wrong.append(str(c))
	check("the winner: a delivery beats none; two deliveries: the faster; none: the furthest; equal: a draw (8 cases)", wrong.is_empty(), "wrong: %s" % str(wrong))

func packet() -> void:
	await boot_escort(11)
	var m = mode()
	if not is_escort() or EN == null:
		check("the escort packet (type 150) carries the mode's state both ways", false, "no escort mode or net on this build")
		await unboot()
		return
	m.set("s", 47.37)
	m.set("clock", 333.3)
	m.set("passed", 1)
	m.set("pushers", 2)
	m.set("contested", true)
	var has_ot: bool = m.get("in_overtime") != null
	if has_ot:
		m.set("in_overtime", true)
	m.set("results", [{"done": true, "time": 401.5, "best": 111.0}, {"done": false, "time": 12.3, "best": 47.37}])
	m.set("round_index", 1)
	m.set("attackers", 1)
	var bytes: PackedByteArray = EN.encode(m, 7)
	var buf := StreamPeerBuffer.new()
	buf.data_array = bytes
	var kind := buf.get_u8()
	var d: Dictionary = EN.decode(buf)
	var ok: bool = kind == 150 and int(EN.PACKET) == 150 and not d.is_empty() and int(d.match_id) == 7 and int(d.round_index) == 1 and int(d.attackers) == 1
	ok = ok and absf(float(d.s) - 47.37) <= 0.01 and absf(float(d.clock) - 333.3) <= 0.1 and int(d.passed) == 1 and bool(d.contested) and int(d.pushers) == 2
	ok = ok and bool(d.results[0].done) and absf(float(d.results[0].time) - 401.5) <= 0.1 and not bool(d.results[1].done) and absf(float(d.results[1].best) - 47.37) <= 0.01
	ok = ok and (not has_ot or bool(d.get("overtime", false)))
	check("the escort packet (type 150, the escort block) carries the round, the cart, the clock, the overtime flag and both results (%d bytes)" % bytes.size(), ok, str(d))
	await unboot()

# ---- the bots on their way (session 4) --------------------------------------------------------------
# escort_sim's full run r1 flagged 24 stuck bots; 13 sat at the mirror pair (+-50.6, 0, -19.5), one unit a match, beside
# the camp's market stall. A replay (seed 12, .runs/stuck_probe2.gd) found the unit wedged in a notch of
# DistrictStallNorthWest (walls with normals (-1, 0, 0) and (0.57, 0, 0.82), real speed 0, the path not finished):
# the walk had no B8 rescue, because BotBrain zeroes its long stuck clock in DECIDE_GOAL, where the mode steers.

## One Blue attacker (round 1) alone, the others frozen, the cart at `cart_s`; it starts at `from` and walks `seconds`.
## Returns {"gap": flat metres to its spot at the end, "still": the longest time it moved under 1 m while 3 m or more
## from its spot (s, sampled each 0.5 s)}
func walk_alone(rng_seed: int, cart_s: float, from: Vector3, seconds: float, cage: bool = false) -> Dictionary:
	await boot_escort(rng_seed)
	# no human on the field, as in the sims the records came from: B8 moves a wedged bot on only where no human sees
	# it (HumanView), and the test's player stands at the blue camp looking east, over the stall (session 5: with it, the
	# fixed head failed the same 3 checks as the unfixed one, still 13.5 s of 14)
	await replace_player_with_bot()
	var m = mode()
	await freeze_units()
	await skip_setup()
	m.set("s", cart_s)
	var unit: BaseCharacter = units_of(0).filter(func(c: BaseCharacter) -> bool: return brain_of(c) != null)[0]
	var brain := brain_of(unit)
	place(unit, from + Vector3(0.0, 0.05, 0.0))
	var walls: StaticBody3D = null
	if cage: # four walls round the start, 0.7 m from it: the path runs through them (the navmesh does not know them)
		walls = StaticBody3D.new()
		for side in [Vector3(0.7, 0, 0), Vector3(-0.7, 0, 0), Vector3(0, 0, 0.7), Vector3(0, 0, -0.7)]:
			var shape := CollisionShape3D.new()
			var box := BoxShape3D.new()
			box.size = Vector3(0.2 if side.x != 0.0 else 1.6, 3.0, 1.6 if side.x != 0.0 else 0.2)
			shape.shape = box
			shape.position = side + Vector3(0.0, 1.5, 0.0)
			walls.add_child(shape)
		main_node.add_child(walls)
		walls.global_position = from
	await frames(2)
	unit.set_physics_process(true)
	brain.set_physics_process(true)
	brain.current_state = BotBrain.State.DECIDE_GOAL
	var trail: Array = []
	var still := 0.0
	var t := 0.0
	while t < seconds:
		m.set("idle", 0.0)
		m.set("s", cart_s)
		await sim_seconds(0.5)
		t += 0.5
		var goal: Vector3 = m.call("goal_of", brain)
		var far := goal != Vector3.INF and Vector2(goal.x - unit.global_position.x, goal.z - unit.global_position.z).length() >= 3.0
		trail.append(unit.global_position)
		var k := trail.size() - 1
		var since := 0.0
		while k > 0 and far and (trail[k - 1] as Vector3).distance_to(unit.global_position) < 1.0:
			k -= 1
			since += 0.5
		still = maxf(still, since)
	var spot: Vector3 = m.call("goal_of", brain)
	var gap := Vector2(spot.x - unit.global_position.x, spot.z - unit.global_position.z).length()
	if walls:
		walls.queue_free()
	await unboot()
	return {"gap": gap, "still": still}

func bots() -> void:
	# the wedge itself: walled in on its way, the attacker is moved on (B8, as in every mode's walk) and reaches its spot
	var caged := await walk_alone(3, 21.4, Vector3(-62.0, 0.0, -10.0), 14.0, true)
	check("escort bots: an attacker walled in on its way to its spot is moved on and stands within 1.5 m of it in 14 s (no 10 s still)",
		float(caged.gap) < 1.5 and float(caged.still) < 10.0, "gap %.1f m, still %.1f s" % [caged.gap, caged.still])
	# the stall: from the spot the replay wedged in, and from the spot of the full run's records, to the cart at 21.4 m
	for from: Vector3 in [Vector3(-50.6, 0.0, -21.5), Vector3(-50.6, 0.0, -19.5)]:
		var r := await walk_alone(3, 21.4, from, 14.0)
		check("escort bots: an attacker from %s (by the camp's stall) reaches its spot within 1.5 m in 14 s, never 10 s still" % from,
			float(r.gap) < 1.5 and float(r.still) < 10.0, "gap %.1f m, still %.1f s" % [r.gap, r.still])

# ---- the setup is play, not a wait (design note 4, session 5) -----------------------------------------
# The 45 s setup stays only if it is playable: both sides move, pick roles and respec; the defenders reach the route;
# the attackers stay in their spawn zone; the HUD shows the countdown. One boot, the bots live, round 1 (Blue attacks).

func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

func setup_play() -> void:
	await boot_escort(5)
	var m = mode()
	var setup_s := float(m.get("SETUP_S"))
	var zone = m.get("zone_r")
	var has_zone: bool = zone != null and m.has_method("camp_of")
	var label := m.get("_label") as Label
	check("setup: the HUD shows the countdown (SETUP 0:%02d at the start)" % ceili(setup_s), label != null and label.text.contains("SETUP 0:%02d" % ceili(setup_s)),
		label.text if label else "no clock label")
	var bots0 := characters().filter(func(c: BaseCharacter) -> bool: return brain_of(c) != null)
	var start := {}
	for c: BaseCharacter in bots0:
		start[c] = c.global_position
	# respec, the player: part `menu` (the role_menu action opens the role row in the camp)
	# respec, a bot of each side in its camp: a picked role is held at once, at its full health
	var blue_bot: BaseCharacter = units_of(0).filter(func(c: BaseCharacter) -> bool: return brain_of(c) != null)[0]
	var red_bot: BaseCharacter = units_of(1)[0]
	var ok := true
	var said := ""
	for c: BaseCharacter in [blue_bot, red_bot]:
		var st := Roles.state(c)
		var other: StringName = Roles.ORDER[wrapi(Roles.ORDER.find(st.role.id) + 1, 0, Roles.ORDER.size())]
		st.next_role = Roles.def(other)
		await frames(2)
		var full := c.health_component.current_hp >= c.health_component.max_hp - 0.01
		ok = ok and st.role.id == other and st.next_role == null and full
		said += "%s: %s (next %s, hp %.0f/%.0f) " % [c.character_name, st.role.id, st.next_role.id if st.next_role else &"-", c.health_component.current_hp, c.health_component.max_hp]
	check("setup: a bot of each side in its camp that picks a new role holds it at once, at full health", ok, said)
	# both sides move: every bot of each side walks 2 m or more in the first 10 s
	await sim_seconds(10.0)
	var moved := {0: [], 1: []}
	for c: BaseCharacter in bots0:
		if is_instance_valid(c):
			(moved[c.team] as Array).append(snappedf(flat(c.global_position, start[c]), 0.1))
	var walk_ok := true
	for team in [0, 1]:
		for d: float in moved[team]:
			walk_ok = walk_ok and d >= 2.0
	check("setup: both sides move: every bot walks 2 m or more in the first 10 s", walk_ok, "blue %s, red %s" % [moved[0], moved[1]])
	# the spawn zone holds the attackers: one stepped 4 m past its edge is back on it within 3 frames
	if has_zone:
		var camp: Vector3 = m.call("camp_of", 0)
		var out := (Vector3(0.0, 0.0, -18.0) - camp)
		out.y = 0.0
		place(blue_bot, camp + out.normalized() * (float(zone) + 4.0) + Vector3(0.0, 0.5, 0.0))
		await frames(3)
		var gap := flat(blue_bot.global_position, camp)
		check("setup: the attackers stay in their spawn zone: one 4 m past its edge (%.0f m from the camp) is back inside within 3 frames" % float(zone),
			gap <= float(zone) + 0.3, "%.1f m from the camp" % gap)
	else:
		check("setup: the attackers stay in their spawn zone: one 4 m past its edge is back inside within 3 frames", false, "no spawn zone (zone_r, camp_of) on this build")
	# the defenders reach the route before the push: every Red bot within 1.5 m of its spot on the route, 1 s before
	await sim_seconds(maxf(0.0, setup_s - 1.0 - float(m.get("phase_time"))))
	var gaps: Array = []
	var why := ""
	for c: BaseCharacter in units_of(1):
		var brain := brain_of(c)
		var goal: Vector3 = m.call("goal_of", brain) if brain else Vector3.INF
		gaps.append(snappedf(flat(c.global_position, goal) if goal != Vector3.INF else 99.0, 0.1))
		# per defender: its role, the walk from where it stood at the start to its spot (the navmesh path's length, the
		# seconds it needs at its role's pace, whether the path ends short of the spot) and whether it stood still
		if brain == null or goal == Vector3.INF or not start.has(c):
			continue
		var path := NavigationServer3D.map_get_path(brain.nav_agent.get_navigation_map(), start[c], goal, true)
		var plen := 0.0
		for i in range(1, path.size()):
			plen += path[i].distance_to(path[i - 1])
		var pace := BaseCharacter.RUN_SPEED * c.move_scale * brain.difficulty.travel_speed_scale
		var short := flat(path[path.size() - 1], goal) if path.size() > 0 else 99.0
		why += "| %s %s path %.0f m = %.0f s, ends %.1f m short, now %.1f m, from start %.1f m, road %s " % [c.character_name,
			Roles.state(c).role.id, plen, plen / pace, short, flat(c.global_position, goal), flat(c.global_position, start[c]),
			(m.get("_on_road") as Dictionary).has(brain)]
	var reach_ok: bool = int(m.get("phase")) == 0 and gaps.all(func(g: float) -> bool: return g <= 1.5)
	check("setup: the defenders reach the route: all 5 stand within 1.5 m of their spots on it 1 s before the push (of %.0f s)" % setup_s,
		reach_ok, "gaps %s m at %.1f s, phase %d %s" % [gaps, float(m.get("phase_time")), int(m.get("phase")), why])
	# out of the camp, or after the setup, a pick waits for the next life
	var st_red := Roles.state(red_bot)
	var red_role := st_red.role.id
	st_red.next_role = Roles.def(Roles.ORDER[wrapi(Roles.ORDER.find(red_role) + 1, 0, Roles.ORDER.size())])
	await frames(2)
	var waits_out := st_red.role.id == red_role and st_red.next_role != null
	st_red.next_role = null
	await sim_seconds(2.0)
	var held_after := false
	var waits_after := false
	if has_zone:
		var camp: Vector3 = m.call("camp_of", 0)
		place(blue_bot, camp + Vector3(0.0, 0.5, 0.0))
		await frames(2)
		var st_blue := Roles.state(blue_bot)
		var blue_role := st_blue.role.id
		st_blue.next_role = Roles.def(Roles.ORDER[wrapi(Roles.ORDER.find(blue_role) + 1, 0, Roles.ORDER.size())])
		await frames(2)
		waits_after = st_blue.role.id == blue_role and st_blue.next_role != null
		st_blue.next_role = null
		var out := (Vector3(0.0, 0.0, -18.0) - camp)
		out.y = 0.0
		place(blue_bot, camp + out.normalized() * (float(zone) + 4.0) + Vector3(0.0, 0.5, 0.0))
		await frames(3)
		held_after = flat(blue_bot.global_position, camp) <= float(zone) + 0.3
	check("setup: out of its camp, or after the setup, a pick waits for the next life; after the setup the zone holds nobody",
		waits_out and waits_after and not held_after and int(m.get("phase")) == 1,
		"out of camp waits %s, after setup waits %s, held after %s, phase %d" % [waits_out, waits_after, held_after, int(m.get("phase"))])
	await unboot()

# ---- the role menu in the camp (design note 5, session 6) -------------------------------------------------
# The role change in the setup has an input action of its own (role_menu, on a key no action uses, rebindable): it
# opens the death screen's role row (RoleRow) while the player stands in its camp in the setup, and closes it again.
# A / D (move_left / move_right) or a tap on a card picks, as on the death screen. The keys 1 / 2 stay the weapons.
# On a touch screen a button for it shows only in the camp during the setup. The bots are frozen (nobody shoots).

const MENU := &"role_menu"
const MENU_BUTTON := "EscortRoleButton"

## Presses an action's first bound key for `hold` frames, then lets it go (a key event: what the player's binding sends)
func press_key_of(action: StringName, hold: int = 1) -> void:
	var key: InputEventKey = null
	if InputMap.has_action(action):
		for e in InputMap.action_get_events(action):
			if e is InputEventKey:
				key = (e as InputEventKey).duplicate()
				break
	if key == null:
		await frames(hold + 2)
		return
	if key.keycode == KEY_NONE:
		key.keycode = key.physical_keycode
	key.pressed = true
	Input.parse_input_event(key)
	await frames(hold)
	key = key.duplicate()
	key.pressed = false
	Input.parse_input_event(key)
	await frames(2)

## One finger taps the screen at `at` (canvas units) and lifts
func tap(at: Vector2) -> void:
	for down: bool in [true, false]:
		var ev := InputEventScreenTouch.new()
		ev.index = 0
		ev.position = at
		ev.pressed = down
		Input.parse_input_event(ev)
		await frames(2)

func role_menu() -> void:
	await boot_escort(5)
	var m = mode()
	var p := player()
	for c: BaseCharacter in characters():
		var brain := brain_of(c)
		if brain:
			c.set_physics_process(false)
			brain.set_physics_process(false)
	var hud := gm.get_parent().get_node_or_null("HUD")
	var row := hud.get_node_or_null("RoleRow") as RoleRow if hud else null
	# the action: in the input map, on a key of its own, rebindable in the accessibility panel
	var code := 0
	var shared: Array = []
	if InputMap.has_action(MENU):
		for e in InputMap.action_get_events(MENU):
			if e is InputEventKey:
				code = e.physical_keycode if e.physical_keycode != 0 else e.keycode
		for action in InputMap.get_actions():
			if action == MENU or String(action).begins_with("ui_"):
				continue
			for e in InputMap.action_get_events(action):
				if e is InputEventKey and code != 0 and (e.physical_keycode if e.physical_keycode != 0 else e.keycode) == code:
					shared.append(String(action))
	check("menu: the input action role_menu is bound to a key no other action uses, and the player can rebind it",
		code != 0 and shared.is_empty() and AccessInput.REMAPPABLE.has(MENU),
		"key %s, also on %s, rebindable %s" % [OS.get_keycode_string(code) if code else "none", shared, AccessInput.REMAPPABLE.has(MENU)])
	# in the camp, in the setup: the action opens the row
	var hidden_first := row != null and not row.visible
	await press_key_of(MENU)
	var opened := row != null and row.visible
	check("menu: role_menu in the camp during the setup opens the role row (hidden before), the player up",
		hidden_first and opened and int(m.get("phase")) == 0 and bool(m.call("in_zone", p)) and not p.health_component.is_dead,
		"hidden before %s, open %s, phase %d" % [hidden_first, opened, int(m.get("phase"))])
	# D (move_right) picks the next role, held at once; the player stands while the row is open
	var before := Roles.of(p).id
	var want: StringName = Roles.ORDER[wrapi(Roles.ORDER.find(before) + 1, 0, Roles.ORDER.size())]
	var at := p.global_position
	await press_key_of(&"move_right", 20)
	var moved := flat(p.global_position, at)
	check("menu: with the row open D picks the next role, held at once (%s -> %s), and the player stands (under 0.3 m)" % [before, want],
		Roles.of(p).id == want and moved < 0.3, "holds %s, moved %.2f m" % [Roles.of(p).id, moved])
	# a tap on a card picks its role
	var target := wrapi(Roles.ORDER.find(Roles.of(p).id) + 2, 0, Roles.ORDER.size())
	var card: Control = row.cards[target] if row and row.cards.size() > target else null
	if card:
		await tap(card.get_global_rect().get_center())
	check("menu: a tap on a card picks its role, held at once (%s)" % Roles.ORDER[target], Roles.of(p).id == Roles.ORDER[target],
		"holds %s, card at %s" % [Roles.of(p).id, card.get_global_rect().get_center() if card else "none"])
	# the same action closes it
	await press_key_of(MENU)
	check("menu: role_menu again closes the row", row != null and not row.visible)
	# the keys 1 / 2 stay the weapons in the setup, and change no role
	var held := Roles.of(p).id
	await press_key_of(&"weapon_2")
	var on2 := p.current_weapon_index
	await press_key_of(&"weapon_1")
	var on1 := p.current_weapon_index
	check("menu: in the camp during the setup weapon_2 / weapon_1 switch the weapons and change no role",
		p.weapons.size() > 1 and on2 == 1 and on1 == 0 and Roles.of(p).id == held,
		"weapon %d then %d of %d, role %s -> %s" % [on2, on1, p.weapons.size(), held, Roles.of(p).id])
	# the touch button: only on a touch screen, in the camp, in the setup; a tap on it opens and closes the row
	var button := hud.find_child(MENU_BUTTON, true, false) as Control if hud else null
	p.touch.active = false
	await frames(2)
	var off_hidden := button != null and not button.is_visible_in_tree()
	p.touch.active = true
	await frames(2)
	var on_shown := button != null and button.is_visible_in_tree()
	var tap_opens := false
	var tap_closes := false
	if on_shown:
		await tap(button.get_global_rect().get_center())
		tap_opens = row.visible
		await tap(button.get_global_rect().get_center())
		tap_closes = not row.visible
	p.touch.active = false
	# out of the camp (round 2: the player defends and may walk out), and after the setup
	m.call("_start_round", 1)
	await frames(2)
	var camp: Vector3 = m.call("camp_of", p.team)
	var out := Vector3(0.0, 0.0, -18.0) - camp
	out.y = 0.0
	var outside := camp + out.normalized() * (float(m.get("zone_r")) + 6.0) + Vector3(0.0, 0.5, 0.0)
	place(p, outside)
	await frames(3)
	p.touch.active = true
	await frames(2)
	var out_button := button != null and button.is_visible_in_tree()
	p.touch.active = false
	await press_key_of(MENU)
	var out_opens := row.visible
	place(p, camp + Vector3(0.0, 0.5, 0.0))
	await frames(3)
	await press_key_of(MENU)
	var in_opens := row.visible
	place(p, outside)
	await frames(3)
	var leave_closes := not row.visible
	place(p, camp + Vector3(0.0, 0.5, 0.0))
	await frames(3)
	await press_key_of(MENU)
	var reopened := row.visible
	await skip_setup()
	await frames(2)
	var end_closes := not row.visible and int(m.get("phase")) == 1
	await press_key_of(MENU)
	var after_opens := row.visible
	check("menu: the touch button shows only on a touch screen in the camp in the setup, and a tap on it opens and closes the row",
		off_hidden and on_shown and tap_opens and tap_closes and not out_button,
		"no touch hidden %s, touch shown %s, tap opens %s, closes %s, out of camp shown %s" % [off_hidden, on_shown, tap_opens, tap_closes, out_button])
	check("menu: the row opens only in the camp during the setup, and closes when the player leaves the camp or the setup ends",
		not out_opens and in_opens and leave_closes and reopened and end_closes and not after_opens,
		"out of camp opens %s, in camp %s, leaving closes %s, reopens %s, setup end closes %s, after the setup opens %s" % [out_opens, in_opens, leave_closes, reopened, end_closes, after_opens])
	await unboot()
