extends "res://tests/lib/test_case.gd"
# The body's move on a slope (lane botcost; BotCost.slide in scripts/botcost/bot_cost.gd). The engine's own path
# takes three motion tests for a step up a slope and a floor snap for a step down one. The lane hands the engine a
# motion that lies in the floor's plane: one test. This suite walks one unit over a ramp (20 degrees, a level run-in
# and a level top) with the engine's path and with the lane's, and compares where the unit ends, whether it stays
# on the ground, and how many collisions a step the engine reports (a collision = one more motion test).
# A unit at rest skips the move 3 steps of 4: it must stay put, and it must fall when its ground goes.

const TILT := deg_to_rad(20.0)
const RUN := 10.0 # the ramp's level length
const SPEED := 6.0
const NEAR := 0.01 # the two paths differ by the engine's contact margin a step and, across a slope, by 0.4 degrees of heading

func run() -> void:
	_ground(Vector3(-10.0, -0.5, 0.0), Vector3(20.0, 1.0, 40.0), 0.0) # level, top at y = 0, x from -20 to 0
	var n := Vector3(-sin(TILT), cos(TILT), 0.0)
	var ramp := _ground(Vector3(RUN * 0.5, RUN * 0.5 * tan(TILT), 0.0) - n * 0.5, Vector3(RUN / cos(TILT), 1.0, 40.0), TILT)
	_ground(Vector3(RUN + 10.0, RUN * tan(TILT) - 0.5, 0.0), Vector3(20.0, 1.0, 40.0), 0.0) # the level top
	var unit := lone_character(BaseCharacter.Team.BLUE, Vector3(0.0, 5.0, 0.0))
	await frames(2)
	var walks := [ # name, start x, heading, steps
		["up the slope", 1.0, Vector3(1, 0, 0), 45],
		["down the slope", 9.0, Vector3(-1, 0, 0), 45],
		["across and up", 2.0, Vector3(1, 0, 1).normalized(), 45],
		["across and down", 8.0, Vector3(-1, 0, -1).normalized(), 45],
		["over the crest", 7.0, Vector3(1, 0, 0), 70],
		["down over the top edge", 13.0, Vector3(-1, 0, 0), 70],
		["onto the slope's foot", -3.0, Vector3(1, 0, 0), 70],
		["off the slope's foot", 3.0, Vector3(-1, 0, 0), 70],
	]
	for w in walks:
		var engine: Dictionary = await _walk(unit, w[1], w[2], w[3], false)
		var lane: Dictionary = await _walk(unit, w[1], w[2], w[3], true)
		var name: String = w[0]
		var apart: float = engine.end.distance_to(lane.end)
		var walked: float = engine.end.distance_to(engine.start)
		check("%s: the unit ends where the engine's path ends (within %.0f %% of the path)" % [name, NEAR * 100.0],
				apart <= NEAR * walked, "%.1f mm apart after %.2f m" % [apart * 1000.0, walked])
		check("%s: the unit ends with the engine's velocity" % name, engine.velocity.distance_to(lane.velocity) <= 0.05,
				"engine %s lane %s" % [engine.velocity, lane.velocity])
		check("%s: on the ground at least as often as the engine's path" % name, lane.floor >= engine.floor,
				"lane %d of %d steps, engine %d" % [lane.floor, w[3], engine.floor])
		if w[2].x > 0.0: # uphill a collision is a motion test; downhill the engine's path has none and pays the floor snap
			check("%s: fewer collisions than the engine's path" % name, lane.hits < engine.hits,
					"lane %d, engine %d over %d steps" % [lane.hits, engine.hits, w[3]])
		if name == "up the slope":
			check("up the slope: the engine's path takes 3 collisions a step (the base)", engine.median == 3, "median %d" % engine.median)
			check("up the slope: the lane takes 1", lane.median == 1, "median %d" % lane.median)
		if name == "down the slope":
			check("down the slope: the engine's path leaves the ground and snaps (0 collisions a step, the base)", engine.median == 0, "median %d" % engine.median)
			check("down the slope: the lane stays in contact (1 collision, no snap)", lane.median == 1, "median %d" % lane.median)
	ramp.remove_meta(BotCost.GROUND_META) # now a prop: a box's faces and edges keep the engine's own path
	var prop: Dictionary = await _walk(unit, 1.0, Vector3(1, 0, 0), 45, true)
	check("up a prop's slope: the engine's own path (3 collisions a step)", prop.median == 3, "median %d" % prop.median)
	await _rest(unit)
	await _wake(unit)
	await _player_paths(unit)

func _ground(centre: Vector3, size: Vector3, tilt: float) -> StaticBody3D:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	body.collision_layer = 1
	body.collision_mask = 0
	body.set_meta(BotCost.GROUND_META, true) # the ramp stands for the map's ground (a prop's box is not)
	root.add_child(body)
	body.global_transform = Transform3D(Basis(Vector3(0, 0, 1), tilt), centre)
	return body

func _height(x: float) -> float:
	return clampf(x, 0.0, RUN) * tan(TILT)

func _walk(unit: BaseCharacter, x: float, heading: Vector3, steps: int, plane: bool) -> Dictionary:
	BotCost.plane_move = false
	unit.velocity = Vector3.ZERO
	unit.global_position = Vector3(x, _height(x) + 0.05, 0.0)
	for i in 30: # land and settle, the same way for both paths
		await physics_frame
		unit.step_movement(Vector3.ZERO, 1.0 / 60.0)
	BotCost.plane_move = plane
	var out := {"start": unit.global_position, "floor": 0, "hits": 0}
	var counts: Array = []
	for i in steps:
		await physics_frame
		var before := unit.global_position
		unit.step_movement(heading * SPEED, 1.0 / 60.0)
		out.floor += int(unit.is_on_floor())
		var hits := unit.get_slide_collision_count() if unit.global_position != before else 0
		out.hits += hits
		counts.append(hits)
	counts.sort()
	out.median = counts[counts.size() / 2]
	out.end = unit.global_position
	out.velocity = unit.velocity
	BotCost.plane_move = true
	return out

func _rest(unit: BaseCharacter) -> void:
	unit.velocity = Vector3.ZERO
	unit.global_position = Vector3(-8.0, 0.05, 0.0)
	for i in 30:
		await physics_frame
		unit.step_movement(Vector3.ZERO, 1.0 / 60.0)
	var stood := unit.global_position
	check("at rest: the unit is on the ground", unit.is_on_floor() and unit.velocity == Vector3.ZERO)
	for i in 120:
		await physics_frame
		unit.step_movement(Vector3.ZERO, 1.0 / 60.0)
	check("at rest: 2 s later the unit has not moved", unit.global_position == stood and unit.is_on_floor(), "%s" % (unit.global_position - stood))
	unit.global_position = stood + Vector3(0.0, 1.0, 0.0) # the ground is gone from under it (a respawn, a moved cart)
	var left := -1
	for i in BotCost.REST_CHECK_EVERY + 1:
		await physics_frame
		unit.step_movement(Vector3.ZERO, 1.0 / 60.0)
		if left < 0 and not unit.is_on_floor():
			left = i + 1
	check("at rest: a unit whose ground goes falls within %d steps" % BotCost.REST_CHECK_EVERY, left > 0 and left <= BotCost.REST_CHECK_EVERY, "step %d" % left)
	for i in 90:
		await physics_frame
		unit.step_movement(Vector3.ZERO, 1.0 / 60.0)
	check("at rest: it lands where it stood", unit.is_on_floor() and unit.global_position.distance_to(stood) < 0.01, "%s" % (unit.global_position - stood))

# Main's ruling 1a: a unit at rest that gets input or a push moves in that same step, at every phase of the rest
# cycle (a wake that waits for the cycle's test step would be up to 3 steps, 50 ms, of input lag). The probe must see
# the fault: with BotCost.hold_rest on (the wake held to the cycle) the same cases must show a late step.
func _wake(unit: BaseCharacter) -> void:
	var late := await _wake_cases(unit)
	check("wake: input or a push moves a unit at rest in the same step, at each of the %d phases of the rest cycle" % BotCost.REST_CHECK_EVERY,
			late.is_empty(), "late: %s" % [late])
	BotCost.hold_rest = true
	var held := await _wake_cases(unit)
	BotCost.hold_rest = false
	check("wake: the probe sees a held wake (fail-first: rest skip forced to wait for its cycle)", held.size() >= 4,
			"late with the hold: %d of %d cases %s" % [held.size(), 2 * BotCost.REST_CHECK_EVERY, held])

func _wake_cases(unit: BaseCharacter) -> Array:
	var late: Array = []
	for kind in ["input", "push"]:
		for phase in BotCost.REST_CHECK_EVERY:
			unit.velocity = Vector3.ZERO
			unit.global_position = Vector3(-8.0, 0.05, 0.0)
			for i in 30 + phase:
				await physics_frame
				unit.step_movement(Vector3.ZERO, 1.0 / 60.0)
			var stood := unit.global_position
			await physics_frame
			if kind == "push":
				unit.velocity = Vector3(3.0, 0.0, 0.0) # a shove on the ground (a knock adds a hop and takes the engine path)
				unit.step_movement(Vector3.ZERO, 1.0 / 60.0)
			else:
				unit.step_movement(Vector3(SPEED, 0.0, 0.0), 1.0 / 60.0)
			if unit.global_position.x <= stood.x + 0.001:
				late.append("%s@%d" % [kind, phase])
	return late

# Main's ruling 1b: the player's walk, sprint and jump paths on a slope end where the engine's path ends, within 2 cm
# over 3 s (180 steps of Moves.step, the player's own step), up, down and across the ramp.
const PATH_NEAR := 0.02
func _player_paths(unit: BaseCharacter) -> void:
	var paths := [ # name, start x, heading, speed, jump steps
		["walk up", 0.5, Vector3(1, 0, 0), BaseCharacter.BACKWARD_SPEED, []],
		["walk down", 14.0, Vector3(-1, 0, 0), BaseCharacter.BACKWARD_SPEED, []],
		["sprint up", -3.0, Vector3(1, 0, 0), BaseCharacter.RUN_SPEED * 1.2, []],
		["sprint down", 25.0, Vector3(-1, 0, 0), BaseCharacter.RUN_SPEED * 1.2, []],
		["sprint across and up", -2.0, Vector3(1, 0, 0.6).normalized(), BaseCharacter.RUN_SPEED, []],
		["sprint across and down", 18.0, Vector3(-1, 0, -0.6).normalized(), BaseCharacter.RUN_SPEED, []],
		["jump up the slope", -1.0, Vector3(1, 0, 0), BaseCharacter.RUN_SPEED, [20, 80, 140]],
		["jump down the slope", 22.0, Vector3(-1, 0, 0), BaseCharacter.RUN_SPEED, [20, 80, 140]],
	]
	for p in paths:
		var engine: Vector3 = await _player_walk(unit, p, false)
		var lane: Vector3 = await _player_walk(unit, p, true)
		check("player %s: 3 s end within %.0f cm of the engine's path" % [p[0], PATH_NEAR * 100.0],
				engine.distance_to(lane) <= PATH_NEAR, "%.1f mm apart, end %s" % [engine.distance_to(lane) * 1000.0, engine])

func _player_walk(unit: BaseCharacter, p: Array, plane: bool) -> Vector3:
	BotCost.plane_move = false
	unit.velocity = Vector3.ZERO
	unit.global_position = Vector3(p[1], _height(p[1]) + 0.05, 0.0)
	for i in 30:
		await physics_frame
		unit.step_movement(Vector3.ZERO, 1.0 / 60.0)
	BotCost.plane_move = plane
	var jumps: Array = p[4]
	for i in 180:
		await physics_frame
		if i in jumps:
			unit.request_jump()
		Moves.step(unit, p[2] * p[3], 1.0 / 60.0, false)
	BotCost.plane_move = true
	return unit.global_position
