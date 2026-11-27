class_name BotBackOut
extends RefCounted
# Feature unstick: a bot wedged in a V between two bodies backs out of it. BotBrain.unstick() shifts a stuck bot to the
# nearest free spot within 0.5 m; in a V (a slot that narrows below the capsule's width between a wall and a crate, or
# between a Sandbags wall and a map prop) every such shift touches one side, so it only hopped, and the path, which
# starts at the closest navmesh point past the narrow end, pulled it deeper in for good (sim_match_afk_1 on the Cove,
# 106 stuck samples: Miller between DistrictWallNorthWest and DistrictCrateAWest, Brandt between his Sandbags and
# CrateWallEast). Here the bot looks round itself for the nearest navmesh point its capsule reaches in a straight line
# and walks there first (BotBrain._follow_route asks steer()); from a point on the mesh the path keeps the bake's
# clearance. The way out of the V (the sum of the wall normals it presses into) is looked at first.

const RAYS: int = 24
const STEP_M: float = 0.25
const REACH_M: float = 3.0
## A spot counts as on the navmesh when the mesh's closest point lies this near across the ground
const ON_MESH_M: float = 0.15
const ARRIVE_M: float = 0.3
const GIVE_UP_S: float = 2.5
## The capsule shrinks this much for the look, so a hair's contact with the V's sides is no hit (a 0.76 m slot still
## stops the 0.78 m capsule)
const HAIR_M: float = 0.01
const LIFT := Vector3(0.0, 0.05, 0.0)
## A watchdog fire this near the last one, this soon after it, means the shift did not hold (the bot pressed back in)
const AGAIN_M: float = 0.5
const AGAIN_S: float = 2.5
const POINT := &"back_out_point"
const UNTIL := &"back_out_until"
const LAST_FIRE := &"back_out_last_fire"

## Every stuck watchdog fire: true when the last one was at the same spot a moment ago (unstick()'s shift did not
## hold: in the V by a Sandbags wall a 0.12 m shift is free, and the bot walks straight back into the V)
static func repeated(brain: BotBrain) -> bool:
	var here := brain.bot_character.global_position
	var now := Engine.get_physics_frames()
	var last: Array = brain.get_meta(LAST_FIRE, [])
	brain.set_meta(LAST_FIRE, [here, now])
	return not last.is_empty() and here.distance_to(last[0] as Vector3) <= AGAIN_M \
		and now - (last[1] as int) <= roundi(AGAIN_S * Engine.physics_ticks_per_second)

## unstick() found no free shift, or its last shift did not hold: choose the way out. False when there is none.
static func start(brain: BotBrain, move_dir: Vector3) -> bool:
	var unit := brain.bot_character
	var nav_map := brain.nav_agent.get_navigation_map()
	if NavigationServer3D.map_get_iteration_id(nav_map) == 0:
		return false
	var body_shape := unit.get_node("CollisionShape3D") as CollisionShape3D
	var capsule := (body_shape.shape as CapsuleShape3D).duplicate() as CapsuleShape3D
	capsule.radius -= HAIR_M
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = capsule
	query.collision_mask = unit.collision_mask
	query.exclude = [unit.get_rid()]
	var space := unit.get_world_3d().direct_space_state
	var origin := body_shape.global_transform
	var here := unit.global_position
	var dirs: Array[Vector3] = []
	var out := Vector3.ZERO
	for c in unit.get_slide_collision_count():
		var n := unit.get_slide_collision(c).get_normal()
		if absf(n.y) < 0.7:
			out += Vector3(n.x, 0.0, n.z)
	if out.length() > 0.1:
		dirs.append(out.normalized())
	for i in RAYS:
		dirs.append(Vector3.FORWARD.rotated(Vector3.UP, TAU * i / RAYS))
	var best := Vector3.INF
	var best_cost := INF
	for dir in dirs:
		var s := STEP_M
		while s <= REACH_M + 0.001:
			var moved := origin
			moved.origin += dir * s + LIFT
			query.transform = moved
			if not space.intersect_shape(query, 1).is_empty():
				break
			var spot := here + dir * s
			var mesh := NavigationServer3D.map_get_closest_point(nav_map, spot)
			if Vector2(mesh.x - spot.x, mesh.z - spot.z).length() <= ON_MESH_M:
				var cost := s - 0.25 * dir.dot(move_dir) # the nearest; of two as near, the one on the way
				if cost < best_cost:
					best_cost = cost
					best = spot
				break
			s += STEP_M
	if not best.is_finite():
		return false
	brain.set_meta(POINT, best)
	brain.set_meta(UNTIL, Engine.get_physics_frames() + roundi(GIVE_UP_S * Engine.physics_ticks_per_second))
	return true

## The point the bot walks at: the way out while it backs out, else the path's next point
static func steer(brain: BotBrain, next_point: Vector3) -> Vector3:
	if not brain.has_meta(POINT):
		return next_point
	var point: Vector3 = brain.get_meta(POINT)
	var here := brain.bot_character.global_position
	if Engine.get_physics_frames() >= (brain.get_meta(UNTIL) as int) or Vector2(point.x - here.x, point.z - here.z).length() < ARRIVE_M:
		brain.remove_meta(POINT)
		brain.remove_meta(UNTIL)
		# the agent's path still starts where the bot stood stuck (its closest mesh point lay past the V): plan anew from here
		brain.nav_agent.target_position = brain.nav_agent.target_position
	return point
