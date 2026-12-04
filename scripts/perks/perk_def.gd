class_name PerkDef
extends Resource
# One perk (GAME_DESIGN 6; lane perkpick 2026-12-03: each unit picks its own). At each crew level every unit is
# offered two cards: one GENERAL (any role) and one of its own ROLE. A minor perk (level 2) changes one number by
# 15 % or less, or adds a utility; a major perk (level 3) makes an ability behave differently. Never raw damage: no
# field here touches damage, fire rate, health or the burn. The files are data/perks/<id>.tres; PerkTable lists them.
# Every field left at its default changes nothing. A perk acts on its holder only (UnitPerks).

enum Tier { MINOR = 2, MAJOR = 3 } ## the crew level that offers the perk
enum Pool { GENERAL, ROLE } ## card 1 (any role) or card 2 (the holder's own role)

const SLOT_TOOL := &"tool"
const SLOT_GADGET := &"gadget"
const SLOT_MOMENT := &"moment"
## Which slots a stat can touch: a cooldown has a base (tool, gadget; the moment charges, it has none); readies is the
## Q's; a placed thing is the F tool's or the E gadget's; the bandage share is the gadget's
## Which kit slots of a role set a thing down that stays standing (main's ruling P-4): the "keep two placed" card binds
## to the first of these, the F tool before the E gadget. A role not listed places nothing, so such a card fits it nowhere.
const PLACING := {&"cook": [SLOT_TOOL], &"sapper": [SLOT_TOOL, SLOT_GADGET], &"lookout": [SLOT_GADGET]}
const STAT_SLOTS := {&"cooldown": [SLOT_TOOL, SLOT_GADGET], &"placed": [SLOT_TOOL, SLOT_GADGET], &"readies": [SLOT_MOMENT], &"share": [SLOT_GADGET]}

@export var id: StringName = &""
@export var display_name: String = "Perk"
## One line on the pick card. A role card's line is a template read against the holder's RoleDef (see text()):
## {slot} the name of the kit slot it touches, {tool} and {gadget} the role's F and E, {pct} the percent, {from} and
## {to} the slot's cooldown before and after
@export var blurb: String = ""
@export var tier: Tier = Tier.MINOR
@export var pool: Pool = Pool.GENERAL
## A ROLE card's role (Roles.ORDER id); "" for a general card
@export var role: StringName = &""
## A ROLE card's kit slot (lane perkpick, main's ruling P-1): which of the role's three buttons it touches, never a
## named ability: SLOT_TOOL (F, RoleDef.tool_*), SLOT_GADGET (E, RoleDef.gadget), SLOT_MOMENT (Q, RoleDef.moment).
## Another lane may change what a slot holds; the card follows the slot. "" for a general card.
@export var slot: StringName = &""

@export_group("Numbers (minor)")
## Reload time of every weapon (0.9 = 10 % faster)
@export var reload_time_scale: float = 1.0
## How fast a flag zone the holder stands in fills (1.1 = 10 % faster)
@export var capture_rate_scale: float = 1.0
## The cooldown of the kit slot the card names (0.85 = ready 15 % sooner; the bandage's too, the Cook's gadget)
@export var cooldown_scale: float = 1.0

@export_group("Behaviours (major)")
## > 0: a bandage also heals every live teammate within this many metres (the same 40 HP over 3 s)
@export var bandage_share_radius: float = 0.0
## Damage no longer interrupts a running bandage
@export var bandage_holds_under_fire: bool = false
## A kill refills the weapon in the killer's hands at once (a reload under way ends)
@export var refill_on_kill: bool = false
## Using the big moment (Q) also readies the holder's tool (F) and gadget (E) at once
@export var moment_readies_kit: bool = false
## Placed things (one Signal Bell, one sandbag wall a unit) the holder keeps standing beyond the one: 1 = two at once
@export var extra_placed: int = 0

const SCALE_FIELDS: Array[String] = ["reload_time_scale", "capture_rate_scale", "cooldown_scale"]

## The numbers this perk changes, as {name: scale}; a scale of 1.0 is left out
func scales() -> Dictionary:
	var out := {}
	for key: String in SCALE_FIELDS:
		if not is_equal_approx(get(key), 1.0):
			out[key] = get(key)
	return out

## The behaviours this perk switches on (names of the behaviour fields)
func behaviours() -> Array[String]:
	var out: Array[String] = []
	if bandage_share_radius > 0.0:
		out.append("bandage_share_radius")
	if bandage_holds_under_fire:
		out.append("bandage_holds_under_fire")
	if refill_on_kill:
		out.append("refill_on_kill")
	if moment_readies_kit:
		out.append("moment_readies_kit")
	if extra_placed > 0:
		out.append("extra_placed")
	return out

## What a ROLE card changes, as the stat it touches: cooldown, placed, readies or share ("" for a general card)
func stat() -> StringName:
	if not is_equal_approx(cooldown_scale, 1.0):
		return &"cooldown"
	if extra_placed > 0:
		return &"placed"
	if moment_readies_kit:
		return &"readies"
	if bandage_share_radius > 0.0:
		return &"share"
	return &""

## The slot's thing on `role`: its display name ("" when the role has no such slot)
static func slot_name(role: RoleDef, slot_id: StringName) -> String:
	if role == null:
		return ""
	match slot_id:
		SLOT_TOOL:
			return role.tool_name
		SLOT_GADGET:
			return role.gadget.display_name if role.gadget else ""
		SLOT_MOMENT:
			return role.moment.display_name if role.moment else ""
	return ""

## The slot an extra_placed card uses on `role`: the F tool when it places something, else the E gadget, "" when the
## role places nothing (main's ruling P-4: what is built stays, F wins when both are placed)
static func placed_slot(role: RoleDef) -> StringName:
	var slots: Array = PLACING.get(role.id, []) if role else []
	return slots[0] if not slots.is_empty() else &""

## The slot's base cooldown on `role` in seconds (0: none; the moment charges instead)
static func slot_cooldown(role: RoleDef, slot_id: StringName) -> float:
	if role == null:
		return 0.0
	if slot_id == SLOT_TOOL:
		return role.tool_cooldown
	if slot_id == SLOT_GADGET and role.gadget:
		return role.gadget.cooldown
	return 0.0

## The line the pick card shows, read against the holder's role: the template filled with the slot's name and the
## cooldown numbers. A general card, or a role card with no role to read, shows its blurb as it is.
func text(for_role: RoleDef) -> String:
	if pool != Pool.ROLE or for_role == null:
		return blurb
	var from := slot_cooldown(for_role, slot)
	return blurb.replace("{slot}", slot_name(for_role, slot)).replace("{tool}", for_role.tool_name).replace("{gadget}", slot_name(for_role, SLOT_GADGET)) \
		.replace("{pct}", str(roundi((1.0 - cooldown_scale) * 100.0))) \
		.replace("{from}", String.num(from, 1).trim_suffix(".0")).replace("{to}", String.num(from * cooldown_scale, 1).trim_suffix(".0"))

## Why this card does not fit `for_role`'s kit ("" when it does): its slot must exist on the role, its stat must be one
## that slot can have, a cooldown needs a base cooldown to scale, and its line must resolve. The resolve test (tests/
## suites/perkpick.gd) asks this of every role card, so a kit change in another lane that removes a slot fails there.
func resolve_error(for_role: RoleDef) -> String:
	if pool != Pool.ROLE:
		return ""
	if not [SLOT_TOOL, SLOT_GADGET, SLOT_MOMENT].has(slot):
		return "%s: slot \"%s\" is not a kit slot" % [id, slot]
	if slot_name(for_role, slot) == "":
		return "%s: the %s has no %s slot" % [id, for_role.id, slot]
	var what := stat()
	if what == &"":
		return "%s: changes no stat" % id
	if not (STAT_SLOTS[what] as Array).has(slot):
		return "%s: the stat %s cannot touch the %s slot" % [id, what, slot]
	if extra_placed > 0:
		var placed := placed_slot(for_role)
		if placed == &"":
			return "%s: the %s has no placed slot to keep two of" % [id, for_role.id]
		if placed != slot:
			return "%s: the %s places through its %s slot, not %s (F wins when both place)" % [id, for_role.id, placed, slot]
	if what == &"cooldown" and slot_cooldown(for_role, slot) <= 0.0:
		return "%s: the %s slot of the %s has no cooldown to scale" % [id, slot, for_role.id]
	if "{" in text(for_role) or text(for_role).strip_edges() == "":
		return "%s: its line does not resolve: %s" % [id, text(for_role)]
	return ""
