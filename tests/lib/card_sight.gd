extends RefCounted
# Lane clip (card LOOK k, 2026-11-27): what stands between a share card's camera and its victim, measured with rays so
# it runs headless. Independent of ShareCard's own aim (it reads only ShareCard's layout boxes), so the check can run
# on old card code.
#   seen: the share of a SEEN_X x SEEN_Y grid of points on the victim's box (across = square to the view) that a ray
#         from the eye reaches with no wall or unit in between (the victim's own body, exclude[0], does not stop it):
#         the victim's drawn share in sight (main's k: 85 %). The aim tested one ray, to the box's middle: a victim a
#         third behind a wall edge passed it (tiles11, the bot card).
#   tallest: the largest other unit's drawn area in the clear area, as a share of the victim's (main's k: the victim is
#         the largest figure; 1.0 or less). A unit's box: 0.6 x 1.8 x 0.6 m from its origin (its feet).
#   near: the share of a GRID_X x GRID_Y ray grid through the wide card's clear area that hits a wall nearer the eye
#         than half the way to the victim: a foreground wall over the picture.
const GRID_X := 16
const GRID_Y := 8
const SEEN_X := 7
const SEEN_Y := 12
const UNIT_MASK := 2 | 4 # BaseCharacter.TEAM_LAYER

static func measure(cam: Camera3D, box: AABB, exclude: Array = []) -> Dictionary:
	var space := cam.get_world_3d().direct_space_state
	var ex: Array[RID] = []
	ex.assign(exclude)
	var eye := cam.global_position
	var mid := box.get_center()
	var flat := Vector3(mid.x - eye.x, 0.0, mid.z - eye.z)
	var across := flat.cross(Vector3.UP).normalized() if flat.length() > 0.01 else Vector3.RIGHT
	var half_w := 0.5 * maxf(absf(across.x) * box.size.x + absf(across.z) * box.size.z, 0.2)
	var victim: Array[RID] = []
	if not ex.is_empty():
		victim.append(ex[0])
	var hit_pts := 0
	for iy in SEEN_Y:
		for ix in SEEN_X:
			var p := Vector3(mid.x, box.position.y + box.size.y * (iy + 0.5) / SEEN_Y, mid.z) + across * half_w * ((ix + 0.5) / SEEN_X * 2.0 - 1.0)
			if _hit(space, eye, p, victim, ShareCard.WALL_MASK | UNIT_MASK).is_empty():
				hit_pts += 1
	var view := Vector2(cam.get_viewport().get_visible_rect().size)
	var clear := ShareCard.clear_area("wide")
	var reach := eye.distance_to(mid) * 0.5
	var near := 0
	for iy in GRID_Y:
		for ix in GRID_X:
			var q := (clear.position + clear.size * Vector2((ix + 0.5) / GRID_X, (iy + 0.5) / GRID_Y)) * view
			var to := cam.project_ray_origin(q) + cam.project_ray_normal(q) * reach
			if not _hit(space, cam.project_ray_origin(q), to, ex).is_empty():
				near += 1
	var vr := ShareCard.points_rect(cam, ShareCard.corners(box)).intersection(clear)
	var vh := vr.get_area()
	var tallest := 0.0
	for u: Node in cam.get_tree().root.find_children("*", "CharacterBody3D", true, false):
		var b := u as Node3D
		if not (u is BaseCharacter) or not b.is_visible_in_tree() or Vector2(b.global_position.x - mid.x, b.global_position.z - mid.z).length() < 0.8:
			continue
		var ur := ShareCard.points_rect(cam, ShareCard.corners(AABB(b.global_position - Vector3(0.3, 0.0, 0.3), Vector3(0.6, 1.8, 0.6))))
		if ur.size.y > 0.0 and ur.intersects(clear):
			tallest = maxf(tallest, ur.intersection(clear).get_area()) # its drawn area in the clear area (a killer's head
			# over the shoulder, cut by the band, was 0.87 of the victim by height and about twice it by area: tiles14)
	return {"seen": float(hit_pts) / (SEEN_X * SEEN_Y), "near": float(near) / (GRID_X * GRID_Y), "dist": eye.distance_to(mid),
		"tallest": tallest / maxf(vh, 0.001)}

static func _hit(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3, ex: Array[RID], mask: int = ShareCard.WALL_MASK) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to, mask, ex)
	q.collide_with_areas = false
	return space.intersect_ray(q)
