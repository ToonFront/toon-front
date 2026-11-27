class_name Crouch
extends RefCounted
# Crouch (the brief's crouch spec; GAME_DESIGN 7.4 at integration). It rides the shared step (Moves.step), so
# the client's prediction and the server agree tick for tick; the state is Moves.crouch_ticks, saved and restored
# with the rest of the move state. One tick down or up a command: 0.2 s each way.
#
# Crouched, the head and chest hit boxes, the body capsule's top, aim_height and head_height are DROP_M lower (the
# same for both teams: bots and the aim assist aim at the crouched body), the camera CAMERA_DROP_M lower, and the
# move speed falls to SPEED. A cart seat adds its own drop to all but the capsule (SeatBoxes, scripts/moves/seat_boxes.gd;
# feature clips). Only on the ground: a jump or a roll stands you up, and so does a climb. The stand-up
# waits while the taller body would not fit (a shape query against the world, one tick of height at a time).
#
# DROP_M 0.8, not 0.75: the low wall (scenes/kit/low_wall.tscn) is 1.1 m; a standing eye (1.45 m) 15 m off sees
# over it at about 1.085 m where a crouched target stands. A head top of 1.834 m crouched by 0.75 is 1.084 m: 1 mm
# of margin. 0.8 gives 5 cm. The crouched capsule (1.0 m) still exceeds its two radii.
# SPEED 3.0 m/s: under half the run (6.5), so crouch is a stance, not a way to move, and a strafe crouched is slow
# enough that a held crouch never out-dodges a standing strafe; above a walk (no walk exists to compare).
# CAMERA_DROP_M 0.5: the crouched eye (0.95 m) sits under the crouched head top (1.03 m) and under a 1.1 m wall, so
# a body hidden behind low cover cannot see or shoot over it.

const DROP_M: float = 0.8
const SPEED: float = 3.0
const TICKS: int = 12
const CAMERA_DROP_M: float = 0.5

## The ceiling probe (one shape, reused: the queries run one after another)
static var _probe: CapsuleShape3D = null

## 0 standing .. 1 fully crouched (0 for a unit that never took a move step: bots)
static func amount_of(unit: BaseCharacter) -> float:
	if not unit.has_meta(Moves.META):
		return 0.0
	return float((unit.get_meta(Moves.META) as Moves).crouch_ticks) / TICKS

## One command's crouch: a tick toward down while `want`, else a tick up while the standing body fits (all or none:
## under a low ceiling the body stays down, it never half-stands into the slab). Sets the pose.
static func tick(unit: BaseCharacter, m: Moves, want: bool) -> void:
	want = want and unit.ride == null # feature clips: a cart seat takes no crouch (SeatBoxes lets a held one go on boarding)
	var before := m.crouch_ticks
	if want:
		if m.crouch_ticks == 0:
			capture(unit, m)
		m.crouch_ticks = mini(m.crouch_ticks + 1, TICKS)
		m.crouch_rising = false
	elif m.crouch_ticks > 0 and fits(unit, m, 0):
		m.crouch_ticks -= 1
		m.crouch_rising = m.crouch_ticks > 0
	else:
		m.crouch_rising = false
	if m.crouch_ticks != before:
		apply(unit, m)

## The snapshot pose ids, the same numbers as NetProtocol.POSE_* (the crouch suite checks they match). Not named from
## NetProtocol: this file is in the character chain (base_character -> ... -> Moves -> Crouch), and NetProtocol names
## the lanes' event codecs (PerkNet, RoleNet), whose chains reach bot.tscn: a load cycle on base_character.tscn.
const POSE_STAND: int = 0
const POSE_CROUCH: int = 1
const POSE_ROLL: int = 2
const POSE_MANTLE: int = 3

## A body drawn from snapshots (the client's view of the others): one tick toward the pose the server sent, so it
## moves at the rate the server's body did; no ceiling test (the server already made it)
static func ease_to(unit: BaseCharacter, pose: int) -> void:
	unit.set_meta(&"net_pose", pose) # feature clips2: the drawn roll and mantle read it (scripts/clips/roll_clips.gd)
	var m := Moves.of(unit)
	var before := m.crouch_ticks
	if pose == POSE_CROUCH:
		if m.crouch_ticks == 0:
			capture(unit, m)
		m.crouch_ticks = mini(m.crouch_ticks + 1, TICKS)
	elif m.crouch_ticks > 0:
		m.crouch_ticks -= 1
	if m.crouch_ticks != before:
		apply(unit, m)

## The wish velocity under the crouch's cap (run speed standing, SPEED fully crouched, a straight line between)
static func cap(m: Moves, wish: Vector3) -> Vector3:
	if m.crouch_ticks == 0:
		return wish
	return wish.limit_length(lerpf(BaseCharacter.RUN_SPEED, SPEED, float(m.crouch_ticks) / TICKS))

## The body's own horizontal speed under the same cap: with the wish alone, a turn as the crouch reaches full carries
## the old speed for a tick or two (per-axis grip; the crouch fuzz found 3.23 m/s fully crouched)
static func slow(unit: BaseCharacter, m: Moves) -> void:
	if m.crouch_ticks == 0:
		return
	var flat := cap(m, Vector3(unit.velocity.x, 0.0, unit.velocity.z))
	unit.velocity.x = flat.x
	unit.velocity.z = flat.z

## The pose the snapshot sends for this unit: crouched while going down, down, or held down by a ceiling
static func pose_of(m: Moves) -> int:
	if m.is_rolling():
		return POSE_ROLL
	if m.is_mantling():
		return POSE_MANTLE
	return POSE_CROUCH if m.crouch_ticks > 0 and not m.crouch_rising else POSE_STAND

## The standing pose, read while standing (fit_body may have changed it since the last crouch)
static func capture(unit: BaseCharacter, m: Moves) -> void:
	CrouchPose.ensure(unit) # the drawn crouch (scripts/moves/crouch_pose.gd), once per skinned model
	var body := unit.get_node("CollisionShape3D") as CollisionShape3D
	var pivot := unit.get("camera_pivot") as Node3D
	var seat: float = m.crouch_stand.get("seat", 0.0) # the seat drop the values below carry now (SeatBoxes): undone
	m.crouch_stand = {
		"head": (unit.hit_boxes.get_node("HeadHitBox") as Node3D).position.y + seat,
		"torso": (unit.hit_boxes.get_node("TorsoHitBox") as Node3D).position.y + seat,
		"cap": (body.shape as CapsuleShape3D).height, "aim": unit.aim_height + seat, "head_h": unit.head_height + seat,
		"pivot": pivot.position.y + seat if pivot else NAN, "seat": seat,
	}

## Sets the boxes, the capsule, the aim heights, the camera and `crouching` from crouch_ticks
static func apply(unit: BaseCharacter, m: Moves) -> void:
	var s := m.crouch_stand
	if s.is_empty():
		return
	var a := float(m.crouch_ticks) / TICKS
	var seat := SeatBoxes.drop_of(unit) # a cart seat lowers the body too (scripts/moves/seat_boxes.gd)
	s.seat = seat
	var d := DROP_M * a + seat
	(unit.hit_boxes.get_node("HeadHitBox") as Node3D).position.y = s.head - d
	(unit.hit_boxes.get_node("TorsoHitBox") as Node3D).position.y = s.torso - d
	var body := unit.get_node("CollisionShape3D") as CollisionShape3D
	var capsule := body.shape as CapsuleShape3D
	capsule.height = _height(s, capsule, m.crouch_ticks)
	body.position.y = capsule.height * 0.5
	unit.aim_height = s.aim - d
	unit.head_height = s.head_h - d
	var pivot := unit.get("camera_pivot") as Node3D
	if pivot and not is_nan(s.pivot):
		pivot.position.y = s.pivot - CAMERA_DROP_M * a - seat
	unit.crouching = a > 0.5

## Whether the body, `ticks` down (0: standing), fits where it stands: a probe 5 mm narrower than the capsule (a wall
## it leans on, at the 1 mm safe margin, does not count; a slab edge over any part of the body does) from just over
## the feet to that height's top
static func fits(unit: BaseCharacter, m: Moves, ticks: int) -> bool:
	if m.crouch_stand.is_empty():
		return true
	var body := unit.get_node("CollisionShape3D") as CollisionShape3D
	var capsule := body.shape as CapsuleShape3D
	var h := _height(m.crouch_stand, capsule, ticks)
	if _probe == null:
		_probe = CapsuleShape3D.new()
	_probe.radius = capsule.radius - 0.005
	_probe.height = maxf(h - 0.02, _probe.radius * 2.0)
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _probe
	query.transform = Transform3D(Basis.IDENTITY, unit.global_position + Vector3.UP * (h - _probe.height * 0.5))
	query.collision_mask = unit.collision_mask
	query.exclude = [unit.get_rid()]
	return unit.get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()

static func _height(s: Dictionary, capsule: CapsuleShape3D, ticks: int) -> float:
	return maxf(float(s.cap) - DROP_M * float(ticks) / TICKS, capsule.radius * 2.0 + 0.01)
