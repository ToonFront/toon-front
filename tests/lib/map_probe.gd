extends RefCounted
# Measures a map scene as a level designer reads it: the ground rectangle every collider covers, which bodies are
# buildings, what a player standing at a flag can see, which test spots are free. Shared by the suites
# (static_lint, map_terrain) and the map kit's tools (tools/map_kit/), so a plot and a check never disagree.
#   const MapProbe := preload("res://tests/lib/map_probe.gd")

## A body is a building when it is this tall and carries a navigation footprint (a closed kit building, a tower)
const BUILDING_MIN_HEIGHT := 2.4
## Eye height of a player standing at a flag (PRD: "stand at the flag and you must see a building")
const EYE_HEIGHT := 1.6

## World rectangle (x, z) a body's shapes cover below head height, or an empty Rect2 when they cover none
static func ground_rect(body: Node3D) -> Rect2:
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for node in body.find_children("*", "CollisionShape3D", true, false):
		var points := shape_points(node as CollisionShape3D)
		var low := INF
		for point in points:
			low = minf(low, ((node as CollisionShape3D).global_transform * point).y - body.global_position.y)
		if low > 1.85:
			continue # a roof, a chimney: nothing a unit meets
		for point in points:
			var at: Vector3 = (node as CollisionShape3D).global_transform * point
			lo = lo.min(Vector2(at.x, at.z))
			hi = hi.max(Vector2(at.x, at.z))
	return Rect2(lo, hi - lo) if lo.x < INF else Rect2()

## The corners (or rim points) of a collision shape, in the shape's own space
static func shape_points(shape_node: CollisionShape3D) -> Array[Vector3]:
	var points: Array[Vector3] = []
	if shape_node.shape is BoxShape3D:
		var half := (shape_node.shape as BoxShape3D).size * 0.5
		for sx: float in [-1.0, 1.0]:
			for sy: float in [-1.0, 1.0]:
				for sz: float in [-1.0, 1.0]:
					points.append(Vector3(sx * half.x, sy * half.y, sz * half.z))
	elif shape_node.shape is CylinderShape3D:
		var cylinder := shape_node.shape as CylinderShape3D
		for i in 16:
			for sy: float in [-0.5, 0.5]:
				points.append(Vector3(cos(TAU * i / 16.0) * cylinder.radius, sy * cylinder.height, sin(TAU * i / 16.0) * cylinder.radius))
	elif shape_node.shape is ConvexPolygonShape3D:
		for point in (shape_node.shape as ConvexPolygonShape3D).points:
			points.append(point)
	return points

## Height of a body's colliders above its own origin's ground (metres)
static func body_height(body: Node3D) -> float:
	var top := -INF
	for node in body.find_children("*", "CollisionShape3D", true, false):
		for point in shape_points(node as CollisionShape3D):
			top = maxf(top, ((node as CollisionShape3D).global_transform * point).y)
	return top - body.global_position.y if top > -INF else 0.0

## Every collider on the map that a unit meets, except the terrain: [{name, scene, rect, body}]
static func footprints(map: Node) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var region := map.get_node("NavigationRegion3D")
	for node in region.find_children("*", "StaticBody3D", true, false):
		if node is Terrain:
			continue
		var body := node as Node3D
		var rect := ground_rect(body)
		if rect.size.x <= 0.0:
			continue
		out.append({"name": str(body.name), "scene": body.scene_file_path.get_file().get_basename(), "rect": rect, "body": body})
	return out

## The buildings: bodies at least BUILDING_MIN_HEIGHT tall that cut themselves out of the navmesh
static func buildings(map: Node) -> Array[Node3D]:
	var out: Array[Node3D] = []
	for node in map.get_node("NavigationRegion3D").find_children("*", "StaticBody3D", true, false):
		var body := node as Node3D
		var footprint := body is KitPiece and (body as KitPiece).obstacle != null
		footprint = footprint or not body.find_children("*", "NavigationObstacle3D", true, false).is_empty()
		if footprint and body_height(body) >= BUILDING_MIN_HEIGHT:
			out.append(body)
	return out

## The nearest building a player at `at` (feet) sees within `reach` metres: {name, distance} or {} when none.
## Seen = a ray from eye height to a point on the building's face first hits that building.
static func seen_building(space: PhysicsDirectSpaceState3D, at: Vector3, map: Node, reach: float = 25.0) -> Dictionary:
	var eye := at + Vector3(0.0, EYE_HEIGHT, 0.0)
	var best := {}
	for body in buildings(map):
		var rect := ground_rect(body)
		var near := Vector2(clampf(at.x, rect.position.x, rect.end.x), clampf(at.z, rect.position.y, rect.end.y))
		var far := near.distance_to(Vector2(at.x, at.z))
		if far > reach or (not best.is_empty() and far >= float(best["distance"])):
			continue
		# aim at the face nearest the eye and at the middle of the building, at two heights
		var centre := rect.get_center()
		for target_xz: Vector2 in [near.lerp(centre, 0.15), centre]:
			var hit_body := false
			for height: float in [1.4, 2.4]:
				var target := Vector3(target_xz.x, body.global_position.y + height, target_xz.y)
				var ray := PhysicsRayQueryParameters3D.create(eye, target, 1)
				var hit := space.intersect_ray(ray)
				if not hit.is_empty() and ShotSkin.owner_of(hit["collider"]) == body:
					hit_body = true
					break
			if hit_body:
				best = {"name": str(body.name), "distance": far}
				break
	return best

## A navmesh cell with something over it (a gate's upper room, a market arcade) is a floor when a unit has air to
## stand in: nothing solid at chest and head height above `floor`. Inside a solid building there is none.
static func standing_room(space: PhysicsDirectSpaceState3D, floor: Vector3) -> bool:
	var ball := SphereShape3D.new()
	ball.radius = 0.3
	for up: float in [1.0, 1.7]:
		var query := PhysicsShapeQueryParameters3D.new()
		query.shape = ball
		query.transform = Transform3D(Basis.IDENTITY, floor + Vector3(0.0, up, 0.0))
		query.collision_mask = 1
		if not space.intersect_shape(query, 1).is_empty():
			return false
	return true

## How much of a unit's colour the distance fog takes at `metres` (0 to 1): the exponential fog of the noon and dusk
## presets, or depth fog (a begin, an end and a curve: Godot's own formula; it also draws in the web build)
static func fog_share(env: Environment, metres: float) -> float:
	if not env.fog_enabled:
		return 0.0
	if env.fog_mode == Environment.FOG_MODE_DEPTH:
		return clampf(pow(smoothstep(env.fog_depth_begin, env.fog_depth_end, metres), env.fog_depth_curve) * env.fog_density, 0.0, 1.0)
	return 1.0 - exp(-metres * env.fog_density)

## What a player at `at` (feet) sees within `reach` metres, by kind: {scene name: how much of the view}. A piece is
## seen when a ray from eye height to its middle (at half its height, at most 1.5 m) or to its top first meets that
## piece; it counts by its apparent size (face width x height / distance^2, the distance at least 3 m), so a gate
## tower at 8 m outweighs a crate at 20 m. `look` (flat) and `half_fov_deg` keep only what is in front of the eye.
## The pieces' art names the kind: a twin pair counts as two kinds, which is the point.
static func seen_kinds(space: PhysicsDirectSpaceState3D, at: Vector3, map: Node, reach: float = 25.0, look: Vector3 = Vector3.ZERO, half_fov_deg: float = 180.0) -> Dictionary:
	var eye := at + Vector3(0.0, EYE_HEIGHT, 0.0)
	var out := {}
	for fp in footprints(map):
		var body: Node3D = fp["body"]
		var rect: Rect2 = fp["rect"]
		var centre := rect.get_center()
		var near := Vector2(clampf(at.x, rect.position.x, rect.end.x), clampf(at.z, rect.position.y, rect.end.y))
		var dist := near.distance_to(Vector2(at.x, at.z))
		if dist > reach:
			continue
		if look != Vector3.ZERO and absf(Vector2(look.x, look.z).angle_to(centre - Vector2(at.x, at.z))) > deg_to_rad(half_fov_deg):
			continue
		var tall := body_height(body)
		for height: float in [minf(tall * 0.5, 1.5), tall - 0.1]:
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(eye, Vector3(centre.x, body.global_position.y + height, centre.y), 1))
			if not hit.is_empty() and ShotSkin.owner_of(hit["collider"]) == body:
				var kind: String = fp["scene"]
				out[kind] = float(out.get(kind, 0.0)) + maxf(rect.size.x, rect.size.y) * minf(tall, 8.0) / pow(maxf(dist, 3.0), 2.0)
				break
	return out

## How alike two views are, 0 (nothing in common) to 1 (the same things): the shared count of each kind over the
## larger count, summed over all kinds
static func kinds_alike(a: Dictionary, b: Dictionary) -> float:
	var shared := 0.0
	var total := 0.0
	for kind in a.keys() + b.keys().filter(func(k) -> bool: return not a.has(k)):
		shared += minf(float(a.get(kind, 0)), float(b.get(kind, 0)))
		total += maxf(float(a.get(kind, 0)), float(b.get(kind, 0)))
	return shared / total if total > 0.0 else 1.0

## Test spots (MapDef.test_spots) a 0.45 m capsule cannot stand in on the ground: ["(x, z) in <body>", ...]
static func blocked_spots(space: PhysicsDirectSpaceState3D, def: MapDef, step: float = 1.0) -> Array[String]:
	var blocked: Array[String] = []
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.45
	capsule.height = 1.8
	for rect in def.test_spots:
		var nx := maxi(1, ceili(rect.size.x / step))
		var nz := maxi(1, ceili(rect.size.y / step))
		for ix in nx + 1:
			for iz in nz + 1:
				var x := rect.position.x + rect.size.x * ix / nx
				var z := rect.position.y + rect.size.y * iz / nz
				var query := PhysicsShapeQueryParameters3D.new()
				query.shape = capsule
				query.transform = Transform3D(Basis.IDENTITY, Vector3(x, def.height(x, z) + 1.05, z))
				query.collision_mask = 1
				for hit in space.intersect_shape(query, 4):
					if not hit["collider"] is Terrain:
						blocked.append("(%.1f, %.1f) in %s" % [x, z, (hit["collider"] as Node).name])
						break
	return blocked
