extends "res://tests/lib/test_case.gd"
# Feature botwire: a bot pushed off the navmesh against an obstacle walks back onto the mesh and on, not into the obstacle.
# - Cove: sim_match_bots_2 "no bot stands stuck for 8 s": Blue's Brooks at (-50.6, -19.5) on its way to alpha, velocity
#   0, pressed between a district stall's back post and its counter (the mirror spot (+50.6, -19.5) gave feature escort
#   stuck records too). The back posts stand 0.63 m off the counter: a capsule (radius 0.4 m) can be pushed into that
#   slot but the navmesh path leads on through the gap.
# - Not here: feature siege's deckhand 8002 (Lighthouse Point, Pat at (-4, 5, -3.34) by Cover/YardWallSouthWest). Staged
#   in this tree with its own goal (-25.11, 0.5, 20.79), a plain bot walks out in 0.5 s with or without BotUnwedge:
#   siege's nav watch shows Pat's wish flip between the path and a fixed (-0.28, 0, 0.96) at run speed (8009 too, on
#   the mesh), so a second steer in siege's tree pins it, not the off-mesh reach (feature botwire-9, 2026-11-24).
# The check, deterministic: a bot stood on each spot, walking to its flag with nobody else awake, is out of the spot
# (LONG_STUCK_RADIUS from it) within WALK_OUT_S. The spot must lie off the navmesh (OFF_MESH_M), or the case is not staged.

const WALK_OUT_S := 3.0
const OFF_MESH_M := 0.3
const SPOTS := [
	{"map": &"cove", "obstacle": "DistrictStallNorthWest", "spot": Vector3(-50.61, 0.05, -19.51), "team": BaseCharacter.Team.BLUE, "flag": "alpha"},
	{"map": &"cove", "obstacle": "DistrictStallNorthEast", "spot": Vector3(50.61, 0.05, -19.51), "team": BaseCharacter.Team.RED, "flag": "charlie"},
]

func run() -> void:
	var maps: Array[StringName] = []
	for case: Dictionary in SPOTS:
		if not maps.has(case.map):
			maps.append(case.map)
	for map_id in maps:
		if not MapRegistry.all_ids().has(map_id):
			check("the map %s of a wedge spot is in MapRegistry" % map_id, false, "ids %s" % str(MapRegistry.all_ids()))
			continue
		MapRegistry.select(map_id)
		await boot(2)
		await replace_player_with_bot()
		var any := brain_of(characters()[0])
		var nav_map := any.nav_agent.get_navigation_map()
		for i in 600:
			if NavigationServer3D.map_get_iteration_id(nav_map) > 0:
				break
			await frames(1)
		await freeze_ai()
		var command := main_node.get_node_or_null("SquadCommand")
		if command:
			command.set_physics_process(false) # no orders: the bot walks to its flag on its own
		for case: Dictionary in SPOTS:
			if case.map == map_id:
				await _walk_out(case, nav_map)
		await unboot()
	MapRegistry.reset()

func _walk_out(case: Dictionary, nav_map: RID) -> void:
	var units := team_units(case.team)
	var unit: BaseCharacter = units[0]
	var i := 0
	for c: BaseCharacter in characters():
		if c != unit:
			place(c, Vector3(-8.0 + i * 2.0, 0.05, 30.0)) # out of the way and out of sight, frozen
			i += 1
	var target := flag(case.flag)
	var brain := brain_of(unit)
	place(unit, case.spot, yaw_towards(case.spot, target.global_position))
	await frames(2)
	brain.reset()
	brain.go_to_flag(target, false)
	unit.set_physics_process(true)
	brain.set_physics_process(true)
	var start: Vector3 = unit.global_position
	var on_mesh := NavigationServer3D.map_get_closest_point(nav_map, start)
	var off_mesh := Vector2(on_mesh.x - start.x, on_mesh.z - start.z).length()
	var out_at := -1.0
	var trail: Array = []
	var recovered := brain.recoveries
	for step in roundi(8.0 / 0.25):
		await sim_seconds(0.25)
		var here := unit.global_position
		if step % 2 == 1:
			trail.append("%.1f,%.1f" % [here.x, here.z])
		if out_at < 0.0 and Vector2(here.x - start.x, here.z - start.z).length() > BotBrain.LONG_STUCK_RADIUS:
			out_at = (step + 1) * 0.25
			break
	unit.set_physics_process(false)
	brain.set_physics_process(false)
	print("INFO  %s %s: start %s, %.2f m off the mesh, out at %.2f s, B8 moves %d, state %d, route %s, trail %s" % [
		case.map, case.obstacle, str(start), off_mesh, out_at, brain.recoveries - recovered, brain.current_state,
		str(brain._route), str(trail)])
	check("%s: the bot stands off the navmesh by %s (the case is staged)" % [case.map, case.obstacle],
		off_mesh >= OFF_MESH_M, "%.2f m off, want >= %.2f" % [off_mesh, OFF_MESH_M])
	check("%s: a bot off the navmesh by %s (%s) walks out on its way to %s within %.0f s" % [case.map, case.obstacle,
		str(case.spot), case.flag, WALK_OUT_S], out_at >= 0.0 and out_at <= WALK_OUT_S,
		"out at %.2f s (-1: still there after 8 s)" % out_at)
