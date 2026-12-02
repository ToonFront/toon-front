class_name Wildlife
extends Node3D
# The small animals of the cove: gulls circling and standing, crabs on the beach that run from a unit, hens in
# the village (and a parrot and jumping fish once their models exist). They are there to be seen and nothing else:
# no collision, no health, in no group, and the match never reads them. One MultiMesh a kind.
# They draw from their own random generator, never the game's: a seeded match plays the same with or without them.

const MODEL_PATH := "res://assets/props/%s/%s.glb"
const SHADER: Shader = preload("res://shaders/wildlife.gdshader")
## The most animals on the map
const BUDGET: int = 30
## How many of each kind (a kind whose model is not installed is left out)
const COUNTS := {&"gull_fly": 7, &"gull": 5, &"crab": 8, &"hen": 5, &"parrot": 1, &"fish": 4}
const CRAB_FEAR_M: float = 4.0
const CRAB_RUN_SPEED: float = 3.0
const CRAB_WALK_SPEED: float = 0.5

## Off: no animal is made (the checks compare a match with and without them)
static var enabled: bool = true

# Where they live: the defaults are Smuggler's Cove's; another map sets its own on its Wildlife node
@export_group("Places")
## Circles of flying gulls (centre on the ground; they fly 11 to 19 m above it)
@export var gull_circles: PackedVector3Array = PackedVector3Array([Vector3(-66.0, 0.0, 52.0), Vector3(30.0, 0.0, 56.0), Vector3(0.0, 0.0, 10.0)])
## Where gulls stand (y 0 = on the ground there)
@export var gull_perches: PackedVector3Array = PackedVector3Array([Vector3(-66.3, 0.6, 46.2), Vector3(-69.7, 0.6, 54.1), Vector3(66.3, 0.6, 49.4), Vector3(-45.0, 0.0, 44.6), Vector3(33.0, 0.0, 44.8)])
## The crabs' beach: x from -beach_half_x to +beach_half_x, z from beach_z.x (their homes from beach_z.x + 1) to beach_z.y
@export var beach_half_x: float = 60.0
@export var beach_z: Vector2 = Vector2(41.5, 45.0)
## The hens' yard: a rectangle (x, z, width, depth)
@export var hen_yard: Rect2 = Rect2(62.0, 10.0, 14.0, 9.0)
## The parrot's perch, and where the fish jump: a rectangle (x, z, width, depth) of sea
@export var parrot_perch: Vector3 = Vector3(72.6, 5.1, -19.6)
@export var fish_water: Rect2 = Rect2(-50.0, 51.0, 100.0, 9.0)

var _rng := RandomNumberGenerator.new()
var _kinds: Dictionary = {} # kind -> {mm: MultiMesh, animals: Array of Dictionary}
var _time: float = 0.0

func _ready() -> void:
	if not enabled:
		return
	WorldGags.attach(self) # lane gags: the Cove's world gags at its gag spots (scripts/gags/world_gags.gd); off with the animals
	_rng.seed = 4711
	for kind: StringName in COUNTS:
		var path := MODEL_PATH % [kind, kind]
		if not ResourceLoader.exists(path) or count() + int(COUNTS[kind]) > BUDGET:
			continue
		var model := (load(path) as PackedScene).instantiate()
		var source := model.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D if not model.find_children("*", "MeshInstance3D", true, false).is_empty() else null
		if source == null:
			model.free()
			continue
		var material := ShaderMaterial.new()
		material.shader = SHADER
		var skin := source.get_active_material(0) as BaseMaterial3D
		if skin and skin.albedo_texture:
			material.set_shader_parameter("albedo_tex", skin.albedo_texture)
		material.set_shader_parameter("flap", 0.55 if kind == &"gull_fly" else 0.0)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = source.mesh
		mm.instance_count = int(COUNTS[kind])
		var holder := MultiMeshInstance3D.new()
		holder.name = String(kind).capitalize().replace(" ", "")
		holder.multimesh = mm
		holder.material_override = material
		holder.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		holder.custom_aabb = AABB(Vector3(-100, -5, -80), Vector3(200, 40, 160)) # they roam: never culled by a stale box
		add_child(holder)
		model.free()
		var animals: Array[Dictionary] = []
		for i in mm.instance_count:
			animals.append(_make(kind, i))
			mm.set_instance_custom_data(i, Color(_rng.randf(), 0.0, 0.0, 0.0))
		_kinds[kind] = {"mm": mm, "animals": animals}
	_place(0.0)

## How many animals are on the map
func count() -> int:
	var total := 0
	for kind: StringName in _kinds:
		total += (_kinds[kind]["mm"] as MultiMesh).instance_count
	return total

# Where an animal lives and how it moves, drawn once from this script's own generator
func _make(kind: StringName, i: int) -> Dictionary:
	match kind:
		&"gull_fly":
			return {"centre": gull_circles[i % gull_circles.size()], "radius": _rng.randf_range(7.0, 15.0), "height": _rng.randf_range(11.0, 19.0), "speed": _rng.randf_range(0.25, 0.4) * (1.0 if i % 2 == 0 else -1.0),
				"phase": _rng.randf() * TAU}
		&"gull":
			var spot := gull_perches[i % gull_perches.size()]
			if spot.y == 0.0:
				spot.y = Terrain.height(spot.x, spot.z)
			return {"at": spot, "yaw": _rng.randf() * TAU, "phase": _rng.randf() * TAU}
		&"crab":
			var home := Vector3(_rng.randf_range(-beach_half_x, beach_half_x), 0.0, _rng.randf_range(beach_z.x + 1.0, beach_z.y))
			return {"home": home, "at": home, "yaw": _rng.randf() * TAU, "phase": _rng.randf() * TAU}
		&"hen":
			return {"centre": Vector3(_rng.randf_range(hen_yard.position.x, hen_yard.end.x), 0.0, _rng.randf_range(hen_yard.position.y, hen_yard.end.y)), "radius": _rng.randf_range(0.6, 1.6), "speed": _rng.randf_range(0.3, 0.6), "phase": _rng.randf() * TAU}
		&"parrot":
			return {"at": parrot_perch, "yaw": 2.4, "phase": 0.0}
		_: # fish
			return {"at": Vector3(_rng.randf_range(fish_water.position.x, fish_water.end.x), 0.0, _rng.randf_range(fish_water.position.y, fish_water.end.y)), "every": _rng.randf_range(5.0, 9.0), "phase": _rng.randf() * 9.0, "yaw": _rng.randf() * TAU}

func _process(delta: float) -> void:
	if _kinds.is_empty():
		return
	_time += delta
	_place(delta)

func _place(delta: float) -> void:
	for kind: StringName in _kinds:
		var mm: MultiMesh = _kinds[kind]["mm"]
		var animals: Array = _kinds[kind]["animals"]
		for i in animals.size():
			var a: Dictionary = animals[i]
			var at := Vector3.ZERO
			var facing := Vector3.FORWARD
			var lean := 0.0
			match kind:
				&"gull_fly":
					var angle: float = a["phase"] + _time * a["speed"]
					at = (a["centre"] as Vector3) + Vector3(cos(angle) * a["radius"], a["height"] + sin(_time * 0.5 + a["phase"]) * 0.8, sin(angle) * a["radius"])
					facing = Vector3(-sin(angle), 0.0, cos(angle)) * signf(a["speed"])
					lean = -0.35 * signf(a["speed"])
				&"gull", &"parrot":
					at = a["at"]
					var look: float = a["yaw"] + sin(_time * 0.4 + a["phase"]) * 0.5
					facing = Vector3(sin(look), 0.0, cos(look))
				&"crab":
					at = _crab_step(a, delta)
					facing = Vector3(sin(a["yaw"]), 0.0, cos(a["yaw"]))
				&"hen":
					var turn: float = a["phase"] + _time * a["speed"]
					var centre: Vector3 = a["centre"]
					at = Vector3(centre.x + cos(turn) * a["radius"], 0.0, centre.z + sin(turn) * a["radius"])
					at.y = Terrain.height(at.x, at.z) + absf(sin(_time * 7.0 + a["phase"])) * 0.035 # the peck and bob
					facing = Vector3(-sin(turn), 0.0, cos(turn))
				_: # fish: out of the water in an arc for 0.9 s, every few seconds
					var since := fmod(_time + a["phase"], a["every"])
					var up := sin(clampf(since / 0.9, 0.0, 1.0) * PI)
					facing = Vector3(sin(a["yaw"]), 0.0, cos(a["yaw"]))
					at = (a["at"] as Vector3) + facing * (since if since < 0.9 else 0.9) * 1.6 + Vector3(0.0, Terrain.SEA_LEVEL - 0.4 + up * 1.1, 0.0)
			var basis := Basis.looking_at(facing, Vector3.UP, true)
			if lean != 0.0:
				basis = basis * Basis(Vector3.BACK, lean)
			mm.set_instance_transform(i, Transform3D(basis, at))

# A crab ambles about its home; a unit within 4 m sends it away, sideways, at a run. It only looks at the units.
func _crab_step(a: Dictionary, delta: float) -> Vector3:
	var at: Vector3 = a["at"]
	var nearest := Vector3.ZERO
	var nearest_far := INF
	for node in get_tree().get_nodes_in_group("characters"):
		var unit := node as Node3D
		var far := Vector2(unit.global_position.x - at.x, unit.global_position.z - at.z).length()
		if far < nearest_far:
			nearest_far = far
			nearest = unit.global_position
	var home: Vector3 = a["home"]
	var go := Vector3.ZERO
	var speed := CRAB_WALK_SPEED
	if nearest_far < CRAB_FEAR_M:
		go = Vector3(at.x - nearest.x, 0.0, at.z - nearest.z).normalized()
		speed = CRAB_RUN_SPEED
	else:
		var want := home + Vector3(cos(_time * 0.3 + a["phase"]), 0.0, sin(_time * 0.23 + a["phase"])) * 0.8
		go = Vector3(want.x - at.x, 0.0, want.z - at.z)
		go = go.normalized() if go.length() > 0.05 else Vector3.ZERO
	at += go * speed * delta
	# it stays on the beach (between the lane and the waterline) and inside the map
	at.x = clampf(at.x, -Terrain.PLAY_HALF_X + 1.0, Terrain.PLAY_HALF_X - 1.0)
	at.z = clampf(at.z, beach_z.x, Terrain.PLAY_SOUTH + 2.5)
	at.y = Terrain.height(at.x, at.z)
	if go != Vector3.ZERO:
		a["yaw"] = atan2(go.x, go.z) + PI * 0.5 # crabs go sideways
	a["at"] = at
	return at
