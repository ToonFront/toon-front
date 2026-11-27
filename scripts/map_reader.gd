class_name MapReader
extends RefCounted
# Where things are on the map in play, read from the scene: the one place the minimap, the district ambience and
# their checks ask. Nothing about a particular map is written here. A map works when it has
#   - its flags as CapturePoint nodes (group "capture_points");
#   - its play area: the walls under a node named "Boundary" (box colliders), else its navigation mesh, else the
#     ground around its flags and camps;
#   - camp markers in groups "base_blue" / "base_red" (optional).

const FALLBACK_PAD_M: float = 25.0

## {extent: Rect2 (world x and z of the play area), flags: Array[CapturePoint] by point_id, bases: {team: Vector3},
##  source: where the extent came from ("boundary", "navmesh" or "flags")}
static func read(any: Node) -> Dictionary:
	var tree := any.get_tree()
	var flags: Array[CapturePoint] = []
	for node in tree.get_nodes_in_group("capture_points"):
		if node is CapturePoint:
			flags.append(node)
	flags.sort_custom(func(a: CapturePoint, b: CapturePoint) -> bool: return a.point_id < b.point_id)
	var bases := {}
	for team: BaseCharacter.Team in [BaseCharacter.Team.BLUE, BaseCharacter.Team.RED]:
		var marker := tree.get_first_node_in_group("base_blue" if team == BaseCharacter.Team.BLUE else "base_red") as Node3D
		if marker:
			bases[team] = marker.global_position
	var source := "boundary"
	var extent := _boundary(tree.root)
	if extent.size == Vector2.ZERO:
		source = "navmesh"
		extent = _navmesh(tree.root)
	if extent.size == Vector2.ZERO:
		source = "flags"
		var spots: Array[Vector2] = []
		for flag in flags:
			spots.append(Vector2(flag.global_position.x, flag.global_position.z))
		for base: Vector3 in bases.values():
			spots.append(Vector2(base.x, base.z))
		if not spots.is_empty():
			extent = Rect2(spots[0], Vector2.ZERO)
			for spot in spots:
				extent = extent.expand(spot)
			extent = extent.grow(FALLBACK_PAD_M)
	return {"extent": extent, "flags": flags, "bases": bases, "source": source}

# The box colliders under every node named "Boundary", as one rectangle on the ground
static func _boundary(root: Node) -> Rect2:
	var box := AABB()
	var first := true
	for wall_set in root.find_children("Boundary", "", true, false):
		for node in wall_set.find_children("*", "CollisionShape3D", true, false):
			var shape_node := node as CollisionShape3D
			var shape := shape_node.shape as BoxShape3D
			if shape == null:
				continue
			var part: AABB = shape_node.global_transform * AABB(-shape.size * 0.5, shape.size)
			box = part if first else box.merge(part)
			first = false
	return Rect2() if first else Rect2(box.position.x, box.position.z, box.size.x, box.size.z)

# The walkable ground the navigation bake found
static func _navmesh(root: Node) -> Rect2:
	for node in root.find_children("*", "NavigationRegion3D", true, false):
		var region := node as NavigationRegion3D
		if region.navigation_mesh == null or region.navigation_mesh.get_vertices().is_empty():
			continue
		var verts := region.navigation_mesh.get_vertices()
		var box := AABB(region.global_transform * verts[0], Vector3.ZERO)
		for v in verts:
			box = box.expand(region.global_transform * v)
		return Rect2(box.position.x, box.position.z, box.size.x, box.size.z)
	return Rect2()
