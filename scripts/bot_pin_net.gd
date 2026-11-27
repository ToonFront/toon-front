class_name BotPinNet
extends RefCounted
# Feature pinbot: the safety net under every walking bot. A bot in NAVIGATE that wants to move but stays within MOVE_M of
# one spot for WINDOW_S (physics ticks) is pinned: whatever it steers at keeps it pressed into a body. sim_match_afk_1
# (seed 101, Cove, t 308-321): Hayes stood 12.75 s north of two carts parked touching, the cart skirt's greedy corner
# pushing him into a static map body; the stuck watch's shifts and back-outs each held a moment, then the same corner
# pulled him back. Other pins of the same class: a skirt corner by a prop (seed 1, 20 s), a skirt and a repath taking
# turns (siege 8009, 17 s). So the net does not route: it backs the bot out (BotBackOut), bans the target that pinned it
# for BAN_S (the skirt corner, or the navmesh waypoint, which is also the way into a cart box it pressed into) and lets it plan afresh, the
# skirt from scratch (in the match a state change that cleared the skirt released him). A second pin within AGAIN_M of
# the first in AGAIN_S widens the ban to every corner within WIDE_M of the pin. Server-side (bots think only there),
# deterministic (physics ticks, no clock, no random), no packet.

const WINDOW_S: float = 1.5
const MOVE_M: float = 0.3
const BAN_S: float = 10.0
const AGAIN_M: float = 1.5
const AGAIN_S: float = 30.0
const WIDE_M: float = 1.5
## A corner or waypoint this near a banned point is banned (a skirt corner counts as reached SKIRT_AT 0.6 m off)
const BAN_M: float = 0.75

## The window is sampled this often (ticks): pinned = the last sample within MOVE_M of the one WINDOW_S before it. Net
## displacement, not a stand: a pinned walker jitters (the stuck watch shifts it 0.12-0.5 m and the corner pulls it
## back; cart_skirt walk 5 on the base: 9 s at the pin, its longest stand within 0.3 m only 1.85 s)
const SAMPLE_TICKS: int = 6
const TRACK := &"pin_net_track" # [[Vector3, frame], ...] the samples of the window
const BANS := &"pin_net_bans" # [[Vector2 point, float radius, int until_frame, StringName kind], ...]
const PINS := &"pin_net_pins" # [[Vector2 at, int frame], ...] the pins of the last AGAIN_S
const FIRES := &"pin_net_fires"
## Set by the cart skirt each tick it steers: the corner it steers at (scripts/vehicles/cart_bot.gd)
const AIM := &"pin_net_aim"

## All bots of this process: the net's fires and the alive bot ticks it watched (sim_match prints the rate)
static var fires: int = 0
static var bot_ticks: int = 0

## Every bot tick, before the brain thinks: the wish and state are the last tick's
static func watch(brain: BotBrain) -> void:
	bot_ticks += 1
	var unit := brain.bot_character
	var here := unit.global_position
	var now := Engine.get_physics_frames()
	# a back-out (the stuck watch's) counts as walking: a walker that backs out and is pulled back in is pinned
	var walking := brain.current_state == BotBrain.State.NAVIGATE and brain._wish_velocity.length_squared() > 0.01 \
		and not is_instance_valid(unit.get(&"ride")) and not brain.has_meta(&"cart_walk")
	if not walking:
		if brain.has_meta(TRACK):
			brain.remove_meta(TRACK)
		return
	if now % SAMPLE_TICKS != 0:
		return
	var track: Array = brain.get_meta(TRACK, [])
	track.append([here, now])
	var span := roundi(WINDOW_S * Engine.physics_ticks_per_second)
	while track.size() > 1 and now - (track[1][1] as int) >= span:
		track.pop_front()
	brain.set_meta(TRACK, track)
	if now - (track[0][1] as int) < span or _flat(here, track[0][0] as Vector3) >= MOVE_M:
		return
	brain.remove_meta(TRACK)
	_fire(brain, here, now)

static func _fire(brain: BotBrain, here: Vector3, now: int) -> void:
	var tps := Engine.physics_ticks_per_second
	fires += 1
	brain.set_meta(FIRES, int(brain.get_meta(FIRES, 0)) + 1)
	var me := Vector2(here.x, here.z)
	var until := now + roundi(BAN_S * tps)
	var bans: Array = (brain.get_meta(BANS, []) as Array).filter(func(b: Array) -> bool: return (b[2] as int) > now)
	var target := _target(brain, me)
	bans.append([target[0], target[1], until, target[2]])
	var pins: Array = (brain.get_meta(PINS, []) as Array).filter(func(p: Array) -> bool: return now - (p[1] as int) <= roundi(AGAIN_S * tps))
	var again := pins.any(func(p: Array) -> bool: return (p[0] as Vector2).distance_to(me) <= AGAIN_M)
	if again:
		bans.append([me, WIDE_M, until, &"wide"])
	pins.append([me, now])
	brain.set_meta(BANS, bans)
	brain.set_meta(PINS, pins)
	# plan afresh: the skirt from scratch (its reached corners and graph), the agent from where the back-out ends
	for key: StringName in [&"cart_skirt", &"cart_skirt_done", &"cart_skirt_graph", AIM]:
		if brain.has_meta(key):
			brain.remove_meta(key)
	var wish := brain._wish_velocity
	var backed := BotBackOut.start(brain, -Vector3(wish.x, 0.0, wish.z).normalized())
	if not brain._route.is_empty():
		brain.nav_agent.target_position = brain._route[0]
	print_rich("PIN_NET %s frame %d at (%.2f, %.2f): banned %s (%.2f, %.2f)%s, back-out %s" % [brain.bot_character.character_name, now,
		me.x, me.y, target[2], (target[0] as Vector2).x, (target[0] as Vector2).y, ", widened" if again else "", backed])

## What it steered at: [point, ban radius, kind]
static func _target(brain: BotBrain, me: Vector2) -> Array:
	if brain.has_meta(AIM) and brain.has_meta(&"cart_skirt"):
		return [brain.get_meta(AIM) as Vector2, BAN_M, &"corner"]
	# the navmesh waypoint (a cart box it pressed into without the skirt on lies on the way to it: the navmesh knows no
	# cart, and a ban of the box would turn the skirt on where its own test sees the way clear, and off again next tick)
	var next := brain.nav_agent.get_next_path_position()
	return [Vector2(next.x, next.z), BAN_M, &"waypoint"]

## True when `point` lies in a live ban of `kind` (or of any kind when kind is empty); &"wide" bans cover every kind
static func banned(brain: BotBrain, point: Vector2, kind: StringName = &"") -> bool:
	if not brain.has_meta(BANS):
		return false
	var now := Engine.get_physics_frames()
	for b: Array in brain.get_meta(BANS):
		if (b[2] as int) > now and (kind.is_empty() or b[3] == kind or b[3] == &"wide") and (b[0] as Vector2).distance_to(point) <= (b[1] as float):
			return true
	return false

## The path point the bot walks at: past a banned waypoint to the one after it
static func aim(brain: BotBrain, next_point: Vector3) -> Vector3:
	if not brain.has_meta(BANS) or not banned(brain, Vector2(next_point.x, next_point.z), &"waypoint"):
		return next_point
	var path := brain.nav_agent.get_current_navigation_path()
	var i := brain.nav_agent.get_current_navigation_path_index() + 1
	return path[i] if i < path.size() else next_point

static func forget(brain: BotBrain) -> void:
	for key: StringName in [TRACK, BANS, PINS, AIM]:
		if brain.has_meta(key):
			brain.remove_meta(key)

static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()
