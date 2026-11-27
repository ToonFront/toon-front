class_name BotUnwedge
extends RefCounted
# Feature botwire: a stuck bot off the navmesh walks back onto it and round the corner, not through the obstacle.
# The bot's NavigationAgent3D counts a path point as reached at path_desired_distance (1.5 m, scenes/characters/bot.tscn).
# Off the mesh that skips the point where the path enters the mesh and the corner after it, and the bot walks at the
# next point through whatever stands in between: on the Cove a bot in the 0.63 m slot between a district stall's back
# post and its counter (a capsule is 0.8 m wide) aimed past the post for good (sim_match_bots_2, 8 s stuck; lane
# siege saw a combat move push a bot off the mesh into a wall). When the stuck watchdog fires (BotBrain.watch_for_stuck)
# the bot repaths and follows its path point by point (TIGHT_REACH) until it has moved RELEASE_M from where it stuck,
# or RELEASE_S pass. Only a stuck bot changes: a bot that walks freely keeps the agent's own reach.

## The agent's reach while unwedging. The distance is 3D and the mesh lies about 0.4 m above the feet: 0.75 m is about
## 0.63 m across the ground, less than any corner's distance from the obstacle it rounds (the bake's agent_radius 0.75)
const TIGHT_REACH: float = 0.75
const RELEASE_M: float = 2.5
const RELEASE_S: float = 4.0
const REACH := &"unwedge_reach"
const FROM := &"unwedge_from"
const LEFT := &"unwedge_left"

## The stuck watchdog fired: follow the path point by point (the caller repaths right after)
static func tighten(brain: BotBrain) -> void:
	if not brain.has_meta(REACH):
		brain.set_meta(REACH, brain.nav_agent.path_desired_distance)
	brain.nav_agent.path_desired_distance = TIGHT_REACH
	brain.set_meta(FROM, brain.bot_character.global_position)
	brain.set_meta(LEFT, RELEASE_S)

## Every physics frame: give the agent its own reach back once the bot has moved on, or the time is up
static func watch(brain: BotBrain, delta: float) -> void:
	if not brain.has_meta(REACH):
		return
	var left: float = (brain.get_meta(LEFT) as float) - delta
	brain.set_meta(LEFT, left)
	if left <= 0.0 or brain.bot_character.global_position.distance_to(brain.get_meta(FROM) as Vector3) > RELEASE_M:
		release(brain)

static func release(brain: BotBrain) -> void:
	if brain.has_meta(REACH):
		brain.nav_agent.path_desired_distance = brain.get_meta(REACH) as float
		brain.remove_meta(REACH)
