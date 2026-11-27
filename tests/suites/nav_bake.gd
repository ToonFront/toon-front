extends "res://tests/lib/test_case.gd"
# The navmesh bake sees every static collider a bot can walk into (feature siege; design note 2026-11-23 20:45).
# MapRoot bakes from the colliders under NavigationRegion3D. A static collider outside the region is not cut out:
# the navmesh runs beside it or under it, and a bot that the navmesh routes there walks into it and stands. The case
# that found it: Lighthouse Point's Boundary walls (not under the region) left a 1.2 m slot of navmesh between the fish
# cart BastionCannonSeaBEast and WallSouth; a Bosun enemy stood there 8 s in trial K (the sims' stuck metric).
#
# Per map (MapRegistry.all_ids(), and Harbour Siege's map with the siege kit placed): sample every navmesh polygon on
# a SAMPLE_M grid; no sample has a static collider the bake did not parse within REACH (a cylinder from LIFT above the
# navmesh, HEIGHT tall). REACH is the bake's agent radius (0.75) less one cell (0.25) of rounding: the bake keeps a
# parsed collider 0.75 m off, so a collider it saw is never inside 0.5 m. Only samples inside the play area (MapDef's
# rectangle, the walls' inner faces) count: no body passes the walls, so the shore past them (its rocks, boats and the
# bedrock slab) is never walked once the walls cut the navmesh; a path routed through an unbaked wall still has its
# samples inside the rectangle within REACH of the wall, so the check sees that fault.
#
# Harbour Siege only (design note 2026-11-24 10:26): the walls' bake moved Conquest's numbers (static_lint's mirror,
# sim_match's length), so MapRoot bakes the Boundary and the Dressing only when the mode is Harbour Siege. The siege
# map with its kit gets the check above. Every map in its default mode (Conquest on Lighthouse Point, team deathmatch
# on the Arena) keeps the base bake: its navmesh equals a fresh bake of the region's own colliders (a check), and its unbaked
# colliders print as an INFO line only (a known spot, not a bar). The siege map also shows its bake differs from the
# region-only one: the proof that the walls' bake ran.

const REACH := 0.5
const LIFT := 0.6 # above agent_max_climb (0.5): the ground and a step are no hits
const HEIGHT := 1.2 # LIFT to 1.8 m: a toon's body
const SAMPLE_M := 0.5

func run() -> void:
	for id in MapRegistry.all_ids():
		MapRegistry.select(id)
		await boot(5)
		await freeze_ai()
		var label := "%s (%s)" % [String(id), MatchModes.active_id()]
		_base_bake(label, false)
		_check_map(label, false)
		await unboot()
	MapRegistry.reset()
	# Harbour Siege: its kit (the boat and the shop board) enters the tree after the bake
	MatchModes.reset()
	NetBoot.options["mode"] = "siege"
	await boot(5)
	await freeze_ai()
	NetBoot.options.erase("mode")
	var siege := "%s (%s)" % [MapRegistry.active().id, MatchModes.active_id()]
	_check_map(siege, true)
	_base_bake(siege, true)
	await unboot()
	MatchModes.reset()
	MapRegistry.reset()

## The navmesh against a fresh bake of the region's own colliders (the base bake). `walls`: Harbour Siege, whose bake
## also parses the Boundary and the Dressing, so the two differ; every other mode keeps the base bake, so they match.
func _base_bake(label: String, walls: bool) -> void:
	var region := (main_node.get_node_or_null("Map") as MapRoot).nav_region
	var live := region.navigation_mesh
	var base := live.duplicate() as NavigationMesh
	base.geometry_source_geometry_mode = NavigationMesh.SOURCE_GEOMETRY_ROOT_NODE_CHILDREN
	var source := NavigationMeshSourceGeometryData3D.new()
	NavigationServer3D.parse_source_geometry_data(base, source, region)
	NavigationServer3D.bake_from_source_geometry_data(base, source)
	var same := live.get_polygon_count() == base.get_polygon_count() and live.get_vertices() == base.get_vertices()
	var counts := "live %d polygons / %d vertices, region-only %d / %d" % [live.get_polygon_count(), live.get_vertices().size(), base.get_polygon_count(), base.get_vertices().size()]
	if walls:
		check("%s: Harbour Siege bakes the walls and the dressing too (its navmesh differs from the region-only bake)" % label, not same, counts)
	else:
		check("%s: outside Harbour Siege the navmesh is the base bake, the region's own colliders only" % label, same, counts)

func _check_map(label: String, strict: bool) -> void:
	var map := main_node.get_node_or_null("Map") as MapRoot
	var region: NavigationRegion3D = map.nav_region if map else null
	var mesh: NavigationMesh = region.navigation_mesh if region else null
	if mesh == null or mesh.get_polygon_count() == 0:
		check("%s: the map has a baked navmesh" % label, false, "no NavigationRegion3D or no polygons")
		return
	var shape := CylinderShape3D.new()
	shape.radius = REACH
	shape.height = HEIGHT
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.collision_mask = mesh.geometry_collision_mask
	q.collide_with_areas = false
	var space := region.get_world_3d().direct_space_state
	var bad := {} # collider path -> [samples, first sample]
	var samples := 0
	var def := MapRegistry.active()
	for p: Vector3 in _samples(mesh, region.global_transform):
		if absf(p.x) > def.play_half_x or p.z < def.play_north or p.z > def.play_south:
			continue
		samples += 1
		q.transform = Transform3D(Basis(), p + Vector3(0.0, LIFT + HEIGHT * 0.5, 0.0))
		for hit: Dictionary in space.intersect_shape(q, 8):
			var body := hit.collider as StaticBody3D
			if body == null or region.is_ancestor_of(body):
				continue
			var key := str(map.get_path_to(body)) if map.is_ancestor_of(body) else str(body.get_path())
			if not bad.has(key):
				bad[key] = [0, p.snapped(Vector3.ONE * 0.1)]
			bad[key][0] += 1
	var lines: Array = []
	for key: String in bad:
		lines.append("%s: %d samples, first at %s" % [key, bad[key][0], str(bad[key][1])])
	var what := "%s: no navmesh point in the play area within %.1f m of a static collider the bake did not see (%d samples)" % [label, REACH, samples]
	var detail := "%d colliders: %s" % [lines.size(), "; ".join(lines.slice(0, 8))]
	if strict:
		check(what, samples > 0 and bad.is_empty(), detail)
	else:
		print("INFO nav_bake %s, a known spot outside Harbour Siege (no bar): %s" % [what, detail])
	_list_parked(label, region)

## INFO only, no check (design note 23:02): vehicle bodies parked at boot (a moving body that is not a character, e.g.
## the Arena's CartDepot/MuleCartRed) and how far each stands from the navmesh. A cart moves, so it is never baked in
## as a wall; whether a parked cart wedges bots is feature intfix4's koth replay to decide.
func _list_parked(label: String, region: NavigationRegion3D) -> void:
	var nav := region.get_world_3d().navigation_map
	var out: Array = []
	for body: Node in main_node.find_children("*", "PhysicsBody3D", true, false):
		if body is StaticBody3D or body.is_in_group("characters"):
			continue
		var p: Vector3 = (body as Node3D).global_position
		var c := NavigationServer3D.map_get_closest_point(nav, p)
		out.append("%s at %s, nearest navmesh %.2f m (flat)" % [main_node.get_path_to(body), str(p.snapped(Vector3.ONE * 0.1)), Vector2(c.x - p.x, c.z - p.z).length()])
	print("INFO nav_bake %s: %d parked bodies%s" % [label, out.size(), (": " + "; ".join(out)) if out else ""])

## Points on every navmesh polygon (a triangle fan), about SAMPLE_M apart, in world space
func _samples(mesh: NavigationMesh, xf: Transform3D) -> Array[Vector3]:
	var verts := mesh.get_vertices()
	var out: Array[Vector3] = []
	for i in mesh.get_polygon_count():
		var poly := mesh.get_polygon(i)
		for t in range(1, poly.size() - 1):
			var a := xf * verts[poly[0]]
			var b := xf * verts[poly[t]]
			var c := xf * verts[poly[t + 1]]
			var n := maxi(1, ceili(maxf(a.distance_to(b), maxf(b.distance_to(c), c.distance_to(a))) / SAMPLE_M))
			for u in n + 1:
				for v in n + 1 - u:
					out.append(a + (b - a) * (float(u) / n) + (c - a) * (float(v) / n))
	return out
