extends Node
# Lane breakable (2026-12-03, destruction spec v1): the marks props wear, client decoration only. Nothing here goes
# back to the sim, nothing is sent: a client draws its own marks from the rounds it sees (WeaponFX's impact, one line).
#   hits    every round that strikes a prop leaves a mark where it struck (a hole in wood and sacks, a pale chip in
#           stone): one MultiMesh a prop, at most HITS_CAP, the oldest reused. A stage step clears them (the new
#           stage's model carries its own wear).
#   wear    a stage that keeps the prop's own look (S1) shows `wear` fixed marks on it, the same on every client.
#   scorch  a ruin made by a blast gets a burnt patch on the ground and a fan of debris thrown away from the blast;
#           a ruin worn down by rounds gets neither (a neat pile). Both stay all match.
# No match RNG: each mark's turn and size come from a local generator seeded by the prop and the count.
# A headless run (a server, a sim) builds no node at all, unless the suite sets `headless_too`.

const HITS_CAP := 24
const FAN_PIECES := 8
const COLOURS := {"wood": Color(0.2, 0.13, 0.08), "stone": Color(0.86, 0.84, 0.78), "sack": Color(0.27, 0.2, 0.12)}
const WEAR_COLOURS := {"wood": Color(0.36, 0.25, 0.15), "stone": Color(0.55, 0.52, 0.47), "sack": Color(0.62, 0.52, 0.34)}
const SCORCH := Color(0.27, 0.23, 0.19) # soot on the ground: dark, not black (LOOK 2026-12-03: a black disc read as a hole)
const SCORCH_BLOTS := 7
const FAN_COLOURS := {"wood": Color(0.5, 0.36, 0.22), "stone": Color(0.66, 0.63, 0.57), "sack": Color(0.72, 0.62, 0.42)}
## A round counts on a prop within this of its collider box (the ray stops on its surface)
const NEAR_M := 0.12

static var headless_too: bool = false
static var _quad: QuadMesh = null
static var _cube: BoxMesh = null
static var _disc: CylinderMesh = null

var _owner: Node = null
var _count: Dictionary = {} # prop index -> rounds marked since its last step

static func attach(breakables: Node) -> Node:
	if DisplayServer.get_name() == "headless" and not headless_too:
		return null
	var node := new()
	node.name = "BreakableMarks"
	node._owner = breakables
	breakables.add_child(node)
	return node

## A round struck the world at `at`: a mark on the prop it struck, if it struck one
func mark(at: Vector3, normal: Vector3) -> void:
	var props: Array = _owner.get(&"props")
	for prop: RefCounted in props:
		var body: Node3D = prop.get(&"body")
		var local := body.global_transform.affine_inverse() * at
		if (prop.get(&"box") as AABB).grow(NEAR_M).has_point(local):
			_hit(prop, at, normal)
			return

func marks_on(index: int) -> int:
	var props: Array = _owner.get(&"props")
	var mm := _mm(props[index], "BreakMarks", false)
	return mm.multimesh.visible_instance_count if mm else 0

func _hit(prop: RefCounted, at: Vector3, normal: Vector3) -> void:
	var index := int(prop.get(&"index"))
	var n := int(_count.get(index, 0))
	_count[index] = n + 1
	var mm := _mm(prop, "BreakMarks", true, HITS_CAP, COLOURS)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([index, n])
	var size := rng.randf_range(0.09, 0.16)
	mm.multimesh.set_instance_transform(n % HITS_CAP, mm.global_transform.affine_inverse() * _facing(at + normal * 0.012, normal, rng.randf_range(0.0, TAU), size))
	mm.multimesh.visible_instance_count = mini(n + 1, HITS_CAP)

## Breakables calls this after every step (a client's copy too): hits cleared, the stage's wear and the ruin's scorch
func staged(prop: RefCounted) -> void:
	var index := int(prop.get(&"index"))
	_count[index] = 0
	var hits := _mm(prop, "BreakMarks", false)
	if hits:
		hits.multimesh.visible_instance_count = 0
	var stage: Dictionary = _owner.call(&"stage_of", prop)
	var wear := int(stage.get("wear", 0))
	var worn := _mm(prop, "BreakWear", wear > 0, maxi(wear, 1), WEAR_COLOURS)
	if worn:
		worn.multimesh.visible_instance_count = _wear(prop, worn, wear)
	if int(prop.get(&"state")) >= int(prop.get(&"last")) and int(prop.get(&"cause")) == 1:
		_scorch(prop)

## `count` marks over the prop's sides and top, the same for every client
func _wear(prop: RefCounted, mm: MultiMeshInstance3D, count: int) -> int:
	var box: AABB = prop.get(&"box")
	var body: Node3D = prop.get(&"body")
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([int(prop.get(&"index")), "wear"])
	count = mini(count, mm.multimesh.instance_count)
	for i in count:
		var side := i % 5
		var normal: Vector3 = [Vector3.RIGHT, Vector3.LEFT, Vector3.BACK, Vector3.FORWARD, Vector3.UP][side]
		var p := box.get_center() + normal * box.size * 0.5
		var u := rng.randf_range(-0.4, 0.4)
		var v := rng.randf_range(-0.4, 0.4)
		if side < 2:
			p += Vector3(0.0, v * box.size.y, u * box.size.z)
		elif side < 4:
			p += Vector3(u * box.size.x, v * box.size.y, 0.0)
		else:
			p += Vector3(u * box.size.x, 0.0, v * box.size.z)
		var world := body.global_transform * p
		var world_normal := (body.global_basis * normal).normalized()
		mm.multimesh.set_instance_transform(i, mm.global_transform.affine_inverse() * _facing(world + world_normal * 0.015, world_normal, rng.randf_range(0.0, TAU), rng.randf_range(0.2, 0.34)))
	return count

## The burnt patch under a blasted ruin and the debris thrown away from the blast
func _scorch(prop: RefCounted) -> void:
	var body: Node3D = prop.get(&"body")
	if body.get_node_or_null(^"BreakScorch"):
		return
	var box: AABB = prop.get(&"box")
	var stuff := String((prop.get(&"kind") as Dictionary).get("stuff", "wood"))
	var foot := body.global_transform * Vector3(box.get_center().x, box.position.y, box.get_center().z)
	if _disc == null:
		_disc = CylinderMesh.new()
		_disc.top_radius = 1.0
		_disc.bottom_radius = 1.0
		_disc.height = 0.02
		_disc.radial_segments = 14
		_disc.rings = 1
	# soot in blots round the foot (one MultiMesh, one draw): a ragged patch, not one disc
	var patch := MultiMeshInstance3D.new()
	patch.name = "BreakScorch"
	patch.material_override = ToonKit.flat(SCORCH)
	patch.multimesh = MultiMesh.new()
	patch.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	patch.multimesh.mesh = _disc
	patch.multimesh.instance_count = SCORCH_BLOTS
	body.add_child(patch)
	patch.global_transform = Transform3D(Basis.IDENTITY, foot + Vector3(0.0, 0.015, 0.0))
	var radius := 0.5 * maxf(box.size.x, box.size.z) + 0.3
	var soot := RandomNumberGenerator.new()
	soot.seed = hash([int(prop.get(&"index")), "soot"])
	var turn := body.global_basis.get_euler().y
	for i in SCORCH_BLOTS:
		var r := soot.randf_range(0.3, 0.55) * radius if i > 0 else 0.6 * radius
		var off := Vector3(box.size.x * soot.randf_range(-0.5, 0.5), 0.0, box.size.z * soot.randf_range(-0.5, 0.5)).rotated(Vector3.UP, turn) if i > 0 else Vector3.ZERO
		patch.multimesh.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3(r, 1.0 + i * 0.1, r * soot.randf_range(0.6, 1.0))).rotated(Vector3.UP, soot.randf_range(0.0, TAU)), off))
	var away: Vector3 = foot - (prop.get(&"at") as Vector3)
	away.y = 0.0
	away = away.normalized() if away.length() > 0.05 else Vector3.FORWARD
	if _cube == null:
		_cube = BoxMesh.new()
	var fan := MultiMeshInstance3D.new()
	fan.name = "BreakFan"
	fan.material_override = ToonKit.flat(FAN_COLOURS.get(stuff, FAN_COLOURS["wood"]))
	fan.multimesh = MultiMesh.new()
	fan.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	fan.multimesh.mesh = _cube
	fan.multimesh.instance_count = FAN_PIECES
	body.add_child(fan)
	fan.global_transform = Transform3D(Basis.IDENTITY, foot)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([int(prop.get(&"index")), "fan"])
	for i in FAN_PIECES:
		var dir := away.rotated(Vector3.UP, rng.randf_range(-0.7, 0.7))
		var at := dir * (radius * rng.randf_range(0.7, 1.5))
		var size := Vector3(rng.randf_range(0.14, 0.3), rng.randf_range(0.05, 0.1), rng.randf_range(0.12, 0.24))
		fan.multimesh.set_instance_transform(i, Transform3D(Basis(Vector3.UP, rng.randf_range(0.0, TAU)).scaled(size), at + Vector3(0.0, size.y * 0.5, 0.0)))

## A flat mark at `at` facing `normal`
static func _facing(at: Vector3, normal: Vector3, roll: float, size: float) -> Transform3D:
	var up := Vector3.UP if absf(normal.y) < 0.9 else Vector3.FORWARD
	var basis := Basis.looking_at(-normal, up).rotated(normal, roll).scaled(Vector3(size, size, 1.0))
	return Transform3D(basis, at)

## The prop's MultiMesh of marks called `node_name` (made when `make`), `cap` slots, coloured by the prop's stuff
func _mm(prop: RefCounted, node_name: String, make: bool, cap: int = HITS_CAP, colours: Dictionary = COLOURS) -> MultiMeshInstance3D:
	var body: Node3D = prop.get(&"body")
	var mm := body.get_node_or_null(NodePath(node_name)) as MultiMeshInstance3D
	if mm or not make:
		return mm
	if _quad == null:
		_quad = QuadMesh.new()
	var stuff := String((prop.get(&"kind") as Dictionary).get("stuff", "wood"))
	mm = MultiMeshInstance3D.new()
	mm.name = node_name
	mm.material_override = ToonKit.flat(colours.get(stuff, colours["wood"]))
	mm.multimesh = MultiMesh.new()
	mm.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	mm.multimesh.mesh = _quad
	mm.multimesh.instance_count = cap
	mm.multimesh.visible_instance_count = 0
	body.add_child(mm)
	mm.global_transform = Transform3D.IDENTITY
	return mm
