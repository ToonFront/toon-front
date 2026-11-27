class_name GroundDrape
extends Node3D
## Lays flat dressing on the map's ground (paving, boardwalk, nets): each MeshInstance3D child with a PlaneMesh is
## rebuilt at _ready as a grid of `cell` metres draped on MapDef.height, `lift` above it. Rendering only: no collider,
## no shadow, nothing the sim reads.
## Per child, optional metadata drops cells (centre in the child's local XZ):
##   ring  Vector2(inner, outer): keep only the cells whose centre lies in that annulus round the child's origin
##   lift  metres above the ground in place of `lift` (boardwalk and nets over paving)
##   wear  0..1: the share of cells left out, picked by a hash of the cell's world position with |x|, so the west and
##         east halves of a mirrored map wear alike
##   drift metres: sand drifts over the outer edge; a cell that far or nearer the edge is left out the more often the
##         nearer it is (a ragged edge in place of a straight one)
##   edge  metres: a frame of edge planks (or a kerb) that wide round the patch, in metadata edge_material, a few mm up
##   kind  "road" for a road or path (cove_frames: other dressing may lean on it)
## A MultiMeshInstance3D child (notices) has each instance set on the ground, `lift` (or its own metadata lift) above it.

@export var def: MapDef
@export var lift: float = 0.03
@export var cell: float = 1.0
## Sand is left bare this far either side of each capture ring (MapDef.flags radius), so the ring and its state colour
## read over paving: a grey neutral ring is lost on cobbles (step 4 close-up, flag C)
@export var ring_clear: float = 0.7

func _ready() -> void:
	if def == null:
		return
	for child in get_children():
		var mi := child as MeshInstance3D
		if mi != null and mi.mesh is PlaneMesh:
			_drape(mi)

func _drape(mi: MeshInstance3D) -> void:
	var plane := mi.mesh as PlaneMesh
	var size := plane.size
	var ring: Vector2 = mi.get_meta(&"ring", Vector2(-1.0, INF))
	var wear: float = mi.get_meta(&"wear", 0.0)
	var up: float = mi.get_meta(&"lift", lift)
	var drift: float = mi.get_meta(&"drift", 0.0)
	var to_local := mi.global_transform.affine_inverse()
	var nx := maxi(1, roundi(size.x / cell))
	var nz := maxi(1, roundi(size.y / cell))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var quads := 0
	for j in nz:
		var z0 := -size.y * 0.5 + size.y * j / nz
		var z1 := -size.y * 0.5 + size.y * (j + 1) / nz
		# the kept cells of the row, then each run of them as one quad where the ground under it is level (the stripes
		# are world space, so a run looks the same as its cells), cell by cell where it is not
		var kept: Array[bool] = []
		for i in nx:
			var cx := -size.x * 0.5 + size.x * (i + 0.5) / nx
			var r := Vector2(cx, (z0 + z1) * 0.5).length()
			var keep := r >= ring.x and r <= ring.y
			if keep and wear > 0.0:
				keep = _hash(mi.global_transform * Vector3(cx, 0.0, (z0 + z1) * 0.5)) >= wear
			if keep and ring_clear > 0.0:
				var w := mi.global_transform * Vector3(cx, 0.0, (z0 + z1) * 0.5)
				for f: MapFlag in def.flags:
					if absf(Vector2(w.x - f.position.x, w.z - f.position.z).length() - f.radius) <= ring_clear:
						keep = false
			if keep and drift > 0.0:
				var to_edge := ring.y - r if ring.y < INF else minf(size.x * 0.5 - absf(cx), size.y * 0.5 - absf((z0 + z1) * 0.5))
				if to_edge < drift:
					keep = _hash(mi.global_transform * Vector3(cx, 0.0, (z0 + z1) * 0.5) + Vector3(0.37, 0.0, 0.61)) >= 0.85 * (1.0 - to_edge / drift)
			kept.append(keep)
		var i := 0
		while i < nx:
			if not kept[i]:
				i += 1
				continue
			var e := i
			while e + 1 < nx and kept[e + 1]:
				e += 1
			var xs: Array[float] = []
			for k in range(i, e + 2):
				xs.append(-size.x * 0.5 + size.x * k / nx)
			if _level(mi, xs, z0, z1):
				quads += _quad(st, mi, to_local, up, xs[0], xs[-1], z0, z1)
			else:
				for k in range(e - i + 1):
					quads += _quad(st, mi, to_local, up, xs[k], xs[k + 1], z0, z1)
			i = e + 1
	if quads == 0:
		mi.mesh = null
		return
	st.set_material(mi.material_override if mi.material_override != null else plane.material)
	var mesh := st.commit()
	var edge: float = mi.get_meta(&"edge", 0.0)
	if edge > 0.0:
		# the frame: four strips, each cut at the cells so it follows the ground
		var fr := SurfaceTool.new()
		fr.begin(Mesh.PRIMITIVE_TRIANGLES)
		var hx := size.x * 0.5
		var hz := size.y * 0.5
		for k in nx:
			var a := -hx + size.x * k / nx
			var b := -hx + size.x * (k + 1) / nx
			_quad(fr, mi, to_local, up + 0.005, a, b, -hz, -hz + edge)
			_quad(fr, mi, to_local, up + 0.005, a, b, hz - edge, hz)
		for k in nz:
			var a := maxf(-hz + edge, -hz + size.y * k / nz)
			var b := minf(hz - edge, -hz + size.y * (k + 1) / nz)
			if b > a:
				_quad(fr, mi, to_local, up + 0.005, -hx, -hx + edge, a, b)
				_quad(fr, mi, to_local, up + 0.005, hx - edge, hx, a, b)
		fr.set_material(mi.get_meta(&"edge_material") as Material)
		mesh = fr.commit(mesh)
		mi.material_override = null
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _quad(st: SurfaceTool, mi: MeshInstance3D, to_local: Transform3D, up: float, x0: float, x1: float, z0: float, z1: float) -> int:
	var corners: Array[Vector3] = []
	for c: Vector2 in [Vector2(x0, z0), Vector2(x1, z0), Vector2(x1, z1), Vector2(x0, z1)]:
		var w := mi.global_transform * Vector3(c.x, 0.0, c.y)
		w.y = def.height(w.x, w.z) + up
		corners.append(w)
	for k: int in [0, 1, 2, 0, 2, 3]:
		var w := corners[k]
		st.set_normal(to_local.basis * _normal(w.x, w.z))
		st.set_uv(Vector2(w.x, w.z))
		st.add_vertex(to_local * w)
	return 1

## Whether the ground under the strip of cells is level: every corner within 5 mm of the first
func _level(mi: MeshInstance3D, xs: Array[float], z0: float, z1: float) -> bool:
	var first := NAN
	for x in xs:
		for z in [z0, z1]:
			var w := mi.global_transform * Vector3(x, 0.0, z)
			var h := def.height(w.x, w.z)
			if is_nan(first):
				first = h
			elif absf(h - first) > 0.005:
				return false
	return true

func _normal(x: float, z: float) -> Vector3:
	var e := 0.5
	var dx := def.height(x + e, z) - def.height(x - e, z)
	var dz := def.height(x, z + e) - def.height(x, z - e)
	return Vector3(-dx, 2.0 * e, -dz).normalized()

static func _hash(p: Vector3) -> float:
	var h := hash(Vector2i(floori(absf(p.x) * 4.0), floori(p.z * 4.0)))
	return float(h % 10007) / 10007.0
