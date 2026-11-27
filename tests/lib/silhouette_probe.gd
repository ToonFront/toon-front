extends RefCounted
# A solid-black silhouette of any set of static meshes, rasterized on the CPU, and the soft IoU of two of them: the
# method of tests/suites/roles.gd (check_silhouettes) for things that are not skinned figures (the rides suite's mule
# carts). Orthographic; each pixel is SS x SS samples, so a pixel's value is its covered share (what 16x supersampling
# draws). Every mesh is measured on its lowest LOD, made the way the glTF importer makes LODs (roles.gd lowest_lod).

const SS: int = 4

var _lod_cache: Dictionary = {}

## The coverage, grid.x * grid.y floats 0..1, row by row from the top, of the meshes under `node` seen from `view_yaw`
## (0 looks at the front, which faces -Z; PI/2 at the side; PI at the back). `centre` (in `node`'s frame) lands on the
## grid's middle column, its height on the grid's bottom row (the ground). Hidden meshes and those that cast no
## shadow are not part of it.
func silhouette(node: Node3D, centre: Vector3, view_yaw: float, grid: Vector2i, px_per_m: float) -> PackedFloat32Array:
	var from_dir := Vector3(0.0, 0.0, -1.0).rotated(Vector3.UP, view_yaw)
	var right := (-from_dir).cross(Vector3.UP).normalized()
	var scale := px_per_m * SS
	var w := grid.x * SS
	var h := grid.y * SS
	var samples := PackedByteArray()
	samples.resize(w * h)
	for mi: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null or not mi.visible or mi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			continue
		var xf := relative(mi, node)
		for s in mi.mesh.get_surface_count():
			var lod := lowest_lod(mi, s)
			var verts: PackedVector3Array = lod[0][Mesh.ARRAY_VERTEX]
			var idx: PackedInt32Array = lod[1]
			var pts := PackedVector2Array()
			pts.resize(verts.size())
			for v in verts.size():
				var d: Vector3 = xf * verts[v] - centre
				pts[v] = Vector2(w * 0.5 + d.dot(right) * scale, h - d.y * scale)
			for t in range(0, idx.size(), 3):
				_fill(samples, w, h, pts[idx[t]], pts[idx[t + 1]], pts[idx[t + 2]])
	var out := PackedFloat32Array()
	out.resize(grid.x * grid.y)
	for py in grid.y:
		for px in grid.x:
			var n := 0
			for sy in SS:
				var row := (py * SS + sy) * w + px * SS
				for sx in SS:
					n += samples[row + sx]
			out[py * grid.x + px] = n / float(SS * SS)
	return out

static func soft_iou(a: PackedFloat32Array, b: PackedFloat32Array) -> float:
	var inter := 0.0
	var union := 0.0
	for i in a.size():
		inter += minf(a[i], b[i])
		union += maxf(a[i], b[i])
	return inter / union if union > 0.0 else 1.0

static func area(a: PackedFloat32Array) -> float:
	var total := 0.0
	for v in a:
		total += v
	return total

## A node's transform in the frame of an ancestor (in the tree or not)
static func relative(node: Node3D, frame: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var n: Node = node
	while n != null and n != frame:
		if n is Node3D:
			xf = (n as Node3D).transform * xf
		n = n.get_parent()
	return xf

# Marks the samples whose centres lie inside the triangle (either winding)
static func _fill(samples: PackedByteArray, w: int, h: int, a: Vector2, b: Vector2, c: Vector2) -> void:
	var lo_x := maxi(0, int(floorf(minf(a.x, minf(b.x, c.x)) - 0.5)))
	var hi_x := mini(w - 1, int(ceilf(maxf(a.x, maxf(b.x, c.x)) - 0.5)))
	var lo_y := maxi(0, int(floorf(minf(a.y, minf(b.y, c.y)) - 0.5)))
	var hi_y := mini(h - 1, int(ceilf(maxf(a.y, maxf(b.y, c.y)) - 0.5)))
	if lo_x > hi_x or lo_y > hi_y:
		return
	var tri_area := (b - a).cross(c - a)
	if absf(tri_area) < 1e-9:
		return
	var sgn := signf(tri_area)
	for sy in range(lo_y, hi_y + 1):
		var p_y := sy + 0.5
		for sx in range(lo_x, hi_x + 1):
			var p := Vector2(sx + 0.5, p_y)
			if (b - a).cross(p - a) * sgn >= 0.0 and (c - b).cross(p - b) * sgn >= 0.0 and (a - c).cross(p - c) * sgn >= 0.0:
				samples[sy * w + sx] = 1

## A surface's lowest LOD as [arrays, indices] (roles.gd lowest_lod: the imported LOD buffers cannot be read back in 4.3)
func lowest_lod(mi: MeshInstance3D, surface: int) -> Array:
	var key := "%d:%d" % [mi.mesh.get_instance_id(), surface]
	if _lod_cache.has(key):
		return _lod_cache[key]
	var arrays := mi.mesh.surface_get_arrays(surface)
	var own: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
	if own.is_empty():
		for i in (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size():
			own.append(i)
	var result := [arrays, own]
	var im := ImporterMesh.new()
	im.add_surface(Mesh.PRIMITIVE_TRIANGLES, arrays)
	im.generate_lods(60.0, 25.0, [])
	var lods := im.get_surface_lod_count(0)
	if lods > 0:
		result = [im.get_surface_arrays(0), im.get_surface_lod_indices(0, lods - 1)]
	_lod_cache[key] = result
	return result
