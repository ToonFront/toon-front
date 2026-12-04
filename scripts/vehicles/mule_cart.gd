class_name MuleCart
extends CharacterBody3D
# The mule cart (M13, GAME_DESIGN 10): the first ride. A driver and two who shoot; one a team on the Small ring.
#
# Why a kinematic body and not VehicleBody3D: the driver predicts its ride online and replays its unanswered commands
# when the server's answer differs (NET.md). That needs one body stepped alone, many times in one physics frame, the
# same way on both ends. A VehicleBody3D is a rigid body: only the physics server steps it, the whole world at once,
# once a frame. So the cart is a CharacterBody3D like a Trooper: `drive` is one step (a force curve for speed, a turn
# radius for steering, gravity, move_and_slide against the world), pure in its inputs, the same on the server, on the
# predicting client and in a headless sim. It cannot flip: its tilt is a spring toward the ground under the mule's
# feet and the wheels, and in the air it levels out (Rocket League's "stay upright").
#
# Seats: the riders are attachments, not bodies. A seated unit's step_movement (BaseCharacter) asks `carry` first: a
# passenger is held on its seat; the driver's walk wish becomes the throttle and the steer. The driver cannot fire
# (BaseCharacter.fire_weapon asks `blocks_fire`); the two passengers fight as they would on foot.
#
# Layers: the body is Environment (layer 1), like a wall: walkers bump into it and slide round, sight lines and rounds
# stop at it (cover), and it collides with the world and the other cart. It does not collide with units.

signal boarded(unit: BaseCharacter, seat: int)
signal left_seat(unit: BaseCharacter, seat: int)
signal wrecked_by(by: BaseCharacter)

const TUNING: CartTuning = preload("res://data/vehicles/mule_cart.tres")
const DRIVER: int = 0
const SEAT_COUNT: int = 3
## Where each rider stands, in the cart's frame (x right, -z forward toward the mule), at its feet: the driver on the
## front board, the two shooters in the bed behind
const SEAT_OFFSETS: Array[Vector3] = [Vector3(0.0, 0.95, 0.05), Vector3(-0.42, 0.85, 1.0), Vector3(0.42, 0.85, 1.0)]
## The body: a capsule lying along the cart from the mule's head to the cart's tail (4.6 x 1.36 m)
const BODY_RADIUS: float = 0.68
const BODY_LENGTH: float = 4.6
const BODY_CENTER := Vector3(0.0, 0.72, -0.6)
## Ground contacts for the tilt: the mule's feet in front, the wheels behind, half the track to each side
const CONTACT_FRONT_Z: float = -1.55
const CONTACT_BACK_Z: float = 0.85
const CONTACT_HALF_TRACK: float = 0.7
## USE reaches a cart this far from its middle (flat), and gets a rider off on this side first
const USE_REACH: float = 3.2
const DISMOUNT_SPOTS: Array[Vector3] = [Vector3(-1.6, 0.0, 0.6), Vector3(1.6, 0.0, 0.6), Vector3(0.0, 0.0, 2.7), Vector3(-1.6, 0.0, -1.2), Vector3(1.6, 0.0, -1.2), Vector3(0.0, 0.0, -3.85)]
const RIDER_RADIUS: float = 0.42
const RIDER_HEIGHT: float = 1.8
const KEYS_FULL: float = BaseCharacter.RUN_SPEED * 0.7071 # a diagonal key press still steers and drives fully
## The wall response (_wall_response): a hit at 60 deg or steeper is head-on and stops; a shallower one is a scrape
const HEAD_ON_SIN: float = 0.866
## A scrape turns the cart along the wall at this rate (rad/s): a 20 deg scrape lines up in about 0.1 s
const SCRAPE_TURN: float = 3.0

var tuning: CartTuning = TUNING
## The seats' offsets on this ride (SEAT_OFFSETS for the mule cart; the comeback wagon has 4)
var seat_offsets: Array[Vector3] = SEAT_OFFSETS
## BaseCharacter.Team (0 blue, 1 red)
var team: int = 0
## The cart's number on the wire (CartNet); a new one for every cart the depot makes
var cart_id: int = 0
## Signed speed along the heading, m/s (forward > 0)
var speed: float = 0.0
## The body's tilt (radians): nose up, left side up; and their rates (the spring's state)
var pitch: float = 0.0
var roll: float = 0.0
var pitch_rate: float = 0.0
var roll_rate: float = 0.0
var wrecked: bool = false
## BaseCharacter or null, by seat (DRIVER, then the two shooters)
var seats: Array = [null, null, null]
## Where the depot stood this cart (its way home when abandoned)
var pad: Transform3D = Transform3D.IDENTITY
## The physics frame of the last step (an empty cart is stepped by the depot once a frame)
var stepped_frame: int = -1
## Steps in a row in which a drive with no input changed nothing: CartDepot lets a parked cart sleep (lane botcost)
var still_steps: int = 0
## What the client draws (CartNet): an interpolated cart is placed, not stepped
var puppet: bool = false
## Seats bots are walking to (CartBot): seat -> [unit, match time the claim runs out]
var claims: Dictionary = {}
## A bot driver waits for its claimed riders until this match time
var depart_at: float = 0.0

var _look: Node3D = null
var _legs: Array[Node3D] = []
var _wheels: Array[Node3D] = []
var _mule: Node3D = null
var _gait: float = 0.0
var _rolled: float = 0.0

## A cart of a team. `look`: with its models (a server or a headless sim needs none)
static func create(cart_team: int, look: bool = true) -> MuleCart:
	var cart := MuleCart.new()
	cart.team = cart_team
	cart.name = "MuleCart%s" % ("Blue" if cart_team == 0 else "Red")
	var shape := CollisionShape3D.new()
	shape.name = "Body"
	shape.shape = body_shape()
	shape.transform = body_transform()
	cart.add_child(shape)
	if look:
		cart._build_look()
	return cart

static func body_shape() -> CapsuleShape3D:
	var capsule := CapsuleShape3D.new()
	capsule.radius = BODY_RADIUS
	capsule.height = BODY_LENGTH
	return capsule

## The capsule lies along z
static func body_transform() -> Transform3D:
	return Transform3D(Basis(Vector3.RIGHT, PI / 2.0), BODY_CENTER)

func _ready() -> void:
	collision_layer = 1
	collision_mask = 1
	floor_max_angle = deg_to_rad(tuning.floor_max_angle_deg)
	floor_snap_length = 0.45
	floor_constant_speed = true
	floor_block_on_wall = true
	safe_margin = 0.002
	add_to_group("mule_carts")

# ---- the step ------------------------------------------------------------------------------

## One physics tick of driving: throttle and steer in -1..1. Deterministic: the same state and inputs give the same
## cart on every end. Places the riders on their seats.
func drive(throttle: float, steer: float, delta: float) -> void:
	stepped_frame = Engine.get_physics_frames()
	var t := tuning
	throttle = clampf(throttle, -1.0, 1.0)
	steer = clampf(steer, -1.0, 1.0)
	var on_floor := is_on_floor()
	if wrecked:
		speed = 0.0
	elif throttle > 0.01:
		if speed < -0.01:
			speed = minf(0.0, speed + t.brake * delta)
		else:
			var target := t.max_speed * throttle
			if speed < target:
				speed = minf(target, speed + lerpf(t.accel_low, t.accel_high, clampf(speed / t.max_speed, 0.0, 1.0)) * delta)
			else:
				speed = maxf(target, speed - t.coast * delta)
	elif throttle < -0.01:
		if speed > 0.01:
			speed = maxf(0.0, speed - t.brake * delta)
		else:
			var back := -t.reverse_speed * -throttle
			speed = maxf(back, speed - t.reverse_accel * delta) if speed > back else minf(back, speed + t.coast * delta)
	else:
		speed = move_toward(speed, 0.0, t.coast * delta)
	# the turn: a radius that grows with speed once the sideways grip is used up; no turn standing still or in the air
	if on_floor and absf(speed) > 0.01 and absf(steer) > 0.01:
		rotation.y = wrapf(rotation.y - steer * speed / turn_radius(speed) * delta, -PI, PI)
	var heading := Vector3(-sin(rotation.y), 0.0, -cos(rotation.y))
	var fall := velocity.y if not on_floor else 0.0
	if not on_floor:
		fall -= t.gravity * delta
	velocity = Vector3(heading.x * speed, fall, heading.z * speed)
	move_and_slide()
	# a fall the ground or a prop stopped keeps no speed: pressed against a prop the cart can miss its floor for a
	# while, and gravity alone took the fall to 50 m/s with the cart standing on the ground (the upright fuzz, Fog Harbour)
	# (never above 0: a push out of another cart rose the body 0.95 m in a frame, and taking that real rise as the speed
	# sent a cart respawned onto the other team's parked cart up at 57 m/s, 112 m high: Cove, human seed 3)
	if velocity.y < 0.0:
		velocity.y = maxf(velocity.y, minf(get_real_velocity().y, 0.0))
	if is_on_wall():
		_wall_response(heading, delta)
	_tilt(delta, is_on_floor() and not wrecked)
	place_riders()

## A wall or ground too steep after the move (feature cartfog, 2026-11-24). A head-on hit (the drive meets the wall at
## HEAD_ON_SIN or steeper) takes the speed it stops. A scrape keeps the speed along the wall: on a clean slide the
## real velocity's part along the drive is speed * cos^2(angle), so the speed is cut only to that part over cos^2 (a
## clean scrape keeps all of it; a corner that stops the slide, or pushes the cart back out, keeps none), and the
## wall turns the cart along itself at SCRAPE_TURN. The old response cut the speed to that part every frame with the
## nose still in the wall (speed * cos^2 a frame, compounding): a 20 deg scrape crawled at about 1 m/s (cart_scrape)
## and the upright fuzz's Fog Harbour drives ended 6.4 m from their start.
func _wall_response(heading: Vector3, delta: float) -> void:
	var real := get_real_velocity()
	var sgn := signf(speed)
	var drive_dir := heading * sgn
	var onward := real.x * drive_dir.x + real.z * drive_dir.z # the real motion's part along the drive
	var n := get_wall_normal()
	n.y = 0.0
	var into := 1.0 # the sine of the angle the drive meets the wall at; a wall with no flat normal counts as head-on
	if n.length_squared() > 1e-4:
		into = -drive_dir.dot(n.normalized())
	if into >= HEAD_ON_SIN:
		if absf(onward) < absf(speed):
			speed = sgn * onward
	elif into > 0.0:
		var keep := maxf(0.0, onward) / (1.0 - into * into)
		if keep < absf(speed):
			speed = sgn * keep
		if onward > 0.05:
			var dir := Vector3(real.x, 0.0, real.z).normalized() * sgn
			rotation.y = rotate_toward(rotation.y, atan2(-dir.x, -dir.z), SCRAPE_TURN * delta)

## The full-lock radius at a speed: the tightest turn, opened up by speed^2 over the sideways grip
func turn_radius(at_speed: float) -> float:
	return maxf(tuning.min_radius, at_speed * at_speed / tuning.lateral_grip)

# The body leans toward the ground under its four contacts (the map's height function: the terrain, not the props;
# a contact hangs at most wheel_sag under the body, so a deck over the water tilts nothing). A contact stands at
# most as high as the steepest floor the cart drives on allows. In the air it levels out.
func _tilt(delta: float, grounded: bool) -> void:
	var want_pitch := 0.0
	var want_roll := 0.0
	if grounded:
		var def := MapRegistry.active()
		var b := Basis(Vector3.UP, rotation.y)
		var p := global_position
		var rise := tan(floor_max_angle)
		var h := []
		for c: Vector2 in [Vector2(-CONTACT_HALF_TRACK, CONTACT_FRONT_Z), Vector2(CONTACT_HALF_TRACK, CONTACT_FRONT_Z), Vector2(-CONTACT_HALF_TRACK, CONTACT_BACK_Z), Vector2(CONTACT_HALF_TRACK, CONTACT_BACK_Z)]:
			var at := p + b * Vector3(c.x, 0.0, c.y)
			h.append(clampf(def.height(at.x, at.z), p.y - tuning.wheel_sag, p.y + Vector2(c.x, c.y).length() * rise))
		var front: float = (h[0] + h[1]) * 0.5
		var back: float = (h[2] + h[3]) * 0.5
		var left: float = (h[0] + h[2]) * 0.5
		var right: float = (h[1] + h[3]) * 0.5
		want_pitch = atan2(front - back, CONTACT_BACK_Z - CONTACT_FRONT_Z)
		want_roll = atan2(left - right, CONTACT_HALF_TRACK * 2.0)
	var w := tuning.tilt_omega
	pitch_rate += (w * w * (want_pitch - pitch) - 2.0 * w * pitch_rate) * delta
	pitch += pitch_rate * delta
	roll_rate += (w * w * (want_roll - roll) - 2.0 * w * roll_rate) * delta
	roll += roll_rate * delta

## A drawn cart (CartNet's interpolated puppets) leans to the ground it is put on
func tilt_toward_ground(delta: float) -> void:
	_tilt(delta, not wrecked)

## Puts the cart somewhere at rest (a spawn, a test, a correction)
func reset_at(at: Vector3, yaw: float) -> void:
	global_position = at
	still_steps = 0
	rotation = Vector3(0.0, yaw, 0.0)
	velocity = Vector3.ZERO
	speed = 0.0
	pitch = 0.0
	roll = 0.0
	pitch_rate = 0.0
	roll_rate = 0.0
	place_riders()

# ---- seats ----------------------------------------------------------------------------------

func driver() -> BaseCharacter:
	var unit = seats[DRIVER]
	return unit if unit != null and is_instance_valid(unit) else null

func seat_of(unit: Node) -> int:
	return seats.find(unit)

func riders() -> Array:
	return seats.filter(func(u: Variant) -> bool: return u != null and is_instance_valid(u))

## The first free seat (the reins first), or -1
func free_seat() -> int:
	if wrecked:
		return -1
	for i in seats.size():
		if seats[i] == null:
			return i
	return -1

func seat_position(seat: int) -> Vector3:
	return global_transform * seat_offsets[seat]

## A seat for a bot on its way (CartBot): the first neither taken nor claimed (the reins first), or -1
func claim(unit: BaseCharacter, until: float, now: float) -> int:
	if wrecked:
		return -1
	for i in seats.size():
		var held: Array = claims.get(i, [])
		var claimed: bool = not held.is_empty() and is_instance_valid(held[0]) and held[0] != unit and float(held[1]) > now
		if seats[i] == null and not claimed:
			claims[i] = [unit, until]
			return i
	return -1

func release(unit: BaseCharacter) -> void:
	for i in claims.keys():
		if claims[i][0] == unit:
			claims.erase(i)

## Seats still claimed by bots on their way
func pending_claims(now: float) -> int:
	var n := 0
	for i in claims:
		if seats[i] == null and is_instance_valid(claims[i][0]) and float(claims[i][1]) > now:
			n += 1
	return n

## A passenger moves to the empty reins
func take_reins(unit: BaseCharacter) -> bool:
	var seat := seats.find(unit)
	if seat <= DRIVER or seats[DRIVER] != null:
		return false
	seats[seat] = null
	seats[DRIVER] = unit
	place_riders()
	return true

## Seats a unit (in `seat`, or the first free one). Returns the seat, or -1 when it cannot get on.
func board(unit: BaseCharacter, seat: int = -1) -> int:
	if wrecked or unit == null or unit.health_component.is_dead or unit.ride != null:
		return -1
	if seat < 0:
		seat = free_seat()
	if seat < 0 or seat >= seats.size() or seats[seat] != null:
		return -1
	seats[seat] = unit
	claims.erase(seat)
	unit.ride = self
	unit.velocity = Vector3.ZERO
	unit.global_position = seat_position(seat)
	boarded.emit(unit, seat)
	return seat

## Gets a rider off, onto free ground beside the cart (`thrown`: with a hop, as a keg throws it)
func leave(unit: BaseCharacter, thrown: bool = false) -> bool:
	var seat := seats.find(unit)
	if seat < 0:
		return false
	seats[seat] = null
	unit.ride = null
	if is_instance_valid(unit):
		unit.global_position = dismount_spot()
		unit.velocity = Vector3(0.0, BaseCharacter.JUMP_VELOCITY * 0.7, 0.0) if thrown and not unit.health_component.is_dead else Vector3.ZERO
	left_seat.emit(unit, seat)
	return true

## Free ground beside the cart for a rider to stand on: the first of the dismount spots where a standing unit fits
func dismount_spot() -> Vector3:
	var space := get_world_3d().direct_space_state
	var own: Array[RID] = [get_rid()]
	var capsule := CapsuleShape3D.new()
	capsule.radius = RIDER_RADIUS
	capsule.height = RIDER_HEIGHT
	for offset in DISMOUNT_SPOTS:
		var at := global_transform * offset
		var down := space.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3(0.0, 2.5, 0.0), at + Vector3(0.0, -3.0, 0.0), 1, own))
		if down.is_empty():
			continue
		var feet: Vector3 = down.position + Vector3(0.0, 0.05, 0.0)
		var q := PhysicsShapeQueryParameters3D.new()
		q.shape = capsule
		q.transform = Transform3D(Basis.IDENTITY, feet + Vector3(0.0, RIDER_HEIGHT * 0.5 + 0.02, 0.0))
		q.collision_mask = ShotSkin.unit_mask()
		if space.intersect_shape(q, 1).is_empty():
			return feet
	return seat_position(DRIVER) + Vector3(0.0, 0.3, 0.0)

## Holds the riders on their seats (after every step, and when the cart is put somewhere)
func place_riders() -> void:
	for i in seats.size():
		var unit = seats[i]
		if unit == null:
			continue
		if not is_instance_valid(unit):
			seats[i] = null
			continue
		unit.global_position = seat_position(i)
		unit.velocity = Vector3.ZERO

## BaseCharacter.step_movement asks here first. A seated unit does not walk: a passenger is held on its seat; the
## driver's walk wish, read in its own frame (its yaw), is the stick: forward and back is the throttle, the side the
## steer (keys give full; a stick by how far it is pushed). True: the unit is seated (its own step is skipped).
func carry(unit: BaseCharacter, wish: Vector3, delta: float) -> bool:
	var seat := seats.find(unit)
	if seat < 0:
		unit.ride = null
		return false
	unit._jump_buffer_timer = 0.0
	if seat == DRIVER and not puppet:
		var local := unit.transform.basis.inverse() * wish
		drive(clampf(-local.z / KEYS_FULL, -1.0, 1.0), clampf(local.x / KEYS_FULL, -1.0, 1.0), delta)
	else:
		unit.global_position = seat_position(seat)
		unit.velocity = Vector3.ZERO
	return true

## The driver's hands are on the reins
func blocks_fire(unit: BaseCharacter) -> bool:
	return seats.find(unit) == DRIVER

# ---- wreck ---------------------------------------------------------------------------------

## A keg (or a test) breaks the cart: it stops dead, its riders are thrown off; the depot clears it away
func wreck(by: BaseCharacter = null) -> void:
	if wrecked:
		return
	wrecked = true
	speed = 0.0
	velocity = Vector3(0.0, minf(velocity.y, 0.0), 0.0)
	for unit in riders():
		leave(unit, true)
	show_wreck()
	wrecked_by.emit(by)

## The broken look: tipped on its side, a wheel off (a client's puppet gets only this)
func show_wreck() -> void:
	wrecked = true
	speed = 0.0
	if _look:
		_look.rotation = Vector3(0.12, 0.0, 0.38)
		for wheel in _wheels.slice(1):
			wheel.visible = false

# ---- geometry questions (the depot, the kegs, the tests) ------------------------------------------

## The ends of the body's axis on the ground plane, in world space
func axis_ends() -> Array:
	var half := BODY_LENGTH * 0.5 - BODY_RADIUS
	var centre := global_transform * Vector3(BODY_CENTER.x, 0.0, BODY_CENTER.z)
	var along := global_transform.basis * Vector3(0.0, 0.0, half)
	return [centre - along, centre + along]

## How far a standing body of this radius at `point` reaches into the cart's footprint (0 when it is clear)
func overlap_depth(point: Vector3, radius: float) -> float:
	var ends := axis_ends()
	var a := Vector2(ends[0].x, ends[0].z)
	var b := Vector2(ends[1].x, ends[1].z)
	var p := Vector2(point.x, point.z)
	var ab := b - a
	var t := clampf((p - a).dot(ab) / maxf(1e-6, ab.length_squared()), 0.0, 1.0)
	return maxf(0.0, BODY_RADIUS + radius - p.distance_to(a + ab * t))

## A body boards from the cart's own floor: its feet at most this far above or below the cart's ground (a step, not
## a ledge, a roof or a cart in the air)
const REACH_UP_M: float = 2.0

## True when a body standing at `point` reaches the cart to board it: within `radius` of the footprint on the ground
## plane, and on the cart's floor (a bot boarded a cart 97 m above it and rode it out of the map: Cove, human seed 3)
func in_reach(point: Vector3, radius: float) -> bool:
	return absf(point.y - global_position.y) <= REACH_UP_M and overlap_depth(point, radius) > 0.0

## True when the body fits at this spot (nothing of the world in it, this cart aside)
func fits_at(at: Vector3, yaw: float) -> bool:
	var own: Array[RID] = [get_rid()]
	return footprint_free(get_world_3d(), at, yaw, own)

static func footprint_free(world: World3D, at: Vector3, yaw: float, exclude: Array[RID] = []) -> bool:
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = body_shape()
	q.transform = Transform3D(Basis(Vector3.UP, yaw), at + Vector3(0.0, 0.08, 0.0)) * body_transform()
	q.collision_mask = ShotSkin.unit_mask()
	q.exclude = exclude
	return world.direct_space_state.intersect_shape(q, 1).is_empty()

# ---- the look: a chunky mule and cart (tools/world_kit/vehicles.py), animated in code -------------------------

const MODELS := "res://assets/vehicles/"
const LEG_HIPS: Array[Vector3] = [Vector3(-0.22, 1.02, -1.25), Vector3(0.22, 1.02, -1.25), Vector3(-0.22, 1.02, -2.05), Vector3(0.22, 1.02, -2.05)]
const WHEEL_AT: Array[Vector3] = [Vector3(-0.78, 0.48, 0.85), Vector3(0.78, 0.48, 0.85)]
const WHEEL_RADIUS: float = 0.48

func _build_look() -> void:
	_look = Node3D.new()
	_look.name = "Look"
	add_child(_look)
	_mule = Node3D.new()
	_mule.name = "Mule"
	_look.add_child(_mule)
	var hero_mule := HeroRide.mule(team) # the faction's hero mule, one file with its four legs (HeroRide), else the stand-ins
	if hero_mule:
		_mule.add_child(hero_mule)
		_legs.append_array(HeroRide.legs(hero_mule, team))
	else:
		_mule.add_child(_model("mule_body", Vector3(0.6, 0.7, 1.4), Vector3(0.0, 1.25, -1.65)))
		for hip in LEG_HIPS:
			var leg := Node3D.new()
			leg.position = hip
			leg.add_child(_model("mule_leg", Vector3(0.16, 1.0, 0.16), Vector3(0.0, -0.5, 0.0)))
			_mule.add_child(leg)
			_legs.append(leg)
	_look.add_child(_model("cart_body_blue" if team == 0 else "cart_body_red", Vector3(1.4, 0.7, 2.0), Vector3(0.0, 0.8, 0.6), HeroRide.path(team, "cart")))
	for at in WHEEL_AT:
		var wheel := Node3D.new()
		wheel.position = at
		wheel.add_child(_model("cart_wheel", Vector3(0.1, 0.96, 0.96), Vector3.ZERO, HeroRide.path(team, "wheel")))
		_look.add_child(wheel)
		_wheels.append(wheel)
	HeroRide.hitch(_look, _mule, hero_mule)
	ToonKit.restyle(_look)

# A model from the kit (or the hero file `hero`, when given), or a plain block of the given size where it is not built
# (its offset is where the block sits)
func _model(file: String, block: Vector3, block_at: Vector3, hero: String = "") -> Node3D:
	var path := hero if hero != "" else MODELS + file + ".glb"
	if ResourceLoader.exists(path):
		var scene := load(path) as PackedScene
		if scene:
			return scene.instantiate() as Node3D
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = block
	mesh.mesh = box
	mesh.position = block_at
	mesh.material_override = ToonKit.flat(Color(0.48, 0.29, 0.16))
	return mesh

func _process(delta: float) -> void:
	if _look == null:
		return
	if not wrecked:
		_look.rotation = Vector3(pitch, 0.0, -roll)
	# the mule's walk: a bob and a leg swing that follow the ground speed; the wheels roll with it
	var pace := clampf(absf(speed) / 3.0, 0.0, 1.0)
	_gait += delta * (2.0 + absf(speed) * 1.1) * (1.0 if pace > 0.02 else 0.0)
	var swing := sin(_gait * TAU * 0.5) * 0.55 * pace
	for i in _legs.size():
		_legs[i].rotation.x = swing * (1.0 if i in [0, 3] else -1.0)
	_mule.position.y = absf(sin(_gait * TAU * 0.5)) * 0.06 * pace
	_rolled += speed * delta / WHEEL_RADIUS
	for wheel in _wheels:
		wheel.rotation.x = -_rolled
