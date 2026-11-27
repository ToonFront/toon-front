class_name CrouchPose
extends SkeletonModifier3D
# The crouch drawn on a skinned body. No crouch clip exists and no clip is made: the hips sink, the spine leans into
# the aim, the neck takes the lean back so the head looks ahead, and each leg is solved back onto the foot the clip
# planted (two-bone IK, the knee ahead), so the feet neither slide nor sink, standing or walking.
# It runs first in the skeleton's pass, before HitFlinchBend and WeaponHold: the gun rides the lowered chest
# (WeaponHold._follow_chest) and the hands are solved onto it in the same frame. It only draws: the hit boxes, the
# capsule and the camera belong to Crouch (the shared step), so a shot is never judged by these bones. A dead body
# is left to its clip. Added lazily by Crouch.capture (no hook in a shared file), once per skeleton.
#
# HIPS_DROP_M and LEAN_DEG are chosen so the drawn head sinks about as far as the head hit box (Crouch.DROP_M): what
# an enemy sees is what a shot is judged by (the pose check in tests/suites/crouch.gd measures it).

const NODE_NAME := &"CrouchPose"
const HIPS_DROP_M: float = 0.65
const LEAN_DEG: float = 35.0
## The neck turns back this share of the lean: the head looks ahead, not at the floor
const NECK_SHARE: float = 1.0
## The share of the straight leg the solve may reach (a locked knee pops)
const REACH: float = 0.999

## Measured in the last skeleton pass, in metres: the crouch drawn (0..1, eased), how far a foot left the place the
## clip gave it (the larger of the two), and how far the hips and the head sank
var drawn: float = 0.0
var foot_gap_m: float = 0.0
var hips_drop_m: float = 0.0
var head_drop_m: float = 0.0

var unit: BaseCharacter = null
var _hips: int = -1
var _spine: int = -1
var _neck: int = -1
var _head: int = -1
var _legs: Array = [] # per side: [UpLeg, Leg, Foot]
var _shown: float = -1.0

## Gives the unit's skinned model its crouch pose, once (a model without a skeleton draws no crouch)
static func ensure(unit: BaseCharacter) -> void:
	var visual: CharacterVisual = unit.visual
	if visual == null or visual.model == null or visual.skin == null or visual.skin.bone_prefix == "":
		return
	var found := visual.model.find_children("*", "Skeleton3D", true, false)
	if found.is_empty():
		return
	var skeleton := found[0] as Skeleton3D
	if skeleton.has_node(NodePath(NODE_NAME)):
		return
	var pose := CrouchPose.new()
	if not pose._setup(skeleton, visual.skin.bone_prefix):
		pose.free()
		return
	pose.name = NODE_NAME
	pose.unit = unit
	skeleton.add_child(pose)
	skeleton.move_child(pose, 0)

func _setup(skeleton: Skeleton3D, prefix: String) -> bool:
	_hips = skeleton.find_bone(prefix + "Hips")
	_spine = skeleton.find_bone(prefix + "Spine")
	_neck = skeleton.find_bone(prefix + "Neck")
	_head = skeleton.find_bone(prefix + "Head")
	for side: String in ["Left", "Right"]:
		var leg := [skeleton.find_bone(prefix + side + "UpLeg"), skeleton.find_bone(prefix + side + "Leg"), skeleton.find_bone(prefix + side + "Foot")]
		if leg.has(-1):
			return false
		_legs.append(leg)
	return _hips >= 0 and _spine >= 0 and _head >= 0

## 0 standing .. 1 down, eased; 0 for a dead body
func amount() -> float:
	if unit == null or not is_instance_valid(unit) or unit.health_component.is_dead:
		return 0.0
	return smoothstep(0.0, 1.0, Crouch.amount_of(unit))

# A skeleton no clip moves keeps the last pose it drew: when the crouch changes, touching a bone makes it draw again
func _process(_delta: float) -> void:
	var a := amount()
	if a != _shown:
		_shown = a
		var skeleton := get_skeleton()
		if skeleton:
			skeleton.set_bone_pose_rotation(_hips, skeleton.get_bone_pose_rotation(_hips))

func _process_modification() -> void:
	var skeleton := get_skeleton()
	var a := amount()
	drawn = a
	if skeleton == null or a <= 0.0:
		foot_gap_m = 0.0
		hips_drop_m = 0.0
		head_drop_m = 0.0
		return
	var to_skeleton := skeleton.global_transform.basis.inverse()
	var metres := skeleton.global_transform.basis.get_scale().x # metres to one skeleton unit
	var up := (to_skeleton * Vector3.UP).normalized()
	# the way the body faces: CharacterVisual's own -Z
	var ahead := to_skeleton * -unit.visual.global_transform.basis.z
	ahead = (ahead - up * ahead.dot(up)).normalized()
	var feet: Array[Transform3D] = []
	for leg: Array in _legs:
		feet.append(skeleton.get_bone_global_pose(leg[2]))
	var hips0 := skeleton.get_bone_global_pose(_hips).origin
	var head0 := skeleton.get_bone_global_pose(_head).origin
	# 1. the hips sink (in the parent's frame, when the hips have a parent)
	var sink := -up * HIPS_DROP_M * a / metres
	var parent := skeleton.get_bone_parent(_hips)
	if parent >= 0:
		sink = skeleton.get_bone_global_pose(parent).basis.inverse() * sink
	skeleton.set_bone_pose_position(_hips, skeleton.get_bone_pose_position(_hips) + sink)
	# 2. the spine leans ahead, the neck back
	var axis := up.cross(ahead).normalized()
	_turn_by(skeleton, _spine, Basis(axis, deg_to_rad(LEAN_DEG) * a))
	if _neck >= 0:
		_turn_by(skeleton, _neck, Basis(axis, -deg_to_rad(LEAN_DEG) * NECK_SHARE * a))
	# 3. each leg back onto its foot
	var gap := 0.0
	for i in _legs.size():
		_leg(skeleton, _legs[i], feet[i], ahead)
		gap = maxf(gap, skeleton.get_bone_global_pose(_legs[i][2]).origin.distance_to(feet[i].origin))
	foot_gap_m = gap * metres
	hips_drop_m = (hips0 - skeleton.get_bone_global_pose(_hips).origin).dot(up) * metres
	head_drop_m = (head0 - skeleton.get_bone_global_pose(_head).origin).dot(up) * metres

# Hip H, knee K, ankle A; the ankle goes back on the clip's foot F: a two-bone solve with the knee ahead (the shape
# of WeaponHold._solve), then the foot takes the clip's orientation back
func _leg(skeleton: Skeleton3D, leg: Array, foot: Transform3D, ahead: Vector3) -> void:
	var hip := skeleton.get_bone_global_pose(leg[0]).origin
	var knee_now := skeleton.get_bone_global_pose(leg[1]).origin
	var ankle_now := skeleton.get_bone_global_pose(leg[2]).origin
	var l1 := hip.distance_to(knee_now)
	var l2 := knee_now.distance_to(ankle_now)
	var to := foot.origin - hip
	var distance := clampf(to.length(), absf(l1 - l2) + 0.001, (l1 + l2) * REACH)
	var axis := to.normalized() if to.length_squared() > 0.000001 else (ankle_now - hip).normalized()
	var along := (l1 * l1 - l2 * l2 + distance * distance) / (2.0 * distance)
	var off := sqrt(maxf(l1 * l1 - along * along, 0.0))
	var pole := ahead - axis * ahead.dot(axis)
	if pole.length_squared() < 0.000001:
		pole = (knee_now - hip) - axis * (knee_now - hip).dot(axis)
	var knee := hip + axis * along + pole.normalized() * off
	var ankle := hip + axis * distance
	var upper := skeleton.get_bone_global_pose(leg[0])
	_turn(skeleton, leg[0], Basis(Quaternion((knee_now - hip).normalized(), (knee - hip).normalized())) * upper.basis.orthonormalized())
	var lower := skeleton.get_bone_global_pose(leg[1])
	var ankle_mid := skeleton.get_bone_global_pose(leg[2]).origin
	_turn(skeleton, leg[1], Basis(Quaternion((ankle_mid - lower.origin).normalized(), (ankle - lower.origin).normalized())) * lower.basis.orthonormalized())
	_turn(skeleton, leg[2], foot.basis.orthonormalized())

func _turn_by(skeleton: Skeleton3D, bone: int, turn: Basis) -> void:
	_turn(skeleton, bone, turn * skeleton.get_bone_global_pose(bone).basis.orthonormalized())

# Gives a bone this orientation in skeleton space; its length and its children's offsets stay as they are
func _turn(skeleton: Skeleton3D, bone: int, basis: Basis) -> void:
	var parent := skeleton.get_bone_parent(bone)
	var parent_basis := skeleton.get_bone_global_pose(parent).basis.orthonormalized() if parent >= 0 else Basis.IDENTITY
	skeleton.set_bone_pose_rotation(bone, (parent_basis.inverse() * basis).orthonormalized().get_rotation_quaternion())
