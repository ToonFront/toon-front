extends "res://tests/lib/test_case.gd"
# Lane coverline, step B (main's ruling C-2): the shot skins must not move the navmesh. Each map is loaded three times in
# one process and its baked navmesh hashed (vertices and polygons):
#   old    ShotSkin off: the one-layer world of the base
#   new    ShotSkin on: the bake reads the walk layer only
#   plant  ShotSkin on, but the bake reads every layer (the skins too): the fault the walk-layer mask prevents, so the
#          check is shown able to fail
# Bar: new == old on every map (diff 0).
#   godot --headless --fixed-fps 60 --path . --script tests/measure/nav_diff.gd [-- maps=cove]

func run() -> void:
	timeout_sec = 600.0
	var wanted := str(arg("maps", ""))
	var same := 0
	var maps := 0
	var planted_moved := 0
	for id: StringName in MapRegistry.all_ids():
		if wanted != "" and not (String(id) in wanted.split(",")):
			continue
		maps += 1
		var def := MapRegistry.get_def(id)
		var old := await _bake(def, false, false)
		var new := await _bake(def, true, false)
		var plant := await _bake(def, true, true)
		print("NAV %s: old %s (%d v, %d p) | new %s (%d v, %d p) | plant %s (%d v, %d p)" % [id, old.hash, old.v, old.p, new.hash, new.v, new.p, plant.hash, plant.v, plant.p])
		same += int(old.hash == new.hash)
		planted_moved += int(plant.hash != old.hash)
		check("navmesh unchanged by the shot skins, %s" % id, old.hash == new.hash, "old %s, new %s (%d/%d vertices, %d/%d polygons)" % [old.hash, new.hash, old.v, new.v, old.p, new.p])
	MapRegistry.reset()
	ShotSkin.enabled = true
	print("PLANT the skins in the bake moved the navmesh on %d of %d maps" % [planted_moved, maps])
	metric("nav_maps_same", same)
	metric("nav_maps_planted_moved", planted_moved)

func _bake(def: MapDef, skin: bool, plant: bool) -> Dictionary:
	ShotSkin.enabled = skin
	var map := (load(def.scene) as PackedScene).instantiate() as Node3D
	var region := map.get_node("NavigationRegion3D") as NavigationRegion3D
	if plant:
		map.ready.connect(func() -> void: region.navigation_mesh.geometry_collision_mask = 0xFFFFFFFF; region.bake_navigation_mesh(false), CONNECT_ONE_SHOT)
	root.add_child(map)
	await physics_frame
	await physics_frame
	var mesh := region.navigation_mesh
	var bytes := var_to_bytes(mesh.get_vertices())
	var polygons := 0
	for i in mesh.get_polygon_count():
		bytes.append_array(var_to_bytes(mesh.get_polygon(i)))
		polygons += 1
	var out := {"hash": bytes.hex_encode().md5_text().substr(0, 10), "v": mesh.get_vertices().size(), "p": polygons}
	mesh.geometry_collision_mask = 0xFFFFFFFF
	map.free()
	await physics_frame
	return out
