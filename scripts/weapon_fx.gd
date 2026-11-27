class_name WeaponFX
extends Node3D
# What a weapon's shot looks and sounds like: the report, the muzzle flash and its light, the kick of the model
# in the hand, and (through CombatFX) the tracer and the impact. It only listens to its WeaponBase.
# Set `enabled` false and the weapon fires silently and invisibly (mass simulations).
#
# The reload is drawn here too, over the weapon's own reload time, by moving the model and the grip markers: the
# hold solves the hands onto the markers, so the arms follow without a clip.
#   t  0.00-0.15  the gun rolls onto its side, muzzle a little down (pivot: the right grip)
#      0.15-0.35  the left hand leaves the fore-end for the belt pouch
#      0.35-0.55  a fresh magazine in the left hand travels to the magazine well
#      0.55-0.75  it seats there
#      0.75-1.00  the left hand returns to the fore-end, the gun rolls level

const FLASH_SECONDS: float = 0.05
const FLASH_SIZE: float = 0.5
const LIGHT_ENERGY: float = 0.9
const KICK_RECOVER_PER_S: float = 0.6
const FLASH_COLOR := Color(1.0, 0.82, 0.4)
const OTHERS_VOLUME_DB: float = -5.0 # other units' guns sit under the player's own in the mix
const RELOAD_ROLL_DEG: float = 32.0
const RELOAD_DIP_DEG: float = 12.0
const POUCH := Vector3(-0.07, -0.38, 0.16) # belt pouch, from the right grip, in the weapon's space
const MAG_WELL := Vector3(0.0, -0.07, -0.06) # under the receiver, from the right grip
const MAG_SIZE := Vector3(0.045, 0.16, 0.075)

@export var enabled: bool = true

var _weapon: WeaponBase = null
var _wielder: BaseCharacter = null
var _model: Node3D = null
var _model_rest := Transform3D.IDENTITY
var _hold: Node3D = null # the grips ride the kick with the model, so the hands follow the recoil
var _hold_rest := Transform3D.IDENTITY
var _left: Node3D = null # the left grip marker: the reload moves it
var _left_rest := Transform3D.IDENTITY
var _left_frame := Transform3D.IDENTITY # weapon space -> the left marker's parent space, at rest
var _pivot := Vector3.ZERO # the right grip, in the weapon's space: the gun rolls about it
var _mag: MeshInstance3D = null
var _reload_t: float = -1.0 # 0..1 while the reload is drawn, -1: not reloading
var _flash: MeshInstance3D = null
var _light: OmniLight3D = null
var _flash_left: float = 0.0
var _kick: float = 0.0
var _rng := RandomNumberGenerator.new() # never the global generator: a seeded match must not shift

@onready var shoot_audio: AudioStreamPlayer3D = get_node_or_null("ShootAudio")
@onready var reload_audio: AudioStreamPlayer3D = get_node_or_null("ReloadAudio")

func _ready() -> void:
	_weapon = get_parent() as WeaponBase
	var above: Node = _weapon.get_parent()
	while above and not above is BaseCharacter:
		above = above.get_parent()
	_wielder = above as BaseCharacter
	_rng.seed = hash(_weapon.get_path())
	_build_flash()
	# this node is ready before its weapon is: the weapon's muzzle and grips are known only once it is ready too
	_weapon.ready.connect(_bind_model, CONNECT_ONE_SHOT)
	_weapon.model_swapped.connect(_bind_model)
	_weapon.shot_resolved.connect(_on_shot_resolved)
	_weapon.reload_started.connect(_on_reload_started)
	_weapon.reload_finished.connect(_end_reload)
	set_process(false)

# Takes hold of the weapon's model, grips and muzzle: at load, and again when a skin swaps the model
func _bind_model() -> void:
	_kick = 0.0
	_reload_t = -1.0
	_model = _weapon.get_node_or_null("Model")
	if _model:
		ToonKit.restyle(_model)
	# grips inside the model already move with it
	_hold = _weapon.hold if _weapon.hold and not (_model and _model.is_ancestor_of(_weapon.hold)) else null
	_left = _weapon.grip(&"LeftGrip")
	if _left:
		_build_mag()
	var at := _weapon.to_local(_weapon.muzzle_point.global_position) if _weapon.muzzle_point else Vector3.ZERO
	_flash.position = at + Vector3(0.0, 0.0, -0.08)
	_light.position = at + Vector3(0.0, 0.05, -0.2)

func _moving() -> bool:
	return _kick > 0.0 or _reload_t >= 0.0

# Reads where the model, the grips and the right hand rest. Only while nothing moves them: the visual may size or
# turn a skin's gun after it is bound, so the rest pose is read when a kick or a reload starts, not at load.
func _capture_rest() -> void:
	if _moving():
		return
	if _model:
		_model_rest = _model.transform
	if _hold:
		_hold_rest = _hold.transform
	var right := _weapon.grip(&"RightGrip")
	_pivot = _weapon.to_local(right.global_position) if right else Vector3.ZERO
	if _left:
		_left_rest = _left.transform
		_left_frame = (_weapon.global_transform.affine_inverse() * _left.get_parent().global_transform).affine_inverse()

func _build_mag() -> void:
	if _mag and is_instance_valid(_mag):
		_mag.queue_free()
	_mag = MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = MAG_SIZE
	box.material = ToonKit.flat(Color(0.32, 0.3, 0.33))
	_mag.mesh = box
	_mag.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mag.position = Vector3(0.0, -0.05, -0.03) # in the palm, below the fingers
	_mag.visible = false
	_left.add_child(_mag)

## The reload's pose at share `t` (0..1) of the reload time: how far the gun is rolled and dipped (`tilt`, 0..1,
## eased), which leg the left hand is on (`leg` 0: fore-end to pouch, 1: pouch to magazine well, 2: well back to
## the fore-end), how far along it (`s`, 0..1) and whether a magazine is in the hand (`mag`)
static func reload_pose(t: float) -> Dictionary:
	var pose := {"tilt": smoothstep(0.0, 0.15, t) * (1.0 - smoothstep(0.75, 1.0, t)), "leg": 0, "s": 0.0, "mag": t >= 0.3 and t < 0.7}
	if t >= 0.75:
		pose["leg"] = 2
		pose["s"] = smoothstep(0.75, 1.0, t)
	elif t >= 0.35:
		pose["leg"] = 1
		pose["s"] = smoothstep(0.35, 0.55, t)
	else:
		pose["s"] = smoothstep(0.15, 0.35, t)
	return pose

func _build_flash() -> void:
	_flash = MeshInstance3D.new()
	_flash.mesh = FxKit.quad()
	_flash.material_override = FxKit.own_glow(false, 4.0, true)
	_flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_flash.visible = false
	add_child(_flash)
	_light = OmniLight3D.new()
	_light.omni_range = 3.5
	_light.light_color = FLASH_COLOR
	_light.light_energy = 0.0
	_light.shadow_enabled = false
	_light.visible = false
	add_child(_light)

func _on_shot_resolved(from: Vector3, to: Vector3, normal: Vector3, surface: WeaponBase.Surface, is_blazing: bool) -> void:
	if not enabled:
		return
	var stats := _weapon.stats
	if shoot_audio and shoot_audio.stream:
		shoot_audio.pitch_scale = _rng.randf_range(0.95, 1.05)
		shoot_audio.volume_db = stats.shot_volume_db + (0.0 if _wielder and _wielder.is_player_controlled() else OTHERS_VOLUME_DB)
		shoot_audio.play()
	var colour := CombatFX.BLAZING_COLOR if is_blazing else FLASH_COLOR
	FxKit.tint(_flash, colour)
	_flash.scale = Vector3.ONE * FLASH_SIZE * _rng.randf_range(0.8, 1.25) * (1.5 if is_blazing else 1.0)
	_flash.visible = true
	_light.light_color = colour
	_light.light_energy = LIGHT_ENERGY
	_light.visible = true
	_flash_left = FLASH_SECONDS
	VfxSheets.on_shot(get_tree(), _flash.global_position, to, surface, stats) # feature charm: the VFX sheets (flash, powder smoke, splash)
	_capture_rest()
	_kick = stats.kick_back_m
	set_process(true)
	var pool := CombatFX.for_tree(get_tree())
	pool.tracer(from, to, stats.tracer_color, is_blazing)
	if surface != WeaponBase.Surface.NONE:
		pool.impact(to, normal, surface, is_blazing)
	if surface == WeaponBase.Surface.WORLD:
		BlockedShotFX.for_tree(get_tree()).on_shot(_wielder, from, to, normal) # cover took a round meant for an enemy

func _on_reload_started() -> void:
	if not enabled:
		return
	if reload_audio and reload_audio.stream:
		reload_audio.play()
	_capture_rest()
	_reload_t = 0.0
	set_process(true)

func _end_reload() -> void:
	if _reload_t >= 0.0:
		_reload_t = 1.0 # the last frame draws the rest pose

func _process(delta: float) -> void:
	if _flash_left > 0.0:
		_flash_left -= delta
		if _flash_left <= 0.0:
			_flash.visible = false
			_light.visible = false
	_kick = move_toward(_kick, 0.0, KICK_RECOVER_PER_S * delta)
	var back := Vector3(0.0, 0.0, _kick) # the weapon's forward is -Z: +Z is back into the hand
	var tilt := Transform3D.IDENTITY
	if _reload_t >= 0.0:
		if not _weapon.is_reloading and _reload_t < 1.0: # a switch or a respawn cut the reload short
			_reload_t = 1.0
		var pose := reload_pose(_reload_t)
		var turn := Basis(Vector3.BACK, deg_to_rad(RELOAD_ROLL_DEG) * pose["tilt"]) * Basis(Vector3.RIGHT, -deg_to_rad(RELOAD_DIP_DEG) * pose["tilt"])
		tilt = Transform3D(Basis.IDENTITY, _pivot) * Transform3D(turn, Vector3.ZERO) * Transform3D(Basis.IDENTITY, -_pivot)
		if _left:
			_left.transform = _left_place(pose["leg"], pose["s"], turn)
			_mag.visible = pose["mag"]
		if _reload_t >= 1.0:
			_reload_t = -1.0
			if _left:
				_left.transform = _left_rest
				_mag.visible = false
		else:
			_reload_t = minf(1.0, _reload_t + delta / maxf(_weapon.stats.reload_time, 0.1))
	var kicked := Transform3D(Basis.IDENTITY, back)
	if _flash_left > 0.0 and _kick <= 0.0 and _reload_t < 0.0:
		return # only the flash is left: the model is at rest and stays as the visual set it
	if _model:
		_model.transform = kicked * tilt * _model_rest
	if _hold:
		_hold.transform = kicked * tilt * _hold_rest
	if _flash_left <= 0.0 and _kick <= 0.0 and _reload_t < 0.0:
		set_process(false)

# Where the left grip marker is on leg `leg` at share `s`, in its parent's space (the Hold, or a skin gun's model).
# The pouch and the well are given from the right grip in the weapon's space. The parent turns with the gun
# (`turn` about the right grip): the well turns with it, the pouch is on the belt and does not.
func _left_place(leg: int, s: float, turn: Basis) -> Transform3D:
	var well := Transform3D(_left_rest.basis, _left_frame * (_pivot + MAG_WELL))
	var pouch_at := _pivot + turn.inverse() * POUCH
	var pouch := Transform3D(_left_rest.basis.rotated(Vector3.RIGHT, deg_to_rad(40.0)), _left_frame * pouch_at)
	match leg:
		0:
			return _left_rest.interpolate_with(pouch, s)
		1:
			return pouch.interpolate_with(well, s)
	return well.interpolate_with(_left_rest, s)
