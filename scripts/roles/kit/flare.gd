class_name Flare
extends Node3D
# Feature kits, the Lookout's big moment (Q): a flare fired along the crosshair. It flies FLIGHT seconds to where the
# crosshair meets the world (KitAbilities.FLARE_RANGE at most), then lights: every foe within FLARE_RADIUS of it is
# spotted for the team for FLARE_SPOT_SECONDS. The light hangs on a little (a look only). A net client's copy shows it.

const GROUP := &"kit_flares"
const FLIGHT: float = 0.8
const HANG: float = 3.0
const COLOR := Color("ffd98a") # kit.PALETTE glass_warm (a glow colour)

var team: int = 0
var by: BaseCharacter = null
var shown_only: bool = false
var age: float = 0.0
var start: Vector3 = Vector3.ZERO
var land: Vector3 = Vector3.ZERO
var lit: bool = false
## Foes spotted when it lit (the tests read it)
var spotted: int = 0
var _ball: MeshInstance3D = null
var _light: OmniLight3D = null

static func fire(unit: BaseCharacter, at: Vector3) -> Flare:
	var f := Flare.new()
	f.team = unit.team
	f.by = unit
	f.start = unit.global_position + Vector3(0.0, 1.6, 0.0)
	f.land = at + Vector3(0.0, 1.0, 0.0)
	f.name = "Flare"
	unit.get_parent().add_child(f)
	f.global_position = f.start
	return f

func _ready() -> void:
	add_to_group(GROUP)
	if not KitFx.draws():
		return # a headless engine (server, sims, tests) builds no look: KitFx.draws
	_ball = MeshInstance3D.new()
	var s := SphereMesh.new()
	s.radius = 0.25
	s.height = 0.5
	_ball.mesh = s
	var m := StandardMaterial3D.new()
	m.albedo_color = COLOR
	m.emission_enabled = true
	m.emission = COLOR
	m.emission_energy_multiplier = 4.0
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ball.material_override = m
	add_child(_ball)
	if LampLook.flare_light_free(get_tree()): # lane lamps: one flare light at a time, toon discs
		_light = OmniLight3D.new()
		_light.light_color = COLOR
		_light.omni_attenuation = 0.0
		_light.omni_range = LampLook.FLARE_RANGE
		_light.shadow_enabled = false
		_light.light_energy = 0.0
		_light.add_to_group(LampLook.FLARE_GROUP)
		add_child(_light)

func _physics_process(delta: float) -> void:
	age += delta
	if age < FLIGHT:
		var t := age / FLIGHT
		global_position = start.lerp(land, t) + Vector3(0.0, 6.0 * t * (1.0 - t), 0.0)
		return
	global_position = land + Vector3(0.0, 2.0 * minf(1.0, (age - FLIGHT) / HANG), 0.0)
	if _light:
		_light.light_energy = LampLook.FLARE_ENERGY * (1.0 - (age - FLIGHT) / HANG)
	if not lit:
		lit = true
		if not shown_only:
			var board := SpotBoard.of(get_tree())
			for foe in KitAbilities.foes_near(get_tree(), team, land, KitAbilities.FLARE_RADIUS):
				board.spot(foe, team, KitAbilities.FLARE_SPOT_SECONDS, by if is_instance_valid(by) else null)
				KitFx.mark(foe, &"spot", KitAbilities.FLARE_SPOT_SECONDS)
				spotted += 1
	if age >= FLIGHT + HANG:
		queue_free()
