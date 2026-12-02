extends "res://tests/suites/roles.gd"
# Wardrobe step 2: how far apart the 4 roles are in solid black, at the size 10, 20 and 30 m gives on a 1366x768 screen
# (the game's base FOV), with what each layer adds. Reuses the roles suite's posed-figure triangles and soft IoU.
# layers: body (skin only), gun (body + drawn gun), full (body + gun + role prop: the shipped figure).
#   godot --headless --path . --script tools/wardrobe/role_silhouettes.gd -- out=/abs/dir
# Output: <out>/likeness.csv (layer,faction,view,dist,a,b,iou), <out>/<layer>_<faction>_<view>.png (the masks)
# The bar (brief): a proposal must keep every pair's IoU at or below the same pair's `full` value (today, with props).

const SCREEN_H: float = 768.0
const FOV_DEG: float = 75.0 # CameraRig.base_fov
const DISTS: Array[float] = [10.0, 20.0, 30.0]
const LAYERS: Array[String] = ["full", "gun", "body"] # full first: the order body, gun, full drew the re-worn props at the floor (cause not found)
const IDS: Array[StringName] = [&"boarder", &"lookout", &"cook", &"sapper"]

var csv: FileAccess = null
var out := ""

func run() -> void:
	timeout_sec = 1500.0
	out = str(arg("out", ProjectSettings.globalize_path("user://wardrobe")))
	DirAccess.make_dir_recursive_absolute(out)
	csv = FileAccess.open(out.path_join("likeness.csv"), FileAccess.WRITE)
	csv.store_line("layer,faction,view,dist,a,b,iou")
	var floor_body := stage_floor()
	var figures: Array = [] # [faction, role, unit]
	var x := 0.0
	for team: BaseCharacter.Team in [BaseCharacter.Team.BLUE, BaseCharacter.Team.RED]:
		for role in IDS:
			var unit := lone_character(team, Vector3(x, 0.0, 0.0))
			x += 6.0
			Roles.assign(unit, role)
			figures.append(["marine" if team == BaseCharacter.Team.BLUE else "smuggler", role, unit])
	await settle(figures.map(func(f: Array) -> BaseCharacter: return f[2]), 30)
	for f: Array in figures: # the precondition: which body, gun and prop each figure really wears
		var unit: BaseCharacter = f[2]
		var body := RoleLook.body_of(unit.visual)
		print("WEARS %s %s body=%s prop=%s" % [f[0], f[1], body.mesh.resource_path.get_file() if body.mesh.resource_path != "" else str(body.mesh.get_instance_id()), RoleWear.prop_of(unit) != null])
	for layer in LAYERS:
		for f: Array in figures:
			var unit: BaseCharacter = f[2]
			unit.weapon_holder.visible = layer != "body"
			if layer != "full":
				RoleWear.undress(unit)
		await frames(2)
		for dist: float in DISTS:
			var px_m := SCREEN_H / (2.0 * tan(deg_to_rad(FOV_DEG * 0.5))) / dist
			for view: String in VIEWS:
				var masks: Array = []
				for f: Array in figures:
					masks.append(mask_at(f[2], VIEWS[view], px_m))
				for faction in ["marine", "smuggler"]:
					for i in masks.size():
						if figures[i][0] != faction:
							continue
						for j in range(i + 1, masks.size()):
							if figures[j][0] == faction:
								rows += 1
								csv.store_line("%s,%s,%s,%d,%s,%s,%.4f" % [layer, faction, view, int(dist), figures[i][1], figures[j][1], soft_iou(masks[i], masks[j])])
				if dist == 10.0 or dist == 30.0:
					save_masks(masks, figures, out.path_join("%s_%s_%d.png" % [layer, view, int(dist)]), px_m)
	var want := LAYERS.size() * DISTS.size() * VIEWS.size() * 2 * 6
	check("the likeness run wrote every role pair of both factions", rows == want, "%d of %d" % [rows, want])
	csv.close()
	for f: Array in figures:
		f[2].queue_free()
	floor_body.queue_free()
	await frames(2)

var rows: int = 0
var _last_grid := Vector2i.ZERO

# The figure's coverage at `px_m` pixels a metre (roles.gd silhouette() on a size of its own): 2 m wide, 3 m tall
func mask_at(unit: BaseCharacter, view_yaw: float, px_m: float) -> PackedFloat32Array:
	var grid := Vector2i(ceili(3.0 * px_m), ceili(3.0 * px_m))
	_last_grid = grid
	var from_dir := Vector3(0.0, 0.0, -1.0).rotated(Vector3.UP, view_yaw)
	var right := (-from_dir).cross(Vector3.UP).normalized()
	var ss := 4 if px_m < 40.0 else 2
	var scale := px_m * ss
	var w := grid.x * ss
	var h := grid.y * ss
	var samples := PackedByteArray()
	samples.resize(w * h)
	for tri_set: Array in figure_triangles(unit):
		var verts: PackedVector3Array = tri_set[0]
		var idx: PackedInt32Array = tri_set[1]
		var pts := PackedVector2Array()
		pts.resize(verts.size())
		for v in verts.size():
			var d: Vector3 = verts[v] - unit.global_position
			pts[v] = Vector2(w * 0.5 + d.dot(right) * scale, h - 0.1 * px_m * ss - d.y * scale)
		for t in range(0, idx.size(), 3):
			_fill(samples, w, h, pts[idx[t]], pts[idx[t + 1]], pts[idx[t + 2]])
	var cov := PackedFloat32Array()
	cov.resize(grid.x * grid.y)
	for py in grid.y:
		for px in grid.x:
			var n := 0
			for sy in ss:
				var row := (py * ss + sy) * w + px * ss
				for sx in ss:
					n += samples[row + sx]
			cov[py * grid.x + px] = n / float(ss * ss)
	return cov

# The masks side by side (figures left to right), black on white, enlarged so a person can look
func save_masks(masks: Array, _figures: Array, path: String, px_m: float) -> void:
	var z := maxi(1, roundi(240.0 / (3.0 * px_m)))
	var g := _last_grid
	var img := Image.create(g.x * masks.size() * z, g.y * z, false, Image.FORMAT_L8)
	img.fill(Color.WHITE)
	for m in masks.size():
		var mask: PackedFloat32Array = masks[m]
		for py in g.y:
			for px in g.x:
				var c := 1.0 - mask[py * g.x + px]
				if c < 1.0:
					img.fill_rect(Rect2i((m * g.x + px) * z, py * z, z, z), Color(c, c, c))
	img.save_png(path)
