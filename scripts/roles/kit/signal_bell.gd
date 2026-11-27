class_name SignalBell
extends Node3D
# Feature kits, the Lookout's gadget (E): a bell set on the ground. For KitAbilities.BELL_SECONDS a foe within
# BELL_RADIUS rings it: every foe that near is spotted for the Lookout's team (SpotBoard, the Lookout's spot time).
# One bell a Lookout (a new one takes the old one's place). A net client's copy only shows it.

const GROUP := &"kit_signal_bells"
## A ring holds this long before the bell can ring again (its spot is renewed then)
const RING_GAP: float = 2.0
const COLOR := Color("c9973a") # kit.PALETTE brass

var team: int = 0
var by: BaseCharacter = null
var shown_only: bool = false
var age: float = 0.0
var rings: int = 0
var _gap: float = 0.0
var _cup: MeshInstance3D = null

static func place(unit: BaseCharacter, at: Vector3) -> SignalBell:
	var b := SignalBell.new()
	b.team = unit.team
	b.by = unit
	b.set_meta(&"placed_by", unit)
	b.name = "SignalBell"
	unit.get_parent().add_child(b)
	b.global_position = at
	return b

func _ready() -> void:
	add_to_group(GROUP)
	if not KitFx.draws():
		return # a headless engine (server, sims, tests) builds no look: KitFx.draws
	var post := MeshInstance3D.new()
	var pm := CylinderMesh.new()
	pm.top_radius = 0.04
	pm.bottom_radius = 0.05
	pm.height = 1.1
	post.mesh = pm
	post.position.y = 0.55
	post.material_override = ToonKit.flat(Color("7a4a2a")) # wood
	add_child(post)
	_cup = MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.07
	cm.bottom_radius = 0.2
	cm.height = 0.26
	_cup.mesh = cm
	_cup.position.y = 1.0
	_cup.material_override = ToonKit.flat(COLOR, 0.4)
	add_child(_cup)

func _physics_process(delta: float) -> void:
	age += delta
	_gap = maxf(0.0, _gap - delta)
	if _cup:
		_cup.rotation.z = sin(age * 30.0) * 0.5 * (_gap / RING_GAP) # swings while it rings (a look only)
	if age >= KitAbilities.BELL_SECONDS:
		queue_free()
		return
	if shown_only or _gap > 0.0:
		return
	var near := KitAbilities.foes_near(get_tree(), team, global_position, KitAbilities.BELL_RADIUS)
	if near.is_empty():
		return
	rings += 1
	_gap = RING_GAP
	var seconds := Spyglass.BASE_SPOT_SECONDS
	var role := Roles.of(by) if is_instance_valid(by) else null
	if role and role.spot_seconds > 0.0:
		seconds = role.spot_seconds
	var board := SpotBoard.of(get_tree())
	for foe in near:
		board.spot(foe, team, seconds, by if is_instance_valid(by) else null)
		KitFx.mark(foe, &"spot", seconds)
