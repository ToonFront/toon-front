extends "res://tests/suites/cart_skirt.gd"
# Feature pinbot: the pinned bot of sim_match_afk_1 (seed 101, Cove, t 308-321) re-staged, ALONE in its own process (a walk
# after another walk starts on other floats: feature unstick-13's trap). Two empty carts parked touching (cart_skirt's
# POCKET axes), the walker at the pin (-24.97, 3.60) to cart_skirt walk 5's goal past both carts. On the base it stands
# there (cart_skirt walk 5 alone: 7.48 s, feature unstick; after walks 1-4: 9 s at the pin, greedy every frame).
# The arrival itself (unstick HANDOFF15 facts 3, 7: from (-26.62, 1.41) with the skirt on) does not re-stage: on the base
# and the head alike the walker went SW round the south cart and reached in 3.42 s, never nearer the pin than 2.75 m
# (pinbot-1 .runs/arrB.log, pinbot-2 Modal run-20261125-071350): the match's agent path and skirt state at t=306.95 are
# not rebuilt by a fresh plan. So the staged pin starts at the pin, as walk 5 does, alone.
# Preconditions, printed: the carts where they were put, touching nothing of the map, the slot narrower than a walker,
# the navmesh path through a body, the walker at the pin.
# Bars (BotPinNet, scripts/bot_pin_net.gd): the walker gets past both carts' skirt boxes in WALK_LIMIT_S, never stands
# STAND_MAX_S or more within STALL_M of one spot, and is pinned (moved under STALL_M in the last 1.5 s) at most
# PINNED_MAX_S in all past the net's windows. STAND_MAX_S: the net's own window (1.5 s) plus 0.25 s for the back-out's first STALL_M (a walker
# at run speed covers 0.3 m in 0.06 s, from a stand about 0.2 s): a pin always lasts the window, a longer stand means
# the net did not act or did not hold. The stand under-counts a pin (the stuck watch's shifts move it 0.12-0.5 m and
# back): the pinned time counts that too.

const PIN := Vector2(-24.97, 3.60)
const ARRIVED_M := 0.5
const STAND_MAX_S := 1.75
## Pinned time in all: the ticks at which the walker moved under STALL_M in the last 1.5 s, so a pin counts only past
## the net's window, which it ends at its first such tick. 1.5 s in all: one more window, spread over every pin
## (the base: 8.58 s of a 15 s walk)
const PINNED_MAX_S := 1.5
const WINDOW_TICKS := 90
## The way round both carts (south round the south cart's end, then east) is about 16 m: 4 s at run speed, plus
## one pin window and a back-out each side
const WALK_LIMIT_S := 15.0

func run() -> void:
	timeout_sec = 240.0
	SquadCommand.mode_override = "off" # staged: nobody gives orders
	MapRegistry.select(&"cove")
	await boot(13)
	await park_all()
	var enemy := depot().cart_of_team(1)
	var nav_map := main_node.get_viewport().world_3d.navigation_map
	var bot: BaseCharacter = blue_bots()[0]
	for c: BaseCharacter in blue_bots():
		if c.character_name == "Hayes":
			bot = c
	var far := 0
	for c in characters(): # parked out of the walker's sight
		if c.team != bot.team:
			place(c, Vector3(80.0 + far * 1.5, 0.05, 80.0))
			far += 1
	var pair: Array[MuleCart] = [depot().cart_of_team(bot.team), enemy]
	for k in 2:
		var pa: Vector2 = POCKET[k * 2]
		var pb: Vector2 = POCKET[k * 2 + 1]
		var u := (pb - pa).normalized()
		var centre := (pa + pb) * 0.5
		var y := NavigationServer3D.map_get_closest_point(nav_map, Vector3(centre.x, 0.0, centre.y)).y
		pair[k].reset_at(Vector3(centre.x + u.x * -MuleCart.BODY_CENTER.z, y, centre.y + u.y * -MuleCart.BODY_CENTER.z), atan2(u.x, u.y))
		pair[k].pad = pair[k].global_transform
	await frames(6)
	var axes: Array = []
	var put_off := 0.0
	var hits := false
	for k in 2:
		var ends := pair[k].axis_ends()
		axes.append([Vector2(ends[0].x, ends[0].z), Vector2(ends[1].x, ends[1].z)])
		put_off = maxf(put_off, maxf((axes[k][0] as Vector2).distance_to(POCKET[k * 2]), (axes[k][1] as Vector2).distance_to(POCKET[k * 2 + 1])))
		hits = hits or _body_hits(pair[k], pair[1 - k])
	var slot := CartBot._segment_gap(axes[0][0], axes[0][1], axes[1][0], axes[1][1]) - 2.0 * MuleCart.BODY_RADIUS
	var from := NavigationServer3D.map_get_closest_point(nav_map, Vector3(PIN.x, 0.0, PIN.y))
	var path := NavigationServer3D.map_get_path(nav_map, from, NavigationServer3D.map_get_closest_point(nav_map, POCKET[5]), true)
	var cross := INF
	for k in path.size() - 1:
		for ax: Array in axes:
			cross = minf(cross, CartBot._segment_gap(Vector2(path[k].x, path[k].z), Vector2(path[k + 1].x, path[k + 1].z), ax[0], ax[1]))
	var box := MuleCart.BODY_RADIUS + CartBot.SKIRT_SIDE + 1.0
	var to := Vector3.INF
	for s in range(1, 200):
		var q := _flat2(_along(path, 0, s * 0.25))
		if axes.all(func(ax: Array) -> bool: return CartBot._point_gap(q, ax[0], ax[1]) > box):
			to = _along(path, 0, s * 0.25 + POCKET_PAST)
			break
	print("ARRIVAL %s carts %.2f m off where put, touch the map %s, slot %.2f m, path %.2f m off an axis, from %s to %s" % [bot.character_name,
		put_off, hits, slot, cross, str(from.snapped(Vector3.ONE * 0.01)), str(to.snapped(Vector3.ONE * 0.01))])
	var staged := put_off <= 0.25 and not hits and slot < 0.8 and cross < MuleCart.BODY_RADIUS and to.is_finite()
	check("staged:two carts parked touching (slot under a walker), the walker's navmesh path through a body", staged,
		"off %.2f, touch %s, slot %.2f, cross %.2f, end %s" % [put_off, hits, slot, cross, str(to)])
	if not staged:
		await unboot()
		return
	var got := await _arrive(bot, from, to)
	print("WALK pin: reached %.2f s, longest stand %.2f s at %s (starts %.2f s), pinned %.2f s in all, nearest the pin %.2f m, net fires %d, skirt greedy frames %d, ended at %s" % [
		got.reached, got.stand, str(got.stand_at), got.stand_from, got.pinned, got.pin_m, got.fires, got.greedy, str(got.end)])
	var real: bool = got.pin_m <= ARRIVED_M
	check("staged:the walker starts at the pin %s (within %.1f m)" % [str(PIN), ARRIVED_M], real, "nearest the pin %.2f m" % got.pin_m)
	# Expected fail: the net frees the walker, but the one-cart skirt has no way round two carts touching by a prop (the
	# reverted union route's job): it goes between the pin and the west corner. A pass prints its own PASS line.
	if real and got.reached >= 0.0:
		check("the pinned walker gets past both carts in %.0f s (expected fail: now passes)" % WALK_LIMIT_S, true, "reached %.2f s" % got.reached)
	else:
		known_issue("the pinned walker gets past both carts in %.0f s" % WALK_LIMIT_S, "reached %.2f s, ended at %s" % [got.reached, str(got.end)])
	check("the pinned walker never stands %.2f s within %.1f m of one spot (the net's 1.5 s window and the back-out's first steps)" % [STAND_MAX_S, STALL_M],
		real and got.stand < STAND_MAX_S, "stood %.2f s at %s" % [got.stand, str(got.stand_at)])
	check("the pinned walker is pinned (under %.1f m in 1.5 s) at most %.1f s in all" % [STALL_M, PINNED_MAX_S], real and got.pinned <= PINNED_MAX_S,
		"pinned %.2f s, net fires %d" % [got.pinned, got.fires])
	metric("pin_stand_s", got.stand)
	metric("pin_pinned_s", got.pinned)
	metric("pin_reached_s", got.reached)
	metric("pin_net_fires", got.fires)
	await unboot()
	MapRegistry.reset()
	SquadCommand.mode_override = ""

func _arrive(bot: BaseCharacter, from: Vector3, to: Vector3) -> Dictionary:
	place(bot, from, rad_to_deg(yaw_towards(from, to)))
	var brain := brain_of(bot)
	CartBot.forget(brain)
	brain.reset()
	brain.set_physics_process(true)
	bot.set_physics_process(true)
	brain._route = [to]
	brain.nav_agent.target_position = to
	brain.target_flag = flags()[0] # NAVIGATE needs a flag; the route's last point is the walk's end
	brain.current_state = BotBrain.State.NAVIGATE
	brain.set_meta(CartBot.LAST, BotBrain.State.NAVIGATE) # in the match it had walked a while: no seat to consider
	var fires0: int = brain.get_meta(&"pin_net_fires", 0)
	var got := {reached = -1.0, stand = 0.0, stand_at = Vector2.ZERO, stand_from = 0.0, pinned = 0.0, pin_m = INF, fires = 0, greedy = 0, end = Vector2.ZERO}
	var trail: Array[Vector2] = []
	var anchor := _flat2(from)
	var anchor_t := 0.0
	for i in roundi(WALK_LIMIT_S / TICK):
		await physics_frame
		var t := (i + 1) * TICK
		var me := _flat2(bot.global_position)
		if me.distance_to(anchor) > STALL_M:
			anchor = me
			anchor_t = t
		elif t - anchor_t > got.stand:
			got.stand = t - anchor_t
			got.stand_at = anchor.snapped(Vector2.ONE * 0.01)
			got.stand_from = anchor_t
		got.pin_m = minf(got.pin_m, me.distance_to(PIN))
		trail.append(me)
		if trail.size() > WINDOW_TICKS:
			trail.pop_front()
			if me.distance_to(trail[0]) < STALL_M:
				got.pinned += TICK
		if brain.has_meta(CartBot.SKIRT) and brain.get_meta(CartBot.SKIRT_BY, &"") == &"greedy":
			got.greedy += 1
		if me.distance_to(_flat2(to)) < 2.5:
			got.reached = t
			break
		if brain.current_state != BotBrain.State.NAVIGATE: # the end of its route (or a re-plan): send it again
			brain._route = [to]
			brain.nav_agent.target_position = to
			brain.current_state = BotBrain.State.NAVIGATE
	got.fires = int(brain.get_meta(&"pin_net_fires", 0)) - fires0
	got.end = _flat2(bot.global_position).snapped(Vector2.ONE * 0.01)
	brain.set_physics_process(false)
	bot.set_physics_process(false)
	CartBot.forget(brain)
	return got
