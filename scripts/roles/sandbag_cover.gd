class_name SandbagCover
extends RefCounted
# Lane tools a3 (role wave, the design owner's pick: "Bots use a mate's sandbags as cover. This is what makes a wall count").
# A bot that runs for cover (BotBrain._plan_route_to_cover: its magazine ran dry in a fight, or it breaks off hurt)
# takes the spot behind a wall of its own team when one is near, before the brain's own search for a hidden spot.
# The spot is BEHIND the wall on the side away from the threat and ASIDE of its firing slit (a2: rounds pass the slit,
# so the middle of the wall is no cover), on the half of the wall the bot is nearer. Reloading there it crouches by
# BotCrouch's own rule (the wall hides its crouched chest). No dice, no clock: the same match gives the same cover.
# The wall is not in the navmesh, so a bot takes it only when it can walk straight to the spot (nothing between).

## A wall is "near" within this of the bot (flat metres)
const NEAR: float = 8.0
## The spot's distance behind the wall's middle line, and along the wall from its middle (the slit is +-0.3 m)
const BEHIND: float = 0.9
const ASIDE: float = 0.75
## The threat must stand within this angle of the wall's face (seen from the wall): a threat that looks along the wall
## sees behind it
const FACE_DEG: float = 60.0

## Routes the brain to the spot behind the nearest wall of its team; false when no wall near gives cover from `threat`
static func route(brain: BotBrain, threat: Vector3) -> bool:
	var at: Variant = spot(brain, threat)
	if at == null:
		return false
	brain._route.clear()
	brain._route.append(at as Vector3)
	brain.nav_agent.target_position = at as Vector3
	return true

## The cover spot (on the ground) behind the nearest wall of the bot's team, or null
static func spot(brain: BotBrain, threat: Vector3) -> Variant:
	var unit := brain.bot_character
	var here := unit.global_position
	var best: Variant = null
	var best_d := NEAR
	for node in unit.get_tree().get_nodes_in_group(Sandbags.GROUP):
		var wall := node as Sandbags
		if wall == null or wall.team != unit.team:
			continue
		var origin := wall.global_position
		var d := Vector2(origin.x - here.x, origin.z - here.z).length()
		if d >= best_d:
			continue
		var back := wall.global_basis.z
		var to_threat := threat - origin
		to_threat.y = 0.0
		if to_threat.dot(back) > 0.0:
			back = -back # the side away from the threat
		if to_threat.length() < 0.1 or to_threat.normalized().dot(-back) < cos(deg_to_rad(FACE_DEG)):
			continue
		var along := wall.global_basis.x
		var near_side := 1.0 if (here - origin).dot(along) >= 0.0 else -1.0
		for side: float in [near_side, -near_side]:
			var at := origin + back * BEHIND + along * side * ASIDE
			if not _hidden(brain, threat, at) or not _open(brain, here, at):
				continue
			best = at
			best_d = d
			break
	return best

## The threat's eye sees neither the chest nor the head of a body standing at `at`
static func _hidden(brain: BotBrain, threat: Vector3, at: Vector3) -> bool:
	var eye := threat + Vector3(0.0, BotBrain.EYE_HEIGHT, 0.0)
	return not brain._sight_clear(eye, at + Vector3(0.0, 0.7, 0.0)) and not brain._sight_clear(eye, at + Vector3(0.0, 1.2, 0.0))

## The bot can walk straight to `at`: nothing (the wall itself, a map body) between, and the spot is on the walking map
static func _open(brain: BotBrain, here: Vector3, at: Vector3) -> bool:
	var snapped := brain._on_navmesh(at)
	if Vector2(snapped.x - at.x, snapped.z - at.z).length() > 0.5 or absf(snapped.y - at.y) > 1.0:
		return false
	var lift := Vector3(0.0, 0.5, 0.0)
	return brain._sight_clear(here + lift, at + lift)
