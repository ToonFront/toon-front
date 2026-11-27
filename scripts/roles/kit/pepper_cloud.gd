class_name PepperCloud
extends Node3D
# Feature kits, the Cook's big moment (Q): a pepper pot thrown along the crosshair bursts into a cloud where it lands.
# For KitAbilities.PEPPER_SECONDS every foe inside the cloud's radius moves slower and sprays wider (RoleState
# pepper_left; KitAbilities.step turns it into the unit's kit scales). No damage. A net client's copy only shows it.

const GROUP := &"kit_pepper_clouds"
## The pot's flight from the hand to the landing point
const FLIGHT: float = 0.5
const COLOR := Color("c2603c") # kit.PALETTE tile_a

var team: int = 0
var by: BaseCharacter = null
var shown_only: bool = false
var age: float = 0.0
var start: Vector3 = Vector3.ZERO
var land: Vector3 = Vector3.ZERO
## Foe-frames spent inside (the tests read it)
var touched: Dictionary = {}
var _pot: MeshInstance3D = null
var _puff: MeshInstance3D = null

static func throw(unit: BaseCharacter, at: Vector3) -> PepperCloud:
	var c := PepperCloud.new()
	c.team = unit.team
	c.by = unit
	c.start = unit.global_position + Vector3(0.0, 1.5, 0.0)
	c.land = at
	c.name = "PepperCloud"
	unit.get_parent().add_child(c)
	c.global_position = at
	return c

func _ready() -> void:
	add_to_group(GROUP)
	if not KitFx.draws():
		return # a headless engine (server, sims, tests) builds no look: KitFx.draws
	_pot = MeshInstance3D.new()
	var s := SphereMesh.new()
	s.radius = 0.18
	s.height = 0.36
	_pot.mesh = s
	_pot.material_override = ToonKit.flat(COLOR)
	add_child(_pot)
	_puff = MeshInstance3D.new()
	var p := SphereMesh.new()
	p.radius = KitAbilities.PEPPER_RADIUS
	p.height = KitAbilities.PEPPER_RADIUS * 1.0
	_puff.mesh = p
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(COLOR, 0.32)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	_puff.material_override = m
	_puff.visible = false
	add_child(_puff)

func bursting() -> bool:
	return age >= FLIGHT

func _physics_process(delta: float) -> void:
	age += delta
	if not bursting():
		var t := age / FLIGHT
		if _pot:
			_pot.global_position = start.lerp(land, t) + Vector3(0.0, 2.5 * t * (1.0 - t) * 4.0 * 0.5, 0.0)
		return
	if _pot:
		_pot.visible = false
		_puff.visible = true
		_puff.scale = Vector3.ONE * clampf((age - FLIGHT) / 0.4, 0.2, 1.0)
	if age >= FLIGHT + KitAbilities.PEPPER_SECONDS:
		queue_free()
		return
	if shown_only:
		return
	for foe in KitAbilities.foes_near(get_tree(), team, global_position, KitAbilities.PEPPER_RADIUS):
		var s := Roles.state(foe)
		if s:
			s.pepper_left = maxf(s.pepper_left, 0.25)
			KitFx.mark(foe, &"pepper", 0.3)
			touched[foe] = int(touched.get(foe, 0)) + 1
