class_name Grapnel
extends RefCounted
# The Boarder's tool: a hook thrown along the crosshair at a wall pulls the Boarder up onto its top, or over it when
# the top is too narrow to stand on. "First over the rail" (GAME_DESIGN 5): a flag on a hilltop or behind a wall is
# reached the short way. One tap, no aim beyond pointing at the wall (the touch rule).
#
#   aim at a wall face -> its top 1.0-6.5 m above the feet -> room on top? stand there : a far side within 2.5 m? land there
#   the pull: up the near face to just over the top, across, (down the far side); a capsule cast proves each leg clear
#
# The body follows the path at PULL_SPEED and ends with no fall speed. Nothing is planned through a wall. When no
# path exists the tool does nothing and costs nothing.
#
# Role wave (the design owner's picks, 2026-12-02; before them a throw worked from 1.2 % of the Cove's spots and never ended ON a top):
#   g1  a top off the walking map counts when it is flat and roomy (the body's whole footprint rests on it) and inside
#       the play area: roofs, bastion walls, the crate wall. Bots cannot path up there (they can shoot the Boarder
#       there), so a bot's own throw stays on the navmesh (`nav_only`). A landing over a wall stays on the navmesh.
#   g2  the hook also takes the top the crosshair is ON (a flat surface 1.0-6.5 m above the feet), not only the wall
#       under it: up beside the wall, then across to the point aimed at.
#   R7  a foe within LAND_STAGGER_RADIUS of where the pull ends is staggered (KitAbilities.stagger): the Boarder arrives.
# The way back down is the way up: the path's legs are proven clear for the body, so stepping back off the lip drops
# the Boarder to where the throw started (tools_wave walks off every accepted top of every map).

## The hook reaches this far along the crosshair (from the eyes)
const RANGE: float = 14.0
## A top lower than this above the feet is a jump, not a grapnel (the jump clears about 1.4 m)
const MIN_RISE: float = 1.0
const MAX_RISE: float = 6.5
## The thickest wall it pulls over (a fence, a low wall, a bastion's breach)
const MAX_OVER: float = 2.5
const PULL_SPEED: float = 11.0
## How far over the top the body is pulled before it moves across
const CLEAR: float = 0.15
## g1: a top off the navmesh must carry the body's footprint: floor (within ROOM_STEP of the landing's height) this far
## from the landing point on four sides
const ROOM: float = 0.3
const ROOM_STEP: float = 0.25
## ... and it is no post: the floor runs on this far both ways along one of four axes
const ROOM_LONG: float = 0.9
## g2: aimed at a top's edge, the landing moves this far in along the throw when the point itself has no room
const IN_FROM_EDGE: float = 0.5
## R7: a foe this near where the pull ends is staggered for so long
const LAND_STAGGER_RADIUS: float = 2.0
const LAND_STAGGER_SECONDS: float = 0.6
## g3: a bot hooks only to a landing within this (flat) of the flag it is going for (RoleBot._boarder)
const BOT_FLAG_RANGE: float = 15.0

## A pull in flight: a polyline the body follows (RoleState steps it after the unit's own movement each frame)
class Pull extends RefCounted:
	var points: Array[Vector3] = []
	var travelled: float = 0.0
	var forward: Vector3 = Vector3.ZERO

	func length() -> float:
		var total := 0.0
		for i in points.size() - 1:
			total += points[i].distance_to(points[i + 1])
		return total

	## Moves the body one physics frame along the path. True when the end is reached.
	func step(unit: BaseCharacter, delta: float) -> bool:
		travelled += PULL_SPEED * delta
		var left := travelled
		var at := points.back() as Vector3
		var done := true
		for i in points.size() - 1:
			var seg := points[i].distance_to(points[i + 1])
			if left <= seg:
				at = points[i].lerp(points[i + 1], left / maxf(seg, 0.0001))
				done = false
				break
			left -= seg
		unit.global_position = at
		unit.velocity = forward * 1.5 if done else Vector3.ZERO
		if done:
			Grapnel.arrive(unit, at)
		return done

static func use(state: RoleState, origin: Vector3, direction: Vector3) -> bool:
	var path := plan(state.unit, origin, direction, BotTag.is_bot(state.unit)) # a bot never lands off the navmesh (g1)
	if path.is_empty():
		return false
	var p := Pull.new()
	p.points = path
	var flat := Vector3(direction.x, 0.0, direction.z)
	p.forward = flat.normalized() if flat.length() > 0.01 else Vector3.ZERO
	state.pull = p
	return true

## R7: the pull ended at `at`: every living foe within LAND_STAGGER_RADIUS is staggered (cannot fire or use a tool)
static func arrive(unit: BaseCharacter, at: Vector3) -> void:
	for foe in KitAbilities.foes_near(unit.get_tree(), unit.team, at, LAND_STAGGER_RADIUS):
		KitAbilities.stagger(foe, LAND_STAGGER_SECONDS)

## The path of a pull for `unit` along the ray, or [] when the hook finds nothing it can use. The first point is the
## feet now, the last where the feet end. `nav_only` (a bot): the landing must be on the navmesh.
static func plan(unit: BaseCharacter, origin: Vector3, direction: Vector3, nav_only: bool = false) -> Array[Vector3]:
	var none: Array[Vector3] = []
	var world := unit.get_world_3d()
	var space := world.direct_space_state
	var query := PhysicsRayQueryParameters3D.create(origin, origin + direction * RANGE, ShotSkin.unit_mask())
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return none
	var normal: Vector3 = hit.normal
	var feet := unit.global_position
	var radius := _radius(unit)
	var height := _height(unit)
	if absf(normal.y) > 0.7:
		return _plan_onto(unit, hit.position, normal, direction, feet, radius, height, nav_only) # g2: the top aimed at
	var n := Vector3(normal.x, 0.0, normal.z).normalized() # out of the wall, toward the thrower
	var face: Vector3 = hit.position
	# the top, just inside the face
	var top_hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(
		Vector3(face.x, feet.y + MAX_RISE + 1.0, face.z) - n * 0.06, Vector3(face.x, feet.y - 0.5, face.z) - n * 0.06, ShotSkin.unit_mask()))
	if top_hit.is_empty() or (top_hit.normal as Vector3).y < 0.7:
		return none
	var top: float = (top_hit.position as Vector3).y
	if top - feet.y < MIN_RISE or top - feet.y > MAX_RISE:
		return none
	var start := feet
	var below_lip := Vector3(face.x, feet.y, face.z) + n * (radius + 0.08)
	var lip := Vector3(below_lip.x, top + CLEAR, below_lip.z)
	# room on top: stand a body's radius in from the edge
	for depth: float in [radius + 0.2, radius + 0.6]:
		var spot := Vector3(face.x, top, face.z) - n * depth
		var floor_y: Variant = RoleTools.ground(world, spot, 0.4, 0.5)
		if floor_y != null and absf((floor_y as Vector3).y - top) < 0.25 and _fits(unit, floor_y as Vector3, radius, height):
			var land := floor_y as Vector3
			if not standable(unit, land, radius, nav_only):
				if nav_only:
					return none # a bot: as before the wave (it does not private repo a top it cannot walk on: bots crossed every bastion wall and a match ran half as long)
				continue # g1: on the navmesh, or a flat roomy top; a crown too narrow for that may still be vaulted
			var path: Array[Vector3] = [start, lip, Vector3(land.x, top + CLEAR, land.z), land + Vector3(0.0, 0.02, 0.0)]
			return path if _clear(unit, path, radius, height) else none
	# over: find the far face, land a step beyond it
	var probe_from := Vector3(face.x, top - 0.3, face.z) - n * (MAX_OVER + radius + 1.0)
	var far := space.intersect_ray(PhysicsRayQueryParameters3D.create(probe_from, Vector3(face.x, top - 0.3, face.z), ShotSkin.unit_mask()))
	if far.is_empty():
		return none
	var thickness := ((far.position as Vector3) - face).dot(-n)
	if thickness <= 0.0 or thickness > MAX_OVER:
		return none
	var beyond := Vector3(face.x, top, face.z) - n * (thickness + radius + 0.4)
	var landing: Variant = RoleTools.ground(world, beyond, top - feet.y + 3.0, 0.0)
	if landing == null or (landing as Vector3).y > top - 0.5 or not _fits(unit, landing as Vector3, radius, height) or not walkable(unit, landing as Vector3):
		return none
	var down := landing as Vector3
	var over: Array[Vector3] = [start, lip, Vector3(down.x, top + CLEAR, down.z), down + Vector3(0.0, 0.02, 0.0)]
	return over if _clear(unit, over, radius, height) else none

## g2: the crosshair is on a flat top MIN_RISE..MAX_RISE above the feet: up beside it, across to the point aimed at
## (or IN_FROM_EDGE further in along the throw when the point is on the top's edge). [] when it is no such top.
static func _plan_onto(unit: BaseCharacter, at: Vector3, normal: Vector3, direction: Vector3, feet: Vector3, radius: float, height: float, nav_only: bool) -> Array[Vector3]:
	var none: Array[Vector3] = []
	var rise := at.y - feet.y
	if normal.y <= 0.7 or rise < MIN_RISE or rise > MAX_RISE:
		return none # a ceiling, a step (jump it) or too high
	var flat := Vector3(direction.x, 0.0, direction.z)
	var inward := flat.normalized() if flat.length() > 0.05 else Vector3.ZERO
	for depth: float in [0.0, IN_FROM_EDGE]:
		var floor_y: Variant = RoleTools.ground(unit.get_world_3d(), at + inward * depth, 0.4, 0.5)
		if floor_y == null or absf((floor_y as Vector3).y - at.y) > ROOM_STEP:
			continue
		var land := floor_y as Vector3
		if not _fits(unit, land, radius, height) or not standable(unit, land, radius, nav_only):
			continue
		var path: Array[Vector3] = [feet, Vector3(feet.x, land.y + CLEAR, feet.z), land + Vector3(0.0, CLEAR, 0.0), land + Vector3(0.0, 0.02, 0.0)]
		if _clear(unit, path, radius, height):
			return path
	return none

## A top the pull may end on: on the navmesh (where bots walk too), or (g1, never for a bot) a flat roomy top inside
## the play area
static func standable(unit: BaseCharacter, feet: Vector3, radius: float, nav_only: bool = false) -> bool:
	return walkable(unit, feet) or (not nav_only and roomy(unit, feet, radius))

## g1: flat and roomy, inside the play area: the floor carries the body's footprint (four points ROOM out, each within
## ROOM_STEP of the landing's height). Never out over the map's edge.
static func roomy(unit: BaseCharacter, feet: Vector3, _radius_m: float) -> bool:
	var def := MapRegistry.active()
	if def and (absf(feet.x) > def.play_half_x or feet.z < def.play_north or feet.z > def.play_south):
		return false
	var world := unit.get_world_3d()
	for off: Vector3 in [Vector3(ROOM, 0.0, 0.0), Vector3(-ROOM, 0.0, 0.0), Vector3(0.0, 0.0, ROOM), Vector3(0.0, 0.0, -ROOM)]:
		var floor_y: Variant = RoleTools.ground(world, feet + off, 0.4, 0.5)
		if floor_y == null or absf((floor_y as Vector3).y - feet.y) > ROOM_STEP:
			return false
	# ... and the top runs on: ROOM_LONG both ways along one of four axes (a wall's crown, a roof; never a post, a
	# cypress's crown or a statue's head: 1.2 m across, the body stood in the cone)
	for i in 4:
		var axis := Vector3(cos(PI * 0.25 * i), 0.0, sin(PI * 0.25 * i)) * ROOM_LONG
		var runs := true
		for end: Vector3 in [feet + axis, feet - axis]:
			var floor_y: Variant = RoleTools.ground(world, end, 0.4, 0.5)
			if floor_y == null or absf((floor_y as Vector3).y - feet.y) > ROOM_STEP:
				runs = false
				break
		if runs:
			return true
	return false

## Where bots can walk too (on the navmesh): never a roof, never out over the map's edge. A world with no navmesh (a
## staged test) has no such limit.
static func walkable(unit: BaseCharacter, feet: Vector3) -> bool:
	var nav_map := unit.get_world_3d().navigation_map
	if NavigationServer3D.map_get_iteration_id(nav_map) == 0 or NavigationServer3D.map_get_regions(nav_map).is_empty():
		return true
	var near := NavigationServer3D.map_get_closest_point(nav_map, feet)
	return Vector2(near.x - feet.x, near.z - feet.z).length() < 0.6 and absf(near.y - feet.y) < 0.8

static func _radius(unit: BaseCharacter) -> float:
	var shape := (unit.get_node("CollisionShape3D") as CollisionShape3D).shape as CapsuleShape3D
	return shape.radius if shape else 0.4

static func _height(unit: BaseCharacter) -> float:
	var shape := (unit.get_node("CollisionShape3D") as CollisionShape3D).shape as CapsuleShape3D
	return shape.height if shape else 1.8

static func _capsule(radius: float, height: float) -> CapsuleShape3D:
	var capsule := CapsuleShape3D.new()
	capsule.radius = radius
	capsule.height = height
	return capsule

# A standing body fits at `feet` (nothing of the Environment inside its capsule)
static func _fits(unit: BaseCharacter, feet: Vector3, radius: float, height: float) -> bool:
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _capsule(radius, height)
	query.collision_mask = ShotSkin.unit_mask()
	query.transform = Transform3D(Basis.IDENTITY, feet + Vector3(0.0, height * 0.5 + 0.05, 0.0))
	return unit.get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()

# Every leg of the path is clear for the body's capsule (cast slightly above the line, so a leg that runs along a
# floor or a top does not count the surface it slides on)
static func _clear(unit: BaseCharacter, path: Array[Vector3], radius: float, height: float) -> bool:
	var space := unit.get_world_3d().direct_space_state
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _capsule(radius - 0.04, height - 0.1)
	query.collision_mask = ShotSkin.unit_mask()
	for i in path.size() - 1:
		var a := path[i] + Vector3(0.0, height * 0.5 + 0.08, 0.0)
		query.transform = Transform3D(Basis.IDENTITY, a)
		query.motion = path[i + 1] - path[i]
		var free := space.cast_motion(query)
		if free.is_empty() or free[0] < 0.999:
			return false
	return true
