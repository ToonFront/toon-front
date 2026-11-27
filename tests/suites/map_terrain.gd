extends "res://tests/lib/test_case.gd"
# One map's ground and what stands on it (the active map: tests/run_all.sh --map <id>, default the Cove): the
# terrain's height function (mesh, collider and checks all ask it), the navmesh on it, where spawns, flags and
# bases stand, the routes' slopes, and the small animals. Smuggler's Cove's own shape (the hill, the dunes, the
# old quay, the district buildings, the hero props) is checked when the Cove is the map. Every map's mirror, test
# spots and buildings at the flags: static_lint.

const MapProbe := preload("res://tests/lib/map_probe.gd")
const CORE_HALF := Vector2(60.0, 35.0) # the Cove's old quay: its coordinates are pinned by the other suites

# World rectangle (x0, z0, x1, z1) a body's shapes cover below head height
func ground_rect(body: Node3D) -> Rect2:
	return MapProbe.ground_rect(body)

func run() -> void:
	var def := MapRegistry.active()
	var cove := def.id == &"cove"
	print("MAP ", def.id)
	# ---------- the height function ----------
	var same := true
	var mirrored := 0.0
	for ix in range(def.mesh_min.x, def.mesh_max.x + 1, 3):
		for iz in range(def.mesh_min.y, def.mesh_max.y + 1, 3):
			var h := Terrain.height(ix + 0.37, iz + 0.21)
			same = same and h == Terrain.height(ix + 0.37, iz + 0.21) and h == def.height(ix + 0.37, iz + 0.21)
			mirrored = maxf(mirrored, absf(h - Terrain.height(-(ix + 0.37), iz + 0.21)))
	check("Terrain.height is the map's own function, pure (the same point twice gives the same number) and mirrored west/east", same and mirrored == 0.0, "largest west/east difference %.4f m" % mirrored)
	# past each wall the map is closed to the eye: a cliff (at least 6 m high and too steep to walk) or the sea
	var closed := func(x: float, z: float, inner_x: float, inner_z: float) -> bool:
		return (def.height(x, z) >= 6.0 and def.slope_deg(inner_x, inner_z) > 50.0) or def.height(x, z) < def.sea_level - 0.5
	check("past the walls the map ends in a cliff (6 m, over 50 degrees) or in the sea, north, west and east",
		closed.call(0.0, def.play_north - 4.5, 0.0, def.play_north - 2.5) and closed.call(-def.play_half_x - 4.5, 0.0, -def.play_half_x - 2.5, 0.0) and closed.call(def.play_half_x + 4.5, 10.0, def.play_half_x + 2.5, 0.0),
		"north %.1f m, west %.1f m, east %.1f m (sea %.1f m)" % [def.height(0.0, def.play_north - 4.5), def.height(-def.play_half_x - 4.5, 0.0), def.height(def.play_half_x + 4.5, 10.0), def.sea_level])
	check("the south runs into the sea: at the wall still above it, 5 m past the wall under it", def.height(0.0, def.play_south) > def.sea_level and def.height(0.0, def.play_south + 5.0) < def.sea_level,
		"%.2f m at the wall, %.2f m 5 m out (sea %.2f m)" % [def.height(0.0, def.play_south), def.height(0.0, def.play_south + 5.0), def.sea_level])
	if cove:
		var core_bump := 0.0
		for ix in range(-88, 89, 3):
			for iz in range(-58, 57, 3):
				if absf(ix + 0.37) <= CORE_HALF.x and absf(iz + 0.21) <= CORE_HALF.y and Vector2(ix + 0.37, iz + 0.21 - 6.0).length() > CoveMap.HILL_FOOT_RADIUS:
					core_bump = maxf(core_bump, absf(Terrain.height(ix + 0.37, iz + 0.21)))
		check("cove: the inner 120 x 70 m is level ground at 0, outside the hill: the pinned coordinates of the old quay stand", core_bump == 0.0, "largest height %.3f m" % core_bump)
		near("cove: Lighthouse Hill is 3.8 m at flag B", Terrain.height(0.0, 6.0), 3.8, 0.001, " m")
		between("cove: the hillside is about 25 degrees: a unit runs up it", Terrain.slope_deg(-12.0, 6.0), 20.0, 30.0, " deg")
		check("cove: the south is a beach: level with the lanes at z 41, at the wall still above the sea, under it at z 50", Terrain.height(0.0, 41.0) == 0.0 and Terrain.height(0.0, Terrain.PLAY_SOUTH) > Terrain.SEA_LEVEL
			and Terrain.height(0.0, 50.0) < Terrain.SEA_LEVEL - 0.5 and Terrain.slope_deg(0.0, 46.0) < 20.0,
			"%.2f m at the wall (sea %.2f), %.2f m at z 50, slope %.0f deg" % [Terrain.height(0.0, Terrain.PLAY_SOUTH), Terrain.SEA_LEVEL, Terrain.height(0.0, 50.0), Terrain.slope_deg(0.0, 46.0)])
		var dune := 0.0
		var dune_slope := 0.0
		for ix in range(-78, 79):
			for iz in range(-47, -37):
				dune = maxf(dune, absf(Terrain.height(ix, iz)))
				dune_slope = maxf(dune_slope, Terrain.slope_deg(ix, iz))
		check("cove: the north lane has low dunes (some relief, never over 0.5 m or 15 degrees)", dune > 0.15 and dune < 0.5 and dune_slope < 15.0, "up to %.2f m, %.1f deg" % [dune, dune_slope])

	# ---------- the map built from it ----------
	await boot(21)
	await freeze_ai()
	if CartDepot.of(): # the rides move: this suite checks the map's own geometry (feature cart, M13)
		CartDepot.of().clear()
		await frames(2)
	var map: Node3D = main_node.get_node("Map")
	var region: NavigationRegion3D = map.get_node("NavigationRegion3D")
	var terrain := map.get_node("NavigationRegion3D/Ground") as Terrain
	var space := root.get_world_3d().direct_space_state
	var terrain_mesh := (terrain.get_node("MeshInstance3D") as MeshInstance3D).mesh
	var triangles: int = terrain_mesh.get_faces().size() / 3
	metric("terrain_triangles", triangles)
	check("the terrain is one mesh inside its budget of %d triangles" % def.triangle_budget, terrain_mesh.get_surface_count() == 1 and triangles <= def.triangle_budget and def.triangle_budget <= 45000, "%d triangles" % triangles)
	var collider_off := 0.0
	var cliff_off := 0.0 # on the cliffs (nobody walks there) the 1 m posts cut the curve a little
	var mesh_off := 0.0
	for ix in range(def.mesh_min.x + 2, def.mesh_max.x - 1, 4):
		for iz in range(def.mesh_min.y + 2, def.mesh_max.y - 1, 4):
			var ray := PhysicsRayQueryParameters3D.create(Vector3(ix + 0.5, 40.0, iz + 0.5), Vector3(ix + 0.5, -10.0, iz + 0.5), 1)
			ray.exclude = []
			var hit := space.intersect_ray(ray)
			# other things stand on the ground: take the terrain's own surface
			while not hit.is_empty() and hit["collider"] != terrain:
				ray.exclude = ray.exclude + [(hit["collider"] as CollisionObject3D).get_rid()]
				hit = space.intersect_ray(ray)
			var off: float = absf((hit["position"] as Vector3).y - Terrain.height(ix + 0.5, iz + 0.5)) if not hit.is_empty() else 99.0
			if absf(ix + 0.5) < Terrain.PLAY_HALF_X and iz + 0.5 > Terrain.PLAY_NORTH and iz + 0.5 < Terrain.PLAY_SOUTH:
				collider_off = maxf(collider_off, off)
			else:
				cliff_off = maxf(cliff_off, off)
	for vertex in terrain_mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]:
		mesh_off = maxf(mesh_off, absf(vertex.y - Terrain.height(vertex.x, vertex.z)))
	check("the terrain's collider is the height function (within 6 cm between its 1 m posts where units walk, 25 cm on the cliffs) and its mesh is exactly it at every vertex",
		collider_off <= 0.06 and cliff_off <= 0.25 and mesh_off < 0.0001, "collider off by up to %.3f m where units walk, %.3f m on the cliffs; mesh by %.5f m" % [collider_off, cliff_off, mesh_off])
	check("the ground material is the terrain's, and the map keeps the walls at the terrain's play bounds", (terrain.get_node("MeshInstance3D") as MeshInstance3D).get_active_material(0) is ShaderMaterial
		and absf((map.get_node("Boundary/WallWest") as Node3D).global_position.x + 0.5 + Terrain.PLAY_HALF_X) < 0.01 and absf((map.get_node("Boundary/WallNorth") as Node3D).global_position.z + 0.5 - Terrain.PLAY_NORTH) < 0.01
		and absf((map.get_node("Boundary/WallSouth") as Node3D).global_position.z - 0.5 - Terrain.PLAY_SOUTH) < 0.01)
	var afloat := []
	for node in region.find_children("*", "StaticBody3D", true, false):
		if node is KitPiece and absf((node as Node3D).global_position.y - Terrain.height((node as Node3D).global_position.x, (node as Node3D).global_position.z)) > 0.001:
			afloat.append(str(node.name))
	check("every kit piece on the map stands on the terrain under it", afloat.is_empty(), str(afloat.slice(0, 6)))

	# ---------- the shaders are told, they keep no copies ----------
	var ground := (terrain.get_node("MeshInstance3D") as MeshInstance3D).get_active_material(0) as ShaderMaterial
	var told := true
	for pair: Array in [["flag_a", flag("alpha")], ["flag_b", flag("bravo")], ["flag_c", flag("charlie")], ["base_blue", map.get_node("Bases/BlueBase")], ["base_red", map.get_node("Bases/RedBase")]]:
		if pair[1] == null:
			continue # (an Arena has no conquest flags)
		var at: Vector3 = (pair[1] as Node3D).global_position
		told = told and (ground.get_shader_parameter(pair[0]) as Vector2).is_equal_approx(Vector2(at.x, at.z))
	check("the ground shader's flag and base positions are the map's nodes", told)
	check("the painted ground is on: variation, worn lanes, tufts at the cliff feet, wet sand where the beach meets the sea", float(ground.get_shader_parameter("variation")) > 0.0
		and int(ground.get_shader_parameter("walk_count")) >= 4 and int(ground.get_shader_parameter("tuft_count")) >= 2 and absf(float(ground.get_shader_parameter("wet_level")) - (Terrain.SEA_LEVEL + 0.25)) < 0.01,
		"%d walk segments, %d tuft segments" % [ground.get_shader_parameter("walk_count"), ground.get_shader_parameter("tuft_count")])

	# ---------- the navmesh ----------
	var nav_map := region.get_navigation_map()
	var blue_base: Vector3 = map.get_node("Bases/BlueBase").global_position
	var red_base: Vector3 = map.get_node("Bases/RedBase").global_position
	var cells := 0
	var unreachable := []
	var pockets := []
	var in_hill := []
	for ix in range(ceili(-def.play_half_x) + 1, floori(def.play_half_x), 2):
		for iz in range(ceili(def.play_north) + 1, floori(def.play_south), 2):
			var want := Vector3(ix, Terrain.height(ix, iz) + 0.5, iz)
			var closest := NavigationServer3D.map_get_closest_point(nav_map, want)
			if Vector2(closest.x - ix, closest.z - iz).length() > 0.3:
				continue # no navmesh here: a wall, a building, a cliff
			cells += 1
			var ground_y := Terrain.height(closest.x, closest.z)
			if closest.y < ground_y - 0.3:
				in_hill.append(Vector2i(ix, iz))
				continue
			# what a unit would stand on here: the first surface under the sky
			var top := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(closest.x, 40.0, closest.z), Vector3(closest.x, -5.0, closest.z), 1))
			if not top.is_empty() and (top["position"] as Vector3).y > closest.y + 0.8 and not MapProbe.standing_room(space, Vector3(closest.x, closest.y - 0.5, closest.z)):
				pockets.append("(%d, %d) under %s" % [ix, iz, (top["collider"] as Node).name])
				continue # (a cell under a gate or an arcade, with air to stand in, is a floor: it must be reachable like the rest)
			for base: Vector3 in [blue_base, red_base]:
				var path := NavigationServer3D.map_get_path(nav_map, base, closest, true)
				if path.size() < 2 or path[path.size() - 1].distance_to(closest) > 1.0:
					unreachable.append(Vector2i(ix, iz))
					break
	metric("navmesh_cells_2m", cells)
	metric("navmesh_polygons", region.navigation_mesh.get_polygon_count())
	check("the navmesh covers the whole map (flank lanes and districts too)", cells > def.bounds().get_area() / 4.0 * 0.6, "%d cells of 2 x 2 m" % cells)
	check("the navmesh is 100 % reachable from both bases", unreachable.is_empty(), "%d of %d cells are not: %s" % [unreachable.size(), cells, str(unreachable.slice(0, 6))])
	check("no pocket cells: no navmesh inside a building, a wall or the lighthouse", pockets.is_empty(), "%d: %s" % [pockets.size(), str(pockets.slice(0, 6))])
	check("no navmesh inside the hill", in_hill.is_empty(), "%d cells: %s" % [in_hill.size(), str(in_hill.slice(0, 6))])

	# ---------- where units start and what they fight for ----------
	var spots := {}
	for point: Array in MatchModes.objective_points(def): # the conquest flags, or an Arena's hill spots
		spots[point[0]] = point[1]
	var objectives := spots.keys()
	spots.merge({"blue base": blue_base, "red base": red_base})
	for team: int in [BaseCharacter.Team.BLUE, BaseCharacter.Team.RED]:
		var slots: Array = [GameManager.LEADER_SLOT]
		slots.append_array(GameManager.SQUAD_SLOTS)
		for i in slots.size():
			var slot: Vector2 = slots[i]
			spots["%s spawn %d" % ["blue" if team == BaseCharacter.Team.BLUE else "red", i]] = gm.base_position(team) + Vector3(slot.x * (1.0 if team == BaseCharacter.Team.BLUE else -1.0), 0.0, slot.y)
	var off_ground := []
	var cut_off := []
	for label: String in spots:
		var at: Vector3 = spots[label]
		if absf(at.y - Terrain.height(at.x, at.z)) > 0.0501:
			off_ground.append("%s: y %.2f, ground %.2f" % [label, at.y, Terrain.height(at.x, at.z)])
		for base: Vector3 in [blue_base, red_base]:
			var path := NavigationServer3D.map_get_path(nav_map, base, at, true)
			if path.size() < 2 or Vector2(path[path.size() - 1].x - at.x, path[path.size() - 1].z - at.z).length() > 2.5:
				cut_off.append(label)
				break
	check("every spawn point, flag and base stands on the terrain (within 5 cm of the height function)", off_ground.is_empty() and spots.size() >= 15, "%d spots; off: %s" % [spots.size(), str(off_ground)])
	check("every spawn point, flag and base is reachable from both bases", cut_off.is_empty(), str(cut_off))
	var westmost: float = objectives.map(func(k: String) -> float: return (spots[k] as Vector3).x).min()
	check("the bases stand at the map's ends, mirrored, west and east of every flag", blue_base.x < westmost - (20.0 if def.flags.size() == 3 else 12.0) and is_equal_approx(red_base.x, -blue_base.x) and is_equal_approx(red_base.z, blue_base.z), "blue %s, red %s" % [blue_base, red_base])

	# ---------- the routes between them are walkable ----------
	var steepest := 0.0
	var steepest_at := Vector3.ZERO
	var legs := 0
	var keys := objectives + ["blue base", "red base"]
	for a: String in keys:
		for b: String in keys:
			if a == b:
				continue
			var path := NavigationServer3D.map_get_path(nav_map, spots[a], spots[b], true)
			legs += 1
			for i in range(1, path.size()):
				var steps := maxi(1, ceili(path[i - 1].distance_to(path[i]) / 0.5))
				for k in steps + 1:
					var at: Vector3 = path[i - 1].lerp(path[i], float(k) / steps)
					var slope := Terrain.slope_deg(at.x, at.z)
					if slope > steepest:
						steepest = slope
						steepest_at = at
	metric("route_steepest_deg", steepest)
	check("every route between flags and bases stays under 35 degrees (the character controller and the navmesh both take 45)", legs == 20 and steepest < 35.0,
		"steepest %.1f deg at (%.1f, %.1f) over %d routes" % [steepest, steepest_at.x, steepest_at.z, legs])

	# ---------- the districts' buildings, the hero props, and the slots for what is still being made ----------
	if cove:
		check("cove: no placeholder box is left on the map", get_nodes_in_group("placeholder").is_empty(), "%d" % get_nodes_in_group("placeholder").size())
		var blocks_ok := true
		for block_name: String in ["DistrictHallWest", "DistrictHallEast", "DistrictStoreWest", "DistrictStoreEast"]:
			var block := region.find_child(block_name, true, false) as KitPiece
			var rect := ground_rect(block) if block else Rect2()
			blocks_ok = blocks_ok and block != null and block.obstacle != null and absf(rect.size.x - 10.0) < 0.01 and absf(rect.size.y - 6.0) < 0.01 and not block.find_children("*", "MeshInstance3D", true, false).is_empty()
		check("cove: the four district buildings are real kit buildings on the old 10 x 6 m collision footprint, each with its footprint for the navmesh", blocks_ok)
		var placed := {}
		for node in map.find_children("*", "StaticBody3D", true, false):
			if node is KitPiece and (node as Node).scene_file_path.begins_with("res://scenes/hero_props/"):
				var kind: String = (node as Node).scene_file_path.get_file().get_basename()
				placed[kind] = placed.get(kind, 0) + 1
		var wanted := ["wreck", "statue", "anchor_pile", "fish_cart", "palm_pair", "sloop", "campfire", "cargo_crane", "ammo_store", "well", "sandbags", "ruins", "lobster_traps", "skull_rock", "fountain", "watchtower", "rum_wagon"]
		var absent := wanted.filter(func(k: String) -> bool: return not placed.has(k))
		check("cove: every hero prop that is ready stands on the map", absent.is_empty(), "%d kinds placed; missing: %s" % [placed.size(), str(absent)])
		var slots := map.get_node_or_null("PropSlots")
		var slot_names := ["smuggler_ship", "boulders", "loot_pile", "field_tent", "market_stall", "rock_arch", "driftwood", "bushes"]
		var ship := slots.get_node_or_null("smuggler_ship") as Node3D if slots else null
		check("cove: a named Marker3D slot waits for each prop still being made; the ship's is off the shore with its keel 0.3 m under the water",
			slots != null and slot_names.all(func(n: String) -> bool: return slots.get_node_or_null(n) is Marker3D) and ship != null and absf(ship.global_position.y - (Terrain.SEA_LEVEL - 0.3)) < 0.01
			and ship.global_position.z > Terrain.PLAY_SOUTH + 5.0 and Terrain.height(ship.global_position.x, ship.global_position.z) < Terrain.SEA_LEVEL - 0.5)

	# ---------- the small animals ----------
	var wildlife := map.get_node_or_null("Wildlife") as Wildlife
	var holders := wildlife.find_children("*", "MultiMeshInstance3D", true, false) if wildlife else []
	var in_groups := 0
	for node in ([wildlife] + holders if wildlife else []):
		in_groups += (node as Node).get_groups().size()
	check("the animals: some, at most 30, one MultiMesh a kind, no collider anywhere, in no group", wildlife != null and wildlife.count() >= 15 and wildlife.count() <= Wildlife.BUDGET and Wildlife.BUDGET == 30
		and holders.size() >= 3 and holders.size() <= 6 and wildlife.find_children("*", "CollisionObject3D", true, false).is_empty() and wildlife.find_children("*", "CollisionShape3D", true, false).is_empty() and in_groups == 0,
		"%d animals in %d kinds" % [wildlife.count() if wildlife else 0, holders.size()])
	# a crab runs from a unit that comes within 4 m (it only looks at the units)
	var crabs: Dictionary = (wildlife.get("_kinds") as Dictionary).get(&"crab", {}) if wildlife else {}
	if crabs.is_empty():
		skip("a crab scuttles away from a unit within 4 m", "no crab model is installed")
	else:
		var crab: Dictionary = (crabs["animals"] as Array)[0]
		var crab_at: Vector3 = crab["at"]
		var walker: BaseCharacter = team_units(BaseCharacter.Team.BLUE)[1]
		place(walker, Vector3(crab_at.x + 2.0, Terrain.height(crab_at.x + 2.0, crab_at.z) + 0.05, crab_at.z))
		for i in 60:
			await process_frame
		var fled: Vector3 = crab["at"]
		check("a crab scuttles away from a unit within 4 m, and stays on the beach", Vector2(fled.x - walker.global_position.x, fled.z - walker.global_position.z).length() > 3.0 and fled.z >= wildlife.beach_z.x and absf(fled.y - Terrain.height(fled.x, fled.z)) < 0.01,
			"from 2.0 m to %.1f m in a second" % Vector2(fled.x - walker.global_position.x, fled.z - walker.global_position.z).length())
	await unboot()

	# ---------- a match plays the same with the animals and without ----------
	# (the first match booted in a process differs from the next ones: navigation warm-up, a known issue. So the
	# two that are compared are the second and the third.)
	var runs := {}
	for with_animals: bool in [true, true, false]:
		Wildlife.enabled = with_animals
		await boot(77)
		await replace_player_with_bot()
		await sim_seconds(25.0)
		var snap := [gm.blue_tickets, gm.red_tickets]
		for c in characters():
			snap.append((c as BaseCharacter).global_position.snapped(Vector3.ONE * 0.001))
			snap.append((c as BaseCharacter).health_component.current_hp)
		runs[with_animals] = snap
		var made := main_node.get_node("Map/Wildlife") as Wildlife
		if not with_animals:
			check("with the animals switched off none is made", made.count() == 0 and made.get_child_count() == 0)
		await unboot()
	Wildlife.enabled = true
	check("25 s of a seeded 5 v 5 match is identical with the animals on and off (positions, hp, tickets of all ten units)", runs[true] == runs[false] and (runs[true] as Array).size() == 22)
