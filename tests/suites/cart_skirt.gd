extends "res://tests/suites/cart.gd"
# A walker goes round a parked cart whose end stands at a bend of its path in one go (feature intfix4, 2026-11-24). Found
# by feature siege (seed 8009, t 549-566, siege/.runs/stuck49.log): an abandoned red cart stood with its west end 0.5 m
# from the point where the walker's path turned round a prop. CartBot's skirt turned on and steered the walker to the
# box corner by that end; there the straight line to the path beyond the cart read open, so the skirt ended; the agent
# planned afresh on a navmesh that knows no cart, the new path ran through the cart's end again, and the skirt came back
# on. Skirt and repath took turns for 17 s; the walker kept moving, so no stuck watch fired.
# Here: Cove, at bends a probe found (intfix4 PROGRESS, session 8). For each walk: the navmesh path from `from` to
# `to`, its bend nearest the hint, and the enemy cart parked with one end END_PAST m past the bend on its outside, the
# body along the bisector of the turn (as siege's cart stood). Preconditions, each printed: the bend is there (TURN_MIN
# deg or more), the cart stands where it was put and touches nothing of the map, the planned path crosses the body,
# and the skirt turned on (its subject ran).
# Bar, two checks: never into the body and the skirt turns on at most FLIPS_MAX times (a walker goes round a cart once,
# and may meet it again once from the far side; the livelock turned it on 61-226 times), and the cart suite's own
# (within 2.5 m of the goal in WALK_S).
# Walk 3, Cove bend (-48.75, -44.5) (feature unstick): the skirt turned on once and took the near corner by the bend's
# prop, the only one in a straight line; both corners onward from it stood behind cover (NorthBushesAWest, the lane
# wall) and the walker pressed into the bushes (FAIL on the base: never within 2.5 m in 8 s). The way round is the slot
# between the cart's side and the wall, which only the navmesh sees: CartBot._corner_route takes the shortest path.

## [from, to, bend hint] on Cove (x, z)
const WALKS := [
	[Vector2(-24.31, -0.60), Vector2(-17.16, -4.84), Vector2(-18.0, 2.0)],
	[Vector2(-40.27, -18.32), Vector2(-32.21, -14.33), Vector2(-39.0, -15.0)],
	[Vector2(-42.51, -47.66), Vector2(-53.97, -46.52), Vector2(-48.75, -44.5)],
]
## Walk 4, the two-cart pocket (feature unstick; sim_match_afk_1 seed 101 t 307-320, unstick .runs/afkPH.log): two empty
## carts parked 0.17 m apart (one's side against the other's end) and a walker in the pocket between them, its navmesh
## path through the slot. The skirt planned round one cart: a navmesh leg through the other counted as open, and the
## walker turned between the way past the first cart's far end and the way through the second for 14 s.
## [own cart a, b, enemy cart a, b, from, the route point it walked to] on Cove (x, z): the probed axes and spots
const POCKET := [Vector2(-25.25, -1.81), Vector2(-23.94, 1.15), Vector2(-25.42, 1.59), Vector2(-23.16, 3.91),
	Vector2(-26.41, 1.15), Vector3(3.67, 4.15, 5.48)]
## The pocket walk ends this far along the navmesh path past both carts' skirt boxes
const POCKET_PAST := 1.0
## Walk 5, pinned north of the pocket (feature unstick; sim_match_afk_1 seed 101 t 307-321, unstick .runs/afkP10.raw): the
## same two carts; the walker left the pocket by the west corner of the north cart's a-end, then the skirt's greedy
## corner (no way round open: the far corner of that side, (-23.19, 6.60)) pushed it NNE into a static map body by
## the north cart's side, and it stood there 14 s (by=greedy the whole stall). From the probed spot, to the same goal.
const PINNED := Vector2(-24.97, 3.60)
## Walk 5's bar: the walker never stands this long within STALL_M of one spot while it walks (the brief: a greedy
## pinned for 1 s hands back; 0.5 s over that for the hand-back's own first steps)
const PIN_MAX_S := 1.5
const STALL_M := 0.3
const WALK_S := 8.0
const FLIPS_MAX := 2
const END_PAST := 0.5
const TURN_MIN := 30.0
## The legs either side of the bend are measured this far along the path
const LEG := 4.0

func run() -> void:
	timeout_sec = 300.0
	SquadCommand.mode_override = "off" # staged checks: nobody gives orders
	MapRegistry.select(&"cove")
	await boot(13)
	await park_all()
	var cart := depot().cart_of_team(1) # the enemy's cart: a blue walker would get on its own
	var nav_map := main_node.get_viewport().world_3d.navigation_map
	var bot: BaseCharacter = blue_bots()[0]
	var far := 0
	for c in characters(): # parked out of every walker's reach (50 m): a walker that sees one fights instead of walking
		if c.team != bot.team:
			place(c, Vector3(80.0 + far * 1.5, 0.05, 80.0))
			far += 1
	var unmet := []
	var bad := [] # into the body or the skirt on too often
	var late := [] # not within 2.5 m of the goal in WALK_S
	for w: Array in WALKS:
		var from := NavigationServer3D.map_get_closest_point(nav_map, Vector3(w[0].x, 0.0, w[0].y))
		var to := NavigationServer3D.map_get_closest_point(nav_map, Vector3(w[1].x, 0.0, w[1].y))
		var path := NavigationServer3D.map_get_path(nav_map, from, to, true)
		var i := _bend_near(path, w[2])
		if i < 0:
			unmet.append("no bend of %.0f deg within 1.5 m of %s" % [TURN_MIN, str(w[2])])
			continue
		var bend := path[i]
		var d1 := _flat2(bend - _along(path, i, -LEG)).normalized()
		var d2 := _flat2(_along(path, i, LEG) - bend).normalized()
		var u := (d1 - d2).normalized() # out of the turn, away from the prop it bends round
		var a := Vector2(bend.x, bend.z) + u * END_PAST
		var centre := a + u * (MuleCart.BODY_LENGTH * 0.5 - MuleCart.BODY_RADIUS)
		cart.reset_at(Vector3(centre.x + u.x * -MuleCart.BODY_CENTER.z, bend.y, centre.y + u.y * -MuleCart.BODY_CENTER.z), atan2(u.x, u.y))
		cart.pad = cart.global_transform # not abandoned: the depot leaves it where it stands
		await frames(6)
		var ends := cart.axis_ends()
		var ea := Vector2(ends[0].x, ends[0].z)
		var eb := Vector2(ends[1].x, ends[1].z)
		var cross := INF
		for k in path.size() - 1:
			cross = minf(cross, CartBot._segment_gap(Vector2(path[k].x, path[k].z), Vector2(path[k + 1].x, path[k + 1].z), ea, eb))
		var where := "bend %s" % str(Vector2(bend.x, bend.z).snapped(Vector2.ONE * 0.01))
		if ea.distance_to(a) > 0.25 or _body_hits(cart) or cross >= MuleCart.BODY_RADIUS:
			unmet.append("%s: cart end %.2f m off where it was put, touches the map %s, path %.2f m off the axis" % [where, ea.distance_to(a), _body_hits(cart), cross])
			continue
		var got: Array = await _walk_flips(cart, bot, from, to)
		print("WALK cove %s: %.1f s, %.2f m deep, skirt on %d times, ended at %s, %d frames in combat, steered by the route %d frames, by the greedy corner %d" % [where, got[0], got[1], got[3], str(got[2].snapped(Vector3.ONE * 0.01)), got[4], got[5], got[6]])
		if got[3] == 0:
			unmet.append("%s: the skirt never turned on" % where)
		elif got[4] > 0:
			unmet.append("%s: the walker met an enemy (%d frames in combat): it did not walk" % [where, got[4]])
		else:
			var line := "%s: %.1f s, %.2f m deep, skirt on %d times, ended at %s" % [where, got[0], got[1], got[3], str(got[2].snapped(Vector3.ONE * 0.1))]
			if got[1] >= 0.1 or got[3] > FLIPS_MAX:
				bad.append(line)
			if got[0] < 0.0 or got[0] >= WALK_S:
				late.append(line)
	await _pocket(cart, bot, nav_map, unmet, bad, late)
	var pin_bad: Array = []
	var pin_late: Array = []
	await _pocket(cart, bot, nav_map, unmet, pin_bad, pin_late, PINNED, "pinned")
	# Walk 5 expected fail. The pin net (BotPinNet, feature pinbot) ends each stand at its 1.5 s window, but the one-cart skirt has
	# no way round two carts touching by a prop: the walker goes between the pin and the west corner (tests/suites/pin_arrival.gd)
	if pin_bad.is_empty() and pin_late.is_empty():
		check("walk 5 (pinned north of the pocket) stands under %.1f s and gets within 2.5 m of its goal in %.0f s (expected fail: now passes)" % [PIN_MAX_S, WALK_S], unmet.is_empty(), str(unmet))
	else:
		known_issue("walk 5 (pinned north of the pocket) stands under %.1f s and gets within 2.5 m of its goal in %.0f s" % [PIN_MAX_S, WALK_S], str(pin_bad + pin_late))
	check("staged:a cart's end %.1f m past a bend of the walker's path, the path through its body, the skirt turned on (%d walks; and the two-cart pocket)" % [END_PAST, WALKS.size()],
		unmet.is_empty(), str(unmet))
	check("a walker round a cart parked at a bend of its path never goes into the cart and the skirt turns on at most %d times" % FLIPS_MAX,
		unmet.is_empty() and bad.is_empty(), str(bad))
	check("a walker round a cart parked at a bend of its path gets within 2.5 m of its goal in %.0f s" % WALK_S,
		unmet.is_empty() and late.is_empty(), str(late))
	await unboot()
	MapRegistry.reset()
	SquadCommand.mode_override = ""

## Walk 4 (POCKET): both carts at the probed axes, the walker from the pocket to the point POCKET_PAST m along its
## navmesh path past both skirt boxes. Preconditions, printed: each cart where it was put and touching nothing of the
## map, the slot between the bodies narrower than a walker, the path through a body or the slot, the skirt on.
## Walk 5 (PINNED) is the same walk from `start`, with one more bar: no stall of PIN_MAX_S or more.
func _pocket(enemy: MuleCart, bot: BaseCharacter, nav_map: RID, unmet: Array, bad: Array, late: Array, start: Vector2 = POCKET[4], tag: String = "pocket") -> void:
	var pair: Array[MuleCart] = [depot().cart_of_team(bot.team), enemy]
	for k in 2:
		var pa: Vector2 = POCKET[k * 2]
		var pb: Vector2 = POCKET[k * 2 + 1]
		var u := (pb - pa).normalized()
		var centre := (pa + pb) * 0.5
		var y := NavigationServer3D.map_get_closest_point(nav_map, Vector3(centre.x, 0.0, centre.y)).y
		pair[k].reset_at(Vector3(centre.x + u.x * -MuleCart.BODY_CENTER.z, y, centre.y + u.y * -MuleCart.BODY_CENTER.z), atan2(u.x, u.y))
		pair[k].pad = pair[k].global_transform # not abandoned: the depot leaves it where it stands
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
	var from := NavigationServer3D.map_get_closest_point(nav_map, Vector3(start.x, 0.0, start.y))
	var path := NavigationServer3D.map_get_path(nav_map, from, NavigationServer3D.map_get_closest_point(nav_map, POCKET[5]), true)
	var cross := INF
	for k in path.size() - 1:
		for ax: Array in axes:
			cross = minf(cross, CartBot._segment_gap(Vector2(path[k].x, path[k].z), Vector2(path[k + 1].x, path[k + 1].z), ax[0], ax[1]))
	var box := MuleCart.BODY_RADIUS + CartBot.SKIRT_SIDE + 1.0
	var to := Vector3.INF
	for s in range(1, 200):
		var p := _along(path, 0, s * 0.25)
		var q := Vector2(p.x, p.z)
		if axes.all(func(ax: Array) -> bool: return CartBot._point_gap(q, ax[0], ax[1]) > box):
			to = _along(path, 0, s * 0.25 + POCKET_PAST)
			break
	var where := "%s %s" % [tag, str(start)]
	print("POCKET carts %.2f m off where put, touch the map %s, slot %.2f m, path %.2f m off an axis, from %s to %s, path %s" % [put_off, hits, slot, cross,
		str(from.snapped(Vector3.ONE * 0.01)), str(to.snapped(Vector3.ONE * 0.01)), str(Array(path).map(func(p: Vector3) -> Vector3: return p.snapped(Vector3.ONE * 0.01)))])
	if put_off > 0.25 or hits or slot >= 0.8 or cross >= MuleCart.BODY_RADIUS or not to.is_finite():
		unmet.append("%s: carts %.2f m off where put, touch the map %s, slot %.2f m, path %.2f m off an axis, end %s" % [where, put_off, hits, slot, cross, str(to)])
		return
	var got: Array = await _walk_flips(enemy, bot, from, to, pair[0])
	print("WALK cove %s: %.1f s, %.2f m deep, skirt on %d times, ended at %s, %d frames in combat, steered by the route %d frames, by the greedy corner %d" % [where, got[0], got[1], got[3], str(got[2].snapped(Vector3.ONE * 0.01)), got[4], got[5], got[6]])
	var line := "%s: %.1f s, %.2f m deep, skirt on %d times, ended at %s" % [where, got[0], got[1], got[3], str(got[2].snapped(Vector3.ONE * 0.1))]
	if got[3] == 0:
		unmet.append("%s: the skirt never turned on" % where)
	elif got[4] > 0:
		unmet.append("%s: the walker met an enemy (%d frames in combat): it did not walk" % [where, got[4]])
	else:
		if got[1] >= 0.1 or got[3] > FLIPS_MAX:
			bad.append(line)
		if got[0] < 0.0 or got[0] >= WALK_S:
			late.append(line)
		if tag == "pinned":
			print("PINNED longest stand %.2f s within %.1f m (bar < %.1f s), greedy frames %d" % [got[7], STALL_M, PIN_MAX_S, got[6]])
			if got[7] >= PIN_MAX_S:
				bad.append("%s: stood %.2f s within %.1f m of one spot" % [where, got[7], STALL_M])

## The index of the path's bend of TURN_MIN deg or more nearest `hint` (within 1.5 m), or -1
func _bend_near(path: PackedVector3Array, hint: Vector2) -> int:
	var best := -1
	var best_d := 1.5
	for i in range(1, path.size() - 1):
		var d1 := _flat2(path[i] - _along(path, i, -LEG)).normalized()
		var d2 := _flat2(_along(path, i, LEG) - path[i]).normalized()
		var d := Vector2(path[i].x, path[i].z).distance_to(hint)
		if d <= best_d and absf(rad_to_deg(d1.angle_to(d2))) >= TURN_MIN:
			best = i
			best_d = d
	return best

func _flat2(v: Vector3) -> Vector2:
	return Vector2(v.x, v.z)

## The point `dist` metres along the path from point i (negative: back)
func _along(path: PackedVector3Array, i: int, dist: float) -> Vector3:
	var left := absf(dist)
	var step := 1 if dist > 0.0 else -1
	var at := path[i]
	var j := i
	while j + step >= 0 and j + step < path.size():
		var nxt := path[j + step]
		var seg := at.distance_to(nxt)
		if seg >= left:
			return at.lerp(nxt, left / seg)
		left -= seg
		at = nxt
		j += step
	return at

## True when the cart's body (a capsule along its axis, lifted 0.15 m) touches a map collider other than itself (and
## `also`, the other cart of the pocket)
func _body_hits(cart: MuleCart, also: MuleCart = null) -> bool:
	var ends := cart.axis_ends()
	var cap := CapsuleShape3D.new()
	cap.radius = MuleCart.BODY_RADIUS
	cap.height = MuleCart.BODY_LENGTH
	var along: Vector3 = (ends[1] - ends[0]).normalized()
	var side := along.cross(Vector3.UP).normalized()
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = cap
	var mid: Vector3 = (ends[0] + ends[1]) * 0.5
	q.transform = Transform3D(Basis(side, along, side.cross(along)), Vector3(mid.x, cart.global_position.y + MuleCart.BODY_CENTER.y + 0.15, mid.z))
	q.collision_mask = 1
	q.exclude = [cart.get_rid()] if also == null else [cart.get_rid(), also.get_rid()]
	return not cart.get_world_3d().direct_space_state.intersect_shape(q, 4).is_empty()

## [seconds to within 2.5 m (-1: never), deepest into the body, where it ended, times the skirt turned on, frames in
## combat, skirt frames steered by CartBot's route, skirt frames steered by its greedy corner]
## `also`: a second cart (the pocket), counted in "deepest"; the walker is then on its way already (it was walking when
## it met the pocket), so it does not board its own cart beside it on entering NAVIGATE
func _walk_flips(cart: MuleCart, bot: BaseCharacter, from: Vector3, to: Vector3, also: MuleCart = null) -> Array:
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
	if also != null:
		brain.set_meta(CartBot.LAST, BotBrain.State.NAVIGATE)
	var deepest := 0.0
	var reached := -1.0
	var flips := 0
	var fought := 0
	var was := false
	var by := {&"route": 0, &"greedy": 0}
	var anchor := from
	var still := 0.0
	var stall := 0.0 # the longest stand within STALL_M of one spot
	for i in roundi(WALK_S / TICK) + 60:
		await physics_frame
		deepest = maxf(deepest, cart.overlap_depth(bot.global_position, 0.4))
		if flat(bot.global_position, anchor) > STALL_M:
			anchor = bot.global_position
			still = 0.0
		else:
			still += TICK
			stall = maxf(stall, still)
		if also != null:
			deepest = maxf(deepest, also.overlap_depth(bot.global_position, 0.4))
		var on := brain.has_meta(CartBot.SKIRT)
		if on and not was:
			flips += 1
		if on and by.has(brain.get_meta(CartBot.SKIRT_BY, &"")):
			by[brain.get_meta(CartBot.SKIRT_BY)] += 1
		was = on
		if flat(bot.global_position, to) < 2.5:
			reached = i * TICK
			break
		if brain.current_state == BotBrain.State.COMBAT:
			fought += 1
		if brain.current_state != BotBrain.State.NAVIGATE: # it reached the end of its route (or re-planned): send it again
			brain._route = [to]
			brain.nav_agent.target_position = to
			brain.current_state = BotBrain.State.NAVIGATE
	var end_at := bot.global_position
	brain.set_physics_process(false)
	bot.set_physics_process(false)
	CartBot.forget(brain)
	await frames(1)
	return [reached, deepest, end_at, flips, fought, by[&"route"], by[&"greedy"], stall]
