extends "res://tests/suites/cart.gd"
# The cart against a wall (feature cartfog, 2026-11-24; GAME_DESIGN 10, the mule cart): a scrape keeps its speed along the
# wall, a head-on hit stops, an inside corner pins. A bare level world with one long wall (or two meeting at 90 deg);
# the cart comes in at top speed with the wheels straight and full throttle held. The bands and their reasons:
#   glancing, 20 deg: the speed along the wall 0.75-1.0 s after the first touch is at least 75 % of top speed. A wall
#     takes the speed into it and keeps the speed along it: cos 20 = 94 %. The old response cut the speed to its
#     slide share every frame (speed * cos^2 a frame, compounding) and the cart crawled along at about 1 m/s, which made
#     the upright fuzz's Fog Harbour drives end 6.4 m from their start (feature escort up11).
#   35 deg: at least 55 % (cos 35 = 82 %).
#   head-on, 90 and 70 deg: cart.speed is under 0.5 m/s 0.3 s after the touch, and the cart moves under 1.5 m along the
#     wall in the next second (a hit nose-first is a stop, not a slide).
#   an inside corner (both walls at 45 deg to the heading): cart.speed is under 0.5 m/s 0.5 s after the touch: a cart
#     pinned in a corner reads stopped (cart_bot's stuck watch reads cart.speed).

const WALL_Z: float = -10.0 # the long wall's face (normal +z), along x
const CORNER_X: float = 10.0 # the second wall's face (normal -x), along z, for the corner case

func run() -> void:
	timeout_sec = 300.0
	SquadCommand.mode_override = "off"
	var flat_def := MapDef.new()
	flat_def.play_half_x = 400.0
	flat_def.play_north = -400.0
	flat_def.play_south = 400.0
	MapRegistry.use(flat_def)
	var world := Node3D.new()
	root.add_child(world)
	_box(world, Vector3(800.0, 1.0, 800.0), Vector3(0.0, -0.5, 0.0))
	_box(world, Vector3(120.0, 3.0, 1.0), Vector3(0.0, 1.5, WALL_Z - 0.5))
	var cart := MuleCart.create(BaseCharacter.Team.BLUE, false)
	world.add_child(cart)
	await frames(2)
	var top := cart.tuning.max_speed
	for case: Dictionary in [{"deg": 20.0, "min_share": 0.75}, {"deg": 35.0, "min_share": 0.55}]:
		var r: Dictionary = await _hit(cart, case.deg)
		metric("scrape_%d_along_mps" % int(case.deg), r.along)
		var share: float = r.along / top
		check("a scrape at %d deg at top speed keeps going along the wall: %.0f %% of top speed or more, 0.75-1.0 s after the touch" % [int(case.deg), case.min_share * 100.0],
			r.touched and r.still_at_wall and share >= case.min_share,
			"along %.2f m/s = %.0f %% of %.1f; touched %s at %.2f s, at the wall at the end %s, cart.speed %.2f" % [r.along, share * 100.0, top, str(r.touched), r.touch_s, str(r.still_at_wall), r.speed_end])
	for deg: float in [90.0, 70.0]:
		var r: Dictionary = await _hit(cart, deg)
		metric("headon_%d_speed_mps" % int(deg), r.speed_03)
		check("a head-on hit at %d deg stops the cart: cart.speed under 0.5 m/s 0.3 s after the touch, under 1.5 m along the wall in 1 s" % int(deg),
			r.touched and absf(r.speed_03) < 0.5 and r.slid_1s < 1.5,
			"cart.speed %.2f m/s at 0.3 s, slid %.2f m; touched %s at %.2f s" % [r.speed_03, r.slid_1s, str(r.touched), r.touch_s])
	# the inside corner: a second wall along z at x = CORNER_X, the cart heading into the vertex at 45 deg to both
	var side := _box(world, Vector3(1.0, 3.0, 120.0), Vector3(CORNER_X + 0.5, 1.5, WALL_Z + 60.0))
	var heading := Vector3(1.0, 0.0, -1.0).normalized()
	cart.reset_at(Vector3(CORNER_X - 9.0, 0.05, WALL_Z + 9.0), atan2(-heading.x, -heading.z))
	cart.speed = top
	await frames(1)
	var touch := -1
	var corner_speed := INF
	for i in 300:
		await physics_frame
		cart.drive(1.0, 0.0, TICK)
		if touch < 0 and cart.is_on_wall():
			touch = i
		if touch >= 0 and i == touch + 30:
			corner_speed = cart.speed
			break
	metric("corner_speed_mps", corner_speed)
	check("driven into an inside corner the cart is pinned and reads stopped: cart.speed under 0.5 m/s 0.5 s after the touch",
		touch >= 0 and absf(corner_speed) < 0.5, "cart.speed %.2f m/s; touched at frame %d; at the end (%.2f, %.2f) yaw %.2f rad (from %.2f)" % [corner_speed, touch, cart.global_position.x, cart.global_position.z, cart.rotation.y, atan2(-heading.x, -heading.z)])
	side.queue_free()
	world.queue_free()
	MapRegistry.reset()
	SquadCommand.mode_override = ""
	await frames(2)

func _box(parent: Node3D, size: Vector3, at: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	body.position = at
	parent.add_child(body)
	return body

## The cart at top speed, wheels straight, full throttle, meeting the long wall at `deg` (90 = nose-first). Returns the
## first touch, the speed along the wall 0.75-1.0 s after it, cart.speed 0.3 s after it, and the slide in the first second.
func _hit(cart: MuleCart, deg: float) -> Dictionary:
	var a := deg_to_rad(deg)
	var heading := Vector3(cos(a), 0.0, -sin(a))
	# the nose (2.9 m ahead of the origin) starts 6 m off the wall
	var start := Vector3(-40.0 if deg < 80.0 else 0.0, 0.05, WALL_Z + 6.0 + 2.9 * sin(a) + MuleCart.BODY_RADIUS)
	cart.reset_at(start, atan2(-heading.x, -heading.z))
	cart.speed = cart.tuning.max_speed
	await frames(1)
	var r := {"touched": false, "touch_s": -1.0, "along": 0.0, "speed_03": INF, "slid_1s": 0.0, "still_at_wall": false, "speed_end": 0.0}
	var touch := -1
	var x_at := {}
	for i in 360:
		await physics_frame
		cart.drive(1.0, 0.0, TICK)
		if touch < 0 and cart.is_on_wall():
			touch = i
			r.touched = true
			r.touch_s = i * TICK
		if touch < 0:
			continue
		x_at[i - touch] = cart.global_position.x
		if i - touch == 18:
			r.speed_03 = cart.speed
		if i - touch == 60:
			r.along = (cart.global_position.x - float(x_at[45])) / (15.0 * TICK)
			r.slid_1s = absf(cart.global_position.x - float(x_at[0]))
			r.still_at_wall = cart.global_position.z - WALL_Z < 4.0
			r.speed_end = cart.speed
			break
	return r
