extends "res://tests/lib/test_case.gd"
# Lane coverline, step A: how much AIR does each world piece's collider block?
#
# A round stops on a piece's collider (ShotLine ray 2, ENV_MASK); the player sees its drawn mesh. Where the collider is
# bigger than the mesh, a clear line of sight eats the round ("I hit only the cover"). This tool measures that per piece.
#
#   for every static body on the shot layer of every map that has a drawn mesh:
#     a grid of horizontal rays (8 headings, every STEP m sideways and in height) right through its bounds,
#     each ray cast twice: against the piece's own collider, and against a trimesh of its drawn mesh
#       air   = the collider stops the ray, the mesh does not          (a round dies in thin air)
#       leak  = the mesh stops the ray, the collider does not          (a round passes through what looks solid)
#       early = both stop it; metres the collider stops it before the mesh (the mean and the worst)
#   air % = air / rays the collider stops.  "band" = rays 0.4 to 2.0 m above the ground under the piece: where rounds fly.
#
# Pieces are measured where they stand in the map (the map's own scale, Given Box and ground), once per
# (scene, collider mode, box, scale). Worst first.
#   godot --headless --path . --script tests/measure/collider_air.gd [-- maps=cove,arena only=fountain bar=5 step=0.1]
# A FAIL line per piece over the bar (band air %), so the run fails while any piece blocks air.

const PIECE_BIT: int = 1 << 28 # the piece under measure sits alone on this layer
const MESH_BIT: int = 1 << 29 # the trimesh copy of its drawn mesh
const HEADINGS: int = 8
const BAND_LO: float = 0.4
const BAND_HI: float = 2.0
const MODES: Array[String] = ["scene", "box", "HULL", "given"]

var step_m := 0.1
var rows: Array = []
var seen := {}

func run() -> void:
	timeout_sec = 1500.0
	step_m = float(arg("step", 0.1))
	var bar := float(arg("bar", 5.0))
	var only := str(arg("only", ""))
	var wanted := str(arg("maps", ""))
	for id: StringName in MapRegistry.all_ids():
		if wanted != "" and not (String(id) in wanted.split(",")):
			continue
		var def := MapRegistry.get_def(id)
		var map := (load(def.scene) as PackedScene).instantiate() as Node3D
		root.add_child(map)
		await physics_frame
		await physics_frame
		var bodies := 0
		for node in map.find_children("*", "StaticBody3D", true, false):
			var body := node as StaticBody3D
			if body.collision_layer & ShotLine.ENV_MASK == 0:
				continue
			var owner_body := body.get_parent() as StaticBody3D if body.is_in_group(ShotSkin.GROUP) else body # a shot skin answers for its piece
			var meshes := _meshes_of(owner_body)
			if meshes.is_empty() or _is_ground(body):
				continue
			var key := _key(owner_body)
			if only != "" and not (only in key):
				continue
			bodies += 1
			if seen.has(key):
				var row: Dictionary = seen[key]
				row.where[id] = int(row.where.get(id, 0)) + 1
				continue
			var measured := await _measure(body, meshes, def.height(body.global_position.x, body.global_position.z))
			measured.key = key
			measured.where = {id: 1}
			measured.first = "%s:%s" % [id, map.get_path_to(body)]
			seen[key] = measured
			rows.append(measured)
		print("MAP %s: %d bodies with a drawn mesh on the shot layer, %d kinds so far" % [id, bodies, rows.size()])
		map.free()
		await physics_frame
	MapRegistry.reset()
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.band_air > b.band_air if a.band_air != b.band_air else a.air > b.air)
	print("TABLE piece | collider | shapes | size m | where | rays stopped (band) | AIR % band | air % all | leak % band | early m mean/worst")
	var over := 0
	for row: Dictionary in rows:
		var where := ""
		for id: StringName in row.where:
			where += "%s x%d " % [id, row.where[id]]
		print("ROW %s | %s | %s | %.1fx%.1fx%.1f | %s| %d (%d) | %.1f | %.1f | %.1f | %.2f/%.2f" % [row.key, row.mode, row.shapes, row.size.x, row.size.y, row.size.z, where, row.stopped, row.band_stopped, row.band_air, row.air, row.band_leak, row.early_mean, row.early_worst])
		if row.band_air > bar:
			over += 1
			check("air that blocks, %s" % row.key, false, "%.1f %% of the %d band rays its collider stops pass its drawn mesh (bar %.0f %%); first at %s" % [row.band_air, row.band_stopped, bar, row.first])
	check("no piece blocks air", over == 0, "%d of %d kinds over %.0f %% (band air)" % [over, rows.size(), bar])
	metric("collider_air_kinds", rows.size())
	metric("collider_air_over_bar", over)

# The drawn meshes of a body: its own descendants, or the mesh it hangs under
func _meshes_of(body: StaticBody3D) -> Array:
	var out: Array = []
	for node in body.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		if mesh_instance.mesh != null and mesh_instance.is_visible_in_tree():
			out.append(mesh_instance)
	if out.is_empty() and body.get_parent() is MeshInstance3D and (body.get_parent() as MeshInstance3D).mesh != null:
		out.append(body.get_parent())
	return out

func _is_ground(body: StaticBody3D) -> bool:
	for node in body.find_children("*", "CollisionShape3D", true, false):
		if (node as CollisionShape3D).shape is HeightMapShape3D:
			return true
	return false

func _key(body: StaticBody3D) -> String:
	var name := body.scene_file_path.get_file().get_basename()
	if name == "":
		name = "(inline) " + String(body.name)
	var scale := body.global_transform.basis.get_scale()
	var mode := ""
	if body is KitPiece:
		var piece := body as KitPiece
		mode = MODES[piece.collider_from]
		if piece.collider_from == KitPiece.ColliderFrom.GIVEN_BOX:
			mode += " %.1fx%.1fx%.1f" % [piece.given_box.x, piece.given_box.y, piece.given_box.z]
	if not scale.is_equal_approx(Vector3.ONE):
		mode += " scale %.2f,%.2f,%.2f" % [scale.x, scale.y, scale.z]
	return name + ("" if mode == "" else " [" + mode + "]")

func _measure(body: StaticBody3D, meshes: Array, foot: float) -> Dictionary:
	var ghost := StaticBody3D.new()
	ghost.collision_layer = MESH_BIT
	ghost.collision_mask = 0
	root.add_child(ghost)
	var bounds := AABB()
	var first := true
	for mesh_instance: MeshInstance3D in meshes:
		var copy := CollisionShape3D.new()
		var trimesh := mesh_instance.mesh.create_trimesh_shape()
		trimesh.backface_collision = true
		copy.shape = trimesh
		ghost.add_child(copy)
		copy.global_transform = mesh_instance.global_transform
		var part: AABB = mesh_instance.global_transform * mesh_instance.get_aabb()
		bounds = part if first else bounds.merge(part)
		first = false
	var kinds := {}
	for node in body.find_children("*", "CollisionShape3D", true, false):
		var shape_node := node as CollisionShape3D
		if shape_node.shape == null or shape_node.disabled:
			continue
		var kind := shape_node.shape.get_class().trim_suffix("Shape3D").trim_suffix("Polygon")
		kinds[kind] = int(kinds.get(kind, 0)) + 1
		bounds = bounds.merge(shape_node.global_transform * shape_node.shape.get_debug_mesh().get_aabb())
	var was_layer := body.collision_layer
	body.collision_layer = PIECE_BIT
	await physics_frame
	await physics_frame
	var space := body.get_world_3d().direct_space_state
	var step := maxf(step_m, bounds.get_longest_axis_size() / 160.0)
	var n := {"stopped": 0, "air": 0, "mesh": 0, "leak": 0, "band_stopped": 0, "band_air": 0, "band_mesh": 0, "band_leak": 0, "both": 0}
	var early_sum := 0.0
	var early_worst := 0.0
	for heading in HEADINGS:
		var angle := PI * heading / HEADINGS
		var along := Vector3(cos(angle), 0.0, sin(angle))
		var side := Vector3(-sin(angle), 0.0, cos(angle))
		var lo_side := INF
		var hi_side := -INF
		var lo_along := INF
		var hi_along := -INF
		for corner in 8:
			var point := bounds.get_endpoint(corner)
			lo_side = minf(lo_side, point.dot(side))
			hi_side = maxf(hi_side, point.dot(side))
			lo_along = minf(lo_along, point.dot(along))
			hi_along = maxf(hi_along, point.dot(along))
		var y := bounds.position.y + step * 0.5
		while y < bounds.end.y:
			var in_band := y - foot >= BAND_LO and y - foot <= BAND_HI
			var u := lo_side + step * 0.5
			while u < hi_side:
				var from := along * (lo_along - 0.5) + side * u + Vector3.UP * y
				var to := along * (hi_along + 0.5) + side * u + Vector3.UP * y
				var on_piece := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, PIECE_BIT))
				var on_mesh := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, MESH_BIT))
				var hit_piece: bool = not on_piece.is_empty() and on_piece.collider == body
				var hit_mesh: bool = not on_mesh.is_empty()
				if hit_piece:
					n.stopped += 1
					n.band_stopped += int(in_band)
					if not hit_mesh:
						n.air += 1
						n.band_air += int(in_band)
				if hit_mesh:
					n.mesh += 1
					n.band_mesh += int(in_band)
					if not hit_piece:
						n.leak += 1
						n.band_leak += int(in_band)
				if hit_piece and hit_mesh:
					var early: float = from.distance_to(on_mesh.position) - from.distance_to(on_piece.position)
					n.both += 1
					early_sum += maxf(early, 0.0)
					early_worst = maxf(early_worst, early)
				u += step
			y += step
	body.collision_layer = was_layer
	ghost.free()
	var shapes := ""
	for kind: String in kinds:
		shapes += "%d %s " % [kinds[kind], kind.to_lower()]
	return {
		"mode": MODES[(body as KitPiece).collider_from] if body is KitPiece else body.get_class(),
		"shapes": shapes.strip_edges() if shapes != "" else "none",
		"size": bounds.size,
		"stopped": n.stopped, "band_stopped": n.band_stopped,
		"air": 100.0 * n.air / maxi(n.stopped, 1), "band_air": 100.0 * n.band_air / maxi(n.band_stopped, 1),
		"band_leak": 100.0 * n.band_leak / maxi(n.band_mesh, 1),
		"early_mean": early_sum / maxi(n.both, 1), "early_worst": early_worst,
	}
