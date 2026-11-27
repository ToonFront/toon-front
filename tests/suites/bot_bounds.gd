extends "res://tests/lib/test_case.gd"
# Feature botwire step 1: bots stay inside the map's play rect (quick_modes "nobody leaves the map"). On the Arena the
# navmesh reaches past the south wall onto the beach, so three paths could put a bot outside: a route point snapped
# there (a retreat to cover or home, an order slot, a flag spot), the B8 long-stuck watchdog's jump to that point,
# and a role's range push (RoleBot.keep_range) toward the wall. One check a path, on the Arena with its real navmesh.
# The bar: a body (capsule radius 0.4 m) standing on the point does not reach the wall line.

const MODES_PATH := "res://scripts/modes/match_modes.gd"
const BODY_RADIUS := 0.4

var def: MapDef

func run() -> void:
	var MM = load(MODES_PATH) if ResourceLoader.exists(MODES_PATH) else null
	var quick: Array = MM.maps_for(&"tdm") if MM else []
	if quick.is_empty():
		check("the Arena is there to test on", false, "no Quick map")
		return
	MM.reset()
	MapRegistry.reset()
	NetBoot.options["mode"] = "tdm"
	MapRegistry.select(quick[0])
	await boot(7)
	await replace_player_with_bot()
	def = MapRegistry.active()
	var unit := _role_unit()
	var brain := brain_of(unit)
	var nav_map := brain.nav_agent.get_navigation_map()
	for i in 600:
		if NavigationServer3D.map_get_iteration_id(nav_map) > 0:
			break
		await frames(1)
	await freeze_ai()
	var beach := Vector3(1.6, 0.0, def.play_south + 3.5)

	# 1. A route point asked for past the wall comes back inside
	var p := brain._on_navmesh(beach)
	check("a route point past the south wall snaps inside the play rect", _inside(p), "%s (south wall at z %.1f)" % [str(p), def.play_south])
	p = brain._on_navmesh(Vector3(def.play_half_x + 4.0, 0.0, 0.0))
	check("a route point past the east wall snaps inside the play rect", _inside(p), str(p))

	# 2. Cover next to the south wall, the threat to the north: the hidden spot is never on the beach
	var by_wall := Vector3(1.0, Terrain.height(1.0, def.play_south - 1.2) + 0.1, def.play_south - 1.2)
	place(unit, by_wall)
	var threat := Vector3(1.0, Terrain.height(1.0, def.play_south - 14.0), def.play_south - 14.0)
	var found := brain._plan_route_to_cover(threat)
	check("a cover spot by the south wall lies inside the play rect", not found or _inside(brain._route[0]), "found %s, spot %s" % [found, str(brain._route[0]) if found else "-"])

	# 3. The B8 watchdog never moves a bot to a route point outside the rect; it still moves one to a point inside
	place(unit, by_wall)
	brain._route = [Vector3(1.6, -0.9, def.play_south + 3.5)]
	brain._stuck_anchor = Vector3.INF
	brain._watch_long_stuck(0.1, Vector3(0.0, 0.0, 6.0))
	brain._watch_long_stuck(BotBrain.LONG_STUCK_TIME + 0.1, Vector3(0.0, 0.0, 6.0))
	check("the long-stuck watchdog does not move a bot past the wall", _inside(unit.global_position), str(unit.global_position))
	var in_spot := brain._on_navmesh(Vector3(1.0, 0.0, def.play_south - 8.0))
	place(unit, by_wall)
	brain._route = [in_spot]
	brain._stuck_anchor = Vector3.INF
	brain._watch_long_stuck(0.1, Vector3(0.0, 0.0, -6.0))
	brain._watch_long_stuck(BotBrain.LONG_STUCK_TIME + 0.1, Vector3(0.0, 0.0, -6.0))
	check("the long-stuck watchdog still moves a bot on to a route point inside", unit.global_position.distance_to(in_spot) < 0.5, "%s, spot %s" % [str(unit.global_position), str(in_spot)])

	# 4. A bot backing off inside its home band does not push into the wall at its back
	var home: Vector2 = RoleCombat.of(Roles.state(unit).role.id).get("home", Vector2.ZERO)
	place(unit, Vector3(1.0, by_wall.y, def.play_south - 0.6))
	brain.strafe_direction = 1.0
	RoleBot.keep_range(brain, maxf(home.x * 0.5, 0.5), Vector3(0.0, 0.0, -1.0))
	check("a bot that backs off at the south wall pushes no further south", brain._wish_velocity.z <= 0.001, "wish %s, home %s" % [str(brain._wish_velocity), str(home)])
	place(unit, Vector3(1.0, by_wall.y, def.play_south - 10.0))
	RoleBot.keep_range(brain, maxf(home.x * 0.5, 0.5), Vector3(0.0, 0.0, -1.0))
	check("away from the wall the same bot still backs off", brain._wish_velocity.z > 0.5, "wish %s" % str(brain._wish_velocity))
	NetBoot.options.erase("mode")

func _inside(p: Vector3) -> bool:
	return absf(p.x) <= def.play_half_x - BODY_RADIUS and p.z >= def.play_north + BODY_RADIUS and p.z <= def.play_south - BODY_RADIUS

## A bot whose role has a home band with an inner edge (it backs off inside it)
func _role_unit() -> BaseCharacter:
	for c in characters():
		var state := Roles.state(c)
		if brain_of(c) and state and state.role and (RoleCombat.of(state.role.id).get("home", Vector2.ZERO) as Vector2).x > 1.0:
			return c
	return null
