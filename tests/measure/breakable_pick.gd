extends "res://tests/lib/test_case.gd"
# Lane breakable, a MEASURE (not a suite): which of the map's cover props stop the bots' shots, and what a navmesh
# re-bake costs. Run: godot --headless --fixed-fps 60 --path . --script tests/measure/breakable_pick.gd -- seed=N
#   One whole 5 v 5 bot match. Every hitscan shot that ends on the world is traced back to the node under
#   Map/NavigationRegion3D/Cover it hit. Prints one PICK line per prop (shots stopped, by which team) and BAKE lines.

var stopped := {} # prop name -> [blue shots, red shots]
var world_shots := 0
var all_shots := 0
var cover: Node = null

func run() -> void:
	timeout_sec = 560.0
	var rng_seed: int = arg("seed", 1)
	var max_minutes: float = arg("max_minutes", 20.0)
	await boot(rng_seed)
	await replace_player_with_bot()
	var map := main_node.get_node("Map") as MapRoot
	cover = map.nav_region.get_node("Cover")
	_bake_cost(map)
	var wired := {}
	var frame := 0
	var max_frames := int(max_minutes * 3600.0)
	while not gm.is_game_over and frame < max_frames:
		if frame % 120 == 0:
			for u: BaseCharacter in characters():
				for w: WeaponBase in u.weapons:
					if not wired.has(w):
						wired[w] = true
						_wire(u, w)
		await physics_frame
		frame += 1
	var names := stopped.keys()
	names.sort_custom(func(a: String, b: String) -> bool: return stopped[a][0] + stopped[a][1] > stopped[b][0] + stopped[b][1])
	for n: String in names:
		var node := cover.get_node(n) as Node3D
		print("PICK seed=%d %s pos=(%.1f,%.1f,%.1f) stopped=%d blue=%d red=%d" % [rng_seed, n, node.global_position.x, node.global_position.y, node.global_position.z, stopped[n][0] + stopped[n][1], stopped[n][0], stopped[n][1]])
	print("PICKSUM seed=%d seconds=%.0f shots=%d world_shots=%d over=%s" % [rng_seed, frame / 60.0, all_shots, world_shots, gm.is_game_over])
	check("the match ran", frame > 600, "%d frames" % frame)

func _wire(u: BaseCharacter, w: WeaponBase) -> void:
	var team: int = u.team
	w.shot_resolved.connect(func(from: Vector3, to: Vector3, _n: Vector3, surface: int, _b: bool) -> void:
		all_shots += 1
		if surface != WeaponBase.Surface.WORLD:
			return
		world_shots += 1
		var dir := (to - from).normalized()
		var hit := u.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(to - dir * 0.3, to + dir * 0.3, 1))
		if hit.is_empty():
			return
		var node := hit.collider as Node
		while node and node.get_parent() != cover:
			node = node.get_parent()
		if node:
			var key := String(node.name)
			if not stopped.has(key):
				stopped[key] = [0, 0]
			stopped[key][team] += 1)

## What one full re-bake of the map's navmesh costs here (parse and bake apart), and the bake alone from a kept parse
func _bake_cost(map: MapRoot) -> void:
	var region := map.nav_region
	var mesh := region.navigation_mesh.duplicate() as NavigationMesh
	for i in 3:
		var source := NavigationMeshSourceGeometryData3D.new()
		var t0 := Time.get_ticks_usec()
		NavigationServer3D.parse_source_geometry_data(mesh, source, region)
		var t1 := Time.get_ticks_usec()
		NavigationServer3D.bake_from_source_geometry_data(mesh, source)
		var t2 := Time.get_ticks_usec()
		print("BAKE run=%d parse_ms=%.1f bake_ms=%.1f polygons=%d" % [i, (t1 - t0) / 1000.0, (t2 - t1) / 1000.0, mesh.get_polygon_count()])
