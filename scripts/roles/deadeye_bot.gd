class_name DeadeyeBot
extends RefCounted
# Lane deadeye: what a bot Corsair does beyond BotBrain's and RoleBot's own rules (main's rulings D-11 and D-12).
# RoleBot calls in with one line a rule. RifleCharge, SlipAway and Knife never name this file (it names BotBrain).
#   the rifle    at range (BotBrain's fight and RoleBot's home band, unchanged)
#   the hunt     the fight target within HUNT_WITHIN_M that is ALONE (no other foe within ALONE_M of it) or TURNED
#                AWAY (the bot stands in its back arc) is prey: E (the Stealth), close in with the fire held, and the
#                knife when it is in reach (a lunge out of the Stealth). A foe in the knife's reach is stabbed at any time.
#   a human      is never stabbed from behind by a bot more than once in HUMAN_BACK_STAB_EVERY_S (his death stays
#                fair): the bots share one clock a human (a meta on his body, the match's SpotBoard clock)
#   the Blackout on a flag ring in the throw's reach with BLACKOUT_FOES known foes in it, or onto a foe who is winding
#                up a Q (the call is heard by both teams)
# No dice: the same match gives the same uses.

## The Stealth when a live foe the bot can see is this near
const CLOAK_AT_M: float = 8.0
## A static var, not a const: the lane's sweeps set it per run (suite arg hunt=); a match never changes it
static var HUNT_WITHIN_M: float = 26.0
const ALONE_M: float = 8.0
const HUMAN_BACK_STAB_EVERY_S: float = 20.0
const HUMAN_STAB_AT := &"corsair_back_stab_at"
## How many back stabs by bots a human took, and how many a bot held back (the measure prints both)
const HUMAN_STABS := &"corsair_back_stabs"
const HUMAN_HELD := &"corsair_back_stabs_held"
const BLACKOUT_FOES: int = 3

static func _clock(unit: Node) -> float:
	return SpotBoard.of(unit.get_tree()).clock

static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

## Whether `foe` is prey for the bot `unit` now (see the head)
static func is_prey(unit: BaseCharacter, foe: BaseCharacter) -> bool:
	if foe == null or not is_instance_valid(foe) or foe.health_component.is_dead or foe.team == unit.team:
		return false
	if _flat(foe.global_position, unit.global_position) > HUNT_WITHIN_M or not may_stab(unit, foe):
		return false
	if Knife.from_behind(foe, unit.global_position):
		return true
	for node in unit.get_tree().get_nodes_in_group("characters"):
		var other := node as BaseCharacter
		if other and other != foe and other.team == foe.team and not other.health_component.is_dead and _flat(other.global_position, foe.global_position) <= ALONE_M:
			return false
	return true

## The human's fair death: false when `foe` is a human, the stab would come from behind, and a bot's back stab hit
## him less than HUMAN_BACK_STAB_EVERY_S ago
static func may_stab(unit: BaseCharacter, foe: BaseCharacter) -> bool:
	if not foe.is_player_controlled() or not Knife.from_behind(foe, unit.global_position):
		return true
	return _clock(unit) - float(foe.get_meta(HUMAN_STAB_AT, -HUMAN_BACK_STAB_EVERY_S)) >= HUMAN_BACK_STAB_EVERY_S - 0.0005

## A bot's knife press at `foe` along `toward`. Empty: no press (the wait, out of reach, or the human's fair death).
static func stab(unit: BaseCharacter, foe: BaseCharacter, toward: Vector3) -> Dictionary:
	var reach := Knife.LUNGE_REACH_M if SlipAway.cloaked(unit) else Knife.REACH_M
	if Knife.ready_in(unit) > 0.0 or Knife.target(unit, toward, reach) != foe:
		return {}
	if not may_stab(unit, foe):
		foe.set_meta(HUMAN_HELD, int(foe.get_meta(HUMAN_HELD, 0)) + 1)
		return {}
	var hit := Knife.press(unit, toward)
	if hit.get("from_behind", false) and foe.is_player_controlled():
		foe.set_meta(HUMAN_STAB_AT, _clock(unit))
		foe.set_meta(HUMAN_STABS, int(foe.get_meta(HUMAN_STABS, 0)) + 1)
	return hit

## RoleBot.keep_range, each fight frame: true when the knife's half took this frame (a stab, or the cloaked run in).
## Not before the bot's reaction time to the target has run out (BotBrain._engage; bot contract B1), as a round.
## Off when a suite pins the base body (RoleBody.neutral), as RoleBot._home is: balance's mirrored duel (a Corsair
## against a Boarder, both with the SMG) went 0.47 -> 0.82 for blue with the hunt, the Stealth and the mark on.
static func hunt(brain: BotBrain, dist: float, toward: Vector3) -> bool:
	var unit := brain.bot_character
	if CutlassRun.running(unit): return CutlassBot.lunge(brain, toward) # lane cutlass: the lunges of the Q's run
	var foe := brain.current_target
	if RoleBody.neutral or brain._reaction_timer > 0.0 or not Knife.carries(unit) or foe == null or not is_instance_valid(foe) or foe.health_component.is_dead:
		return false
	if not stab(unit, foe, toward).is_empty():
		return true
	if not SlipAway.cloaked(unit) or not may_stab(unit, foe):
		return false
	brain._wish_velocity = BotBounds.keep_in(unit.global_position, toward * BaseCharacter.RUN_SPEED)
	brain.burst_pause_timer = maxf(brain.burst_pause_timer, 0.1) # a round would end the Stealth
	return true

## Whether the bot should press E now: its fight target is prey, or a foe it sees is within CLOAK_AT_M
static func wants_cloak(brain: BotBrain) -> bool:
	if RoleBody.neutral or brain._reaction_timer > 0.0: # the base body (a suite): the duel stays mirrored (as RoleBot._home); a
		return false # foe just met costs the reaction time first, as a round does (bot contract B1: the knife waited for nothing)
	var unit := brain.bot_character
	if brain.current_state == BotBrain.State.COMBAT and is_prey(unit, brain.current_target):
		return true
	for node in unit.get_tree().get_nodes_in_group("characters"):
		var foe := node as BaseCharacter
		if foe == null or foe.team == unit.team or foe.health_component.is_dead:
			continue
		if foe.global_position.distance_to(unit.global_position) <= CLOAK_AT_M and brain.has_line_of_sight(foe):
			return true
	return false

## Where a bot Corsair throws the Blackout (null: not now). `known`: the foes the bot knows of; `flags`: the ring
## middles; `calls`: the foes' Big Moment records (age, windup, by).
static func blackout_at(unit: BaseCharacter, known: Array, flags: Array, calls: Array) -> Variant:
	var me := unit.global_position
	for at: Vector3 in flags:
		if _flat(at, me) > KitAbilities.FLARE_RANGE:
			continue
		var inside := 0
		for f: BaseCharacter in known:
			if _flat(f.global_position, at) <= KitAbilities.FLARE_RADIUS:
				inside += 1
		if inside >= BLACKOUT_FOES:
			return at
	for m: Node3D in calls:
		var by: Variant = m.get(&"by")
		if float(m.get(&"age")) < float(m.get(&"windup")) and by is BaseCharacter and is_instance_valid(by) and not (by as BaseCharacter).health_component.is_dead \
				and _flat((by as BaseCharacter).global_position, me) <= KitAbilities.FLARE_RANGE:
			return (by as BaseCharacter).global_position
	return null

## RoleBot._kit: the Blackout is this file's (true: the Q is the flare, RoleBot's own Q rule stands back)
static func owns_moment(brain: BotBrain, state: RoleState) -> bool:
	if state.role.moment.id != Flare.ID:
		return false
	if not CutlassRun.BLACKOUT_FOR_TESTS: return CutlassBot.decide(brain, state) # lane cutlass: the CUTLASS RUN (scripts/roles/kit/cutlass_bot.gd)
	var unit := state.unit
	var known := RoleBot._known_foes(brain, KitAbilities.foes_near(unit.get_tree(), unit.team, unit.global_position, KitAbilities.FLARE_RANGE + KitAbilities.FLARE_RADIUS))
	var flags: Array = []
	for node in unit.get_tree().get_nodes_in_group("capture_points"):
		flags.append((node as Node3D).global_position)
	var calls: Array = []
	for node in unit.get_tree().get_nodes_in_group(BigMoment.GROUP):
		if node.get(&"team") != unit.team:
			calls.append(node)
	var at: Variant = blackout_at(unit, known, flags, calls)
	if at != null:
		var eye := RoleTools.eye(unit)
		state.use_moment(eye, ((at as Vector3) + Vector3(0.0, 0.3, 0.0) - eye).normalized())
	return true
