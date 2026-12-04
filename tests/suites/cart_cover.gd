extends "res://tests/suites/cart.gd"
# A walker that goes round a parked cart never steers into cover (feature intfix4, 2026-11-23). Found by quick_modes'
# "koth: no bot stands stuck 8 s" (seed 1009, after 1004 and 1007 in one process). CartBot's skirt steers a walker in
# a straight line to a corner past the end of a cart that stands across its way. In koth 1009 the pad put the cart's
# end 0.41 m from a sack pile. The corner past that end is on the navmesh, but the straight line to it crosses the
# pile, so the walker pressed into the pile until the match ended: first under a FOLLOW order in the pocket between
# the cart's end and the pile, then, after B8 moved it out, under TAKE_FLAG against the pile's side.
# Here: the Quick map in king of the hill (MatchModes.maps_for), each team's cart on its camp pad, an enemy walker sent
# past the cart's near end on the two ways the replay showed (offsets from the pad; x mirrored on the east pad). This
# boot's pad search puts the carts at (+-17, 17), 2 m from the anchor piles at (+-17.5, 15): the same trap by other
# cover (all 4 walks failed before CartBot._open_way). The sack pad (+-17, 11) is quick_modes' koth seed 1009.
# Bar: the cart suite's own: the walker gets within 2.5 m of its goal within 8 s and never walks into the cart.

## [from, to] as offsets from the pad on the west side (x is mirrored for a pad at x > 0): koth 1009's two walks
const WAYS := {
	"past the end, goal beyond the far side (TAKE_FLAG walk)": [Vector3(1.8, 0.0, -3.0), Vector3(-4.1, 0.0, 1.6)],
	"from the pocket by the end, goal behind the cart (FOLLOW walk)": [Vector3(1.8, 0.0, -2.1), Vector3(-2.3, 0.0, -0.8)],
}
const WALK_S := 8.0

func run() -> void:
	timeout_sec = 300.0
	SquadCommand.mode_override = "off" # staged checks: nobody gives orders
	var quick: Array = MatchModes.maps_for(&"koth")
	if quick.is_empty():
		check("a Quick map to walk on", false)
		return
	MatchModes.reset()
	NetBoot.options["mode"] = "koth"
	MapRegistry.select(quick[0])
	await boot(13)
	NetBoot.options.erase("mode")
	await park_all()
	var hill: CapturePoint = flags()[0] if not flags().is_empty() else null
	var bad := []
	var walks := 0
	for team: int in [0, 1]:
		var cart := depot().cart_of_team(team)
		var pad := depot().camp_pad(team).origin
		if cart == null or flat(cart.global_position, pad) > 0.5:
			bad.append("team %d: no cart on its pad %s" % [team, str(pad)])
			continue
		var side := -1.0 if pad.x > 0.0 else 1.0
		var walker: BaseCharacter = characters().filter(func(c: BaseCharacter) -> bool: return c.team != team and not c is Player)[0]
		for way: String in WAYS:
			var w: Array = WAYS[way]
			var from := open_spot(pad + Vector3(w[0].x * side, 0.0, w[0].z))
			var to := open_spot(pad + Vector3(w[1].x * side, 0.0, w[1].z))
			var got: Array = await _walk_by(cart, walker, from, to, hill)
			walks += 1
			print("WALK %s cart %d, %s: %.1f s, %.2f m deep, ended at %s" % [MapRegistry.active().id, team, way, got[0], got[1], str(got[2])])
			if got[0] < 0.0 or got[0] >= WALK_S or got[1] >= 0.1:
				bad.append("cart %d at %s, %s: %.1f s, %.2f m deep, ended at %s" % [team, str(pad.snapped(Vector3.ONE * 0.1)), way, got[0], got[1], str(got[2].snapped(Vector3.ONE * 0.1))])
	check("a walker past the end of a cart parked on its camp pad by cover gets round within %.0f s and never into the cart (%s, %d walks)" % [WALK_S, String(quick[0]), walks],
		walks == 4 and bad.is_empty(), str(bad))
	await _freed_cart()
	await unboot()
	MatchModes.reset()
	MapRegistry.reset()
	SquadCommand.mode_override = ""

## A bot on its way to a seat whose cart is freed (wrecked and cleared, abandoned) drops the walk at its next think.
## CartBot._walk_to cast the plan's cart before its validity check: "Trying to cast a freed object" stopped the call
## each tick and the plan was never dropped (669 errors in one koth replay, feature intfix4 session 5).
func _freed_cart() -> void:
	var team := 0
	var spare := depot().spawn(team, depot().camp_pad(team).translated(Vector3(0.0, 0.0, -6.0)))
	var bot: BaseCharacter = blue_bots()[0]
	var brain := brain_of(bot)
	brain.set_meta(CartBot.WALK, {"cart": spare, "seat": MuleCart.DRIVER, "until": gm.match_time + CartBot.CLAIM_SECONDS})
	depot().remove(spare)
	await frames(2)
	var freed := not is_instance_valid(spare)
	CartBot.think(brain, null, TICK)
	check("a bot whose cart is freed on its way to the seat drops the walk at its next think",
		freed and not brain.has_meta(CartBot.WALK), "cart freed: %s, walk kept: %s" % [freed, brain.has_meta(CartBot.WALK)])
	CartBot.forget(brain)

## The cart suite's _walk_past with the walk's flag given (the Quick map has no "bravo"): [seconds to within 2.5 m
## (-1: never), the deepest into the cart's body, where it ended]
func _walk_by(cart: MuleCart, bot: BaseCharacter, from: Vector3, to: Vector3, goal_flag: CapturePoint) -> Array:
	place(bot, from, rad_to_deg(yaw_towards(from, to)))
	var brain := brain_of(bot)
	brain.reset()
	for board in get_nodes_in_group(&"role_spot_board"): # lane deadeye: as bot_contract B2: a spot on the board is noticed wherever the walker looks; the last walk's walker, left 35 m off in plain sight, stood marked and the walker fought it instead of walking
		(board.get("spots") as Dictionary).clear()
	if Roles.state(bot): Roles.state(bot).tool_cooldown = WALK_S + 2.0 # lane deadeye: a staged walk; a Deadeye walker's Spyglass Mark (through cover, D-4) made it notice a parked foe and fight instead
	brain.set_physics_process(true)
	bot.set_physics_process(true)
	brain._route = [to]
	brain.nav_agent.target_position = to
	brain.target_flag = goal_flag # NAVIGATE needs a flag; the route's last point is the walk's end
	brain.current_state = BotBrain.State.NAVIGATE
	var deepest := 0.0
	var reached := -1.0
	for i in roundi(WALK_S / TICK) + 60:
		await physics_frame
		deepest = maxf(deepest, cart.overlap_depth(bot.global_position, 0.4))
		if flat(bot.global_position, to) < 2.5:
			reached = i * TICK
			break
	var end_at := bot.global_position
	brain.set_physics_process(false)
	bot.set_physics_process(false)
	await frames(1)
	return [reached, deepest, end_at]
