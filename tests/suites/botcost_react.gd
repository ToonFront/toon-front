extends "res://tests/lib/test_case.gd"
# How long a bot takes to NOTICE a target that comes into view (lane botcost: the guard against "cheaper but blind").
# Not the bot's reaction time (the sheet's 0.28 s or more runs after this): the steps from the moment a target can be
# seen to the step the brain holds it as its target. The base scans every step, so the base is one step (16.7 ms).
# Two ways into view: "wall" = a wall between the two goes away (line of sight changes); "cone" = the target moves from
# behind the bot to its front (the view cone changes). Every trial starts at another step of the brain's scan pattern.
# Bars (the brief): median <= base + 50 ms, p95 <= base + 150 ms.

const BASE_MS := 1000.0 / 60.0
const DIST := 15.0
const MAX_STEPS := 90
const PARK := Vector3(900.0, 0.0, 900.0)

var _wall_open := 0 # wall trials whose wall did not block the line (the trial would measure nothing)

func run() -> void:
	timeout_sec = 200.0
	base_bodies()
	await boot(7)
	await freeze_ai()
	var blues := team_units(BaseCharacter.Team.BLUE).filter(func(c: Node) -> bool: return brain_of(c) != null)
	var reds := team_units(BaseCharacter.Team.RED)
	check("units to test with", blues.size() >= 4 and reds.size() >= 1, "blue bots %d, red %d" % [blues.size(), reds.size()])
	var target := reds[0] as BaseCharacter
	var spot := (blues[0] as BaseCharacter).global_position
	var i := 0
	for c in characters(): # everybody else stands far away, out of every reach
		i += 1
		place(c, PARK + Vector3(i * 6.0, 0.0, 0.0))
	await frames(2)
	var dir := await _open_direction(blues[0], spot)
	if not check("an open %d m line at the spot" % int(DIST), dir != Vector3.ZERO):
		return
	var ms := {"wall": [], "cone": []}
	var never := 0
	var trial := 0
	for b in blues.slice(0, 6):
		for phase in 12:
			for kind in ["wall", "cone"]:
				var steps := await _trial(b, target, spot, dir, kind, 3 + phase)
				trial += 1
				if steps < 0:
					never += 1
				else:
					ms[kind].append(steps * BASE_MS)
				place(b, PARK + Vector3(0.0, 0.0, 40.0 + trial))
	check("wall: the wall blocked the line in every trial before it went", _wall_open == 0, "%d open" % _wall_open)
	check("every trial ended with the target noticed", never == 0, "%d of %d never noticed in %d steps" % [never, trial, MAX_STEPS])
	for kind in ["wall", "cone"]:
		var v: Array = ms[kind]
		v.sort()
		if v.is_empty():
			check("%s: samples" % kind, false)
			continue
		var med := percentile(v, 0.5)
		var p95 := percentile(v, 0.95)
		metric("notice_%s_median_ms" % kind, med)
		metric("notice_%s_p95_ms" % kind, p95)
		metric("notice_%s_max_ms" % kind, v.back())
		check("%s: median notice time <= base + 50 ms" % kind, med <= BASE_MS + 50.0, "%.1f ms over %d trials (base %.1f)" % [med, v.size(), BASE_MS])
		check("%s: p95 notice time <= base + 150 ms" % kind, p95 <= BASE_MS + 150.0, "%.1f ms (max %.1f)" % [p95, v.back()])
	# the guard itself: a scan every 30 steps (half a second) must break the median bar, or this suite measures nothing
	BotCost.scan_every = 30
	var slow: Array = []
	for phase in 12:
		var steps := await _trial(blues[0], target, spot, dir, "wall", 3 + phase * 2)
		slow.append((steps if steps >= 0 else MAX_STEPS) * BASE_MS)
	BotCost.scan_every = BotCost.SCAN_EVERY
	slow.sort()
	metric("notice_slow_scan_median_ms", percentile(slow, 0.5))
	check("the guard fails a scan every 30 steps", percentile(slow, 0.5) > BASE_MS + 50.0, "median %.1f ms" % percentile(slow, 0.5))

# A direction from the spot with nothing between the eyes of two units DIST apart
func _open_direction(b: BaseCharacter, spot: Vector3) -> Vector3:
	var brain := brain_of(b)
	for k in 16:
		var d := Vector3(cos(k * TAU / 16.0), 0.0, sin(k * TAU / 16.0))
		if brain._sight_clear(spot + Vector3(0.0, 1.4, 0.0), spot + d * DIST + Vector3(0.0, 1.2, 0.0)) \
				and brain._sight_clear(spot + Vector3(0.0, 0.3, 0.0), spot + d * DIST + Vector3(0.0, 0.3, 0.0)):
			return d
	await frames(1)
	return Vector3.ZERO

# One trial: the steps from "the target can be seen" to "the brain holds it as its target" (-1 = never)
func _trial(b: BaseCharacter, target: BaseCharacter, spot: Vector3, dir: Vector3, kind: String, lead: int) -> int:
	var brain := brain_of(b)
	var front := spot + dir * DIST
	var behind := spot - dir * DIST
	var yaw := rad_to_deg(yaw_towards(spot, front))
	var wall: StaticBody3D = null
	if kind == "wall":
		wall = StaticBody3D.new()
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(6.0, 8.0, 6.0) if absf(dir.x) < 0.9 and absf(dir.z) < 0.9 else Vector3(1.0 + 5.0 * absf(dir.z), 8.0, 1.0 + 5.0 * absf(dir.x))
		shape.shape = box
		wall.add_child(shape)
		wall.collision_layer = 1
		wall.collision_mask = 0
		root.add_child(wall)
		wall.global_position = spot + dir * DIST * 0.5 + Vector3(0.0, 2.0, 0.0)
	place(b, spot, yaw)
	place(target, front if kind == "wall" else behind, 0.0)
	brain.reset()
	brain.set_physics_process(true)
	for f in lead: # the brain runs, the bot is held on its spot, and it must not see the target yet
		await physics_frame
		place(b, spot, yaw)
		if f >= 2 and brain.current_target != null:
			check("%s: the target is hidden before the trial starts" % kind, false, "seen at lead step %d" % f)
			break
	if kind == "wall":
		if brain.has_line_of_sight(target):
			_wall_open += 1
		wall.collision_layer = 0
		wall.queue_free()
	else:
		place(target, front, 0.0)
	var steps := -1
	for f in MAX_STEPS:
		await physics_frame
		place(b, spot, yaw)
		if brain.current_target == target: # the change came before this frame's brain step: f + 1 brain steps ran since
			steps = f + 1
			break
	brain.set_physics_process(false)
	brain.reset()
	return steps
