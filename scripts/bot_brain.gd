class_name BotBrain
extends Node
# The AI that drives a Trooper (PRD section 6). It decides, the body acts: every frame it ends with one call
# to BaseCharacter.step_movement and, when it shoots, one to BaseCharacter.fire_weapon, the same two verbs the
# human player uses. Every number that makes it easier or harder is in its BotDifficulty resource.
#
#   DECIDE_GOAL -> NAVIGATE (to a flag, sometimes down a side lane) -> HOLD_ZONE (until the flag is taken)
#        ^             |  an enemy is seen
#        |             v
#        +--------- COMBAT -- magazine dry, cover near --> TAKE_COVER (reload behind it)
#   any state, hurt and the bandage ready --> RETREAT_BANDAGE (to cover, or home)

enum State { DECIDE_GOAL, NAVIGATE, COMBAT, RETREAT_BANDAGE, HOLD_ZONE, TAKE_COVER }

const DEFAULT_DIFFICULTY: BotDifficulty = preload("res://data/bots/normal.tres")

# Stuck watchdog: a bot told to walk that is not actually moving hops and re-plans (the physics engine can
# jam a capsule against a wall corner so that every direction reports a zero-length slide)
const STUCK_SPEED: float = 0.6
const STUCK_TIME: float = 0.8
# B8 (GAME_DESIGN 9.1): a bot that has tried this long to walk and is still within this distance of where it started is
# moved on to its next route point, but only while no human can see it there or where it lands (HumanView)
const LONG_STUCK_TIME: float = 5.0
const LONG_STUCK_RADIUS: float = 1.5
const EYE_HEIGHT: float = 1.4
const MUZZLE_HEIGHT: float = 1.3
const TARGET_DROP_MARGIN: float = 5.0 # a target already engaged is kept this far past the engagement range
const FLANK_MIN_DISTANCE: float = 20.0
const WAYPOINT_REACHED: float = 3.0
const ZONE_SPOT_RADIUS: Vector2 = Vector2(2.0, 4.0) # where in a flag's zone a bot stands: never all on the pole
const SEPARATION_RADIUS: float = 1.3
const COVER_TIMEOUT: float = 4.0
const COVER_SPOT_REACHED: float = 0.4 # a bot in cover stands this near the spot that was checked to be hidden
const SCAN_ANGLE: float = 0.7 # a guard sweeps this far to each side of the way the enemy comes from

@export var difficulty: BotDifficulty = DEFAULT_DIFFICULTY

var current_state: State = State.DECIDE_GOAL
var bot_character: BaseCharacter = null
var current_target: BaseCharacter = null
var target_flag: CapturePoint = null
## The squad order this bot obeys in its goal choice (scripts/command/order_goal.gd). null or NONE: it decides alone.
## A new order takes effect at once when the bot is walking or guarding; a fight, a retreat or a reload ends first.
var order: SquadOrder = null:
	set(value):
		if not SquadOrder.same(order, value) and current_state in [State.NAVIGATE, State.HOLD_ZONE]:
			current_state = State.DECIDE_GOAL
		order = value
## Where this bot's team spawns: the way home when it is hurt, and the direction the enemy does not come from
var home_position: Vector3 = Vector3.ZERO

# Burst firing (PRD Section 6)
var burst_remaining: int = 0
var burst_pause_timer: float = 0.0
var strafe_timer: float = 0.0
var strafe_direction: float = 1.0
var stuck_timer: float = 0.0

# Fixed per-bot taste for each flag (instance id -> bonus), so the squad spreads out instead of stacking
var flag_bias: Dictionary = {}

var _wish_velocity: Vector3 = Vector3.ZERO
var _route: Array[Vector3] = [] # waypoints still to pass; the last one is the goal
var _reaction_timer: float = 0.0
var _alert_source: BaseCharacter = null
var _alert_timer: float = 0.0
var _hold_timer: float = 0.0
var _cover_timer: float = 0.0
var _threat_position: Vector3 = Vector3.ZERO
var _threat_timer: float = 0.0 # the threat position is worth acting on while this runs
var _scan_phase: float = 0.0
var _zone_angle: float = 0.0 # where on a flag's ring this bot stands this life
var _stuck_anchor: Vector3 = Vector3.INF # where the bot stood when its long stuck clock started
var _stuck_long: float = 0.0
## B8: how often this bot was moved on unseen (the checks and the sims read it)
var recoveries: int = 0
# lane botcost: the full scan runs every BotCost.scan_every-th step of this brain's own count (scripts/botcost/)
var _scan_tick: int = 0
var _scan_due: bool = true # scan on the next step whatever the count says: a new life, a hit taken
var _seen: BaseCharacter = null # the last scan's pick
var _clear_of: BaseCharacter = null # the unit a ray of step _clear_tick found in clear sight
var _clear_tick: int = -1

@onready var nav_agent: NavigationAgent3D = $"../NavigationAgent3D"

func _ready() -> void:
	bot_character = get_parent() as BaseCharacter
	if home_position == Vector3.ZERO:
		home_position = Vector3(-48.0 if bot_character.team == BaseCharacter.Team.BLUE else 48.0, 1.0, 0.0)
	# the body's own @onready references are not set yet (children are readied first): fetch the node itself
	(bot_character.get_node("HealthComponent") as HealthComponent).damage_taken.connect(_on_damage_taken)
	shuffle_turn_order()
	_scan_tick = BotCost.slot(bot_character)

# A respawned bot forgets its last life's target, burst and plan
func reset() -> void:
	current_state = State.DECIDE_GOAL
	current_target = null
	target_flag = null
	burst_remaining = 0
	burst_pause_timer = 0.0
	strafe_timer = 0.0
	stuck_timer = 0.0
	_route.clear()
	_reaction_timer = 0.0
	_alert_source = null
	_alert_timer = 0.0
	_hold_timer = 0.0
	_cover_timer = 0.0
	_threat_timer = 0.0
	_stuck_anchor = Vector3.INF
	_stuck_long = 0.0
	_seen = null
	_scan_due = true
	if RideHooks.bot_forget.is_valid(): RideHooks.bot_forget.call(self) # and its claim on a cart seat (feature cart, M13)
	BotUnwedge.release(self)
	BotPinNet.forget(self)
	shuffle_turn_order()

# Units act one after another inside a physics frame, and a unit that already died skips its turn, so whoever acts
# first wins mutual kills. Spawn order made Blue act first every frame: 67 % of 48 mirrored AI matches went to Blue.
# A fresh random turn order per life makes it 50 / 50 (measured, 48 matches).
func shuffle_turn_order() -> void:
	process_physics_priority = randi_range(-50, 50)
	_zone_angle = randf() * TAU

func _physics_process(delta: float) -> void:
	if not bot_character or bot_character.health_component.is_dead:
		return

	bot_character.process_abilities_and_buffs(delta)
	RoleBot.tick(self, delta) # the role's tool: spyglass, stew pot, sandbags, grapnel (scripts/roles/)
	_tick_timers(delta)
	BotSenses.tick(self) # lane moments M-24: the pepper's sneeze reaches the bot (scripts/roles/kit/bot_senses.gd)
	BotPinNet.watch(self) # a walker pinned 1.5 s backs out and bans what pinned it (scripts/bot_pin_net.gd)
	BotArms.aim_pitch(self) # feature aimpitch: the body draws where it aims; the snapshot carries it (scripts/roles/bot_arms.gd)
	_wish_velocity = Vector3.ZERO

	# Weapons tick every frame, not only in combat, so reloads finish and cooldowns run
	var weapon := bot_character.current_weapon
	if weapon:
		weapon.process_weapon(delta, current_state == State.COMBAT and burst_pause_timer <= 0.0)
		# Top up the magazine when no fight is on
		if current_state != State.COMBAT and weapon.current_ammo < weapon.stats.magazine_size / 2:
			weapon.start_reload()

	# Hurt, and the bandage is ready: break off
	if (bot_character.health_component.current_hp < difficulty.retreat_below_hp
			and bot_character.bandage_cooldown_timer <= 0.0 and bot_character.can_bandage() and current_state != State.RETREAT_BANDAGE):
		_enter_retreat()

	var seen := _look()
	if SiegeHooks.think(self, seen, delta): return # a Harbour Siege carrier or reviver (scripts/siege/siege_hooks.gd)
	if RideHooks.think(self, seen, delta): # on or bound for the mule cart (scripts/vehicles/cart_bot.gd)
		return
	match current_state:
		State.RETREAT_BANDAGE:
			if bot_character.health_component.current_hp > difficulty.rejoin_above_hp or bot_character.bandage_ticks_remaining <= 0:
				current_state = State.DECIDE_GOAL
			else:
				_follow_route(difficulty.retreat_speed_scale, delta)
		State.TAKE_COVER:
			_execute_take_cover(delta)
		State.COMBAT:
			if seen and seen != current_target:
				_engage(seen)
			execute_combat(delta)
		State.NAVIGATE:
			if seen:
				_engage(seen)
			else:
				execute_navigate(delta)
		State.HOLD_ZONE:
			if seen:
				_engage(seen)
			else:
				_execute_hold(delta)
		State.DECIDE_GOAL:
			if seen:
				_engage(seen)
			elif not OrderGoal.decide(self) and not MatchMode.steer(self, delta):
				evaluate_and_pick_flag()

	BotCrouch.move(self, delta) # step_movement, or Moves.step with a crouch (scripts/roles/bot_crouch.gd)
	BotUnwedge.watch(self, delta) # a stuck bot's point-by-point path ends once it moved on (scripts/bot_unwedge.gd)
	if current_state in [State.NAVIGATE, State.RETREAT_BANDAGE, State.TAKE_COVER]:
		watch_for_stuck(delta, _wish_velocity)
	else:
		stuck_timer = 0.0
		_stuck_long = 0.0

func _tick_timers(delta: float) -> void:
	burst_pause_timer = maxf(0.0, burst_pause_timer - delta)
	strafe_timer = maxf(0.0, strafe_timer - delta)
	_reaction_timer = maxf(0.0, _reaction_timer - delta)
	_cover_timer = maxf(0.0, _cover_timer - delta)
	_hold_timer = maxf(0.0, _hold_timer - delta)
	_threat_timer = maxf(0.0, _threat_timer - delta)
	if _alert_timer > 0.0:
		_alert_timer -= delta
		if _alert_timer <= 0.0:
			_alert_source = null

# ---- senses ---------------------------------------------------------------------------

func _on_damage_taken(_amount: float, _is_headshot: bool, attacker: Node) -> void:
	var source := attacker as BaseCharacter
	if source and source.team != bot_character.team:
		_alert_source = source
		_alert_timer = difficulty.alert_seconds
		_scan_due = true
		_note_threat(source.global_position)

## What the bot sees this step. The full scan (pick_target) runs every BotCost.scan_every-th step of this brain, and
## at once after a hit or a new life; on the steps between, the last pick stands while it is alive and in reach.
func _look() -> BaseCharacter:
	_scan_tick += 1
	if _scan_due or _scan_tick % BotCost.scan_every == 0:
		_scan_due = false
		_seen = pick_target()
	elif _seen != null and (not is_instance_valid(_seen) or _seen.health_component.is_dead
			or _seen.global_position.distance_to(bot_character.global_position) > BotSenses.reach(self)): # M-24: a peppered bot sees near only
		_seen = pick_target() # the pick is gone: look again at once, as a bot that scans every step would
	return _seen

## The enemy this bot would fight right now, or null: alive, in range, noticed, in line of sight; the nearest
## wins, with a bias toward whoever is shooting it and toward a target that is nearly down.
## The ray is the dear part, so it is cast last and only for a unit that would win (the same pick as a ray for each).
func pick_target() -> BaseCharacter:
	var best: BaseCharacter = null
	var best_score := -INF
	var here := bot_character.global_position
	var reach := BotSenses.reach(self) # lane moments M-24: RoleBot.reach, short while peppered
	for node in get_tree().get_nodes_in_group("characters"):
		var other := node as BaseCharacter
		if other == null or other == bot_character or other.team == bot_character.team or other.health_component.is_dead:
			continue
		var offset := other.global_position - here
		var dist := offset.length()
		if dist > reach or not _notices(other, offset, dist):
			continue
		var score := -dist
		if other == current_target:
			score += 3.0 # do not flip between two targets that are about equally near
		if other == _alert_source:
			score += 5.0
		score += (1.0 - other.health_component.current_hp / other.health_component.max_hp) * 4.0
		var weight := TargetWeight.of(other) # 1.0 but for the beginner room's newcomer (scripts/story/target_weight.gd)
		if weight < 1.0 and other != _alert_source:
			score -= (1.0 - weight) * TargetWeight.BEHIND_M
		if score > best_score and has_line_of_sight(other):
			best_score = score
			best = other
	if best != null:
		_clear_of = best
		_clear_tick = _scan_tick
	return best

# Seen inside the view cone, heard inside the awareness radius, or known because it just shot this bot
func _notices(other: BaseCharacter, offset: Vector3, dist: float) -> bool:
	if dist <= difficulty.awareness_radius or other == _alert_source or other == current_target:
		return true
	var facing := -bot_character.global_transform.basis.z
	var flat := Vector3(offset.x, 0.0, offset.z).normalized()
	if facing.dot(flat) >= cos(deg_to_rad(difficulty.view_cone_deg) * 0.5):
		return true
	return SpotBoard.noticed(other, bot_character.team) # a Lookout of the team spotted it (scripts/roles/)

func has_line_of_sight(target: BaseCharacter) -> bool:
	if SlipAway.hidden_from(target, bot_character.global_position): # lane deadeye: a cloaked foe beyond 6 m is lost
		return false
	if Flare.hides(target, bot_character): # lane deadeye: a foe in his own Blackout beyond 4 m is lost
		return false
	return _sight_clear(bot_character.global_position + Vector3(0.0, EYE_HEIGHT, 0.0), target.global_position + Vector3(0.0, 1.2, 0.0))

func _sight_clear(from_pos: Vector3, to_pos: Vector3) -> bool:
	var query := PhysicsRayQueryParameters3D.create(from_pos, to_pos, 1) # Layer 1: Environment
	return bot_character.get_world_3d().direct_space_state.intersect_ray(query).is_empty()

## Starts (or goes on with) a fight. A new target, or the same one met again after a break (back from cover), costs
## the bot its reaction time first (bot contract B1: the sheets keep it at 0.28 s or more)
func _engage(target: BaseCharacter) -> void:
	if target != current_target or current_state != State.COMBAT:
		_reaction_timer = randf_range(difficulty.reaction_time.x, difficulty.reaction_time.y)
	current_target = target
	current_state = State.COMBAT
	_note_threat(target.global_position)

func _note_threat(at: Vector3) -> void:
	_threat_position = at
	_threat_timer = difficulty.alert_seconds

# ---- objectives -------------------------------------------------------------------------

func evaluate_and_pick_flag() -> void:
	var best_flag: CapturePoint = null
	var highest_priority := -INF
	var mine := CapturePoint.owner_for_team(bot_character.team)

	for node in get_tree().get_nodes_in_group("capture_points"):
		var flag := node as CapturePoint
		var dist := bot_character.global_position.distance_to(flag.global_position)
		var priority := 20.0 - dist * 0.5
		if flag.current_owner != mine:
			priority = 100.0 - dist
		elif flag.is_contested:
			priority = 90.0 - dist * 0.5 # High priority defense!
		if not flag_bias.has(flag.get_instance_id()):
			flag_bias[flag.get_instance_id()] = randf_range(-15.0, 15.0)
		priority += flag_bias[flag.get_instance_id()]
		if priority > highest_priority:
			highest_priority = priority
			best_flag = flag

	if best_flag:
		go_to_flag(best_flag, best_flag.current_owner != mine)

## Sends the bot to a flag. `may_flank` lets it take a side lane on the way (its difficulty decides how often).
## `lane` (a FLANK order): +1 or -1 = take that side lane (south or north) whatever the dice say.
func go_to_flag(flag: CapturePoint, may_flank: bool = false, lane: float = 0.0) -> void:
	target_flag = flag
	_plan_route_to_flag(flag, may_flank, lane)
	current_state = State.NAVIGATE

# The goal is this bot's own spot inside the zone (the squad does not pile onto the pole). A flag that has to be
# taken is sometimes approached down a side lane, so defenders get hit from two directions.
func _plan_route_to_flag(flag: CapturePoint, may_flank: bool, lane: float = 0.0) -> void:
	_route.clear()
	var here := bot_character.global_position
	if lane != 0.0 or (may_flank and here.distance_to(flag.global_position) > FLANK_MIN_DISTANCE and randf() < difficulty.flank_chance):
		var lane_z := MapRegistry.active().flank_lane_z * (signf(lane) if lane != 0.0 else (1.0 if randf() < 0.5 else -1.0)) # the map's two side lanes
		_route.append(_on_navmesh(Vector3(lerpf(here.x, flag.global_position.x, 0.6), here.y, lane_z)))
	var radius := lerpf(ZONE_SPOT_RADIUS.x, ZONE_SPOT_RADIUS.y, absf(sin(_zone_angle * 1.7)))
	var spot := flag.global_position + Vector3(cos(_zone_angle), 0.0, sin(_zone_angle)) * radius
	var snapped_spot := _on_navmesh(spot)
	_route.append(snapped_spot if absf(snapped_spot.y - flag.global_position.y) < 1.5 else flag.global_position)
	nav_agent.target_position = _route[0]

# The nearest walkable point (or the point itself while the navigation map is still empty)
func _on_navmesh(point: Vector3) -> Vector3:
	var nav_map := nav_agent.get_navigation_map()
	if NavigationServer3D.map_get_iteration_id(nav_map) == 0:
		return point
	return BotBounds.snap(nav_map, point) # never past a boundary wall (the navmesh runs on onto the beach)

func execute_navigate(delta: float) -> void:
	if order and OrderGoal.navigate(self, delta):
		return
	if not is_instance_valid(target_flag) or _route.is_empty():
		current_state = State.DECIDE_GOAL
		return
	if _follow_route(difficulty.travel_speed_scale, delta):
		# "finished" also happens when a path could not be made; only a bot that stands in the zone holds it
		var flat := Vector2(bot_character.global_position.x - target_flag.global_position.x, bot_character.global_position.z - target_flag.global_position.z)
		if flat.length() < CapturePoint.CAPTURE_RADIUS:
			_hold_timer = difficulty.hold_seconds
			current_state = State.HOLD_ZONE
		else:
			current_state = State.DECIDE_GOAL

## Walks the route. Returns true when the last waypoint is reached.
func _follow_route(speed_scale: float, delta: float) -> bool:
	if _route.is_empty():
		return true
	var here := bot_character.global_position
	if _route.size() > 1 and Vector2(here.x - _route[0].x, here.z - _route[0].z).length() < WAYPOINT_REACHED:
		_route.pop_front()
		nav_agent.target_position = _route[0]
	if nav_agent.is_navigation_finished():
		if _route.size() <= 1:
			return true
		_route.pop_front()
		nav_agent.target_position = _route[0]
	var move_dir := BotBackOut.steer(self, BotPinNet.aim(self, nav_agent.get_next_path_position())) - here
	move_dir.y = 0.0
	move_dir = move_dir.normalized()
	# against a wall the path's own slide along it is all that moves the bot: a mate's push may cancel it and pin the bot
	# in a corner (units do not collide, so the push is only spacing)
	var push := Vector3.ZERO if bot_character.is_on_wall() else _separation()
	_wish_velocity = (move_dir + push) * BaseCharacter.RUN_SPEED * speed_scale
	_turn_toward(move_dir, difficulty.turn_rate_travel, delta)
	return false

# A small push away from mates standing on the same spot (units do not collide with each other)
func _separation() -> Vector3:
	var push := Vector3.ZERO
	for node in get_tree().get_nodes_in_group("characters"):
		var mate := node as BaseCharacter
		if mate == null or mate == bot_character or mate.team != bot_character.team or mate.health_component.is_dead:
			continue
		var away := bot_character.global_position - mate.global_position
		away.y = 0.0
		var dist := away.length()
		if dist < SEPARATION_RADIUS and dist > 0.01:
			push += away / dist * (1.0 - dist / SEPARATION_RADIUS) * 0.5
	return push

func _turn_toward(direction: Vector3, rate: float, delta: float) -> void:
	if direction.length_squared() > 0.01:
		var yaw := atan2(-direction.x, -direction.z) # Godot forward is -Z
		bot_character.rotation.y = lerp_angle(bot_character.rotation.y, yaw, delta * rate)

# In the zone: stand on the spot and watch the way the enemy comes from until the flag is ours, then guard it a moment
func _execute_hold(delta: float) -> void:
	if order and OrderGoal.hold(self, delta):
		return
	if not is_instance_valid(target_flag):
		current_state = State.DECIDE_GOAL
		return
	var mine := CapturePoint.owner_for_team(bot_character.team)
	var taken := target_flag.current_owner == mine and not target_flag.is_contested and absf(target_flag.capture_progress) >= 100.0
	if taken and _hold_timer <= 0.0:
		current_state = State.DECIDE_GOAL
		return
	if not taken:
		_hold_timer = difficulty.hold_seconds
	_scan(delta)

# Standing guard: sweep the view over the way the enemy comes from (or where it was last seen)
func _scan(delta: float) -> void:
	_scan_phase += delta
	var enemy_side := (-home_position + bot_character.global_position)
	if _threat_timer > 0.0:
		enemy_side = _threat_position - bot_character.global_position
	enemy_side.y = 0.0
	_turn_toward(enemy_side.normalized().rotated(Vector3.UP, sin(_scan_phase * 0.9) * SCAN_ANGLE), 3.0, delta)

func watch_for_stuck(delta: float, wish: Vector3) -> void:
	var real := bot_character.get_real_velocity()
	if Vector2(real.x, real.z).length() < STUCK_SPEED and wish.length_squared() > 0.01:
		stuck_timer += delta
	else:
		stuck_timer = 0.0
	if stuck_timer >= STUCK_TIME:
		stuck_timer = 0.0
		unstick(wish.normalized())
		BotUnwedge.tighten(self) # off the navmesh: back onto it and round the corner, not through it
		if not _route.is_empty():
			nav_agent.target_position = _route[0]
	_watch_long_stuck(delta, wish)

# B8: the watchdog's shifts and hops did not get the bot anywhere in LONG_STUCK_TIME. Where no human sees it, it is
# moved on to its next route point (what Left 4 Dead does with a stuck survivor bot); in sight it keeps trying.
func _watch_long_stuck(delta: float, wish: Vector3) -> void:
	var here := bot_character.global_position
	if wish.length_squared() <= 0.01 or not _stuck_anchor.is_finite() or here.distance_to(_stuck_anchor) > LONG_STUCK_RADIUS:
		_stuck_anchor = here
		_stuck_long = 0.0
		return
	_stuck_long += delta
	if _stuck_long < LONG_STUCK_TIME or _route.is_empty() or not BotBounds.inside(_route[0], 0.05):
		return
	var lift := Vector3(0.0, 1.0, 0.0)
	if HumanView.sees(get_tree(), here + lift) or HumanView.sees(get_tree(), _route[0] + lift):
		return
	bot_character.global_position = _route[0] + Vector3(0.0, 0.1, 0.0)
	bot_character.velocity = Vector3.ZERO
	nav_agent.target_position = _route[0]
	_stuck_anchor = bot_character.global_position
	_stuck_long = 0.0
	recoveries += 1

# A capsule can end up overlapping a wall corner by a hair, and then every direction reports a zero-length slide.
# Shift the bot to the nearest free spot (preferring the way it wants to go); hop if there is none.
func unstick(move_dir: Vector3) -> void:
	var body_shape := bot_character.get_node("CollisionShape3D") as CollisionShape3D
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = body_shape.shape
	query.collision_mask = bot_character.collision_mask
	var space := bot_character.get_world_3d().direct_space_state
	if BotBackOut.repeated(self) and BotBackOut.start(self, move_dir): # the last shift did not hold: walk out of the V
		return
	for dist: float in [0.12, 0.25, 0.5]:
		for angle: float in [0.0, 0.785, -0.785, 1.571, -1.571, 2.356, -2.356, 3.1416]:
			var offset: Vector3 = move_dir.rotated(Vector3.UP, angle).normalized() * dist + Vector3(0.0, 0.02, 0.0)
			var moved: Transform3D = body_shape.global_transform
			moved.origin += offset
			query.transform = moved
			if space.intersect_shape(query, 1).is_empty():
				bot_character.global_position += offset
				return
	if BotBackOut.start(self, move_dir): # a V: walk out to a navmesh point in reach (scripts/bot_back_out.gd)
		return
	bot_character.velocity.y = BaseCharacter.JUMP_VELOCITY * 0.6

# ---- fighting ---------------------------------------------------------------------------

func execute_combat(delta: float) -> void:
	if not is_instance_valid(current_target) or current_target.health_component.is_dead:
		_leave_combat()
		return

	var target_pos := current_target.global_position
	var to_target := target_pos - bot_character.global_position
	to_target.y = 0.0
	var dist := to_target.length()
	# this step's scan already cast the ray to the unit it picked: no second ray for it
	var in_sight := (_clear_tick == _scan_tick and _clear_of == current_target) or has_line_of_sight(current_target)
	if dist > BotSenses.reach(self) + TARGET_DROP_MARGIN or not in_sight: # M-24: BotSenses.reach = RoleBot.reach unless peppered
		_leave_combat()
		return
	_note_threat(target_pos)
	var toward := to_target.normalized()
	_turn_toward(toward, difficulty.turn_rate_combat, delta)

	# Strafe, and keep the preferred distance
	if strafe_timer <= 0.0:
		strafe_timer = randf_range(difficulty.strafe_seconds.x, difficulty.strafe_seconds.y)
		strafe_direction = 1.0 if randf() > 0.5 else -1.0
	var move_vec := toward.cross(Vector3.UP) * strafe_direction * difficulty.combat_speed_scale
	if dist > difficulty.preferred_range.y:
		move_vec += toward * 0.4
	elif dist < difficulty.preferred_range.x:
		move_vec -= toward * 0.4
	_wish_velocity = move_vec * BaseCharacter.RUN_SPEED
	RoleBot.keep_range(self, dist, toward) # D20: fight from the role's home range (scripts/roles/)
	BotArms.tick(self, dist, delta) # D20: draw the faster weapon, aim a scoped one in (scripts/roles/bot_arms.gd)

	if bot_character.blazing_cooldown_timer <= 0.0 and randf() < difficulty.blazing_uses_per_second * delta:
		bot_character.use_blazing_barrel()

	var weapon := bot_character.current_weapon
	if weapon == null:
		return
	# Magazine dry in the middle of a fight: reload behind something if something is near
	if weapon.is_reloading and weapon.current_ammo <= 0 and _cover_timer <= 0.0:
		_cover_timer = COVER_TIMEOUT
		if randf() < difficulty.cover_use and _plan_route_to_cover(target_pos):
			current_state = State.TAKE_COVER
			return

	# Burst firing: 3-5 rounds then a 0.3 s pause (PRD Section 6)
	if burst_pause_timer > 0.0 or _reaction_timer > 0.0:
		return
	if burst_remaining <= 0:
		burst_remaining = randi_range(difficulty.burst_rounds.x, difficulty.burst_rounds.y)
	if weapon.can_fire() and BotCrouch.may_fire(self): # C-13: no round into its own cover while crouched
		burst_remaining -= 1
		var from_pos := bot_character.global_position + Vector3(0.0, MUZZLE_HEIGHT, 0.0)
		BotArms.fire(self, from_pos, BotSenses.aim(self, sample_aim_point(current_target, difficulty))) # aimed cone, keg pitched for range; M-24 pepper tears
		if burst_remaining <= 0:
			burst_pause_timer = difficulty.burst_pause

## Where a bot with this sheet points its next round at `target`: the centre of mass, or now and then the head,
## with a spherical error round it (PRD section 6).
static func sample_aim_point(target: BaseCharacter, sheet: BotDifficulty) -> Vector3:
	var height := target.head_height if randf() < sheet.head_aim_chance else target.aim_height
	var error := Vector3(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0), randf_range(-1.0, 1.0)).limit_length(1.0) * sheet.aim_error_radius
	return target.global_position + Vector3(0.0, height, 0.0) + error

func _leave_combat() -> void:
	current_target = null
	_seen = null # the pick that stood between scans is the unit just dropped: it comes back only through a scan
	_scan_due = true # and that scan is the next step's, so a bot that lost its target turns to the next at once
	current_state = State.DECIDE_GOAL

# ---- cover and retreat ------------------------------------------------------------------

func _enter_retreat() -> void:
	current_state = State.RETREAT_BANDAGE
	current_target = null
	RoleBot.bandage(bot_character) # feature kits: a Cook bandages through its E
	if not (_threat_timer > 0.0 and _plan_route_to_cover(_threat_position)):
		_route = [_on_navmesh(home_position)]
		nav_agent.target_position = _route[0]

func _execute_take_cover(delta: float) -> void:
	var weapon := bot_character.current_weapon
	var ready_again := weapon == null or (not weapon.is_reloading and weapon.current_ammo > 0)
	if ready_again or _cover_timer <= 0.0:
		current_state = State.DECIDE_GOAL
		return
	if _follow_route(1.0, delta):
		# The agent calls the route finished up to ~2 m short of the spot, and the spot, not the ground before it, is
		# what was checked to be out of sight: walk the last metres straight in (ai_bots "reload out of sight").
		var to_spot: Vector3 = (_route.back() - bot_character.global_position) if not _route.is_empty() else Vector3.ZERO
		to_spot.y = 0.0
		if to_spot.length() > COVER_SPOT_REACHED:
			_wish_velocity = to_spot.normalized() * BaseCharacter.RUN_SPEED
			_turn_toward(to_spot, difficulty.turn_rate_travel, delta)
			return
		# behind the cover: face where the threat was and wait for the magazine
		_turn_toward(_threat_position - bot_character.global_position, difficulty.turn_rate_combat, delta)

# Looks for the nearest walkable spot the threat cannot see (two rings of eight around the bot) and routes to it.
# Returns false when there is none: the bot then fights on in the open.
func _plan_route_to_cover(threat: Vector3) -> bool:
	var nav_map := nav_agent.get_navigation_map()
	if NavigationServer3D.map_get_iteration_id(nav_map) == 0:
		return false
	if SandbagCover.route(self, threat): return true # lane tools a3: behind a mate's sandbags when a wall is near
	var here := bot_character.global_position
	var eye := threat + Vector3(0.0, EYE_HEIGHT, 0.0)
	var best := Vector3.ZERO
	var best_cost := INF
	for ring: float in [0.4, 0.7, 1.0]:
		var radius := difficulty.cover_search_radius * ring
		for step in 8:
			# a set the map's mirror maps onto itself (offsets 0 and 22.5 deg): mirrored camps get mirrored spots
			var angle := (step + (0.5 if ring == 0.7 else 0.0)) * TAU / 8.0
			var candidate := _on_navmesh(here + Vector3(cos(angle), 0.0, sin(angle)) * radius)
			if absf(candidate.y - here.y) > 2.0 or candidate.distance_to(here) < 1.5:
				continue
			# chest height at the candidate (the navmesh floats above the floor): hidden if the ray from the threat is blocked
			if _sight_clear(eye, candidate + Vector3(0.0, 0.7, 0.0)):
				continue
			var cost := candidate.distance_to(here)
			if candidate.distance_to(threat) < here.distance_to(threat) - 1.0:
				cost += 6.0 # do not run toward the gun to hide from it
			if cost < best_cost:
				best_cost = cost
				best = candidate
	if best_cost == INF:
		return false
	_route = [best]
	nav_agent.target_position = best
	return true
