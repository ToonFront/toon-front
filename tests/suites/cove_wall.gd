extends "res://tests/lib/test_case.gd"
# The Cove's navigation mesh stays inside its walls (lane covewall, 2026-11-26). Wave 2 (feature covemap) gave the
# ground past the keep a north cliff with bays: each bay's foot is a flat rock shelf about 2.5 m up, 3-5 m deep. The
# bake made a navmesh island on each shelf, outside the north wall. Nothing walks there (the seam step cuts it off),
# but every closest-point query near the north wall snapped to it: the cart fuzz started drives there
# (cart_upright_0 and wagon_upright, map 0: "outside the walls" at seq 266 and 290), and the game asks the same
# question (cart_depot, grapnel, bot_back_out, bot_bounds).
# Checks: (1) no nav polygon has a vertex more than 1 m past the north, west or east wall; (2) a grid of closest-point queries
# over the play rectangle, at the fuzz's height (5 m), never lands outside the walls by more than 1 m.
# The south is left as it shipped: the beach slopes under the sea there and was walkable before wave 2.

const MAP := &"cove"
const PAST_M := 1.0 # a vertex this far past a wall counts as outside (the fuzz's margin; the shipped nav reaches a little past)
const SNAP_PAST_M := 1.0 # the fuzz's own margin (cart.gd `_upright`)
const GRID_M := 1.0

func run() -> void:
	timeout_sec = 600.0
	MapRegistry.select(MAP)
	var def := MapRegistry.active()
	await boot(7)
	await frames(2)
	var region: NavigationRegion3D = main_node.get_node("Map/NavigationRegion3D")
	var nav := region.navigation_mesh
	var verts := nav.get_vertices()
	var inner: Array[Vector3i] = []
	for v: Vector3 in verts:
		if absf(v.x) <= def.play_half_x and v.z >= def.play_north and v.z <= def.play_south:
			inner.append(Vector3i(roundi(v.x * 1000.0), roundi(v.y * 1000.0), roundi(v.z * 1000.0)))
	inner.sort()
	print("NAV vertices=%d polygons=%d inner_vertices=%d inner_hash=%d" % [verts.size(), nav.get_polygon_count(), inner.size(), hash(inner)])
	# (1) polygons past the north, west or east wall
	var outside: Array = []
	var south := 0
	var band := 0
	for i in nav.get_polygon_count():
		var poly := nav.get_polygon(i)
		var far := 0.0
		var c := Vector3.ZERO
		for idx in poly:
			var v: Vector3 = verts[idx]
			c += v / poly.size()
			far = maxf(far, maxf(def.play_north - v.z, absf(v.x) - def.play_half_x))
		if far > PAST_M:
			outside.append("poly %d centre (%.1f, %.2f, %.1f) %.2f m past" % [i, c.x, c.y, c.z, far])
		elif far > 0.0:
			band += 1
		elif c.z > def.play_south:
			south += 1
	print("OUTSIDE polygons=%d within_%.0f_m=%d south_polygons=%d first=%s" % [outside.size(), PAST_M, band, south, str(outside.slice(0, 8))])
	metric("nav_polygons_past_north_west_east", outside.size())
	check("the Cove's navmesh has no polygon over %.0f m past the north, west or east wall (%d polygons in all)" % [PAST_M, nav.get_polygon_count()],
		nav.get_polygon_count() > 100 and outside.is_empty(), "%d outside: %s" % [outside.size(), str(outside.slice(0, 4))])
	# (2) closest-point snaps from inside the walls
	var nav_map := region.get_navigation_map()
	var asked := 0
	var bad: Array = []
	var x := -def.play_half_x
	while x <= def.play_half_x:
		var z := def.play_north
		while z <= def.play_south:
			var p := NavigationServer3D.map_get_closest_point(nav_map, Vector3(x, 5.0, z))
			asked += 1
			if absf(p.x) > def.play_half_x + SNAP_PAST_M or p.z < def.play_north - SNAP_PAST_M or p.z > def.play_south + SNAP_PAST_M:
				bad.append("(%.0f, %.0f) -> %s" % [x, z, str(p)])
			z += GRID_M
		x += GRID_M
	print("SNAP asked=%d outside=%d first=%s" % [asked, bad.size(), str(bad.slice(0, 8))])
	metric("snaps_outside", bad.size())
	check("%d closest-point queries over the play rectangle (every %.0f m, 5 m up) all land inside the walls (%.0f m margin)" % [asked, GRID_M, SNAP_PAST_M],
		asked > 10000 and bad.is_empty(), "%d outside: %s" % [bad.size(), str(bad.slice(0, 4))])
	await unboot()
	MapRegistry.reset()
