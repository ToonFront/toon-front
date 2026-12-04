class_name Grapnel
extends RefCounted
# The Boarder's tool: a hook thrown along the crosshair at a wall pulls the Boarder up onto its top, or over it when
# the top is too narrow to stand on. "First over the rail" (GAME_DESIGN 5): a flag on a hilltop or behind a wall is
# reached the short way. One tap, no aim beyond pointing at the wall (the touch rule).
#
#   aim at a wall face -> its top 1.0-6.5 m above the feet -> room on top? stand there : a far side within 2.5 m? land there
#   the pull: up the near face to just over the top, across, (down the far side); a capsule cast proves each leg clear
#
# The body follows the path at PULL_SPEED and ends with no fall speed. Nothing is planned through a wall, and a pull
# lands only where bots can walk too (the navmesh: no roofs, nothing past the map's edge). When no such path exists
# the tool does nothing and costs nothing.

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
		return done

static func use(state: RoleState, origin: Vector3, direction: Vector3) -> bool:
	var path := plan(state.unit, origin, direction)
	if path.is_empty():
		return false
	var p := Pull.new()
	p.points = path
	var flat := Vector3(direction.x, 0.0, direction.z)
	p.forward = flat.normalized() if flat.length() > 0.01 else Vector3.ZERO
	state.pull = p
	return true

## The path of a pull for `unit` along the ray, or [] when the hook finds no wall it can use. The first point is the
## feet now, the last where the feet end.
static func plan(unit: BaseCharacter, origin: Vector3, direction: Vector3) -> Array[Vector3]:
	var none: Array[Vector3] = []
	var world := unit.get_world_3d()
	var space := world.direct_space_state
	var query := PhysicsRayQueryParameters3D.create(origin, origin + direction * RANGE, ShotSkin.unit_mask())
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return none
	var normal: Vector3 = hit.normal
	if absf(normal.y) > 0.7:
		return none # a floor or a ceiling: the hook needs a wall face
	var n := Vector3(normal.x, 0.0, normal.z).normalized() # out of the wall, toward the thrower
	var face: Vector3 = hit.position
	var feet := unit.global_position
	var radius := _radius(unit)
	var height := _height(unit)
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
			if not walkable(unit, land):
				return none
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

## A landing must be where bots can walk too (on the navmesh): never a roof, never out over the map's edge. A world
## with no navmesh (a staged test) has no such limit.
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
