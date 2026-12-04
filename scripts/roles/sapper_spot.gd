class_name SapperSpot
extends RefCounted
# Feature unstick: where a Sapper bot may set its Sandbags down ("Sandbags never trap a bot"). The wall is not in the baked
# navmesh, so a wall across the bot's own path is one it walks into next (sim_match_afk_1, Cove t 170: Brandt set his
# wall across his way to the flag, slid along it into the V by CrateWallEast's corner and stood 8 s), and a wall that
# leaves a slot narrower than a capsule beside a map body is a pocket a bot walks into but not through. Sandbags.place
# is the player's tool too and stays as it is; only the bot rule (RoleBot._sapper) asks this first.

## How far along its path a Sapper looks for its own wall
const PATH_AHEAD_M: float = 8.0
## A path leg passing this near the wall's footprint still meets it (the capsule's radius)
const BODY_RADIUS: float = 0.4
## A slot narrower than this between the wall and a map body is a pocket (the capsule's 0.8 m and a hair)
const CLEAR_M: float = 0.85
## The pocket look starts this high above the ground under the wall, so the ground's own bumps never count
const POCKET_FLOOR: float = 0.3

## True when a Sapper bot may set its wall along `direction`: not across its own path, and no pocket beside it
static func fair(brain: BotBrain, direction: Vector3) -> bool:
	var unit := brain.bot_character
	var flat := Vector3(direction.x, 0.0, direction.z).normalized()
	var centre := unit.global_position + flat * Sandbags.AHEAD
	var basis := Basis(Vector3.UP, atan2(-flat.x, -flat.z))
	var spot: Variant = Sandbags.fit(unit, flat) # lane tools a1: the wall may stand on a flag ring's edge instead
	if spot != null:
		centre = (spot as Transform3D).origin
		basis = (spot as Transform3D).basis
	return not crosses_path(brain, centre, basis) and not leaves_pocket(unit, centre, basis)

## The bot's path toward its route point (the next PATH_AHEAD_M of it) passes through the wall's footprint
static func crosses_path(brain: BotBrain, centre: Vector3, basis: Basis) -> bool:
	var nav_map := brain.nav_agent.get_navigation_map()
	if NavigationServer3D.map_get_iteration_id(nav_map) == 0:
		return false
	var goal: Vector3 = brain._route[0] if not brain._route.is_empty() else brain.nav_agent.target_position
	var from := brain.bot_character.global_position
	var to_local := basis.inverse()
	var half := Vector2(Sandbags.SIZE.x * 0.5 + BODY_RADIUS, Sandbags.SIZE.z * 0.5 + BODY_RADIUS)
	var left := PATH_AHEAD_M
	for point in NavigationServer3D.map_get_path(nav_map, from, goal, true):
		if _leg_hits(to_local * (from - centre), to_local * (point - centre), half):
			return true
		left -= Vector2(point.x - from.x, point.z - from.z).length()
		if left <= 0.0:
			break
		from = point
	return false

## A map body (or another wall) stands within CLEAR_M of the wall's footprint
static func leaves_pocket(unit: BaseCharacter, centre: Vector3, basis: Basis) -> bool:
	var world := unit.get_world_3d()
	var ground: Variant = RoleTools.ground(world, centre, Sandbags.STEP + 0.5, Sandbags.STEP + 0.3)
	var base_y: float = (ground as Vector3).y if ground != null else centre.y
	var box := BoxShape3D.new()
	var high := Sandbags.SIZE.y - POCKET_FLOOR
	box.size = Vector3(Sandbags.SIZE.x + 2.0 * CLEAR_M, high, Sandbags.SIZE.z + 2.0 * CLEAR_M)
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = box
	query.collision_mask = ShotSkin.unit_mask()
	query.transform = Transform3D(basis, Vector3(centre.x, base_y + POCKET_FLOOR + high * 0.5, centre.z))
	var own: Array[RID] = []
	for node in unit.get_tree().get_nodes_in_group(Sandbags.GROUP):
		if node.get_meta(&"placed_by", null) == unit:
			own.append((node as Sandbags).get_rid()) # replaced by the new one
	query.exclude = own
	return not world.direct_space_state.intersect_shape(query, 1).is_empty()

## The leg a -> b (in the wall's frame) meets the box |x| <= half.x, |z| <= half.y
static func _leg_hits(a: Vector3, b: Vector3, half: Vector2) -> bool:
	var p := Vector2(a.x, a.z)
	var d := Vector2(b.x - a.x, b.z - a.z)
	var t0 := 0.0
	var t1 := 1.0
	for axis in 2:
		if absf(d[axis]) < 0.000001:
			if absf(p[axis]) > half[axis]:
				return false
			continue
		var ta := (-half[axis] - p[axis]) / d[axis]
		var tb := (half[axis] - p[axis]) / d[axis]
		t0 = maxf(t0, minf(ta, tb))
		t1 = minf(t1, maxf(ta, tb))
		if t0 > t1:
			return false
	return true
