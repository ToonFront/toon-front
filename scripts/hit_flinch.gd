class_name HitFlinch
extends Node
# A hit makes the body flinch: the spine bends away from the shot for a moment, as far as the damage says, and is
# back at rest within DURATION. On a skinned model the bend is a skeleton modifier that stands BEFORE WeaponHold in
# the skeleton's list, so the gun rides the bent chest and both hands are solved onto it in the same frame: the
# two-handed hold never opens. A model without a skeleton (the fallback robot) tips as one piece about its feet.
# The local player's view gets a small kick as well: a roll of the camera arm and a short narrowing of the view.
# Neither turns the crosshair ray, and hit boxes, aim and bullets belong to the unit, not its bones: a flinch never
# moves what a shot is judged by. A hit without a point (a burn tick) does not flinch.

const DURATION: float = 0.15 # seconds from the hit back to rest
const ATTACK_SHARE: float = 0.2 # share of DURATION spent bending away; the rest is the way back
const MIN_DEG: float = 5.0 # the bend for the smallest hit
const MAX_DEG: float = 18.0 # the bend at FULL_DAMAGE and above
## A model without a skeleton tips as one piece about its feet: by this share of the bend
const WHOLE_BODY_SHARE: float = 0.6
const FULL_DAMAGE: float = 30.0
const TWIST_SHARE: float = 0.35 # a hit from the side also turns the shoulders, by this share of the bend
## The bones that bend, and each one's share of the bend: the three spine bones add up to 1 (the chest's bend), and
## the neck snaps a little further on top, so the head reads the hit from across a fight
const SPINE := {"Spine": 0.3, "Spine1": 0.35, "Spine2": 0.35, "Neck": 0.4}
const CHEST := "Spine2"
## The local player's view kick at full strength: a roll of the camera arm and a narrowing of the field of view
const KICK_ROLL_DEG: float = 2.2
const KICK_FOV_DEG: float = 1.2

## The bend the chest showed after the last skeleton pass, in degrees, measured on the bone (0 at rest)
var measured_deg: float = 0.0
## The roll the camera arm has this frame, in degrees (the local player only)
var kick_roll_deg: float = 0.0

var _unit: BaseCharacter = null
var _visual: CharacterVisual = null
var _t: float = DURATION # time since the latest hit
var _amp: float = 0.0 # radians at the envelope's peak
var _push := Vector3.FORWARD # the way the shot travelled, horizontal, world space
var _twist: float = 0.0 # -1..1: how much the hit came from the side, and from which side
var _bones: Array[int] = []
var _shares: Array[float] = []
var _chest: int = -1
var _arm: Node3D = null # the player's camera arm
var _camera: Camera3D = null
var _model_rest := Basis.IDENTITY # the fallback model's own basis under the visual

## Gives a unit its flinch. The visual must have built its weapon hold already (CharacterVisual.attach does that).
static func attach(visual: CharacterVisual, unit: BaseCharacter) -> HitFlinch:
	var flinch := HitFlinch.new()
	flinch.name = "HitFlinch"
	flinch._unit = unit
	flinch._visual = visual
	# after the camera rig in a frame: the view kick sits on top of what the rig has just set
	flinch.process_priority = 1
	visual.add_child(flinch)
	flinch._setup()
	unit.health_component.damage_taken.connect(flinch._on_damage_taken)
	unit.health_component.died.connect(func(_killer: Node) -> void: flinch.settle())
	unit.respawned.connect(flinch.settle)
	return flinch

## How far a hit of `damage` bends the body at the peak, in degrees
static func amplitude_deg(damage: float) -> float:
	return lerpf(MIN_DEG, MAX_DEG, clampf(damage / FULL_DAMAGE, 0.0, 1.0))

## The share of the peak bend `t` seconds after a hit: up fast, back down, 0 from DURATION on
static func envelope(t: float) -> float:
	var x := t / DURATION
	if x <= 0.0 or x >= 1.0:
		return 0.0
	if x < ATTACK_SHARE:
		return smoothstep(0.0, ATTACK_SHARE, x)
	var back := (x - ATTACK_SHARE) / (1.0 - ATTACK_SHARE)
	return (1.0 - back) * (1.0 - back)

func _setup() -> void:
	_model_rest = _visual.model.transform.basis
	var skeletons := _visual.model.find_children("*", "Skeleton3D", true, false)
	var skeleton := skeletons[0] as Skeleton3D if not skeletons.is_empty() else null
	var prefix := _visual.skin.bone_prefix
	if skeleton and prefix != "":
		for bone: String in SPINE:
			var id := skeleton.find_bone(prefix + bone)
			if id >= 0:
				_bones.append(id)
				_shares.append(SPINE[bone])
		_chest = skeleton.find_bone(prefix + CHEST)
	if not _bones.is_empty():
		var bend := Bend.new()
		bend.name = "HitFlinchBend"
		bend.flinch = self
		skeleton.add_child(bend)
		var hold := skeleton.get_node_or_null("WeaponHold")
		skeleton.move_child(bend, hold.get_index() if hold else 0)
	if _unit.is_player_controlled():
		_arm = _unit.get_node_or_null("CameraPivot/SpringArm3D") as Node3D
		_camera = _unit.get_node_or_null("CameraPivot/SpringArm3D/Camera3D") as Camera3D

## True while a flinch is under way
func active() -> bool:
	return _t < DURATION and _amp > 0.0

## The bend this frame, in radians
func bend_rad() -> float:
	return _amp * envelope(_t)

## Ends any flinch at once (death, respawn)
func settle() -> void:
	_t = DURATION
	measured_deg = 0.0
	_apply_view(0.0)
	if _bones.is_empty() and _visual.model:
		_visual.model.transform.basis = _model_rest

func _on_damage_taken(amount: float, _is_headshot: bool, attacker: Node) -> void:
	var at := _unit.health_component.last_hit_position
	if not at.is_finite() or _unit.health_component.is_dead:
		return
	var from := at
	var source := attacker as Node3D
	if source and is_instance_valid(source) and source != _unit:
		from = source.global_position
	var travel := _unit.global_position - from
	travel.y = 0.0
	if travel.length_squared() < 0.0001:
		travel = _unit.global_transform.basis.z # straight from the front
	_push = travel.normalized()
	# + when the shot comes from the unit's right (it travels toward its left)
	_twist = clampf(-_push.dot(_unit.global_transform.basis.x), -1.0, 1.0)
	# a new hit during a flinch starts from where the body is, never snaps it back first
	_amp = maxf(deg_to_rad(amplitude_deg(amount)), bend_rad())
	_t = 0.0

func _process(delta: float) -> void:
	if _t >= DURATION:
		return
	_t = minf(DURATION, _t + delta)
	var strength := envelope(_t) * _amp / deg_to_rad(MAX_DEG)
	_apply_view(strength)
	if _bones.is_empty() and _visual.model:
		# the fallback model tips as one piece about its feet (its parent is turned to face the game's -Z)
		var axis := Vector3.UP.cross(_push).normalized()
		var local_axis := (_visual.global_transform.basis.inverse() * axis).normalized()
		_visual.model.transform.basis = (Basis(local_axis, bend_rad() * WHOLE_BODY_SHARE) if local_axis.is_finite() else Basis.IDENTITY) * _model_rest
		measured_deg = rad_to_deg(bend_rad() * WHOLE_BODY_SHARE)

# The local player's view: the camera arm rolls (the crosshair ray, which runs along the arm, does not turn) and the
# view narrows a little. The rig sets the field of view every frame before this runs (process_priority).
func _apply_view(strength: float) -> void:
	if _arm == null:
		return
	strength *= AccessSettings.motion_scale() # reduced motion: no roll, no narrowing; "less shake" scales both
	kick_roll_deg = KICK_ROLL_DEG * strength * (1.0 if _twist >= 0.0 else -1.0) * maxf(0.4, absf(_twist))
	_arm.rotation.z = deg_to_rad(kick_roll_deg)
	if _camera and strength > 0.0:
		_camera.fov -= KICK_FOV_DEG * strength

# Bends the spine bones in skeleton space, each by its share, about the axis that tips the chest along the shot
func _bend(skeleton: Skeleton3D) -> void:
	var angle := bend_rad()
	if angle <= 0.0 or _unit.health_component.is_dead:
		measured_deg = 0.0
		return
	var to_skeleton := skeleton.global_transform.basis.orthonormalized().inverse()
	var tip_axis := (to_skeleton * Vector3.UP.cross(_push)).normalized()
	var up_axis := (to_skeleton * Vector3.UP).normalized()
	var chest_before := skeleton.get_bone_global_pose(_chest).basis.orthonormalized() if _chest >= 0 else Basis.IDENTITY
	for i in _bones.size():
		var bone := _bones[i]
		var share := _shares[i]
		var turn := Basis(up_axis, angle * share * TWIST_SHARE * _twist) * Basis(tip_axis, angle * share)
		var parent := skeleton.get_bone_parent(bone)
		var parent_basis := skeleton.get_bone_global_pose(parent).basis.orthonormalized() if parent >= 0 else Basis.IDENTITY
		var now := skeleton.get_bone_global_pose(bone).basis.orthonormalized()
		skeleton.set_bone_pose_rotation(bone, (parent_basis.inverse() * (turn * now)).orthonormalized().get_rotation_quaternion())
	if _chest >= 0:
		var chest_after := skeleton.get_bone_global_pose(_chest).basis.orthonormalized()
		measured_deg = rad_to_deg((chest_before.y.normalized()).angle_to(chest_after.y.normalized()))

## The skeleton modifier: it runs in the skeleton's pass, before WeaponHold, and asks the flinch for the bend
class Bend extends SkeletonModifier3D:
	var flinch: HitFlinch = null

	func _process_modification() -> void:
		var skeleton := get_skeleton()
		if skeleton and flinch and is_instance_valid(flinch):
			flinch._bend(skeleton)
