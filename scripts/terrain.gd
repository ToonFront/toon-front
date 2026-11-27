class_name Terrain
extends StaticBody3D
# The ground of the active map: one mesh and one height-map collider, both built at load from ONE pure function,
# the map's MapDef.height(x, z) (Terrain.height(x, z) asks the active map). Tests, the map script (it stands
# pieces on the ground) and this builder all ask that function, so the look, the collision and the checks cannot
# drift apart. The shape of each map is in its data: scripts/map_def.gd, scripts/maps/<id>_map.gd.

# The active map's bounds (MapDef). Upper case because they were constants before maps came from data.
## Where units can go: the boundary walls stand here (metres from the middle: west/east, north, south)
static var PLAY_HALF_X: float:
	get:
		return MapRegistry.active().play_half_x
static var PLAY_NORTH: float:
	get:
		return MapRegistry.active().play_north
static var PLAY_SOUTH: float:
	get:
		return MapRegistry.active().play_south
static var SEA_LEVEL: float:
	get:
		return MapRegistry.active().sea_level
## The mesh and the collider cover this much (one vertex a metre)
static var MIN_X: int:
	get:
		return MapRegistry.active().mesh_min.x
static var MAX_X: int:
	get:
		return MapRegistry.active().mesh_max.x
static var MIN_Z: int:
	get:
		return MapRegistry.active().mesh_min.y
static var MAX_Z: int:
	get:
		return MapRegistry.active().mesh_max.y
## The most triangles the terrain mesh may have
static var TRIANGLE_BUDGET: int:
	get:
		return MapRegistry.active().triangle_budget

## The ground material (ground.gdshader)
@export var material: Material = null

## Height of the active map's ground at a point, in metres. Pure: the same numbers in, the same number out.
static func height(x: float, z: float) -> float:
	return MapRegistry.active().height(x, z)

## The steepest slope of the ground at a point, in degrees (from the height function, 0.25 m apart)
static func slope_deg(x: float, z: float) -> float:
	return MapRegistry.active().slope_deg(x, z)

func _ready() -> void:
	var def := MapRegistry.active()
	var min_x := def.mesh_min.x
	var max_x := def.mesh_max.x
	var min_z := def.mesh_min.y
	var max_z := def.mesh_max.y
	var wide := max_x - min_x + 1
	var deep := max_z - min_z + 1
	var heights := PackedFloat32Array()
	heights.resize(wide * deep)
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	vertices.resize(wide * deep)
	normals.resize(wide * deep)
	for iz in deep:
		for ix in wide:
			var x := float(min_x + ix)
			var z := float(min_z + iz)
			var h := def.height(x, z)
			heights[iz * wide + ix] = h
			vertices[iz * wide + ix] = Vector3(x, h, z)
			normals[iz * wide + ix] = Vector3(def.height(x - 0.5, z) - def.height(x + 0.5, z), 1.0, def.height(x, z - 0.5) - def.height(x, z + 0.5)).normalized()
	# A map may keep its height-map collider to an inner rectangle of posts (MapDef.collider_keep(), feature covemap: the
	# Cove) and take the ground past it from the mesh's own faces. A height map cuts every cell from (x + 1, z) to
	# (x, z + 1); such a map's height() mirrors |x| past the keep, so its mesh cuts the west cells there the other way
	# round, and the faces follow. Every other map: one height map over the whole mesh, as it always was.
	var keep: Rect2i = def.call(&"collider_keep") if def.has_method(&"collider_keep") else Rect2i()
	var indices := PackedInt32Array()
	indices.resize((wide - 1) * (deep - 1) * 6)
	var outer := PackedVector3Array()
	var at := 0
	for iz in deep - 1:
		for ix in wide - 1:
			var corner := iz * wide + ix
			var x0 := min_x + ix
			var z0 := min_z + iz
			var inside := not keep.has_area() or (x0 >= keep.position.x and x0 + 1 <= keep.end.x and z0 >= keep.position.y and z0 + 1 <= keep.end.y)
			var cut: Array = [0, 1, wide, 1, wide + 1, wide] if inside or x0 + 1 > 0 else [0, 1, wide + 1, 0, wide + 1, wide]
			for offset: int in cut:
				indices[at] = corner + offset
				at += 1
				if not inside:
					outer.append(vertices[corner + offset])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = "MeshInstance3D"
	mesh_instance.mesh = mesh
	add_child(mesh_instance)
	var shape := HeightMapShape3D.new()
	var collider := CollisionShape3D.new()
	collider.name = "CollisionShape3D"
	collider.shape = shape
	if not keep.has_area():
		shape.map_width = wide
		shape.map_depth = deep
		shape.map_data = heights
		collider.position = Vector3((min_x + max_x) * 0.5, 0.0, (min_z + max_z) * 0.5) # a height map is centred on its node
		add_child(collider)
		return
	var inner := PackedFloat32Array()
	for z in range(keep.position.y, keep.end.y + 1):
		for x in range(keep.position.x, keep.end.x + 1):
			inner.append(heights[(z - min_z) * wide + x - min_x])
	shape.map_width = keep.size.x + 1
	shape.map_depth = keep.size.y + 1
	shape.map_data = inner
	collider.position = Vector3(keep.position.x + keep.size.x * 0.5, 0.0, keep.position.y + keep.size.y * 0.5)
	add_child(collider)
	var faces := ConcavePolygonShape3D.new()
	faces.set_faces(outer)
	var past := CollisionShape3D.new()
	past.name = "CollisionPast"
	past.shape = faces
	add_child(past)
