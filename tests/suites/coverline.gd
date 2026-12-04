extends "res://tests/lib/test_case.gd"
# Lane coverline, step C: what the player sees over cover is what the round can reach. On every map, 40 random
# standing spots round every world piece, three foes beyond the piece from each, torso and head of each:
#
#   seen     the crosshair's line (CameraRig.aim_ray's start, level with the player) reaches the foe's point through
#            the DRAWN world: a trimesh of every piece's mesh, plus the ground and walls. This is what the eye gets.
#   reaches  the real round does: ray 1 against the colliders, then ShotLine's ray 2 from the gun point.
#   stopped  seen, and the round ends on the world. NEAR: within 3 m of the gun (the cover the player stands at).
#            AIR: the gun's line to the foe is clear of every drawn mesh, so only a collider's air took the round.
#            PARALLAX: the drawn cover is on the gun's line (the camera looks over it, the gun does not): R1, honest.
#
# The sweep uses a model of the rig (pivot, shoulder, side room, gun point: read from the live player); REPLAY then
# stands the real player and a real foe on sampled spots and runs the real rig, hit boxes and ShotLine: the model
# must agree. "Behind the fountain" (the owner's report, 2026-12-02) is replayed in full on the Cove.
# The bots keep no list of cover points (BotBrain plans cover per threat), so the spots are the random ones.
#   godot --headless --fixed-fps 60 --path . --script tests/suites/coverline.gd [-- maps=cove spots=40 bar=<% near> air_bar=0.5]

const MESH_BIT: int = 1 << 29
const NEAR_M: float = 3.0
const FOES: int = 3

var rng := RandomNumberGenerator.new()
var space: PhysicsDirectSpaceState3D
var def: MapDef
var piece_rids: Array[RID] = []
var pivot_y := 1.45
var rig_mask := 1
var gun_local := Vector3(0.2, 1.3, 0.0)
var aim_h := 0.95
var part_h: Array[float] = [1.1, 1.6]
var body := CapsuleShape3D.new()

func run() -> void:
	timeout_sec = 1200.0
	var wanted := str(arg("maps", ""))
	var per_piece := int(arg("spots", 40))
	var bar := float(arg("bar", 30.0)) # main's ruling C-4: <= 30 % per map with the shoulder camera
	var air_bar := float(arg("air_bar", 0.5))
	var plant_twin := int(arg("plant_twin", 0)) == 1
	body.radius = 0.4
	body.height = 1.3
	for id: StringName in MapRegistry.all_ids():
		if wanted != "" and not (String(id) in wanted.split(",")):
			continue
		MapRegistry.select(id)
		await boot(1)
		await freeze_ai()
		def = MapRegistry.active()
		var p := player()
		if not check("%s: the match is up with a player" % id, p != null and def.id == id, "active map %s" % def.id):
			await unboot()
			continue
		var foe: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
		var parked := 0
		for c: BaseCharacter in characters():
			if c != p and c != foe:
				parked += 1
				place(c, Vector3(parked * 3.0, -300.0, 0.0))
		await frames(2)
		space = p.get_world_3d().direct_space_state
		pivot_y = p.camera_pivot.position.y
		rig_mask = p.camera_pivot.spring_arm.collision_mask
		aim_h = p.aim_height
		gun_local = Basis(Vector3.UP, p.rotation.y).inverse() * (ShotLine.gun_point(p) - p.global_position)
		gun_local.x = absf(gun_local.x)
		part_h = [body_point(foe).y - foe.global_position.y, head_point(foe).y - foe.global_position.y]
		rng.seed = 20261202
		var pieces := _pieces()
		var ghost := _ghost(pieces)
		await frames(3)
		# ---- the sweep (the model) ----
		var total := {"seen": 0, "near_air": 0, "near_par": 0, "far_air": 0, "far_par": 0}
		var spots: Array = []
		var samples: Array = []
		var by_kind := {}
		for piece: StaticBody3D in pieces:
			var kind := piece.scene_file_path.get_file().get_basename() if piece.scene_file_path != "" else String(piece.name)
			var box := _collider_box(piece)
			for i in per_piece:
				var spot: Variant = _spot_by(box)
				if spot == null:
					continue
				var record := {"at": spot, "piece": "%s (%s)" % [piece.name, kind], "seen": 0, "near": 0, "air": 0}
				for f in FOES:
					var foe_at: Variant = _foe_beyond(spot, box)
					if foe_at == null:
						continue
					for part in 2:
						var shot := _shot(spot, (foe_at as Vector3) + Vector3(0.0, part_h[part], 0.0))
						if not shot.seen:
							continue
						record.seen += 1
						total.seen += 1
						var sample := {"spot": spot, "foe": foe_at, "part": part, "reaches": shot.reaches, "kind": kind, "air": shot.air, "piece": piece}
						samples.append(sample)
						if shot.reaches:
							continue
						var slot := ("near_" if shot.near else "far_") + ("air" if shot.air else "par")
						total[slot] += 1
						if shot.near:
							record.near += 1
							record.air += int(shot.air)
							by_kind[shot.blocker] = int(by_kind.get(shot.blocker, 0)) + 1
				if record.seen > 0:
					spots.append(record)
		var seen := maxi(int(total.seen), 1)
		var near := int(total.near_air) + int(total.near_par)
		var air := int(total.near_air) + int(total.far_air)
		print("SWEEP %s: %d pieces, %d spots, %d seen points | stopped within %.0f m of the gun: %d (%.2f %%) = air %d + parallax %d | stopped further: air %d + parallax %d" % [id, pieces.size(), spots.size(), total.seen, NEAR_M, near, 100.0 * near / seen, total.near_air, total.near_par, total.far_air, total.far_par])
		spots.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.near > b.near if a.near != b.near else a.air > b.air)
		for i in mini(5, spots.size()):
			var s: Dictionary = spots[i]
			print("WORST %s #%d: at (%.1f, %.1f, %.1f) behind %s: %d of %d seen points stop within %.0f m (%d on air)" % [id, i + 1, s.at.x, s.at.y, s.at.z, s.piece, s.near, s.seen, NEAR_M, s.air])
		var kinds := by_kind.keys()
		kinds.sort_custom(func(a: String, b: String) -> bool: return by_kind[a] > by_kind[b])
		var line := ""
		for i in mini(8, kinds.size()):
			line += "%s %d, " % [kinds[i], by_kind[kinds[i]]]
		print("BLOCKERS %s (near stops by the piece that took the round): %s" % [id, line])
		metric("coverline_near_pct_%s" % id, 100.0 * near / seen)
		metric("coverline_air_pct_%s" % id, 100.0 * air / seen)
		check("%s: no seen round stops on a collider's air" % id, 100.0 * air / seen <= air_bar, "%d of %d seen points (%.2f %%, bar %.1f %%): the gun's line was clear of every drawn mesh" % [air, total.seen, 100.0 * air / seen, air_bar])
		if bar >= 0.0:
			check("%s: camera sees, cover within %.0f m takes the round" % [id, NEAR_M], 100.0 * near / seen <= bar, "%.2f %% of %d seen points (bar %.2f %%)" % [100.0 * near / seen, total.seen, bar])
		_twins(id, pieces, plant_twin)
		# ---- the replay (the real rig, hit boxes and ShotLine) ----
		var picked: Array = []
		var fountain: Array = samples.filter(func(s: Dictionary) -> bool: return s.kind == "fountain")
		for i in mini(24, fountain.size()):
			picked.append(fountain[i * fountain.size() / mini(24, fountain.size())])
		var stopped: Array = samples.filter(func(s: Dictionary) -> bool: return not s.reaches and s.kind != "fountain")
		var reached: Array = samples.filter(func(s: Dictionary) -> bool: return s.reaches and s.kind != "fountain")
		for pool: Array in [stopped, reached]:
			for i in mini(10, pool.size()):
				picked.append(pool[i * pool.size() / mini(10, pool.size())])
		var agree := 0
		var worst_origin := 0.0
		var fountain_seen := 0
		var fountain_hit := 0
		var first_miss := ""
		var fountain_air := 0
		for s: Dictionary in picked:
			var real := await _replay(p, foe, s)
			agree += int(real.reaches == s.reaches)
			worst_origin = maxf(worst_origin, real.origin_off)
			if real.reaches != s.reaches:
				print("REPLAY differs %s: spot %s foe %s part %d: model %s, real %s (origin off %.3f m)" % [s.kind, s.spot, s.foe, s.part, s.reaches, real.reaches, real.origin_off])
			if s.kind == "fountain":
				fountain_seen += 1
				fountain_hit += int(real.reaches)
				# an AIR miss: the gun's own line to the foe is clear of every drawn mesh, yet the round stopped
				var air_miss: bool = not real.reaches and _ray(_rig(s.spot, (s.foe as Vector3) + Vector3(0.0, part_h[s.part], 0.0)).gun, (s.foe as Vector3) + Vector3(0.0, part_h[s.part], 0.0), ShotLine.ENV_MASK | MESH_BIT, piece_rids).is_empty()
				fountain_air += int(air_miss)
				if air_miss and first_miss == "":
					first_miss = "player (%.1f, %.1f, %.1f), foe (%.1f, %.1f, %.1f) %s: the round ends %.2f m from the gun" % [s.spot.x, s.spot.y, s.spot.z, s.foe.x, s.foe.y, s.foe.z, ["torso", "head"][s.part], real.stop_m]
		check("%s: the model agrees with the real rig, hit boxes and ShotLine" % id, picked.size() > 0 and agree == picked.size(), "%d of %d replays agree; crosshair start off by at most %.3f m" % [agree, picked.size(), worst_origin])
		if id == &"cove":
			# main's ruling C-5: no AIR miss (a miss whose gun line is clear of the drawn world); parallax misses are honest
			check("cove, behind the fountain: no round the crosshair shows is stopped by a collider's air", fountain_seen >= 12 and fountain_air == 0, "%d of %d replayed shots reach the foe, %d air misses, %d parallax%s" % [fountain_hit, fountain_seen, fountain_air, fountain_seen - fountain_hit - fountain_air, "" if first_miss == "" else "; first air miss: " + first_miss])
		ghost.free()
		await unboot()
	MapRegistry.reset()

# Every static body on the shot layer with a drawn mesh (the ground is not one)
func _pieces() -> Array:
	var out: Array = []
	piece_rids = []
	for node in main_node.find_children("*", "StaticBody3D", true, false):
		var piece := node as StaticBody3D
		var skin := piece.get_node_or_null("ShotSkin") as StaticBody3D # step B: the piece's shot layer is its skin
		if (piece.collision_layer & ShotLine.ENV_MASK == 0 and skin == null) or _meshes_of(piece).is_empty():
			continue
		var ground := false
		for shape in piece.find_children("*", "CollisionShape3D", true, false):
			ground = ground or (shape as CollisionShape3D).shape is HeightMapShape3D
		if not ground:
			out.append(piece)
			piece_rids.append(piece.get_rid())
			if skin:
				piece_rids.append(skin.get_rid())
	return out

func _meshes_of(piece: StaticBody3D) -> Array:
	var out: Array = []
	for node in piece.find_children("*", "MeshInstance3D", true, false):
		if (node as MeshInstance3D).mesh != null and (node as MeshInstance3D).is_visible_in_tree():
			out.append(node)
	if out.is_empty() and piece.get_parent() is MeshInstance3D and (piece.get_parent() as MeshInstance3D).mesh != null:
		out.append(piece.get_parent())
	return out

# The drawn world: one trimesh per drawn mesh of every piece
func _ghost(pieces: Array) -> StaticBody3D:
	var ghost := StaticBody3D.new()
	ghost.collision_layer = MESH_BIT
	ghost.collision_mask = 0
	root.add_child(ghost)
	var made := {}
	for piece: StaticBody3D in pieces:
		for mesh_instance: MeshInstance3D in _meshes_of(piece):
			if not made.has(mesh_instance.mesh):
				var trimesh := mesh_instance.mesh.create_trimesh_shape()
				trimesh.backface_collision = true
				made[mesh_instance.mesh] = trimesh
			var copy := CollisionShape3D.new()
			copy.shape = made[mesh_instance.mesh]
			ghost.add_child(copy)
			copy.global_transform = mesh_instance.global_transform
	return ghost

func _collider_box(piece: StaticBody3D) -> AABB:
	var box := AABB(piece.global_position, Vector3.ZERO)
	var first := true
	for node in piece.find_children("*", "CollisionShape3D", true, false):
		var shape_node := node as CollisionShape3D
		if shape_node.shape == null or shape_node.get_parent().is_in_group(ShotSkin.GROUP): # the walk shapes place the spots, in both arms
			continue
		var part: AABB = shape_node.global_transform * shape_node.shape.get_debug_mesh().get_aabb()
		box = part if first else box.merge(part)
		first = false
	return box

func _standable(at: Vector3) -> bool:
	if absf(at.x) > def.play_half_x - 1.0 or at.z < def.play_north + 1.0 or at.z > def.play_south - 1.0 or at.y < def.sea_level + 0.05:
		return false
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = body
	query.transform = Transform3D(Basis(), at + Vector3(0.0, 1.05, 0.0))
	query.collision_mask = ShotLine.ENV_MASK | ShotSkin.WALK # where a unit can stand, in both arms
	return space.intersect_shape(query, 1).is_empty()

# A standing spot 0.5 to 1.2 m outside the piece's collider box
func _spot_by(box: AABB) -> Variant:
	var centre := box.get_center()
	for attempt in 4:
		var angle := rng.randf() * TAU
		var edge := 1.0 / maxf(absf(cos(angle)) / maxf(box.size.x * 0.5, 0.05), absf(sin(angle)) / maxf(box.size.z * 0.5, 0.05))
		var flat := centre + Vector3(cos(angle), 0.0, sin(angle)) * (edge + rng.randf_range(0.5, 1.2))
		var at := Vector3(flat.x, def.height(flat.x, flat.z), flat.z)
		if _standable(at):
			return at
	return null

# A foe on the ground on the far side of the piece: within 35 degrees of the line through its centre, 6 to 30 m off
func _foe_beyond(spot: Vector3, box: AABB) -> Variant:
	var through := box.get_center() - spot
	var heading := atan2(through.z, through.x)
	for attempt in 4:
		var angle := heading + deg_to_rad(rng.randf_range(-35.0, 35.0))
		var flat := spot + Vector3(cos(angle), 0.0, sin(angle)) * rng.randf_range(6.0, 30.0)
		var at := Vector3(flat.x, def.height(flat.x, flat.z), flat.z)
		if _standable(at):
			return at
	return null

func _ray(from: Vector3, to: Vector3, mask: int, exclude: Array[RID]) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(from, from + (to - from) * (1.0 - ShotLine.SURFACE_SLACK / maxf(from.distance_to(to), 0.1)), mask)
	query.exclude = exclude
	return space.intersect_ray(query)

# The rig as CameraRig and ShotLine place it for a player at `spot` whose crosshair is on `target`
func _rig(spot: Vector3, target: Vector3) -> Dictionary:
	var pivot := spot + Vector3(0.0, pivot_y, 0.0)
	var yaw := yaw_towards(spot, target)
	var pitch := 0.0
	var side := 1.0
	var shoulder_x := CameraRig.SHOULDER.x
	var basis := Basis()
	var arm := pivot
	for i in 7:
		basis = Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch)
		if i == 3: # the side room, as CameraRig._physics_process
			var span := CameraRig.SHOULDER.x + CameraRig.SHOULDER_CLEARANCE
			var room := _side_room(pivot, basis, side, span)
			if room < CameraRig.SWAP_BLOCKED_M and _side_room(pivot, basis, -side, span) >= span:
				side = -side
				room = _side_room(pivot, basis, side, span)
			shoulder_x = clampf(room - CameraRig.SHOULDER_CLEARANCE, 0.0, CameraRig.SHOULDER.x)
		arm = pivot + basis * Vector3(side * shoulder_x, CameraRig.SHOULDER.y, 0.0)
		var to := target - arm
		yaw = atan2(-to.x, -to.z)
		pitch = atan2(to.y, Vector2(to.x, to.z).length())
	var axis := (target - arm).normalized()
	return {
		"origin": arm + axis * (spot + Vector3(0.0, aim_h, 0.0) - arm).dot(axis), "axis": axis, "yaw": yaw, "pitch": pitch, "side": side,
		"gun": spot + Basis(Vector3.UP, yaw) * Vector3(side * gun_local.x, gun_local.y, 0.0),
	}

func _side_room(pivot: Vector3, basis: Basis, side: float, span: float) -> float:
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(pivot, pivot + basis * Vector3(side * span, CameraRig.SHOULDER.y, 0.0), rig_mask))
	return span if hit.is_empty() else pivot.distance_to(hit.position)

func _shot(spot: Vector3, target: Vector3) -> Dictionary:
	var rig := _rig(spot, target)
	var drawn_mask := ShotLine.ENV_MASK | MESH_BIT
	if not _ray(rig.origin, target, drawn_mask, piece_rids).is_empty():
		return {"seen": false}
	var none: Array[RID] = []
	var aim := target
	var first := _ray(rig.origin, target, ShotLine.ENV_MASK, none) # ray 1 on the colliders
	if not first.is_empty():
		aim = first.position
	var second := _ray(rig.gun, aim, ShotLine.ENV_MASK, none) # ray 2
	var stop: Dictionary = second if not second.is_empty() else first
	if stop.is_empty():
		return {"seen": true, "reaches": true, "air": false}
	var blocker := stop.collider as Node
	if blocker.is_in_group(ShotSkin.GROUP):
		blocker = blocker.get_parent()
	return {
		"seen": true, "reaches": false, "near": (rig.gun as Vector3).distance_to(stop.position) <= NEAR_M,
		"air": _ray(rig.gun, target, drawn_mask, piece_rids).is_empty(),
		"blocker": blocker.scene_file_path.get_file().get_basename() if blocker.scene_file_path != "" else String(blocker.name),
	}

# The same shot with the real player, the real foe's hit boxes and the weapon's own two rays (no damage is dealt)
func _replay(p: Player, foe: BaseCharacter, s: Dictionary) -> Dictionary:
	place(foe, s.foe)
	var target: Vector3 = (s.foe as Vector3) + Vector3(0.0, part_h[s.part], 0.0)
	var rig := _rig(s.spot, target)
	place(p, s.spot, rad_to_deg(rig.yaw))
	p.camera_pivot.reset()
	p.camera_pivot.rotation.x = rig.pitch
	await frames(24)
	var ray := p.camera_pivot.aim_ray(p.global_position + Vector3(0.0, p.aim_height, 0.0))
	p.gun_side = p.camera_pivot.shoulder_side
	var weapon := p.current_weapon
	var reach := ray[0] + ray[1] * weapon.stats.max_range
	var query := PhysicsRayQueryParameters3D.create(ray[0], reach, weapon.RAY_MASK)
	query.exclude = weapon._ray_exclusions(p)
	query.collide_with_areas = true
	var result := ShotLine.through_gun(p, space.intersect_ray(query), reach)
	var struck := result.get("collider") as Node
	return {
		"reaches": struck != null and foe.is_ancestor_of(struck),
		"origin_off": ray[0].distance_to(rig.origin),
		"stop_m": ShotLine.gun_point(p).distance_to(result.position) if not result.is_empty() else -1.0,
	}

# Main's ruling C-6 (replaces C-2's shot-share measure: a right-shouldered rig makes a mirrored shot no mirror): the
# fair map's mirrored twins keep mirrored SHOT shapes. A twin is a piece of the same kind at the mirrored place
# (x -> -x, or z -> -z). Its shot shapes are what layer 1 meets: the ShotSkin child, or the piece's own shapes where it
# wears none. A's box in A's frame must match B's in B's frame, and A's origin mirrored B's origin across the ground (x, z), within TWIN_TOL_M, and both carry the same number of points.
const TWIN_TOL_M := 0.05
const TWIN_PTS_TOL := 0.01

func _twins(id: StringName, pieces: Array, plant: bool) -> void:
	var kind_of := func(piece: Node) -> String: return piece.scene_file_path.get_file().get_basename() if piece.scene_file_path != "" else String(piece.name)
	var pairs := 0
	var bad: Array = []
	var worst := 0.0
	var done := {}
	for a: StaticBody3D in pieces:
		if done.has(a):
			continue
		for axis in [0, 2]:
			var mirror := Vector3(-1.0, 1.0, 1.0) if axis == 0 else Vector3(1.0, 1.0, -1.0)
			if (axis == 0 and absf(a.global_position.x) < 1.0) or (axis == 2 and absf(a.global_position.z) < 1.0):
				continue
			var b: StaticBody3D = null
			for c: StaticBody3D in pieces:
				if c != a and not done.has(c) and kind_of.call(c) == kind_of.call(a) and Vector2(c.global_position.x, c.global_position.z).distance_to(Vector2(a.global_position.x * mirror.x, a.global_position.z * mirror.z)) < 1.5:
					b = c
					break
			if b == null:
				continue
			done[a] = true
			done[b] = true
			var sa := _shot_points(a, Vector3.ZERO)
			var sb := _shot_points(b, Vector3(0.3, 0.0, 0.0) if plant and pairs == 0 else Vector3.ZERO)
			if sa.is_empty() or sb.is_empty():
				break
			# Each in its own piece's frame: twins are one model placed twice (a yaw turn, not a reflection), so an
			# asymmetric model (a leaning palm) can never reflect onto its twin; what must match is the shape the
			# model carries, and the placement (the origins mirror).
			var inv_a := a.global_transform.affine_inverse()
			var inv_b := b.global_transform.affine_inverse()
			var box_a: AABB = AABB(inv_a * sa[0], Vector3.ZERO)
			for q: Vector3 in sa:
				box_a = box_a.expand(inv_a * q)
			var box_b: AABB = AABB(inv_b * sb[0], Vector3.ZERO)
			for q: Vector3 in sb:
				box_b = box_b.expand(inv_b * q)
			var d1 := (box_a.position - box_b.position).abs()
			var d2 := (box_a.end - box_b.end).abs()
			var d0 := (a.global_position * mirror - b.global_position).abs()
			var off := maxf(maxf(maxf(d1.x, maxf(d1.y, d1.z)), maxf(d2.x, maxf(d2.y, d2.z))), maxf(d0.x, d0.z))
			if d0.y > TWIN_TOL_M: # a placement height the map's author set (the map file is not this lane's): told, not failed
				print("TWIN height %s %s / %s: origins differ %.2f m in y (map placement, not the shot shape)" % [id, a.name, b.name, d0.y])
			var pts_off := absf(sa.size() - sb.size()) / float(maxi(sa.size(), sb.size()))
			worst = maxf(worst, off)
			pairs += 1
			if off > TWIN_TOL_M or pts_off > TWIN_PTS_TOL:
				bad.append("%s %s (%.1f, %.1f) / %s: box off %.3f m, points %d / %d" % [kind_of.call(a), a.name, a.global_position.x, a.global_position.z, b.name, off, sa.size(), sb.size()])
			break
	metric("coverline_twin_box_off_%s" % id, worst)
	print("TWINS %s: %d mirrored pairs, worst box offset %.3f m%s" % [id, pairs, worst, " (PLANTED 0.3 m on the first pair)" if plant else ""])
	check("%s: each mirrored twin's shot shapes mirror (box within %.2f m, points within %.0f %%)" % [id, TWIN_TOL_M, 100.0 * TWIN_PTS_TOL], pairs > 0 and bad.is_empty(),
		"%d pairs, worst box offset %.3f m; %s" % [pairs, worst, str(bad.slice(0, 5))])

# The world points of what layer 1 meets on a piece: its ShotSkin's shapes, else its own (nudged by `shift`)
func _shot_points(piece: StaticBody3D, shift: Vector3) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var skin := piece.get_node_or_null("ShotSkin") as StaticBody3D
	var holder: StaticBody3D = skin if skin != null else piece
	if holder.collision_layer & ShotSkin.ENV == 0:
		return out
	for child in holder.get_children():
		var cs := child as CollisionShape3D
		if cs == null or cs.disabled or cs.shape == null:
			continue
		var local: PackedVector3Array
		if cs.shape is ConcavePolygonShape3D:
			local = (cs.shape as ConcavePolygonShape3D).get_faces()
		elif cs.shape is ConvexPolygonShape3D:
			local = (cs.shape as ConvexPolygonShape3D).points
		elif cs.shape is BoxShape3D:
			var h: Vector3 = (cs.shape as BoxShape3D).size * 0.5
			for k in 8:
				local.append(Vector3(h.x * (1 if k & 1 else -1), h.y * (1 if k & 2 else -1), h.z * (1 if k & 4 else -1)))
		else:
			local = cs.shape.get_debug_mesh().get_faces()
		var to_world := cs.global_transform
		for q: Vector3 in local:
			out.append(to_world * q + shift)
	return out
