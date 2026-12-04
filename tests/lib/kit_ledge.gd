extends RefCounted
# Feature kits: real ledges of the map for the Boarder's grapnel (a pull lands only on the navmesh, so a staged box in a
# match never gets a hook). Used by tests/suites/kits.gd and tools/snapshot_kits.gd.
#
# `candidates` lists stands near the flags where a ray from the eye takes the grapnel. A test then stands the player on
# each one, aims the shoulder camera at the point, and keeps the first one where the camera's own ray (the ray an F
# press uses: CameraRig.aim_ray) takes it too. The eye ray alone is not enough: the camera sits behind the shoulder.

## [[feet, aim], ...] within 20 m of the flags, at most `limit`: a 3 m grid of stands, 16 headings, level and 14 deg up
static func candidates(p: Player, flags: Array, limit: int = 48) -> Array:
	var out: Array = []
	var keep := p.global_position
	var space := p.get_world_3d().direct_space_state
	for f in flags:
		var centre: Vector3 = (f as Node3D).global_position
		for gx in range(-6, 7):
			for gz in range(-6, 7):
				var spot: Variant = RoleTools.ground(p.get_world_3d(), centre + Vector3(gx * 3.0, 0.0, gz * 3.0), 8.0, 6.0)
				if spot == null:
					continue
				p.global_position = spot
				for d in 16:
					for up: float in [0.0, 0.25]:
						var dir := Vector3(cos(d * TAU / 16.0), up, sin(d * TAU / 16.0)).normalized()
						var eye: Vector3 = spot + Vector3(0.0, 1.4, 0.0)
						if Grapnel.plan(p, eye, dir).is_empty():
							continue
						var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(eye, eye + dir * Grapnel.RANGE, ShotSkin.unit_mask()))
						if not _wide(space, eye, dir, hit):
							continue
						# aim low on the face too: from behind the shoulder a ray at the lip can strike the top (a floor)
						out.append([spot, Vector3(hit.position.x, spot.y + 0.9, hit.position.z)])
						out.append([spot, hit.position])
						if out.size() >= limit:
							p.global_position = keep
							return out
	p.global_position = keep
	return out

## A wide face (a wall, a crate stack, a quay edge), not a post: rays 0.6 m to each side strike the same face
static func _wide(space: PhysicsDirectSpaceState3D, eye: Vector3, dir: Vector3, hit: Dictionary) -> bool:
	var side := dir.cross(Vector3.UP).normalized() * 0.6
	var d0 := eye.distance_to(hit.position)
	for s: Vector3 in [side, -side]:
		var h := space.intersect_ray(PhysicsRayQueryParameters3D.create(eye + s, eye + s + dir * Grapnel.RANGE, ShotSkin.unit_mask()))
		if h.is_empty() or absf((eye + s).distance_to(h.position) - d0) > 0.5 or (h.normal as Vector3).dot(hit.normal) < 0.9:
			return false
	return true

## One step of aiming the shoulder camera itself through `point`: the body's yaw from the CAMERA (not the feet: the
## camera sits beside the shoulder, so a yaw from the feet sends its ray past a narrow face), the pivot's pitch from the
## camera. Call it each frame a few times: a yaw moves the camera round the body, so it converges in 3-4 steps.
static func steer(p: Player, point: Vector3) -> void:
	var cam: Vector3 = p.camera.global_position
	var d := point - cam
	p.rotation.y = atan2(-d.x, -d.z)
	p.camera_pivot.rotation.x = atan2(d.y, Vector2(d.x, d.z).length())

## The grapnel takes the ray the F press uses now (the shoulder camera's aim ray)
static func camera_takes(p: Player) -> bool:
	var ray: Array = p.camera_pivot.aim_ray(p.global_position + Vector3(0.0, p.aim_height, 0.0))
	return not Grapnel.plan(p, ray[0], (ray[1] as Vector3).normalized()).is_empty()

## What the shoulder camera's ray strikes now, for a FAIL line: "d=<m> ny=<normal y>" or "nothing"
static func camera_hit(p: Player) -> String:
	var ray: Array = p.camera_pivot.aim_ray(p.global_position + Vector3(0.0, p.aim_height, 0.0))
	var dir := (ray[1] as Vector3).normalized()
	var hit := p.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(ray[0], ray[0] + dir * Grapnel.RANGE, ShotSkin.unit_mask()))
	if hit.is_empty():
		return "nothing in %.0f m" % Grapnel.RANGE
	return "d=%.1f ny=%.2f rise=%.1f on %s" % [(ray[0] as Vector3).distance_to(hit.position), (hit.normal as Vector3).y, (hit.position as Vector3).y - p.global_position.y, (hit.collider as Node).name if hit.collider is Node else "?"]
