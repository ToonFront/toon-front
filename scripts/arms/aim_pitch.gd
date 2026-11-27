class_name AimPitch
extends SkeletonModifier3D
# Feature aimpitch (2026-11-25: "add the aim pitch for every body too"): every body tilts its chest and its gun with
# its aim, so a player sees the barrel point where the crosshair is, and the others see where a player or a bot aims.
# After the clip (and CrouchPose), the three spine bones turn about the unit's right axis by their share of the drawn
# pitch: together the chest turns by all of it, the neck takes none, so the head looks along the chest. WeaponHold turns
# the gun with the chest by the same pitch (`hold.pitch`), as one rigid body, and its arm solve puts the palms on it.
#
# Where the aim comes from: the own body (the one Player) the line its round flies (shot_pitch); another unit with a
# camera pivot that pivot's pitch, else UnitState.META_PITCH: the snapshot's pitch on a net client, the pitch a bot's brain sets where it
# aims (BotArms.aim_pitch). It is drawn only: the rules never read a bone or the carried gun (ArmsKeg.muzzle_of,
# ShotLine.gun_point), and the lean server stops this node with the rest of the visual.
#
# CLAMP_DEG 45: the camera goes -70..+60 deg; past 45 a toon spine folds and the gun would hide the face. RATE_OWN 25/s
# follows a mouse within 2 frames' feel (90 % in 0.09 s); RATE 10/s smooths the snapshot's 1/80 rad steps at the net
# rate (90 % in 0.23 s). Off (eased to 0) while a roll, a mantle, a seat, a gesture or death draws the body.

const NODE_NAME := &"AimPitch"
const META := &"aim_pitch" ## UnitState.META_PITCH (no class ref: the visual loads this file; aim_pitch checks they match)
const CLAMP_DEG: float = 45.0
const RATE_OWN: float = 25.0
const RATE: float = 10.0
## The bones that turn and each one's share: the chest (Spine2) turns by the sum, 1
const SPINE := {"Spine": 0.3, "Spine1": 0.35, "Spine2": 0.35}
## The own body casts its pitch ray at most once a physics frame, and only when what it reads moved (the aim ray, the gun
## point, the weapon) or this many frames passed: a body that moves into the line of a still camera (a cart, sandbags:
## layer 1) shows within 0.1 s. The cast is 45-49 us of the own body's 63-66 us a frame (integrate w2, P5).
const OWN_REFRESH_FRAMES: int = 6

## The aim_pitch suite's match run turns every body's pitch off, to show the rules do not read it
static var off: bool = false
## The own pitch rays cast so far (the aim_pitch suite counts them on a still body)
static var own_casts: int = 0

## False while another clip draws the body: the pitch eases to 0
var on: bool = true
## The pitch drawn this frame, radians (+ up)
var drawn: float = 0.0
var hold: WeaponHold = null
var _unit: BaseCharacter = null
var _pivot: Node3D = null
var _bones: Array[int] = []
var _shares: Array[float] = []
var _own_key: Array = []
var _own_frame: int = -OWN_REFRESH_FRAMES
var _own_pitch: float = 0.0

func setup(unit: BaseCharacter, prefix: String, weapon_hold: WeaponHold) -> bool:
	var skeleton := get_skeleton()
	_unit = unit
	hold = weapon_hold
	_pivot = unit.get("camera_pivot") as Node3D
	for bone: String in SPINE:
		var id := skeleton.find_bone(prefix + bone) if skeleton else -1
		if id >= 0:
			_bones.append(id)
			_shares.append(SPINE[bone])
	return not _bones.is_empty()

## The aim the body follows now, radians (+ up), clamped
func target() -> float:
	if off or not on or _unit == null or _unit.health_component.is_dead:
		return 0.0
	var aim := _own_shot_pitch(_unit as Player) if _unit is Player else (_pivot.rotation.x if _pivot else float(_unit.get_meta(META, 0.0)))
	return clampf(aim, -deg_to_rad(CLAMP_DEG), deg_to_rad(CLAMP_DEG))

## The own body (2026-11-25, from feature ownview2's measure): the pitch of the line the round flies, not the camera's.
## A round leaves ShotLine.gun_point for what the crosshair's ray meets (R1); a keg's barrel points from
## ArmsKeg.muzzle_of at its planned burst point (where the round goes; its launch velocity lobs up while the camera looks
## down, and raised the sapper's down-camera zone from 1.0 to 4.7 % on the GPU tiles). Looking down at near ground that line is steeper than the camera, so the barrel points where the round
## goes and clears the lower view (a gun at the camera pitch left the sapper's down zone at 1.3-4.5 %, bar 2 %). The
## environment only: an enemy's thin hit box barely changes the pitch, and the ray starts by the own body's boxes.
static func shot_pitch(player: Player) -> float:
	return _pitch_along(player, _own_ray(player))

static func _own_ray(player: Player) -> Array[Vector3]:
	return player.camera_pivot.aim_ray(player.global_position + Vector3(0.0, player.aim_height, 0.0))

static func _pitch_along(player: Player, ray: Array[Vector3]) -> float:
	var w := player.current_weapon
	if w and w.stats and w.stats.lobbed:
		var to: Vector3 = ArmsKeg.plan(w, ray[1])[0] - ArmsKeg.muzzle_of(w)
		return atan2(to.y, Vector2(to.x, to.z).length())
	var reach := ray[0] + ray[1] * (w.stats.max_range if w and w.stats else 100.0)
	var hit := player.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(ray[0], reach, ShotLine.ENV_MASK))
	var line: Vector3 = (hit.position if not hit.is_empty() else reach) - ShotLine.gun_point(player)
	return atan2(line.y, Vector2(line.x, line.z).length())

## shot_pitch, cast again only when OWN_REFRESH_FRAMES say so
func _own_shot_pitch(player: Player) -> float:
	var frame := Engine.get_physics_frames()
	if frame == _own_frame:
		return _own_pitch
	var ray := _own_ray(player)
	var w := player.current_weapon
	var key := [ray[0], ray[1], ShotLine.gun_point(player), w.get_instance_id() if w else 0, w.stats.get_instance_id() if w and w.stats else 0]
	if key == _own_key and frame - _own_frame < OWN_REFRESH_FRAMES:
		return _own_pitch
	_own_key = key
	_own_frame = frame
	_own_pitch = _pitch_along(player, ray)
	own_casts += 1
	return _own_pitch

func _process(delta: float) -> void:
	var rate := RATE_OWN if _unit and _unit.is_player_controlled() else RATE
	var want := target()
	drawn = lerpf(drawn, want, 1.0 - exp(-rate * delta))
	if absf(drawn) < 0.0001 and want == 0.0:
		drawn = 0.0

func _process_modification() -> void:
	if hold:
		hold.pitch = drawn
	var skeleton := get_skeleton()
	# The own body turns its gun only (agent 3, ownview lines=1): its spine leaning back at a level or raised camera
	# put the sapper's back prop 8 px above the line on R0/L0 (run, strafe_r) and the cook's body at 14.7 % of the
	# screen in the pitch-up floor case (bar 14 %). The player sees their own back, where a bent spine shows only as
	# the prop moving into view; the others see the chest turn.
	if skeleton == null or _unit == null or drawn == 0.0 or _unit is Player:
		return
	var to_skeleton := skeleton.global_transform.basis.orthonormalized().inverse()
	var axis := (to_skeleton * _unit.global_transform.basis.x).normalized()
	for i in _bones.size():
		var bone := _bones[i]
		var parent := skeleton.get_bone_parent(bone)
		var parent_basis := skeleton.get_bone_global_pose(parent).basis.orthonormalized() if parent >= 0 else Basis.IDENTITY
		var now := skeleton.get_bone_global_pose(bone).basis.orthonormalized()
		var turn := Basis(axis, drawn * _shares[i])
		skeleton.set_bone_pose_rotation(bone, (parent_basis.inverse() * (turn * now)).orthonormalized().get_rotation_quaternion())
