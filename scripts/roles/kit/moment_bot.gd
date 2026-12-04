class_name MomentBot
extends RefCounted
# Lane moments (BRIEF item 4): a bot keeps its Q for the right time. RoleBot._kit asks aim() when the Q is full
# (one line there); null means "not now". A bot fires only on a trigger:
#   crowd    FOES or more known foes within AREA
#   flag     the flag it stands at is turning: contested, or the other team is moving its bar
#   answer   a mate's Q was called within ANSWER_SECONDS and ANSWER_METRES (a human's call the same: the bot thinks
#            every RoleBot.THINK_SECONDS = 0.25 s, so the answer comes within 2 s), when its own Q fits
#   held     its Q was full through HOLD_SECONDS of fighting: the next fight or flag takes it, fit or not (no bot
#            holds a full Q longer than that)
# Each Q also has to FIT: a Boarding Party wants a mate in the ring, a Pepper Pot and a Blazing Barrel want a foe or
# a flag to land on. No wall clock, no RNG: the hold clock counts the bot's own think steps.

const FOES: int = 3
const AREA: float = 15.0
const ANSWER_SECONDS: float = 3.0
const ANSWER_METRES: float = 20.0
const HOLD_SECONDS: float = 45.0 # of COMBAT with a full Q (the brief's bar: never longer than 90)
const S := BotBrain.State

## RoleState -> seconds of fighting (COMBAT) with a full Q since it filled
static var held: Dictionary = {}
## Why the last Q of a bot fired, counted (the sims and the tests read it): crowd, flag, answer, held. All four keys
## from the start, so the static has a fixed size across matches (leak_soak, agent 12)
static var fired: Dictionary = {&"crowd": 0, &"flag": 0, &"answer": 0, &"held": 0}
## A test's planted fault (suite `moments`, plant=at_once): &"at_once" = the rule before this lane's, "a full Q goes
## on the first foe". Always &"" in the game.
static var plant: StringName = &""

## A state leaves `held` when it leaves the tree (agent 12): the static outlives the match (leak_soak: 4 -> 14 keys
## over 4 matches), and freed Object keys are unsafe in Godot 4.3 (tools/rolecheck/objkey_cycle_selftest.gd)
static func _forget_on_exit(state: RoleState) -> void:
	if state.has_meta(&"_mb_forget"):
		return
	state.set_meta(&"_mb_forget", true)
	state.tree_exiting.connect(func() -> void: held.erase(state))

## Where the bot's full Q points now, or null: keep it. `step`: the seconds since the last ask.
static func aim(brain: BotBrain, state: RoleState, step: float) -> Variant:
	var unit := state.unit
	if BigMoment.staggered(unit):
		return null
	if brain.current_state == S.COMBAT:
		if not held.has(state):
			_forget_on_exit(state)
		held[state] = float(held.get(state, 0.0)) + step
	var foes := RoleBot._known_foes(brain, KitAbilities.foes_near(unit.get_tree(), unit.team, unit.global_position, AREA))
	var why := trigger(brain, state, foes)
	if why == &"" or (why != &"held" and not fits(brain, state, foes, why)):
		return null
	var at: Variant = RoleBot._aim_at(foes, brain)
	if at == null:
		return null
	held.erase(state)
	fired[why] = int(fired.get(why, 0)) + 1
	return at

## The trigger that holds now, &"" for none
static func trigger(brain: BotBrain, state: RoleState, foes: Array) -> StringName:
	var unit := state.unit
	if foes.size() >= FOES or (plant == &"at_once" and not foes.is_empty()):
		return &"crowd"
	if RoleBot._on_flag(brain) and turning(brain.target_flag, unit.team):
		return &"flag"
	for m in BigMoment.heard(unit.get_tree(), unit.team, unit.global_position, ANSWER_SECONDS, ANSWER_METRES):
		if m.by != unit:
			return &"answer"
	if float(held.get(state, 0.0)) >= HOLD_SECONDS and (not foes.is_empty() or RoleBot._on_flag(brain)):
		return &"held"
	return &""

## The flag is contested, or the other team is moving its bar
static func turning(flag: CapturePoint, team: int) -> bool:
	if flag.is_contested:
		return true
	var taking := flag.capturing_team()
	return taking != CapturePoint.OwnerTeam.NEUTRAL and taking != CapturePoint.owner_for_team(team)

## The Q does something here
static func fits(brain: BotBrain, state: RoleState, foes: Array, why: StringName) -> bool:
	var unit := state.unit
	match state.role.moment.id:
		&"boarding_party": # the push: a mate in the ring, and a flag to take or a fight
			var mates := 0
			for node in unit.get_tree().get_nodes_in_group("characters"):
				var mate := node as BaseCharacter
				if mate and mate != unit and mate.team == unit.team and not mate.health_component.is_dead \
						and mate.global_position.distance_to(unit.global_position) <= KitAbilities.PARTY_RADIUS:
					mates += 1
			return mates >= 1
		&"pepper_pot", &"blazing_barrel": # the stop and the wall: a foe to land on, or the flag that is turning
			return not foes.is_empty() or why == &"flag"
	return not foes.is_empty() or RoleBot._on_flag(brain)
