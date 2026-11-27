class_name Roles
extends RefCounted
# The crew roles (GAME_DESIGN 5): the list, who holds which, and the passives other code reads. Static, so a script
# asks Roles.of(unit) with no node path. A unit's role lives on its RoleState child (scripts/roles/role_state.gd).
#
#   Boarder  first over the rail; takes flags      grapnel     captures faster
#   Lookout  sees them first                       spyglass    spots last longer
#   Cook     keeps the crew fighting               stew pot    faster self-heal out of a fight (M5 regeneration)
#   Sapper   digs in, blows things up              sandbags    less blast damage (the keg mine M13, the mortar M5)

## Every role, in the order the deploy row shows them (and the order bots fill a missing role)
const ORDER: Array[StringName] = [&"boarder", &"lookout", &"cook", &"sapper"]
const DATA := "res://data/roles/%s.tres"

static var _defs: Dictionary = {}

static func def(id: StringName) -> RoleDef:
	if not _defs.has(id):
		var path := DATA % id
		_defs[id] = load(path) as RoleDef if ResourceLoader.exists(path) else null
	return _defs[id]

static func all() -> Array[RoleDef]:
	var out: Array[RoleDef] = []
	for id in ORDER:
		out.append(def(id))
	return out

## The unit's role state (null: a unit with no role, such as a test's lone body)
static func state(unit: Node) -> RoleState:
	return unit.get_node_or_null(RoleState.NODE_NAME) as RoleState if is_instance_valid(unit) else null

## The role a unit holds now (null: none)
static func of(unit: Node) -> RoleDef:
	var s := state(unit)
	return s.role if s else null

static func is_role(unit: Node, id: StringName) -> bool:
	var role := of(unit)
	return role != null and role.id == id

## Gives `unit` the role at once (and its prop). Makes the RoleState when the unit has none.
static func assign(unit: BaseCharacter, id: StringName) -> RoleState:
	var s := state(unit)
	if s == null:
		s = RoleState.new()
		s.name = RoleState.NODE_NAME
		unit.add_child(s)
	s.set_role(def(id))
	return s

## How much faster a zone fills with these units in it: the best capture passive among them (a Boarder in the
## zone), not a sum. CapturePoint multiplies its rate by this.
static func capture_scale(occupants: Array) -> float:
	var best := 1.0
	var party := false
	for unit in occupants:
		var role := of(unit)
		if role:
			best = maxf(best, role.capture_scale)
		var s := state(unit)
		party = party or (s != null and s.party_left > 0.0)
	return best * (KitAbilities.PARTY_CAPTURE if party else 1.0) # feature kits: the Boarder's Boarding Party

## M5's regeneration multiplies its rate by this (the Cook's passive)
static func self_heal_scale(unit: Node) -> float:
	var role := of(unit)
	return role.self_heal_scale if role else 1.0

## Blast damage (the keg mine, M13; the mortar, M5) multiplies by this (the Sapper's passive)
static func blast_damage_scale(unit: Node) -> float:
	var role := of(unit)
	return role.blast_damage_scale if role else 1.0

## How many of `units` hold each role: {id: count}
static func census(units: Array) -> Dictionary:
	var count := {}
	for id in ORDER:
		count[id] = 0
	for unit in units:
		var role := of(unit)
		if role:
			count[role.id] += 1
	return count
