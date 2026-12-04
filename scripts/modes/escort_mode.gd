class_name EscortMode
extends MatchMode
# Escort (GAME_DESIGN 10, the Featured row; part of M15 pulled before gate POP, D22, 2026-11-23): a room mode
# on the Cove. One side pushes the mule cart along a fixed route (EscortRoute) through the three flags; the other side
# stops it. Then the sides swap and Red attacks the mirror route. The better attack wins.
#
# The rules (feature escort's choice: the Featured row asks 10-20 min and gives no more):
#   rounds   Blue attacks first, then Red. Each attack: SETUP_S of setup (the cart locked, the clock stopped), then
#            the clock: CLOCK_START, + CHECKPOINT_BONUS at each of the first two flags passed. The third flag is the
#            route's end: the cart is delivered. Overtime (design note 10:12, 2026-11-24; GAME_DESIGN principle 10
#            and 7.x, the payload genre's rule): at 0 on the clock the attack goes on while a living attacker touches
#            the cart (within PUSH_REACH); it ends when none does, or after OVERTIME_CAP s of overtime in the attack.
#            The clock shows OVERTIME and a banner names the side on the cart. So a match is at most
#            2 x (45 + 220 + 2 x 150 + 30) s = 19.8 min (the escort suite computes it from the constants). Why two
#            attacks and not one: one attack is decided by who drew the attack, and a side cannot answer a fast push;
#            two mirrored attacks compare like for like.
#   push     the attackers within PUSH_REACH of the cart's axis move it PUSH_SPEEDS[n - 1] m/s (n = 1, 2, 3 or more).
#            Any defender in reach stops it (contested). No attacker in reach for ROLLBACK_AFTER s: it rolls back
#            ROLLBACK_SPEED m/s, never behind the last flag passed.
#   winner   a delivery beats none; two deliveries: the faster (push time, setup not counted); none: the furthest
#            point reached; equal: a draw. Round 2 ends the moment it is decided (Red passes Blue's furthest point,
#            or Red's time reaches Blue's delivery time).
#   spawns   both sides at their camps (spawns_on_flags false): the attackers' camp is the route's start, the
#            defenders' camp is past its end. An attacker that respawns after a flag comes back RESPAWN_BEHIND m
#            behind it, on the route. Conquest's respawn waves; a spawn costs nothing; the tickets (TICKETS) are only
#            shown, and the end sets the loser's to 0, so every reader of the match sees an ordinary end.
#   off      the flags capture nothing (they are the checkpoints), the team carts and kegs are cleared, the squad
#            commanders are off (their orders send bots to flags), and the arc's final stand, overtime and time cap
#            are off (escort keeps its own clock).
# The cart is a MuleCart with no seats and no driver (the mule pulls; the attackers walk beside it), a child of this
# node, put each tick at route.at(s): it cannot leave the route. A client runs no rules: EscortNet (packet 150) brings
# the state ten times a second and the client eases its cart toward it.

## 45 s (20 s before session 4): r1's four matches under 10 min were a first attack that timed out at B (300 s) and a
## second that passed it about 3 min in (the early end). The setup adds 50 s to every match and changes no push (the cart
## waits, and both sides stand set up within 20 s), so the left tail moves into the Featured row's 10-20 min; at the
## r1 in-band rate (0.80) the 80 % length bar fails a correct build 37 % of the time at n = 20, at 0.90 only 4 %
const SETUP_S: float = 45.0
## The spawn zone (design note 4: the setup is play, not a wait): a circle round each side's camp and the start of its
## attack route (on the Cove the base marker and the cart's start are 21 m apart), ZONE_PAD m wider than half that span.
## In the setup the attackers cannot leave theirs (no push or flank before the clock), the defenders walk out to the
## route freely, and in its zone a unit of either side changes role at once (respec): the role it picks (the player:
## the role_menu action opens the deploy row, EscortRoleMenu; online the pick packet) is held now, at full health, not at
## its next life.
## The pad is the map's camp radius (6 m): the whole camp, where the waves bring units back, lies inside
const ZONE_PAD: float = 6.0
## The clock (feature escort, session 3, PROGRESS.md): from a calibration run with no clock (escort_sim clock=off, 8 bot
## attacks at 0.5/0.6/0.7 m/s: flag A at a median 105 s, B 211 s, the delivery 331 s), scaled 1.2 for the slower
## cart below, so a mirrored bot attack delivers about half the time. The 20-seed run at 190 + 100 (C by 390 s) gave
## 12 of 40 deliveries and 18 clock-outs at 97-111 m; C by 410 s turns about 9 of those into deliveries (~21 of 40).
## r2 (190 + 110, with the stuck fix and the 45 s setup) gave 2 of 40: the A->B leg slowed (B in 16 of 40, r1 30). A
## clock model on r2 (.runs/clockmodel.py: after its last flag each attack keeps its mean rate) gives 220 + 140 -> 17,
## 220 + 160 -> 25 of 40; 220 + 150 aims at the middle (C by 520 s; a match at most 2 x (45 + 520) s = 18.8 min)
## r3 (220 + 150, the setup line) gave 15 of 40: all 40 reach A (median 126 s, r1 124), the A->B leg lost time (median
## 158 s, r1 115; idle 102 s, r1 66), 13 clock out before B and 12 after it (8 within 6 m of the end). One lever, the
## start: 250 gives the attacks short of B 30 s more (a bonus of 165 would give them 15); the model on r3 gives 21 of
## 40 (240 -> 17). C by 550 s: a match at most 2 x (45 + 550) s = 19.8 min, the Featured row's 20 min the ceiling.
## r4 (250) gave 15 of 40 again: the extra 30 s moved misses from before B to after B, 8 of them stalled within 5.4 m of
## the end. Design note 10:12: the lever is the capped overtime below, and the start goes back to 220 to pay for it
## (2 x (45 + 220 + 2 x 150 + 30) s = 19.8 min)
const CLOCK_START: float = 220.0
const CHECKPOINT_BONUS: float = 150.0
## Seconds of overtime an attack may use in all (design note 10:12): at 0 on the clock the attack goes on while a living
## attacker is within PUSH_REACH of the cart; not reset by a checkpoint, so the ceiling above holds
const OVERTIME_CAP: float = 30.0
## Metres from the cart's axis (MuleCart.axis_ends) within which a unit pushes or contests
const PUSH_REACH: float = 3.0
## The cart's speed with 1, 2, 3 or more attackers in reach (m/s): a walker runs 6.5, so the push is a walk
const PUSH_SPEEDS: Array[float] = [0.4, 0.48, 0.56]
const ROLLBACK_AFTER: float = 10.0
const ROLLBACK_SPEED: float = 0.25
const RESPAWN_BEHIND: float = 10.0
## The defenders' bots hold no nearer the attackers' camp than this far along the route (no camping the gate)
const DEFEND_FROM: float = 20.0
## The setup line: in the setup the defenders stand on the first route point this far (straight) from the route's
## start, where the attackers' bots stand: the longest bot reach (a Lookout's home range, 50 m, RoleCombat) + 5 m. Nearer,
## the setup was a fight at the spawn zone's edge (session 8 probe, seed 5: at 44 s four of five defenders fought
## attackers held in their zone, one had died and walked back from its camp)
const SETUP_CLEAR: float = 55.0
const TICKETS: int = 100
const PHASE_SETUP: int = 0
const PHASE_PUSH: int = 1
const PHASE_OVER: int = 2
## A tie in time (s) or distance (m)
const EPS: float = 0.05
## The server sends the state every NET_EVERY physics frames
const NET_EVERY: int = 6
## A bot this near its spot stands there and watches
const ARRIVE: float = 1.2

var route: EscortRoute = null
var setup_line: float = DEFEND_FROM # the route distance of the setup line (SETUP_CLEAR), set with the route
## The distance along the route of each flag, in the order the attack meets them (the last one is the end)
var checkpoints: Array = []
var round_index: int = 0
## The attacking side (BaseCharacter.Team): the round's index, Blue first
var attackers: int = 0
var phase: int = PHASE_SETUP
## The spawn zones' radius and centres by team (_make_route)
var zone_r: float = 0.0
var _zone_centres: Array = [Vector3.ZERO, Vector3.ZERO]
var phase_time: float = 0.0
## The cart's distance along the route
var s: float = 0.0
var clock: float = CLOCK_START
## Flags passed in this attack (only the first two add time)
var passed: int = 0
## Seconds of overtime used in this attack (OVERTIME_CAP); in_overtime: the clock is at 0 and the attack goes on
var overtime: float = 0.0
var in_overtime: bool = false
## Seconds with no attacker in reach
var idle: float = 0.0
var pushers: int = 0
var contested: bool = false
## Each attack: {"done": delivered, "time": push seconds used, "best": furthest metres reached, "end": why it ended
## (delivered, decided, clock, overtime_off, overtime_cap; a client's copy has none)}
var results: Array = [{"done": false, "time": 0.0, "best": 0.0}, {"done": false, "time": 0.0, "best": 0.0}]
## 0 Blue, 1 Red, -1 a draw, -2 not decided
var winner: int = -2
var cart: MuleCart = null
## A test switch: round 2 plays to its own end even once decided (the sims measure both attacks whole); decided_at keeps
## the match time at which the rule decided the match (the match's real length)
var play_out: bool = false
var decided_at: float = -1.0

var _goals: Dictionary = {} # BotBrain -> Vector3, the spot it walks to
var _slots: Dictionary = {} # BotBrain instance id -> its place in its side's line (0..4); an id, never the object (Godot 4.3 Object-key dict cycle, tools/rolecheck/objkey_cycle_selftest.gd)
var _stuck_time: Dictionary = {} # BotBrain -> seconds it wished to move and did not
var _stuck_long: Dictionary = {} # BotBrain -> BotBrain._stuck_long (B8's clock), carried over like _stuck_time
var _on_road: Dictionary = {} # BotBrain -> true: its side spot is behind a corner, it stands on the route's middle
var _quiet: Dictionary = {} # what is switched off already: "arc", "command", "depot", "flags"
var _shown_s: float = 0.0
var _respawns: int = 0 # forward respawns so far, to stand each beside the last
var _label: Label = null
var _camp: Label = null # the setup's role key, under the announcer (its own line: the clock's line has no room for it)
var _text: String = ""
var _hud: HUD = null
var _shown_overtime: bool = false # the overtime banner shown for this stretch of overtime
var _menu: EscortRoleMenu = null # the player's role row in the camp (a HUD: offline and on a client)

func id() -> StringName:
	return MatchModes.ESCORT

func tickets(_def: MapDef) -> int:
	return TICKETS

func spawn_penalty() -> int:
	return 0

func spawns_on_flags() -> bool:
	return false

func setup() -> void:
	_start_round(0)
	var hud := gm.get_parent().get_node_or_null("HUD") as HUD if gm.get_parent() else null
	if hud:
		_hud = hud
		_dress(hud)
		_menu = EscortRoleMenu.create(self, hud)
		add_child(_menu)
	if gm.net_role != GameManager.NetRole.CLIENT:
		gm.unit_respawned.connect(_on_respawned)

## The winner of two attacks (Blue's, Red's): 0 Blue, 1 Red, -1 a draw
static func decide(blue: Dictionary, red: Dictionary) -> int:
	var d1 := bool(blue.get("done", false))
	var d2 := bool(red.get("done", false))
	if d1 and d2:
		var t1 := float(blue.get("time", 0.0))
		var t2 := float(red.get("time", 0.0))
		return -1 if absf(t1 - t2) < EPS else (0 if t1 < t2 else 1)
	if d1 != d2:
		return 0 if d1 else 1
	var b1 := float(blue.get("best", 0.0))
	var b2 := float(red.get("best", 0.0))
	return -1 if absf(b1 - b2) < EPS else (0 if b1 > b2 else 1)

static func push_speed(n: int) -> float:
	return 0.0 if n <= 0 else PUSH_SPEEDS[mini(n, PUSH_SPEEDS.size()) - 1]

# ---- the rules (offline and on a server) --------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if gm == null or route == null:
		return
	_quiet_the_rest()
	if gm.net_role != GameManager.NetRole.CLIENT and not gm.is_game_over and phase != PHASE_OVER:
		_drop_orders()
		rules(delta)
		if gm.net_role == GameManager.NetRole.SERVER and Engine.get_physics_frames() % NET_EVERY == 0:
			EscortNet.broadcast(self)
	if phase == PHASE_SETUP and route != null:
		_hold_in_camp()
	_place_cart(delta)
	_show()

func rules(delta: float) -> void:
	phase_time += delta
	if phase == PHASE_SETUP:
		_respec_in_camp()
		if phase_time >= SETUP_S:
			phase = PHASE_PUSH
			phase_time = 0.0
		return
	var n := push_counts()
	pushers = n.x
	contested = n.x > 0 and n.y > 0
	if n.x > 0:
		idle = 0.0
		if n.y == 0:
			s = minf(route.length(), s + push_speed(n.x) * delta)
	else:
		idle += delta
		if idle >= ROLLBACK_AFTER:
			s = maxf(_floor(), s - ROLLBACK_SPEED * delta)
	while passed < checkpoints.size() - 1 and s >= float(checkpoints[passed]):
		passed += 1
		clock += CHECKPOINT_BONUS
	clock = maxf(0.0, clock - delta)
	var r: Dictionary = results[round_index]
	r["time"] = float(r["time"]) + delta
	r["best"] = maxf(float(r["best"]), s)
	if s >= route.length() - 0.001:
		r["done"] = true
		r["end"] = "delivered"
		_end_round()
		return
	if round_index == 1 and decided_at < 0.0 and _decided():
		decided_at = gm.match_time
		if not play_out:
			r["end"] = "decided"
			_finish(decide(results[0], results[1]))
			return
	in_overtime = false
	if clock <= 0.0:
		if n.x > 0 and overtime < OVERTIME_CAP:
			overtime += delta
			in_overtime = true
			return
		r["end"] = "overtime_cap" if overtime >= OVERTIME_CAP else ("overtime_off" if overtime > 0.0 else "clock")
		_end_round()

## The attackers and the defenders standing within PUSH_REACH of the cart's axis (alive, on the cart's level)
func push_counts() -> Vector2i:
	var n := Vector2i.ZERO
	if cart == null:
		return n
	var ends := cart.axis_ends()
	var a := Vector2(ends[0].x, ends[0].z)
	var ab := Vector2(ends[1].x, ends[1].z) - a
	for node in get_tree().get_nodes_in_group("characters"):
		var unit := node as BaseCharacter
		if unit == null or unit.health_component.is_dead or absf(unit.global_position.y - cart.global_position.y) > 2.5:
			continue
		var p := Vector2(unit.global_position.x, unit.global_position.z)
		var t := clampf((p - a).dot(ab) / maxf(1e-6, ab.length_squared()), 0.0, 1.0)
		if p.distance_to(a + ab * t) <= PUSH_REACH:
			if unit.team == attackers:
				n.x += 1
			else:
				n.y += 1
	return n

func _floor() -> float:
	return float(checkpoints[passed - 1]) if passed > 0 else 0.0

## Round 2 can no longer change the winner
func _decided() -> bool:
	var first: Dictionary = results[0]
	var now: Dictionary = results[1]
	if bool(first["done"]):
		return float(now["time"]) >= float(first["time"])
	return float(now["best"]) > float(first["best"]) + EPS

func _end_round() -> void:
	if round_index == 0:
		_start_round(1)
		_send_home()
	else:
		_finish(decide(results[0], results[1]))

func _finish(who: int) -> void:
	winner = who
	phase = PHASE_OVER
	if decided_at < 0.0:
		decided_at = gm.match_time
	if gm.net_role == GameManager.NetRole.SERVER:
		EscortNet.broadcast(self)
	if who == -1:
		gm.end_match(false, true)
		return
	if who == 0:
		gm.red_tickets = 0
	else:
		gm.blue_tickets = 0
	gm.tickets_updated.emit(gm.blue_tickets, gm.red_tickets)
	gm.end_match(who == 0)

func _start_round(index: int) -> void:
	round_index = index
	attackers = index
	phase = PHASE_SETUP
	phase_time = 0.0
	s = 0.0
	clock = CLOCK_START
	passed = 0
	overtime = 0.0
	in_overtime = false
	idle = 0.0
	pushers = 0
	contested = false
	_goals.clear()
	_slots.clear()
	_stuck_time.clear()
	_stuck_long.clear()
	_on_road.clear()
	_make_route()

func _make_route() -> void:
	var def := MapRegistry.active()
	route = EscortRoute.for_attack(def.id, attackers)
	if route == null:
		return
	var at: Array = []
	for flag: MapFlag in def.flags:
		at.append(flag.position)
	checkpoints = route.checkpoints(at)
	var origin := route.at(0.0)
	setup_line = route.length() * 0.7
	for d in range(int(DEFEND_FROM), int(route.length())):
		var p := route.at(float(d))
		if Vector2(p.x - origin.x, p.z - origin.z).length() >= SETUP_CLEAR:
			setup_line = float(d)
			break
	for team in 2:
		var camp := gm.base_position(team as BaseCharacter.Team)
		var start := EscortRoute.for_attack(def.id, team).at(0.0)
		_zone_centres[team] = Vector3((camp.x + start.x) * 0.5, camp.y, (camp.z + start.z) * 0.5)
		zone_r = Vector2(start.x - camp.x, start.z - camp.z).length() * 0.5 + ZONE_PAD
	if cart:
		remove_child(cart)
		cart.queue_free()
	cart = MuleCart.create(attackers, gm.net_role != GameManager.NetRole.SERVER)
	cart.name = "EscortCart"
	add_child(cart)
	cart.reset_at(route.at(0.0), route.yaw_at(0.0))
	_shown_s = 0.0

## The round switch: every living unit back at its camp, healed (the dead come back there by the waves)
func _send_home() -> void:
	for node in get_tree().get_nodes_in_group("characters"):
		var unit := node as BaseCharacter
		if unit == null or unit.health_component.is_dead:
			continue
		unit.global_position = gm.get_team_spawn_position(unit.team)
		unit.rotation.y = gm.get_spawn_yaw(unit.team)
		unit.velocity = Vector3.ZERO
		unit.health_component.reset()
		unit.reset_for_respawn()
		var brain := unit.get_node_or_null("BotBrain") as BotBrain
		if brain:
			brain.reset()

## The centre of `team`'s spawn zone
func camp_of(team: int) -> Vector3:
	return _zone_centres[team]

func in_zone(unit: BaseCharacter) -> bool:
	var c: Vector3 = _zone_centres[unit.team]
	return Vector2(unit.global_position.x - c.x, unit.global_position.z - c.z).length() <= zone_r

## The setup: an attacker past its zone's edge is put back on it, its outward speed gone (a client does the same for
## the player it predicts, so the edge does not rubber-band)
func _hold_in_camp() -> void:
	var c: Vector3 = _zone_centres[attackers]
	for node in get_tree().get_nodes_in_group("characters"):
		var unit := node as BaseCharacter
		if unit == null or unit.team != attackers or unit.health_component.is_dead:
			continue
		var off := Vector2(unit.global_position.x - c.x, unit.global_position.z - c.z)
		if off.length() <= zone_r:
			continue
		var out := Vector3(off.normalized().x, 0.0, off.normalized().y)
		unit.global_position = Vector3(c.x + out.x * zone_r, unit.global_position.y, c.z + out.z * zone_r)
		unit.velocity -= out * maxf(0.0, unit.velocity.dot(out))

## The setup: a unit in its zone holds the role it picked at once, at full health (the server's rule; a client asks)
func _respec_in_camp() -> void:
	for node in get_tree().get_nodes_in_group("characters"):
		var unit := node as BaseCharacter
		if unit == null or unit.health_component.is_dead or not in_zone(unit):
			continue
		var st := Roles.state(unit)
		if st and st.next_role:
			st.set_role(st.next_role)
			unit.health_component.reset()

## An attacker that comes back after a flag was passed comes back RESPAWN_BEHIND m behind it, on the route
func _on_respawned(unit: BaseCharacter) -> void:
	if phase == PHASE_OVER or route == null or unit.team != attackers or passed == 0:
		return
	var at := maxf(0.0, float(checkpoints[passed - 1]) - RESPAWN_BEHIND)
	_respawns += 1 # side by side in turn, left, middle, right: no random draw (the moves lint: only the match's rules draw)
	unit.global_position = route.at(at) + route.side_at(at) * float(_respawns % 3 - 1) + Vector3(0.0, 0.5, 0.0)
	unit.rotation.y = route.yaw_at(at)

## What escort switches off, each as soon as it exists (the arc, the commanders and the depot come after setup)
func _quiet_the_rest() -> void:
	if not _quiet.has("flags"):
		var all := get_tree().get_nodes_in_group("capture_points")
		for flag: CapturePoint in all:
			flag.set_process(false) # no capture, no bleed: the tickets stay
		if not all.is_empty():
			_quiet["flags"] = true
	if not _quiet.has("arc") and gm.arc:
		gm.arc.final_stand_share = 0.0
		gm.arc.final_stand_project_s = 0.0
		gm.arc.overtime_seconds = 0.0
		gm.arc.time_cap_seconds = 0.0
		_quiet["arc"] = true
	if not _quiet.has("command"):
		var command := gm.get_parent().get_node_or_null("SquadCommand") if gm.get_parent() else null
		if command:
			command.process_mode = Node.PROCESS_MODE_DISABLED
			_quiet["command"] = true
	if not _quiet.has("depot"):
		var depot := CartDepot.of(self)
		if depot and depot.ready_for_play:
			depot.clear()
			_quiet["depot"] = true

## An order given before the commander was switched off would send a bot to an inert flag (OrderGoal comes first)
func _drop_orders() -> void:
	for node in get_tree().get_nodes_in_group("characters"):
		var brain := (node as Node).get_node_or_null("BotBrain") as BotBrain
		if brain and brain.order != null:
			brain.order = null

func _place_cart(delta: float) -> void:
	if cart == null:
		return
	var at := s
	if gm.net_role == GameManager.NetRole.CLIENT:
		_shown_s = s if absf(s - _shown_s) > 5.0 else lerpf(_shown_s, s, minf(1.0, delta * 8.0))
		at = _shown_s
	var was := cart.global_position
	cart.global_position = route.at(at)
	cart.rotation.y = route.yaw_at(at)
	cart.speed = was.distance_to(cart.global_position) / maxf(delta, 1e-6)
	cart.tilt_toward_ground(delta)

# ---- the bots --------------------------------------------------------------------------------------

## A bot with no fight and no order: attackers walk beside the cart, defenders stand at its nose and on the route
## ahead of it. Seeing an enemy, fighting and retreating stay BotBrain's own.
func steer_bot(brain: BotBrain, delta: float) -> bool:
	if route == null or cart == null or phase == PHASE_OVER:
		return false
	if NavigationServer3D.map_get_iteration_id(brain.nav_agent.get_navigation_map()) == 0:
		return true # the navigation map is not synchronized yet (a bot's first frame): it waits a frame
	var unit := brain.bot_character
	var want := brain._on_navmesh(spot_of(brain, _on_road.has(brain)))
	var goal: Vector3 = _goals.get(brain, Vector3.INF)
	if goal == Vector3.INF or goal.distance_to(want) > 1.5:
		goal = want
		_goals[brain] = goal
		_stuck_time.erase(brain)
	var here := unit.global_position
	var flat := Vector3(goal.x - here.x, 0.0, goal.z - here.z)
	if flat.length() < ARRIVE:
		brain._wish_velocity = Vector3.ZERO
		brain._scan(delta)
		_stuck_time.erase(brain)
		_stuck_long.erase(brain)
		return true
	brain.target_flag = null
	if brain._route.is_empty() or not (brain._route.back() as Vector3).is_equal_approx(goal):
		brain._route = [goal]
		brain.nav_agent.target_position = goal
	if brain._follow_route(brain.difficulty.travel_speed_scale, delta):
		# the path is done (its arrival radius, or its end short of an unreachable spot) and the spot is a step away:
		# the last step straight only on a clear line at hip height; else the spot is behind a corner, and the bot
		# takes the route's middle at the same place instead (the cart's road: clear by its making). Blocked there too, it
		# walks on, and B8 below moves it on
		if not _clear_line(unit, goal) and not _on_road.has(brain):
			_on_road[brain] = true
			_goals.erase(brain)
			brain._wish_velocity = Vector3.ZERO
			return true
		brain._wish_velocity = flat.normalized() * BaseCharacter.RUN_SPEED * brain.difficulty.travel_speed_scale
	# DECIDE_GOAL zeroes stuck_timer and B8's long clock after the steer (as the hunt of team_deathmatch.gd): carry both
	# over, so a bot wedged on a corner the navmesh does not know (the camp's stall, session 4) is moved on as in a walk
	brain.stuck_timer = _stuck_time.get(brain, 0.0)
	brain._stuck_long = _stuck_long.get(brain, 0.0)
	brain.watch_for_stuck(delta, brain._wish_velocity)
	_stuck_time[brain] = brain.stuck_timer
	_stuck_long[brain] = brain._stuck_long
	return true

## A walker fits along the line from `unit` to `goal` at hip height (Environment only: units do not block)
func _clear_line(unit: BaseCharacter, goal: Vector3) -> bool:
	var hip := Vector3(0.0, 0.9, 0.0)
	var query := PhysicsRayQueryParameters3D.create(unit.global_position + hip, Vector3(goal.x, unit.global_position.y, goal.z) + hip, 1)
	query.exclude = [unit.get_rid(), cart.get_rid()] # the cart moves: walkers slide round it, the navmesh does not know it
	return unit.get_world_3d().direct_space_state.intersect_ray(query).is_empty()

## Where a bot of either side wants to stand now
func spot_of(brain: BotBrain, on_road: bool = false) -> Vector3:
	var unit := brain.bot_character
	var bid := brain.get_instance_id()
	if not _slots.has(bid):
		var k := 0
		for oid in _slots:
			var other := instance_from_id(oid)
			if is_instance_valid(other) and (other as BotBrain).bot_character.team == unit.team:
				k += 1
		_slots[bid] = k
	var slot: int = _slots[bid]
	var side := 1.0 if slot % 2 == 0 else -1.0
	var at: float
	var lateral: float
	if unit.team == attackers:
		at = s - 0.5 - float(slot / 2) * 1.2
		lateral = 1.6 * side
	else:
		# slots 0 / 1 at the nose (two sides), 2-4 further up: 0, 0, 2, 5, 8 m past a base, so no two share a point
		var ahead := 0.0 if slot < 2 else 2.0 + float(slot - 2) * 3.0
		at = (setup_line if phase == PHASE_SETUP else maxf(s + 3.0, DEFEND_FROM)) + ahead
		lateral = 1.2 * side
	if on_road: # the route's middle, clear of the cart's body (its tail is about 2.4 m behind s, its mule's nose 3.5 ahead)
		at = minf(at, s - 3.0) if unit.team == attackers else maxf(at, s + 4.0)
		lateral = 0.0
	at = clampf(at, 0.0, route.length())
	return route.at(at) + route.side_at(at) * lateral

## The spot a bot walks to now (INF when it has none): the sims read it
func goal_of(brain: BotBrain) -> Vector3:
	return _goals.get(brain, Vector3.INF)

# ---- the client, the HUD --------------------------------------------------------------------------------

## A client: the server's state (EscortNet.decode)
func apply_state(d: Dictionary) -> void:
	if int(d.round_index) != round_index or route == null:
		round_index = int(d.round_index)
		attackers = int(d.attackers)
		_make_route()
		_shown_s = float(d.s)
	phase = int(d.phase)
	phase_time = float(d.phase_time)
	s = float(d.s)
	clock = float(d.clock)
	in_overtime = bool(d.get("overtime", false))
	passed = int(d.passed)
	pushers = int(d.pushers)
	contested = bool(d.contested)
	results = d.results
	winner = int(d.winner)

func _dress(hud: HUD) -> void:
	hud.announce("%s  -  ESCORT: push the cart through A, B and C, then stop theirs" % MapRegistry.active().display_name.to_upper(), Color(1.0, 0.97, 0.9), 5.0)
	hud.blue_progress_bar.max_value = TICKETS
	hud.red_progress_bar.max_value = TICKETS
	var banner := hud.get_node_or_null("TopBanner") as Control
	if banner == null:
		return
	_label = _line(banner, "EscortClock", 31.0) # between the ticket bars and the flag badges
	_camp = _line(banner, "EscortCamp", 136.0) # under the announcer

func _line(banner: Control, title: String, top: float) -> Label:
	var l := Label.new()
	l.name = title
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", 15)
	l.set_anchors_preset(Control.PRESET_CENTER_TOP)
	l.offset_left = -270.0
	l.offset_right = 270.0
	l.offset_top = top
	l.offset_bottom = top + 20.0
	banner.add_child(l)
	return l

func _show() -> void:
	if _label == null or route == null:
		return
	var left := maxi(0, ceili(SETUP_S - phase_time if phase == PHASE_SETUP else clock))
	var ot := in_overtime and phase == PHASE_PUSH
	if ot and not _shown_overtime and _hud:
		_hud.announce("OVERTIME: %s ON THE CART - THE ATTACK GOES ON WHILE THEY TOUCH IT" % ("BLUE" if attackers == 0 else "RED"), Color(1.0, 0.85, 0.4), 3.0)
	_shown_overtime = ot
	var time := "OVERTIME" if ot else "%s%d:%02d" % ["SETUP " if phase == PHASE_SETUP else "", left / 60, left % 60]
	var text := "ROUND %d  -  %s ATTACKS  -  %s  -  CART %d %%%s" % [round_index + 1, "BLUE" if attackers == 0 else "RED",
		time, roundi(100.0 * s / maxf(1.0, route.length())), "  -  CONTESTED" if contested else ""]
	var camp := ""
	var p := _menu.player() if _menu and phase == PHASE_SETUP else null
	if p and not p.health_component.is_dead and Roles.of(p) and in_zone(p):
		var key := "ROLE" if p.touch and p.touch.active else AccessInput.label_of(AccessInput.binding_of(EscortRoleMenu.ACTION))
		camp = "IN CAMP: [%s] CHANGE ROLE (%s)" % [key.to_upper(), Roles.of(p).display_name.to_upper()]
	if text != _text:
		_text = text
		_label.text = text
	if camp != _camp.text:
		_camp.text = camp
