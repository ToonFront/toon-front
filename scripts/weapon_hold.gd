class_name WeaponHold
extends SkeletonModifier3D
# Both hands on the gun. After the clip has posed the body, each arm is solved in closed form (two bones, law of
# cosines) so the palm sits on the drawn weapon's grip marker, whatever the clip does with the arms. The gun's
# mount is the rules' (the unit's weapon mount); from there the gun rides the chest, so a clip that leans or ducks
# the body takes the gun with it, and then the arms are solved onto it in the same frame. All maths is in
# skeleton space. The gun turns with the chest by the aim pitch AimPitch drew (`pitch`), as one rigid body about the
# chest, so the shoulders and the grips turn together and the arms reach as far as level.
# release() lets the arms go back to the clip (a dead unit drops the gun), take_hold() puts them on it again.
#
# The solve, for shoulder S, wrist target T, bone lengths l1 and l2, pole direction P:
#   d = clamp(|T - S|, |l1 - l2| + 1 mm, 0.98 (l1 + l2))      the elbow never locks straight
#   a = (l1^2 - l2^2 + d^2) / 2d,  h = sqrt(l1^2 - a^2)        elbow: a along S->T, h off it
#   elbow = S + a n + h p,   n = (T - S) / |T - S|,  p = P made perpendicular to n
# e.g. l1 = l2 = 0.25, T 0.4 ahead, pole down: a = 0.2, h = 0.15, elbow 0.2 ahead and 0.15 below the shoulder.

const SIDES: Array[StringName] = [&"Right", &"Left"]
const REACH_LIMIT: float = 0.98 # share of the straight arm a hand may reach
const ELBOW_OUT_DEG: float = 25.0 # the elbows point down and this far out from the body
const BLEND_SECONDS: float = 0.15 # a hand's trip to a newly drawn weapon
## How much of the chest's travel from its place in the hold stance the gun follows, per axis of the unit's own
## space (sideways half, up and ahead in full). The gun never turns: it keeps pointing where the unit faces.
const CHEST_FOLLOW := Vector3(0.5, 1.0, 1.0)
const CHEST_BONE: String = "Spine2"

## Shoulder to wrist in the rest pose (metres as worn)
var arm_length_m: float = 0.0

var _unit: BaseCharacter = null
var _palm_m: float = 0.07
var _roll: float = 0.0
# per side: Arm, ForeArm, Hand (bone ids), fix (hand bone -> anatomical frame), pole, length (rest, shoulder to
# wrist), stance and rest (where the shoulder joint is in the hold stance and in the rest pose)
var _arms: Array[Dictionary] = []
var _gap := Vector2(INF, INF)
var _reach := Vector2.ZERO
var _last: Array = [null, null] # where each hand was sent last (skeleton space)
var _from: Array = [null, null] # where each hand started its trip to a newly drawn weapon
var _blend: float = 1.0
var _chest: int = -1
var _chest_home := Vector3.ZERO # where the chest bone is in the hold stance (skeleton space)
## The aim pitch drawn this pass, radians (+ up): AimPitch sets it before this modifier runs
var pitch: float = 0.0
## Lane kitfeel: a tool's gesture sends the left hand to one key pose (`reach_for`, unit space: x right, y up, -z ahead)
## and back. `freed` is how far it has gone (0: on the grip, 1: at the pose); it eases over FREE_SECONDS each way.
var freed: float = 0.0
var _goal := Vector3.ZERO
var _goal_left: float = 0.0
const FREE_SECONDS: float = 0.1

## Call once this node is a child of the skeleton, while the skeleton stands in the hold stance (the first frame of
## idle): that is the pose stance_reach() measures from. False: the model has no such arm bones, nothing is solved.
func setup(unit: BaseCharacter, skin: CharacterSkin) -> bool:
	var skeleton := get_skeleton()
	_unit = unit
	_palm_m = skin.palm_offset_m
	_roll = deg_to_rad(skin.hand_roll_deg)
	_arms.clear()
	var shoulders: Array[Vector3] = []
	for side in SIDES:
		var arm := {}
		for part: String in ["Arm", "ForeArm", "Hand"]:
			arm[part] = skeleton.find_bone(skin.bone_prefix + side + part) if skeleton else -1
			if arm[part] < 0:
				return false
		_arms.append(arm)
		shoulders.append(skeleton.get_bone_global_rest(arm["Arm"]).origin)
	# The body's own directions, from where its joints rest: nothing here knows how a rig's bones are rolled,
	# so an A-pose rig and a T-pose rig get the same hands
	var across := (shoulders[1] - shoulders[0]).normalized() # right shoulder to left shoulder
	var forward := across.cross(Vector3.UP).normalized()
	var metres := skeleton.global_transform.basis.get_scale().x
	for i in 2:
		var arm := _arms[i]
		var elbow := skeleton.get_bone_global_rest(arm["ForeArm"]).origin
		var hand := skeleton.get_bone_global_rest(arm["Hand"])
		var mirror := 1.0 if i == 0 else -1.0
		var fingers := (hand.origin - elbow).normalized() # a hand lies along its forearm at rest
		var thumb := forward - fingers * forward.dot(fingers) # the thumb is on the body's forward side of the hand
		if thumb.length_squared() < 0.0001:
			thumb = Vector3.UP - fingers * fingers.y
		var back := fingers.cross(thumb.normalized()) * mirror # the back of the hand
		arm["fix"] = hand.basis.orthonormalized().inverse() * Basis(back.cross(-fingers), back, -fingers)
		arm["pole"] = Vector3.DOWN * cos(deg_to_rad(ELBOW_OUT_DEG)) - across * mirror * sin(deg_to_rad(ELBOW_OUT_DEG))
		arm["length"] = shoulders[i].distance_to(elbow) + elbow.distance_to(hand.origin)
		arm["rest"] = shoulders[i]
		arm["stance"] = skeleton.get_bone_global_pose(arm["Arm"]).origin
	arm_length_m = (_arms[0]["length"] as float) * metres
	_chest = skeleton.find_bone(skin.bone_prefix + CHEST_BONE)
	if _chest >= 0:
		_chest_home = skeleton.get_bone_global_pose(_chest).origin
	unit.weapon_switched.connect(_travel)
	set_process(false)
	return true

## How far each palm is from its grip marker after the last solve, in metres (x right, y left; INF: not held)
func hand_gap() -> Vector2:
	return _gap if active else Vector2(INF, INF)

## How far each hand reaches, as a share of the straight arm (x right, y left); never above REACH_LIMIT
func reach() -> Vector2:
	return _reach

## How far each hand would have to reach for `weapon`'s grips with the body standing still, as a share of the
## straight arm (x right, y left; 0: the weapon has no grip for that hand). Above 1 the hand cannot get there.
## `pose` is &"stance" (the hold stance: idle's first frame) or &"rest" (the rig's rest pose).
func stance_reach(weapon: WeaponBase, pose: StringName = &"stance") -> Vector2:
	var out := Vector2.ZERO
	# the gun as it sits in the stance: at its mount, before it rides or turns anywhere with the chest
	var skeleton := get_skeleton()
	var unride := Transform3D.IDENTITY
	if _unit.weapon_carry:
		var mount := (_unit.weapon_carry.get_parent() as Node3D).global_transform
		unride = skeleton.global_transform.affine_inverse() * mount * _unit.weapon_carry.transform.affine_inverse() * mount.affine_inverse() * skeleton.global_transform
	for i in 2:
		var wrist: Variant = _wrist_goal(weapon, i)
		if wrist != null:
			out[i] = (unride * (wrist as Vector3)).distance_to(_arms[i][pose]) / (_arms[i]["length"] as float)
	return out

# Where a hand's grip on `weapon` is, in skeleton space (null: no grip for that hand)
func _grip(weapon: WeaponBase, i: int) -> Variant:
	var marker: Node3D = weapon.grip(StringName(SIDES[i] + "Grip")) if weapon else null
	return (get_skeleton().global_transform.affine_inverse() * marker.global_transform).orthonormalized() if marker else null

# Where the wrist goes for that grip: the palm sits on the marker, so the wrist stops one palm short of it along
# the fingers (the marker's -Z)
func _wrist_goal(weapon: WeaponBase, i: int) -> Variant:
	var grip: Variant = _grip(weapon, i)
	return (grip as Transform3D).origin + (grip as Transform3D).basis.z * _palm_m / get_skeleton().global_transform.basis.get_scale().x if grip != null else null

## How far the gun has ridden with the chest from its mount, in the unit's own space
func chest_offset() -> Vector3:
	return _unit.weapon_carry.position if _unit and _unit.weapon_carry else Vector3.ZERO

# The gun rides the chest: it moves by the chest bone's travel from the hold stance, and turns by the aim pitch about
# the chest's stance point (carry = turn about P, then the travel t: x' = turn (x - P) + P + t). The clip's own sway
# does not turn it. Called before the arms are solved, so the hands land on the grips where they are this frame.
func _follow_chest(skeleton: Skeleton3D) -> void:
	if _chest < 0 or _unit.weapon_carry == null:
		return
	var travel := skeleton.get_bone_global_pose(_chest).origin - _chest_home
	var t := (_unit.global_transform.basis.inverse() * skeleton.global_transform.basis * travel) * CHEST_FOLLOW
	if pitch == 0.0:
		_unit.weapon_carry.transform = Transform3D(Basis.IDENTITY, t)
		return
	var mount := (_unit.weapon_carry.get_parent() as Node3D).global_transform
	var home := mount.affine_inverse() * (skeleton.global_transform * _chest_home) # the chest's stance point, mount space
	var turn := Basis(Vector3.RIGHT, pitch)
	_unit.weapon_carry.transform = Transform3D(turn, t + home - turn * home)

## The hands leave the gun this frame: the arms show the clip's own pose again
func release() -> void:
	active = false
	freed = 0.0 # lane kitfeel (K6): a death ends the hand's gesture, the respawn resumes none
	_goal_left = 0.0
	if _unit.weapon_carry:
		_unit.weapon_carry.transform = Transform3D.IDENTITY
	# an idle skeleton keeps the last pose it drew, hands on the gun and all: touching a bone makes it draw again
	var skeleton := get_skeleton()
	if skeleton and skeleton.get_bone_count() > 0:
		skeleton.set_bone_pose_rotation(0, skeleton.get_bone_pose_rotation(0))

## The hands are on the grips again, at once (a respawn), not on their way to them
func take_hold() -> void:
	active = true
	_blend = 1.0
	set_process(false)

# A new weapon was drawn: the hands travel from where they are to its grips
func _travel(_weapon_name: String = "") -> void:
	_from = _last.duplicate()
	_blend = 0.0
	set_process(true)

func _process(delta: float) -> void:
	_blend = minf(1.0, _blend + delta / BLEND_SECONDS)
	if _blend >= 1.0:
		set_process(false)

func _process_modification() -> void:
	var skeleton := get_skeleton()
	if skeleton == null or _unit == null or _arms.is_empty():
		return
	var metres := skeleton.global_transform.basis.get_scale().x # metres to one skeleton unit
	_follow_chest(skeleton)
	for i in 2:
		var found: Variant = _grip(_unit.current_weapon, i)
		var away: bool = i == 1 and _eases_away()
		if found == null and not away:
			_gap[i] = INF # no grip for this hand: the arm stays on the clip
			_reach[i] = 0.0
			_last[i] = null
			continue
		var grip: Transform3D = found if found != null else _palm_of(skeleton, i, _palm_m / metres)
		var target := grip
		if _blend < 1.0 and _from[i] != null:
			target = (_from[i] as Transform3D).interpolate_with(grip, smoothstep(0.0, 1.0, _blend))
		if away:
			target = target.interpolate_with(_goal_frame(skeleton), smoothstep(0.0, 1.0, freed))
		_last[i] = target
		_solve(skeleton, i, target, _palm_m / metres)
		# measured on the skeleton as it now stands, against the marker itself
		var hand := skeleton.get_bone_global_pose(_arms[i]["Hand"])
		var palm: Vector3 = hand.origin + (hand.basis.orthonormalized() * (_arms[i]["fix"] as Basis)) * Vector3.FORWARD * (_palm_m / metres)
		_gap[i] = palm.distance_to(grip.origin) * metres

## Sends the left hand to `goal` (unit space) for `seconds`, the way there and back inside them (lane kitfeel)
func reach_for(goal: Vector3, seconds: float) -> void:
	_goal = goal
	_goal_left = seconds

## Seconds of the hand's gesture left (0: the hand is on its grip, or on its way back)
func reach_left() -> float:
	return _goal_left

# Eases the left hand off its grip while a gesture wants it, and back for the gesture's last FREE_SECONDS
func _eases_away() -> bool:
	if _goal_left <= 0.0 and freed <= 0.0:
		return false
	var delta := get_process_delta_time()
	_goal_left = maxf(0.0, _goal_left - delta)
	freed = move_toward(freed, 1.0 if _goal_left > FREE_SECONDS else 0.0, delta / FREE_SECONDS)
	return freed > 0.0

# The gesture's goal as a grip frame: the palm there, the fingers along the arm (skeleton space)
func _goal_frame(skeleton: Skeleton3D) -> Transform3D:
	var at := skeleton.global_transform.affine_inverse() * (_unit.global_transform * _goal)
	var fingers := (at - skeleton.get_bone_global_pose(_arms[1]["Arm"]).origin).normalized()
	var back := Vector3.UP - fingers * fingers.y
	back = back.normalized() if back.length_squared() > 0.0001 else Vector3.BACK
	return Transform3D(Basis(back.cross(-fingers), back, -fingers), at)

# Where the clip has the palm of hand `i` now, as a grip frame (skeleton space)
func _palm_of(skeleton: Skeleton3D, i: int, palm: float) -> Transform3D:
	var hand := skeleton.get_bone_global_pose(_arms[i]["Hand"])
	var basis := hand.basis.orthonormalized() * (_arms[i]["fix"] as Basis)
	return Transform3D(basis, hand.origin - basis.z * palm)

## The gesture is over now (lane kitfeel: a shot ends it): the left hand is on its grip and the gun rides the chest as
## the skeleton stands, so the round leaves the muzzle this frame draws
func snap_back() -> void:
	freed = 0.0
	_goal_left = 0.0
	if active and get_skeleton() and _unit:
		_follow_chest(get_skeleton())

func _solve(skeleton: Skeleton3D, i: int, target: Transform3D, palm: float) -> void:
	var arm := _arms[i]
	var upper := skeleton.get_bone_global_pose(arm["Arm"])
	var shoulder := upper.origin
	var elbow_now := skeleton.get_bone_global_pose(arm["ForeArm"]).origin
	var l1 := shoulder.distance_to(elbow_now)
	var l2 := elbow_now.distance_to(skeleton.get_bone_global_pose(arm["Hand"]).origin)
	# the palm goes on the marker, so the wrist stops one palm short of it along the fingers (the marker's -Z)
	var to_wrist := target.origin + target.basis.z * palm - shoulder
	var distance := clampf(to_wrist.length(), absf(l1 - l2) + 0.001, (l1 + l2) * REACH_LIMIT)
	var axis := to_wrist.normalized() if to_wrist.length_squared() > 0.000001 else Vector3.BACK
	_reach[i] = distance / (l1 + l2)
	var along := (l1 * l1 - l2 * l2 + distance * distance) / (2.0 * distance)
	var off := sqrt(maxf(l1 * l1 - along * along, 0.0))
	var pole: Vector3 = arm["pole"]
	pole -= axis * pole.dot(axis)
	if pole.length_squared() < 0.000001: # the arm points straight along the pole: any side will do
		pole = axis.cross(Vector3.RIGHT)
	var elbow := shoulder + axis * along + pole.normalized() * off
	var wrist := shoulder + axis * distance
	# Each bone swings by the shortest arc onto its new direction, which keeps the roll the clip gave it
	_turn(skeleton, arm["Arm"], Basis(Quaternion((elbow_now - shoulder).normalized(), (elbow - shoulder).normalized())) * upper.basis)
	var fore := skeleton.get_bone_global_pose(arm["ForeArm"])
	var wrist_now := skeleton.get_bone_global_pose(arm["Hand"]).origin
	_turn(skeleton, arm["ForeArm"], Basis(Quaternion((wrist_now - fore.origin).normalized(), (wrist - fore.origin).normalized())) * fore.basis)
	# the hand takes the marker's frame: fingers along -Z, back of the hand along +Y, plus the skin's roll trim
	var roll := Basis(Vector3.BACK, _roll if i == 0 else -_roll)
	_turn(skeleton, arm["Hand"], target.basis * roll * (arm["fix"] as Basis).inverse())

# Gives a bone this orientation in skeleton space; its length and its children's offsets stay as they are
func _turn(skeleton: Skeleton3D, bone: int, basis: Basis) -> void:
	var parent := skeleton.get_bone_parent(bone)
	var parent_basis := skeleton.get_bone_global_pose(parent).basis if parent >= 0 else Basis.IDENTITY
	skeleton.set_bone_pose_rotation(bone, (parent_basis.inverse() * basis).orthonormalized().get_rotation_quaternion())
