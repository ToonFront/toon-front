class_name SiegeCrew
extends Node
# The crew's lives in a Harbour Siege (GAME_DESIGN 9.3): the downed state and the round's revives. Server or offline.
#
# A crew member that drops in a wave is DOWNED while the round has a revive left: down (is_dead, so enemies leave it
# and the "whole crew down" rule counts it), but a mate brings it back with REVIVE_HP of its health. The revive rule is
# ONE rule offline and online, with no hold (2026-11-23): a USE press within REVIVE_M of a downed mate starts a
# revive; it completes REVIVE_S later if the reviver stays within REVIVE_M and does not fire. Moving out of reach,
# firing or being downed cancels it. Each revive spends one of the round's REVIVES (6). A downed mate bleeds out after
# BLEED_S; with no revive left a fall is final. Either way it is out until the break, when the boat brings back
# everyone who went down (HarbourSiegeMode.break_started).
#
# Who presses: offline the Player (player.gd asks SiegeHooks.reviving on a USE press before the cart, so a downed mate
# in reach wins), online the server on a remote player's USE press, and the crew's bots (`bot_think`: the nearest free
# bot goes to a downed mate, presses, and kneels by it, guns down).
# While a unit revives it carries the meta CLIP_META = "revive" (feature clips' kneeling clip, played where present).

const REVIVES := 6
const REVIVE_M := 2.0
const REVIVE_S := 3.0
const REVIVE_HP := 0.5
const BLEED_S := 30.0
## A crew bot answers a downed mate within this reach
const ANSWER_M := 40.0
## A revive waits while an enemy is in view this near the reviver: the bot fights first (design note 4). 12 m is about
## half the crew sheets' engagement range (25-28 m): a nearer enemy downs a kneeling bot in its 3 s revive.
const FIGHT_FIRST_M := 12.0
const CLIP_META := &"siege_clip"

## The siege now running (null outside one): the hooks ask it
static var current: SiegeCrew = null

var mode: HarbourSiegeMode = null
var revives_left: int = REVIVES
## downed unit -> seconds until it bleeds out
var downed: Dictionary = {}
## reviver -> [downed unit, seconds since the press, the reviver's last-shot ticks at the press]
var reviving: Dictionary = {}
## [match_time, reviver, revived, seconds from the fall] of every revive (the sims and the staged check read it)
var log_rows: Array = []
var _fell_at: Dictionary = {}

func _ready() -> void:
	current = self
	for unit in mode.crew:
		watch(unit)

## A crew member's falls count from now on (the landing crew, or a seat taken later: HarbourSiegeMode.adopt)
func watch(unit: BaseCharacter) -> void:
	unit.health_component.died.connect(_on_fell.bind(unit))

func _exit_tree() -> void:
	if current == self:
		current = null

func new_round() -> void:
	revives_left = SiegeShop.revives(mode) if mode else REVIVES # + the Medic's chest

func is_downed(unit: BaseCharacter) -> bool:
	return downed.has(unit)

func _on_fell(_killer: Node, unit: BaseCharacter) -> void:
	if mode.run and mode.run.in_wave() and revives_left > 0:
		downed[unit] = BLEED_S
		_fell_at[unit] = mode.gm.match_time

func _physics_process(delta: float) -> void:
	for unit: BaseCharacter in downed.keys():
		downed[unit] -= delta
		if downed[unit] <= 0.0 or not is_instance_valid(unit):
			downed.erase(unit)
	for reviver: BaseCharacter in reviving.keys():
		var row: Array = reviving[reviver]
		if not _keeps(reviver, row):
			_stop(reviver)
			continue
		row[1] += delta
		if row[1] >= REVIVE_S:
			_revive(reviver, row[0])

## A revive goes on while the reviver is up, the mate still downed and within REVIVE_M, a revive is left, and the
## reviver has not fired since the press
func _keeps(reviver: BaseCharacter, row: Array) -> bool:
	return is_instance_valid(reviver) and not reviver.health_component.is_dead and revives_left > 0 \
		and downed.has(row[0]) and is_instance_valid(row[0]) \
		and SiegeKeg.flat(reviver.global_position, row[0].global_position) <= REVIVE_M and _shots(reviver) == row[2]

## The tick of each weapon's last round: a change since the press means the reviver fired
static func _shots(unit: BaseCharacter) -> Array:
	var out: Array = []
	for w: WeaponBase in unit.weapons:
		if is_instance_valid(w):
			out.append(w.sim_tick - w.ticks_since_shot())
	return out

## `unit` left the match: off every list (a revive by it or of it ends)
func forget(unit: BaseCharacter) -> void:
	downed.erase(unit)
	_fell_at.erase(unit)
	reviving.erase(unit)
	for reviver in reviving.keys():
		if reviving[reviver][0] == unit:
			_stop(reviver)

## Everyone down is back (a break): no one is downed any more
func clear() -> void:
	downed.clear()
	for reviver: BaseCharacter in reviving.keys():
		_stop(reviver)

## The downed mate within REVIVE_M of `unit` (null when none)
func downed_near(unit: BaseCharacter, reach: float = REVIVE_M) -> BaseCharacter:
	var best: BaseCharacter = null
	for mate: BaseCharacter in downed:
		if mate != unit and is_instance_valid(mate) and SiegeKeg.flat(mate.global_position, unit.global_position) <= reach and (best == null
				or SiegeKeg.flat(mate.global_position, unit.global_position) < SiegeKeg.flat(best.global_position, unit.global_position)):
			best = mate
	return best

## `unit` pressed USE: a downed mate within REVIVE_M starts a revive (one already going goes on). True when the press
## went to a revive (USE then does nothing else); false leaves the press to the cart.
func press(unit: BaseCharacter) -> bool:
	if reviving.has(unit):
		return true
	if unit.health_component.is_dead or revives_left <= 0:
		return false
	var mate := downed_near(unit)
	if mate == null:
		return false
	reviving[unit] = [mate, 0.0, _shots(unit)]
	unit.set_meta(CLIP_META, &"revive")
	return true

func _stop(unit: BaseCharacter) -> void:
	reviving.erase(unit)
	if is_instance_valid(unit) and unit.has_meta(CLIP_META):
		unit.remove_meta(CLIP_META)

func _revive(by: BaseCharacter, mate: BaseCharacter) -> void:
	_stop(by)
	downed.erase(mate)
	revives_left -= 1
	log_rows.append([mode.gm.match_time, by, mate, mode.gm.match_time - float(_fell_at.get(mate, mode.gm.match_time))])
	mode.field(mate, mate.global_position + Vector3(0.0, 0.3, 0.0), mate.rotation.y)
	mate.health_component.current_hp = mate.health_component.max_hp * (SiegeShop.revive_hp(mode) if mode else REVIVE_HP) # the Ship's surgeon: 75 %
	mate.health_component.health_changed.emit(mate.health_component.current_hp, mate.health_component.max_hp)

# ---- the crew's bots ------------------------------------------------------------------------------------

## A crew bot's frame while a mate is down: the nearest free bot goes to it and kneels by it. False otherwise, and
## false while it sees an enemy within FIGHT_FIRST_M (it fights first).
static func bot_think(brain: BotBrain, seen: BaseCharacter, delta: float) -> bool:
	var crew := current
	var unit := brain.bot_character
	if crew == null or crew.downed.is_empty() or not crew.mode.crew.has(unit) or crew.revives_left <= 0:
		return false
	if seen and SiegeKeg.flat(unit.global_position, seen.global_position) <= FIGHT_FIRST_M:
		crew._stop(unit) # the revive waits (one under way too: the bot would fire, which ends it anyway)
		return false # the brain fights
	var mate: BaseCharacter = crew._claim(unit)
	if mate == null:
		return false
	var dist := SiegeKeg.flat(unit.global_position, mate.global_position)
	brain._wish_velocity = Vector3.ZERO
	if dist > REVIVE_M * 0.6:
		if brain._route.is_empty() or brain._route[-1].distance_to(mate.global_position) > 1.0:
			brain._route.clear()
			brain._route.append(brain._on_navmesh(mate.global_position))
			brain.nav_agent.target_position = brain._route[0]
		if brain._follow_route(brain.difficulty.travel_speed_scale, delta):
			# the path ends at the agent's arrival radius (about 1.7 m), short of the press: the last steps go straight in
			var to := mate.global_position - unit.global_position
			to.y = 0.0
			brain._wish_velocity = to.normalized() * BaseCharacter.RUN_SPEED * brain.difficulty.travel_speed_scale
	else:
		brain._route.clear()
		crew.press(unit) # once in reach; then it kneels, guns down, until the revive ends
	unit.step_movement(brain._wish_velocity, delta)
	brain.watch_for_stuck(delta, brain._wish_velocity)
	return true

## The downed mate `unit` answers: each downed mate is answered by its nearest free crew bot within ANSWER_M
func _claim(unit: BaseCharacter) -> BaseCharacter:
	if reviving.has(unit):
		return reviving[unit][0]
	var taken: Array = []
	for reviver: BaseCharacter in reviving:
		taken.append(reviving[reviver][0])
	for mate: BaseCharacter in downed:
		if is_instance_valid(mate) and not mate in taken and SiegeKeg.flat(mate.global_position, unit.global_position) <= ANSWER_M \
				and claimant(mate) == unit:
			return mate
	return null

## The crew bot that answers `mate`: the nearest one that is up, thinks (its brain runs) and revives no one
func claimant(mate: BaseCharacter) -> BaseCharacter:
	var nearest: BaseCharacter = null
	for other: BaseCharacter in mode.crew:
		if not is_instance_valid(other) or other.health_component.is_dead or reviving.has(other):
			continue
		var brain := other.get_node_or_null("BotBrain")
		if brain == null or not brain.is_physics_processing():
			continue
		if nearest == null or SiegeKeg.flat(other.global_position, mate.global_position) < SiegeKeg.flat(nearest.global_position, mate.global_position):
			nearest = other
	return nearest
