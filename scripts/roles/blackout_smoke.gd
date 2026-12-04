class_name BlackoutSmoke
extends Node3D
# Lane deadeye: what the Blackout looks like (Flare is the rule; it adds one of these where something draws).
#   the throw      a canister flies from the hand to the landing point (Flare.FLIGHT), then leaks a wisp
#   the smoke      PUFFS flat-shaded puffs in ONE MultiMesh (one draw call), FLARE_RADIUS wide: they stand up when the
#                  wind-up ends and thin out over the last FADE_OUT seconds
#   who sees what  the Corsair's team sees a thin smoke (MATE_ALPHA: it fights in there); a foe sees a thick one
#                  (FOE_ALPHA) and the Corsair's mates inside fade for him beyond Flare.HIDE_BEYOND_M (BODY_FADE)
# One hiss when the smoke stands (an object sound, tools/make_deadeye_sounds.py). No rule lives here.

const PUFFS: int = 44
const MATE_ALPHA: float = 0.2
const FOE_ALPHA: float = 0.62
const BODY_FADE: float = 0.92
const RISE: float = 0.7
const FADE_OUT: float = 0.9
const COLOURS: Array[Color] = [Color("5a6670"), Color("8a9099"), Color("3b3f47")] # kit.PALETTE slate, steel, iron
const HISS := "res://assets/audio/kits/blackout_hiss.ogg"

var _flare: Flare = null
var _can: MeshInstance3D = null
var _wisp: Node3D = null
var _puffs: MultiMeshInstance3D = null
var _mat: StandardMaterial3D = null
var _faded: Dictionary = {} # unit -> Array of GeometryInstance3D

func _ready() -> void:
	_flare = get_parent() as Flare
	_can = MeshInstance3D.new()
	var c := CylinderMesh.new()
	c.top_radius = 0.07
	c.bottom_radius = 0.07
	c.height = 0.24
	_can.mesh = c
	_can.material_override = ToonKit.flat(COLOURS[2])
	add_child(_can)
	_wisp = FxKit.emitter({"amount": 26, "lifetime": 1.1, "one_shot": false, "color": COLOURS[1], "direction": Vector3.UP, "spread": 35.0,
		"speed": Vector2(0.8, 2.2), "gravity": Vector3(0.0, 0.6, 0.0), "size": Vector2(0.3, 0.7)})
	_wisp.visible = false
	add_child(_wisp)
	_puffs = MultiMeshInstance3D.new()
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	var ball := SphereMesh.new()
	ball.radius = 1.0
	ball.height = 2.0
	ball.radial_segments = 12
	ball.rings = 6
	mm.mesh = ball
	mm.instance_count = PUFFS
	var radius := KitAbilities.FLARE_RADIUS
	for i in PUFFS: # a sunflower: the same puffs on every machine, no RNG
		var share := sqrt((float(i) + 0.5) / float(PUFFS))
		var turn := float(i) * 2.399963
		var size := 2.6 + 1.5 * absf(sin(float(i) * 1.7))
		var at := Vector3(cos(turn), 0.0, sin(turn)) * (radius - size * 0.6) * share + Vector3(0.0, 0.9 + 1.4 * absf(cos(float(i) * 2.3)), 0.0)
		mm.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3(size, size * 0.8, size)), at))
		mm.set_instance_color(i, COLOURS[i % COLOURS.size()])
	_puffs.multimesh = mm
	_mat = StandardMaterial3D.new()
	_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat.vertex_color_use_as_albedo = true
	_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mat.albedo_color = Color(1.0, 1.0, 1.0, 0.0)
	_puffs.material_override = _mat
	_puffs.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_puffs.visible = false
	add_child(_puffs)

## How thick the smoke draws `into` seconds after it stood up (`left`: seconds to its end), for a mate or a foe
static func alpha_for(foe: bool, into: float, left: float) -> float:
	return (FOE_ALPHA if foe else MATE_ALPHA) * clampf(into / RISE, 0.0, 1.0) * clampf(left / FADE_OUT, 0.0, 1.0)

func _process(_delta: float) -> void:
	if _flare == null:
		return
	var age := _flare.age
	if age < Flare.FLIGHT:
		var t := age / Flare.FLIGHT
		_can.global_position = _flare.start.lerp(_flare.land, t) + Vector3(0.0, 5.0 * t * (1.0 - t), 0.0)
		return
	_can.position = Vector3(0.0, 0.12, 0.0)
	_wisp.visible = true
	if not _flare.lit:
		return
	var camera := get_viewport().get_camera_3d()
	var viewer := RifleGlint.viewer_of(camera) if camera else null
	var foe: bool = viewer != null and viewer.get(&"team") != _flare.team
	var into := age - KitAbilities.FLARE_WINDUP
	if not _puffs.visible:
		_puffs.visible = true
		_hiss()
	_puffs.scale = Vector3.ONE * lerpf(0.35, 1.0, clampf(into / RISE, 0.0, 1.0))
	_puffs.rotation.y = into * 0.05
	_mat.albedo_color.a = alpha_for(foe, into, KitAbilities.FLARE_SECONDS - into)
	_fade_bodies(camera if foe else null)

## A foe's camera: the Corsair's mates inside the smoke fade beyond HIDE_BEYOND_M. Null: every body is whole again.
func _fade_bodies(camera: Camera3D) -> void:
	var want: Dictionary = {}
	if camera:
		for node in get_tree().get_nodes_in_group("characters"):
			var u := node as Node3D
			if u and u.get(&"team") == _flare.team and _flare.inside(u.global_position) and not SlipAway.cloaked(u) \
					and camera.global_position.distance_to(u.global_position) > Flare.HIDE_BEYOND_M:
				want[u] = true
	for u in _faded.keys():
		if not want.has(u):
			for g in _faded[u]:
				if is_instance_valid(g):
					(g as GeometryInstance3D).transparency = 0.0
			_faded.erase(u)
	for u in want:
		if not _faded.has(u):
			var parts: Array = []
			for g in (u as Node).find_children("*", "GeometryInstance3D", true, false):
				if not (g is GPUParticles3D):
					(g as GeometryInstance3D).transparency = BODY_FADE
					parts.append(g)
			_faded[u] = parts

func _hiss() -> void:
	if not ResourceLoader.exists(HISS):
		return
	var player := AudioStreamPlayer3D.new()
	player.stream = load(HISS)
	player.bus = &"SFX" if AudioServer.get_bus_index(&"SFX") >= 0 else &"Master"
	player.unit_size = 14.0
	add_child(player)
	player.play()

func _exit_tree() -> void:
	_fade_bodies(null)
