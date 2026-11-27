class_name LifeRules
extends RefCounted
# Two rules of a unit's life (GAME_DESIGN 7.1, 7.4; PRD 3.3), ticked from BaseCharacter.process_abilities_and_buffs,
# so they run where the match rules run: offline for every unit, and on the server for every seat. A net client never
# ticks them (its health comes from the server), so it never guards or heals on its own.
#
# Regeneration: 8 s after the last damage (a burn tick is damage, a bandage is not), 10 HP a second. Any loss of HP
# restarts the clock, also one that bypasses take_damage (a test or a rule that sets current_hp lower): a bandage
# check that drops a unit to 50 HP measures the bandage alone for 8 s.
# Spawn protection: 2.0 s from a respawn, ended at once by the unit's first shot, a bandage or a barrel, or by
# standing in a flag zone its team does not hold. While it lasts the hit boxes are off (layer 0): rounds pass through,
# so there is no damage, no hit marker and no burn, offline, on the server and in lag compensation alike.

const META := &"life_rules"
const REGEN_DELAY_S: float = 8.0
const REGEN_PER_S: float = 10.0
const PROTECT_S: float = 2.0
const HIT_BOX_LAYER: int = 8 # HitBox._ready's layer

var since_damage: int = 1 << 30 # ticks since the last damage
var guard_left: int = 0 # ticks of protection still to run
var _last_hp: float = 0.0 # HP at the end of the last tick: a drop since then is damage
## Protections started and how each ended (the checks read them)
var guards: int = 0
var last_guard_end: StringName = &""

var _unit: BaseCharacter = null

static func of(unit: BaseCharacter) -> LifeRules:
	if unit.has_meta(META):
		return unit.get_meta(META)
	var r := LifeRules.new()
	r._unit = unit
	r._last_hp = unit.health_component.max_hp # first seen below full: it has lost HP, so the clock starts now
	unit.set_meta(META, r)
	unit.health_component.damage_taken.connect(func(_a: float, _h: bool, _by: Node) -> void: r.since_damage = 0)
	unit.respawned.connect(r._on_respawned)
	unit.ability_bandage_used.connect(r.end_guard.bind(&"ability"))
	unit.ability_blazing_used.connect(r.end_guard.bind(&"ability"))
	for weapon in unit.weapons:
		weapon.shot_fired.connect(func(_blazing: bool) -> void: r.end_guard(&"shot"))
	return r

static func ticks(seconds: float) -> int:
	return roundi(seconds * Engine.physics_ticks_per_second)

## One tick of the unit's life rules (BaseCharacter.process_abilities_and_buffs)
static func tick(unit: BaseCharacter, delta: float) -> void:
	of(unit)._tick(delta)

func is_guarded() -> bool:
	return guard_left > 0

func _tick(delta: float) -> void:
	var health := _unit.health_component
	if health.is_dead:
		return
	if guard_left > 0:
		guard_left -= 1
		if guard_left == 0:
			end_guard(&"time")
		elif _in_foreign_zone():
			end_guard(&"flag")
	since_damage = 1 if health.current_hp < _last_hp else since_damage + 1 # the tick of the loss is tick 1
	if since_damage >= ticks(REGEN_DELAY_S) and health.current_hp < health.max_hp:
		health.heal(REGEN_PER_S * delta)
	_last_hp = health.current_hp

func _on_respawned() -> void:
	since_damage = 1 << 30
	guard_left = ticks(PROTECT_S)
	guards += 1
	_set_hit_boxes(0)

func end_guard(why: StringName) -> void:
	if guard_left <= 0 and why != &"time":
		return
	guard_left = 0
	last_guard_end = why
	_set_hit_boxes(HIT_BOX_LAYER)

func _set_hit_boxes(layer: int) -> void:
	for box in _unit.hit_boxes.get_children():
		if box is HitBox:
			(box as HitBox).collision_layer = layer

# Standing where it would capture or contest: a flag zone its team does not hold. The flags are read by duck type,
# never by the name CapturePoint: this file is in the character chain (BaseCharacter.tick), and CapturePoint names
# Roles, whose chain reaches bot.tscn: a load cycle on base_character.tscn (check.sh red after moves met roles).
func _in_foreign_zone() -> bool:
	var mine: int = 1 if _unit.team == BaseCharacter.Team.BLUE else 2 # CapturePoint.OwnerTeam.BLUE / RED
	for flag in _unit.get_tree().get_nodes_in_group("capture_points"):
		if flag.has_method("occupants_of") and int(flag.get("current_owner")) != mine and (flag.call("occupants_of", mine) as Array).has(_unit):
			return true
	return false
