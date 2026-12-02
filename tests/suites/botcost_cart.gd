extends "res://tests/lib/test_case.gd"
# A parked cart sleeps (lane botcost; CartDepot._idle_drive). On the base the depot drove every cart with no driver
# every step: a body move and four height samples for a cart that stood still. Asleep = nobody aboard, no speed,
# on the ground, its tilt at rest. This suite proves the sleep, and that every way to wake it works in the SAME step.

func run() -> void:
	MapRegistry.select(&"cove")
	await boot(11)
	await freeze_ai()
	for c in characters():
		var brain := brain_of(c)
		if brain:
			brain.order = null
			CartBot.forget(brain)
	var d := CartDepot.of(main_node)
	if not check("a depot with a cart a team", d != null and d.cart_of_team(0) != null and d.cart_of_team(1) != null):
		await unboot()
		return
	var cart := d.cart_of_team(0)
	await sim_seconds(3.0)
	var drives := await _drives(cart, 80)
	check("a parked cart sleeps: 1 drive in %d steps (the base drove it every step: 80 in 80)" % CartDepot.SLEEP_CHECK,
			drives == 80 / CartDepot.SLEEP_CHECK, "%d drives in 80 steps" % drives)
	var stood := cart.global_position
	var tilt := Vector2(cart.pitch, cart.roll)
	await sim_seconds(2.0)
	check("asleep, the cart stands where it stood, with the tilt it had", cart.global_position == stood
			and Vector2(cart.pitch, cart.roll).distance_to(tilt) < 0.0005, "%s" % (cart.global_position - stood))

	# a passenger with no driver: the depot drives the cart in the same step
	var rider: BaseCharacter = team_units(BaseCharacter.Team.BLUE)[0]
	await _sleeping(cart)
	cart.board(rider, 1)
	await physics_frame
	check("a mount wakes it in the same step (a passenger, no driver)", cart.stepped_frame == _last_step(),
			"stepped %d, step %d" % [cart.stepped_frame, _last_step()])
	check("the passenger sits on its seat after that step", rider.global_position.distance_to(cart.seat_position(1)) < 0.05)
	cart.leave(rider)
	await frames(2)

	# the player takes the reins by USE: its own step drives the cart in the same step
	var p := player()
	await _sleeping(cart)
	p.set_physics_process(true)
	place(p, cart.global_position + cart.global_basis * Vector3(1.8, 0.0, 0.0))
	await physics_frame
	check("a sleeping cart takes a driver by USE", CartDepot.use(p) == "drive" and cart.driver() == p)
	await physics_frame
	check("a mount wakes it in the same step (the driver)", cart.stepped_frame == _last_step())
	CartDepot.use(p)
	p.set_physics_process(false)
	place(p, stood + Vector3(40.0, 0.0, 0.0))
	await frames(2)

	# a push: any speed moves it in the same step
	await _sleeping(cart)
	var before := cart.global_position
	cart.speed = 3.0
	await physics_frame
	check("a push wakes it in the same step", cart.stepped_frame == _last_step() and cart.global_position.distance_to(before) > 0.01,
			"moved %.3f m" % cart.global_position.distance_to(before))
	await sim_seconds(3.0)

	# the ground goes (or the cart is put somewhere else without a reset): the sleeper's own check finds it
	await _sleeping(cart)
	before = cart.global_position
	cart.global_position = before + Vector3(0.0, 1.5, 0.0)
	await frames(CartDepot.SLEEP_CHECK + 1)
	check("a sleeping cart moved off its ground falls within %d steps" % (CartDepot.SLEEP_CHECK + 1), cart.global_position.y < before.y + 1.5 and cart.still_steps == 0,
			"y %.3f over the ground, still_steps %d" % [cart.global_position.y - before.y, cart.still_steps])
	await sim_seconds(3.0)
	check("and lands on its ground again", absf(cart.global_position.y - before.y) < 0.05 and cart.is_on_floor(), "%.3f m" % (cart.global_position.y - before.y))

	# a reset (a respawn at a pad) clears the sleep
	await _sleeping(cart)
	cart.reset_at(cart.pad.origin + Vector3(0.0, 0.5, 0.0), 0.0)
	check("a reset wakes it", cart.still_steps == 0)
	await physics_frame
	check("and the cart is driven in the step after the reset", cart.stepped_frame == _last_step())
	await unboot()

# The step that just ran: a suite's code after `await physics_frame` runs before the nodes of the next step.
func _last_step() -> int:
	return Engine.get_physics_frames() - 1

func _drives(cart: MuleCart, steps: int) -> int:
	var n := 0
	for i in steps:
		await physics_frame
		n += int(cart.stepped_frame == _last_step())
	return n

# Waits until the cart sleeps and its next step is one it would skip.
func _sleeping(cart: MuleCart) -> void:
	for i in 600:
		await physics_frame
		if cart.still_steps >= CartDepot.SLEEP_AFTER and cart.still_steps % CartDepot.SLEEP_CHECK != 0 and cart.stepped_frame != _last_step():
			return
	check("the cart falls asleep within 10 s", false, "still_steps %d" % cart.still_steps)
