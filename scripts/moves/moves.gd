class_name Moves
extends RefCounted
# The moves past run and jump (GAME_DESIGN 7.4): the dodge roll and the auto-mantle. One step a command, in place of
# BaseCharacter.step_movement, run alike by the client's prediction and by the server (NetSim._move) and offline by
# Player. Bots keep step_movement: they never roll, and their navigation mesh routes them round ledges.
# The clock is the command: every count is in ticks, so the two ends of a connection agree tick for tick, and the
# client keeps a copy of this state with each predicted command (save / restore) to replay from it.
#
# Roll: 3.5 m in 0.4 s on flat ground, from the ground only, in the move direction at the press (else forward), fixed
# for its length; the speed falls from 11.0 to 6.5 m/s, so it ends at run speed and carries nothing past the cap.
# Cooldown 5 s from the press. No invulnerability and the same hit boxes; no firing (blocks_fire, read where a
# round is taken: NetSim.step, Player.attempt_shoot) and no jump during it.
# Mantle: pushing into a wall on the ground, within MANTLE_PUSH_DEG of its normal, for MANTLE_PUSH_TICKS, climbs a
# ledge whose top is at most 1.2 m above the feet when the body fits on it and above it. 0.35 s, no firing.

const META := &"moves"

const ROLL_DISTANCE_M: float = 3.5
const ROLL_SECONDS: float = 0.4
const ROLL_COOLDOWN_S: float = 5.0
## The roll's speed at its last tick: run speed, so a roll never hands on more than a run
const ROLL_END_SPEED: float = BaseCharacter.RUN_SPEED
## The speed at its first tick, so that the mean is ROLL_DISTANCE_M / ROLL_SECONDS (a straight fall in between)
const ROLL_START_SPEED: float = 2.0 * ROLL_DISTANCE_M / ROLL_SECONDS - ROLL_END_SPEED

const MANTLE_MAX_M: float = 1.2
## Lower than this is a bump the capsule rides over, not a ledge
const MANTLE_MIN_M: float = 0.05
const MANTLE_SECONDS: float = 0.35
## A push this many ticks long climbs (67 ms): a bump while turning at cover does not
const MANTLE_PUSH_TICKS: int = 4
## How far off the wall's normal the push may point and still climb: a strafe along cover never does
const MANTLE_PUSH_DEG: float = 40.0
## A stick resting near its middle does not climb (metres a second of wished speed)
const MANTLE_MIN_WISH: float = 1.0
## How far past the wall's face the body stands on the ledge
const MANTLE_OVER_M: float = 0.1

var roll_left: int = 0 # ticks of the roll still to run
var roll_cooldown: int = 0 # ticks until a roll may start again
var roll_dir: Vector3 = Vector3.ZERO
var mantle_left: int = 0
var mantle_from: Vector3 = Vector3.ZERO
var mantle_to: Vector3 = Vector3.ZERO
var push_ticks: int = 0
## Crouch (scripts/moves/crouch.gd): 0 standing .. Crouch.TICKS fully down; whether the last change was up (the
## snapshot shows a rising body as standing); the standing pose, read when a crouch starts
var crouch_ticks: int = 0
var crouch_rising: bool = false
var crouch_stand: Dictionary = {}
var _unit: BaseCharacter = null
## Rolls and mantles started so far (the checks read them)
var rolls: int = 0
var mantles: int = 0

## The move state of `unit`, made on first use (and cleared on every respawn)
static func of(unit: BaseCharacter) -> Moves:
	if unit.has_meta(META):
		return unit.get_meta(META)
	var m := Moves.new()
	m._unit = unit
	unit.set_meta(META, m)
	unit.respawned.connect(m.clear)
	return m

static func ticks(seconds: float) -> int:
	return roundi(seconds * Engine.physics_ticks_per_second)

## One command's locomotion. `wish`: the horizontal velocity the input asks for (world space), as step_movement takes
## it. `roll`: the roll was pressed in this command. `crouch`: crouch is held in this command.
static func step(unit: BaseCharacter, wish: Vector3, delta: float, roll: bool, crouch: bool = false) -> void:
	var m := of(unit)
	if m.roll_cooldown > 0:
		m.roll_cooldown -= 1
	var starts_roll := roll and m.can_roll(unit)
	# crouch first, so a roll or a climb stands the body up from its first tick; only on the ground (a jump stands up)
	Crouch.tick(unit, m, crouch and not starts_roll and not m.busy() and unit._jump_buffer_timer <= 0.0 \
		and (unit.is_on_floor() or unit._coyote_timer > 0.0))
	wish = Crouch.cap(m, wish)
	Crouch.slow(unit, m)
	if m.mantle_left > 0:
		m._mantle_tick(unit, delta)
		return
	if starts_roll:
		m._start_roll(unit, wish)
	if m.roll_left > 0:
		m._roll_tick(unit, delta)
		return
	var landing := not unit.is_on_floor()
	var from := unit.global_position
	var top := maxf(Vector2(unit.velocity.x, unit.velocity.z).length(), Vector2(wish.x, wish.z).length())
	unit.step_movement(wish, delta)
	if landing and unit.is_on_floor():
		_no_landing_pop(unit, from, top * delta)
	m._try_mantle(unit, wish)

# A fall that lands on a box edge or a slope: move_and_slide slides the rest of the fall along the tilted contact in
# the body's own direction, a sideways pop of a few cm in one tick (the crouch fuzz found 7.4 m/s at 6.05 m/s velocity).
# The landing tick moves the body no further across the ground than its own speed allows; the excess goes back by a
# collision-checked move, so it never sinks into the edge.
static func _no_landing_pop(unit: BaseCharacter, from: Vector3, most: float) -> void:
	var moved := unit.global_position - from
	moved.y = 0.0
	var excess := moved.length() - most
	if excess > 0.0001:
		unit.move_and_collide(-moved.normalized() * excess)

func can_roll(unit: BaseCharacter) -> bool:
	# a roll stands the body up, so a crouched body rolls only where it could stand (not under a low ceiling)
	return roll_left == 0 and mantle_left == 0 and roll_cooldown == 0 and not unit.health_component.is_dead \
		and (unit.is_on_floor() or unit._coyote_timer > 0.0) and (crouch_ticks == 0 or Crouch.fits(unit, self, 0))

func is_rolling() -> bool:
	return roll_left > 0

func is_mantling() -> bool:
	return mantle_left > 0

## A new life starts with no roll, no mantle, no cooldown, and standing
func clear() -> void:
	roll_left = 0
	roll_cooldown = 0
	mantle_left = 0
	push_ticks = 0
	_set_crouch(0, false)

## The state the client keeps with each predicted command, to replay from it after a correction
func save() -> Dictionary:
	return {"roll_left": roll_left, "roll_cooldown": roll_cooldown, "roll_dir": roll_dir, "mantle_left": mantle_left,
		"mantle_from": mantle_from, "mantle_to": mantle_to, "push_ticks": push_ticks, "crouch_ticks": crouch_ticks,
		"crouch_rising": crouch_rising}

func restore(state: Dictionary) -> void:
	if state.is_empty():
		return
	roll_left = state.roll_left
	roll_cooldown = state.roll_cooldown
	roll_dir = state.roll_dir
	mantle_left = state.mantle_left
	mantle_from = state.mantle_from
	mantle_to = state.mantle_to
	push_ticks = state.push_ticks
	_set_crouch(state.get("crouch_ticks", 0), state.get("crouch_rising", false))

func _set_crouch(ticks: int, rising: bool) -> void:
	crouch_rising = rising
	if ticks == crouch_ticks:
		return
	crouch_ticks = ticks
	if _unit != null and is_instance_valid(_unit):
		Crouch.apply(_unit, self)

# ---- roll --------------------------------------------------------------------------------

func _start_roll(unit: BaseCharacter, wish: Vector3) -> void:
	var flat := Vector3(wish.x, 0.0, wish.z)
	if flat.length_squared() < 0.0001:
		flat = -unit.global_transform.basis.z
		flat.y = 0.0
	roll_dir = flat.normalized()
	roll_left = ticks(ROLL_SECONDS)
	roll_cooldown = ticks(ROLL_COOLDOWN_S)
	push_ticks = 0
	rolls += 1

## The roll's speed at tick `i` of `n` (the middle of the tick, so the ticks add up to the distance exactly)
static func roll_speed(i: int, n: int) -> float:
	return lerpf(ROLL_START_SPEED, ROLL_END_SPEED, (i + 0.5) / n)

func _roll_tick(unit: BaseCharacter, delta: float) -> void:
	var n := ticks(ROLL_SECONDS)
	var speed := roll_speed(n - roll_left, n)
	unit._jump_buffer_timer = 0.0 # no jump out of a roll
	unit.velocity.x = roll_dir.x * speed
	unit.velocity.z = roll_dir.z * speed
	unit.step_movement(roll_dir * speed, delta) # gravity, the floor and walls; the grip has nothing to change
	roll_left -= 1
	if roll_left == 0:
		# a roll that ran under a low ceiling ends still crouched: it carries no more than the crouch's speed
		var flat := Crouch.cap(self, Vector3(unit.velocity.x, 0.0, unit.velocity.z).limit_length(ROLL_END_SPEED))
		unit.velocity.x = flat.x
		unit.velocity.z = flat.z

## No round leaves while the body rolls or climbs. A tick takes its round before its move, so the press tick may still
## fire and so may the first tick after the move ends. Bots never roll: a unit with no move state is never blocked.
static func blocks_fire(unit: BaseCharacter) -> bool:
	return unit.has_meta(META) and (unit.get_meta(META) as Moves).busy()

func busy() -> bool:
	return roll_left > 0 or mantle_left > 0

# ---- mantle ------------------------------------------------------------------------------

func _try_mantle(unit: BaseCharacter, wish: Vector3) -> void:
	var flat := Vector3(wish.x, 0.0, wish.z)
	if not unit.is_on_floor() or not unit.is_on_wall() or flat.length() < MANTLE_MIN_WISH:
		push_ticks = 0
		return
	var normal := unit.get_wall_normal()
	normal.y = 0.0
	if normal.length_squared() < 0.25:
		push_ticks = 0
		return
	var into := -normal.normalized()
	if flat.normalized().dot(into) < cos(deg_to_rad(MANTLE_PUSH_DEG)):
		push_ticks = 0
		return
	push_ticks += 1
	if push_ticks < MANTLE_PUSH_TICKS:
		return
	var top := ledge(unit, into)
	if not top.is_finite():
		return
	mantle_from = unit.global_position
	mantle_to = top
	mantle_left = ticks(MANTLE_SECONDS)
	push_ticks = 0
	mantles += 1
	unit.velocity = Vector3.ZERO
	unit._jump_buffer_timer = 0.0

## Where the feet stand on the ledge in front of `unit` (going `into`), or Vector3.INF when there is none to climb:
## a walkable top MANTLE_MIN_M to MANTLE_MAX_M above the feet, room for the body on it, and room to rise above the
## feet to it
static func ledge(unit: BaseCharacter, into: Vector3) -> Vector3:
	var body := unit.get_node_or_null("CollisionShape3D") as CollisionShape3D
	var capsule := body.shape as CapsuleShape3D if body else null
	if capsule == null:
		return Vector3.INF
	var space := unit.get_world_3d().direct_space_state
	var feet := unit.global_position
	var probe := feet + into * (2.0 * capsule.radius + MANTLE_OVER_M)
	var down := PhysicsRayQueryParameters3D.create(probe + Vector3.UP * (MANTLE_MAX_M + 0.02), probe + Vector3.UP * MANTLE_MIN_M, unit.collision_mask)
	down.exclude = [unit.get_rid()]
	var hit := space.intersect_ray(down)
	if hit.is_empty() or (hit.normal as Vector3).y < cos(unit.floor_max_angle):
		return Vector3.INF
	var top := Vector3(probe.x, (hit.position as Vector3).y + 0.01, probe.z)
	if not _fits(unit, capsule, body.position, top) or not _fits(unit, capsule, body.position, Vector3(feet.x, top.y, feet.z)):
		return Vector3.INF
	return top

static func _fits(unit: BaseCharacter, capsule: CapsuleShape3D, offset: Vector3, feet: Vector3) -> bool:
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = capsule
	query.transform = Transform3D(Basis.IDENTITY, feet + offset + Vector3.UP * 0.02)
	query.collision_mask = unit.collision_mask
	query.exclude = [unit.get_rid()]
	return unit.get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()

# Rise first (most of it in the first 60 %), then over the edge (the last 60 %)
func _mantle_tick(unit: BaseCharacter, delta: float) -> void:
	var n := ticks(MANTLE_SECONDS)
	var t := float(n - mantle_left + 1) / n
	var rise := smoothstep(0.0, 0.6, t)
	var over := smoothstep(0.4, 1.0, t)
	var before := unit.global_position
	unit.global_position = Vector3(lerpf(mantle_from.x, mantle_to.x, over), lerpf(mantle_from.y, mantle_to.y, rise), lerpf(mantle_from.z, mantle_to.z, over))
	unit.velocity = (unit.global_position - before) / delta
	unit._jump_buffer_timer = 0.0
	mantle_left -= 1
	if mantle_left == 0:
		unit.velocity = Vector3.ZERO
		unit.apply_floor_snap()
		unit._was_on_floor = true
		unit._coyote_timer = BaseCharacter.COYOTE_TIME
