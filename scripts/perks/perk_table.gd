class_name PerkTable
extends Resource
# The perks of the match (data/perks/perk_table.tres). Lane perkpick (2026-12-03): a GENERAL pool (any role) and a
# ROLE pool (one minor and one major a role). At crew level 2 each unit is offered one general minor and its role's
# minor, at level 3 one general major and its role's major. Also the default-card order (a human's timeout), per map
# with a default, and the one function that puts a unit's perk set on its weapons and body.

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

## The general cards of a tier (card 1 of an offer draws from these)
static func general(tier: int) -> Array[PerkDef]:
	return table().perks.filter(func(p: PerkDef) -> bool: return p.tier == tier and p.pool == PerkDef.Pool.GENERAL)

## The role card of `role_id` at `tier` (card 2 of an offer), null when the table has none
static func role_card(role_id: StringName, tier: int) -> PerkDef:
	for perk in table().perks:
		if perk.pool == PerkDef.Pool.ROLE and perk.role == role_id and perk.tier == tier:
			return perk
	return null

## The index of a perk in the table (the byte the network sends), -1 when it is not in it
static func index_of(perk: PerkDef) -> int:
	return table().perks.find(perk)

## The default card of an offer on `map_id`: the pick when a human's time runs out (a ROLE card ranks as "role")
static func bot_choice(offer: Array, map_id: StringName) -> PerkDef:
	var order: Array = table().bot_order.get(String(map_id), table().bot_order.get("default", []))
	var best: PerkDef = null
	var best_rank := 1 << 30
	for perk: PerkDef in offer:
		var rank := order.find(String(perk.id) if perk.pool == PerkDef.Pool.GENERAL else "role")
		rank = rank if rank >= 0 else 1 << 20
		if rank < best_rank:
			best = perk
			best_rank = rank
	return best

## Puts a unit's own perks on it: the numbers on its weapons and the flags its body reads. Idempotent: it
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
