class_name RoleTools
extends RefCounted
# Button 1: each role's tool (GAME_DESIGN 5). One entry for the player, the bots and (later) the match server: a
# ray to act along, the unit's RoleState to act for. Each verb works against the flags and the other side; its
# commander target waits for M8 (RoleDef.commander_target).
#
#   Boarder  Grapnel   up a ledge or over a wall the crosshair is on        (gets onto a flag's high ground first)
#   Lookout  Spyglass  spots the enemies in a cone along the crosshair     (the team sees them through walls)
#   Cook     Stew pot  set down at the feet; heals mates in a ring          (keeps the crew up at a flag)
#   Sapper   Sandbags  a short cover wall in front, across the crosshair    (digs in at a flag)
# The Sapper's other verb, blowing a route, is the keg mine (feature cart, M13) and the mortar (M5): a kit, not the tool.

## True when the tool did something (the caller then spends the cooldown)
static func use(state: RoleState, origin: Vector3, direction: Vector3) -> bool:
	match state.role.id:
		&"boarder":
			return Grapnel.use(state, origin, direction)
		&"lookout":
			return Spyglass.use(state, origin, direction)
		&"cook":
			return StewPot.place(state, direction)
		&"sapper":
			return Sandbags.place(state, direction)
	return false

## Where a unit's eyes are: the start of a tool's ray for a bot
static func eye(unit: BaseCharacter) -> Vector3:
	return unit.global_position + Vector3(0.0, BotBrain.EYE_HEIGHT, 0.0)

## The ground under a point: the first Environment surface below it within `depth`, or null
static func ground(world: World3D, at: Vector3, depth: float = 3.0, rise: float = 1.5) -> Variant:
	var hit := world.direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3(0.0, rise, 0.0), at - Vector3(0.0, depth, 0.0), ShotSkin.unit_mask()))
	if hit.is_empty() or (hit.normal as Vector3).y < 0.7:
		return null
	return hit.position

## Removes this unit's earlier placed object of a kind (one pot, one wall a unit). Lane perkpick: a perk's
## extra_placed (Twin Bells, Double Bags) keeps that many of the newest standing beside the new one.
static func replace_placed(state: RoleState, group: StringName) -> void:
	var mine := state.get_tree().get_nodes_in_group(group).filter(func(n: Node) -> bool: return n.get_meta(&"placed_by", null) == state.unit)
	mine.sort_custom(func(a: Node, b: Node) -> bool: return float(a.get("age")) > float(b.get("age"))) # the oldest first
	for i in maxi(0, mine.size() - UnitPerks.count(state.unit, "extra_placed")):
		mine[i].get_parent().remove_child(mine[i]) # out of the world this frame (a wall stops colliding at once)
		mine[i].queue_free()
