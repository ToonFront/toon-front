extends "res://tests/lib/test_case.gd"
# Lane coverline, C-12 (2026-12-03): the map's sandbags (scenes/hero_props/sandbags.tscn, a 1.2 m horseshoe bunker
# open on one side) are cover. How many of the rounds a shooter near them sends at a foe on the far side do they stop,
# with the old box collider (skin 0) and with the model's own shot shape (skin 1)? Both arms in ONE process: the
# suite flips ShotSkin.enabled between two boots of each map. A FIXED set of shooter spots (24 angles x 2 distances
# round each piece's walk box, no RNG), foes beyond the piece (3 bearings x 2 distances), three target heights
# (legs 0.5, torso, head) and two stances, the whole round: ray 1 from the crosshair start (the real rig, as
# coverline.gd models it; crouched = the camera Crouch.CAMERA_DROP_M and the aim height Crouch.DROP_M lower), then
# ray 2 from the gun point, on layer 1. C-13: crouched, the gun point is CrouchGun.DROP_M (0.69 m) lower, as
# ShotLine.gun_point puts it (crouch_gun=0: the old rule, the gun at the mount's 1.31 m in both stances, so a crouched
# player's ray 2 started over the bags).
#   stops  the round ends on the bags (whatever collider of the piece)
#   drawn  the same two rays against a trimesh of the piece's drawn meshes: what the eye sees (what skin 1 must follow)
# Checks (arm `judge`, default 1): (a) no round stops on the bags' air (the gun's line clear of the drawn model) and
# no drawn bag lets a round through (judge=0 is the fail-first on the old boxes; plant=1 puts the old box back over
# skin 1); (b) the Sapper's own wall (Sandbags.new, a box on layer 1) is no skinned piece, in both arms. The cover
# shares (stand / crouch) are printed, not barred: how much of a round the bags stop is the model's own height and gaps.
#   godot --headless --fixed-fps 60 --path . --script tests/suites/coverline_bags.gd [-- maps=cove judge=1 plant=1]

const MESH_BIT: int = 1 << 29
const SCENE := "hero_props/sandbags.tscn"

var space: PhysicsDirectSpaceState3D
var def: MapDef
var body := CapsuleShape3D.new()
var skins: Array[RID] = []
var pivot_y := 1.45
var aim_h := 0.95
var rig_mask := 1
var gun_local := Vector3(0.2, 1.31, 0.0)
var gun_drop := 0.0 # C-13: CrouchGun.DROP_M while the round is crouched (0 with crouch_gun=0)

func run() -> void:
	timeout_sec = 600.0
	var wanted := str(arg("maps", ""))
	var plant := int(arg("plant", 0)) == 1 # a planted fault: skin 1 gets the old box back over each piece: (a) must fail
	body.radius = 0.4
	body.height = 1.3
	var sapper := {}
	var tally := {} # "arm|stance" -> [stops, drawn, rounds]
	for id: StringName in MapRegistry.all_ids():
		if wanted != "" and not (String(id) in wanted.split(",")):
			continue
		for arm in [0, 1]:
			ShotSkin.enabled = arm == 1
			MapRegistry.select(id)
			await boot(1)
			await freeze_ai()
			def = MapRegistry.active()
			var p := player()
			space = p.get_world_3d().direct_space_state
			pivot_y = p.camera_pivot.position.y
			aim_h = p.aim_height
			rig_mask = p.camera_pivot.spring_arm.collision_mask
			gun_local = Basis(Vector3.UP, p.rotation.y).inverse() * (ShotLine.gun_point(p) - p.global_position)
			gun_local.x = absf(gun_local.x)
			var pieces: Array = []
			for node in main_node.find_children("*", "StaticBody3D", true, false):
				if String(node.scene_file_path).ends_with(SCENE):
					pieces.append(node)
			skins = []
			for node in main_node.find_children("ShotSkin", "StaticBody3D", true, false):
				skins.append((node as CollisionObject3D).get_rid())
			var ghosts := {}
			for piece: StaticBody3D in pieces:
				ghosts[piece] = _drawn(piece)
			var planted: Array = []
			if plant and arm == 1:
				for piece: StaticBody3D in pieces:
					planted.append(_old_box(piece))
			var wall := Sandbags.new() # the Sapper's tool, for check (b)
			main_node.add_child(wall)
			await frames(3)
			sapper[arm] = wall.get_node_or_null("ShotSkin") == null and wall.collision_layer & ShotLine.ENV_MASK != 0 and not wall.is_in_group(ShotSkin.GROUP)
			for piece: StaticBody3D in pieces:
				var drawn: StaticBody3D = ghosts[piece]
				for stance: String in ["stand", "crouch"]:
					var row := _round(piece, stance == "crouch")
					var key := "%d|%s" % [arm, stance]
					var t: Array = tally.get(key, [0, 0, 0, 0, 0])
					tally[key] = [t[0] + row[0], t[1] + row[1], t[2] + row[2], t[3] + row[3], t[4] + row[4]]
					print("BAGS %s %s skin%d %s: %d of %d rounds stopped by the bags (the drawn model stops %d)" % [id, piece.name, arm, stance, row[0], row[2], row[1]])
				drawn.free()
			for box: Node in planted:
				box.free()
			wall.free()
			await unboot()
	ShotSkin.enabled = true
	MapRegistry.reset()
	for stance: String in ["stand", "crouch"]:
		var a: Array = tally.get("0|" + stance, [0, 0, 1])
		var b: Array = tally.get("1|" + stance, [0, 0, 1])
		print("TOTAL %s: skin0 stops %d of %d (%.1f %%), skin1 stops %d of %d (%.1f %%), the drawn model stops %d (%.1f %%)" % [stance, a[0], a[2], 100.0 * a[0] / maxi(a[2], 1), b[0], b[2], 100.0 * b[0] / maxi(b[2], 1), b[1], 100.0 * b[1] / maxi(b[2], 1)])
	# the verdict is on the arm `judge` (1 = the shot skins; judge=0 judges the old boxes: the fail-first record)
	var judge := int(arg("judge", 1))
	var air := 0
	var through := 0
	var rounds := 0
	for stance: String in ["stand", "crouch"]:
		var t: Array = tally.get("%d|%s" % [judge, stance], [0, 0, 0, 0, 0])
		air += t[3]
		through += t[4]
		rounds += t[2]
	check("sandbags (skin %d): no round stops on the bags' air and no drawn bag lets one through, gun point to target, ray 2 alone" % judge,
		rounds > 0 and air == 0 and through == 0, "%d ray-2 lines stopped on air (the gun's line clear of the drawn model) and %d let through where the model is in the way, of %d rounds" % [air, through, rounds])
	check("the Sapper's wall is no skinned piece (a box on layer 1, no ShotSkin), skin 0 and skin 1: %s" % sapper, sapper.get(0, false) and sapper.get(1, false), "its shot shape is the 2.4 x 1.1 x 0.6 m box in both arms")

func _old_box(piece: StaticBody3D) -> StaticBody3D:
	var box := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var b := BoxShape3D.new()
	b.size = Vector3(4.2, 1.2, 3.0)
	shape.shape = b
	shape.position = Vector3(0.0, 0.6, 0.0)
	box.add_child(shape)
	piece.add_child(box) # a child of the piece: a round it stops is a round the bags stop
	return box

## The rounds for one piece in one stance: [stopped by the piece, stopped by its drawn mesh, rounds, air stops, let through]
func _round(piece: StaticBody3D, crouched: bool) -> Array:
	var centre := piece.global_position
	var half := _half_extent(piece)
	var stops := 0
	var seen := 0
	var rounds := 0
	var air := 0
	var through := 0
	var drop := Crouch.CAMERA_DROP_M if crouched else 0.0
	var aim_drop := Crouch.DROP_M if crouched else 0.0
	gun_drop = CrouchGun.DROP_M if crouched and CrouchGun.enabled else 0.0
	for a in 24:
		var angle := TAU * a / 24.0
		for off: float in [0.6, 1.4]:
			var flat := centre + Vector3(cos(angle), 0.0, sin(angle)) * (half + off)
			var spot := Vector3(flat.x, def.height(flat.x, flat.z), flat.z)
			if not _standable(spot):
				continue
			var heading := atan2(centre.z - spot.z, centre.x - spot.x)
			for bearing: float in [-30.0, 0.0, 30.0]:
				for dist: float in [8.0, 16.0]:
					var f := spot + Vector3(cos(heading + deg_to_rad(bearing)), 0.0, sin(heading + deg_to_rad(bearing))) * (half + dist)
					var foe := Vector3(f.x, def.height(f.x, f.z), f.z)
					if not _standable(foe):
						continue
					for h: float in [0.5, 1.1, 1.6]:
						var target := foe + Vector3(0.0, h, 0.0)
						var rig := _rig(spot, target, pivot_y - drop, aim_h - aim_drop)
						rounds += 1
						var hit := _fire(rig.origin, rig.gun, target, ShotLine.ENV_MASK)
						var drawn_hit := _fire(rig.origin, rig.gun, target, MESH_BIT)
						stops += int(_by(piece, hit))
						seen += int(not drawn_hit.is_empty())
						# the fidelity measure is ray 2 alone, gun point to the target (the stance's own gun point), and no other collider moves ray 1's aim point between the two worlds
						var line := _ray(rig.gun, target, ShotLine.ENV_MASK)
						var drawn_line := _ray(rig.gun, target, MESH_BIT)
						air += int(_by(piece, line) and drawn_line.is_empty())
						through += int(not drawn_line.is_empty() and (line.is_empty() or (rig.gun as Vector3).distance_to(line.position) > (rig.gun as Vector3).distance_to(drawn_line.position) + 0.05))
	return [stops, seen, rounds, air, through]

func _by(piece: StaticBody3D, hit: Dictionary) -> bool:
	return not hit.is_empty() and (piece == ShotSkin.owner_of(hit.collider) or piece.is_ancestor_of(hit.collider) or (hit.collider as Node).get_parent() == piece or (hit.collider as Node).get_parent().get_parent() == piece)

## ray 1 from the crosshair start to the target, then ray 2 from the gun point to what ray 1 met (ShotLine.through_gun)
func _fire(origin: Vector3, gun: Vector3, target: Vector3, mask: int) -> Dictionary:
	var first := _ray(origin, target, mask)
	var second := _ray(gun, target if first.is_empty() else first.position, mask)
	return first if second.is_empty() else second

# The rig as CameraRig and ShotLine place it for a player at `spot` whose crosshair is on `target` (as coverline.gd)
func _rig(spot: Vector3, target: Vector3, pivot_h: float, aim_height: float) -> Dictionary:
	var pivot := spot + Vector3(0.0, pivot_h, 0.0)
	var yaw := yaw_towards(spot, target)
	var pitch := 0.0
	var side := 1.0
	var shoulder_x := CameraRig.SHOULDER.x
	var basis := Basis()
	var arm := pivot
	for i in 7:
		basis = Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch)
		if i == 3:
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
		"origin": arm + axis * (spot + Vector3(0.0, aim_height, 0.0) - arm).dot(axis),
		"gun": spot + Basis(Vector3.UP, yaw) * Vector3(side * gun_local.x, gun_local.y - gun_drop, 0.0),
	}

func _side_room(pivot: Vector3, basis: Basis, side: float, span: float) -> float:
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(pivot, pivot + basis * Vector3(side * span, CameraRig.SHOULDER.y, 0.0), rig_mask))
	return span if hit.is_empty() else pivot.distance_to(hit.position)

func _half_extent(piece: StaticBody3D) -> float:
	var r := 0.0
	for node in piece.find_children("*", "CollisionShape3D", true, false):
		var s := node as CollisionShape3D
		if s.shape != null and not s.get_parent().is_in_group(ShotSkin.GROUP):
			var box: AABB = s.global_transform * s.shape.get_debug_mesh().get_aabb()
			r = maxf(r, maxf(box.size.x, box.size.z) * 0.5)
	return maxf(r, 1.0)

func _drawn(piece: StaticBody3D) -> StaticBody3D:
	var ghost := StaticBody3D.new()
	ghost.collision_layer = MESH_BIT
	ghost.collision_mask = 0
	root.add_child(ghost)
	for node in piece.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null or not mi.is_visible_in_tree():
			continue
		var trimesh := mi.mesh.create_trimesh_shape()
		trimesh.backface_collision = true
		var part := CollisionShape3D.new()
		part.shape = trimesh
		ghost.add_child(part)
		part.global_transform = mi.global_transform
	return ghost

func _standable(at: Vector3) -> bool:
	if absf(at.x) > def.play_half_x - 1.0 or at.z < def.play_north + 1.0 or at.z > def.play_south - 1.0 or at.y < def.sea_level + 0.05:
		return false
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = body
	query.transform = Transform3D(Basis(), at + Vector3(0.0, 1.05, 0.0))
	query.collision_mask = ShotLine.ENV_MASK | ShotSkin.WALK
	query.exclude = skins # the walk shapes place the spots, in both arms
	return space.intersect_shape(query, 1).is_empty()

func _ray(from: Vector3, to: Vector3, mask: int) -> Dictionary:
	return space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + (to - from) * (1.0 - ShotLine.SURFACE_SLACK / maxf(from.distance_to(to), 0.1)), mask))
