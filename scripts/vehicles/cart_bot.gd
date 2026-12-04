class_name CartBot
extends RefCounted
# How bots use the mule cart (M13): one simple rule, so every seeded sim plays with the carts in it. BotBrain asks
# `think` each tick right after it has looked for a target; true means the cart has this tick (the brain's own state
# machine and its step are skipped).
#   board   A bot that sets out (enters NAVIGATE) for a flag more than TRIP_MIN away, with its team's cart standing
#           within BOARD_RANGE, claims a seat (the reins first) and walks to the cart. An enemy in sight, or the claim
#           running out, ends the walk: the brain takes over again.
#   drive   The driver waits up to WAIT_SECONDS for the riders who claimed a seat, then drives to its flag along the
#           walkers' navmesh path (pure pursuit, slower in sharp bends; stuck, it backs out). ARRIVE metres from the
#           flag it stops and everyone gets off and goes on on foot. The driver does not fight.
#   ride    A passenger fights from its seat as it would on foot: the brain runs, step_movement holds the body on the
#           seat. With nobody at the reins it takes them; with a human driver it gets off when the cart has stood still
#           STAND_OFF seconds.

const TRIP_MIN: float = 30.0
const BOARD_RANGE: float = 14.0
const CLAIM_SECONDS: float = 7.0
const WAIT_SECONDS: float = 2.0
## Riders get off this far from the flag (flat): outside its 7.5 m circle, so the cart never parks in the fight
const ARRIVE: float = 13.0
## Pure pursuit: the cart steers at the point this far along its road (measured along the road, so a bend is cut by at
## most a 4 m chord: 1.4 m at a right angle, inside the roads' 1.5 m clearance, CartRoads)
const LOOKAHEAD: float = 4.0
## A road that ends short of the flag (props round it) ends the ride this near its end
const ROAD_END: float = 2.5
## After everyone got off, the cart rests this long before bots claim it again (a wedged cart is not boarded again at
## once: the bots walk on)
const REST_SECONDS: float = 10.0
const REST := &"cart_rest_until"
const REPLAN_SECONDS: float = 1.0
const STUCK_SPEED: float = 0.8
const STUCK_SECONDS: float = 0.8
const BACK_SECONDS: float = 0.9
const GIVE_UP_BACKS: int = 2
## After a back-up the driver does not drive the same line again (koth seed 1005: four back-ups into one blocker by the
## camp pad, 10 s on one spot; feature unstick): it aims SIDE_M to the left of the road after the first back-up, to the
## right after the second, for SIDE_SECONDS; a third stall and everyone walks
const SIDE_M: float = 3.0
const SIDE_SECONDS: float = 2.0
## A stall this far from the last one is a new blocker: the back-up count starts again
const NEW_STALL_M: float = 4.0
const STAND_OFF: float = 2.0
const REINS_AFTER: float = 0.6

const S := BotBrain.State
const WALK := &"cart_walk" # {cart, seat, until}: on the way to a claimed seat
const DRIVE := &"cart_drive" # {goal, path, replan, stuck, back, backs}: at the reins
const RIDE := &"cart_ride" # {still, no_driver}: on a passenger seat
const LAST := &"cart_last_state"

static func think(brain: BotBrain, seen: BaseCharacter, delta: float) -> bool:
	var unit := brain.bot_character
	var depot := CartDepot.of(unit)
	if depot == null or depot.gm == null:
		return false
	var now: float = depot.gm.match_time
	var cart: MuleCart = unit.ride if is_instance_valid(unit.ride) else null
	if cart != null:
		_forget(brain, WALK)
		if cart.driver() == unit:
			_forget(brain, RIDE)
			_drive(brain, cart, now, delta)
			return true
		_forget(brain, DRIVE)
		_ride_along(brain, cart, now, delta)
		return false
	_forget(brain, DRIVE)
	_forget(brain, RIDE)
	if brain.has_meta(WALK):
		return _walk_to(brain, brain.get_meta(WALK), seen, now, delta)
	var entering: bool = brain.current_state == S.NAVIGATE and int(brain.get_meta(LAST, -1)) != S.NAVIGATE
	brain.set_meta(LAST, brain.current_state)
	if entering and seen == null:
		_consider(brain, depot, now)
		if brain.has_meta(WALK):
			return false # it walks to the seat from the next tick
	return _skirt_carts(brain, depot, seen, delta)

# ---- board ---------------------------------------------------------------------------------------

static func _consider(brain: BotBrain, depot: CartDepot, now: float) -> void:
	var unit := brain.bot_character
	var goal := brain.target_flag
	if goal == null or not is_instance_valid(goal):
		return
	var trip := _flat(unit.global_position, goal.global_position)
	if trip < TRIP_MIN:
		return
	var cart := depot.cart_of_team(unit.team)
	if cart == null or cart.wrecked or absf(cart.speed) > 1.0 or _flat(unit.global_position, cart.global_position) > BOARD_RANGE:
		return
	if now < float(cart.get_meta(REST, -1.0)):
		return
	if _flat(cart.global_position, goal.global_position) > trip + 4.0: # the cart is no way toward the flag
		return
	if cart.driver() != null and not cart.driver().has_node("BotBrain") and cart.free_seat() == MuleCart.DRIVER:
		return
	var seat := cart.claim(unit, now + CLAIM_SECONDS, now)
	if seat < 0:
		return
	brain.set_meta(WALK, {"cart": cart, "seat": seat, "until": now + CLAIM_SECONDS})

static func _walk_to(brain: BotBrain, plan: Dictionary, seen: BaseCharacter, now: float, delta: float) -> bool:
	var unit := brain.bot_character
	var cart: MuleCart = plan.cart if is_instance_valid(plan.cart) else null # a cast of a freed cart stops the call
	if cart == null or not is_instance_valid(cart) or cart.wrecked or seen != null or now > float(plan.until) or absf(cart.speed) > 1.5:
		_drop(brain, cart)
		return false
	if cart.in_reach(unit.global_position, CartDepot.BOARD_REACH - MuleCart.BODY_RADIUS - 0.2):
		var seat := cart.board(unit, int(plan.seat))
		if seat < 0:
			seat = cart.board(unit)
		_drop(brain, cart)
		if seat == MuleCart.DRIVER:
			cart.depart_at = now + WAIT_SECONDS
		return seat >= 0
	# walk to the near side of the cart
	var left := cart.global_transform * Vector3(-1.7, 0.0, 0.6)
	var right := cart.global_transform * Vector3(1.7, 0.0, 0.6)
	var spot := left if unit.global_position.distance_squared_to(left) < unit.global_position.distance_squared_to(right) else right
	if _flat(unit.global_position, spot) < 3.0:
		var to := spot - unit.global_position
		to.y = 0.0
		brain._wish_velocity = to.normalized() * BaseCharacter.RUN_SPEED
		brain._turn_toward(to.normalized(), brain.difficulty.turn_rate_travel, delta)
	else:
		if brain._route.size() != 1 or _flat(brain._route[0], spot) > 1.0:
			brain._route = [brain._on_navmesh(spot)]
			brain.nav_agent.target_position = brain._route[0]
		brain._follow_route(1.0, delta)
	unit.step_movement(brain._wish_velocity, delta)
	brain.watch_for_stuck(delta, brain._wish_velocity)
	return true

static func _drop(brain: BotBrain, cart: MuleCart) -> void:
	if cart != null and is_instance_valid(cart):
		cart.release(brain.bot_character)
	_forget(brain, WALK)

## Drops everything the cart rule remembers for this bot (its claim too): a death, a test that wakes it afresh
static func forget(brain: BotBrain) -> void:
	if brain.has_meta(WALK):
		var cart = (brain.get_meta(WALK) as Dictionary).get("cart")
		if cart != null and is_instance_valid(cart):
			(cart as MuleCart).release(brain.bot_character)
	for key in [WALK, DRIVE, RIDE, SKIRT, SKIRT_DONE, SKIRT_GRAPH, SKIRT_BY, LAST]:
		_forget(brain, key)

static func _forget(brain: BotBrain, key: StringName) -> void:
	if brain.has_meta(key):
		brain.remove_meta(key)

# ---- walkers go round a cart ------------------------------------------------------------------------
# The navmesh is baked at load and knows nothing of the carts: a path can run straight through one. A walker whose
# next few metres cross a cart's body is steered by hand round a box about the body (its corners SKIRT_SIDE off the
# axis, sideways and past each end), corner to corner, the way that is shorter to the path beyond the cart, until its
# own way is clear again. Steering, not a route waypoint: BotBrain drops a route point WAYPOINT_REACHED (3 m) short,
# and a detour dropped that early left a walker pressed against a parked cart's side for 20 s (sim_match seed 1, Cove).

const SKIRT_LOOK: float = 4.0
## The way is blocked when its next SKIRT_LOOK metres come this near the body (a walker is 0.4 m wide)
const SKIRT_CLEAR: float = 0.55
## The box's corners: this far off the axis sideways and past each end of it
const SKIRT_SIDE: float = 1.9
## A straight line is open when it keeps this far off the body: under a walker's 0.4 m, so a walker pressed against
## the side still sees the corners along it (it slides there)
const SKIRT_SEE: float = 0.3
## A corner this near is reached: the next one (or the path) takes over
const SKIRT_AT: float = 0.6
## A corner the navmesh puts further than this from where it is stands in a prop: not a way round
const SKIRT_OFF_MESH: float = 0.5
## The straight line to a corner is swept with the walker's capsule this far off the ground (_open_way)
const SKIRT_LIFT: float = 0.25
## A corner with cover before it costs this much more: taken only when no corner is open, so the sweep orders the
## corners and never leaves a walker fewer of them than it had before the sweep
const SKIRT_BLOCKED: float = 1000.0
const SKIRT := &"cart_skirt" # set while it steers round a cart
## The box corners reached on this way round (Array[Vector2]): never taken again until the skirt ends. Without it a
## walker at the corner by a cart's end at a path bend went back to it as soon as it left it (its straight line to
## the goal, through the prop the path bends round, made it the cheapest) and dithered there (cart_skirt)
const SKIRT_DONE := &"cart_skirt_done"

## True when it steered the walker this tick
static func _skirt_carts(brain: BotBrain, depot: CartDepot, seen: BaseCharacter, delta: float) -> bool:
	var steered := _skirt_step(brain, depot, seen, delta)
	if steered:
		brain.set_meta(SKIRT, true)
	elif brain.has_meta(SKIRT):
		# round it: the agent still aims at the path point it had before the cart (now behind), so it plans afresh
		brain.remove_meta(SKIRT)
		_forget(brain, SKIRT_DONE)
		_forget(brain, SKIRT_GRAPH)
		if not brain._route.is_empty():
			brain.nav_agent.target_position = brain._route[0]
	return steered

static func _skirt_step(brain: BotBrain, depot: CartDepot, seen: BaseCharacter, delta: float) -> bool:
	var state := brain.current_state
	if not state in [S.NAVIGATE, S.RETREAT_BANDAGE, S.TAKE_COVER] or brain._route.is_empty():
		return false
	if seen != null and state != S.RETREAT_BANDAGE:
		return false # the brain engages what it sees first
	var unit := brain.bot_character
	var here := unit.global_position
	var me := Vector2(here.x, here.z)
	var clear := MuleCart.BODY_RADIUS + SKIRT_CLEAR
	for cart in depot.carts:
		if not is_instance_valid(cart) or _flat(cart.global_position, here) > MuleCart.BODY_LENGTH + SKIRT_SIDE:
			continue
		var ends := cart.axis_ends()
		var a := Vector2(ends[0].x, ends[0].z)
		var b := Vector2(ends[1].x, ends[1].z)
		var beyond := _beyond(brain, a, b)
		var others := _other_axes(depot, cart)
		if brain.has_meta(SKIRT):
			# on the way round: until the straight line to the path beyond the cart is open and the path the agent
			# will plan from here keeps clear of the body too (_planned_clear)
			if _segment_gap(me, beyond, a, b) > clear and _planned_clear(brain, here, a, b, clear + SKIRT_HOLD):
				continue
		else:
			var next := brain.nav_agent.get_next_path_position()
			var way := Vector2(next.x - here.x, next.z - here.z)
			if way.length() < 0.05 or _segment_gap(me, me + way.normalized() * SKIRT_LOOK, a, b) > clear:
				continue
		if _point_gap(beyond, a, b) < MuleCart.BODY_RADIUS + SKIRT_SIDE and me.distance_to(beyond) < 4.0:
			continue # its goal is at the cart itself: nothing to go round
		var corner := _next_corner(brain, cart, me, beyond, a, b, others)
		brain.set_meta(BotPinNet.AIM, corner) # what pinned it, should it stand pinned (scripts/bot_pin_net.gd)
		# a back-out the stuck watch started (BotBrain.unstick -> BotBackOut.start) comes first: the skirt steers by
		# itself, and before this its point stood unused until it timed out (feature unstick, the two-cart pocket)
		var aim := BotBackOut.steer(brain, Vector3(corner.x, here.y, corner.y))
		var to := Vector2(aim.x - here.x, aim.z - here.z)
		var dir := Vector3(to.x, 0.0, to.y).normalized()
		var speed_scale: float = {S.NAVIGATE: brain.difficulty.travel_speed_scale, S.RETREAT_BANDAGE: brain.difficulty.retreat_speed_scale}.get(state, 1.0)
		brain._wish_velocity = dir * BaseCharacter.RUN_SPEED * speed_scale
		brain._turn_toward(dir, brain.difficulty.turn_rate_travel, delta)
		unit.step_movement(brain._wish_velocity, delta)
		brain.watch_for_stuck(delta, brain._wish_velocity)
		return true
	return false

## The skirt ends only when the planned path keeps this much more than the on test's clear off the body
const SKIRT_HOLD: float = 0.3

## The skirt ended when the straight line to the path beyond the cart was open, but the agent then plans afresh on a
## navmesh that knows no cart: round a prop corner by the cart's end that path ran through the end again, the on test
## fired at once, and skirt and repath took turns for 17 s (siege seed 8009, an abandoned cart; feature intfix4 session 8).
## True when the path the agent will plan from `here` to its route point keeps `room` off the body: the on test's look
## (SKIRT_LOOK m toward the first point past path_desired_distance) and every leg until the path is past the box.
static func _planned_clear(brain: BotBrain, here: Vector3, a: Vector2, b: Vector2, room: float) -> bool:
	var agent := brain.nav_agent
	var path := NavigationServer3D.map_get_path(agent.get_navigation_map(), here, brain._route[0], true, agent.navigation_layers)
	var me := Vector2(here.x, here.z)
	for p in path:
		var q := Vector2(p.x, p.z)
		if q.distance_to(me) > agent.path_desired_distance:
			if _segment_gap(me, me + (q - me).normalized() * SKIRT_LOOK, a, b) <= room:
				return false
			break
	var walked := 0.0
	for k in range(1, path.size()):
		var p := Vector2(path[k - 1].x, path[k - 1].z)
		var q := Vector2(path[k].x, path[k].z)
		if _segment_gap(p, q, a, b) <= room:
			return false
		walked += p.distance_to(q)
		if walked > SKIRT_PLAN_M:
			return true
	return true

## _planned_clear reads the planned path this far (about half the way round a skirt box): a path that leaves the box
## and comes back into it within this is through the cart, not round it. It stopped at the first point past the box
## before, and in the two-cart pocket a path that dipped 0.01 m out past the box's south edge and turned back north
## through the slot ended the skirt there; skirt and repath took turns for 8 s (feature unstick, tests/suites/cart_skirt.gd)
const SKIRT_PLAN_M: float = 12.0

## Where the walker's path leaves the cart's box behind (its route's point when the path ends inside it)
static func _beyond(brain: BotBrain, a: Vector2, b: Vector2) -> Vector2:
	var path := brain.nav_agent.get_current_navigation_path()
	for k in range(brain.nav_agent.get_current_navigation_path_index(), path.size()):
		var p := Vector2(path[k].x, path[k].z)
		if _point_gap(p, a, b) > MuleCart.BODY_RADIUS + SKIRT_SIDE + 1.0:
			return p
	return Vector2(brain._route[0].x, brain._route[0].z)

## The box corner to head for: the first step of the shortest way round (_corner_route). No way round open: one the
## walker sees, not reached, on the navmesh, on the shorter way to `goal` (through one more corner when the goal is
## not in sight from it), one that no cover stops it short of on the straight line first (_open_way). None in sight
## (pressed into a corner of props): straight away from the body.
static func _next_corner(brain: BotBrain, cart: MuleCart, me: Vector2, goal: Vector2, a: Vector2, b: Vector2, others: Array = []) -> Vector2:
	var along := (b - a).normalized()
	var normal := Vector2(-along.y, along.x)
	var corners: Array[Vector2] = [a - along * SKIRT_SIDE + normal * SKIRT_SIDE, a - along * SKIRT_SIDE - normal * SKIRT_SIDE,
		b + along * SKIRT_SIDE + normal * SKIRT_SIDE, b + along * SKIRT_SIDE - normal * SKIRT_SIDE]
	var linked := [[1, 2], [0, 3], [0, 3], [1, 2]] # each corner's neighbours round the box
	var see := MuleCart.BODY_RADIUS + SKIRT_SEE
	var y := brain.bot_character.global_position.y
	var best := Vector2.INF
	var best_cost := INF
	var done: Array = brain.get_meta(SKIRT_DONE, [])
	brain.set_meta(SKIRT_DONE, done)
	# a corner in a prop's margin moves to the navmesh's nearest point while that keeps clear of the body (the far
	# corner by a wall stood 0.65 m off it and the walker had no way round left; cart_skirt bend (-18, 2))
	# (BotBounds.snap is not idempotent: a moved corner is not tested again)
	var heights: Array[float] = []
	for i in corners.size():
		var on_mesh := brain._on_navmesh(Vector3(corners[i].x, y, corners[i].y))
		var m := Vector2(on_mesh.x, on_mesh.z)
		if m.distance_to(corners[i]) > SKIRT_OFF_MESH:
			if _point_gap(m, a, b) <= see + SKIRT_AT:
				on_mesh.y = NAN # off the navmesh: no corner
			else:
				corners[i] = m
		heights.append(on_mesh.y)
	var reached: Array[bool] = []
	for c in corners:
		var r := done.any(func(d: Vector2) -> bool: return d.distance_to(c) <= SKIRT_AT) or BotPinNet.banned(brain, c, &"corner")
		if not r and me.distance_to(c) <= SKIRT_AT:
			done.append(c)
			r = true
		reached.append(r)
	var routed := _corner_route(brain, cart, goal, a, b, corners, heights, linked, reached, others)
	brain.set_meta(SKIRT_BY, &"route" if routed.is_finite() else &"greedy")
	if routed.is_finite():
		return routed
	for i in corners.size():
		var c := corners[i]
		if reached[i] or is_nan(heights[i]) or _segment_gap(me, c, a, b) <= see or _others_gap(me, c, others) <= see:
			continue
		var rest := c.distance_to(goal)
		if _segment_gap(c, goal, a, b) <= see:
			rest = INF
			for j: int in linked[i]:
				rest = minf(rest, c.distance_to(corners[j]) + corners[j].distance_to(goal))
		var cost := me.distance_to(c) + rest
		if cost < best_cost and not _open_way(brain, cart, Vector3(c.x - me.x, heights[i] - y, c.y - me.y)):
			cost += SKIRT_BLOCKED
		if cost < best_cost:
			best_cost = cost
			best = c
	if best_cost < INF:
		return best
	return me + (me - Geometry2D.get_closest_point_to_segment(me, a, b)).normalized()

## The edges of the way round that do not start at the walker (feature unstick): {a, b, goal, edges}; they hold while the
## cart and the goal stay put
const SKIRT_GRAPH := &"cart_skirt_graph"
## Which choice steered this tick: &"route" (_corner_route) or &"greedy" (none open that way); cart_skirt prints it
const SKIRT_BY := &"cart_skirt_by"

## The way round as a shortest path (feature unstick, Cove bend (-48.75, -44.5); tests/suites/cart_skirt.gd). One corner
## at a time, the cheapest open corner by a prop at a path bend was a dead end: both onward corners stood behind cover
## (the bend's bushes, a lane wall) and the walker pressed into the bushes for 8 s. The way round was the slot between
## the cart's side and the wall, which only the navmesh sees. Nodes: the walker, the box corners not reached and on the
## navmesh, the path beyond the cart. Edges: walker to corner, corner to its neighbours round the box, corner to the
## path beyond (_skirt_edge). Returns the point to steer to on the shortest way, or Vector2.INF when there is none.
static func _corner_route(brain: BotBrain, cart: MuleCart, goal: Vector2, a: Vector2, b: Vector2, corners: Array[Vector2],
		heights: Array[float], linked: Array, reached: Array[bool], others: Array = []) -> Vector2:
	var unit := brain.bot_character
	var goal_node := corners.size() + 1
	var points: Array[Vector3] = [unit.global_position]
	for i in corners.size():
		points.append(Vector3(corners[i].x, heights[i], corners[i].y))
	points.append(Vector3(goal.x, brain._on_navmesh(Vector3(goal.x, unit.global_position.y, goal.y)).y, goal.y))
	var graph: Dictionary = brain.get_meta(SKIRT_GRAPH, {})
	if graph.is_empty() or (graph.a as Vector2).distance_to(a) > 0.05 or (graph.b as Vector2).distance_to(b) > 0.05 \
			or (graph.goal as Vector2).distance_to(goal) > 0.05 or graph.others != others:
		var fixed := {}
		for i in corners.size():
			if is_nan(heights[i]):
				continue
			fixed[Vector2i(i + 1, goal_node)] = _skirt_edge(brain, cart, points[i + 1], points[goal_node], a, b, others)
			for j: int in linked[i]:
				if j > i and not is_nan(heights[j]):
					fixed[Vector2i(i + 1, j + 1)] = _skirt_edge(brain, cart, points[i + 1], points[j + 1], a, b, others)
					fixed[Vector2i(j + 1, i + 1)] = _skirt_edge(brain, cart, points[j + 1], points[i + 1], a, b, others)
		graph = {"a": a, "b": b, "goal": goal, "others": others, "edges": fixed}
		brain.set_meta(SKIRT_GRAPH, graph)
	var edges: Dictionary = (graph.edges as Dictionary).duplicate()
	var live: Array[bool] = [true]
	for i in corners.size():
		live.append(not reached[i] and not is_nan(heights[i]))
		if live[i + 1]:
			edges[Vector2i(0, i + 1)] = _skirt_edge(brain, cart, points[0], points[i + 1], a, b, others)
	live.append(true)
	# Dijkstra over at most six nodes
	var dist: Array[float] = []
	var prev: Array[int] = []
	for n in points.size():
		dist.append(0.0 if n == 0 else INF)
		prev.append(-1)
	var left := live.duplicate()
	while true:
		var u := -1
		for n in points.size():
			if left[n] and (u < 0 or dist[n] < dist[u]):
				u = n
		if u < 0 or dist[u] == INF or u == goal_node:
			break
		left[u] = false
		for key: Vector2i in edges:
			if key.x == u and left[key.y] and dist[u] + float(edges[key][0]) < dist[key.y]:
				dist[key.y] = dist[u] + float(edges[key][0])
				prev[key.y] = u
	if dist[goal_node] == INF:
		return Vector2.INF
	var first := goal_node
	while prev[first] != 0:
		first = prev[first]
	return edges[Vector2i(0, first)][1]

## [cost, the point to steer to from p] of one edge of the way round: the straight line when it keeps SKIRT_SEE off the
## body and the walker's capsule swept along it gets within SKIRT_AT of q (_open_way, from p); else the navmesh path
## when every leg of it keeps that far off the body and it ends within SKIRT_AT of q (its length; the slot between a
## cart and a wall). Closed: [INF, q]. Every test keeps the same SKIRT_SEE off the other carts' axes (`others`): the
## navmesh knows no cart, and a leg through a second cart parked against the first counted as open (feature unstick, the
## two-cart pocket: the walker turned between that leg and the true way round for 14 s).
static func _skirt_edge(brain: BotBrain, cart: MuleCart, p: Vector3, q: Vector3, a: Vector2, b: Vector2, others: Array = []) -> Array:
	var see := MuleCart.BODY_RADIUS + SKIRT_SEE
	var p2 := Vector2(p.x, p.z)
	var q2 := Vector2(q.x, q.z)
	if _segment_gap(p2, q2, a, b) > see and _others_gap(p2, q2, others) > see and _open_way(brain, cart, q - p, p):
		return [p2.distance_to(q2), q2]
	var agent := brain.nav_agent
	var path := NavigationServer3D.map_get_path(agent.get_navigation_map(), p, q, true, agent.navigation_layers)
	if path.size() < 2 or Vector2(path[path.size() - 1].x, path[path.size() - 1].z).distance_to(q2) > SKIRT_AT:
		return [INF, q2]
	var length := 0.0
	var steer := Vector2.INF
	for k in range(1, path.size()):
		var u := Vector2(path[k - 1].x, path[k - 1].z)
		var v := Vector2(path[k].x, path[k].z)
		if _segment_gap(u, v, a, b) <= see or _others_gap(u, v, others) <= see:
			return [INF, q2]
		length += u.distance_to(v)
		if not steer.is_finite() and v.distance_to(p2) > SKIRT_AT * 0.5:
			steer = v
	return [length, steer if steer.is_finite() else q2]

## A corner past a cart parked by cover is on the navmesh, but the straight line to it can cross that cover: the walker
## pressed into a sack pile there until the match ended (quick_modes koth 1009; tests/suites/cart_cover.gd). True when
## the walker's capsule, swept along `motion`, gets within SKIRT_AT of its end (where the corner counts as reached)
## touching nothing of the map but the cart it goes round. Only "gets within": a camp pad's corner can lie in a prop's
## margin (the swapped pads' corners by SouthSacks and CampStall).
## The capsule's lowest SKIRT_LIFT is left out, so a bump in the ground is no cover. `from`: the sweep starts with the
## walker's feet there instead of where it stands (a later edge of the way round).
static func _open_way(brain: BotBrain, cart: MuleCart, motion: Vector3, from: Vector3 = Vector3.INF) -> bool:
	var body := brain.bot_character.get_node("CollisionShape3D") as CollisionShape3D
	var capsule := (body.shape as CapsuleShape3D).duplicate() as CapsuleShape3D
	capsule.height = maxf(capsule.height - SKIRT_LIFT, capsule.radius * 2.0)
	var shift := from - brain.bot_character.global_position if from.is_finite() else Vector3.ZERO
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = capsule
	q.transform = body.global_transform.translated(Vector3.UP * SKIRT_LIFT * 0.5 + shift)
	q.motion = motion
	q.collision_mask = ShotSkin.unit_mask() # the map (the carts are on it too)
	q.exclude = [cart.get_rid()]
	return motion.length() * (1.0 - brain.bot_character.get_world_3d().direct_space_state.cast_motion(q)[0]) <= SKIRT_AT

## The axes ([a, b] on the ground plane) of the other carts near this one: the way round one cart must not run through
## another parked against it (feature unstick, sim_match_afk_1: two empty carts 0.17 m apart)
static func _other_axes(depot: CartDepot, cart: MuleCart) -> Array:
	var axes := []
	for other in depot.carts:
		if other == cart or not is_instance_valid(other) or _flat(other.global_position, cart.global_position) > 2.0 * (MuleCart.BODY_LENGTH + SKIRT_SIDE):
			continue
		var ends := other.axis_ends()
		axes.append([Vector2(ends[0].x, ends[0].z), Vector2(ends[1].x, ends[1].z)])
	return axes

## The shortest distance from the segment to any of the axes (INF when there are none)
static func _others_gap(p1: Vector2, p2: Vector2, axes: Array) -> float:
	var gap := INF
	for ax: Array in axes:
		gap = minf(gap, _segment_gap(p1, p2, ax[0], ax[1]))
	return gap

## The shortest distance between two segments in the plane
static func _segment_gap(p1: Vector2, p2: Vector2, q1: Vector2, q2: Vector2) -> float:
	if Geometry2D.segment_intersects_segment(p1, p2, q1, q2) != null:
		return 0.0
	return minf(minf(_point_gap(p1, q1, q2), _point_gap(p2, q1, q2)), minf(_point_gap(q1, p1, p2), _point_gap(q2, p1, p2)))

static func _point_gap(p: Vector2, a: Vector2, b: Vector2) -> float:
	return p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b))

# ---- drive ---------------------------------------------------------------------------------------

static func _drive(brain: BotBrain, cart: MuleCart, now: float, delta: float) -> void:
	var unit := brain.bot_character
	var plan: Dictionary = brain.get_meta(DRIVE, {})
	if plan.is_empty():
		plan = {"goal": brain.target_flag if is_instance_valid(brain.target_flag) else _nearest_open_flag(brain), "path": PackedVector3Array(), "replan": 0.0,
			"stuck": 0.0, "back": 0.0, "backs": 0}
		brain.set_meta(DRIVE, plan)
	var goal: CapturePoint = plan.goal if is_instance_valid(plan.goal) else null
	brain.stuck_timer = 0.0
	if goal == null or not is_instance_valid(goal):
		_all_off(cart)
		return
	# wait for the riders on their way, unless the seats are full
	if now < cart.depart_at and cart.free_seat() >= 0 and cart.pending_claims(now) > 0:
		cart.drive(-1.0 if cart.speed > 0.3 else 0.0, 0.0, delta)
		return
	if _flat(cart.global_position, goal.global_position) < ARRIVE:
		cart.drive(-1.0 if cart.speed > 0.3 else 0.0, 0.0, delta)
		if absf(cart.speed) < 0.5:
			_all_off(cart)
		return
	plan.replan = float(plan.replan) - delta
	var path: PackedVector3Array = plan.path
	if plan.replan <= 0.0 or path.is_empty():
		path = CartRoads.of(cart.get_parent()).path(cart.global_position, goal.global_position) # the cart's own roads
		if path.is_empty():
			path = NavigationServer3D.map_get_path(brain.nav_agent.get_navigation_map(), cart.global_position, goal.global_position, true)
		plan.path = path
		plan.replan = REPLAN_SECONDS
	# the road ends short of the flag (the props round it): as near as a cart gets, everyone walks from here
	if path.size() > 1 and _flat(cart.global_position, path[path.size() - 1]) < ROAD_END:
		cart.drive(-1.0 if cart.speed > 0.3 else 0.0, 0.0, delta)
		if absf(cart.speed) < 0.5:
			_all_off(cart)
		return
	var target := _carrot(path, cart.global_position) if path.size() > 1 else goal.global_position
	if float(plan.get("side_t", 0.0)) > 0.0: # round the blocker on one side
		plan.side_t = float(plan.side_t) - delta
		target += cart.global_basis.x * float(plan.side) * SIDE_M
	var local := cart.global_transform.affine_inverse() * target
	var bend := atan2(local.x, -local.z) # > 0: the way lies to the right
	var steer := clampf(bend / 0.5, -1.0, 1.0)
	var throttle := 1.0 if absf(bend) < 0.6 else 0.5
	if float(plan.back) > 0.0:
		plan.back = float(plan.back) - delta
		throttle = -1.0
		steer = -steer
		if float(plan.back) <= 0.0: # backed off: left of the road first, then right
			plan.side = -1.0 if int(plan.backs) <= 1 else 1.0
			plan.side_t = SIDE_SECONDS
	elif minf(absf(cart.speed), _real_flat_speed(cart)) < STUCK_SPEED: # cart.speed is the asked speed: a hung cart reads 5.5 standing still (C-7)
		plan.stuck = float(plan.stuck) + delta
		if plan.stuck > STUCK_SECONDS:
			plan.stuck = 0.0
			if plan.has("stall_at") and _flat(cart.global_position, plan.stall_at) > NEW_STALL_M:
				plan.backs = 0
			plan.stall_at = cart.global_position
			plan.side_t = 0.0
			plan.back = BACK_SECONDS
			plan.backs = int(plan.backs) + 1
			if plan.backs > GIVE_UP_BACKS: # wedged: everyone walks from here
				_all_off(cart)
				return
	else:
		plan.stuck = 0.0
	cart.drive(throttle, steer, delta)
	unit.rotation.y = cart.rotation.y # the driver looks where it goes

## The point LOOKAHEAD metres along the road ahead of the cart (from the road's point nearest to it)
static func _carrot(path: PackedVector3Array, at: Vector3) -> Vector3:
	var me := Vector2(at.x, at.z)
	var best_i := 0
	var best_d := INF
	var best_p := Vector2(path[0].x, path[0].z)
	for i in path.size() - 1:
		var p := Geometry2D.get_closest_point_to_segment(me, Vector2(path[i].x, path[i].z), Vector2(path[i + 1].x, path[i + 1].z))
		var d := me.distance_to(p)
		if d < best_d:
			best_d = d
			best_i = i
			best_p = p
	var left := LOOKAHEAD
	var from := best_p
	for i in range(best_i + 1, path.size()):
		var to := Vector2(path[i].x, path[i].z)
		var seg := from.distance_to(to)
		if seg >= left:
			var c := from.lerp(to, left / seg)
			return Vector3(c.x, path[i].y, c.y)
		left -= seg
		from = to
	return path[path.size() - 1]

static func _all_off(cart: MuleCart) -> void:
	var depot := CartDepot.of(cart)
	if depot and depot.gm:
		cart.set_meta(REST, float(depot.gm.match_time) + REST_SECONDS)
	for rider in cart.riders():
		cart.leave(rider)
		var brain := (rider as Node).get_node_or_null("BotBrain") as BotBrain
		if brain:
			_forget(brain, DRIVE)
			_forget(brain, RIDE)
			brain.set_meta(LAST, S.DECIDE_GOAL)
			brain.current_state = S.DECIDE_GOAL

static func _nearest_open_flag(brain: BotBrain) -> CapturePoint:
	var mine := CapturePoint.owner_for_team(brain.bot_character.team)
	var best: CapturePoint = null
	for f in CartDepot.flags_in_order(brain.get_tree()):
		var flag := f as CapturePoint
		if flag.current_owner != mine and (best == null or _flat(flag.global_position, brain.bot_character.global_position) < _flat(best.global_position, brain.bot_character.global_position)):
			best = flag
	return best

# ---- ride ----------------------------------------------------------------------------------------

static func _ride_along(brain: BotBrain, cart: MuleCart, now: float, delta: float) -> void:
	var unit := brain.bot_character
	brain.stuck_timer = 0.0 # its body does not walk: the watchdog would hop it off the seat
	var plan: Dictionary = brain.get_meta(RIDE, {})
	if plan.is_empty():
		plan = {"still": 0.0, "no_driver": 0.0}
		brain.set_meta(RIDE, plan)
	if cart.driver() == null:
		plan.no_driver = float(plan.get("no_driver", 0.0)) + delta
		if plan.no_driver >= REINS_AFTER and cart.take_reins(unit):
			cart.depart_at = now
			_forget(brain, RIDE)
		return
	plan.no_driver = 0.0
	if cart.driver().has_node("BotBrain"):
		return # a bot driver says when to get off
	plan.still = float(plan.get("still", 0.0)) + delta if absf(cart.speed) < 0.3 else 0.0
	if plan.still >= STAND_OFF:
		cart.leave(unit)
		_forget(brain, RIDE)
		brain.current_state = S.DECIDE_GOAL

## How fast the cart really went in its last move, across the ground (lane coverline, C-7: Fog Harbour seed 4's wagon
## hung on the camp's edge with its nose in a wall and no floor under it read speed 5.5 m/s for 80 s, standing still)
static func _real_flat_speed(cart: MuleCart) -> float:
	var real := cart.get_real_velocity()
	return Vector2(real.x, real.z).length()

static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()
