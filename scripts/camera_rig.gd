class_name CameraRig
extends Node3D
# The player's third-person camera: pitch, the over-the-shoulder spring arm, the aim-down-sights blend,
# recoil and the trauma shake. Player tells it what happened (aim held, shot fired, damage taken);
# everything about how the view answers is decided here.

# Pitch clamping: -70 to +60 degrees (PRD Session 1)
const PITCH_MIN: float = -1.2217
const PITCH_MAX: float = 1.0472

# The arm sits over the right shoulder (PRD Section 3.1); aiming pulls it in and closer
const SHOULDER: Vector3 = Vector3(0.65, 0.25, 0.0) # own view (feature ownview): raised 0.25 m; 0.65 out keeps the SOLID body >= 5 % of the screen height from the crosshair at the hip (0.60: smuggler 4.67 %), origin 0.923 m with the shake out of the shot
const ADS_SHOULDER: Vector3 = Vector3(0.42, 0.25, 0.0)
const ARM_LENGTH: float = 3.0
const ADS_ARM_LENGTH: float = 2.1
const ADS_BLEND_SECONDS: float = 0.16
## Own view (feature ownview): crouched, the arm's root moves by this in the rig's own frame. Feature moves drops the pivot
## 0.5 m for a 0.8 m chest drop (scripts/moves/crouch.gd); this keeps the crosshair ray's start near the chest (R2).
## Crouch sweeps (.runs/crouch_sweep.log, .runs/crouch_o.log): the drop -0.15 alone left the honest origin at 1.06 m
## with full shake (over 1.05); 0.20 m toward the centre brings it to 0.975 m (0.10: 1.015, 0.30: 0.93 but zone 1.9 %),
## crouch zone 1.2 % with the dither, solid ring clear. OwnView dithers the rest.
## z: the arm grows by this while crouched (pull-back). Crouch sweeps 2026-11-25 (.runs/cr1[1-7]_*.log): a rise costs
## origin (dy 0: 1.057 m), a pull-back costs none (0.923); solid crouch zone 17.5 % -> 9.9 (1.0 m) / 7.9 (1.5 m), the
## solid ring stays < 4 % for every framing, so OwnView's crouch lens finishes it (OwnView.CROUCH_LENS_OUT).
const CROUCH_SHOULDER: Vector3 = Vector3(-0.2, -0.15, 1.5)
const CROUCH_BLEND_SECONDS: float = 0.35 # the crouch framing (offset, pull-back, lens) eases in and out over this (main, 23:47 2026-11-24: 0.2 s read as a jump)
const SHOULDER_CLEARANCE: float = 0.3 # keeps the arm's root out of a wall the player is hugging
const SHOULDER_SLIDE_SPEED: float = 5.0
## R3 (GAME_DESIGN 7.2): the arm may sit over either shoulder. One key swaps it (MoveInput.SHOULDER_SWAP), and it
## swaps by itself when a wall stands this close on its side and the other side is open. Client only: the server
## never knows which shoulder the view is over.
const SWAP_BLOCKED_M: float = 0.5
const SWAP_SLIDE_SPEED: float = 8.0
## Camera mode (lane camview, the design owner 2026-12-02: an A/B against a camera straight behind and above the head, as in a
## classic cartoon shooter). SHOULDER is the shipped view. CENTRED: the arm's root on the body's centre line (x = 0), so
## the crosshair ray and the gun see round a corner alike (no side gap; ShotLine ray 1 vs ray 2), no swap, no auto swap;
## the lens sits above the head so the head top is under the crosshair, and the arm orbits the pivot with the pitch
## (aiming down it rises, aiming up it drops and the spring arm brings it closer at the ground). Framing chosen with
## tools/camview_framing.gd (.runs/fr*.log, 2026-12-02): the R2 honest ray start (own view's ORIGIN_MAX 1.05 m, ShotLine
## clamps at 1.2) caps the lens at ~1.05 m over the chest, and the head top is 0.79 m over the chest, so at the hip the
## head top sits ~8 % of the screen height under the crosshair (0.62: origin 1.03 m; 0.72 gives 10 % but 1.13 m).
## Aimed the arm is shorter, so 0.55 gives ~11 % at origin 0.96 m. Crouched the chest drops 0.8 m and the pivot 0.5
## (Crouch.CAMERA_DROP_M): the root drops 0.3 more, so the crouched framing equals the standing one; no pull-back (the
## body sits under the crosshair, not beside it). A dev key (CENTRED_KEY) flips it in a desktop dev build; never shown.
enum Mode { SHOULDER, CENTRED }
const CENTRED_OFFSET: Vector3 = Vector3(0.0, 0.62, 0.0)
const CENTRED_ADS_OFFSET: Vector3 = Vector3(0.0, 0.55, 0.0)
const CENTRED_ARM: float = 3.0
const CENTRED_ADS_ARM: float = 2.1
const CENTRED_CROUCH: Vector3 = Vector3(0.0, -0.3, 0.0)
const CENTRED_KEY: Key = KEY_F9
## The mode a new rig starts in (a respawn keeps what the dev key chose); `--camview=centred` after `--` starts there
static var default_mode: Mode = Mode.SHOULDER
static var _args_read: bool = false

# Camera trauma: 0..1, decays linearly, and the shake is trauma squared so small hits stay subtle and big ones kick.
# A firing burst builds only up to SHOT_TRAUMA_CAP (a rumble, not a flinch); taking damage can push it to 1.
const TRAUMA_PER_SHOT: float = 0.2
const SHOT_TRAUMA_CAP: float = 0.45
const DAMAGE_TRAUMA_MIN: float = 0.35
const DAMAGE_TRAUMA_MAX: float = 0.8
const DAMAGE_PER_FULL_TRAUMA: float = 20.0
const LANDING_TRAUMA: float = 0.3
const TRAUMA_DECAY_PER_S: float = 1.5
const SHAKE_MAX_ANGLE_DEG: float = 4.0
const SHAKE_MAX_OFFSET_M: float = 0.08
const SHAKE_NOISE_SPEED: float = 25.0

const RECOIL_HOLD_SECONDS: float = 0.09 # the climb starts to settle this long after the last round

@export var base_fov: float = 75.0
@export var ads_fov: float = 65.0

var trauma: float = 0.0
## 0 = hip, 1 = fully aimed
var aim_blend: float = 0.0
var is_aiming: bool = false

var _recoil: Vector2 = Vector2.ZERO # x = pitch still to give back, y = yaw offset, radians
var _recoil_recover: float = 0.0 # radians per second
var _recoil_hold: float = 0.0
## The framing the arm uses now (the consts are the shipped values; tests/lib/own_view_states.gd measures candidates)
var shoulder: Vector3 = SHOULDER
var ads_shoulder: Vector3 = ADS_SHOULDER
var arm_length: float = ARM_LENGTH
var ads_arm_length: float = ADS_ARM_LENGTH
var crouch_shoulder: Vector3 = CROUCH_SHOULDER
var _crouch: float = 0.0
var _shoulder_x: float = SHOULDER.x
## 1 = over the right shoulder, -1 = over the left (R3)
var shoulder_side: float = 1.0
## SHOULDER or CENTRED: setting it loads that mode's framing into the vars above
var mode: Mode = Mode.SHOULDER:
	set(m):
		mode = m
		var c := m == Mode.CENTRED
		shoulder = CENTRED_OFFSET if c else SHOULDER
		ads_shoulder = CENTRED_ADS_OFFSET if c else ADS_SHOULDER
		arm_length = CENTRED_ARM if c else ARM_LENGTH
		ads_arm_length = CENTRED_ADS_ARM if c else ADS_ARM_LENGTH
		crouch_shoulder = CENTRED_CROUCH if c else CROUCH_SHOULDER
		if c:
			shoulder_side = 1.0 # the gun stays in the right hand (ShotLine.gun_point); R3 is off
# Noise, not randf(): the global RNG feeds bot aim and spread, and the view must not shift a seeded match
var _shake_noise := FastNoiseLite.new()
var _shake_time: float = 0.0
var _rng := RandomNumberGenerator.new()

@onready var spring_arm: SpringArm3D = $SpringArm3D
@onready var camera: Camera3D = $SpringArm3D/Camera3D

func _ready() -> void:
	var own := preload("res://scripts/own_view.gd").new() # the own-view rules: prop carry, short-arm cull
	own.name = "OwnView"
	add_child(own)
	if not _args_read:
		_args_read = true
		if "--camview=centred" in OS.get_cmdline_user_args():
			default_mode = Mode.CENTRED
	mode = default_mode
	spring_arm.spring_length = arm_length
	spring_arm.position = shoulder
	camera.fov = base_fov
	_shake_noise.seed = 1337
	_shake_noise.frequency = 1.0
	_rng.seed = 7331

## Mouse look: `relative` is the pitch change in radians
func add_pitch(relative: float) -> void:
	rotation.x = clampf(rotation.x + relative, PITCH_MIN, PITCH_MAX)

func add_trauma(amount: float) -> void:
	trauma = clampf(trauma + amount, 0.0, 1.0)

## A round left the player's gun: rumble, and the muzzle climbs
func on_shot(stats: WeaponStats) -> void:
	if trauma < SHOT_TRAUMA_CAP:
		trauma = minf(SHOT_TRAUMA_CAP, trauma + TRAUMA_PER_SHOT)
	var aim_scale := lerpf(1.0, 0.7, aim_blend)
	var climb := minf(deg_to_rad(stats.recoil_pitch_deg) * aim_scale, maxf(0.0, deg_to_rad(stats.recoil_max_deg) - _recoil.x))
	climb = minf(climb, PITCH_MAX - rotation.x)
	rotation.x += climb
	_recoil.x += climb
	_recoil.y = clampf(_recoil.y + deg_to_rad(stats.recoil_yaw_deg) * aim_scale * _rng.randf_range(-1.0, 1.0), -0.03, 0.03)
	_recoil_recover = deg_to_rad(stats.recoil_recover_deg_per_s)
	_recoil_hold = RECOIL_HOLD_SECONDS

func on_damage(amount: float) -> void:
	add_trauma(clampf(amount / DAMAGE_PER_FULL_TRAUMA, DAMAGE_TRAUMA_MIN, DAMAGE_TRAUMA_MAX))

func on_landed() -> void:
	add_trauma(LANDING_TRAUMA)

## A new life starts level, steady and unzoomed
func reset() -> void:
	trauma = 0.0
	_recoil = Vector2.ZERO
	rotation = Vector3(rotation.x, 0.0, 0.0)
	aim_blend = 0.0
	is_aiming = false

## Mouse-look multiplier: a zoomed view turns proportionally slower, so the crosshair feels the same
func look_scale() -> float:
	return lerpf(1.0, ArmsView.aimed_fov(self, base_fov, ads_fov) / base_fov, aim_blend)

## The crosshair ray. It starts level with the player, not at the lens: a unit standing between the camera
## and the player's back is not in the line of fire.
## Shake is presentation for the origin (feature ownview): the ray starts on the unshaken lens axis (no shake turn, no h/v
## offset), so a jolt never moves the origin. It flies where the crosshair shows: the shaken lens's direction (a round
## along the unshaken axis missed what the eye and the assist were on: moves D21). Recoil turns the pivot and stays in.
func aim_ray(chest: Vector3) -> Array[Vector3]:
	var lens := spring_arm.global_transform * Transform3D(Basis(), camera.position)
	var axis := -lens.basis.z.normalized()
	var origin := lens.origin + axis * maxf(0.0, (chest - lens.origin).dot(axis))
	return [origin, -camera.global_transform.basis.z.normalized()]

func _process(delta: float) -> void:
	_update_aim(delta)
	_update_recoil(delta)
	_update_shake(delta)

func _physics_process(delta: float) -> void:
	# The arm's root must not start inside a wall: slide the shoulder in when something is beside the player
	_crouch = move_toward(_crouch, 1.0 if get_parent().get("crouching") == true else 0.0, delta / CROUCH_BLEND_SECONDS)
	var want := shoulder.lerp(ads_shoulder, _eased_aim()) + crouch_shoulder * smoothstep(0.0, 1.0, _crouch)
	if mode == Mode.CENTRED: # the root is on the body's centre line, inside the capsule: no wall beside it to slide from
		_shoulder_x = 0.0
		spring_arm.position = Vector3(0.0, want.y, 0.0)
		return
	var room := _side_room(want, shoulder_side)
	if room < SWAP_BLOCKED_M and _side_room(want, -shoulder_side) >= want.x + SHOULDER_CLEARANCE:
		shoulder_side = -shoulder_side # R3: blocked on this side, open on the other
		room = _side_room(want, shoulder_side)
	var free_x := shoulder_side * clampf(room - SHOULDER_CLEARANCE, 0.0, want.x)
	if free_x * _shoulder_x >= 0.0 and absf(free_x) < absf(_shoulder_x):
		_shoulder_x = free_x # in at once (never clip), out again smoothly; to the other side a little faster
	else:
		_shoulder_x = move_toward(_shoulder_x, free_x, (SWAP_SLIDE_SPEED if free_x * _shoulder_x < 0.0 else SHOULDER_SLIDE_SPEED) * delta)
	spring_arm.position = Vector3(_shoulder_x, want.y, 0.0)

## R3: the arm goes over the other shoulder
func swap_shoulder() -> void:
	if mode == Mode.SHOULDER:
		shoulder_side = -shoulder_side

## Dev only (desktop debug build, or `--camview` after `--`): CENTRED_KEY flips SHOULDER and CENTRED for this rig and the
## next ones. Not in any menu or hint. On the web only when the page address carries `camview` (?camview), so the owner
## can try CENTRED in a web build; a plain visit never gets the key (2026-12-03).
static func dev_toggle_allowed() -> bool:
	if OS.has_feature("mobile"):
		return false
	if OS.has_feature("web"):
		return str(JavaScriptBridge.eval("location.search", true)).contains("camview")
	return OS.is_debug_build() or Array(OS.get_cmdline_user_args()).any(func(a: String) -> bool: return a.begins_with("--camview"))

func toggle_mode() -> void:
	mode = Mode.CENTRED if mode == Mode.SHOULDER else Mode.SHOULDER
	default_mode = mode

func _unhandled_input(event: InputEvent) -> void:
	if InputMap.has_action(MoveInput.SHOULDER_SWAP) and event.is_action_pressed(MoveInput.SHOULDER_SWAP) and not event.is_echo():
		swap_shoulder()
	var key := event as InputEventKey
	if key and key.pressed and not key.echo and key.physical_keycode == CENTRED_KEY and dev_toggle_allowed():
		toggle_mode()
		get_viewport().set_input_as_handled()

# Metres free beside the pivot on `side` (1 right, -1 left), out to the arm's reach plus the clearance
func _side_room(want: Vector3, side: float) -> float:
	var span := want.x + SHOULDER_CLEARANCE
	var reach := global_transform * Vector3(side * span, want.y, 0.0)
	var hit := get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(global_position, reach, spring_arm.collision_mask))
	return span if hit.is_empty() else global_position.distance_to(hit.position)

func _eased_aim() -> float:
	return smoothstep(0.0, 1.0, aim_blend)

func _update_aim(delta: float) -> void:
	aim_blend = move_toward(aim_blend, 1.0 if is_aiming else 0.0, delta / ArmsView.aim_time(self, ADS_BLEND_SECONDS))
	var eased := _eased_aim()
	camera.fov = lerpf(base_fov, ArmsView.aimed_fov(self, base_fov, ads_fov), eased)
	spring_arm.spring_length = lerpf(arm_length, ads_arm_length, eased) + crouch_shoulder.z * smoothstep(0.0, 1.0, _crouch) # z: crouch pull-back

func _update_recoil(delta: float) -> void:
	if _recoil == Vector2.ZERO:
		return
	if _recoil_hold > 0.0:
		_recoil_hold -= delta
	else:
		var back := minf(_recoil.x, _recoil_recover * delta)
		rotation.x -= back
		_recoil.x -= back
		_recoil.y = move_toward(_recoil.y, 0.0, _recoil_recover * 0.5 * delta)
	rotation.y = _recoil.y

func _update_shake(delta: float) -> void:
	if trauma <= 0.0 and camera.rotation == Vector3.ZERO:
		return
	trauma = maxf(0.0, trauma - TRAUMA_DECAY_PER_S * delta)
	_shake_time += delta * SHAKE_NOISE_SPEED
	var shake := trauma * trauma * AccessSettings.motion_scale() # reduced motion: 0; "less shake": the player's scale
	var angle := deg_to_rad(SHAKE_MAX_ANGLE_DEG) * shake
	camera.rotation = Vector3(_shake_axis(0), _shake_axis(1), _shake_axis(2)) * angle
	camera.h_offset = _shake_axis(3) * SHAKE_MAX_OFFSET_M * shake
	camera.v_offset = _shake_axis(4) * SHAKE_MAX_OFFSET_M * shake

# One independent noise channel per axis, in -1..1
func _shake_axis(channel: int) -> float:
	return _shake_noise.get_noise_2d(_shake_time, channel * 100.0)
