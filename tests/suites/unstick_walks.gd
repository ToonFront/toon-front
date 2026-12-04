extends "res://tests/lib/test_case.gd"
# Feature unstick: spots where a bot stood stuck 8 s on its way (sim_match, quick_modes), each staged on its own so the
# check does not hang on one seed's history. A bot stands on the spot as the probe found it, its route set to the
# probe's nav target, nobody else awake; it must leave the spot (LONG_STUCK_RADIUS) within WALK_OUT_S on its own.
# WALK_OUT_S is under BotBrain.LONG_STUCK_TIME, so the B8 move (which a human in sight blocks) never counts as a pass.
# - Cove crate: sim_match_afk_1 (seed 101, afk, wagon on, integrate 7af256b) t 275 Blue's Miller at (-54.25, -12.85),
#   next path point (-52, -14.25), pressed into Cover/DistrictCrateAWest (floor false).
# - Cove sandbags: the same run, t 170 Red's Brandt at (-20.0, -17.02), wedged between his own Sandbags wall (set down
#   8.3 s before, across his own path to (-22.77, -12.75)) and the map's CrateWallEast; the wall stands where the probe
#   (.runs/afkJ, escort's tree) found it.
# - Lighthouse south wall: siege_sims seed 8035 (tier bosun, integrate 7af256b) t 986 the enemy Vance at (8.45, 0, 41.6),
#   pressed into Map/Boundary/WallSouth, his agent path starting at (8.45, -0.5, 44): his closest navmesh point lies on
#   the strip past the wall (siege bakes the Boundary and the Dressing into the mesh), so the path never leads him off
#   the wall. Staged in siege mode on Lighthouse (the only bake with that strip), the run and the Director stopped.
# - Arena koth wall (T-12): tools head b33c36b/fa89e6f, quick_modes koth:1008 on GitHub (2 of 2 runs, run-20261203-220658),
#   t 130 Miller (TAKE_FLAG, route (22.2, 0.6, 1)) at (15.40, -2.24), pressed into a Sapper's Sandbags wall at
#   (15.8, 0, -1.6), contact normal (-0.89, 0, -0.45). The navmesh never knew the wall, so every repath ran through it;
#   PIN_NET fired 5 times, each waypoint ban (0.75 m) missed the next repath's point 0.2-0.8 m further on. No sapper
#   rule for it (the wall's Sapper is not staged). Red's first unit walks: koth keeps the player in Blue's seat.
# The case is staged only if the bot's capsule, grown by TOUCH_M, touches the named obstacle at the start.

const WALK_OUT_S := 3.0
const WALK_S := 8.0
const TOUCH_M := 0.12
const AFTER_S := 3.0
const GAIN_M := 3.0
const SPOTS := [
	{"map": &"cove", "name": "crate", "obstacle": "DistrictCrateAWest", "spot": Vector3(-54.249, 0.004, -12.847),
		"team": BaseCharacter.Team.BLUE, "flag": "alpha", "goal": Vector3(-31.841, 0.4, -7.127), "face": Vector3(-52.0, 0.4, -14.25)},
	{"map": &"cove", "name": "sandbags", "obstacle": "Sandbags", "spot": Vector3(-19.9997, 0.0002, -17.0223),
		"team": BaseCharacter.Team.RED, "flag": "alpha", "goal": Vector3(-24.6999, 0.4, -8.9211), "face": Vector3(-22.7672, 0.4, -12.7538),
		"sandbags": Transform3D(Vector3(-0.216065, 0.0, -0.976379), Vector3(0.0, 1.0, 0.0), Vector3(0.976379, 0.0, -0.216065), Vector3(-20.73625, 0.0, -17.11147))},
	{"map": &"lighthouse", "mode": "siege", "name": "south wall", "obstacle": "WallSouth", "spot": Vector3(8.45, 0.0, 41.6),
		"team": BaseCharacter.Team.RED, "flag": "", "goal": Vector3(27.0, 0.5, 21.42), "face": Vector3(8.45, -0.5, 44.0),
		"park": Vector3(-30.0, -40.0, 90.0)},
	{"map": &"arena", "mode": "koth", "name": "koth wall", "obstacle": "Sandbags", "spot": Vector3(15.40, 0.0, -2.24),
		"team": BaseCharacter.Team.RED, "flag": "", "goal": Vector3(22.2, 0.6, 1.0), "face": Vector3(22.2, 0.6, 1.0), "no_sapper_rule": true,
		"sandbags": Transform3D(Vector3(0.451, 0.0, -0.8924), Vector3(0.0, 1.0, 0.0), Vector3(0.8924, 0.0, 0.451), Vector3(15.8, 0.0, -1.6))},
]

func run() -> void:
	var boots: Array[String] = [] # one boot a map and mode: "<map>|<mode>"
	for case: Dictionary in SPOTS:
		var key := "%s|%s" % [case.map, case.get("mode", "")]
		if not boots.has(key):
			boots.append(key)
	for key in boots:
		var map_id := StringName(key.get_slice("|", 0))
		var mode := key.get_slice("|", 1)
		if not MapRegistry.all_ids().has(map_id):
			check("the map %s of a stuck spot is in MapRegistry" % map_id, false, "ids %s" % str(MapRegistry.all_ids()))
			continue
		MapRegistry.select(map_id)
		if mode != "":
			MatchModes.reset()
			NetBoot.options["mode"] = mode
		await boot(2)
		NetBoot.options.erase("mode")
		if mode == "":
			await replace_player_with_bot()
		var nav_map := RID()
		for c: BaseCharacter in characters():
			if brain_of(c):
				nav_map = brain_of(c).nav_agent.get_navigation_map()
				break
		for i in 600:
			if NavigationServer3D.map_get_iteration_id(nav_map) > 0:
				break
			await frames(1)
		await freeze_ai()
		var command := main_node.get_node_or_null("SquadCommand")
		if command:
			command.set_physics_process(false) # no orders: the bot walks its route on its own
		_stop_mode_run()
		for case: Dictionary in SPOTS:
			if "%s|%s" % [case.map, case.get("mode", "")] == key:
				print("INFO  %s %s: booted in mode %s" % [case.map, case.name, MatchModes.active_id()])
				await _walk_out(case, nav_map)
				if case.has("sandbags") and not case.get("no_sapper_rule", false):
					await _sapper_rule(case)
		await unboot()
		if mode != "":
			MatchModes.reset()
	MapRegistry.reset()

## A mode with a run of its own (Harbour Siege: the rounds and the Director's waves) stops, so nobody spawns in a walk
func _stop_mode_run() -> void:
	var mode = gm.get("mode")
	if mode == null:
		return
	for child_name in ["SiegeRun", "SiegeDirector"]:
		var node: Node = mode.get_node_or_null(child_name)
		if node:
			if node.has_method("stop"):
				node.call("stop")
			node.set_process(false)
			node.set_physics_process(false)

## plant=1 (or the suite unstick_walks_plant): the T-9 check's proof, one bot pinned at the 1.6 m wall must FAIL it
func planted() -> bool:
	return int(arg("plant", 0)) == 1

func _walk_out(case: Dictionary, nav_map: RID) -> void:
	var unit: BaseCharacter = team_units(case.team)[0]
	var mode = gm.get("mode")
	if mode and mode.has_method("benched") and mode.benched(unit):
		mode.field(unit, case.spot, 0.0) # a benched siege enemy comes on the field as the Director fields it
	var park: Vector3 = case.get("park", Vector3(-8.0, 0.05, 30.0))
	var i := 0
	for c: BaseCharacter in characters():
		if c != unit:
			place(c, park + Vector3(i * 2.0, 0.0, 0.0)) # out of the way and out of sight, frozen
			c.set_physics_process(false)
			i += 1
	var extra: Array[Node] = []
	if case.has("sandbags"):
		var wall := Sandbags.new()
		wall.team = case.team
		gm.add_child(wall)
		wall.global_transform = case.sandbags
		extra.append(wall)
	var brain := brain_of(unit)
	place(unit, case.spot, rad_to_deg(yaw_towards(case.spot, case.face)))
	await frames(2)
	var touching := _touches(unit, case.obstacle)
	brain.reset()
	brain.target_flag = flag(case.flag) if case.flag != "" else _flag_near(case.goal)
	brain._route.clear()
	brain._route.append(case.goal)
	brain.nav_agent.target_position = case.goal
	brain.current_state = BotBrain.State.NAVIGATE
	unit.set_physics_process(true)
	brain.set_physics_process(true)
	var start: Vector3 = unit.global_position
	var on_mesh := NavigationServer3D.map_get_closest_point(nav_map, start)
	var off_mesh := Vector2(on_mesh.x - start.x, on_mesh.z - start.z).length()
	var out_at := -1.0
	var trail: Array = []
	var hops := 0
	var recovered := brain.recoveries
	var pin: bool = planted() and case.obstacle == "Sandbags" # the planted fault (T-9 proof): the bot is held at the wall
	for step in roundi(WALK_S / 0.25):
		await sim_seconds(0.25)
		if pin:
			unit.global_position = start
			unit.velocity = Vector3.ZERO
		var here := unit.global_position
		if not unit.is_on_floor():
			hops += 1
		if step % 2 == 1:
			trail.append("%.1f,%.1f,%.1f" % [here.x, here.y, here.z])
		if Vector2(here.x - start.x, here.z - start.z).length() > BotBrain.LONG_STUCK_RADIUS:
			out_at = (step + 1) * 0.25
			break
	var gap_start := _flat(start, case.goal)
	var at_out := "route %s, nav target %s, finished %s, flag %s" % [str(brain._route), str(brain.nav_agent.target_position), brain.nav_agent.is_navigation_finished(),
		str(brain.target_flag.global_position) if is_instance_valid(brain.target_flag) else "-"]
	var after: Array = []
	var done_at := -1.0 # the walk reached its goal and the brain planned anew (a new route): the way on is judged there
	if out_at >= 0.0: # where the way out leads: on toward the goal, or back into the spot
		for step in roundi(AFTER_S / 0.25):
			await sim_seconds(0.25)
			var p := unit.global_position
			if brain._route.is_empty() or not brain._route.back().is_equal_approx(case.goal):
				done_at = (step + 1) * 0.25
				after.append("%.1f,%.1f goal done" % [p.x, p.z])
				break
			var nxt := brain.nav_agent.get_current_navigation_path()
			var rs := Roles.state(unit)
			after.append("%.1f,%.1f d%d p%d%s" % [p.x, p.z, (brain.get_meta(&"pin_net_detour", [[]])[0] as Array).size(), nxt.size(), " hook" if rs and rs.pull != null else ""])
	var gained := gap_start - _flat(unit.global_position, case.goal)
	print("INFO  %s %s: the brain when it was out: %s; %.0f s after: state %d, route %s, nav target %s, flag %s; after it was out (x,z, detour points left, path points, hook: a grapnel pull) %s; path %s" % [case.map, case.name, at_out, AFTER_S, brain.current_state,
		str(brain._route), str(brain.nav_agent.target_position), str(brain.target_flag.global_position) if is_instance_valid(brain.target_flag) else "-", str(after),
		str(Array(brain.nav_agent.get_current_navigation_path()).map(func(v: Vector3) -> String: return "%.1f,%.1f" % [v.x, v.z]))])
	unit.set_physics_process(false)
	brain.set_physics_process(false)
	for n in extra:
		n.queue_free()
	print("INFO  %s %s: role %s" % [case.map, case.name, str(Roles.of(unit).id) if Roles.of(unit) else "-"])
	print("INFO  %s %s: start %s, %.2f m off the mesh, touching %s, out at %.2f s, B8 moves %d, airborne samples %d, state %d, %.1f s after: %.2f m nearer the goal at %s, trail %s" % [
		case.map, case.name, str(start), off_mesh, touching, out_at, brain.recoveries - recovered, hops, brain.current_state, AFTER_S, gained, str(unit.global_position), str(trail)])
	check("%s %s: the bot starts against %s (the case is staged)" % [case.map, case.name, case.obstacle], touching)
	# main's T-9: the 3 s bar is for an obstacle a bot can hop (<= 1.0 m); round the 1.6 m Sandbags wall (T-5: nobody
	# hops it) the bar is no stuck bot (out within 8 s), the walk-round time printed
	var limit := WALK_OUT_S if case.obstacle != "Sandbags" or (Sandbags.SIZE as Vector3).y <= 1.0 else WALK_S
	check("%s %s: a bot at %s against %s walks out on its way within %.0f s" % [case.map, case.name, str(case.spot),
		case.obstacle, limit], out_at >= 0.0 and out_at <= limit, "out at %.2f s (-1: still there after %.0f s)%s" % [out_at, WALK_S, ("; the wall %.1f m high, the walk round it %.2f s" % [(Sandbags.SIZE as Vector3).y, out_at]) if case.obstacle == "Sandbags" else ""])
	check("%s %s: the way out leads on, not back in (%.0f s after it is out or when its walk ends, at least %.0f m nearer its goal)" % [case.map, case.name, AFTER_S, GAIN_M],
		out_at >= 0.0 and gained >= GAIN_M, "%.2f m%s" % [gained, (", its walk done and a new one planned %.2f s after it was out" % done_at) if done_at >= 0.0 else ""])

## True when the unit's capsule, grown by TOUCH_M, overlaps a body whose name is `obstacle` (or any Sandbags wall)
func _touches(unit: BaseCharacter, obstacle: String) -> bool:
	var body_shape := unit.get_node("CollisionShape3D") as CollisionShape3D
	var capsule := (body_shape.shape as CapsuleShape3D).duplicate() as CapsuleShape3D
	capsule.radius += TOUCH_M
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = capsule
	query.collision_mask = ShotSkin.unit_mask() # what the bot walks into (the walk layer while a map is up)
	query.transform = body_shape.global_transform
	for hit: Dictionary in unit.get_world_3d().direct_space_state.intersect_shape(query, 16):
		var body := hit.collider as Node
		if body and (String(body.name) == obstacle or (obstacle == "Sandbags" and body is Sandbags)):
			return true
	return false

## The flag nearest a spot (a mode whose flags have other ids, like Harbour Siege's)
func _flag_near(spot: Vector3) -> CapturePoint:
	var best: CapturePoint = null
	for f: CapturePoint in flags():
		if best == null or _flat(f.global_position, spot) < _flat(best.global_position, spot):
			best = f
	return best

func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

## "Sandbags never trap a bot": the Sapper bot that set Brandt's wall (it stood Sandbags.AHEAD behind it, facing a
## fight on the far side, its route on to the case's goal) must not set it there: the wall crosses its own path and
## leaves a slot narrower than a capsule by CrateWallEast. The rule runs end to end (RoleBot._sapper, the bot's
## think step), and the wall the other way (behind the Sapper, off its path) shows that the path look tells the two apart.
func _sapper_rule(case: Dictionary) -> void:
	var unit: BaseCharacter = team_units(case.team)[0]
	var brain := brain_of(unit)
	var wall_xf: Transform3D = case.sandbags
	var flat := -wall_xf.basis.z
	var stand := wall_xf.origin - flat * Sandbags.AHEAD
	place(unit, stand + Vector3(0.0, 0.05, 0.0), rad_to_deg(yaw_towards(stand, stand + flat)))
	var enemy: BaseCharacter = team_units(BaseCharacter.Team.BLUE if case.team == BaseCharacter.Team.RED else BaseCharacter.Team.RED)[0]
	place(enemy, stand + flat * 12.0)
	var state := Roles.assign(unit, &"sapper")
	unit.set_physics_process(true)
	await frames(6)
	unit.set_physics_process(false)
	brain.reset()
	brain._route.clear()
	brain._route.append(case.goal)
	brain.nav_agent.target_position = case.goal
	brain.current_state = BotBrain.State.COMBAT
	brain.current_target = enemy
	var behind := Transform3D(Basis(Vector3.UP, PI) * wall_xf.basis, stand - flat * Sandbags.AHEAD)
	var crosses := SapperSpot.crosses_path(brain, wall_xf.origin, wall_xf.basis)
	var crosses_behind := SapperSpot.crosses_path(brain, behind.origin, behind.basis)
	var pocket := SapperSpot.leaves_pocket(unit, wall_xf.origin, wall_xf.basis)
	var walls := func() -> int: return unit.get_tree().get_nodes_in_group(Sandbags.GROUP).size()
	var before: int = walls.call()
	state.tool_cooldown = 0.0
	RoleBot._sapper(brain, state)
	await frames(2)
	var placed: int = walls.call() - before
	var free_spot := placed == 0 and Sandbags.place(state, flat) # the spot itself takes a wall: the refusal is the rule's
	print("INFO  %s sapper rule: stands %s on floor %s, the wall crosses its path %s (the wall behind it: %s), leaves a pocket %s, walls set %d, the tool alone sets it %s" % [
		case.map, str(unit.global_position), unit.is_on_floor(), crosses, crosses_behind, pocket, placed, free_spot])
	check("%s %s: the path look sees Brandt's wall across the Sapper's way and not the wall behind it (the look ran)" % [case.map, case.name],
		crosses and not crosses_behind)
	check("%s %s: a Sapper bot in a fight does not set its wall across its own path into a pocket (Sandbags never trap a bot)" % [case.map, case.name],
		unit.is_on_floor() and placed == 0 and free_spot, "walls set %d, on floor %s, the tool alone sets it %s" % [placed, unit.is_on_floor(), free_spot])
	for node in unit.get_tree().get_nodes_in_group(Sandbags.GROUP):
		node.free()
	brain.current_state = BotBrain.State.DECIDE_GOAL
	brain.current_target = null
