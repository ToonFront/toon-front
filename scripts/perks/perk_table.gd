class_name PerkTable
extends Resource
# The perks of the match (data/perks/perk_table.tres): 3 minor and 3 major at first ship, 12 in the end state
# (GAME_DESIGN 6). A crew that reaches level 2 is offered two of the minor ones, at level 3 two of the major ones.
# Also the bots' preference order, per map with a default, and the one function that puts a perk set on a unit.

const PATH := "res://data/perks/perk_table.tres"
const OFFER_SIZE: int = 2

@export var perks: Array[PerkDef] = []
## Map id -> the perk ids in the order a bot crew prefers them ("default" when the map has no row). The default pick
## when a human lets the pick time out is the same choice.
@export var bot_order: Dictionary = {}

static var _table: PerkTable = null

static func table() -> PerkTable:
	if _table == null:
		_table = load(PATH) as PerkTable
	return _table

static func by_id(perk_id: StringName) -> PerkDef:
	for perk in table().perks:
		if perk.id == perk_id:
			return perk
	return null

## The perks a crew level offers from (level 2: minor, level 3: major)
static func of_tier(tier: int) -> Array[PerkDef]:
	return table().perks.filter(func(p: PerkDef) -> bool: return p.tier == tier)

## The index of a perk in the table (the byte the network sends), -1 when it is not in it
static func index_of(perk: PerkDef) -> int:
	return table().perks.find(perk)

## The offer's card a bot crew takes on `map_id`; also the pick when a human's time runs out
static func bot_choice(offer: Array, map_id: StringName) -> PerkDef:
	var order: Array = table().bot_order.get(String(map_id), table().bot_order.get("default", []))
	var best: PerkDef = null
	var best_rank := 1 << 30
	for perk: PerkDef in offer:
		var rank := order.find(String(perk.id))
		rank = rank if rank >= 0 else 1 << 20
		if rank < best_rank:
			best = perk
			best_rank = rank
	return best

## Puts a team's picked perks on one unit: the numbers on its weapons and the flags its body reads. Idempotent: it
## starts from the weapon's own numbers every time, so a unit that respawns or joins late gets the same result.
static func apply_to_unit(unit: BaseCharacter, picked: Array) -> void:
	var reload_scale := 1.0
	var holds := false
	for perk: PerkDef in picked:
		reload_scale *= perk.reload_time_scale
		holds = holds or perk.bandage_holds_under_fire
	for weapon in unit.weapons:
		if not weapon.stats.has_meta(&"perk_base_reload_time"):
			weapon.stats.set_meta(&"perk_base_reload_time", weapon.stats.reload_time)
		weapon.stats.reload_time = float(weapon.stats.get_meta(&"perk_base_reload_time")) * reload_scale
	unit.bandage_holds_under_fire = holds

## The product of one scale over a perk set (1.0 for an empty set)
static func scale_of(picked: Array, field: String) -> float:
	var out := 1.0
	for perk: PerkDef in picked:
		out *= float(perk.get(field))
	return out

## The largest bandage-share radius in a perk set (0 = none)
static func share_radius(picked: Array) -> float:
	var out := 0.0
	for perk: PerkDef in picked:
		out = maxf(out, perk.bandage_share_radius)
	return out

static func refills_on_kill(picked: Array) -> bool:
	return picked.any(func(p: PerkDef) -> bool: return p.refill_on_kill)
