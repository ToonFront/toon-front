class_name TeamDeathmatchMode
extends QuickMode
# Team deathmatch (GAME_DESIGN 10, Quick): no flags. Every respawn costs its side a ticket, as in conquest, and the
# side that runs out first loses (or the side behind when the clock runs out). The map's tickets are the lives.
# Bots with no flag to go for hunt: each walks toward an enemy it picks at random (the seeded match RNG) and picks
# again when it gets there, when that enemy falls, after HUNT_SECONDS, or when something else (a retreat, cover)
# gave it another way to walk. Seeing an enemy, fighting and the rest stay BotBrain's own.

const HUNT_SECONDS: float = 6.0

## BotBrain -> {"prey": BaseCharacter, "goal": Vector3, "until": match time}
var _hunts: Dictionary = {}

func id() -> StringName:
	return MatchModes.TDM

func rules_line() -> String:
	return "team deathmatch: run their tickets out"

func dress_hud(hud: HUD) -> void:
	super.dress_hud(hud)
	for badge: Control in [hud.flag_a_badge, hud.flag_b_badge, hud.flag_c_badge]:
		badge.visible = false

func steer_bot(brain: BotBrain, delta: float) -> bool:
	if not gm.capture_points.is_empty():
		return false
	if NavigationServer3D.map_get_iteration_id(brain.nav_agent.get_navigation_map()) == 0:
		return true # the navigation map is not synchronized yet (a bot's first frame): it waits a frame
	var hunt: Dictionary = _hunts.get(brain, {})
	var prey: BaseCharacter = hunt.get("prey") if not hunt.is_empty() and is_instance_valid(hunt.get("prey")) else null
	var stale: bool = prey == null or prey.health_component.is_dead or gm.match_time >= float(hunt["until"]) \
		or brain._route.is_empty() or not (brain._route.back() as Vector3).is_equal_approx(hunt["goal"])
	if stale:
		prey = _pick_prey(brain.bot_character)
		if prey == null:
			_hunts.erase(brain)
			return false # nobody to hunt: the bot waits, as it would
		var goal := brain._on_navmesh(prey.global_position)
		_hunts[brain] = {"prey": prey, "goal": goal, "until": gm.match_time + HUNT_SECONDS}
		brain.target_flag = null
		brain._route = [goal]
		brain.nav_agent.target_position = goal
	if brain._follow_route(brain.difficulty.travel_speed_scale, delta):
		_hunts.erase(brain) # there: the next frame picks again
	# A hunt walks in DECIDE_GOAL, where BotBrain zeroes stuck_timer after the steer, so its unstick never fired and a
	# bot pinned on a wall's corner stood there (seed 1007: at the spawn wall's end). The hunt carries both clocks over
	# (the long one too: B8's recovery, feature intfix4).
	watch_steered(brain, delta)
	return true

func _pick_prey(hunter: BaseCharacter) -> BaseCharacter:
	var alive: Array[BaseCharacter] = []
	for node in get_tree().get_nodes_in_group("characters"):
		var other := node as BaseCharacter
		if other and other.team != hunter.team and not other.health_component.is_dead:
			alive.append(other)
	return alive[randi() % alive.size()] if not alive.is_empty() else null
