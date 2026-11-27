class_name SiegeCarriers
extends RefCounted
# The carriers of a Harbour Siege (GAME_DESIGN 9.3): enemy bots that walk a powder keg (SiegeKeg) to a crew flag at
# half speed and fire their sidearm on the way. BotBrain hands a carrier's frame to `think` through SiegeHooks (one
# line in bot_brain.gd, before RideHooks), because MatchMode.steer is only asked when a bot has nothing in sight.
#
# Which enemies carry (the Director asks `wants`): one carrier on the field at a time (design note 7, trial G2): the
# first enemy fielded while no keg is up carries, so the next comes when the last one is down or has delivered; on a
# boss wave the boss itself carries the great keg. The DOUBLE step mirrors each hit the carrier lands (`mirror`, on
# the crew's damage_taken), guarded so the mirror never mirrors itself.

## A carrier spawns this far or more from its flag (flat): a carrier at a flag is a clock, so the crew's kill time on
## it (3 shooters, 5 s to answer: about 10 s; a stepped-up one 8-9 s) must stay under its walk to the flag's zone at
## half speed (40 m: 10-12 s). Spawns 20 m from the crew alone let a carrier start beside an unguarded flag.
const MIN_SPAWN_M := 40.0
## A carrier fires at a crew member it sees within this reach (its sidearm)
const FIRE_REACH := 30.0
const SIDEARM := 1 # RoleBody.SLOTS: primary, sidearm

static var _mirroring: bool = false

## `kegs_up`: the kegs on the field now (SiegeKeg.up)
static func wants(spent: int, boss: bool, kegs_up: int) -> bool:
	return spent == 0 if boss else kegs_up == 0

static func make(carrier: BaseCharacter, flag: CapturePoint, is_boss: bool) -> SiegeKeg:
	if carrier.weapons.size() > SIDEARM:
		carrier.switch_weapon(SIDEARM)
	return SiegeKeg.give(carrier, flag, is_boss)

## A carrier's frame: walk the keg to its flag, fire the sidearm at a crew member in sight. False for any other bot.
static func think(brain: BotBrain, seen: BaseCharacter, delta: float) -> bool:
	var unit := brain.bot_character
	var keg := SiegeKeg.of(unit)
	if keg == null:
		return false
	if keg.target == null or keg.target.current_owner != CapturePoint.OwnerTeam.BLUE:
		keg.target = _held_flag_near(unit)
		if keg.target == null:
			keg.drop() # no flag left to take: a plain enemy again
			return false
	if brain.target_flag != keg.target or brain._route.is_empty():
		brain.target_flag = keg.target
		brain._plan_route_to_flag(keg.target, false)
	brain._wish_velocity = Vector3.ZERO
	if brain._follow_route(SiegeKeg.SPEED_SCALE * brain.difficulty.travel_speed_scale, delta):
		brain._route.clear() # at the end of the route and not inside the zone yet: a new route next frame
	if seen and not seen.health_component.is_dead and unit.global_position.distance_to(seen.global_position) <= FIRE_REACH and brain.has_line_of_sight(seen):
		_fire(brain, seen, delta)
	else:
		brain.current_target = null
	unit.step_movement(brain._wish_velocity, delta)
	brain.watch_for_stuck(delta, brain._wish_velocity)
	return true

## The bot's own burst rhythm and reaction time, without its strafing (the keg sets the walk)
static func _fire(brain: BotBrain, target: BaseCharacter, delta: float) -> void:
	if target != brain.current_target:
		brain._reaction_timer = randf_range(brain.difficulty.reaction_time.x, brain.difficulty.reaction_time.y)
		brain.current_target = target
	var to := target.global_position - brain.bot_character.global_position
	to.y = 0.0
	brain._turn_toward(to.normalized(), brain.difficulty.turn_rate_combat, delta)
	var weapon := brain.bot_character.current_weapon
	if weapon == null or brain.burst_pause_timer > 0.0 or brain._reaction_timer > 0.0:
		return
	if brain.burst_remaining <= 0:
		brain.burst_remaining = randi_range(brain.difficulty.burst_rounds.x, brain.difficulty.burst_rounds.y)
	if weapon.can_fire():
		brain.burst_remaining -= 1
		var from_pos := brain.bot_character.global_position + Vector3(0.0, BotBrain.MUZZLE_HEIGHT, 0.0)
		brain.bot_character.fire_weapon(from_pos, (BotBrain.sample_aim_point(target, brain.difficulty) - from_pos).normalized())
		if brain.burst_remaining <= 0:
			brain.burst_pause_timer = brain.difficulty.burst_pause

## The DOUBLE step: a hit from a carrier that reached it lands a second time (on the crew's damage_taken)
static func mirror(amount: float, head: bool, attacker: Node, victim: BaseCharacter) -> void:
	if _mirroring or victim.health_component.is_dead:
		return
	var keg := SiegeKeg.of(attacker)
	if keg == null or keg.step < SiegeKeg.Step.DOUBLE:
		return
	_mirroring = true
	victim.health_component.take_damage(amount, head, attacker)
	_mirroring = false

static func _held_flag_near(unit: BaseCharacter) -> CapturePoint:
	var best: CapturePoint = null
	for node in unit.get_tree().get_nodes_in_group("capture_points"):
		var flag := node as CapturePoint
		if flag and flag.current_owner == CapturePoint.OwnerTeam.BLUE and (best == null
				or SiegeKeg.flat(flag.global_position, unit.global_position) < SiegeKeg.flat(best.global_position, unit.global_position)):
			best = flag
	return best
