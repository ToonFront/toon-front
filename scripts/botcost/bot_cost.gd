class_name BotCost
extends RefCounted
# What keeps a bot's thinking cheap (lane botcost; GAME_DESIGN 14.1, the weak-laptop gate).
# Every rule here is a function of the match's own state only: never of frame time, device class or wall clock, so a
# seed gives the same match on every device and on the server.

## A brain runs its full target scan (the rays) every SCAN_EVERY-th step of its own step count; between scans its last
## pick stands while that unit is alive and in reach. 4 steps = 67 ms: a target that comes into view is noticed 0 to
## 3 steps later than with a scan every step (tests/suites/botcost_react.gd holds the bar: median +50 ms, p95 +150 ms).
const SCAN_EVERY := 4

## The scan period in use. A suite may set it (botcost_react proves its guard with a slow one); gameplay never does.
static var scan_every: int = SCAN_EVERY

## Where in the period a unit's scans fall: its place among the match's units when it joins, so a squad's scans spread
## over the steps and each step casts about the same number of rays.
static func slot(unit: Node) -> int:
	if unit == null or not unit.is_inside_tree():
		return 0
	return maxi(0, unit.get_tree().get_nodes_in_group("characters").find(unit))

# --- the body's move -------------------------------------------------------------------------------------------
# CharacterBody3D.move_and_slide on a slope is dear: a level motion into a rising floor takes three motion tests,
# each with the engine's 8-step search against the ground's triangles (the first is spent on its stop-on-slope
# rule), and a level motion over a falling floor takes one free test plus the floor snap's search. Measured on 12
# bots: a quarter of the steps took three tests and half of the time. A motion that already lies in the floor's
# plane takes ONE test and no search. So slide() hands the engine the motion it would end with on a plane: the same
# length and heading the engine's own slide gives up a slope, the same level speed down one. On a seam between two
# triangles the engine's usual path still runs from there. Every unit moves through here, in every match, on
# every device: nothing below reads a view, a clock or a frame rate.
const REST_SPEED_SQ := 0.000001 # (1 mm/s)^2: under this a body on the ground has nothing to move
const REST_CHECK_EVERY := 4 # a body at rest still tests the ground every 4th step (a cart, a gate or a respawn moved it)
const FLOOR_MIN_Y := 0.75 # a floor up to about 41 degrees; steeper ground keeps the engine's own path
const FLAT := 0.0005 # a slope under 0.03 degrees is level ground: the engine's path is already one test
const REST_META := &"botcost_rest"
const GROUND_META := &"botcost_ground" # a test's body that stands for the map's ground
const SLACK := 0.005 # m: the engine's contact margin and rounding in one step

## Off = the engine's own path every step (the move guard compares the two; tests/suites/botcost_move.gd).
static var plane_move: bool = true
## Test only: the fault the move guard must catch. On, a unit that leaves rest still sits out the rest of its
## REST_CHECK_EVERY cycle (up to 3 steps, 50 ms of input lag). Never on in a match.
static var hold_rest: bool = false

static func slide(unit: CharacterBody3D) -> void:
	var v := unit.velocity
	if hold_rest and unit.is_on_floor() and int(unit.get_meta(REST_META, 0)) != 0:
		unit.set_meta(REST_META, (int(unit.get_meta(REST_META, 0)) + 1) % REST_CHECK_EVERY)
		return
	if not plane_move or v.y != 0.0 or not unit.is_on_floor():
		unit.move_and_slide()
		return
	if v.x * v.x + v.z * v.z < REST_SPEED_SQ:
		var n_rest: int = unit.get_meta(REST_META, 0)
		unit.set_meta(REST_META, (n_rest + 1) % REST_CHECK_EVERY)
		if n_rest != 0:
			return # at rest on the ground: the position, the velocity and the floor state stand
		unit.move_and_slide()
		return
	var n := unit.get_floor_normal()
	var rise := -(n.x * v.x + n.z * v.z) # above 0: the ground rises along the heading
	if n.y < FLOOR_MIN_Y or absf(rise) < FLAT * v.length() or not _on_ground_face(unit, n):
		unit.move_and_slide()
		return
	var start := unit.global_position
	var along := Vector3(v.x, rise / n.y, v.z) # downhill: the engine keeps the level speed and snaps down
	if rise > 0.0: # uphill: the engine's slide keeps the length of the motion's part along the slope
		along = Vector3.UP.cross(v).cross(n).normalized() * v.slide(n).length()
	unit.velocity = along
	unit.move_and_slide()
	if rise > 0.0 and not unit.is_on_floor():
		unit.apply_floor_snap() # a crest: the engine does not snap a body whose velocity points up
	var moved := unit.global_position - start
	var reach := sqrt(v.x * v.x + v.z * v.z) * unit.get_physics_process_delta_time() + SLACK
	if moved.x * moved.x + moved.z * moved.z > reach * reach:
		# the floor was an edge, not a plane, and the motion along it went further than the level motion could:
		# undo it and take the engine's own path (rare; the moves suite's speed fuzz walks box edges)
		unit.global_position = start
		unit.velocity = v
		unit.move_and_slide()
		return
	if unit.velocity.is_equal_approx(along):
		unit.velocity = v # the engine left it alone: the unit keeps its level velocity, as before
	elif unit.is_on_floor():
		unit.velocity.y = 0.0 # a wall turned it: keep the engine's turn, level

# The floor the last move found is a face of the ground (the map's Terrain, or a body a test marks), not a prop's
# edge: a capsule on a box's edge gets a tilted normal from the edge, and that tilt is no plane to move along.
static func _on_ground_face(unit: CharacterBody3D, n: Vector3) -> bool:
	var col := unit.get_last_slide_collision()
	if col == null or col.get_normal().dot(n) < 0.9999:
		return false
	var body := col.get_collider()
	return body is Terrain or (body != null and body.has_meta(GROUND_META))

