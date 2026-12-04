class_name CutlassRun
extends RefCounted
# Lane cutlass (ruling M-28, spec _rolepick/knife_q_spec.md; the design owner's answers of 2026-12-03 win over its defaults): the
# Corsair's Q, shown CUTLASS RUN (the id stays `flare`: contract 5, the wire index, the perk card P-1). The parked
# Blackout (kit/flare.gd) is reached only by its own suite cases (BLACKOUT_FOR_TESTS).
#   the call     BigMoment.call_out (follow): both teams hear it; WINDUP s later the run starts and lasts SECONDS
#   the Stealth  from the call to the first lunge (SlipAway's rule: hidden beyond 6 m, 1.2x pace)
#   a lunge      FIRE or the knife key in the run: the lock picks the foe under the aim (LOCK_HALF_DEG, LOCK_RANGE_M,
#                a clear line; an OPEN foe 25 deg / 9 m); a dash at LUNGE_SPEED to him (lock-on), resolved at ARRIVAL:
#                his back 120 deg -> a KO (Knife.KO_OVER); else Knife.FRONT and a STAGGER_S stagger once a victim a run
#   the chain    LUNGES at the start; every lunge KO refunds one (NO CAP: the design owner, 2026-12-03); a press with no lock
#                spends nothing
#   the end      the run's time, no lunge left, death, a stagger, a ride or a grapnel pull, or Q again
# No charge is added while a run is on (KitCharge._add asks running()). The rule runs where the sim runs (offline,
# the server). No RNG, no wall clock. Names no Roles / RoleState / BotBrain (duck-typed, as Knife and SlipAway).

const ID := &"flare"
const NAME := "CUTLASS RUN"
const WINDUP: float = 1.0
const SECONDS: float = 6.0
const RADIUS: float = 6.0 ## the area record's radius = the lock range (BigMoment.DEFS reads the same)
const LUNGES: int = 3
const LOCK_RANGE_M: float = 6.0
const LOCK_RANGE_OPEN_M: float = 9.0
const LOCK_HALF_DEG: float = 15.0
const LOCK_HALF_OPEN_DEG: float = 25.0
const HEIGHT_M: float = 1.6
const LUNGE_SPEED: float = 22.0
const LUNGE_STOP_M: float = 1.0
const FLIGHT_MAX_S: float = 0.4
const GAP_S: float = 0.6
const STAGGER_S: float = 0.6
const CHEST_Y: float = 1.1
## EV_FX names (ruling R-1: by NAME): the run on the body (renewed), a lunge's trail
const FX := &"cutlass"
const FX_LUNGE := &"lunge"
const FX_SECONDS: float = 0.5
const LUNGE_FX_SECONDS: float = 0.25

## The parked Blackout: true only inside its own suite cases (deadeye blackout_cases)
static var BLACKOUT_FOR_TESTS: bool = false
## A suite's planted fault (&"" in the game): no_call, windup0, nearest, spend_dry, ko_half, back_at_press,
## stagger_every, front80, cap2, stagger_keeps, charge_on, open_all, no_cloak, clock_all; CutlassBot reads no_b1, clock_off, no_face
static var plant: StringName = &""
## The A/B prints (fixed keys and a fixed-size histogram: the server runs for days, leak_soak)
static var stats: Dictionary = {}
## Presses that found no lock or came in the wind-up (T4 reads it)
static var dry_clicks: int = 0

## One run on a unit (RoleState.cutlass)
class Run extends RefCounted:
	var age: float = 0.0
	var lunges_left: int = LUNGES
	var refunds: int = 0
	## victim instance id -> true: staggered in this run (once a victim a run)
	var run_hit: Dictionary = {}
	var gap: float = 0.0
	var flying: bool = false
	var flight: float = 0.0
	var target: BaseCharacter = null
	var back_at_press: bool = false
	var lunges: int = 0
	var kos: int = 0
	var misses: int = 0
	var team: int = 0
	## the arrival's shot (NetSim returns it as that tick's shot), taken once
	var shot: Dictionary = {}
	## a bot's last lock target (CutlassBot: B1 per target)
	var bot_lock: BaseCharacter = null

static func reset_stats() -> void:
	stats = {"runs": 0, "lunges": 0, "kos": 0, "refunds": 0, "misses": 0, "longest": 0, "ko_hist": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"back_kos": 0, "front_hits": 0, "human_back_kos": 0,
		"ends": END_REASONS.duplicate(), "ends_left": END_REASONS.duplicate()}

## Why a run ended (spec 9, main 12-04: measure only): used = all lunges spent | time_lock = the time ran out with a lunge left and a
## foe in the lock | time_nolock = the same, nothing in the lock | death | stagger | ride_pull | role (changed role) | q (Q again).
## stats.ends counts runs by reason, stats.ends_left sums the lunges a run still had (the reasons with a lunge left pick the A/B change)
const END_REASONS := {"used": 0, "time_lock": 0, "time_nolock": 0, "death": 0, "stagger": 0, "ride_pull": 0, "role": 0, "q": 0}

static func _state(unit: Node) -> Node:
	return unit.get_node_or_null(^"RoleState") if unit and is_instance_valid(unit) else null

## The run on `unit`, or null
static func of(unit: Node) -> Run:
	var s := _state(unit)
	return s.get(&"cutlass") as Run if s else null

static func running(unit: Node) -> bool:
	return of(unit) != null

static func in_windup(unit: Node) -> bool:
	var r := of(unit)
	return r != null and r.age < WINDUP - 0.0005

## What the HUD and the bots read: lunges left (0: no run)
static func lunges_left(unit: Node) -> int:
	var r := of(unit)
	return r.lunges_left if r else 0

## A run is on as shown: the sim's run, or (a net client) the server's `cutlass` effect on the body
static func shown(unit: Node) -> bool:
	if running(unit):
		return true
	var fx := unit.get_node_or_null(^"KitFx") if unit else null
	return fx != null and float((fx.get(&"left") as Dictionary).get(FX, 0.0)) > 0.0

# ---- the stagger (contract 2, lane tools). Until the tools merge: a shim that reads and writes the same names ----

static var _ka_stagger: int = -1

## KitAbilities.stagger when lane tools is in the tree; else the shim: RoleState meta `stagger_left` (what
## BigMoment.staggered reads before the merge) and the weapon's wait (no round while staggered)
static func stagger(unit: BaseCharacter, seconds: float) -> void:
	if unit == null or unit.health_component.is_dead or seconds <= 0.0:
		return
	if _ka_stagger < 0:
		_ka_stagger = 0
		for m in (KitAbilities as Script).get_script_method_list():
			if m.name == "stagger":
				_ka_stagger = 1
	if _ka_stagger == 1:
		(KitAbilities as Script).call(&"stagger", unit, seconds)
		return
	var s := _state(unit)
	if s == null:
		return
	s.set_meta(&"stagger_left", maxf(float(s.get_meta(&"stagger_left", 0.0)), seconds))
	if unit.current_weapon:
		unit.current_weapon.fire_cooldown = maxf(unit.current_weapon.fire_cooldown, seconds)

static func staggered(unit: Node) -> bool:
	return BigMoment.staggered(unit)

# ---- the Q --------------------------------------------------------------------------------------------------

## KitAbilities.use_moment, the `flare` branch: the call, the Stealth, the run. False: nothing was used.
static func start(state: Node) -> bool:
	var unit: BaseCharacter = state.get(&"unit")
	if unit == null or unit.health_component.is_dead or staggered(unit) or unit.ride != null or state.get(&"pull") != null or running(unit):
		return false
	if plant != &"no_call":
		BigMoment.call_out(unit, ID, unit.global_position, RADIUS, WINDUP if plant != &"windup0" else 0.0, SECONDS)
	var r := Run.new()
	r.team = unit.team
	if plant == &"windup0":
		r.age = WINDUP
	state.set(&"cutlass", r)
	if plant != &"no_cloak":
		state.set(&"cloak_left", WINDUP + SECONDS)
		KitFx.mark(unit, SlipAway.FX, SlipAway.FX_SECONDS)
	KitFx.mark(unit, FX, FX_SECONDS)
	unit.health_component.died.connect(func(_k: Node) -> void: finish(state, &"death"), CONNECT_ONE_SHOT)
	if stats.is_empty():
		reset_stats()
	stats.runs += 1
	return true

## RoleState.use_moment and RoleLayer: Q while a run is on ends it (nothing comes back). True: it ended one.
## The state's role still has this Q (Roles.assign keeps the RoleState: a run must not outlive a role change)
static func corsair(state: Node) -> bool:
	var role: RoleDef = state.get(&"role")
	return role != null and role.moment != null and role.moment.id == ID

static func end_by_q(state: Node) -> bool:
	if state == null or state.get(&"cutlass") == null:
		return false
	finish(state, &"q" if corsair(state) else &"role")
	return corsair(state) # a role change ended the run: the new role's Q is its own (kitfeel party probe)

## The run ends: the Stealth goes, the rifle comes up, the lunges left are lost
static func finish(state: Node, why: StringName = &"q") -> void:
	var r := state.get(&"cutlass") as Run
	if r == null:
		return
	state.set(&"cutlass", null)
	var unit: BaseCharacter = state.get(&"unit")
	if is_instance_valid(unit):
		SlipAway.end(unit)
	if stats.is_empty():
		reset_stats()
	if why == &"time": # read-only: is a foe in the lock now (the A/B's end-reason print)
		why = &"time_lock" if is_instance_valid(unit) and lock(unit, -unit.global_basis.z) != null else &"time_nolock"
	var key := str(why)
	if stats.ends.has(key):
		stats.ends[key] += 1
		stats.ends_left[key] += r.lunges_left
	stats.lunges += r.lunges
	stats.kos += r.kos
	stats.refunds += r.refunds
	stats.misses += r.misses
	stats.longest = maxi(int(stats.longest), r.kos)
	(stats.ko_hist as Array)[mini(r.kos, 10)] += 1

# ---- the lock ------------------------------------------------------------------------------------------------

## A foe is OPEN to the lunge of `team`: marked by it, inside its live Boarding Party ring, or inside its bursting
## Pepper Pot cloud (spec section 4)
static func is_open(foe: BaseCharacter, team: int) -> bool:
	var tree := foe.get_tree()
	if SpotBoard.of(tree).is_marked_by(foe, team):
		return true
	if BigMoment.live(tree, &"boarding_party", foe.global_position, team):
		return true
	for node in tree.get_nodes_in_group(PepperCloud.GROUP):
		var cloud := node as PepperCloud
		if cloud and cloud.team == team and cloud.bursting() and cloud.covers(foe.global_position):
			return true
	return false

## The foe a lunge of `unit` along `direction` locks onto, or null: the smallest flat angle to the aim within the
## cone and range (an open foe: wider and farther), |dy| <= HEIGHT_M, a clear line chest to chest; ties by distance
static func lock(unit: BaseCharacter, direction: Vector3) -> BaseCharacter:
	var aim := Vector3(direction.x, 0.0, direction.z)
	if aim.length() < 0.001:
		aim = -unit.global_basis.z
	aim = aim.normalized()
	if plant == &"nearest":
		return Knife.target(unit, direction, LOCK_RANGE_M)
	var space := unit.get_world_3d().direct_space_state
	var best: BaseCharacter = null
	var best_ang := INF
	var best_d := INF
	for node in unit.get_tree().get_nodes_in_group("characters"):
		var foe := node as BaseCharacter
		if foe == null or foe == unit or foe.team == unit.team or foe.health_component.is_dead:
			continue
		var to := foe.global_position - unit.global_position
		var flat := Vector3(to.x, 0.0, to.z)
		var d := flat.length()
		if absf(to.y) > HEIGHT_M:
			continue
		var open := plant == &"open_all" or is_open(foe, unit.team)
		if d > (LOCK_RANGE_OPEN_M if open else LOCK_RANGE_M):
			continue
		var ang := 0.0 if d < 0.001 else rad_to_deg(acos(clampf(aim.dot(flat / d), -1.0, 1.0)))
		if ang > (LOCK_HALF_OPEN_DEG if open else LOCK_HALF_DEG) + 0.0001:
			continue
		if ang > best_ang + 0.0001 or (absf(ang - best_ang) <= 0.0001 and d >= best_d):
			continue
		var ray := PhysicsRayQueryParameters3D.create(unit.global_position + Vector3(0.0, CHEST_Y, 0.0), foe.global_position + Vector3(0.0, CHEST_Y, 0.0), 1)
		ray.exclude = [unit.get_rid(), foe.get_rid()]
		if not space.intersect_ray(ray).is_empty():
			continue
		best = foe
		best_ang = ang
		best_d = d
	return best

# ---- the press, the flight, the arrival ----------------------------------------------------------------------

## A lunge press of `unit` along `direction` (FIRE or the knife key in a run; Knife.press hands over). Returns {}:
## the hit is at the arrival (step), never at the press. True in `pressed()`'s sense: a lunge left the hand.
static func press(unit: BaseCharacter, direction: Vector3) -> bool:
	var r := of(unit)
	if r == null or unit.health_component.is_dead:
		return false
	if r.age < WINDUP - 0.0005 or r.flying or r.gap > 0.0 or r.lunges_left <= 0:
		dry_clicks += 1
		return false
	var foe := lock(unit, direction)
	if foe == null:
		dry_clicks += 1
		if plant == &"spend_dry":
			r.lunges_left -= 1
			r.gap = GAP_S
		return false
	r.lunges_left -= 1
	r.lunges += 1
	r.gap = GAP_S
	r.flying = true
	r.flight = 0.0
	r.target = foe
	r.back_at_press = Knife.from_behind(foe, unit.global_position)
	SlipAway.end(unit)
	var s := _state(unit)
	s.set(&"stab_left", GAP_S)
	s.set(&"lunge_push", Vector3.ZERO)
	KitFx.mark(unit, FX_LUNGE, LUNGE_FX_SECONDS)
	KitFx.mark(unit, Knife.FX, Knife.FX_SECONDS)
	return true

## NetSim.step, one line: FIRE presses a lunge in a run; the arrival of a lunge is this tick's shot
static func net_tick(unit: BaseCharacter, fire_pressed: bool, direction: Vector3, shot: Dictionary) -> Dictionary:
	var r := of(unit)
	if r == null and not shot.is_empty():
		return shot
	if r != null and fire_pressed:
		press(unit, direction)
	return take_shot(unit) if shot.is_empty() else shot

## The arrival's shot, once (NetSim; a test)
static func take_shot(unit: BaseCharacter) -> Dictionary:
	var s := _state(unit)
	var r := s.get(&"cutlass") as Run if s else null
	var out: Dictionary = {}
	if r and not r.shot.is_empty():
		out = r.shot
		r.shot = {}
	elif s and s.has_meta(&"cutlass_shot"):
		out = s.get_meta(&"cutlass_shot")
		s.remove_meta(&"cutlass_shot")
	return out

## Offline: the local player's FIRE in a run (Knife.tick_player calls in; the knife key reaches press via Knife.press)
static func tick_player(player: BaseCharacter, direction: Vector3) -> void:
	if running(player) and Input.is_action_just_pressed(&"shoot") and player.call(&"has_mouse_focus") == true \
			and not (player.get(&"net_driver") as Callable).is_valid():
		press(player, direction)

## KitAbilities.step, each tick of every unit: the stagger shim's clock; a run's clock, its flight and its end
static func step(state: Node, delta: float) -> void:
	if state.has_meta(&"stagger_left"):
		var left := float(state.get_meta(&"stagger_left")) - delta
		if left <= 0.0005:
			state.remove_meta(&"stagger_left")
		else:
			state.set_meta(&"stagger_left", left)
	var r := state.get(&"cutlass") as Run
	if r == null:
		return
	var unit: BaseCharacter = state.get(&"unit")
	r.age += delta
	r.gap = maxf(0.0, r.gap - delta) if r.gap - delta > 0.0005 else 0.0
	if unit.health_component.is_dead or (staggered(unit) and plant != &"stagger_keeps") or unit.ride != null or state.get(&"pull") != null or not corsair(state):
		finish(state, &"death" if unit.health_component.is_dead else (&"stagger" if staggered(unit) and plant != &"stagger_keeps" else (&"ride_pull" if unit.ride != null or state.get(&"pull") != null else &"role")))
		return
	KitFx.mark(unit, FX, FX_SECONDS)
	if unit.current_weapon:
		unit.current_weapon.fire_cooldown = maxf(unit.current_weapon.fire_cooldown, 0.1) # the rifle is lowered for the run
	if r.flying:
		_fly(state, r, unit, delta)
	if state.get(&"cutlass") == null:
		return
	if (r.lunges_left <= 0 and not r.flying) or r.age >= WINDUP + SECONDS - 0.0005:
		if r.flying: # the time ran out in a flight: it lands first
			return
		finish(state, &"used" if r.lunges_left <= 0 else &"time")

static func _fly(state: Node, r: Run, unit: BaseCharacter, delta: float) -> void:
	var foe := r.target
	r.flight += delta
	if foe == null or not is_instance_valid(foe) or foe.health_component.is_dead:
		r.flying = false
		r.misses += 1
		return
	var to := foe.global_position - unit.global_position
	var flat := Vector3(to.x, 0.0, to.z)
	var d := flat.length()
	var col: KinematicCollision3D = null
	if d > LUNGE_STOP_M:
		var stride := minf(LUNGE_SPEED * delta, d - LUNGE_STOP_M)
		unit.velocity.x = 0.0
		unit.velocity.z = 0.0
		col = unit.move_and_collide(flat / d * stride)
		d -= stride
	if d <= LUNGE_STOP_M + 0.001 or col != null or r.flight >= FLIGHT_MAX_S - 0.0005:
		r.flying = false
		_arrive(state, r, unit, foe)

## The lunge lands: a miss out of reach, a back KO, or a front hit and the stagger (once a victim a run)
static func _arrive(state: Node, r: Run, unit: BaseCharacter, foe: BaseCharacter) -> void:
	var to := foe.global_position - unit.global_position
	if Vector2(to.x, to.z).length() > Knife.REACH_M or absf(to.y) > HEIGHT_M:
		r.misses += 1
		return
	var back := r.back_at_press if plant == &"back_at_press" else Knife.from_behind(foe, unit.global_position)
	var bot_on_human := BotTag.is_bot(unit) and foe.is_player_controlled()
	if back and bot_on_human and plant != &"clock_off" and not DeadeyeBot.may_stab(unit, foe): # the human's fair death holds in a run (20 s clock), for BOT attackers only (the design owner, 12-03)
		back = false
	if back and plant == &"clock_all" and DeadeyeBot._clock(unit) - float(unit.get_meta(&"cutlass_plant_stab_at", -100.0)) < DeadeyeBot.HUMAN_BACK_STAB_EVERY_S:
		back = false # the planted fault: the clock on every attacker, a human too (the suite must FAIL on it)
	if back and plant == &"clock_all":
		unit.set_meta(&"cutlass_plant_stab_at", DeadeyeBot._clock(unit))
	var hc := foe.health_component
	var before: float = hc.current_hp
	var ko_over := 0.5 if plant == &"ko_half" else Knife.KO_OVER
	var front := 80.0 if plant == &"front80" else Knife.FRONT
	hc.take_damage(maxf(hc.max_hp, hc.current_hp) * ko_over if back else front, false, unit)
	unit.enemy_hit.emit(false)
	if stats.is_empty():
		reset_stats()
	if back:
		stats.back_kos += 1 if hc.is_dead else 0
		if bot_on_human:
			foe.set_meta(DeadeyeBot.HUMAN_STAB_AT, DeadeyeBot._clock(unit))
			foe.set_meta(DeadeyeBot.HUMAN_STABS, int(foe.get_meta(DeadeyeBot.HUMAN_STABS, 0)) + 1)
			stats.human_back_kos += 1 if hc.is_dead else 0
	else:
		stats.front_hits += 1
		var key := foe.get_instance_id()
		if not hc.is_dead and (not r.run_hit.has(key) or plant == &"stagger_every"):
			r.run_hit[key] = true
			stagger(foe, STAGGER_S)
	if hc.is_dead:
		r.kos += 1
		if plant != &"cap2" or r.refunds < 2:
			r.lunges_left += 1
			r.refunds += 1
	r.shot = {"hit": true, "position": foe.global_position + Vector3(0.0, CHEST_Y, 0.0), "is_headshot": false, "damage": before - hc.current_hp,
		"target": foe, "stab": true, "lunge": true, "from_behind": back, "cutlass": true}
	if r.lunges_left <= 0: # the last lunge: the run ends now, its shot stays for NetSim's next tick
		state.set_meta(&"cutlass_shot", r.shot)
		r.shot = {}

## Knife.press hands over in a run: the knife key is a lunge press; the hit comes at the arrival
static func knife(unit: BaseCharacter, direction: Vector3) -> Dictionary:
	press(unit, direction)
	return {}

## RoleLayer, the player's Q: true while a run is shown (offline it ends the run here; online the KIT_3 bit ends it)
static func q_in_run(state: Node) -> bool:
	var unit: Node = state.get(&"unit")
	if not shown(unit) or not corsair(state): # the run's FX outlives a role change by FX_SECONDS: the new role's Q is its own (kits)
		return false
	end_by_q(state)
	return true
