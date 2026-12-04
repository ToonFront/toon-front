class_name UnitPerks
extends RefCounted
# Lane perkpick (2026-12-03: "own pick per player"): the perks ONE unit holds. TeamLevels (the server, or the
# offline match) and its client copy write a unit's choices on the unit itself; every hook in the game reads them
# here, so a perk acts on its holder only, never on a team.
#
# A choice per crew level: a general card's id, or ROLE = "the card of my role at this tier". The role card follows
# the unit's role: a bot that picks another role at a respawn holds that role's card of the same tier, so a choice
# never goes dead and no card acts on a role that cannot use it.

const META := &"perk_choices"
## The choice "the card of my own role at this tier"
const ROLE := &"role"

## The unit's choices: {tier (2, 3): general card id, or ROLE}
static func choices(unit: Node) -> Dictionary:
	return unit.get_meta(META, {}) if is_instance_valid(unit) else {}

static func set_choices(unit: Node, by_tier: Dictionary) -> void:
	if is_instance_valid(unit):
		unit.set_meta(META, by_tier.duplicate())

## The role card of `unit` at `tier` (null: no role, or the role has no card of that tier)
static func role_card(unit: Node, tier: int) -> PerkDef:
	var role := Roles.of(unit)
	return PerkTable.role_card(role.id, tier) if role else null

## The cards the unit holds now, in tier order (its role card resolved against the role it holds now)
static func cards(unit: Node) -> Array[PerkDef]:
	var out: Array[PerkDef] = []
	var by_tier := choices(unit)
	var tiers := by_tier.keys()
	tiers.sort()
	for tier: int in tiers:
		var perk: PerkDef = role_card(unit, tier) if by_tier[tier] == ROLE else PerkTable.by_id(by_tier[tier])
		if perk:
			out.append(perk)
	return out

## The product of one scale field over the unit's cards (1.0: none)
static func scale(unit: Node, field: String) -> float:
	return PerkTable.scale_of(cards(unit), field)

## True when one of the unit's cards switches the behaviour `field` on
static func has(unit: Node, field: String) -> bool:
	return cards(unit).any(func(p: PerkDef) -> bool: return bool(p.get(field)))

## The sum of an int field over the unit's cards (0: none)
static func count(unit: Node, field: String) -> int:
	var out := 0
	for perk in cards(unit):
		out += int(perk.get(field))
	return out

## The best scale among `units` (a flag zone's capturers: the best Heave-Ho in it, like the Boarder's passive)
static func best(units: Array, field: String) -> float:
	var out := 1.0
	for unit in units:
		out = maxf(out, scale(unit, field))
	return out

## The cooldown scale of one kit slot (SLOT_TOOL: F, SLOT_GADGET: E) over the unit's cards (1.0: none): Long Rope, Keen
## Eye, Quick Fuse and Field Dressing are each a cooldown_scale on the slot their card names
static func slot_scale(unit: Node, slot: StringName) -> float:
	var out := 1.0
	for perk in cards(unit):
		if perk.slot == slot:
			out *= perk.cooldown_scale
	return out

## Boarding Drill (any holder whose card says moment_readies_kit): using the big moment (Q) also readies the holder's
## tool (F) and gadget (E) at once. Called by RoleState.use_moment after the moment went off.
static func moment_drill(state: RoleState) -> void:
	if has(state.unit, "moment_readies_kit"):
		state.tool_cooldown = 0.0
		state.gadget_cooldown = 0.0
