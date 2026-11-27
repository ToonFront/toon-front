extends "res://tests/lib/test_case.gd"
# The mule cart (M13, GAME_DESIGN 10): scripts/vehicles/. Every band below is a design choice; the reason for each
# is written next to it.
#   upright    1,000 random input sequences of 6 s on each map of the rotation: the body's tilt stays inside a mule
#              cart's tip angles with margin, and the cart never leaves the map, sinks into the ground or flies
#   turn       full lock on level ground: the radius at walking speed and at top speed; top speed, braking
#   seats      a driver and two who shoot; USE gets on and off; the driver cannot fire, a passenger can
#   keg        the keg mine (place, arm, blow): it stops a cart driven over it and ignores its own side's cart;
#              the pickup at the camp
#   walkers    a parked cart is an obstacle for walkers: a bot sent through it walks round it
#   bots       bots at the camp take the cart to a far flag: one drives, two ride and shoot, all get off at the flag
#   respawn    a wrecked cart is back after the respawn time, at the camp or at a held side flag
# The upright fuzz (about 1.1 M physics steps) is its own suite, cart_upright.gd (it runs `_upright` below): this one
# stays about 30 s, so it finishes inside --quick on a loaded machine.

## Tip angles with margin. A mule cart (1.5 m track, centre of mass about 0.9 m up) tips sideways at
## atan(0.75 / 0.9) = 40 deg: 30 deg leaves a quarter in hand. Lengthwise (3 m between the mule's feet and the
## wheels) it tips past 55 deg; the mule cannot climb more than the map routes' 35 deg (static_lint), so 35 deg.
const ROLL_LIMIT_DEG: float = 30.0
const PITCH_LIMIT_DEG: float = 35.0
const SEQUENCES: int = 1000
const SEQ_SECONDS: float = 6.0
## Over this height above the ground the cart is flying (a ledge drop is under 2 m on these maps)
const FLY_LIMIT_M: float = 4.0
## Under the terrain by more than this it has sunk through the floor
const SINK_LIMIT_M: float = 0.3
const VERTICAL_SPEED_LIMIT: float = 15.0

## Turn radius at full lock. Walking speed (about 4 m/s): 4.0-5.5 m, 1.1-1.5 cart lengths (Rocket League's "sharp
## steering" turns a car round in about 1.5 lengths); a U-turn then takes 8-11 m, inside a capture circle (15 m).
## Top speed: 7-11 m. Under 7 m at 11 m/s is over 1.7 g sideways: a toy, not a mule. Over 11 m it cannot turn round in
## the 25 m between a side lane and the flags.
const RADIUS_WALK := Vector2(4.0, 5.5)
const RADIUS_TOP := Vector2(7.0, 11.0)
## Top speed 10-12 m/s: 1.5-1.85 times the run speed (6.5). Camp to the nearest flag is 35-45 m on the Small ring:
## about 6.5 s on foot and 5 s by cart with the boarding, so the cart is a convenience, not a decider (and first contact
## stays 15-25 s, cart_sim checks it).
const TOP_SPEED := Vector2(10.0, 12.0)

func run() -> void:
	timeout_sec = 600.0
	SquadCommand.mode_override = "off" # staged checks: nobody gives orders
	var part: String = arg("part", "all")
	if part in ["all", "turn"]:
		var t0_turn := Time.get_ticks_msec()
		await _turn()
		metric("part_turn_wall_s", (Time.get_ticks_msec() - t0_turn) / 1000.0)
	if part in ["all", "seats"]:
		var t0_seats := Time.get_ticks_msec()
		await _seats()
		metric("part_seats_wall_s", (Time.get_ticks_msec() - t0_seats) / 1000.0)
	if part in ["all", "keg"]:
		var t0_keg := Time.get_ticks_msec()
		await _keg()
		metric("part_keg_wall_s", (Time.get_ticks_msec() - t0_keg) / 1000.0)
	if part in ["all", "walkers"]:
		var t0_walkers := Time.get_ticks_msec()
		await _walkers()
		metric("part_walkers_wall_s", (Time.get_ticks_msec() - t0_walkers) / 1000.0)
	if part in ["all", "bots"]:
		var t0_bots := Time.get_ticks_msec()
		await _bots()
		metric("part_bots_wall_s", (Time.get_ticks_msec() - t0_bots) / 1000.0)
	if part in ["all", "respawn"]:
		var t0_respawn := Time.get_ticks_msec()
		await _respawn()
		metric("part_respawn_wall_s", (Time.get_ticks_msec() - t0_respawn) / 1000.0)
	if part == "upright": # (cart_upright runs it)
		var t0_upright := Time.get_ticks_msec()
		await _upright()
		metric("part_upright_wall_s", (Time.get_ticks_msec() - t0_upright) / 1000.0)
	SquadCommand.mode_override = ""

# ---- helpers ---------------------------------------------------------------------------------

func depot() -> CartDepot:
	return CartDepot.of(main_node)

func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

## Parks every unit far away with its brain off; flags frozen (a check wakes whom it needs)
func park_all() -> void:
	var i := 0
	for c in characters():
		c.set_physics_process(false)
		var brain := brain_of(c)
		if brain:
			brain.set_physics_process(false)
			brain.order = null
			CartBot.forget(brain) # a seat claimed in the first frames of the match is let go
		place(c, Vector3(10.0 + i * 1.5, 0.05, 40.0))
		i += 1
	for f in flags():
		f.set_process(false)
	await frames(2)

## A walkable open spot on the map's navmesh: the cart's whole footprint free of colliders (the test spots of the map
## are such places; the camps' own pads are where the depot stands the carts)
func open_spot(prefer: Vector3) -> Vector3:
	var nav_map := main_node.get_viewport().world_3d.navigation_map
	return NavigationServer3D.map_get_closest_point(nav_map, prefer)

func set_owner(point_id: String, owner_team: CapturePoint.OwnerTeam) -> void:
	var f := flag(point_id)
	f.current_owner = owner_team
	f.capture_progress = 100.0 if owner_team == CapturePoint.OwnerTeam.BLUE else (-100.0 if owner_team == CapturePoint.OwnerTeam.RED else 0.0)

func blue_bots() -> Array:
	return characters().filter(func(c: BaseCharacter) -> bool: return c.team == BaseCharacter.Team.BLUE and not c is Player)

# ---- turn radius, top speed, brakes (a bare level world) -------------------------------------------

func _turn() -> void:
	var flat_def := MapDef.new()
	flat_def.play_half_x = 400.0
	flat_def.play_north = -400.0
	flat_def.play_south = 400.0
	MapRegistry.use(flat_def)
	var world := Node3D.new()
	root.add_child(world)
	var slab := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(800.0, 1.0, 800.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	slab.add_child(shape)
	world.add_child(slab)
	var cart := MuleCart.create(BaseCharacter.Team.BLUE, false)
	world.add_child(cart)
	cart.reset_at(Vector3(0.0, 0.05, 0.0), 0.0)
	await frames(2)
	# top speed and the time to reach it
	var t_90 := -1.0
	for i in 360:
		await physics_frame
		cart.drive(1.0, 0.0, TICK)
		if t_90 < 0.0 and cart.speed >= 0.9 * cart.tuning.max_speed:
			t_90 = (i + 1) * TICK
	metric("top_speed_mps", cart.speed)
	metric("time_to_90pct_s", t_90)
	between("top speed is 1.5-1.85 times the run speed (10-12 m/s)", cart.speed, TOP_SPEED.x, TOP_SPEED.y, " m/s")
	between("it gets there briskly: 90 % of top speed in 1.2-3.0 s (Rocket League: fast acceleration)", t_90, 1.2, 3.0, " s")
	var brake_t := -1.0
	for i in 180:
		await physics_frame
		cart.drive(-1.0, 0.0, TICK)
		if cart.speed <= 0.05:
			brake_t = (i + 1) * TICK
			break
	between("full reverse from top speed stops it in 0.4-1.0 s (fast braking)", brake_t, 0.4, 1.0, " s")
	for case: Dictionary in [{"label": "walking speed", "throttle": 0.36, "band": RADIUS_WALK}, {"label": "top speed", "throttle": 1.0, "band": RADIUS_TOP}]:
		cart.reset_at(Vector3(0.0, 0.05, 0.0), 0.0)
		await frames(2)
		var yaw_turned := 0.0
		var path := 0.0
		var last_yaw := cart.rotation.y
		var last_pos := cart.global_position
		for i in 600: # 10 s at full right lock; the last 3 s are measured
			await physics_frame
			cart.drive(case.throttle, 1.0, TICK)
			if i >= 420:
				yaw_turned += absf(angle_difference(last_yaw, cart.rotation.y))
				path += flat(last_pos, cart.global_position)
			last_yaw = cart.rotation.y
			last_pos = cart.global_position
		var radius := path / maxf(1e-4, yaw_turned)
		metric("radius_%s_m" % String(case.label).replace(" ", "_"), radius)
		metric("speed_%s_mps" % String(case.label).replace(" ", "_"), cart.speed)
		between("full lock at %s (%.1f m/s): turn radius %.1f-%.1f m" % [case.label, cart.speed, case.band.x, case.band.y], radius, case.band.x, case.band.y, " m")
	# full lock standing still turns nothing (a cart is not a person: it cannot spin on the spot)
	cart.reset_at(Vector3(0.0, 0.05, 0.0), 0.0)
	await frames(2)
	for i in 60:
		await physics_frame
		cart.drive(0.0, 1.0, TICK)
	check("standing still, full lock does not turn the cart", absf(cart.rotation.y) < 0.001, "turned %.3f rad" % cart.rotation.y)
	world.queue_free()
	MapRegistry.reset()
	await frames(2)

# ---- seats: a driver and two who shoot ------------------------------------------------------

func _seats() -> void:
	MapRegistry.select(&"cove")
	await boot(11)
	await park_all()
	var d := depot()
	check("a depot comes with the match and stands one cart a team at the camps", d != null and d.carts.size() == 2 and d.cart_of_team(0) != null and d.cart_of_team(1) != null,
		"%d carts" % (d.carts.size() if d else -1))
	if d == null or d.cart_of_team(0) == null:
		await unboot()
		return
	var cart := d.cart_of_team(0)
	var def := MapRegistry.active()
	check("the blue cart stands within 20 m of the blue camp, the red one mirrors it", flat(cart.global_position, def.blue_camp) < 20.0
		and d.cart_of_team(1).global_position.distance_to(Vector3(-cart.global_position.x, cart.global_position.y, cart.global_position.z)) < 0.05,
		"blue %s red %s" % [str(cart.global_position), str(d.cart_of_team(1).global_position)])
	var p := player()
	p.set_physics_process(true)
	place(p, cart.global_position + cart.global_basis * Vector3(1.8, 0.0, 0.0))
	await frames(2)
	var red: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	check("USE too far from the cart does nothing", _use_far(p, cart) == "", "")
	place(p, cart.global_position + cart.global_basis * Vector3(1.8, 0.0, 0.0))
	await frames(1)
	check("USE beside the cart puts the player in the driver seat", CartDepot.use(p) == "drive" and cart.driver() == p and p.ride == cart)
	var bots := blue_bots()
	var seated := 0
	for b: BaseCharacter in bots.slice(0, 3):
		place(b, cart.global_position + cart.global_basis * Vector3(-1.8, 0.0, 0.0))
		if CartDepot.use(b) == "ride":
			seated += 1
	check("two more ride (a driver and two seats); a fourth finds the cart full", seated == 2 and cart.free_seat() == -1, "%d boarded" % seated)
	var passenger: BaseCharacter = cart.seats[1]
	# the driver cannot fire; a passenger can, at an enemy 10 m off the cart's side
	place(red, cart.global_position + cart.global_basis * Vector3(-10.0, 0.0, 0.0))
	red.health_component.max_hp = 1.0e6
	red.health_component.reset()
	await frames(2)
	var aim_from := p.global_position + Vector3(0.0, 1.3, 0.0)
	var driver_shot := p.fire_weapon(aim_from, (body_point(red) - aim_from).normalized())
	check("the driver cannot fire (both hands on the reins)", not driver_shot.get("hit", false) and red.health_component.current_hp >= 1.0e6)
	var from := passenger.global_position + Vector3(0.0, 1.3, 0.0)
	var hits := 0
	for i in 5:
		var w := passenger.current_weapon
		w.fire_cooldown = 0.0
		var shot := passenger.fire_weapon(from, (body_point(red) - from).normalized())
		hits += 1 if shot.get("target") == red else 0
	check("a passenger fires from its seat and hits an enemy 10 m away", hits >= 3, "%d of 5" % hits)
	# the player drives with the keys (the offline path through Player._physics_process)
	var start := cart.global_position
	p.force_mouse_focus = true
	Input.action_press("move_forward")
	await sim_seconds(1.5)
	Input.action_release("move_forward")
	var moved := flat(start, cart.global_position)
	check("W drives the cart forward (1.5 s: over 6 m)", moved > 6.0 and (cart.global_position - start).dot(-cart.global_basis.z) > 0.0, "%.1f m" % moved)
	var off := 0.0
	for i in cart.seats.size():
		if cart.seats[i]:
			off = maxf(off, (cart.seats[i] as BaseCharacter).global_position.distance_to(cart.seat_position(i)))
	check("the riders travel on their seats (within 5 cm)", off < 0.05, "%.3f m off" % off)
	await sim_seconds(1.5)
	check("USE again gets the player off", CartDepot.use(p) == "off" and p.ride == null and cart.driver() == null)
	var q := PhysicsShapeQueryParameters3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.4
	capsule.height = 1.7
	q.shape = capsule
	q.transform = Transform3D(Basis.IDENTITY, p.global_position + Vector3(0.0, 0.95, 0.0))
	q.collision_mask = 1
	var stuck_in := main_node.get_viewport().world_3d.direct_space_state.intersect_shape(q, 4)
	var ground := def.height(p.global_position.x, p.global_position.z)
	check("and stands beside the cart, on the ground, inside nothing", stuck_in.is_empty() and flat(p.global_position, cart.global_position) < 3.5 and absf(p.global_position.y - ground) < 0.6,
		"%d overlaps, %.1f m from the cart, %.2f m over the ground" % [stuck_in.size(), flat(p.global_position, cart.global_position), p.global_position.y - ground])
	# a rider who dies leaves its seat
	passenger.health_component.take_damage(1000.0, false, red)
	await frames(2)
	check("a rider who dies frees the seat", cart.seat_of(passenger) == -1 and passenger.ride == null)
	await unboot()

func _use_far(p: Player, cart: MuleCart) -> String:
	place(p, cart.global_position + Vector3(12.0, 0.0, 12.0))
	return CartDepot.use(p)

# ---- the keg mine -----------------------------------------------------------------------------

func _keg() -> void:
	MapRegistry.select(&"cove")
	await boot(12)
	await park_all()
	var d := depot()
	var cart := d.cart_of_team(0)
	var driver: BaseCharacter = blue_bots()[0]
	var rider: BaseCharacter = blue_bots()[1]
	# a straight run east along the south side lane of the Cove (open ground, flank_lane_z)
	var lane_z := MapRegistry.active().flank_lane_z
	var start := open_spot(Vector3(-50.0, 0.0, lane_z))
	cart.reset_at(start, -PI / 2.0) # facing +X
	place(driver, start + Vector3(0.0, 0.0, 2.0))
	place(rider, start + Vector3(0.0, 0.0, -2.0))
	await frames(2)
	check("a bot can take the reins and another a seat by the same USE", CartDepot.use(driver) == "drive" and CartDepot.use(rider) == "ride")
	var keg := KegMine.place(main_node, open_spot(start + Vector3(14.0, 0.0, 0.0)), BaseCharacter.Team.RED, null)
	check("a keg placed by hand is not armed at once", keg != null and not keg.armed)
	await sim_seconds(KegMine.ARM_SECONDS + 0.1)
	check("it arms itself after %.1f s" % KegMine.ARM_SECONDS, keg.armed)
	var blow := {} # where the keg blew and the speed just before (filled by the signal: a lambda shares a dictionary)
	var last := {"speed": 0.0}
	keg.blown.connect(func() -> void:
		blow["speed"] = last.speed
		blow["at"] = cart.global_position)
	for i in 240:
		await physics_frame
		if blow.is_empty():
			cart.drive(1.0, 0.0, TICK)
			last.speed = cart.speed
	var blew_at: float = blow.get("speed", -1.0)
	var pos_at_blow: Vector3 = blow.get("at", Vector3.INF)
	check("driven over an enemy keg at speed, the keg blows", blew_at > 3.0, "speed at the blow %.1f m/s" % blew_at)
	check("and the cart is stopped: wrecked, no speed, no further than 1 m past the blow", cart.wrecked and absf(cart.speed) < 0.05 and flat(cart.global_position, pos_at_blow) < 1.0,
		"wrecked %s speed %.2f, %.2f m on" % [str(cart.wrecked), cart.speed, flat(cart.global_position, pos_at_blow)])
	check("the riders are thrown off", driver.ride == null and rider.ride == null and cart.driver() == null)
	check("the keg is spent", not is_instance_valid(keg) or keg.is_queued_for_deletion() or keg.spent)
	# the red cart over a red keg: nothing
	var red_cart := d.cart_of_team(1)
	var red_start := open_spot(Vector3(50.0, 0.0, lane_z))
	red_cart.reset_at(red_start, PI / 2.0) # facing -X
	var own_keg := KegMine.place(main_node, open_spot(red_start + Vector3(-10.0, 0.0, 0.0)), BaseCharacter.Team.RED, null)
	own_keg.arm()
	for i in 150:
		await physics_frame
		red_cart.drive(1.0, 0.0, TICK)
	check("a keg ignores its own side's cart", is_instance_valid(own_keg) and not own_keg.spent and not red_cart.wrecked and flat(red_cart.global_position, red_start) > 12.0)
	# blow() by hand (the Sapper's detonator, feature roles): a cart within reach is wrecked at once
	var near_keg := KegMine.place(main_node, red_cart.global_position + Vector3(0.0, 0.0, 1.0), BaseCharacter.Team.BLUE, null)
	near_keg.blow()
	await frames(2)
	check("blow() by hand wrecks an enemy cart within reach, armed or not", red_cart.wrecked)
	# the pickup at the camp: USE takes a keg, USE away from carts and pickups places it
	var walker: BaseCharacter = blue_bots()[2]
	var pickup := d.keg_pickup(BaseCharacter.Team.BLUE)
	place(walker, pickup + Vector3(1.0, 0.0, 0.0))
	await frames(1)
	check("USE at the camp's keg pickup takes a keg", CartDepot.use(walker) == "keg_taken" and d.kegs_of(walker) == 1)
	check("a unit carries one keg at a time (USE at the pickup again does nothing)", CartDepot.use(walker) == "" and d.kegs_of(walker) == 1)
	place(walker, open_spot(Vector3(-30.0, 0.0, lane_z)))
	await frames(1)
	var before := get_nodes_in_group("keg_mines").size()
	check("USE away from carts and pickups places the keg at its feet", CartDepot.use(walker) == "keg_placed" and d.kegs_of(walker) == 0 and get_nodes_in_group("keg_mines").size() == before + 1)
	await unboot()

# ---- a parked cart is an obstacle for walkers -----------------------------------------------------

func _walkers() -> void:
	MapRegistry.select(&"cove")
	await boot(13)
	await park_all()
	var cart := depot().cart_of_team(1) # the enemy's cart: a blue walker would get on its own
	var lane_z := MapRegistry.active().flank_lane_z
	var at := open_spot(Vector3(-40.0, 0.0, lane_z))
	cart.reset_at(at, 0.0) # its long side across the walker's way (the walker goes along x)
	await frames(2)
	var bot: BaseCharacter = blue_bots()[0]
	var head_on: Array = await _walk_past(cart, bot, open_spot(at + Vector3(-9.0, 0.0, 0.0)), open_spot(at + Vector3(9.0, 0.0, 0.0)))
	check("a walker sent through a parked cart never walks into it (under 10 cm deep)", head_on[1] < 0.1, "%.2f m deep" % head_on[1])
	check("and gets round it to the far side within 8 s", head_on[0] >= 0.0 and head_on[0] < 8.0, "%.1f s" % head_on[0])
	# The other ways a walker meets a parked cart, in the body's frame (x across, z along it): pressed against its side
	# with the goal past the far end on the other side (sim_match seed 1 at Cove: a bot pinned there 20 s), pressed
	# against its side with the goal straight across, end-on along it, and slantwise across it
	var centre := cart.global_transform * Vector3(MuleCart.BODY_CENTER.x, 0.0, MuleCart.BODY_CENTER.z)
	var ways := {"pressed, goal past the far end": [Vector3(-1.15, 0.0, 0.0), Vector3(4.0, 0.0, 4.5)],
		"pressed, goal straight across": [Vector3(-1.15, 0.0, 1.0), Vector3(4.0, 0.0, -1.0)],
		"end-on": [Vector3(0.0, 0.0, -7.0), Vector3(0.0, 0.0, 7.0)],
		"slantwise": [Vector3(-5.0, 0.0, 3.5), Vector3(5.0, 0.0, -3.5)]}
	var bad := []
	var worst_s := 0.0
	for way: String in ways:
		var w: Array = ways[way]
		var got: Array = await _walk_past(cart, bot, open_spot(centre + cart.global_basis * w[0]), open_spot(centre + cart.global_basis * w[1]))
		worst_s = maxf(worst_s, got[0] if got[0] >= 0.0 else 99.0)
		print("WALK %s: %.1f s, %.2f m deep, ended at %s" % [way, got[0], got[1], str(got[2])])
		if got[0] < 0.0 or got[0] >= 8.0 or got[1] >= 0.1:
			bad.append("%s: %.1f s, %.2f m deep, ended at %s" % [way, got[0], got[1], str(got[2])])
	metric("walkers_worst_s", worst_s)
	check("from every side, even pressed against it, a walker gets round a parked cart within 8 s and never walks into it (4 ways)", bad.is_empty(), str(bad))
	await unboot()

## Sends a walker on NAVIGATE from one spot to another past the cart: [seconds to get within 2.5 m (-1: never), the
## deepest it went into the cart's body, where it ended]
func _walk_past(cart: MuleCart, bot: BaseCharacter, from: Vector3, to: Vector3) -> Array:
	place(bot, from, rad_to_deg(yaw_towards(from, to)))
	var brain := brain_of(bot)
	brain.reset()
	brain.set_physics_process(true)
	bot.set_physics_process(true)
	brain._route = [to]
	brain.nav_agent.target_position = to
	brain.target_flag = flag("bravo") # NAVIGATE needs a flag; the route's last point is the walk's end
	brain.current_state = BotBrain.State.NAVIGATE
	var deepest := 0.0
	var reached := -1.0
	for i in 600:
		await physics_frame
		deepest = maxf(deepest, cart.overlap_depth(bot.global_position, 0.4))
		if i % 20 == 0 and arg("trace", 0) == 1:
			print("TRACE %d pos=%s state=%d route=%s next=%s" % [i, str(bot.global_position), brain.current_state, str(brain._route), str(brain.nav_agent.get_next_path_position())])
		if flat(bot.global_position, to) < 2.5: # the brain stops short of a route's last point (about 1.7 m here)
			reached = i * TICK
			break
		if brain.current_state != BotBrain.State.NAVIGATE: # it reached the end of its route (or re-planned): send it again
			brain._route = [to]
			brain.nav_agent.target_position = to
			brain.current_state = BotBrain.State.NAVIGATE
	var end_at := bot.global_position
	brain.set_physics_process(false)
	bot.set_physics_process(false)
	await frames(1)
	return [reached, deepest, end_at]

# ---- the bots' rule ------------------------------------------------------------------------------

func _bots() -> void:
	MapRegistry.select(&"cove")
	await boot(14)
	await park_all()
	var d := depot()
	var cart := d.cart_of_team(0)
	set_owner("alpha", CapturePoint.OwnerTeam.BLUE)
	set_owner("bravo", CapturePoint.OwnerTeam.BLUE)
	# the flag to go for is C (red's side): far from the blue camp
	var goal := flag("charlie")
	var riders: Array = blue_bots().slice(0, 3)
	var i := 0
	for b: BaseCharacter in riders:
		place(b, cart.global_position + cart.global_basis * Vector3(-3.0 - i * 1.2, 0.0, 2.0 - i * 1.5))
		i += 1
	# an immortal red target standing still by the road, to see that riders shoot: 6 m off the cart's own road (CartRoads)
	# half way to the flag (the parked units stand over 25 m, the bots' engagement range, from that point)
	var red: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	red.health_component.max_hp = 1.0e6
	red.health_component.reset()
	place(red, _beside_road(CartRoads.of(d).path(cart.global_position, goal.global_position), 0.5, 6.0))
	var red_hits := [0]
	red.health_component.damage_taken.connect(func(_a: float, _h: bool, attacker: Node) -> void:
		var shooter := attacker as BaseCharacter
		if shooter and shooter.ride != null:
			red_hits[0] += 1)
	for b: BaseCharacter in riders:
		var brain := brain_of(b)
		brain.reset()
		brain.flag_bias.clear()
		b.set_physics_process(true)
		brain.set_physics_process(true)
		brain.go_to_flag(goal, false)
	var t_board := -1.0
	var t_arrive := -1.0
	var t_off := -1.0
	var driver_kind := ""
	var max_riders := 0
	for f in 60 * 45:
		await physics_frame
		var n := cart.seats.filter(func(u: Variant) -> bool: return u != null).size()
		max_riders = maxi(max_riders, n)
		if arg("trace", 0) == 1 and f % 120 == 0:
			var drv: BaseCharacter = cart.driver()
			var plan = brain_of(drv).get_meta(CartBot.DRIVE, {}) if drv and brain_of(drv) else {}
			print("TRACE %.0f s cart=%s speed=%.1f riders=%d goal_d=%.1f plan=%s" % [f * TICK, str(cart.global_position), cart.speed, n,
				flat(cart.global_position, goal.global_position), str(plan).left(220)])
		if t_board < 0.0 and cart.driver() != null and n == 3:
			t_board = f * TICK
			driver_kind = "bot" if cart.driver().has_node("BotBrain") else "player"
		if t_board >= 0.0 and t_arrive < 0.0 and flat(cart.global_position, goal.global_position) < 15.0:
			t_arrive = f * TICK
		if t_arrive >= 0.0 and n == 0:
			t_off = f * TICK
			break
	metric("bots_board_s", t_board)
	metric("bots_arrive_s", t_arrive)
	check("three bots bound for a far flag fill the cart: a bot drives, two ride (within 8 s)", t_board >= 0.0 and t_board < 8.0 and driver_kind == "bot", "%.1f s, %d riders at most" % [t_board, max_riders])
	var walk_s := flat(d.cart_of_team(0).global_position, goal.global_position) # (where the cart stands now)
	walk_s = flat(MapRegistry.active().blue_camp, goal.global_position) / BaseCharacter.RUN_SPEED
	check("the cart takes them to the flag sooner than their legs would (within 15 m of it)", t_arrive >= 0.0 and t_arrive < walk_s + 2.0,
		"%.1f s by cart against %.1f s on foot from the camp" % [t_arrive, walk_s])
	check("there all three get off within 3 s and go on on foot", t_off >= 0.0 and t_off - t_arrive < 3.0 and riders.all(func(b: BaseCharacter) -> bool: return b.ride == null),
		"off at %.1f s" % t_off)
	check("the riders shot at an enemy by the road on the way", red_hits[0] >= 1, "%d hits from riders" % red_hits[0])
	await unboot()

## A walkable spot `side` metres off a road, `frac` of the way along it: of the two sides, the one the navmesh keeps
## nearest to the wanted point (the other may be inside a prop)
func _beside_road(road: PackedVector3Array, frac: float, side: float) -> Vector3:
	var total := 0.0
	for k in range(1, road.size()):
		total += road[k - 1].distance_to(road[k])
	var left := total * frac
	for k in range(1, road.size()):
		var seg := road[k - 1].distance_to(road[k])
		if seg > 0.01 and (left <= seg or k == road.size() - 1):
			var dir := (road[k] - road[k - 1]) / seg
			var at := road[k - 1] + dir * minf(left, seg)
			var across := Vector3(-dir.z, 0.0, dir.x).normalized() * side
			var a := open_spot(at + across)
			var b := open_spot(at - across)
			return a if a.distance_to(at + across) <= b.distance_to(at - across) else b
		left -= seg
	return open_spot(road[road.size() - 1] if road.size() > 0 else Vector3.ZERO)

# ---- respawn -------------------------------------------------------------------------------------

func _respawn() -> void:
	MapRegistry.select(&"cove")
	await boot(15)
	await park_all()
	var d := depot()
	var cart := d.cart_of_team(0)
	var pad := cart.global_position
	cart.reset_at(open_spot(Vector3(-20.0, 0.0, 20.0)), 0.0)
	cart.wreck(null)
	var gone_at := -1.0
	var back_at := -1.0
	for f in 60 * 40:
		await physics_frame
		var now := d.cart_of_team(0)
		if gone_at < 0.0 and (now == null or now != cart):
			gone_at = f * TICK
		if gone_at >= 0.0 and now != null and not now.wrecked:
			back_at = f * TICK
			break
	var fresh := d.cart_of_team(0)
	check("a wrecked cart is cleared away within 6 s", gone_at >= 0.0 and gone_at <= 6.0, "%.1f s" % gone_at)
	between("and a new one stands at the camp %d s after the wreck" % int(d.tuning.respawn_seconds), back_at, d.tuning.respawn_seconds - 0.5, d.tuning.respawn_seconds + 0.5, " s")
	check("on the camp's pad", fresh != null and fresh.global_position.distance_to(pad) < 0.1, str(fresh.global_position if fresh else Vector3.INF))
	# blue holds A, a side flag: the next cart comes there
	set_owner("alpha", CapturePoint.OwnerTeam.BLUE)
	fresh.wreck(null)
	await sim_seconds(d.tuning.respawn_seconds + 0.5)
	var at_flag := d.cart_of_team(0)
	check("with a side flag held, the cart comes back at that flag (within 16 m of A)", at_flag != null and not at_flag.wrecked and flat(at_flag.global_position, flag("alpha").global_position) < 16.0,
		str(at_flag.global_position if at_flag else Vector3.INF))
	check("outside A's capture circle (a cart does not stand in a fight)", at_flag != null and flat(at_flag.global_position, flag("alpha").global_position) > CapturePoint.CAPTURE_RADIUS + 1.0)
	# an empty cart left out in the field goes home by itself
	at_flag.reset_at(open_spot(Vector3(-10.0, 0.0, 25.0)), 0.0)
	set_owner("alpha", CapturePoint.OwnerTeam.NEUTRAL)
	await sim_seconds(d.tuning.abandon_seconds + d.tuning.respawn_seconds + 1.0)
	var home := d.cart_of_team(0)
	check("an empty cart left in the field is back on its pad after %d s + the respawn" % int(d.tuning.abandon_seconds), home != null and home.global_position.distance_to(pad) < 0.1,
		str(home.global_position if home else Vector3.INF))
	await unboot()

## The random numbers one drive of the fuzz draws, without driving (the `from_seq` repro skips to a sequence with them)
func _upright_draws(rng: RandomNumberGenerator, steps: int) -> void:
	var left := 0.0
	for k in steps:
		left -= TICK
		if left <= 0.0:
			left = rng.randf_range(0.2, 1.0)
			rng.randi_range(0, 6)
			if rng.randf() < 0.7:
				rng.randf_range(-1.0, 1.0)
			else:
				rng.randi_range(0, 1)

# ---- stays upright: the fuzz -----------------------------------------------------------------

## The ride the fuzz drives (the comeback wagon's suite gives its own)
func make_cart() -> MuleCart:
	return MuleCart.create(BaseCharacter.Team.BLUE, false)

## The fuzz runs one map of the rotation when a per-map suite sets this (cart_upright_0.., 2026-11-24: the cove
## alone takes 1,700-3,200 s of wall under load, so all maps never fit one watchdog). -1 = every map.
var upright_map_index := -1

func _upright() -> void:
	for map_id in MapRegistry.ids():
		if upright_map_index >= 0 and MapRegistry.ids().find(map_id) != upright_map_index:
			continue
		MapRegistry.select(map_id)
		await boot(7)
		await park_all()
		var def := MapRegistry.active()
		var id := String(def.id)
		var cart := make_cart()
		main_node.add_child(cart)
		await frames(1)
		var rng := RandomNumberGenerator.new()
		rng.seed = 1300 + MapRegistry.ids().find(map_id)
		var nav_map := main_node.get_viewport().world_3d.navigation_map
		var worst := {"pitch": 0.0, "roll": 0.0, "sink": 0.0, "fly": 0.0, "vy": 0.0}
		var bad: Array = []
		var travelled: Array = []
		var steps := int(SEQ_SECONDS * 60.0)
		var wall0 := Time.get_ticks_msec()
		var n_seq: int = arg("sequences", SEQUENCES) # a probe times a few; the check asks for SEQUENCES
		var from_seq: int = arg("from_seq", 0) # a repro: sequences before it draw the same random numbers but do not drive
		for s in n_seq:
			var start := Vector3.INF
			var yaw := rng.randf_range(-PI, PI)
			for attempt in 40:
				var guess := NavigationServer3D.map_get_closest_point(nav_map, Vector3(rng.randf_range(-def.play_half_x, def.play_half_x), 5.0, rng.randf_range(def.play_north, def.play_south)))
				if cart.fits_at(guess, yaw):
					start = guess
					break
			if not start.is_finite():
				continue
			if s < from_seq:
				_upright_draws(rng, steps)
				continue
			cart.reset_at(start + Vector3(0.0, 0.05, 0.0), yaw)
			var throttle := 0.0
			var steer := 0.0
			var left := 0.0
			for k in steps:
				left -= TICK
				if left <= 0.0:
					left = rng.randf_range(0.2, 1.0)
					throttle = [-1.0, -0.5, 0.0, 0.5, 1.0, 1.0, 1.0][rng.randi_range(0, 6)]
					steer = rng.randf_range(-1.0, 1.0) if rng.randf() < 0.7 else [-1.0, 1.0][rng.randi_range(0, 1)]
				cart.drive(throttle, steer, TICK)
				var pos := cart.global_position
				if not (is_finite(pos.x) and is_finite(pos.y) and is_finite(pos.z) and is_finite(cart.pitch) and is_finite(cart.roll)):
					bad.append("seq %d step %d: not finite" % [s, k])
					break
				worst.pitch = maxf(worst.pitch, absf(rad_to_deg(cart.pitch)))
				worst.roll = maxf(worst.roll, absf(rad_to_deg(cart.roll)))
				var ground := def.height(pos.x, pos.z)
				worst.sink = maxf(worst.sink, ground - pos.y)
				worst.fly = maxf(worst.fly, pos.y - ground)
				worst.vy = maxf(worst.vy, absf(cart.velocity.y))
				if absf(pos.x) > def.play_half_x + 1.0 or pos.z < def.play_north - 1.0 or pos.z > def.play_south + 1.0:
					bad.append("seq %d step %d: outside the walls at %s (start %s)" % [s, k, str(pos), str(start)])
					break
			travelled.append(flat(start, cart.global_position))
			if s % 10 == 9:
				await physics_frame
		travelled.sort()
		var wall := (Time.get_ticks_msec() - wall0) / 1000.0
		metric("%s_pitch_max_deg" % id, worst.pitch)
		metric("%s_roll_max_deg" % id, worst.roll)
		metric("%s_sink_max_m" % id, worst.sink)
		metric("%s_fly_max_m" % id, worst.fly)
		metric("%s_vertical_speed_max" % id, worst.vy)
		metric("%s_travel_median_m" % id, percentile(travelled, 0.5))
		metric("%s_fuzz_wall_s" % id, wall)
		check("%s: %d random drives of %.0f s: pitch under %.0f deg, roll under %.0f deg (it stays upright)" % [id, travelled.size(), SEQ_SECONDS, PITCH_LIMIT_DEG, ROLL_LIMIT_DEG],
			n_seq == SEQUENCES and travelled.size() >= SEQUENCES * 0.98 and worst.pitch <= PITCH_LIMIT_DEG and worst.roll <= ROLL_LIMIT_DEG, "pitch %.1f, roll %.1f deg" % [worst.pitch, worst.roll])
		check("%s: it stays on the map: finite, inside the walls, never %.1f m into the ground or %.0f m over it, vertical speed under %.0f m/s" % [id, SINK_LIMIT_M, FLY_LIMIT_M, VERTICAL_SPEED_LIMIT],
			bad.is_empty() and worst.sink <= SINK_LIMIT_M and worst.fly <= FLY_LIMIT_M and worst.vy <= VERTICAL_SPEED_LIMIT,
			"sink %.2f, fly %.2f m, vy %.1f m/s; %s" % [worst.sink, worst.fly, worst.vy, str(bad.slice(0, 3))])
		check("%s: and it really drives about (median drive ends over 8 m from its start)" % id, percentile(travelled, 0.5) > 8.0, "%.1f m" % percentile(travelled, 0.5))
		cart.queue_free()
		await unboot()
	MapRegistry.reset()
