class_name HatGull
extends Node3D
# The hat gull (GAME_DESIGN 4.1): now and then a gull comes for a hat that has lain on the ground a while (SentPacking),
# takes it and flies off the map with it. One thief at a time. It comes in high from outside the map, dives to the hat
# in one swoop, snatches it on the way through and climbs out on the far side. Reduced motion: no swoop and no sway: it
# flies in level, drops straight down to the hat, rises straight up and flies out level: the same information (a gull
# took the hat).
# The flight is a polyline planned at the start and checked against the world (a ray a segment), so it never flies
# through a roof or a cliff; a hat with no clear line in any of a few directions is left alone.
# It reads SentPacking's hats only, draws from its own seeded generator (never the global one) and changes nothing in
# the match. Cost: one MultiMesh of one gull (one draw call while it flies); the hat it carries is drawn by SentPacking.

const GROUP := "hat_gull"
const MODEL := "res://assets/props/gull_fly/gull_fly.glb"
const SHADER: Shader = preload("res://shaders/wildlife.gdshader")
## It looks for a hat every this many seconds, and flies with this chance when one has rested long enough
const TRY_EVERY: float = 5.0
const CHANCE: float = 0.12
const MIN_REST: float = 6.0
## It flies this high above the hat; the swoop down to it and up again takes this far on each side of it (m)
const CRUISE: float = 16.0
const SWOOP_HALF: float = 16.0
## Its body passes this high over the hat; the hat hangs this far under it
const GRAB_HEIGHT: float = 0.45
const SPEED: float = 11.0
## Reduced motion: straight down to the hat and up again at this speed
const DROP_SPEED: float = 4.0
## It comes from and leaves to this far outside the map's mesh
const MARGIN: float = 10.0
const DIRECTION_TRIES: int = 6
const SEED: int = 20261124

## Off: it never starts a flight (the controlled checks of other suites)
var active: bool = true
var chance: float = CHANCE
## "idle" or "fly"
var state: String = "idle"
## One entry a flight: {n, start, hat (id), at (the hat on the ground), angle, took, grab (time), end (time), out (last point)}
var thefts: Array[Dictionary] = []
var last_update_us: int = 0

var _packing: SentPacking = null
var _rng := RandomNumberGenerator.new()
var _time: float = 0.0
var _next_try: float = TRY_EVERY
var _path := PackedVector3Array()
var _speeds := PackedFloat32Array()
var _grab: int = -1
var _seg: int = 0
var _seg_done: float = 0.0
var _target_id: int = -1
var _carried: Dictionary = {}
var _theft: Dictionary = {}
var _facing := Vector3.FORWARD
var _mm: MultiMesh = null
## Kept here: a headless (dummy) renderer gives no MultiMesh transform back
var _xf := Transform3D()

static func make(packing: SentPacking) -> HatGull:
	var node := HatGull.new()
	node.name = "HatGull"
	node._packing = packing
	return node

func _ready() -> void:
	add_to_group(GROUP)
	_rng.seed = SEED
	if not ResourceLoader.exists(MODEL):
		return
	var model := (load(MODEL) as PackedScene).instantiate()
	var found := model.find_children("*", "MeshInstance3D", true, false)
	if not found.is_empty():
		var source := found[0] as MeshInstance3D
		var material := ShaderMaterial.new()
		material.shader = SHADER
		var skin := source.get_active_material(0) as BaseMaterial3D
		if skin and skin.albedo_texture:
			material.set_shader_parameter("albedo_tex", skin.albedo_texture)
		material.set_shader_parameter("flap", 0.55)
		_mm = MultiMesh.new()
		_mm.transform_format = MultiMesh.TRANSFORM_3D
		_mm.use_custom_data = true
		_mm.mesh = source.mesh
		_mm.instance_count = 1
		_mm.visible_instance_count = 0
		var holder := MultiMeshInstance3D.new()
		holder.name = "Gull"
		holder.multimesh = _mm
		holder.material_override = material
		holder.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		holder.custom_aabb = AABB(Vector3(-300, -20, -300), Vector3(600, 80, 600)) # it flies far: never culled by a stale box
		add_child(holder)
	model.free()

## Start again from this seed (the checks replay a theft)
func reseed(value: int) -> void:
	_rng.seed = value
	_time = 0.0
	_next_try = TRY_EVERY
	thefts.clear()
	if not _carried.is_empty() and _packing and is_instance_valid(_packing):
		_packing.drop_carried(int(_carried.id))
	_land()

func frame_cost() -> Dictionary:
	return {"draw": 1 if state == "fly" else 0, "transparent": 0, "particles": 0, "update_us": last_update_us}

## Where the gull is (its body) and how it is turned
func position_now() -> Vector3:
	return _xf.origin

func transform_now() -> Transform3D:
	return _xf

func _physics_process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_time += delta
	if state == "fly":
		_advance(delta)
	elif active and _time >= _next_try:
		_next_try = _time + TRY_EVERY
		_try()
	last_update_us = Time.get_ticks_usec() - t0

# ---- choosing a hat ------------------------------------------------------------------------------

func _try() -> void:
	if _packing == null or not is_instance_valid(_packing) or _mm == null or not is_inside_tree():
		return
	var ready: Array[Dictionary] = []
	for hat in _packing.hats:
		if hat.state == "rest" and _packing.rested_for(hat) >= MIN_REST:
			ready.append(hat)
	if ready.is_empty() or _rng.randf() >= chance:
		return
	var hat: Dictionary = ready[_rng.randi() % ready.size()]
	for i in DIRECTION_TRIES:
		var angle := _rng.randf() * TAU
		if _plan(hat.pos, Vector3(cos(angle), 0.0, sin(angle))) and _clear():
			_target_id = int(hat.id)
			_theft = {"n": thefts.size(), "start": _time, "hat": _target_id, "at": hat.pos, "angle": angle, "took": false,
				"grab": -1.0, "end": -1.0, "out": Vector3.INF}
			_seg = 0
			_seg_done = 0.0
			state = "fly"
			_mm.visible_instance_count = 1
			_place(_path[0], _path[1] - _path[0])
			return
	_path.clear()

## The map's ground plan (x, z) the gull comes from and leaves to, grown by the margin
func _rect() -> Rect2:
	var def := MapRegistry.active()
	var rect := Rect2(-88.0, -58.0, 176.0, 114.0)
	if def:
		rect = Rect2(Vector2(def.mesh_min), Vector2(def.mesh_max - def.mesh_min))
	return rect.grow(MARGIN)

static func _exit_distance(p: Vector2, d: Vector2, rect: Rect2) -> float:
	var t := INF
	if d.x > 1e-6:
		t = minf(t, (rect.end.x - p.x) / d.x)
	elif d.x < -1e-6:
		t = minf(t, (rect.position.x - p.x) / d.x)
	if d.y > 1e-6:
		t = minf(t, (rect.end.y - p.y) / d.y)
	elif d.y < -1e-6:
		t = minf(t, (rect.position.y - p.y) / d.y)
	return maxf(t, 0.0)

# The flight from outside the map to the hat and out again, as a polyline with a speed per segment
func _plan(at: Vector3, dir: Vector3) -> bool:
	var rect := _rect()
	var flat := Vector2(at.x, at.z)
	var s_in := maxf(_exit_distance(flat, -Vector2(dir.x, dir.z), rect), SWOOP_HALF + 1.0)
	var s_out := maxf(_exit_distance(flat, Vector2(dir.x, dir.z), rect), SWOOP_HALF + 1.0)
	var low := at + Vector3.UP * GRAB_HEIGHT
	var top := low + Vector3.UP * CRUISE
	_path.clear()
	_speeds.clear()
	if AccessSettings.reduced_motion:
		for p in [top - dir * s_in, top, low, top, top + dir * s_out]:
			_path.append(p)
		for v in [SPEED, DROP_SPEED, DROP_SPEED, SPEED]:
			_speeds.append(v)
		_grab = 2
		return true
	_path.append(top - dir * s_in)
	var steps := int(SWOOP_HALF * 2.0)
	for k in steps + 1:
		var s := -SWOOP_HALF + float(k) * 2.0 * SWOOP_HALF / float(steps)
		var u := absf(s) / SWOOP_HALF
		_path.append(low + dir * s + Vector3.UP * CRUISE * u * u * (3.0 - 2.0 * u)) # smoothstep: level at the hat and at the top
	_path.append(top + dir * s_out)
	_grab = 1 + steps / 2
	for i in _path.size() - 1:
		_speeds.append(SPEED)
	return true

func _clear() -> bool:
	var space := get_world_3d().direct_space_state
	for i in _path.size() - 1:
		var query := PhysicsRayQueryParameters3D.create(_path[i], _path[i + 1], 1)
		query.hit_from_inside = true
		if not space.intersect_ray(query).is_empty():
			return false
	return true

# ---- the flight ---------------------------------------------------------------------------------

func _advance(delta: float) -> void:
	var left := delta
	while left > 0.0 and _seg < _path.size() - 1:
		var length := _path[_seg].distance_to(_path[_seg + 1])
		var need := (length - _seg_done) / _speeds[_seg]
		if need > left:
			_seg_done += left * _speeds[_seg]
			left = 0.0
		else:
			left -= need
			_seg += 1
			_seg_done = 0.0
			if _seg == _grab:
				_snatch()
	if _seg >= _path.size() - 1:
		var last := _path.size() - 1
		_place(_path[last], _path[last] - _path[last - 1])
		_finish()
		return
	var a := _path[_seg]
	var b := _path[_seg + 1]
	var length := a.distance_to(b)
	_place(a.lerp(b, _seg_done / length) if length > 1e-4 else b, b - a)

func _snatch() -> void:
	_theft.grab = _time
	if _packing and is_instance_valid(_packing):
		_carried = _packing.take_hat(_target_id)
	_theft.took = not _carried.is_empty()

func _place(at: Vector3, heading: Vector3) -> void:
	var flat := Vector3(heading.x, 0.0, heading.z)
	if flat.length() > 0.01:
		_facing = flat.normalized()
	var look := _facing
	var basis := Basis.IDENTITY
	if AccessSettings.reduced_motion:
		basis = Basis.looking_at(look, Vector3.UP, true)
	else:
		if heading.length() > 0.01:
			look = (_facing + Vector3.UP * clampf(heading.normalized().y, -0.8, 0.8)).normalized() # nose along the dive
		basis = Basis.looking_at(look, Vector3.UP, true) * Basis(Vector3.BACK, sin(_time * 2.3) * 0.18) # a little sway
	_xf = Transform3D(basis, at)
	if _mm:
		_mm.set_instance_transform(0, _xf)
	if not _carried.is_empty():
		_carried.pos = at + Vector3.DOWN * GRAB_HEIGHT
		if _packing and is_instance_valid(_packing):
			_packing.redraw()

func _finish() -> void:
	_theft.end = _time
	_theft.out = position_now()
	if not _carried.is_empty() and _packing and is_instance_valid(_packing):
		_packing.drop_carried(int(_carried.id))
	thefts.append(_theft)
	_land()
	_next_try = _time + TRY_EVERY

func _land() -> void:
	state = "idle"
	_carried = {}
	_theft = {}
	_target_id = -1
	if _mm:
		_mm.visible_instance_count = 0
