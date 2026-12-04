extends "res://tests/lib/test_case.gd"
# Lane coverline, main's ruling C-7 (2026-12-03): a bot driver gives up a cart that does not move. The jam it stages is
# Fog Harbour seed 4 (TF_SHOT_SKIN=0 and 1 alike, a base bug): Blue's comeback wagon hung on the camp's edge at
# (-59.25, 0.25, -6.76), yaw -2.384, nose in a wall with no floor under it. MuleCart.speed is the speed the driver asks
# for: the wall response cuts it only for a head-on hit or a scrape it can measure, so a hung cart read 5.5 m/s while it
# stood still, CartBot._drive's stall rule (cart.speed < STUCK_SPEED) never fired, and three Blue bots sat on it from
# t=194 to the end (each driver's brain returned at the reins every tick).
#   -- part=all|wagon|mule   (default all)   hold=N: the bar in seconds (default HOLD_S)

const WAGON := "res://scripts/vehicles/comeback_wagon.gd"
## The bar: a bot driver sits on a cart that moved under MOVE_M for no longer than this
const HOLD_S := 10.0
const MOVE_M := 1.0
const JAM_AT := Vector3(-59.25278, 0.251854, -6.763417)
const JAM_YAW := -2.38394

func run() -> void:
	timeout_sec = 240.0
	var part: String = arg("part", "all")
	var hold: float = float(arg("hold", HOLD_S))
	MapRegistry.select(&"fog_harbour")
	await boot(4)
	await freeze_ai()
	await frames(3)
	if part in ["all", "wagon"]:
		await _stage("the comeback wagon hung on Fog Harbour's camp edge (seed 4's jam)", load(WAGON), hold)
	if part in ["all", "mule"]:
		await _stage("a mule cart hung at the same spot", null, hold)
	MapRegistry.reset()

func _stage(label: String, script: Script, hold: float) -> void:
	var depot := CartDepot.of()
	var cart: MuleCart = null
	if script:
		cart = script.call("create", 0, false)
		cart.cart_id = 201
		depot.adopt(cart)
	else:
		cart = depot.cart_of_team(0)
	if cart == null:
		check("%s: a bot driver gets off within %.0f s" % [label, hold], false, "no cart to stage")
		return
	cart.reset_at(JAM_AT, JAM_YAW)
	cart.depart_at = 0.0
	await frames(2)
	var blues: Array = characters().filter(func(c: BaseCharacter) -> bool: return c.team == 0 and not (c is Player) and brain_of(c) != null and c.ride == null)
	var bot: BaseCharacter = blues[0]
	cart.board(bot, MuleCart.DRIVER)
	var brain := brain_of(bot)
	brain.target_flag = flag("alpha")
	brain.current_state = BotBrain.State.NAVIGATE
	bot.set_physics_process(true)
	brain.set_physics_process(true)
	var from := cart.global_position
	var seated := 0.0
	var still := 0.0
	var worst_still := 0.0
	var max_speed := 0.0
	var walls := 0
	var frames_n := roundi((hold + 8.0) * 60.0)
	for i in frames_n:
		await frames(1)
		if bot.ride != cart:
			break
		seated += 1.0 / 60.0
		max_speed = maxf(max_speed, absf(cart.speed))
		walls += 1 if cart.is_on_wall() else 0
		if Vector2(cart.global_position.x - from.x, cart.global_position.z - from.z).length() < MOVE_M:
			still += 1.0 / 60.0
		else:
			from = cart.global_position
			still = 0.0
		worst_still = maxf(worst_still, still)
	var off: bool = bot.ride != cart
	print("CARTSTILL %s: seated %.1f s, longest still while seated %.1f s, cart.speed up to %.2f m/s, on a wall %d frames, moved %.2f m from the jam, off %s" % [
		label, seated, worst_still, max_speed, walls, Vector2(cart.global_position.x - JAM_AT.x, cart.global_position.z - JAM_AT.z).length(), off])
	check("%s: a bot driver does not sit on a still cart (under %.1f m) longer than %.0f s" % [label, MOVE_M, hold], worst_still <= hold,
		"longest still %.1f s while seated (seated %.1f s, off %s); cart.speed read up to %.2f m/s" % [worst_still, seated, off, max_speed])
	if cart.driver() == bot:
		cart.leave(bot)
	brain.set_physics_process(false)
	bot.set_physics_process(false)
	await frames(2)
