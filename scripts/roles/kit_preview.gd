class_name KitPreview
extends MeshInstance3D
# Lane kitfeel: what button 2 (E) or 3 (Q) would do, drawn on the ground in the world while it is ready and aimed. One
# mesh, one draw call, depth-tested: a body in front covers it, so it never hides a foe the way a HUD ring would.
#   ring   its radius is the rule's own (KitAbilities); lane  the barrel's and the barge's length and half width
# Shown: Q for a moment when it becomes full (K8: RoleLayer.MOMENT_RING_SECONDS). E while it would matter: the bandage with a hurt body in its reach, the barge with a foe in its
# lane, the keg and the bell while the player looks down at the ground. Never while the trigger is held, never when dead.
# Presentation only: plan() makes read-only queries with the same planners the abilities use.

const INK := Color(1.0, 0.97, 0.9, 0.9)
const EDGE := Color(0.05, 0.06, 0.08, 0.85)
const SEGMENTS: int = 64
const LIFT: float = 0.07
## The look-down that shows what E would set at the feet (sine of about 12 degrees)
const LOOK_DOWN: float = 0.2
## The ground under the line is asked again after this move (m) or this many ticks
const DRAPE_MOVE: float = 0.25
const DRAPE_TICKS: int = 12

## What is shown (plan's result; empty: nothing). `points`: the line on the ground (world), of a ring or a lane
var shown: Dictionary = {}
var points: PackedVector3Array = PackedVector3Array()
var _drawn_at := Vector3.INF
var _drawn_id: StringName = &""
var _ticks: int = 0

func _init() -> void:
	name = "KitPreview"
	mesh = ImmediateMesh.new()
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	top_level = true
	visible = false
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.vertex_color_use_as_albedo = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	material_override = m

## {id, kind: &"ring" | &"lane", at, radius (ring), dir, length, half (lane)} of the button that shows, or {}
static func plan(state: RoleState, origin: Vector3, direction: Vector3, moment: bool) -> Dictionary:
	if state == null or state.unit == null or state.role == null or state.role.gadget == null or state.role.moment == null:
		return {}
	var unit := state.unit
	if unit.health_component.is_dead or unit.ride != null or state.pull != null or state.barge != null:
		return {}
	var dir := direction.normalized()
	if moment and state.moment_ready():
		var id := state.role.moment.id
		match id:
			&"boarding_party":
				return _ring(id, unit.global_position, KitAbilities.PARTY_RADIUS)
			&"pepper_pot":
				return _ring(id, KitAbilities.landing(unit, origin, dir, KitAbilities.PEPPER_RANGE), KitAbilities.PEPPER_RADIUS)
			&"flare":
				return _ring(id, unit.global_position, CutlassRun.LOCK_RANGE_M) # lane cutlass: the run's lock range round the Corsair
			&"blazing_barrel":
				return _lane(id, unit, dir, KitAbilities.BARREL_RANGE, KitAbilities.BARREL_REACH)
	if state.gadget_ready_in() > 0.0:
		return {}
	var gadget := state.role.gadget.id
	match gadget:
		&"field_bandage":
			var hurt := unit.health_component.current_hp < unit.health_component.max_hp
			if unit.bandage_ticks_remaining <= 0 and (hurt or KitAbilities.nearest_hurt_mate(unit, KitAbilities.BANDAGE_MATE_RADIUS) != null):
				return _ring(gadget, unit.global_position, KitAbilities.BANDAGE_MATE_RADIUS)
		&"keg_mine":
			if dir.y < -LOOK_DOWN and unit.is_on_floor():
				return _ring(gadget, unit.global_position, KitAbilities.MINE_REACH)
		&"signal_bell":
			if dir.y < -LOOK_DOWN and unit.is_on_floor():
				return _ring(gadget, unit.global_position, KitAbilities.BELL_RADIUS)
		&"shoulder_barge":
			var lane := _lane(gadget, unit, dir, KitAbilities.BARGE_DISTANCE, KitAbilities.BARGE_REACH)
			return lane if _foe_in(lane, unit) else {}
	return {}

static func _ring(id: StringName, at: Vector3, radius: float) -> Dictionary:
	return {"id": id, "kind": &"ring", "at": at, "radius": radius}

static func _lane(id: StringName, unit: BaseCharacter, dir: Vector3, length: float, half: float) -> Dictionary:
	return {"id": id, "kind": &"lane", "at": unit.global_position, "dir": KitAbilities.flat(dir, unit), "length": length, "half": half}

static func _foe_in(lane: Dictionary, unit: BaseCharacter) -> bool:
	var dir: Vector3 = lane.dir
	for foe in KitAbilities.foes_near(unit.get_tree(), unit.team, unit.global_position, float(lane.length) + float(lane.half)):
		var d := foe.global_position - unit.global_position
		var ahead := d.dot(dir)
		if ahead > 0.0 and absf(d.y) < 1.6 and absf(d.dot(dir.cross(Vector3.UP))) <= float(lane.half):
			return true
	return false

## Draws `what` (plan's result), or hides. Each physics tick, from RoleLayer.
func show_plan(what: Dictionary, cam: Camera3D) -> void:
	shown = what
	visible = not what.is_empty() and cam != null
	if not visible:
		points = PackedVector3Array()
		_drawn_id = &""
		return
	_ticks += 1
	var key: Vector3 = what.at if what.kind == &"ring" else (what.at as Vector3) + (what.dir as Vector3) * float(what.length)
	if what.id == _drawn_id and key.distance_to(_drawn_at) < DRAPE_MOVE and _ticks < DRAPE_TICKS:
		if what.kind == &"ring": # between two drapes the ring slides with its centre
			global_position = what.at
		return
	_ticks = 0
	_drawn_id = what.id
	_drawn_at = key
	global_position = what.at
	points = outline(what, get_world_3d())
	_build(cam.global_position)

## The line on the ground: a ring's points lie on its radius (flat), a lane's on its two sides and its arrow head
static func outline(what: Dictionary, world: World3D) -> PackedVector3Array:
	var flat := PackedVector3Array()
	var at: Vector3 = what.at
	if what.kind == &"ring":
		for k in SEGMENTS + 1:
			flat.append(at + Vector3(cos(k * TAU / SEGMENTS), 0.0, sin(k * TAU / SEGMENTS)) * float(what.radius))
	else:
		var dir: Vector3 = what.dir
		var side := dir.cross(Vector3.UP) * float(what.half)
		var body := float(what.length) - float(what.half) * 1.5
		var steps := maxi(4, ceili(body))
		for k in steps + 1:
			flat.append(at + side + dir * (body * k / steps))
		flat.append(at + dir * float(what.length))
		for k in steps + 1:
			flat.append(at - side + dir * (body * (steps - k) / steps))
	var out := PackedVector3Array()
	var last := at.y
	for p in flat:
		var ground: Variant = RoleTools.ground(world, p, 4.0, 2.0)
		last = (ground as Vector3).y if ground != null else last
		out.append(Vector3(p.x, last + LIFT, p.z))
	return out

func _build(eye: Vector3) -> void:
	var im := mesh as ImmediateMesh
	im.clear_surfaces()
	if points.size() < 2:
		return
	im.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	var closed := points[0].is_equal_approx(points[points.size() - 1])
	var last := points.size() - 1
	for band: Array in [[EDGE, 2.2, 0.0], [INK, 1.0, 0.015]]:
		var ends: Array[Vector3] = []
		for i in points.size():
			var before := points[i - 1] if i > 0 else points[last - 1 if closed else 0]
			var after := points[i + 1] if i < last else points[1 if closed else last]
			var along := after - before
			along.y = 0.0
			var out := along.normalized().cross(Vector3.UP) if along.length() > 0.001 else Vector3.RIGHT
			var half := maxf(0.05, points[i].distance_to(eye) * 0.0045) * float(band[1]) # about the same width on screen at any distance
			var base := points[i] - global_position + Vector3(0.0, band[2], 0.0)
			ends.append(base - out * half)
			ends.append(base + out * half)
		im.surface_set_color(band[0])
		for i in points.size() - 1:
			for c: int in [0, 1, 3, 0, 3, 2]:
				im.surface_add_vertex(ends[i * 2 + c])
	im.surface_end()
