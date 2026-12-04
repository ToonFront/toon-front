class_name CartDepot
extends Node
# The mule carts and keg mines of a match (M13, GAME_DESIGN 10): one cart a team on the Small ring, placed (never
# dropped) on a pad at the team's camp; after a wreck the next one comes respawn_seconds later, at a side flag the
# team holds (the one nearest its camp) or else at the camp. An empty cart left in the field goes home by itself.
# The counter on foot is the keg mine (keg_mine.gd); until the Sapper (feature roles) carries kegs, each camp has a
# pickup: USE takes one keg, USE away from a cart places it.
#
# USE (the F key; NetCmd.USE online) does one thing, the first that applies: get off the cart; get on your team's cart
# within reach (the reins first); take a keg at your camp's pickup; place the keg you carry.
#
# Offline and on the server the depot makes the carts and steps an empty cart once a tick (a driven cart is stepped
# by its driver: the bot, the player's keys, or the human's commands on the server). A client makes none: CartNet
# mirrors the server's carts.
# Player and BotBrain call in here from their scenes' scripts, so this file (and what it names) stays clear of the
# classes that preload character scenes (GameManager, the net nodes): typed references to them would close a load
# cycle at engine start. The match's GameManager is held untyped.

## CartBot, loaded at run time: it names BotBrain, whose chain reaches GameManager (the load cycle above)
const CART_BOT := "res://scripts/vehicles/cart_bot.gd"
const PICKUP_REACH: float = 2.4
## A unit gets on a cart whose body axis is this close (flat)
const BOARD_REACH: float = 2.4
## A flag off the middle line by more than this is a side flag (A and C)
const SIDE_FLAG_MIN_X: float = 5.0
## Active keg mines a team may have; the oldest goes when one more is placed
const KEG_LIMIT: int = 3

## GameManager.NetRole, by value (see the note above)
const ROLE_OFFLINE: int = 0
const ROLE_SERVER: int = 1
const ROLE_CLIENT: int = 2

static var current: CartDepot = null


static func _static_init() -> void: # the character chain calls the cart through RideHooks (scripts/vehicles/ride_hooks.gd)
	RideHooks.use = func(unit: BaseCharacter) -> String: return CartDepot.use(unit)
	RideHooks.bot_think = func(brain: BotBrain, seen: BaseCharacter, delta: float) -> bool: return CartBot.think(brain, seen, delta)
	RideHooks.bot_forget = func(brain: BotBrain) -> void: CartBot.forget(brain)

var tuning: CartTuning = MuleCart.TUNING
## The match's GameManager (untyped: see above)
var gm: Node = null
var role: int = ROLE_OFFLINE
var carts: Array[MuleCart] = []
## Set up: pads found, carts made (a check waits for it)
var ready_for_play: bool = false

var _pads: Dictionary = {} # team -> Transform3D (the camp pad)
var _flag_pads: Dictionary = {} # "point_id/team" -> Transform3D
var _pickups: Array[Vector3] = [Vector3.INF, Vector3.INF]
var _respawn_at: Dictionary = {} # team -> match time the next cart comes
var _clear_at: Dictionary = {} # wrecked cart -> match time it is cleared away
var _away: Dictionary = {} # empty cart off its pad -> seconds
var _kegs: Dictionary = {} # unit -> kegs carried
var _next_id: int = 0
var _prompt: Label = null

static func attach(main: Node) -> CartDepot:
	var depot := CartDepot.new()
	depot.name = "CartDepot"
	main.add_child(depot)
	return depot

## The depot of the match being played, or null (a bare test world has none)
static func of(_from: Node = null) -> CartDepot:
	return current if current != null and is_instance_valid(current) and current.is_inside_tree() else null

func _enter_tree() -> void:
	current = self

func _exit_tree() -> void:
	if current == self:
		current = null

func _ready() -> void:
	gm = get_parent().get_node_or_null("GameManager")
	_setup.call_deferred() # after GameManager.start_match (deferred too): the map has placed its flags and camps

func _setup() -> void:
	await get_tree().physics_frame # the map's colliders are in the physics space
	if not is_inside_tree():
		return
	role = int(gm.net_role) if gm else ROLE_OFFLINE
	_find_pads()
	for team in [0, 1]:
		_pickups[team] = (_pads[team] as Transform3D) * Vector3(-2.6, 0.0, 1.2)
		add_child(KegMine.pickup_prop(_pickups[team], role == ROLE_SERVER))
	if role != ROLE_CLIENT:
		for team in [0, 1]:
			spawn(team, _pads[team])
		if gm:
			gm.unit_killed.connect(_on_unit_killed)
	if role != ROLE_SERVER:
		_make_prompt()
	ready_for_play = true

# ---- the carts --------------------------------------------------------------------------------

func cart_of_team(team: int) -> MuleCart:
	for cart in carts:
		if is_instance_valid(cart) and cart.team == team and not cart.is_queued_for_deletion():
			return cart
	return null

func cart_by_id(id: int) -> MuleCart:
	for cart in carts:
		if is_instance_valid(cart) and cart.cart_id == id:
			return cart
	return null

## A new cart of a team on a pad (a client's puppet carts come through `adopt`)
func spawn(team: int, at: Transform3D) -> MuleCart:
	var cart := MuleCart.create(team, role != ROLE_SERVER)
	cart.cart_id = _next_id
	_next_id = (_next_id + 1) % 250
	cart.pad = at
	adopt(cart)
	cart.reset_at(at.origin, at.basis.get_euler().y)
	return cart

## No rides and no kegs from now on in this match: a check of the map's own geometry (static_lint) probes the
## Environment layer, where a parked cart reads as a wall with navmesh under it
func clear() -> void:
	process_mode = Node.PROCESS_MODE_DISABLED
	for cart in carts.duplicate():
		remove(cart)
	for keg in get_tree().get_nodes_in_group("keg_mines"):
		keg.queue_free()

func adopt(cart: MuleCart) -> void:
	add_child(cart)
	carts.append(cart)
	cart.wrecked_by.connect(func(_by: BaseCharacter) -> void: _on_wrecked(cart))

func _on_wrecked(cart: MuleCart) -> void:
	if role == ROLE_CLIENT or gm == null:
		return
	_clear_at[cart] = gm.match_time + tuning.wreck_seconds
	_respawn_at[cart.team] = gm.match_time + tuning.respawn_seconds

func remove(cart: MuleCart) -> void:
	for unit in cart.riders():
		cart.leave(unit)
	carts.erase(cart)
	_clear_at.erase(cart)
	_away.erase(cart)
	cart.queue_free()

func _physics_process(delta: float) -> void:
	if role == ROLE_CLIENT or gm == null or not ready_for_play:
		return
	var now: float = gm.match_time
	for cart in carts.duplicate():
		if not is_instance_valid(cart):
			carts.erase(cart)
			continue
		if cart.driver() == null and cart.stepped_frame != Engine.get_physics_frames():
			_idle_drive(cart, delta)
		if cart.wrecked:
			if now >= _clear_at.get(cart, INF):
				remove(cart)
			continue
		if cart.riders().is_empty() and cart.global_position.distance_to(cart.pad.origin) > 3.0:
			_away[cart] = _away.get(cart, 0.0) + delta
			if _away[cart] >= tuning.abandon_seconds:
				_respawn_at[cart.team] = now + tuning.respawn_seconds
				remove(cart)
		else:
			_away.erase(cart)
	if gm.is_game_over:
		return
	for team: int in _respawn_at.keys():
		if now >= _respawn_at[team] and cart_of_team(team) == null:
			var pad: Variant = _free_pad(team)
			if pad == null: # both pads taken (the other team's cart parked there): try again in a second
				_respawn_at[team] = now + 1.0
				continue
			_respawn_at.erase(team)
			spawn(team, pad as Transform3D)

# A parked cart sleeps (lane botcost): nobody aboard, no speed, on the ground, its tilt at rest for SLEEP_AFTER steps.
# Its drive moved nothing and cost a body move and four height samples a step. It is awake in the same step as a
# mount, a push (any speed or velocity) or a reset, and a sleeping cart still drives every SLEEP_CHECK-th step, so
# ground that goes from under it, or a body put into it, wakes it. Counted in the cart's own steps: no clock.
const SLEEP_AFTER := 30
const SLEEP_CHECK := 8
const SLEEP_TILT_RATE := 0.0001 # rad/s: under this the tilt spring has landed

func _idle_drive(cart: MuleCart, delta: float) -> void:
	var parked := cart.riders().is_empty() and cart.speed == 0.0 and cart.velocity == Vector3.ZERO
	if parked and cart.still_steps >= SLEEP_AFTER and cart.still_steps % SLEEP_CHECK != 0:
		cart.still_steps += 1
		return
	var at := cart.global_position
	cart.drive(0.0, 0.0, delta)
	if (parked and cart.global_position == at and cart.speed == 0.0 and cart.is_on_floor()
			and absf(cart.pitch_rate) < SLEEP_TILT_RATE and absf(cart.roll_rate) < SLEEP_TILT_RATE):
		cart.still_steps += 1
	else:
		cart.still_steps = 0

## The respawn pad when nothing stands on it, else the camp's pad, else null. A cart put into another cart is pushed
## out of it in one frame, up: the Cove's red cart, respawned at a side flag where the blue cart stood parked, flew.
func _free_pad(team: int) -> Variant:
	for xf: Transform3D in [respawn_pad(team), camp_pad(team)]:
		if MuleCart.footprint_free(get_viewport().world_3d, xf.origin, xf.basis.get_euler().y):
			return xf
	return null

## Where the next cart of a team comes: a side flag it holds (the one nearest its camp), or its camp
func respawn_pad(team: int) -> Transform3D:
	var best: Transform3D = _pads[team]
	var best_d := INF
	var mine := CapturePoint.owner_for_team(team as BaseCharacter.Team)
	var camp: Vector3 = (_pads[team] as Transform3D).origin
	for f in flags_in_order(get_tree()):
		var flag := f as CapturePoint
		var key := "%s/%d" % [flag.point_id, team]
		if flag.current_owner != mine or not _flag_pads.has(key):
			continue
		var d := flag.global_position.distance_to(camp)
		if d < best_d:
			best_d = d
			best = _flag_pads[key]
	return best

func camp_pad(team: int) -> Transform3D:
	return _pads.get(team, Transform3D.IDENTITY)

# ---- pads: placed where nothing stands, nobody spawns and no test stands -------------------------------
# Blue's pads are searched; red's are their mirror images (x -> -x), so the two sides stay fair.

func _find_pads() -> void:
	var def := MapRegistry.active()
	var base: Vector3 = gm.base_position(BaseCharacter.Team.BLUE) if gm else def.blue_camp
	var toward := 1.0 # blue looks east
	var camp_pad := Transform3D.IDENTITY
	var found := false
	for d: float in [4.0, 0.0, 8.0, -4.0, 12.0, 16.0]:
		for s: float in [11.0, -11.0, 14.0, -14.0, 9.5, -9.5, 17.0, -17.0]:
			var at := Vector3(base.x + d * toward, 0.0, base.z + s)
			var pad := _pad_at(at, -PI / 2.0, base)
			if pad != Transform3D.IDENTITY and _flat(at, base) <= CAMP_REACH and _off_rings(pad):
				camp_pad = pad
				found = true
				break
		if found:
			break
	if not found: # cover too near each spot above (_way_round): the free ground nearest the camp, facing the enemy first
		for at in _ground_by(base, CAMP_REACH):
			for yaw: float in [-PI / 2.0, PI, 0.0]:
				camp_pad = _pad_at(at, yaw, base)
				found = camp_pad != Transform3D.IDENTITY and _off_rings(camp_pad)
				if found:
					break
			if found:
				break
	if not found: # no free ground by the camp: on the camp itself, facing the enemy
		camp_pad = Transform3D(Basis(Vector3.UP, -PI / 2.0), base + Vector3(6.0, 0.0, 0.0))
	_pads[0] = camp_pad
	_pads[1] = _mirror(camp_pad)
	var flags := flags_in_order(get_tree())
	for f in flags:
		var flag := f as CapturePoint
		if absf(flag.global_position.x) <= SIDE_FLAG_MIN_X:
			continue
		var twin: CapturePoint = null
		for g in flags:
			if absf((g as CapturePoint).global_position.x + flag.global_position.x) < 0.5 and g != flag:
				twin = g
		var to_camp := Vector3(base.x - flag.global_position.x, 0.0, base.z - flag.global_position.z).normalized()
		var pad := Transform3D.IDENTITY
		var tries: Array[Vector2] = [] # (r, turn): the camp side first; wider turns and a nearer ring when cover is too near
		for turns: Array in [[0.0, 0.45, -0.45, 0.9, -0.9, 1.35, -1.35], [1.8, -1.8, 2.25, -2.25]]:
			for r: float in [11.0, 13.0, 15.0, 9.0]:
				for a: float in turns:
					tries.append(Vector2(r, a))
		for t in tries:
			var dir := to_camp.rotated(Vector3.UP, t.y)
			var at := flag.global_position + dir * t.x
			# facing away from the camp: the way to the fight
			var try_pad := _pad_at(at, atan2(dir.x, dir.z), base)
			if try_pad != Transform3D.IDENTITY and _apart(try_pad, twin != null):
				pad = try_pad
				break
		if pad == Transform3D.IDENTITY: # every listed spot refused (Fog Harbour: the one free spot by charlie is its twin's)
			pad = _flag_ground(flag, twin != null, base)
		if pad == Transform3D.IDENTITY:
			continue
		_flag_pads["%s/0" % flag.point_id] = pad
		if twin:
			_flag_pads["%s/1" % twin.point_id] = _mirror(pad)

## The free ground FLAG_GROUND_MIN..FLAG_GROUND_MAX m from a side flag, nearest first, facing the flag, then side-on
func _flag_ground(flag: CapturePoint, mirrored: bool, base: Vector3) -> Transform3D:
	var centre := flag.global_position
	for at in _ground_by(centre, FLAG_GROUND_MAX):
		if _flat(at, centre) < FLAG_GROUND_MIN:
			continue
		var face := atan2(at.x - centre.x, at.z - centre.z)
		for yaw: float in [face, face + PI / 2.0, face - PI / 2.0]:
			var pad := _pad_at(at, yaw, base)
			if pad != Transform3D.IDENTITY and _apart(pad, mirrored):
				return pad
	return Transform3D.IDENTITY

## A cart parked here stands out of every capture ring (each flag, each of the map's hill spots): a parked cart on an
## objective is cover on it (the Arena's free ground nearest the camp lay in the hill's first ring, (+-5, -5))
func _off_rings(pad: Transform3D) -> bool:
	var rings: Array = flags_in_order(get_tree()).map(func(f: Node) -> Vector3: return (f as Node3D).global_position)
	var spots: Variant = MapRegistry.active().get("hill_spots")
	if spots is Array:
		rings.append_array(spots)
	var along := pad.basis * Vector3(0.0, 0.0, MuleCart.BODY_LENGTH * 0.5 - MuleCart.BODY_RADIUS)
	var centre := pad * Vector3(MuleCart.BODY_CENTER.x, 0.0, MuleCart.BODY_CENTER.z)
	for r: Vector3 in rings:
		var p := Geometry3D.get_closest_point_to_segment(Vector3(r.x, centre.y, r.z), centre - along, centre + along)
		if _flat(p, r) - MuleCart.BODY_RADIUS < CapturePoint.CAPTURE_RADIUS:
			return false
	return true

## A blue pad whose cart and every red cart (camp pad, flag pads; and its own mirror's cart against every blue pad) can
## stand at the same time: bodies the skirt's room apart, as from cover (_way_round)
func _apart(pad: Transform3D, mirrored: bool) -> bool:
	var room: float = load(CART_BOT).SKIRT_SIDE + COVER_MARGIN - MuleCart.BODY_RADIUS
	for key: Variant in _flag_pads.keys() + ["camp"]:
		var other: Transform3D = _pads[0] if key == "camp" else _flag_pads[key]
		var red: bool = key == "camp" or (key as String).ends_with("/1")
		if red and _bodies_gap(pad, _mirror(other) if key == "camp" else other) < room:
			return false
		if not red and mirrored and _bodies_gap(_mirror(pad), other) < room:
			return false
	return true

## The gap between the bodies (capsules) of carts parked on pads `p` and `q`
static func _bodies_gap(p: Transform3D, q: Transform3D) -> float:
	var ends: Array[Vector3] = []
	for xf: Transform3D in [p, q]:
		var along := xf.basis * Vector3(0.0, 0.0, MuleCart.BODY_LENGTH * 0.5 - MuleCart.BODY_RADIUS)
		var centre := xf * Vector3(MuleCart.BODY_CENTER.x, 0.0, MuleCart.BODY_CENTER.z)
		along.y = 0.0
		centre.y = 0.0
		ends.append_array([centre - along, centre + along])
	var near := Geometry3D.get_closest_points_between_segments(ends[0], ends[1], ends[2], ends[3])
	return _flat(near[0], near[1]) - 2.0 * MuleCart.BODY_RADIUS

## Points on a 1 m grid within `reach` of `centre`, nearest first
static func _ground_by(centre: Vector3, reach: float) -> Array[Vector3]:
	var out: Array[Vector3] = []
	for i in range(-int(reach), int(reach) + 1):
		for j in range(-int(reach), int(reach) + 1):
			if Vector2(i, j).length() <= reach:
				out.append(Vector3(centre.x + i, 0.0, centre.z + j))
	out.sort_custom(func(p: Vector3, q: Vector3) -> bool: return _flat(p, centre) < _flat(q, centre))
	return out

func _mirror(xf: Transform3D) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, -xf.basis.get_euler().y), Vector3(-xf.origin.x, xf.origin.y, xf.origin.z))

# A pad at (x, z) facing `yaw`, standing on the ground, or IDENTITY when it will not do: off the map, on a slope, in
# the camp's spawn rectangle or a test spot, or something stands in the cart's footprint (here or at the mirror image)
func _pad_at(at: Vector3, yaw: float, base: Vector3) -> Transform3D:
	var def := MapRegistry.active()
	var margin := MuleCart.BODY_LENGTH * 0.5 + 0.6
	if absf(at.x) > def.play_half_x - margin or at.z < def.play_north + margin or at.z > def.play_south - margin:
		return Transform3D.IDENTITY
	# the camp's formation and respawn rectangle (GameManager.SQUAD_SLOTS, LEADER_SLOT, the respawn scatter)
	if absf(at.x - base.x) < 7.0 + margin and absf(at.z - base.z) < 6.0 + margin:
		return Transform3D.IDENTITY
	for spot in def.test_spots:
		var grown := spot.grow(margin)
		if grown.has_point(Vector2(at.x, at.z)) or grown.has_point(Vector2(-at.x, at.z)):
			return Transform3D.IDENTITY
	var space := get_viewport().world_3d.direct_space_state
	var down := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(at.x, 40.0, at.z), Vector3(at.x, -20.0, at.z), ShotSkin.unit_mask()))
	var down_twin := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(-at.x, 40.0, at.z), Vector3(-at.x, -20.0, at.z), ShotSkin.unit_mask()))
	if down.is_empty() or down_twin.is_empty() or absf(down.position.y - down_twin.position.y) > 0.05 or down.normal.y < cos(deg_to_rad(8.0)):
		return Transform3D.IDENTITY
	var ground: Vector3 = down.position
	if absf(ground.y - def.height(at.x, at.z)) > 0.3: # on the terrain, not on a roof or a pier
		return Transform3D.IDENTITY
	var world := get_viewport().world_3d
	if not MuleCart.footprint_free(world, ground, yaw) or not MuleCart.footprint_free(world, Vector3(-ground.x, ground.y, ground.z), -yaw):
		return Transform3D.IDENTITY
	if not _way_round(ground, yaw, down.rid) or not _way_round(Vector3(-ground.x, ground.y, ground.z), -yaw, down_twin.rid):
		return Transform3D.IDENTITY
	return Transform3D(Basis(Vector3.UP, yaw), ground + Vector3(0.0, 0.02, 0.0))

## Cover by a parked cart touches its body (under COVER_TOUCH) or stays the skirt's room off it: CartBot walks a walker
## round a box SKIRT_SIDE off the body's axis (1.22 m past the body), plus a walker's 0.4 m and a 0.2 m margin
const COVER_TOUCH: float = 0.1
const COVER_MARGIN: float = 0.6
## A camp pad stands this near its camp at most (tests/suites/cart.gd: within 20 m)
const CAMP_REACH: float = 20.0
## A flag pad from free ground stands this far from its flag: past the capture ring, within the cart suite's 16 m
const FLAG_GROUND_MIN: float = 9.0
const FLAG_GROUND_MAX: float = 15.0

## A cart parked here leaves a walker its way round (the navmesh knows nothing of the cart; CartBot's skirt does it):
## no cover in a slot by the body (a walker pressed into one by the Arena's sack and anchor piles, quick_modes koth),
## and at one end both skirt corners on the navmesh with nothing of the map between them. tests/suites/cart_pads.gd
func _way_round(at: Vector3, yaw: float, ground: RID) -> bool:
	var bot = load(CART_BOT) # untyped: the load cycle (CART_BOT above)
	var skirt: float = bot.SKIRT_SIDE
	var basis := Basis(Vector3.UP, yaw)
	var along := basis * Vector3(0.0, 0.0, MuleCart.BODY_LENGTH * 0.5 - MuleCart.BODY_RADIUS)
	var centre := at + basis * Vector3(MuleCart.BODY_CENTER.x, 0.0, MuleCart.BODY_CENTER.z)
	# the other team's cart stands on the mirror image (x -> -x): cover like any other
	var near_x := 0.0 if (centre - along).x * (centre + along).x <= 0.0 else minf(absf((centre - along).x), absf((centre + along).x))
	if 2.0 * (near_x - MuleCart.BODY_RADIUS) < skirt + COVER_MARGIN - MuleCart.BODY_RADIUS:
		return false
	var near := _cover_by(centre, basis, along, skirt + COVER_MARGIN, ground)
	var touching := _cover_by(centre, basis, along, MuleCart.BODY_RADIUS + COVER_TOUCH, ground)
	for rid: RID in near:
		if not touching.has(rid):
			return false
	var nav_map := get_viewport().world_3d.navigation_map
	if NavigationServer3D.map_get_iteration_id(nav_map) == 0:
		return true # no navmesh yet to ask
	var dir := along.normalized()
	var side := Vector3(-dir.z, 0.0, dir.x) * skirt
	for end: Vector3 in [centre - along - dir * skirt, centre + along + dir * skirt]:
		var c1 := NavigationServer3D.map_get_closest_point(nav_map, end + side)
		var c2 := NavigationServer3D.map_get_closest_point(nav_map, end - side)
		if _flat(c1, end + side) <= bot.SKIRT_OFF_MESH and _flat(c2, end - side) <= bot.SKIRT_OFF_MESH and _walk_open(c1, c2, bot.SKIRT_LIFT):
			return true
	return false

## The map's colliders (not the ground under the pad) within `r` of the body's axis, 0.3-1.8 m off the ground
func _cover_by(centre: Vector3, basis: Basis, along: Vector3, r: float, ground: RID) -> Array[RID]:
	var box := BoxShape3D.new()
	box.size = Vector3(2.0 * r, 1.5, 2.0 * along.length())
	var post := CylinderShape3D.new()
	post.radius = r
	post.height = 1.5
	var out: Array[RID] = []
	for part: Array in [[box, centre], [post, centre - along], [post, centre + along]]:
		var q := PhysicsShapeQueryParameters3D.new()
		q.shape = part[0]
		q.transform = Transform3D(basis, part[1] + Vector3.UP * 1.05)
		q.collision_mask = ShotSkin.unit_mask()
		q.exclude = [ground]
		for hit: Dictionary in get_viewport().world_3d.direct_space_state.intersect_shape(q, 64):
			if not out.has(hit.rid):
				out.append(hit.rid)
	return out

## A walker's capsule (its lowest `lift` left out, as the skirt's sweep does) goes from `from` to `to` touching nothing
func _walk_open(from: Vector3, to: Vector3, lift: float) -> bool:
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.4
	capsule.height = 1.8 - lift
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = capsule
	q.transform = Transform3D(Basis.IDENTITY, Vector3(from.x, maxf(from.y, to.y) + lift + capsule.height * 0.5, from.z))
	q.motion = Vector3(to.x - from.x, 0.0, to.z - from.z)
	q.collision_mask = ShotSkin.unit_mask()
	return get_viewport().world_3d.direct_space_state.cast_motion(q)[0] >= 0.999

# ---- USE ----------------------------------------------------------------------------------------

## What USE does for this unit now: "off", "drive", "ride", "keg_taken", "keg_placed", or "" (nothing in reach).
## Offline from Player; online the server runs it from the command's USE bit (NetSim.step).
static func use(unit: BaseCharacter) -> String:
	var depot := of(unit)
	if depot == null or unit == null or unit.health_component.is_dead:
		return ""
	return depot._use(unit)

func _use(unit: BaseCharacter) -> String:
	if is_instance_valid(unit.ride):
		(unit.ride as MuleCart).leave(unit)
		return "off"
	var cart := cart_in_reach(unit)
	if cart:
		var seat := cart.board(unit)
		if seat >= 0:
			return "drive" if seat == MuleCart.DRIVER else "ride"
		return ""
	if _flat(unit.global_position, _pickups[unit.team]) <= PICKUP_REACH:
		if kegs_of(unit) > 0:
			return ""
		_kegs[unit] = 1
		return "keg_taken"
	if kegs_of(unit) > 0:
		_kegs[unit] = kegs_of(unit) - 1
		var ahead := unit.global_position + unit.global_basis * Vector3(0.0, 0.0, -0.9)
		_limit_kegs(unit.team)
		KegMine.place(self, ahead, unit.team, unit)
		return "keg_placed"
	return ""

## The unit's own team's cart, when it stands within reach of the body (not wrecked)
func cart_in_reach(unit: BaseCharacter) -> MuleCart:
	for cart in carts:
		if is_instance_valid(cart) and cart.team == unit.team and not cart.wrecked and cart.in_reach(unit.global_position, BOARD_REACH - MuleCart.BODY_RADIUS):
			return cart
	return null

func kegs_of(unit: BaseCharacter) -> int:
	return _kegs.get(unit, 0)

func keg_pickup(team: int) -> Vector3:
	return _pickups[team]

func _limit_kegs(team: int) -> void:
	var mine := get_tree().get_nodes_in_group("keg_mines").filter(func(k: Node) -> bool: return (k as KegMine).team == team and not (k as KegMine).spent)
	while mine.size() >= KEG_LIMIT:
		(mine.pop_front() as KegMine).queue_free()

func _on_unit_killed(victim: BaseCharacter, _killer: BaseCharacter, _headshot: bool) -> void:
	_kegs.erase(victim)
	var brain: Node = victim.get_node_or_null("BotBrain") # untyped: BotBrain and CartBot name the net nodes (see above)
	if brain:
		load(CART_BOT).forget(brain)
	if is_instance_valid(victim.ride):
		(victim.ride as MuleCart).leave(victim)

## The flags in the order both ends agree on (NetBoot.flags_in_order's rule)
static func flags_in_order(tree: SceneTree) -> Array:
	var all := tree.get_nodes_in_group("capture_points")
	all.sort_custom(func(a: CapturePoint, b: CapturePoint) -> bool: return a.point_id < b.point_id)
	return all

static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

# ---- the prompt: what F does here (the player's own screen) -------------------------------------------

func _make_prompt() -> void:
	var layer := CanvasLayer.new()
	layer.name = "CartPrompt"
	layer.layer = 5
	add_child(layer)
	_prompt = Label.new()
	_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt.anchor_left = 0.5
	_prompt.anchor_right = 0.5
	_prompt.anchor_top = 0.72
	_prompt.anchor_bottom = 0.72
	_prompt.offset_left = -220.0
	_prompt.offset_right = 220.0
	_prompt.add_theme_font_size_override("font_size", 20)
	_prompt.add_theme_color_override("font_outline_color", Color(0.1, 0.08, 0.06))
	_prompt.add_theme_constant_override("outline_size", 6)
	layer.add_child(_prompt)

func _process(_delta: float) -> void:
	if _prompt == null:
		return
	var player: Player = null
	for node in get_tree().get_nodes_in_group("characters"):
		if node is Player:
			player = node
			break
	_prompt.text = prompt_for(player) if player and not player.health_component.is_dead else ""

## The line under the crosshair: what F does here, or "" (nothing)
func prompt_for(unit: BaseCharacter) -> String:
	if is_instance_valid(unit.ride):
		return "G  Get off" + ("     WASD  Drive" if (unit.ride as MuleCart).driver() == unit else "")
	var cart := cart_in_reach(unit)
	if cart:
		var seat := cart.free_seat()
		return "" if seat < 0 else ("G  Drive the mule cart" if seat == MuleCart.DRIVER else "G  Ride and shoot")
	if _pickups[unit.team].is_finite() and _flat(unit.global_position, _pickups[unit.team]) <= PICKUP_REACH and kegs_of(unit) == 0:
		return "G  Take a keg mine"
	if kegs_of(unit) > 0:
		return "G  Place the keg mine"
	return ""
