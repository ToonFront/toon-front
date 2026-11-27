class_name RollClips
extends RefCounted
# Feature clips2 (2026-11-24, item 1): the dodge roll (scripts/moves/moves.gd, 3.5 m in 0.4 s) draws a roll. It used to
# draw nothing of its own: the body slid 3.5 m in its run cycle. One clip, roll (Mixamo "Dive Roll", its travel cut
# at the merge: tools/character_pipeline/merge_clips.py), turned toward the move: within TURN_MAX_DEG of the body's
# facing the model turns to face the roll and plays it forward (a side roll is a shoulder roll that way); further
# round it plays backwards, a back roll, the model turned by what is left (at most 180 - TURN_MAX_DEG), so a body that
# rolls back from a fight keeps facing it. The clip is stretched over the roll (ROLL_SECONDS). The hands let go of the
# gun and the gun is hidden for the roll (BodyClips' grip); both come back the frame after.
# Rolling: the unit's own move state (the server, offline play, a client's own predicted body), or for a body drawn
# from snapshots the pose the server sent (Crouch.ease_to keeps it in META_NET_POSE), its direction from the snapshot's
# velocity. The way is fixed at the roll's first frame that has one, so a wall the roll slides along does not spin the
# model. Static: one line in CharacterVisual._process, before BodyClips. `visual` is untyped (CharacterVisual names
# this class).

const ROLL: StringName = &"roll"
## The roll's way, off the facing, past which the roll plays backwards (a back roll) instead of turned forward
const TURN_MAX_DEG: float = 120.0
## Below this ground speed (m/s) a body drawn from snapshots has no way yet (the forward roll, untuned)
const MIN_SPEED: float = 1.0
const BLEND_S: float = 0.06
const META: StringName = &"roll_clips"
## Crouch.ease_to stores the last snapshot pose here (a remote body has no move state of its own)
const META_NET_POSE: StringName = &"net_pose"

## True while a roll's clip plays (CharacterVisual then sets no clip of its own this frame)
static func takes_over(visual, unit: BaseCharacter) -> bool:
	var ap: AnimationPlayer = visual.animation_player
	var moves: Moves = unit.get_meta(Moves.META) if unit.has_meta(Moves.META) else null
	var rolling := (moves != null and moves.is_rolling()) or int(unit.get_meta(META_NET_POSE, Crouch.POSE_STAND)) == Crouch.POSE_ROLL
	if not rolling or not ap.has_animation(ROLL):
		if visual.has_meta(META):
			visual.remove_meta(META)
			var node: Node3D = visual
			node.transform.basis = visual.rest_basis
		return false
	var way: Vector3 = moves.roll_dir if moves != null and moves.is_rolling() else Vector3(unit.velocity.x, 0.0, unit.velocity.z)
	if not visual.has_meta(META) or (not bool(visual.get_meta(META)) and way.length() >= MIN_SPEED * 0.999):
		_start(visual, unit, ap, way)
	BodyClips._grip(visual, unit, false)
	return true

## `way`: the roll's world direction (zero: not known yet, the forward roll)
static func _start(visual, unit: BaseCharacter, ap: AnimationPlayer, way: Vector3) -> void:
	var known := way.length() >= MIN_SPEED * 0.999 # a local roll's way is a unit vector
	var local := unit.global_transform.basis.inverse() * way if known else Vector3.FORWARD
	var yaw := atan2(-local.x, -local.z) # the turn (about +Y) that points the model's -Z along the roll
	var back := absf(yaw) > deg_to_rad(TURN_MAX_DEG)
	if back:
		yaw = wrapf(yaw - PI, -PI, PI)
	var first: bool = not visual.has_meta(META)
	visual.set_meta(META, known)
	var node: Node3D = visual
	node.transform.basis = Basis(Vector3.UP, yaw) * visual.rest_basis
	ap.get_animation(ROLL).loop_mode = Animation.LOOP_NONE
	ap.speed_scale = ap.get_animation(ROLL).length / Moves.ROLL_SECONDS
	if back:
		ap.play_backwards(ROLL, BLEND_S if first else 0.0)
	else:
		ap.play(ROLL, BLEND_S if first else 0.0)
