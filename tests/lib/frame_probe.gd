extends RefCounted
# Feature covemap: what a frame of the map shows, measured with rays so it runs headless and gives the same numbers on
# every machine. A frame is a camera transform; a grid of GRID rays goes through its 16:9 view (75 degrees, the
# player camera's FOV) and each ray lands in one class:
#   SKY     nothing, above the horizon
#   SEA     nothing below the horizon (the sea plane), or ground under the sea level
#   GROUND  the bare terrain: "plain ground". Anything that lies on it as a mesh (planks, cobbles, nets) is OBJECT
#   CLIFF   terrain steeper than CLIFF_SLOPE_DEG, or the plateau behind a cliff. `box` marks the rays whose cliff
#           belongs to a straight run longer than STRAIGHT_M (edges()): the box wall
#   OBJECT  a visible mesh of the map (its art, not its collider: build() gives every MeshInstance3D of the map a
#           trimesh body on PROBE_LAYER, so a palm's fronds and a ship without collision count)
# The units are not in the frame: this measures the map. Particles are not seen. A MultiMesh counts per instance; a
# mesh past its visibility_range_end (from the camera) is not seen, as the renderer culls it.
# The terrain's shader paint is not seen: bare terrain is plain whatever its colour.
# A landmark is a node of the map in the group "landmark"; its node name is the landmark's name.
#
# build() changes collision layers, so call it only when the match is frozen and no sim result is read after it.

enum {SKY, SEA, GROUND, CLIFF, OBJECT}

const GRID := Vector2i(64, 36)
const VFOV_DEG := 75.0
const ASPECT := 16.0 / 9.0
const FAR := 420.0
const PROBE_LAYER := 1 << 19
## The player's camera rig (scenes/characters/player.tscn): pivot height, shoulder offset, arm length
const RIG_PIVOT_Y := 1.45
const RIG_SIDE := 0.65
const RIG_ARM := 3.0
const CLIFF_SLOPE_DEG := 40.0
## A cliff contour is read at this height above the level ground; the waterline at the map's sea level
const CLIFF_ISO := 3.0
## An edge is straight while it stays within STRAIGHT_TOL_M of a line; the plan allows no straight edge over STRAIGHT_M
const STRAIGHT_TOL_M := 2.0
const STRAIGHT_M := 25.0
## A landmark is in view when it fills this share of the frame (6 of 2,304 rays: a 12 m tower at 150 m)
const LANDMARK_MIN_SHARE := 0.0025
## The box wall is in the frame from this share on
const WALL_MIN_SHARE := 0.01
## A frame is empty when the map's art fills less than this and no landmark is in view
const EMPTY_OBJECT_SHARE := 0.08
## The aim is blocked when the ray from the pivot along the view meets the map within this distance
const BLOCKED_AIM_M := 2.0

## The camera of a unit standing at `feet` and facing `yaw` (its forward is -Z), as the player's rig gives it: the
## arm shortens when something is behind the unit. Call after build().
static func rig(space: PhysicsDirectSpaceState3D, feet: Vector3, yaw: float) -> Transform3D:
	var basis := Basis(Vector3.UP, yaw)
	var arm_from := feet + Vector3(0.0, RIG_PIVOT_Y, 0.0) + basis * Vector3(RIG_SIDE, 0.0, 0.0)
	var arm_to := arm_from + basis * Vector3(0.0, 0.0, RIG_ARM)
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(arm_from, arm_to, PROBE_LAYER))
	var length := RIG_ARM
	if not hit.is_empty():
		length = maxf(0.3, arm_from.distance_to(hit["position"]) - 0.2)
	return Transform3D(basis, arm_from + basis * Vector3(0.0, 0.0, length))

## A camera at `from` (eye) that looks at `at`
static func looking(from: Vector3, at: Vector3) -> Transform3D:
	return Transform3D(Basis.IDENTITY, from).looking_at(at, Vector3.UP)

## Gives every visible mesh of `map` a trimesh body on PROBE_LAYER under `holder`, and puts the terrain on that
## layer too. Returns {"bodies": n, "triangles": n, "landmarks": [names]}.
static func build(map: Node, holder: Node3D) -> Dictionary:
	var bodies := 0
	var triangles := 0
	var names: Array[String] = []
	for lm in map.get_tree().get_nodes_in_group("landmark"):
		if map.is_ancestor_of(lm):
			names.append(String(lm.name))
	var todo: Array[Node] = [map]
	while not todo.is_empty():
		var n: Node = todo.pop_back()
		if n is Terrain:
			(n as Terrain).collision_layer |= PROBE_LAYER
			continue # its mesh is the ground: the height-map collider stands for it
		for child in n.get_children():
			todo.append(child)
		var gi := n as GeometryInstance3D
		if gi == null or not gi.is_visible_in_tree() or gi.name == &"Sea":
			continue
		# a mesh, or each instance of a MultiMesh, as the camera would draw it
		var parts: Array[Array] = [] # [Mesh, Transform3D]
		if gi is MeshInstance3D and (gi as MeshInstance3D).mesh != null:
			parts.append([(gi as MeshInstance3D).mesh, gi.global_transform])
		elif gi is MultiMeshInstance3D and (gi as MultiMeshInstance3D).multimesh != null:
			var mm := (gi as MultiMeshInstance3D).multimesh
			if mm.mesh != null and mm.transform_format == MultiMesh.TRANSFORM_3D:
				var shown := mm.instance_count if mm.visible_instance_count < 0 else mini(mm.visible_instance_count, mm.instance_count)
				for k in shown:
					parts.append([mm.mesh, gi.global_transform * mm.get_instance_transform(k)])
		if parts.is_empty():
			continue
		# the renderer culls past visibility_range_end, measured to the centre of the instance's box (a MultiMesh: the
		# whole MultiMesh's box)
		var vis_end := gi.visibility_range_end
		var vis_at := gi.global_transform * gi.get_aabb().get_center()
		var shape: ConcavePolygonShape3D = (parts[0][0] as Mesh).create_trimesh_shape()
		if shape == null:
			continue
		for part in parts:
			var body := StaticBody3D.new()
			body.collision_layer = PROBE_LAYER
			body.collision_mask = 0
			var cs := CollisionShape3D.new()
			cs.shape = shape
			body.add_child(cs)
			holder.add_child(body)
			body.global_transform = part[1]
			body.set_meta(&"kind", _kind_of(gi, map))
			body.set_meta(&"landmark", _landmark_of(gi, map))
			if vis_end > 0.0:
				body.set_meta(&"vis_end", vis_end)
				body.set_meta(&"vis_at", vis_at)
			bodies += 1
			triangles += shape.get_faces().size() / 3
	return {"bodies": bodies, "triangles": triangles, "landmarks": names}

## The first thing a ray meets that the renderer draws from `from`: a body past its visibility_range_end is skipped.
static func cast(space: PhysicsDirectSpaceState3D, q: PhysicsRayQueryParameters3D) -> Dictionary:
	q.exclude = []
	for _n in 16:
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			return hit
		var body: Object = hit["collider"]
		var vis_end: float = body.get_meta(&"vis_end", 0.0) if body != null else 0.0
		if vis_end <= 0.0 or q.from.distance_to(body.get_meta(&"vis_at")) <= vis_end:
			return hit
		var ex := q.exclude
		ex.append(hit["rid"])
		q.exclude = ex
	return {}

## The piece a mesh belongs to: the name of its ancestor two levels under the map (Cover/<piece>, Dressing/<piece>)
static func _kind_of(n: Node, map: Node) -> String:
	var path := String(map.get_path_to(n)).split("/")
	if path.size() >= 2 and path[0] == "NavigationRegion3D":
		path.remove_at(0)
	if path.size() >= 2 and path[0] in ["Cover", "Dressing", "Scenery", "Landmarks", "Life"]:
		return path[1]
	return path[0]

static func _landmark_of(n: Node, map: Node) -> String:
	var at: Node = n
	while at != null and at != map:
		if at.is_in_group("landmark"):
			return String(at.name)
		at = at.get_parent()
	return ""

## One frame. Returns the shares of each class (0..1) and what the checks ask:
##   plain, sky, sea, cliff, object, box (the box wall's share), landmarks {name: share}, landmarks_in_view [names],
##   skyline {name: rays of the landmark that stand against the sky}, rows {name: Vector2i(first, last grid row)},
##   kinds {piece: rays}, empty (bool), blocked_aim (bool), aim_m (how far the aim ray goes), wall (bool),
##   cliff_all (the cliff ground plus the art that dresses it: pieces named Upland*, Headland*, Cliff*)
## `cells`, when given, counts the plain-ground rays per 4 m cell of the ground (Vector2i(x / 4, z / 4)): where
## dressing would take a frame under the density bar.
static func frame(space: PhysicsDirectSpaceState3D, def: MapDef, cam: Transform3D, straight: Dictionary, cells: Variant = null) -> Dictionary:
	var counts := [0, 0, 0, 0, 0]
	var box := 0
	var by_landmark := {}
	var rows := {} # landmark: Vector2i(first row, last row) of the grid it shows in
	var skyline := {} # landmark: the rays of it with the sky right above them (its silhouette's top edge)
	var above_sky := PackedByteArray()
	above_sky.resize(GRID.x)
	above_sky.fill(1)
	var kinds := {}
	var tan_v := tan(deg_to_rad(VFOV_DEG) * 0.5)
	var q := PhysicsRayQueryParameters3D.new()
	q.collision_mask = PROBE_LAYER
	q.from = cam.origin
	for j in GRID.y:
		for i in GRID.x:
			var nx := ((i + 0.5) / GRID.x) * 2.0 - 1.0
			var ny := 1.0 - ((j + 0.5) / GRID.y) * 2.0
			var dir := (cam.basis * Vector3(nx * tan_v * ASPECT, ny * tan_v, -1.0)).normalized()
			q.to = cam.origin + dir * FAR
			var hit := cast(space, q)
			var was_sky := above_sky[i] == 1
			above_sky[i] = 0
			if hit.is_empty():
				counts[SKY if dir.y >= 0.0 else SEA] += 1
				above_sky[i] = 1 if dir.y >= 0.0 else 0
				continue
			var p: Vector3 = hit["position"]
			var body: Object = hit["collider"]
			if body is Terrain:
				if p.y <= def.sea_level + 0.02:
					counts[SEA] += 1
				elif _is_cliff(def, p):
					counts[CLIFF] += 1
					if _on_straight(straight, p):
						box += 1
				else:
					counts[GROUND] += 1
					if cells != null:
						var key := Vector2i(floori(p.x / 4.0), floori(p.z / 4.0))
						cells[key] = int(cells.get(key, 0)) + 1
				continue
			counts[OBJECT] += 1
			var kind: String = body.get_meta(&"kind", "")
			kinds[kind] = int(kinds.get(kind, 0)) + 1
			var lm: String = body.get_meta(&"landmark", "")
			if lm != "":
				by_landmark[lm] = int(by_landmark.get(lm, 0)) + 1
				var span: Vector2i = rows.get(lm, Vector2i(j, j))
				rows[lm] = Vector2i(mini(span.x, j), maxi(span.y, j))
				if was_sky:
					skyline[lm] = int(skyline.get(lm, 0)) + 1
	var total := float(GRID.x * GRID.y)
	var landmarks := {}
	var in_view: Array[String] = []
	for lm: String in by_landmark:
		landmarks[lm] = by_landmark[lm] / total
		if by_landmark[lm] / total >= LANDMARK_MIN_SHARE:
			in_view.append(lm)
	in_view.sort()
	# the aim: from the pivot (RIG_ARM in front of the camera, on its axis) along the view
	var aim_from := cam.origin - cam.basis.z * RIG_ARM
	q.from = aim_from
	q.to = aim_from - cam.basis.z * FAR
	var aim_hit := cast(space, q)
	var aim_m := FAR if aim_hit.is_empty() else aim_from.distance_to(aim_hit["position"])
	var out := {
		"plain": counts[GROUND] / total, "sky": counts[SKY] / total, "sea": counts[SEA] / total,
		"cliff": counts[CLIFF] / total, "object": counts[OBJECT] / total, "box": box / total,
		"landmarks": landmarks, "landmarks_in_view": in_view, "skyline": skyline, "rows": rows, "kinds": kinds, "aim_m": aim_m,
	}
	var cliff_art := 0
	for kind: String in kinds:
		if kind.begins_with("Upland") or kind.begins_with("Headland") or kind.begins_with("Cliff"):
			cliff_art += kinds[kind]
	out["cliff_all"] = (counts[CLIFF] + cliff_art) / total
	out["wall"] = out["box"] >= WALL_MIN_SHARE
	out["empty"] = out["object"] < EMPTY_OBJECT_SHARE and in_view.is_empty()
	out["blocked_aim"] = aim_m < BLOCKED_AIM_M
	return out

static func _is_cliff(def: MapDef, p: Vector3) -> bool:
	if def.slope_deg(p.x, p.z) > CLIFF_SLOPE_DEG:
		return true
	# the plateau on top of a cliff, seen from a height: high ground outside the play rectangle
	var outside := absf(p.x) > def.play_half_x or p.z < def.play_north or p.z > def.play_south
	return outside and p.y > CLIFF_ISO

## The map's edges as the eye reads them: the cliff contour (the ground at CLIFF_ISO) and the waterline (the ground
## at the sea level), each as polylines, and the straight runs in them.
## Returns {"cliff": {...}, "water": {...}, "cells": {Vector2i: true}} where each of the two holds
## {"lines": Array[PackedVector2Array], "longest_m": float, "longest_at": Vector2, "straight_m": float (the length of
## all runs over STRAIGHT_M)} and `cells` are the 4 m cells that hold a cliff contour point of a run over STRAIGHT_M.
static func edges(def: MapDef) -> Dictionary:
	var out := {"cells": {}}
	for pair: Array in [["cliff", CLIFF_ISO], ["water", def.sea_level]]:
		var lines := contour(def, pair[1])
		var longest := 0.0
		var longest_at := Vector2.ZERO
		var straight_m := 0.0
		for line: PackedVector2Array in lines:
			for run: Vector2i in straight_runs(line):
				var length := line[run.x].distance_to(line[run.y])
				if length > longest:
					longest = length
					longest_at = (line[run.x] + line[run.y]) * 0.5
				if length > STRAIGHT_M:
					straight_m += length
					if pair[0] == "cliff":
						for k in range(run.x, run.y + 1):
							out["cells"][Vector2i(floori(line[k].x / 4.0), floori(line[k].y / 4.0))] = true
		out[pair[0]] = {"lines": lines, "longest_m": longest, "longest_at": longest_at, "straight_m": straight_m}
	return out

## True when a cliff point lies by a straight run of the cliff contour (within two 4 m cells: the foot and the
## plateau of a 9 m cliff are that far from its contour)
static func _on_straight(straight: Dictionary, p: Vector3) -> bool:
	var cells: Dictionary = straight["cells"]
	var c := Vector2i(floori(p.x / 4.0), floori(p.z / 4.0))
	for dz in range(-3, 4):
		for dx in range(-3, 4):
			if cells.has(c + Vector2i(dx, dz)):
				return true
	return false

## The contour of the ground at height `iso` over the map's mesh rectangle, 1 m cells (marching squares), as chained
## polylines
static func contour(def: MapDef, iso: float) -> Array[PackedVector2Array]:
	var x0 := def.mesh_min.x
	var z0 := def.mesh_min.y
	var wide := def.mesh_max.x - x0 + 1
	var deep := def.mesh_max.y - z0 + 1
	var h := PackedFloat32Array()
	h.resize(wide * deep)
	for iz in deep:
		for ix in wide:
			h[iz * wide + ix] = def.height(x0 + ix, z0 + iz) - iso
	var segs: Array[PackedVector2Array] = []
	for iz in deep - 1:
		for ix in wide - 1:
			var a := h[iz * wide + ix]
			var b := h[iz * wide + ix + 1]
			var c := h[(iz + 1) * wide + ix + 1]
			var d := h[(iz + 1) * wide + ix]
			var pts := PackedVector2Array()
			var x := float(x0 + ix)
			var z := float(z0 + iz)
			if (a > 0.0) != (b > 0.0):
				pts.append(Vector2(x + a / (a - b), z))
			if (b > 0.0) != (c > 0.0):
				pts.append(Vector2(x + 1.0, z + b / (b - c)))
			if (d > 0.0) != (c > 0.0):
				pts.append(Vector2(x + d / (d - c), z + 1.0))
			if (a > 0.0) != (d > 0.0):
				pts.append(Vector2(x, z + a / (a - d)))
			if pts.size() >= 2:
				segs.append(PackedVector2Array([pts[0], pts[1]]))
			if pts.size() == 4:
				segs.append(PackedVector2Array([pts[2], pts[3]]))
	# chain the segments by their shared end points
	var ends := {}
	for s in segs.size():
		for e in 2:
			var key := Vector2i(roundi(segs[s][e].x * 1000.0), roundi(segs[s][e].y * 1000.0))
			if not ends.has(key):
				ends[key] = []
			ends[key].append(s)
	var used := PackedByteArray()
	used.resize(segs.size())
	var lines: Array[PackedVector2Array] = []
	for s in segs.size():
		if used[s] == 1:
			continue
		used[s] = 1
		var line := PackedVector2Array([segs[s][0], segs[s][1]])
		for turn in 2: # grow at the tail, then turn the line round and grow at the other end
			while true:
				var tail := line[line.size() - 1]
				var key := Vector2i(roundi(tail.x * 1000.0), roundi(tail.y * 1000.0))
				var next := -1
				for cand: int in ends.get(key, []):
					if used[cand] == 0:
						next = cand
						break
				if next < 0:
					break
				used[next] = 1
				var other := segs[next][1] if segs[next][0].distance_squared_to(tail) < 1e-6 else segs[next][0]
				line.append(other)
			line.reverse()
		lines.append(line)
	return lines

## The straight runs of a polyline: [first index, last index] of each longest stretch whose points all stay within
## STRAIGHT_TOL_M of the line between its ends
static func straight_runs(line: PackedVector2Array) -> Array[Vector2i]:
	var runs: Array[Vector2i] = []
	var n := line.size()
	var j := 1
	var last_j := -1
	for i in n - 1:
		j = maxi(j, i + 1)
		while j + 1 < n and _within(line, i, j + 1):
			j += 1
		if j != last_j: # a run that only lost its first point is not a new run
			runs.append(Vector2i(i, j))
			last_j = j
	return runs

static func _within(line: PackedVector2Array, i: int, j: int) -> bool:
	var a := line[i]
	var b := line[j]
	var ab := b - a
	var length := ab.length()
	if length < 0.001:
		return true
	var normal := Vector2(-ab.y, ab.x) / length
	for k in range(i + 1, j):
		if absf((line[k] - a).dot(normal)) > STRAIGHT_TOL_M:
			return false
	return true

## The bounds as a player reads them: each metre of the four walls is blocked by WATER (the ground goes under the sea
## within READ_WATER_M past the wall), ROCK (it rises READ_RISE_M within READ_ROCK_M at over 50 degrees) or ART (a
## visible mesh of the map stands in a box from the wall READ_ART_M out, 0.6 to 1.1 m above the ground). The branch
## that decides is the first that holds, in that order. Needs build() (the art is the probe's bodies).
## Returns {"sides": {name: {"water": m, "rock": m, "art": m, "open": m, "longest_open": m, "worst_window": share,
## "open_at": Vector2 (the middle of the longest open run)}}, "longest_open": m, "worst_window": share}
const READ_WATER_M := 1.5
const READ_ROCK_M := 2.0
const READ_RISE_M := 1.2
const READ_ART_M := 2.5
const READ_WINDOW := 10
const READ_OPEN_MAX_M := 4
static func bounds_read(space: PhysicsDirectSpaceState3D, def: MapDef) -> Dictionary:
	var box := BoxShape3D.new()
	box.size = Vector3(0.9, 0.5, READ_ART_M + 0.3)
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = box
	q.collision_mask = PROBE_LAYER
	var half_x := floori(def.play_half_x)
	var sides := {
		"north": [Vector3(0, 0, -1), range(-half_x, half_x + 1).map(func(x: int) -> Vector2: return Vector2(x, def.play_north))],
		"south": [Vector3(0, 0, 1), range(-half_x, half_x + 1).map(func(x: int) -> Vector2: return Vector2(x, def.play_south))],
		"west": [Vector3(-1, 0, 0), range(ceili(def.play_north), floori(def.play_south) + 1).map(func(z: int) -> Vector2: return Vector2(-def.play_half_x, z))],
		"east": [Vector3(1, 0, 0), range(ceili(def.play_north), floori(def.play_south) + 1).map(func(z: int) -> Vector2: return Vector2(def.play_half_x, z))],
	}
	var out := {"sides": {}, "longest_open": 0.0, "worst_window": 1.0}
	for side: String in sides:
		var dir: Vector3 = sides[side][0]
		var d2 := Vector2(dir.x, dir.z)
		var counts := {"water": 0, "rock": 0, "art": 0, "open": 0}
		var blocked := PackedByteArray()
		for p: Vector2 in sides[side][1]:
			var ground := def.height(p.x, p.y)
			var why := "open"
			for k in range(1, 7):
				if def.height(p.x + d2.x * k * 0.25, p.y + d2.y * k * 0.25) < def.sea_level:
					why = "water"
					break
			if why == "open":
				var rise := 0.0
				var steep := 0.0
				for k in range(0, 9):
					var at := p + d2 * k * 0.25
					rise = maxf(rise, def.height(at.x, at.y) - ground)
					steep = maxf(steep, def.slope_deg(at.x, at.y))
				if rise >= READ_RISE_M and steep > 50.0:
					why = "rock"
			if why == "open":
				var centre := Vector3(p.x, ground + 0.85, p.y) + dir * (READ_ART_M * 0.5 - 0.15)
				q.transform = Transform3D(Basis.looking_at(dir), centre)
				for hit: Dictionary in space.intersect_shape(q, 8):
					if not hit["collider"] is Terrain:
						why = "art"
						break
			counts[why] += 1
			blocked.append(0 if why == "open" else 1)
		var longest := 0
		var run := 0
		var open_at := Vector2.ZERO
		var points: Array = sides[side][1]
		for i in blocked.size():
			run = 0 if blocked[i] == 1 else run + 1
			if run > longest:
				longest = run
				open_at = (points[i] + points[i - run + 1]) * 0.5
		var worst := 1.0
		for i in blocked.size() - READ_WINDOW + 1:
			var n := 0
			for k in READ_WINDOW:
				n += blocked[i + k]
			worst = minf(worst, n / float(READ_WINDOW))
		counts["longest_open"] = float(longest)
		counts["worst_window"] = worst
		counts["open_at"] = open_at
		out["sides"][side] = counts
		out["longest_open"] = maxf(out["longest_open"], longest)
		out["worst_window"] = minf(out["worst_window"], worst)
	return out

## The two rules that keep the Cove's navigation mesh inside its walls whatever stands past them (the bake parses the
## whole height map), on the mesh's own posts and triangles:
##   seam: every first post past the keep's north, west and east side is SEAM_M or more above or below the keep's
##         edge post (a 1 m step that steep is not walkable, as the old cliff foot was);
##   south: every triangle of the ground south of the keep (the beach and the groynes, walkable as it always was)
##          stays under SOUTH_MAX_DEG, whichever way the quad is split.
## keep: Rect2i of the keep's posts (x, z from its north-west post to its south-east post).
const SEAM_M := 1.3
const SOUTH_MAX_DEG := 35.0
static func nav_rules(def: MapDef, keep: Rect2i) -> Dictionary:
	var x0 := keep.position.x
	var x1 := keep.end.x
	var zn := keep.position.y
	var zs := keep.end.y
	var seam_min := INF
	var seam_at := Vector2.ZERO
	var pairs: Array[PackedVector2Array] = []
	for x in range(x0, x1 + 1):
		pairs.append(PackedVector2Array([Vector2(x, zn), Vector2(x, zn - 1)]))
	for z in range(zn, zs + 1):
		pairs.append(PackedVector2Array([Vector2(x0, z), Vector2(x0 - 1, z)]))
		pairs.append(PackedVector2Array([Vector2(x1, z), Vector2(x1 + 1, z)]))
	for pair in pairs:
		var step := absf(def.height(pair[1].x, pair[1].y) - def.height(pair[0].x, pair[0].y))
		if step < seam_min:
			seam_min = step
			seam_at = pair[1]
	var south_max := 0.0
	var south_at := Vector2.ZERO
	for z in range(zs, def.mesh_max.y):
		for x in range(x0, x1):
			var a := def.height(x, z)
			var b := def.height(x + 1, z)
			var c := def.height(x + 1, z + 1)
			var d := def.height(x, z + 1)
			for g: Vector2 in [Vector2(b - a, d - a), Vector2(c - d, c - b), Vector2(b - a, c - b), Vector2(c - d, d - a)]:
				var deg := rad_to_deg(atan(g.length()))
				if deg > south_max:
					south_max = deg
					south_at = Vector2(x + 0.5, z + 0.5)
	return {"seam_min": seam_min, "seam_at": seam_at, "south_max_deg": south_max, "south_at": south_at}

## The mesh's rim: the highest post on its west, east and south rows (under the sea: no world's end there), and how
## many of the down rays behind the north rim (z = mesh_min - 2, every 4 m) meet the map's art (needs build())
static func rim(space: PhysicsDirectSpaceState3D, def: MapDef) -> Dictionary:
	var high := -INF
	for x in range(def.mesh_min.x, def.mesh_max.x + 1):
		high = maxf(high, def.height(x, def.mesh_max.y))
	for z in range(def.mesh_min.y, def.mesh_max.y + 1):
		high = maxf(high, maxf(def.height(def.mesh_min.x, z), def.height(def.mesh_max.x, z)))
	var covered := 0
	var total := 0
	var gaps: Array[int] = []
	var q := PhysicsRayQueryParameters3D.new()
	q.collision_mask = PROBE_LAYER
	for x in range(def.mesh_min.x, def.mesh_max.x + 1, 4):
		total += 1
		q.from = Vector3(x, 80.0, def.mesh_min.y - 2.0)
		q.to = Vector3(x, -5.0, def.mesh_min.y - 2.0)
		var hit := space.intersect_ray(q)
		if not hit.is_empty() and not hit["collider"] is Terrain:
			covered += 1
		else:
			gaps.append(x)
	return {"high": high, "north_covered": covered, "north_total": total, "north_gaps": gaps}
