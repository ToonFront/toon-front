extends SceneTree
# Footprint probe: loads one map in the real game (headless), measures it as the checks do, writes JSON for plot.py.
#
#   godot --headless --path . --script tools/map_kit/probe.gd -- map=<id> out=/abs/probe.json
#
# The JSON: the map's bounds, flags (and what building each flag sees), camps, flank lanes, test spots, ambient
# zones, every collider's ground rectangle (with its scene and whether it is a building), a height grid (2 m) and
# the walkable navmesh cells (2 m) with the ones that are not reachable from both camps.

const MapProbe := preload("res://tests/lib/map_probe.gd")

func _initialize() -> void:
	GameSettings.config_path = ""
	_go()

func _go() -> void:
	await process_frame
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.split("=", true, 1)
		if kv.size() == 2:
			args[kv[0]] = kv[1]
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	for i in 4:
		await physics_frame
	for c in get_nodes_in_group("characters"):
		c.set_physics_process(false)
		var brain: Node = c.get_node_or_null("BotBrain")
		if brain:
			brain.set_physics_process(false)
	var def := MapRegistry.active()
	var map: Node = main.get_node("Map")
	var space := root.get_world_3d().direct_space_state
	var out := {"id": String(def.id), "name": def.display_name, "bounds": [def.bounds().position.x, def.bounds().position.y, def.bounds().end.x, def.bounds().end.y],
		"mesh": [def.mesh_min.x, def.mesh_min.y, def.mesh_max.x, def.mesh_max.y], "sea_level": def.sea_level, "flank_lane_z": def.flank_lane_z,
		"camps": [[def.blue_camp.x, def.blue_camp.z], [def.red_camp.x, def.red_camp.z]], "camp_radius": def.camp_radius,
		"area_per_player": def.area_per_player(10)}
	var flags := []
	for f in def.flags:
		var seen := MapProbe.seen_building(space, f.position, map, 25.0)
		flags.append({"id": String(f.id), "short": f.short_name, "name": f.name, "x": f.position.x, "y": f.position.y, "z": f.position.z, "radius": f.radius,
			"sees": seen.get("name", ""), "sees_m": seen.get("distance", -1.0)})
	out["flags"] = flags
	out["spots"] = def.test_spots.map(func(r: Rect2) -> Array: return [r.position.x, r.position.y, r.end.x, r.end.y])
	out["blocked_spots"] = MapProbe.blocked_spots(space, def)
	out["zones"] = def.ambient_zones.map(func(z: MapSpot) -> Array: return [String(z.name), z.position.x, z.position.z, z.radius])
	var buildings := MapProbe.buildings(map)
	var rects := []
	for fp in MapProbe.footprints(map):
		var r: Rect2 = fp["rect"]
		rects.append({"name": fp["name"], "scene": fp["scene"], "x0": snappedf(r.position.x, 0.01), "z0": snappedf(r.position.y, 0.01), "x1": snappedf(r.end.x, 0.01), "z1": snappedf(r.end.y, 0.01),
			"building": buildings.has(fp["body"]), "height": snappedf(MapProbe.body_height(fp["body"]), 0.01)})
	out["footprints"] = rects
	var heights := []
	for iz in range(def.mesh_min.y, def.mesh_max.y + 1, 2):
		var row := []
		for ix in range(def.mesh_min.x, def.mesh_max.x + 1, 2):
			row.append(snappedf(def.height(ix, iz), 0.01))
		heights.append(row)
	out["heights"] = heights
	var region: NavigationRegion3D = map.get_node("NavigationRegion3D")
	var nav_map := region.get_navigation_map()
	var walk := []
	var islands := []
	var bounds := def.bounds()
	for ix in range(ceili(bounds.position.x) + 1, floori(bounds.end.x), 2):
		for iz in range(ceili(bounds.position.y) + 1, floori(bounds.end.y), 2):
			var closest := NavigationServer3D.map_get_closest_point(nav_map, Vector3(ix, def.height(ix, iz) + 0.5, iz))
			if Vector2(closest.x - ix, closest.z - iz).length() > 0.3:
				continue
			walk.append([ix, iz])
			for camp: Vector3 in [def.blue_camp, def.red_camp]:
				var path := NavigationServer3D.map_get_path(nav_map, camp, closest, true)
				if path.size() < 2 or path[path.size() - 1].distance_to(closest) > 1.0:
					islands.append([ix, iz])
					break
	out["walkable"] = walk
	out["islands"] = islands
	# the bots' routes: camp to each flag and flag to flag, as the navmesh gives them
	var routes := []
	var ends := [def.blue_camp, def.red_camp]
	for f in def.flags:
		ends.append(f.position)
	for i in ends.size():
		for j in range(i + 1, ends.size()):
			if i < 2 and j < 2:
				continue
			var path := NavigationServer3D.map_get_path(nav_map, ends[i], ends[j], true)
			routes.append(Array(path).map(func(p: Vector3) -> Array: return [snappedf(p.x, 0.1), snappedf(p.z, 0.1)]))
	out["routes"] = routes
	var path_out: String = args.get("out", "user://probe_%s.json" % def.id)
	var file := FileAccess.open(path_out, FileAccess.WRITE)
	file.store_string(JSON.stringify(out, " "))
	file.close()
	print("PROBE %s: %d footprints (%d buildings), %d walkable cells (%d not reachable), %d blocked spots, flags see: %s -> %s" % [def.id, rects.size(), buildings.size(), walk.size(), islands.size(),
		out["blocked_spots"].size(), str(flags.map(func(f: Dictionary) -> String: return "%s %s %.0f m" % [f["short"], f["sees"], f["sees_m"]])), path_out])
	quit()
