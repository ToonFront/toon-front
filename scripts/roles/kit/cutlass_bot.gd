class_name CutlassBot
extends RefCounted
# Lane cutlass (spec section 5): how a bot uses the CUTLASS RUN, and how a bot answers one. DeadeyeBot and RoleBot
# call in with one line each.
#   when       the Q is full, the bot is not staggered and its reaction time ran out (bot contract B1), on one trigger:
#              hunt    a prey (DeadeyeBot.is_prey) within PREY_M and at least CROWD known foes within CROWD_M
#              flag    the flag it stands on is turning and a known foe is within PREY_M
#              answer  a mate's Q call within 3 s and 20 m (BigMoment.heard) and an OPEN foe within ANSWER_M
#              held    the Q full through MomentBot.HOLD_SECONDS of COMBAT and a known foe within PREY_M
#   a lunge    the bot aims as it aims a round; the lock rule picks the foe as for a human. A NEW lock target costs the
#              reaction time first (BotBrain._engage); the same target pays only the gap. The human's fair death holds.
#   the victim a bot that hears an enemy run's call within HEAR_M, and fights no nearer foe, turns to face the place of
#              the call after its reaction time (it does not see through the Stealth)
# Only foes the bot may know (RoleBot._known_foes, B2). No dice: the clocks are the bot's own think steps.

const PREY_M: float = 9.0
const CROWD: int = 2
const CROWD_M: float = 15.0
const ANSWER_M: float = 12.0
const HEAR_M: float = 20.0
const HELD := &"cutlass_held"
const HEARD := &"cutlass_heard"
const S := BotBrain.State

## Why a bot's run started, counted (fixed keys: leak_soak). The tests and the A/B read it.
static var fired: Dictionary = {&"hunt": 0, &"flag": 0, &"answer": 0, &"held": 0}
## Bot presses held back by the human's fair death, and lock targets that cost a reaction time
static var held_for_human: int = 0
static var new_locks: int = 0

## DeadeyeBot.owns_moment: the Corsair's Q is this file's (true: RoleBot's own Q rule stands back)
static func decide(brain: BotBrain, state: RoleState) -> bool:
	var unit := state.unit
	if CutlassRun.running(unit) or not state.moment_ready() or CutlassRun.staggered(unit) or brain._reaction_timer > 0.0 or RoleBody.neutral:
		return true
	if brain.current_state == S.COMBAT:
		state.set_meta(HELD, float(state.get_meta(HELD, 0.0)) + RoleBot.THINK_SECONDS)
	var why := trigger(brain, state)
	if why == &"":
		return true
	var eye := RoleTools.eye(unit)
	if state.use_moment(eye, -unit.global_basis.z):
		state.set_meta(HELD, 0.0)
		fired[why] = int(fired.get(why, 0)) + 1
	return true

static func _known(brain: BotBrain, metres: float) -> Array[BaseCharacter]:
	var unit := brain.bot_character
	return RoleBot._known_foes(brain, KitAbilities.foes_near(unit.get_tree(), unit.team, unit.global_position, metres))

## The trigger that holds now, &"" for none
static func trigger(brain: BotBrain, state: RoleState) -> StringName:
	var unit := state.unit
	var near := _known(brain, PREY_M)
	if MomentBot.plant == &"at_once" and not _known(brain, CROWD_M).is_empty():
		return &"hunt"
	if not near.is_empty() and _known(brain, CROWD_M).size() >= CROWD:
		for f in near:
			if DeadeyeBot.is_prey(unit, f):
				return &"hunt"
	if not near.is_empty() and RoleBot._on_flag(brain) and MomentBot.turning(brain.target_flag, unit.team):
		return &"flag"
	for m in BigMoment.heard(unit.get_tree(), unit.team, unit.global_position, MomentBot.ANSWER_SECONDS, MomentBot.ANSWER_METRES):
		if m.by != unit:
			for f in _known(brain, ANSWER_M):
				if CutlassRun.is_open(f, unit.team):
					return &"answer"
			break
	if float(state.get_meta(HELD, 0.0)) >= MomentBot.HOLD_SECONDS and not near.is_empty():
		return &"held"
	return &""

## DeadeyeBot.hunt, each fight frame while a run is on: close in, hold the rifle, lunge when the lock and B1 allow
static func lunge(brain: BotBrain, toward: Vector3) -> bool:
	var unit := brain.bot_character
	var r := CutlassRun.of(unit)
	if r == null:
		return false
	brain.burst_pause_timer = maxf(brain.burst_pause_timer, 0.1) # the rifle is lowered for the run
	var foe := brain.current_target
	if foe and is_instance_valid(foe) and not foe.health_component.is_dead:
		var to := foe.global_position - unit.global_position
		if Vector2(to.x, to.z).length() > CutlassRun.LUNGE_STOP_M + 1.0:
			brain._wish_velocity = BotBounds.keep_in(unit.global_position, Vector3(to.x, 0.0, to.z).normalized() * BaseCharacter.RUN_SPEED)
	if r.age < CutlassRun.WINDUP or r.flying or r.gap > 0.0 or r.lunges_left <= 0:
		return true
	var lock := CutlassRun.lock(unit, toward)
	if lock == null:
		return true
	if lock != brain.current_target and CutlassRun.plant != &"no_b1": # B1 per target: a new lock target costs the reaction time first
		new_locks += 1
		brain._engage(lock)
		return true
	if brain._reaction_timer > 0.0 and CutlassRun.plant != &"no_b1":
		return true
	if CutlassRun.plant != &"clock_off" and lock.is_player_controlled() and Knife.from_behind(lock, unit.global_position) and not DeadeyeBot.may_stab(unit, lock):
		held_for_human += 1
		lock.set_meta(DeadeyeBot.HUMAN_HELD, int(lock.get_meta(DeadeyeBot.HUMAN_HELD, 0)) + 1)
		return true
	CutlassRun.press(unit, toward)
	return true

## RoleBot.tick, every frame of a bot: the victim's answer to an enemy run's call
static func face_run(brain: BotBrain, delta: float) -> void:
	if CutlassRun.plant == &"no_face": # a suite's planted fault (T17)
		return
	var unit := brain.bot_character
	var heard: Variant = unit.get_meta(HEARD) if unit.has_meta(HEARD) else null
	if heard == null:
		for node in unit.get_tree().get_nodes_in_group(BigMoment.GROUP):
			var m := node as BigMoment
			if m == null or m.quiet or m.id != CutlassRun.ID or m.team == unit.team or m.ended() or m.age > CutlassRun.WINDUP:
				continue
			if not is_instance_valid(m.by) or m.by.global_position.distance_to(unit.global_position) > HEAR_M:
				continue
			# where the call was (the record follows the Corsair; the bot knows only the place it heard)
			unit.set_meta(HEARD, [m.by.global_position, 0.0, m])
			return
		return
	var h: Array = heard
	var m: Variant = h[2]
	if not is_instance_valid(m) or (m as BigMoment).ended():
		unit.remove_meta(HEARD)
		return
	h[1] = float(h[1]) + delta
	var react := (brain.difficulty.reaction_time.x + brain.difficulty.reaction_time.y) * 0.5
	if float(h[1]) < react:
		return
	var at: Vector3 = h[0]
	var t := brain.current_target
	if brain.current_state == S.COMBAT and t and is_instance_valid(t) and not t.health_component.is_dead \
			and t.global_position.distance_to(unit.global_position) < at.distance_to(unit.global_position):
		return
	brain._note_threat(at)
	brain._turn_toward(at - unit.global_position, brain.difficulty.turn_rate_combat, delta)
