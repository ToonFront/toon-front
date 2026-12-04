extends "res://tests/lib/test_case.gd"
# Lane camview (BRIEF step 3): the camera-vs-gun gap of the SHOULDER and the CENTRED camera, the same spots for both.
# For every cover piece of the map (the children of NavigationRegion3D/Cover) the foe stands at the bot cover points
# (8 spots hugging the piece, 0.5 m out from its footprint, on the ground) and the shooter at 40 spots around it
# (10 bearings x 6/10/15/22 m). The shooter aims the crosshair at the foe's chest. Per pair and mode:
#   sees  ray 1 (CameraRig.aim_ray: the honest start on the lens axis, to the chest) meets no wall before the chest
#   gun   ray 2 (ShotLine.gun_point to the chest, ENV_MASK, SURFACE_SLACK) meets no wall
#   false hope    = sees and not gun (the crosshair is on him, the round hits the cover)
#   hidden chance = gun and not sees
# The lens is the real rig's geometry (pivot, the mode's framing, the spring arm's ray to the wall behind), solved so
# its axis runs through the foe's chest; the shooter's gun point and chest come from the live local Player.
#   godot --headless --path . --script tools/camview_gap.gd -- map=cove [shoulder_side=1]
# Prints GAP map=<m> mode=<m> scope=<all|piece> pairs=.. sees=.. gun=.. false_hope=..% hidden=..% and the worst pieces.

const RADII: Array[float] = [6.0, 10.0, 15.0, 22.0]
const BEARINGS: int = 10
const HUG_M: float = 0.5
const COVER_POINTS: int = 8

var _space: PhysicsDirectSpaceState3D
var _pivot_y: float
var _chest: float
var _gun_local: Vector3
var _arm_mask: int

var map_wanted: String = "" # a suite (tests/suites/camview_gap_<map>.gd) sets it; the command line's map= otherwise

func run() -> void:
	timeout_sec = float(arg("timeout", 900.0))
	if map_wanted != "":
		MapRegistry.select(StringName(map_wanted))
	await boot(1)
	await freeze_ai()
	await frames(10)
	var p: Player = null
	for n in root.get_tree().get_nodes_in_group("characters"):
		if n is Player and (n as Player).is_multiplayer_authority():
			p = n
			break
	_space = p.get_world_3d().direct_space_state
	_pivot_y = p.camera_pivot.position.y
	_chest = p.aim_height
	_gun_local = Basis(Vector3.UP, -p.rotation.y) * (ShotLine.gun_point(p) - p.global_position)
	_arm_mask = p.spring_arm.collision_mask
	var cover := main_node.find_child("Cover", true, false)
	var map_id := str(MapRegistry.active().id)
	print("GAPSETUP map=%s pieces=%d pivot=%.2f chest=%.2f gun_local=%s arm_mask=%d" % [map_id, cover.get_child_count(), _pivot_y, _chest, str(_gun_local), _arm_mask])
	var side := float(arg("shoulder_side", 1.0))
	var modes := {
		"shoulder": {"off": Vector3(CameraRig.SHOULDER.x * side, CameraRig.SHOULDER.y, 0.0), "arm": CameraRig.ARM_LENGTH},
		"centred": {"off": CameraRig.CENTRED_OFFSET, "arm": CameraRig.CENTRED_ARM},
	}
	var tally := {}
	for m in modes:
		tally[m] = {"all": _zero(), "fountain": _zero(), "pieces": {}}
	for piece in cover.get_children():
		var box := _aabb(piece)
		if box.size == Vector3.ZERO:
			continue
		var foes := _cover_points(box)
		var shooters := _shooter_spots(box)
		var fountain := str(piece.name).to_lower().contains("fountain")
		for m in modes:
			var t: Dictionary = tally[m]
			var pt := _zero()
			for foe in foes:
				var target: Vector3 = foe + Vector3(0.0, _chest, 0.0)
				for s in shooters:
					var r := _pair(s, target, modes[m].off, modes[m].arm)
					for k in r:
						pt[k] += r[k]
			for k in pt:
				t.all[k] += pt[k]
				if fountain:
					t.fountain[k] += pt[k]
			t.pieces[str(piece.name)] = pt
	for m in modes:
		check("camview gap: %s %s measured over >= 500 cover-point x spot pairs" % [map_id, m], tally[m].all.pairs >= 500, "pairs %d" % tally[m].all.pairs)
		var t: Dictionary = tally[m]
		_print(map_id, m, "all", t.all)
		_print(map_id, m, "fountain", t.fountain)
		var names: Array = t.pieces.keys()
		names.sort_custom(func(a, b): return t.pieces[a].false_hope > t.pieces[b].false_hope)
		for nm in names.slice(0, 3):
			_print(map_id, m, "piece:" + nm, t.pieces[nm])
	await unboot()

func _zero() -> Dictionary:
	return {"pairs": 0, "sees": 0, "gun": 0, "false_hope": 0, "hidden": 0}

func _print(map_id: String, m: String, scope: String, t: Dictionary) -> void:
	var n := maxf(1.0, t.pairs)
	print("GAP map=%s mode=%s scope=%s pairs=%d sees=%.1f%% gun=%.1f%% false_hope=%.2f%% hidden=%.2f%%" % [
		map_id, m, scope, t.pairs, 100.0 * t.sees / n, 100.0 * t.gun / n, 100.0 * t.false_hope / n, 100.0 * t.hidden / n])

## One shooter at feet `s` aiming the crosshair at `target`
func _pair(s: Vector3, target: Vector3, off: Vector3, arm: float) -> Dictionary:
	var yaw := 0.0
	var pitch := 0.0
	var lens := Vector3.ZERO
	var axis := Vector3.FORWARD
	for i in 5:
		var root := s + Vector3(0.0, _pivot_y, 0.0) + Basis.from_euler(Vector3(pitch, yaw, 0.0)) * off
		var back := Basis.from_euler(Vector3(pitch, yaw, 0.0)) * Vector3(0.0, 0.0, arm)
		var hit := _space.intersect_ray(PhysicsRayQueryParameters3D.create(root, root + back, _arm_mask))
		lens = root + back if hit.is_empty() else hit.position - back.normalized() * 0.2
		var d := (target - lens).normalized()
		yaw = atan2(-d.x, -d.z)
		pitch = asin(clampf(d.y, -1.0, 1.0))
		axis = d
	var chest := s + Vector3(0.0, _chest, 0.0)
	var origin := lens + axis * maxf(0.0, (chest - lens).dot(axis))
	var sees := _clear(origin, target)
	var gun := _clear(s + Basis(Vector3.UP, yaw) * _gun_local, target)
	return {"pairs": 1, "sees": int(sees), "gun": int(gun), "false_hope": int(sees and not gun), "hidden": int(gun and not sees)}

func _clear(from: Vector3, to: Vector3) -> bool:
	var line := to - from
	var length := line.length()
	if length <= ShotLine.SURFACE_SLACK:
		return true
	return _space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + line * ((length - ShotLine.SURFACE_SLACK) / length), ShotLine.ENV_MASK)).is_empty()

func _aabb(n: Node) -> AABB:
	var out := AABB()
	var first := true
	for c in n.find_children("*", "CollisionShape3D", true, false) + ([n] if n is CollisionShape3D else []):
		var cs := c as CollisionShape3D
		if cs.shape == null or cs.disabled:
			continue
		var body := cs.get_parent() as CollisionObject3D
		if body == null or not (body.collision_layer & ShotLine.ENV_MASK):
			continue
		var b := cs.global_transform * cs.shape.get_debug_mesh().get_aabb()
		out = b if first else out.merge(b)
		first = false
	return out

## Ground under (x, z) near the piece's base, or NAN when there is none or a body would not fit there
func _ground(x: float, z: float, base_y: float) -> Vector3:
	var hit := _space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(x, base_y + 4.0, z), Vector3(x, base_y - 4.0, z), ShotLine.ENV_MASK))
	if hit.is_empty():
		return Vector3(NAN, NAN, NAN)
	var g: Vector3 = hit.position
	if not _space.intersect_ray(PhysicsRayQueryParameters3D.create(g + Vector3(0, 0.1, 0), g + Vector3(0, 1.8, 0), ShotLine.ENV_MASK)).is_empty():
		return Vector3(NAN, NAN, NAN)
	return g

func _cover_points(box: AABB) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var c := box.get_center()
	var r := maxf(box.size.x, box.size.z) * 0.5 + HUG_M
	for i in COVER_POINTS:
		var a := i * TAU / COVER_POINTS
		var g := _ground(c.x + cos(a) * r, c.z + sin(a) * r, box.position.y)
		if not is_nan(g.x):
			out.append(g)
	return out

func _shooter_spots(box: AABB) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var c := box.get_center()
	for rad in RADII:
		for i in BEARINGS:
			var a := (i + 0.5) * TAU / BEARINGS
			var g := _ground(c.x + cos(a) * rad, c.z + sin(a) * rad, box.position.y)
			if not is_nan(g.x):
				out.append(g)
	return out
