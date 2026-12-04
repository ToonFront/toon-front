extends "res://tests/lib/test_case.gd"
# M4, crew roles and reading (GAME_DESIGN 5, 9.1 B7, 21 row M4).
#   part=all (default) | silhouette | data | tools | bots | orders | screen | net | body | range (a comma list runs several)
# The role code is looked up by path, not by class name, so the suite also runs (and fails with numbers) on a tree
# that has no roles yet.

const ROLES_PATH := "res://scripts/roles/roles.gd"

# ---- the black-silhouette check (GAME_DESIGN 5, reading rule 4) -----------------------------------------------
## At 30 m on a 720p phone a 1.8 m soldier is about 28 px tall (GAME_DESIGN 5, rule 3)
const FIG_PX: float = 28.0
const BODY_M: float = 1.8
## The raster: wide enough for the arms and the gun, tall enough for a prop to 2.8 m
const GRID := Vector2i(34, 46)
## 4 x 4 samples a pixel: a pixel's coverage is the share of its samples inside the figure (what 16x supersampling
## draws), so a figure that moves a quarter pixel does not flip whole pixels
const SS: int = 4
## Two figures are alike when their silhouettes share 90 % or more of their dark area (soft IoU of the coverage).
## Why 0.90: a bare figure is 141 px (Marine) or 156 px (Smuggler) of dark area at 28 px (measured, front view). The
## design's smallest role mark (0.4 m above the shoulder line, about 0.25 m across) is about 6 x 4 = 24 px, which
## alone takes the IoU against the bare body to about 0.86: a pair at 0.90 or more differs by less than one such mark.
## On the base the four roles of a faction are one figure (1.00); the two factions' bare bodies stay under the bar.
const ALIKE_IOU: float = 0.90
## The views: front (the enemy runs at you), side, back. Every view must keep every pair apart.
const VIEWS := {"front": 0.0, "side": PI / 2.0, "back": PI}

var R: GDScript = null
var _lod_cache: Dictionary = {}

func run() -> void:
	timeout_sec = 900.0
	R = load(ROLES_PATH) as GDScript if ResourceLoader.exists(ROLES_PATH) else null
	var part: String = arg("part", "all")
	var parts := part.split(",") # part=tools,screen runs both, in the suite's order
	if part == "all" or parts.has("silhouette"):
		await check_silhouettes()
	if part == "all" or parts.has("data"):
		await check_data()
		check_one_shot()
	if part == "all" or parts.has("tools"):
		await check_grapnel()
		await check_spyglass()
		await check_stew_pot()
		await check_sandbags()
		await check_passives()
	if part == "all" or parts.has("screen"):
		await check_match_and_screen()
	if part == "all" or parts.has("orders"):
		await check_orders()
	if part == "all" or parts.has("net"):
		await check_net()
	if part == "all" or parts.has("bots"):
		await check_bot_fill()
		await check_bot_sims()
	if part == "all" or parts.has("body"):
		await check_body()
	if part == "all" or parts.has("range"):
		await check_range()

## The run speed a unit's role gives it (1.0 on a tree without the scale)
func pace(unit: BaseCharacter) -> float:
	var scale: Variant = unit.get("move_scale")
	return float(scale) if scale != null else 1.0

## One finger on the touch layer (the touch suite's way: the event goes through Input)
func _touch(index: int, at: Vector2, pressed: bool) -> void:
	var ev := InputEventScreenTouch.new()
	ev.index = index
	ev.position = at
	ev.pressed = pressed
	Input.parse_input_event(ev)

## A script of the role code by file name (null on a tree without it), so this suite compiles everywhere
func role_script(file: String) -> GDScript:
	var path := "res://scripts/roles/%s.gd" % file
	return load(path) as GDScript if ResourceLoader.exists(path) else null

## Gives a lone unit a role (nothing on a tree without roles); returns its RoleState or null
func give(unit: BaseCharacter, id: StringName) -> Node:
	return R.assign(unit, id) if R else null

# ---- data and wearing --------------------------------------------------------------------------------------

func check_data() -> void:
	if not check("the roles exist: scripts/roles/roles.gd", R != null):
		return
	var ids: Array = R.ORDER
	var defs: Array = R.all()
	check("four roles in this order: Boarder, Lookout, Cook, Sapper (GAME_DESIGN 5)", ids == [&"boarder", &"lookout", &"cook", &"sapper"] and defs.size() == 4 and defs.all(func(d): return d != null),
		str(ids))
	var bad: Array = []
	for d in defs:
		if d == null:
			continue
		if d.tool_cooldown < 12.0 or d.tool_cooldown > 20.0:
			bad.append("%s cooldown %.0f s" % [d.id, d.tool_cooldown])
		for path in [d.prop_marine, d.prop_smuggler]:
			if not ResourceLoader.exists(path):
				bad.append("%s prop %s missing" % [d.id, path])
		if d.order_kinds.is_empty() or d.tool_name == "" or d.passive == "" or d.weapon_family.is_empty():
			bad.append("%s: an empty field" % d.id)
	check("each role: a tool with a 12-20 s cooldown, a passive, a weapon family, its orders, a prop for each faction", bad.is_empty(), str(bad))
	var by_id := {}
	for d in defs:
		by_id[d.id] = d
	var K := SquadOrder.Kind
	check("orders map to roles (GAME_DESIGN 5): Boarders push, Sappers hold, Lookouts flank, Cooks follow",
		K.PUSH in by_id[&"boarder"].order_kinds and K.HOLD in by_id[&"sapper"].order_kinds and K.FLANK in by_id[&"lookout"].order_kinds and K.FOLLOW in by_id[&"cook"].order_kinds)
	check("the seams for later stay empty: no kits yet (M5), each verb's commander target named but unread (M8)",
		defs.all(func(d): return d.kits.is_empty()) and by_id[&"lookout"].commander_target == &"intercept_plan" and by_id[&"sapper"].commander_target == &"blow_route" and by_id[&"boarder"].commander_target == &"raid_flag")

	# reading rule 3: one prop of 0.4 m or more above the shoulder line, on every figure; it rides the spine
	var floor_body := stage_floor()
	var units: Array = []
	var x := 0.0
	for team: BaseCharacter.Team in [BaseCharacter.Team.BLUE, BaseCharacter.Team.RED]:
		for id in ids:
			var unit := lone_character(team, Vector3(x, 0.0, 0.0))
			x += 6.0
			give(unit, id)
			units.append(unit)
	await settle(units, 20)
	var wear := role_script("role_wear")
	var low: Array = []
	var outlines := 0
	var riding := 0
	var tops: Array = []
	for unit: BaseCharacter in units:
		var prop: Node3D = wear.prop_of(unit)
		if prop == null:
			low.append("%s: no prop" % unit.name)
			continue
		var skeleton := unit.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
		var prefix := (unit.get_node("CharacterModel") as CharacterVisual).skin.bone_prefix
		var shoulder := -INF
		for bone_name in ["LeftShoulder", "RightShoulder"]:
			var bone := skeleton.find_bone(prefix + bone_name)
			shoulder = maxf(shoulder, (skeleton.global_transform * skeleton.get_bone_global_pose(bone).origin).y)
		var top := -INF
		for tri_set: Array in prop_triangles(prop):
			for v: Vector3 in tri_set[0]:
				top = maxf(top, v.y)
		tops.append(snappedf(top - shoulder, 0.01))
		if top - shoulder < 0.4:
			low.append("%s %s %.2f m" % [unit.team, R.of(unit).id, top - shoulder])
		var meshes := prop.find_children("*", "MeshInstance3D", true, false)
		if meshes.all(func(m): return (m as MeshInstance3D).material_overlay != null):
			outlines += 1
		if prop.get_parent() is BoneAttachment3D:
			riding += 1
	check("reading rule 3: each of the 8 figures wears its prop 0.4 m or more above the shoulder line", low.is_empty() and tops.size() == 8, "above the shoulders: %s m%s" % [str(tops), (", low: " + str(low)) if not low.is_empty() else ""])
	check("the prop wears the body's team outline and rides the upper spine (it leans, flinches and falls with the body)", outlines == 8 and riding == 8, "%d outlined, %d on the spine" % [outlines, riding])
	# it moves with the body: under the walk clip the prop keeps its place on the spine bone
	var walker: BaseCharacter = units[0]
	var prop0: Node3D = wear.prop_of(walker)
	var visual := walker.get_node("CharacterModel") as CharacterVisual
	var y0 := prop0.global_position.y
	visual.animation_player.play(&"walk")
	var drift := 0.0
	for i in 30:
		await physics_frame
		drift = maxf(drift, absf(prop0.global_position.y - y0))
	check("under the walk clip the prop bobs with the body (it is not nailed to the unit)", drift > 0.002 and drift < 0.2, "%.3f m" % drift)
	# a new role takes the old prop off
	give(walker, &"cook")
	await frames(2)
	var props := walker.find_children(wear.NODE_NAME, "Node3D", true, false)
	check("a new role swaps the prop: one prop, the new role's", props.size() == 1 and str((props[0] as Node).scene_file_path).contains("cook_marine"), str(props.map(func(p): return p.scene_file_path)))
	for unit: Node in units:
		unit.queue_free()
	floor_body.queue_free()
	await frames(2)

## Lane deadeye, main's rulings R-3 and D-8: the one-shot rule (RoleCombat.MIN_HEALTH, GAME_DESIGN 7.1) and its TWO named
## exceptions, read from the rules: the Long Rifle's full-charge head shot and the Corsair's knife stab from behind.
func check_one_shot() -> void:
	var combat := role_script("role_combat")
	var charge := role_script("rifle_charge")
	var knife := role_script("kit/knife")
	if not check("the one-shot rule's files exist (role_combat, rifle_charge, kit/knife)", combat != null and charge != null and knife != null):
		return
	var floor_hp: float = combat.MIN_HEALTH
	var rifle := load(combat.weapon_path(combat.LONG_RIFLE)) as WeaponStats
	var top := 0.0
	for id: StringName in combat.TABLE:
		top = maxf(top, combat.TABLE[id].health)
	var quick: Vector2 = charge.sheet(rifle, 0.0, top)
	var nearly: Vector2 = charge.sheet(rifle, 0.99, top)
	var full: Vector2 = charge.sheet(rifle, 1.0, top)
	var under := [quick.x, quick.y, nearly.x, nearly.y, full.x, float(knife.FRONT), float(knife.FRONT) * 1.15]
	check("the one-shot rule has exactly two named exceptions: (1) the Long Rifle's FULL-CHARGE HEAD shot and (2) the Corsair's knife stab FROM BEHIND are KOs on the heaviest role; the rifle's other rounds and the front stab (marked too) stay under %d" % int(floor_hp),
		full.y >= top and float(knife.BACK_ARC_DEG) == 120.0 and under.all(func(v: float) -> bool: return v < floor_hp),
		"the heaviest role %.0f; full-charge head %.0f; back arc %.0f deg; under the floor: %s" % [top, full.y, knife.BACK_ARC_DEG, under])

## A prop's meshes in world space as [vertices, indices] (no skin)
func prop_triangles(prop: Node3D) -> Array:
	var out: Array = []
	for node in prop.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		for s in mi.mesh.get_surface_count():
			var arrays := mi.mesh.surface_get_arrays(s)
			var world := PackedVector3Array()
			for v: Vector3 in arrays[Mesh.ARRAY_VERTEX]:
				world.append(mi.global_transform * v)
			out.append([world, arrays[Mesh.ARRAY_INDEX]])
	return out

# ---- silhouettes -------------------------------------------------------------------------------------------

## The 8 figures (4 roles x 2 factions), posed as the game draws them standing (idle clip, gun in both hands, the
## role prop worn), each rasterized alone in solid black at 28 px, and compared pair by pair in three views
func check_silhouettes() -> void:
	var role_ids: Array = R.ORDER if R else ["boarder", "lookout", "cook", "sapper"]
	var figures: Array = [] # [label, unit]
	var floor_body := stage_floor()
	var x := 0.0
	for team: BaseCharacter.Team in [BaseCharacter.Team.BLUE, BaseCharacter.Team.RED]:
		for role_id in role_ids:
			var unit := lone_character(team, Vector3(x, 0.0, 0.0))
			x += 6.0
			if R:
				R.assign(unit, StringName(role_id))
			figures.append(["%s %s" % ["Marine" if team == BaseCharacter.Team.BLUE else "Smuggler", role_id], unit])
	await settle(figures.map(func(f: Array) -> BaseCharacter: return f[1]), 30) # on the floor: the idle clip, the hold
	var worst := {}
	var all_ok := true
	for view: String in VIEWS:
		var masks: Array = []
		for fig: Array in figures:
			masks.append(silhouette(fig[1], VIEWS[view]))
		var max_iou := 0.0
		var max_pair := ""
		var alike: Array = []
		for i in masks.size():
			for j in range(i + 1, masks.size()):
				var iou := soft_iou(masks[i], masks[j])
				if iou > max_iou:
					max_iou = iou
					max_pair = "%s / %s" % [figures[i][0], figures[j][0]]
				if iou >= ALIKE_IOU:
					alike.append("%s / %s %.2f" % [figures[i][0], figures[j][0], iou])
		metric("silhouette_max_iou_" + view, max_iou)
		worst[view] = [max_iou, max_pair]
		all_ok = all_ok and alike.is_empty()
		check("silhouettes, %s view: the 8 role-and-faction figures in solid black at %d px, no pair alike (soft IoU under %.2f)" % [view, int(FIG_PX), ALIKE_IOU],
			alike.is_empty(), "most alike %s %.3f; %d of 28 pairs alike%s" % [max_pair, max_iou, alike.size(), (": " + ", ".join(alike.slice(0, 4))) if not alike.is_empty() else ""])
		if view == "front" and str(arg("png", "")) != "":
			save_strip(masks, str(arg("png", "")))
	var areas: Array = []
	for fig: Array in figures:
		areas.append(snappedf(mask_area(silhouette(fig[1], 0.0)), 0.1))
	metric("silhouette_area_px_min", areas.min())
	print("INFO  figure areas (front, px): %s" % str(areas))
	for fig: Array in figures:
		(fig[1] as Node).queue_free()
	floor_body.queue_free()
	await frames(2)

## A flat floor under the staged tests (layer 1, Environment), 200 m square, its top at y = 0
func stage_floor() -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(200.0, 1.0, 200.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	body.add_child(shape)
	root.add_child(body)
	return body

## Steps lone units (their physics is off) with no input, so they stand on what is under them and their clips play
func settle(units: Array, n: int) -> void:
	for i in n:
		for unit: BaseCharacter in units:
			if is_instance_valid(unit) and not unit.health_component.is_dead:
				unit.step_movement(Vector3.ZERO, TICK)
		await physics_frame

## The figure's coverage, GRID.x * GRID.y floats 0..1, row by row from the top. `view_yaw` turns the camera round the
## figure: 0 looks at its face (the figure faces -Z), PI/2 at its side, PI at its back. Orthographic: at 30 m the
## perspective across 2 m is under 4 %.
func silhouette(unit: BaseCharacter, view_yaw: float) -> PackedFloat32Array:
	var from_dir := Vector3(0.0, 0.0, -1.0).rotated(Vector3.UP, view_yaw) # figure -> camera
	var right := (-from_dir).cross(Vector3.UP).normalized()
	var scale := FIG_PX / BODY_M * SS
	var origin := unit.global_position
	var w := GRID.x * SS
	var h := GRID.y * SS
	var samples := PackedByteArray()
	samples.resize(w * h)
	for tri_set: Array in figure_triangles(unit):
		var verts: PackedVector3Array = tri_set[0]
		var idx: PackedInt32Array = tri_set[1]
		var pts := PackedVector2Array()
		pts.resize(verts.size())
		for v in verts.size():
			var d: Vector3 = verts[v] - origin
			pts[v] = Vector2(w * 0.5 + d.dot(right) * scale, h - 2.0 * SS - d.y * scale)
		for t in range(0, idx.size(), 3):
			_fill(samples, w, h, pts[idx[t]], pts[idx[t + 1]], pts[idx[t + 2]])
	var out := PackedFloat32Array()
	out.resize(GRID.x * GRID.y)
	for py in GRID.y:
		for px in GRID.x:
			var n := 0
			for sy in SS:
				var row := (py * SS + sy) * w + px * SS
				for sx in SS:
					n += samples[row + sx]
			out[py * GRID.x + px] = n / float(SS * SS)
	return out

# Marks the samples whose centres lie inside the triangle (either winding)
func _fill(samples: PackedByteArray, w: int, h: int, a: Vector2, b: Vector2, c: Vector2) -> void:
	var lo_x := maxi(0, int(floorf(minf(a.x, minf(b.x, c.x)) - 0.5)))
	var hi_x := mini(w - 1, int(ceilf(maxf(a.x, maxf(b.x, c.x)) - 0.5)))
	var lo_y := maxi(0, int(floorf(minf(a.y, minf(b.y, c.y)) - 0.5)))
	var hi_y := mini(h - 1, int(ceilf(maxf(a.y, maxf(b.y, c.y)) - 0.5)))
	if lo_x > hi_x or lo_y > hi_y:
		return
	var area := (b - a).cross(c - a)
	if absf(area) < 1e-9:
		return
	var sgn := signf(area)
	for sy in range(lo_y, hi_y + 1):
		var p_y := sy + 0.5
		for sx in range(lo_x, hi_x + 1):
			var p := Vector2(sx + 0.5, p_y)
			if (b - a).cross(p - a) * sgn >= 0.0 and (c - b).cross(p - b) * sgn >= 0.0 and (a - c).cross(p - c) * sgn >= 0.0:
				samples[sy * w + sx] = 1

## Every drawn mesh of the unit as [world vertices, triangle indices], on the lowest LOD of each mesh: the body
## (skinned on the CPU with the skeleton's current pose), the drawn gun, the role prop. Markers, the contact blob and
## effects cast no shadow and are not part of the figure.
func figure_triangles(unit: BaseCharacter) -> Array:
	var out: Array = []
	for node in unit.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null or not mi.is_visible_in_tree() or mi.top_level or mi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			continue
		var skeleton: Skeleton3D = mi.get_node_or_null(mi.skeleton) as Skeleton3D if mi.skin else null
		for s in mi.mesh.get_surface_count():
			var lod := lowest_lod(mi, s)
			var arrays: Array = lod[0]
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var world := PackedVector3Array()
			world.resize(verts.size())
			if skeleton:
				var mats: Array[Transform3D] = []
				for b in mi.skin.get_bind_count():
					var bone := mi.skin.get_bind_bone(b)
					if bone < 0:
						bone = skeleton.find_bone(mi.skin.get_bind_name(b))
					mats.append(skeleton.get_bone_global_pose(bone) * mi.skin.get_bind_pose(b))
				var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
				var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
				var per := bones.size() / verts.size()
				var xf := mi.global_transform
				for v in verts.size():
					var p := Vector3.ZERO
					for k in per:
						var wgt := weights[v * per + k]
						if wgt > 0.0:
							p += (mats[bones[v * per + k]] * verts[v]) * wgt
					world[v] = xf * p
			else:
				var xf := mi.global_transform
				for v in verts.size():
					world[v] = xf * verts[v]
			out.append([world, lod[1]])
	return out

## A surface's lowest LOD as [arrays, indices], made the way the glTF importer makes LODs (ImporterMesh.generate_lods
## with the importer's default angles; it may split vertices, so the arrays come with it). The imported LOD buffers
## cannot be read back in 4.3 (mesh_get_surface nests its "lods" array into itself), so they are made again here.
## Every mesh of the figure is measured on its lowest LOD: the body, the gun and the role prop.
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

func soft_iou(a: PackedFloat32Array, b: PackedFloat32Array) -> float:
	var inter := 0.0
	var union := 0.0
	for i in a.size():
		inter += minf(a[i], b[i])
		union += maxf(a[i], b[i])
	return inter / union if union > 0.0 else 1.0

func mask_area(a: PackedFloat32Array) -> float:
	var total := 0.0
	for v in a:
		total += v
	return total

## The masks side by side in one picture, black on white, 4x enlarged (for a person to look at; not a check)
func save_strip(masks: Array, path: String) -> void:
	var z := 4
	var img := Image.create(GRID.x * masks.size() * z, GRID.y * z, false, Image.FORMAT_RGB8)
	img.fill(Color.WHITE)
	for m in masks.size():
		var mask: PackedFloat32Array = masks[m]
		for py in GRID.y:
			for px in GRID.x:
				var c := 1.0 - mask[py * GRID.x + px]
				img.fill_rect(Rect2i((m * GRID.x + px) * z, py * z, z, z), Color(c, c, c))
	img.save_png(path)

## A solid box of the Environment (layer 1): a wall, a ledge
func stage_box(center: Vector3, box_size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = box_size
	shape.shape = box
	body.add_child(shape)
	root.add_child(body)
	body.global_position = center
	return body

## A lone unit with a role, standing on the stage, facing +X (the stage's walls stand to the east)
func staged(team: BaseCharacter.Team, id: StringName, at: Vector3, yaw_to: Vector3 = Vector3(100.0, 0.0, 0.0)) -> BaseCharacter:
	var unit := lone_character(team, at)
	unit.rotation.y = yaw_towards(at, yaw_to)
	give(unit, id)
	return unit

func eye_of(unit: BaseCharacter) -> Vector3:
	return unit.global_position + Vector3(0.0, 1.4, 0.0)

func free_all(nodes: Array) -> void:
	for node in nodes:
		if is_instance_valid(node):
			(node as Node).queue_free()
	await frames(3)

# ---- the tools, staged -------------------------------------------------------------------------------------

## Boarder: the grapnel takes it up a ledge too high to jump, or over a wall too narrow to stand on; nothing else
func check_grapnel() -> void:
	var floor_body := stage_floor()
	var ledge := stage_box(Vector3(5.0, 1.5, 0.0), Vector3(4.0, 3.0, 4.0)) # face at x = 3, top 3 m
	var boarder := staged(BaseCharacter.Team.BLUE, &"boarder", Vector3(1.0, 0.0, 0.0))
	await settle([boarder], 10)
	var state: Node = R.state(boarder) if R else null
	if not check("a Boarder stands at the foot of a 3 m ledge with its grapnel ready", state != null and state.ready_in() == 0.0):
		await free_all([floor_body, ledge, boarder])
		return
	var used: bool = state.use_tool(eye_of(boarder), (Vector3(3.0, 1.6, 0.0) - eye_of(boarder)).normalized())
	var took := 0.0
	for i in 90:
		await settle([boarder], 1)
		if state.pull == null:
			took = (i + 1) / 60.0
			break
	await settle([boarder], 20)
	var p := boarder.global_position
	check("grapnel: aimed at a 3 m ledge (too high to jump), the Boarder ends standing on top of it within 1 s", used and took > 0.0 and took <= 1.0 and absf(p.y - 3.0) < 0.15 and p.x > 3.2 and boarder.is_on_floor(),
		"used %s, %.2f s, feet at %s" % [used, took, str(p.snapped(Vector3.ONE * 0.01))])
	check("... and the tool is spent: its cooldown runs (12 s), a second throw does nothing", not state.use_tool(eye_of(boarder), Vector3(1, 0, 0)) and state.ready_in() > 11.0, "%.1f s left" % state.ready_in())
	await free_all([ledge, boarder])

	# over a wall too narrow to stand on
	var wall := stage_box(Vector3(3.2, 1.3, 0.0), Vector3(0.4, 2.6, 6.0))
	boarder = staged(BaseCharacter.Team.BLUE, &"boarder", Vector3(1.0, 0.0, 0.0))
	await settle([boarder], 10)
	state = R.state(boarder)
	used = state.use_tool(eye_of(boarder), (Vector3(3.0, 1.6, 0.0) - eye_of(boarder)).normalized())
	await settle([boarder], 70)
	p = boarder.global_position
	check("grapnel: a 2.6 m wall 0.4 m thick (no room on top): the Boarder lands on its far side", used and p.x > 3.6 and absf(p.y) < 0.15 and boarder.is_on_floor(), "used %s, feet at %s" % [used, str(p.snapped(Vector3.ONE * 0.01))])
	await free_all([wall, boarder])

	# what it refuses: a low wall (a jump), a wall too high, nothing in reach, the open sky
	var cases := {"a 0.8 m wall": [Vector3(3.5, 0.4, 0.0), Vector3(1.0, 0.8, 6.0)], "an 8 m wall": [Vector3(4.0, 4.0, 0.0), Vector3(2.0, 8.0, 6.0)],
		"a wall 20 m away": [Vector3(22.0, 1.5, 0.0), Vector3(2.0, 3.0, 6.0)]}
	var refused: Array = []
	for label: String in cases:
		var box := stage_box(cases[label][0], cases[label][1])
		var unit := staged(BaseCharacter.Team.BLUE, &"boarder", Vector3(1.0, 0.0, 0.0))
		await settle([unit], 6)
		var s: Node = R.state(unit)
		var before := unit.global_position
		var ok: bool = s.use_tool(eye_of(unit), Vector3(1.0, 0.05, 0.0).normalized())
		await settle([unit], 30)
		if not ok and s.ready_in() == 0.0 and unit.global_position.distance_to(before) < 0.05:
			refused.append(label)
		await free_all([box, unit])
	check("grapnel refuses what it is not for, and costs nothing then: %s" % ", ".join(cases.keys()), refused.size() == cases.size(), "refused: %s" % str(refused))
	await free_all([floor_body])

## Lookout: the spyglass spots the enemies in its cone that it can see, for its team, for the passive's 8 s
func check_spyglass() -> void:
	var floor_body := stage_floor()
	var lookout := staged(BaseCharacter.Team.BLUE, &"lookout", Vector3.ZERO)
	var in_cone := lone_character(BaseCharacter.Team.RED, Vector3(35.0, 0.0, 3.0))
	var off_cone := lone_character(BaseCharacter.Team.RED, Vector3(40.0, 0.0, 30.0))
	var hidden := lone_character(BaseCharacter.Team.RED, Vector3(30.0, 0.0, -2.0))
	var too_far := lone_character(BaseCharacter.Team.RED, Vector3(90.0, 0.0, 1.0))
	var far_in_sight := lone_character(BaseCharacter.Team.RED, Vector3(60.0, 0.0, 6.0))
	var far_hidden := lone_character(BaseCharacter.Team.RED, Vector3(45.0, 0.0, -5.0))
	var wall := stage_box(Vector3(20.0, 2.0, -2.5), Vector3(1.0, 4.0, 3.0)) # between the Lookout and `hidden`, and `far_hidden`
	await settle([lookout, in_cone, off_cone, hidden, too_far, far_in_sight, far_hidden], 6)
	var state: Node = R.state(lookout) if R else null
	if not check("a Lookout with its spyglass ready", state != null):
		await free_all([floor_body, lookout, in_cone, off_cone, hidden, too_far, far_in_sight, far_hidden, wall])
		return
	var used: bool = state.use_tool(eye_of(lookout), Vector3(1.0, 0.0, 0.0))
	await frames(1)
	var board_script := role_script("spot_board")
	var board: Node = board_script.of(self)
	var blue := BaseCharacter.Team.BLUE
	check("spyglass: the enemy in the cone at 35 m is spotted for the Lookout's team (not for the other team)",
		used and board.is_spotted(in_cone, blue) and not board.is_spotted(in_cone, BaseCharacter.Team.RED))
	check("... and the one behind a wall at 30 m (lane deadeye: the Spyglass Mark finds through cover up to 40 m); not the one 37 deg off the crosshair, not the one at 90 m",
		not board.is_spotted(off_cone, blue) and board.is_spotted(hidden, blue) and not board.is_spotted(too_far, blue))
	check("... main's ruling D-3: the one in free sight at 60 m is spotted (the old range holds in free sight); the one behind the wall at 45 m is not",
		board.is_spotted(far_in_sight, blue) and not board.is_spotted(far_hidden, blue), "60 m in sight: %s, 45 m behind the wall: %s" % [board.is_spotted(far_in_sight, blue), board.is_spotted(far_hidden, blue)])
	await sim_seconds(7.8)
	var still: bool = board.is_spotted(in_cone, blue)
	await sim_seconds(0.4)
	check("the Lookout's passive: its spot lasts 8 s (a spot without the passive lasts 4 s)", still and not board.is_spotted(in_cone, blue))
	# a spotted enemy is noticed by the team's bots wherever they look (they still need sight to shoot)
	var bot := load("res://scenes/characters/bot.tscn").instantiate() as BaseCharacter
	bot.team = blue
	bot.add_to_group("characters")
	root.add_child(bot)
	bot.global_position = Vector3(10.0, 0.0, 6.0)
	bot.rotation.y = yaw_towards(bot.global_position, Vector3(-50.0, 0.0, 6.0)) # its back to the enemy
	var brain := bot.get_node("BotBrain") as BotBrain
	brain.set_physics_process(false)
	bot.set_physics_process(false)
	await frames(2)
	var offset := in_cone.global_position - bot.global_position
	var before := brain._notices(in_cone, offset, offset.length())
	state.tool_cooldown = 0.0
	state.use_tool(eye_of(lookout), Vector3(1.0, 0.0, 0.0))
	var after := brain._notices(in_cone, offset, offset.length())
	check("a mate bot with its back to the enemy notices it only once a Lookout of its team has spotted it", not before and after, "before %s, after %s" % [before, after])
	# the board sits under the root here (no current scene): a board left alive draws its own overlay in later parts
	await free_all([floor_body, lookout, in_cone, off_cone, hidden, too_far, far_in_sight, far_hidden, wall, bot, board])

## Cook: the stew pot heals hurt mates in its ring (the Cook too), not mates outside it, not enemies
func check_stew_pot() -> void:
	var floor_body := stage_floor()
	var cook := staged(BaseCharacter.Team.BLUE, &"cook", Vector3.ZERO)
	var near := lone_character(BaseCharacter.Team.BLUE, Vector3(1.0, 0.0, 2.0))
	var far := lone_character(BaseCharacter.Team.BLUE, Vector3(8.0, 0.0, 0.0))
	var enemy := lone_character(BaseCharacter.Team.RED, Vector3(-1.0, 0.0, 1.5))
	await settle([cook, near, far, enemy], 6)
	for unit: BaseCharacter in [cook, near, far, enemy]:
		unit.health_component.take_damage(95.0, false, null) # lane tools t1 (main's T-13): 5 HP, so the burst and the ring both show under the cap
	var state: Node = R.state(cook) if R else null
	if not check("a Cook and three hurt units (5 HP each): a mate beside it, a mate 8 m off, an enemy beside it", state != null):
		await free_all([floor_body, cook, near, far, enemy])
		return
	var used: bool = state.use_tool(eye_of(cook), Vector3(1.0, 0.0, 0.0))
	await settle([cook, near, far, enemy], 60 * 11)
	var hp := func(u: BaseCharacter) -> float: return u.health_component.current_hp
	check("stew pot: the landing burst (30 HP) and over its 10 s the ring (6 HP/s) give the mate in the ring and the Cook 90 HP each, 5 -> 95 (lane tools t1, main's T-13; was 30 -> 90 with no burst)",
		used and absf(hp.call(near) - 95.0) < 0.5 and absf(hp.call(cook) - 95.0) < 0.5, "mate %.1f, Cook %.1f" % [hp.call(near), hp.call(cook)])
	check("... the mate 8 m off and the enemy in the ring get nothing", hp.call(far) == 5.0 and hp.call(enemy) == 5.0, "far %.1f, enemy %.1f" % [hp.call(far), hp.call(enemy)])
	check("... and the pot is gone after its 10 s", get_nodes_in_group(&"role_stew_pots").is_empty())
	await free_all([floor_body, cook, near, far, enemy])

## Sapper: sandbags are a wall that stops rounds; never placed into a wall or a body
func check_sandbags() -> void:
	var floor_body := stage_floor()
	var sapper := staged(BaseCharacter.Team.BLUE, &"sapper", Vector3.ZERO)
	var shooter := lone_character(BaseCharacter.Team.RED, Vector3(12.0, 0.0, 0.0))
	await settle([sapper, shooter], 6)
	var state: Node = R.state(sapper) if R else null
	if not check("a Sapper and an enemy 12 m in front of it", state != null):
		await free_all([floor_body, sapper, shooter])
		return
	var used: bool = state.use_tool(eye_of(sapper), Vector3(1.0, 0.0, 0.0))
	await frames(2)
	var walls := get_nodes_in_group(&"role_sandbags")
	# lane tools a2 (main's ruling T-5): the wall has a firing slit in its middle. Off the slit (the Sapper and the shooter
	# 0.8 m along the wall) every round stops on it as before; at the slit rounds pass both ways
	for unit: BaseCharacter in [sapper, shooter]:
		unit.global_position.z = 0.8
	await settle([sapper, shooter], 2)
	var hits := await fire_at(shooter, sapper, 12)
	check("sandbags: a wall 1.4 m in front, across the crosshair; 12 rounds aimed at the middle of the Sapper standing off its slit all stop on it", used and walls.size() == 1 and hits == 0,
		"%d walls, %d of 12 hit" % [walls.size(), hits])
	for unit: BaseCharacter in [sapper, shooter]:
		unit.global_position.z = 0.0
	await settle([sapper, shooter], 2)
	sapper.health_component.reset()
	# main's ruling T-6 a: the slit is cut at the gun's height (ShotLine.gun_point +- 0.10 m), so the window is proven
	# with the gun: the Sapper's own rounds go out through it, and a round aimed at what shows of him in it (the gun's
	# height) comes in. A round aimed at his middle (a bot's aim point) is printed, not asserted: it meets the sill
	# the Sapper's first weapon is the keg mortar (lobbed: no round); his rounds out come from the first gun that fires one
	var gun_w: WeaponBase = null
	for w in sapper.weapons:
		if w is WeaponBase and not (w as WeaponBase).stats.lobbed and (w as WeaponBase).stats.pellets <= 1:
			gun_w = w
			break
	var out := await fire_fresh(sapper, shooter, 12, shooter.aim_height, gun_w)
	var through := await fire_fresh(shooter, sapper, 12, ShotLine.gun_point(sapper).y - sapper.global_position.y)
	var middle := await fire_fresh(shooter, sapper, 12, sapper.aim_height)
	check("... and the Sapper standing at the slit shoots out through it (12 of 12 rounds at the foe's middle hit) and is hit through it by rounds aimed at the slit (the window is open both ways: 12 of 12)", gun_w != null and out == 12 and through == 12,
		"out with the %s %d of 12, in at the slit's height %d of 12; aimed at his middle (%.2f m, where a bot aims) %d of 12 hit" % [gun_w.name if gun_w else "(no gun)", out, through, sapper.aim_height, middle])
	# main's T-7: rounds from the Sapper's gun point aimed through the slit (18 points across its opening on the wall's
	# middle plane): every one that keeps 0.05 m off the slit's edges at the wall's front, middle and back passes; the
	# ones nearer an edge are printed, not counted
	var slit := slit_sweep(sapper, walls[0] as Node3D)
	check("sandbags T-7: every round aimed through the slit's middle passes (it keeps >= 0.05 m off the slit's edges through the wall's depth), every round at the wall just round the slit stops; the rounds nearer an edge are not counted",
		slit[1] > 0 and slit[0] == slit[1] and slit[4] == slit[5], "through the middle %d of %d pass; within 0.05 m of an edge %d of %d pass (not counted); 0.08 m outside the slit (over, under, beside) %d of %d stop" % slit)
	sapper.health_component.reset()
	await sim_seconds(25.2)
	var gone := get_nodes_in_group(&"role_sandbags").is_empty()
	sapper.health_component.reset()
	hits = await fire_at(shooter, sapper, 12)
	check("... after its 25 s it is gone, and the same rounds hit (the control)", gone and hits >= 6, "%d of 12 hit" % hits)
	# refused: into a wall, onto a body
	var block := stage_box(Vector3(1.6, 1.0, 0.0), Vector3(0.6, 2.0, 4.0))
	state.tool_cooldown = 0.0
	var into_wall: bool = state.use_tool(eye_of(sapper), Vector3(1.0, 0.0, 0.0))
	block.queue_free()
	await frames(2)
	var mate := lone_character(BaseCharacter.Team.BLUE, Vector3(1.4, 0.0, 0.5))
	await frames(2)
	var onto_body: bool = state.use_tool(eye_of(sapper), Vector3(1.0, 0.0, 0.0))
	check("sandbags are never set into a wall or onto a body (and that costs nothing)", not into_wall and not onto_body and state.ready_in() == 0.0)
	await free_all([floor_body, sapper, shooter, mate])

## Fires `n` rounds of `shooter`'s gun at `target`'s middle (a bot's aim point, no spread); returns the hits
func fire_at(shooter: BaseCharacter, target: BaseCharacter, n: int) -> int:
	var weapon: WeaponBase = shooter.weapons[0]
	var hits := 0
	for i in n:
		weapon.reset_state()
		var hp0 := target.health_component.current_hp
		var from := shooter.global_position + Vector3(0.0, BotBrain.MUZZLE_HEIGHT, 0.0)
		var at := target.global_position + Vector3(0.0, target.aim_height, 0.0)
		weapon.fire(from, (at - from).normalized(), false, shooter, 0.0)
		if target.health_component.current_hp < hp0:
			hits += 1
		await frames(1)
	return hits

## fire_at with the target at full health for every round (12 rounds kill; a dead body takes none) and the aim point
## `height` over the target's feet; returns the hits
func fire_fresh(shooter: BaseCharacter, target: BaseCharacter, n: int, height: float, with: WeaponBase = null) -> int:
	var weapon: WeaponBase = with if with else shooter.weapons[0]
	var hits := 0
	for i in n:
		weapon.reset_state()
		target.health_component.reset()
		var hp0 := target.health_component.current_hp
		var from := shooter.global_position + Vector3(0.0, BotBrain.MUZZLE_HEIGHT, 0.0)
		var at := target.global_position + Vector3(0.0, height, 0.0)
		weapon.fire(from, (at - from).normalized(), false, shooter, 0.0)
		if target.health_component.current_hp < hp0:
			hits += 1
		await frames(1)
	target.health_component.reset()
	return hits

## T-7: env rays from `unit`'s gun point through 55 points of the wall's slit (its middle plane) and 4 points of the
## solid 0.08 m round it. Returns [middle rounds that pass, middle rounds, edge rounds that pass, edge rounds, solid
## rounds that stop, solid rounds]; "middle" keeps >= 0.05 m off every edge at
## the wall's front, middle and back faces. Literals, not Sandbags consts (the base has none): slit 1.21-1.41 m, 0.6 m
## wide, the wall 0.6 m deep.
func slit_sweep(unit: BaseCharacter, wall: Node3D) -> Array:
	var gun := ShotLine.gun_point(unit)
	var space := unit.get_world_3d().direct_space_state
	var to_local := wall.global_transform.affine_inverse()
	var counts := [0, 0, 0, 0, 0, 0]
	var points: Array[Vector3] = []
	for iu in range(-5, 6):
		for v: float in [1.23, 1.27, 1.31, 1.35, 1.39]:
			points.append(Vector3(iu * 0.055, v, 0.0))
	# the solid round the slit: 0.08 m outside each edge (over, under, beside); these must stop
	var solid: Array[Vector3] = [Vector3(0.0, 1.49, 0.0), Vector3(0.0, 1.13, 0.0), Vector3(0.38, 1.31, 0.0), Vector3(-0.38, 1.31, 0.0)]
	for q: Vector3 in points + solid:
		var u := q.x
		var v := q.y
		if true:
			var aim: Vector3 = wall.global_transform * Vector3(u, v, 0.0)
			var dir := (aim - gun).normalized()
			var margin := INF
			var a := to_local * gun
			var b := to_local * aim
			for face: float in [-0.3, 0.0, 0.3]:
				if absf(b.z - a.z) < 0.001:
					continue
				var c := a.lerp(b, (face - a.z) / (b.z - a.z))
				margin = minf(margin, minf(0.3 - absf(c.x), minf(c.y - 1.21, 1.41 - c.y)))
			var far := gun.distance_to(aim) + 1.0
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(gun, gun + dir * (far + 2.0), ShotLine.ENV_MASK))
			var passes := hit.is_empty() or gun.distance_to(hit.position) > far
			var k := 4 if q in solid else (0 if margin >= 0.05 else 2)
			counts[k] += 1 if (passes if k < 4 else not passes) else 0
			counts[k + 1] += 1
	return counts

## The passives: a Boarder fills a zone 25 % faster; the Cook's and the Sapper's are numbers M5 and M13 read
func check_passives() -> void:
	if not check("the passives are read through Roles", R != null):
		return
	var times := {}
	for id: StringName in [&"lookout", &"boarder"]:
		var point := load("res://scenes/environment/capture_point.tscn").instantiate() as CapturePoint
		root.add_child(point)
		var unit := lone_character(BaseCharacter.Team.BLUE, Vector3.ZERO)
		give(unit, id)
		point.blue_occupants.append(unit)
		var frames_taken := 0
		while point.current_owner != CapturePoint.OwnerTeam.BLUE and frames_taken < 60 * 20:
			await process_frame
			frames_taken += 1
		times[id] = frames_taken / 60.0
		await free_all([point, unit])
	check("Boarder passive: alone in a zone it captures it 25 %% faster than another role (%.1f s against %.1f s)" % [times[&"boarder"], times[&"lookout"]],
		absf(times[&"boarder"] * 1.25 - times[&"lookout"]) < 0.2, str(times))
	var unit := lone_character(BaseCharacter.Team.BLUE, Vector3.ZERO)
	var scales := {}
	for id: StringName in R.ORDER:
		give(unit, id)
		scales[id] = [R.self_heal_scale(unit), R.blast_damage_scale(unit)]
	check("the Cook's faster self-heal (x1.5) and the Sapper's lower blast damage (x0.5) are there for M5's regeneration and M13's keg mine to read",
		scales[&"cook"] == [1.5, 1.0] and scales[&"sapper"] == [1.0, 0.5] and scales[&"boarder"] == [1.0, 1.0], str(scales))
	await free_all([unit])

# ---- the match: every unit has a role, the player's button 1, the death screen's row ---------------------------

func check_match_and_screen() -> void:
	await boot(5)
	var p := player()
	var units := characters()
	if not check("in a match every unit has a role", R != null and units.all(func(u): return R.of(u) != null), "%d units" % units.size()):
		await unboot()
		return
	var blue: Dictionary = R.census(team_units(BaseCharacter.Team.BLUE))
	var red: Dictionary = R.census(team_units(BaseCharacter.Team.RED))
	check("bots fill the missing roles: each side of five holds all four roles at the start (the player's own counted)",
		blue.values().all(func(n): return n >= 1) and red.values().all(func(n): return n >= 1), "blue %s, red %s" % [str(blue), str(red)])
	var layer_script := role_script("role_layer")
	check("the player starts with the role it last picked (the session's choice; the Boarder at first)", R.of(p).id == layer_script.player_choice, str(R.of(p).id))
	var tool_box := main_node.get_node_or_null("HUD/BottomCenter/RoleTool") as Control
	await frames(2)
	var label := tool_box.get_child(0) as Label if tool_box else null
	check("the HUD shows button 1: the role's tool on its key, first in the ability row", tool_box != null and tool_box.visible and label.text == "[F] Grapnel" and tool_box.get_index() == 0,
		label.text if label else "no tool box")

	# button 1 by key: the player as Lookout spots an enemy in front of it
	await freeze_ai()
	var state: Node = R.assign(p, &"lookout")
	var enemy: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	place(p, Vector3(-25.0, 0.05, -26.0)) # the Cove's clear strip along the south lane (MapDef.test_spots)
	p.rotation.y = yaw_towards(p.global_position, Vector3(5.0, 0.05, -26.0))
	place(enemy, Vector3(5.0, 0.05, -26.0))
	p.force_mouse_focus = true
	await frames(3)
	await aim_at(p, enemy.global_position + Vector3(0.0, 1.1, 0.0))
	var before: int = state.tool_uses
	Input.action_press(&"role_tool")
	await frames(2)
	Input.action_release(&"role_tool")
	await frames(2)
	var board: Node = role_script("spot_board").of(self)
	check("button 1 (F): the player, a Lookout now, spots the enemy in its crosshair at 30 m", state.tool_uses == before + 1 and board.is_spotted(enemy, BaseCharacter.Team.BLUE),
		"uses %d -> %d" % [before, state.tool_uses])
	await frames(2)
	var mark := enemy.get_node_or_null("SpotMark") as MeshInstance3D
	var overlay := main_node.find_child("SpotOverlay", true, false)
	check("the spot shows on this screen: a ring over the enemy, drawn through walls, and the enemy on the minimap",
		mark != null and mark.visible and (mark.get_surface_override_material(1) as StandardMaterial3D).no_depth_test and overlay != null and overlay.shown().has(enemy),
		"ring %s (visible %s), overlay %s (shows it %s), boards %d, viewer %s" % [mark != null, mark != null and mark.visible, overlay != null,
			overlay != null and overlay.shown().has(enemy), get_nodes_in_group(&"role_spot_board").size(), str(EnemyCue.viewer(self))])

	# button 1 on touch: its own button, and online the press rides the command's TOOL bit
	var touch := main_node.get_node_or_null("TouchControls") as TouchControls
	if check("the touch layer has the TOOL button", touch != null and TouchControls.BUTTONS.has(&"tool")):
		state.tool_cooldown = 0.0
		before = state.tool_uses
		_touch(8, Vector2(400.0, 400.0), true) # the first finger shows the layer and lays the buttons out
		await frames(1)
		_touch(8, Vector2(400.0, 400.0), false)
		await frames(1)
		var at: Vector2 = touch.controls[&"tool"]["centre"] if touch.controls.has(&"tool") else Vector2.ZERO
		_touch(7, at, true)
		await frames(2)
		var held: StringName = touch.held_by(7)
		var down := Input.is_action_pressed(&"role_tool")
		_touch(7, at, false)
		await frames(2)
		var tool_cell := main_node.find_child("RoleTool", true, false)
		var tool_label := tool_cell.get_child(0) as Label if tool_cell else null
		check("touch: the TOOL button uses the tool (a Lookout's spyglass again), and the HUD names the button, not the key",
			touch.active and state.tool_uses == before + 1 and tool_label != null and tool_label.text.begins_with("[%s]" % touch.label_of(&"tool")) and not tool_label.text.begins_with("[%s]" % AccessInput.label_of(AccessInput.binding_of(&"role_tool"))), # feature kits: the button shows the role's icon text
			"uses %d -> %d, label %s (button %s), finger on %s, action down %s, at %s" % [before, state.tool_uses, tool_label.text if tool_label else "-", touch.label_of(&"tool"), held, down, at])
		var client := NetClient.new()
		var cmd := NetCmd.new()
		Input.action_press(&"role_tool")
		await frames(1) # a press counts from the next physics step (Godot 4.3)
		client._read_devices(cmd, p, 1.0 / 60.0)
		Input.action_release(&"role_tool")
		await frames(1)
		var idle := NetCmd.new()
		client._read_devices(idle, p, 1.0 / 60.0)
		check("online, a client's press of button 1 (key or TOOL button) sets the command's TOOL bit, and only while pressed",
			cmd.act(NetCmd.TOOL) and not idle.act(NetCmd.TOOL), "pressed %s, idle %s" % [cmd.act(NetCmd.TOOL), idle.act(NetCmd.TOOL)])
		client.free()

	# the death screen's row
	var row := main_node.find_child("RoleRow", true, false) as Control
	check("the role row hides while the player is alive", row != null and not row.visible)
	var killed_by := "%s, %d m" % [R.of(enemy).display_name, roundi(p.global_position.distance_to(enemy.global_position))]
	p.health_component.take_damage(1000.0, false, enemy)
	await frames(3)
	check("the player is down: the death screen shows the role row with the four roles, the next life's role marked", row.visible and row.cards.size() == 4 and row.next_role() == R.of(p),
		"visible %s" % row.visible)
	# D20 (GAME_DESIGN 5, what a player sees): the killer's role and distance; each role's home range as a bar
	var by_line: Variant = row.get("killer_line")
	check("D20 death screen: it names the killer's role and the distance (\"%s\")" % killed_by,
		by_line is Label and by_line.is_visible_in_tree() and by_line.text.contains(killed_by), by_line.text if by_line is Label else "no killer line")
	var bars := {}
	var bars_ok := true
	var C := role_script("role_combat")
	for card: Control in row.cards:
		var id := StringName(String(card.name).trim_prefix("Card_"))
		var bar := card.find_child("RangeBar", true, false) as Control
		var fill := bar.find_child("Fill", true, false) as Control if bar else null
		var text := bar.find_child("Metres", true, false) as Label if bar else null
		if fill == null or text == null or C == null:
			bars_ok = false
			continue
		var home: Vector2 = C.of(id).home
		var track: float = fill.get_parent().size.x
		var scale: float = C.TABLE.values().map(func(r: Dictionary) -> float: return r.home.y).max()
		var span := Vector2(fill.position.x, fill.position.x + fill.size.x) / track * scale
		bars[id] = "%.0f-%.0f (%s)" % [span.x, span.y, text.text]
		bars_ok = bars_ok and track > 0.0 and span.distance_to(home) < 0.5 and text.text == "%d-%d m" % [home.x, home.y] and bar.is_visible_in_tree()
	check("D20 role pick: each role's card shows its home range as a bar on one scale (0 to the farthest edge) with its metres", bars_ok and bars.size() == 4, str(bars))
	var ev := InputEventAction.new()
	ev.action = &"move_right"
	ev.pressed = true
	Input.parse_input_event(ev)
	await frames(2)
	var picked: Variant = row.next_role()
	check("a move key changes the pick: Lookout -> Cook (the next role in the row)", picked != null and picked.id == &"cook" and state.next_role != null and state.next_role.id == &"cook",
		str(picked.id if picked else "-"))
	var waited := 0
	while p.health_component.is_dead and waited < 60 * 15:
		await physics_frame
		waited += 1
	await frames(3)
	var prop: Node = role_script("role_wear").prop_of(p)
	check("the next life is a Cook: role, prop and tool are the Cook's; the row is gone", R.of(p).id == &"cook" and prop != null and str(prop.scene_file_path).contains("cook_marine") and not row.visible,
		"role %s, prop %s" % [R.of(p).id, prop.scene_file_path if prop else "-"])
	check("the pick is remembered for the next match of the session", layer_script.player_choice == &"cook")
	layer_script.player_choice = &"boarder"
	await unboot()

# ---- orders map to roles ----------------------------------------------------------------------------------------

func check_orders() -> void:
	SquadCommand.mode_override = "both"
	await boot(72)
	await sim_seconds(0.5)
	await freeze_ai()
	var cmd := main_node.get_node("SquadCommand") as SquadCommand
	var commander: ScriptedCommander = cmd.commanders[BaseCharacter.Team.BLUE]
	var blues: Array = team_units(BaseCharacter.Team.BLUE).filter(func(c): return not c is Player)
	var reds: Array = team_units(BaseCharacter.Team.RED)
	if not check("a commanded squad of four bots, each with a role", R != null and blues.size() == 4 and blues.all(func(c): return R.of(c) != null)):
		await unboot()
		return
	var ids := {}
	for c: BaseCharacter in blues:
		ids[R.of(c).id] = cmd.id_of(c)
	var squad: Array = blues.map(func(c): return [cmd.id_of(c), c, brain_of(c)])
	var K := SquadOrder.Kind
	var set_owner := func(point_id: String, owner: CapturePoint.OwnerTeam) -> void:
		var f := flag(point_id)
		f.current_owner = owner
		f.capture_progress = 100.0 if owner == CapturePoint.OwnerTeam.BLUE else (-100.0 if owner == CapturePoint.OwnerTeam.RED else 0.0)
	var near_base: Array[Vector3] = [Vector3(-46.0, 0.05, 3.0), Vector3(-50.0, 0.05, 8.0), Vector3(-55.0, 0.05, 10.0), Vector3(-55.0, 0.05, 4.0)]
	for i in reds.size():
		place(reds[i], Vector3(60.0 + i * 3.0, 0.05, 20.0))
	for i in blues.size():
		place(blues[i], near_base[i])
	place(player(), Vector3(-60.0, 0.05, 26.0))
	set_owner.call("alpha", CapturePoint.OwnerTeam.BLUE)
	set_owner.call("bravo", CapturePoint.OwnerTeam.NEUTRAL)
	set_owner.call("charlie", CapturePoint.OwnerTeam.NEUTRAL)
	# a threatened flag: the Sapper holds it, though another bot stands nearer
	place(reds[0], Vector3(-13.0, 0.05, -8.0))
	commander.forget()
	var plan: Dictionary = commander._plan(squad)
	var defenders := plan.keys().filter(func(id): return plan[id].kind == K.DEFEND)
	check("Sappers hold: the one bot left to defend a threatened flag is the Sapper, not the bot standing nearest", defenders == [ids[&"sapper"]],
		str(plan.values().map(func(o): return o.to_dict())))
	var cook_order: SquadOrder = plan[ids[&"cook"]]
	var lead: SquadOrder = plan.get(cook_order.unit, null)
	check("Cooks follow: the Cook of the wave follows a mate who takes the flag (a Boarder), the Boarder takes it",
		cook_order.kind == K.FOLLOW and cook_order.unit == ids[&"boarder"] and lead != null and lead.kind == K.TAKE_FLAG and plan[ids[&"boarder"]].kind == K.TAKE_FLAG,
		str(cook_order.to_dict()))
	# a contested route: the Lookout flanks
	place(reds[0], Vector3(60.0, 0.05, 20.0))
	place(reds[1], Vector3(0.0, 3.85, 8.0))
	place(reds[2], Vector3(2.0, 3.85, 6.0))
	commander.forget()
	plan = commander._plan(squad)
	var flankers := plan.keys().filter(func(id): return plan[id].kind == K.FLANK)
	check("Lookouts flank: with the direct route contested, the bot sent down the side lane is the Lookout", commander.stance == "flank" and flankers == [ids[&"lookout"]],
		"%s %s" % [commander.stance, str(plan.values().map(func(o): return o.to_dict()))])
	await unboot()
	SquadCommand.mode_override = ""

# ---- bots ------------------------------------------------------------------------------------------------------

## A bot that doubles a role takes the missing one at its next respawn; a bot that holds its role alone keeps it
func check_bot_fill() -> void:
	await boot(9)
	await sim_seconds(0.5)
	var blues: Array = team_units(BaseCharacter.Team.BLUE).filter(func(c): return not c is Player)
	if not check("four blue bots with roles", R != null and blues.size() == 4):
		await unboot()
		return
	R.assign(player(), &"lookout")
	for i in blues.size():
		R.assign(blues[i], [&"lookout", &"cook", &"sapper", &"sapper"][i])
	var doubled: BaseCharacter = blues[3]
	var alone: BaseCharacter = blues[1]
	for c: BaseCharacter in [doubled, alone]:
		c.health_component.take_damage(1000.0, false, null)
	var waited := 0
	while (doubled.health_component.is_dead or alone.health_component.is_dead) and waited < 60 * 15:
		await physics_frame
		waited += 1
	check("bots fill the missing role: with no Boarder on the side, a bot that doubled the Sapper comes back as the Boarder; the lone Cook stays a Cook",
		R.of(doubled).id == &"boarder" and R.of(alone).id == &"cook", "%s, %s" % [R.of(doubled).id, R.of(alone).id])
	await unboot()

## Seeded bot matches: no role under 10 % of the bots' picks, each role's tool used by bots, the match still plays
func check_bot_sims() -> void:
	var seeds: int = arg("seeds", 3)
	var seconds: float = arg("sim", 240.0)
	var picks := {}
	var uses := {}
	for id in (R.ORDER if R else []):
		picks[id] = 0
		uses[id] = 0
	var spots := 0
	_walls = 0
	_healed = 0.0
	node_added.connect(_count_placed)
	for rng_seed in range(1, seeds + 1):
		var before := picks.duplicate()
		await boot(300 + rng_seed)
		await replace_player_with_bot()
		if R == null:
			break
		for unit in characters():
			picks[R.of(unit).id] += 1
		gm.unit_respawned.connect(func(unit: BaseCharacter) -> void: picks[R.of(unit).id] += 1)
		var t := 0.0
		while t < seconds and not gm.is_game_over:
			await sim_seconds(1.0)
			t += 1.0
		for unit in characters():
			var s: Node = R.state(unit)
			uses[s.role.id] += s.tool_uses
		spots += role_script("spot_board").of(self).spot_count
		await unboot()
		# one line a match: the picks are counted per life, so their spread from match to match sizes the sample
		print("roles bot picks, seed %d: %s" % [300 + rng_seed, str(picks.keys().map(func(id: StringName) -> String: return "%s %d" % [id, picks[id] - before[id]]))])
	node_added.disconnect(_count_placed)
	var total := 0
	for id in picks:
		total += picks[id]
	var shares := {}
	for id in picks:
		shares[id] = snappedf(100.0 * picks[id] / maxf(1.0, total), 0.1)
	for id in shares:
		metric("bot_pick_share_" + str(id), shares[id])
	check("no role under 10 %% of the bots' picks over %d seeded matches (%d picks: spawns and respawns)" % [seeds, total], total > 0 and shares.values().all(func(v): return v >= 10.0), str(shares))
	for id in uses:
		metric("bot_tool_uses_" + str(id), uses[id])
	check("every role's tool is used by bots in play (%d matches, %.0f s each): %s" % [seeds, seconds, str(uses)], uses.size() == 4 and uses.values().all(func(n): return n >= 1),
		"enemies spotted %d, walls %d, HP from pots %.0f" % [spots, _walls, _healed])
	metric("bot_pot_hp", _healed)

var _walls := 0
var _healed := 0.0

# Counts the sandbags and the pots' healing as they come and go (by script: this suite compiles without the role code)
func _count_placed(node: Node) -> void:
	var path := str((node.get_script() as Script).resource_path) if node.get_script() else ""
	if path.ends_with("roles/sandbags.gd"):
		_walls += 1
	elif path.ends_with("roles/stew_pot.gd"):
		node.tree_exiting.connect(func() -> void: _healed += float(node.get("healed")))

# ---- online: the action bit, the events 100-109, the pick packet ---------------------------------------------------

func check_net() -> void:
	var net := role_script("role_net")
	if not check("the crew roles' net module (ids 100-109)", net != null and net.EV_ROLE >= 100 and net.PICK <= 109):
		return
	# events ride a snapshot and come back the same, between the game's own events
	var sent: Array = [{"type": NetProtocol.EV_KILL, "id": 7, "victim": 3, "killer": 6, "headshot": true},
		{"type": net.EV_ROLE, "unit": 4, "role": 2},
		{"type": net.EV_PLACE, "id": 9, "kind": net.KIND_SANDBAGS, "unit": 4, "pos": Vector3(1.5, 0.25, -7.0), "yaw": 0.75},
		{"type": net.EV_SPOT, "id": 10, "unit": 8, "team": 0, "seconds": 8.0},
		{"type": NetProtocol.EV_KILL, "id": 11, "victim": 1, "killer": 2, "headshot": false}]
	var shared := NetProtocol.snapshot_shared({"blue": 100, "red": 90, "over": false, "winner_blue": false, "flags": [], "units": [], "events": sent, "scores": []})
	var packet := NetProtocol.snapshot(1, 50, 49, 1000, shared, {}, [])
	var buf := NetProtocol.reader(packet)
	buf.get_u8()
	var got: Dictionary = NetProtocol.read_snapshot(buf)
	var events: Array = got.events
	var same: bool = events.size() == 5 and events[1].role == 2 and events[2].kind == net.KIND_SANDBAGS and (events[2].pos as Vector3).distance_to(Vector3(1.5, 0.25, -7.0)) < 0.01 \
		and absf(events[2].yaw - 0.75) < 0.001 and events[3].unit == 8 and is_equal_approx(events[3].seconds, 8.0) and events[4].id == 11
	check("EV_ROLE, EV_PLACE and EV_SPOT ride a snapshot between the game's own events and come back the same (the kill after them is read too)", same, str(events))

	# the server: a command with the TOOL bit uses the seat's tool (the bandage's rule: abilities on the server only)
	var floor_body := stage_floor()
	var lookout := staged(BaseCharacter.Team.BLUE, &"lookout", Vector3.ZERO)
	var enemy := lone_character(BaseCharacter.Team.RED, Vector3(30.0, 0.0, 0.0))
	await settle([lookout, enemy], 4)
	var cmd := NetCmd.new()
	cmd.seq = 5
	cmd.actions = NetCmd.TOOL
	cmd.yaw = lookout.rotation.y
	cmd.aim_yaw = lookout.rotation.y
	cmd.aim_pitch = 0.0
	var seat := NetSim.Seat.new()
	NetSim.step(lookout, cmd, seat, TICK, false)
	var on_client: int = R.state(lookout).tool_uses
	NetSim.step(lookout, cmd, seat, TICK, true)
	check("NetSim: a command with the TOOL bit uses the role's tool on the server (abilities) and not in a client's prediction", on_client == 0 and R.state(lookout).tool_uses == 1,
		"client %d, server %d" % [on_client, R.state(lookout).tool_uses])
	var events_now: Array = net.server_events([lookout, enemy], 100, 9)
	var kinds: Array = events_now.map(func(e): return e[1].type)
	check("the server's snapshot carries the role round robin and the new spot", kinds.has(net.EV_ROLE) and kinds.has(net.EV_SPOT), str(kinds))

	# a client: the events dress the units, set the wall down (it collides: the prediction meets it) and spot
	var blue_unit := lone_character(BaseCharacter.Team.BLUE, Vector3(0.0, 0.0, 10.0))
	var red_unit := lone_character(BaseCharacter.Team.RED, Vector3(20.0, 0.0, 10.0))
	await settle([blue_unit, red_unit], 3)
	var units := {0: blue_unit, 1: red_unit}
	net.on_event(units, {"type": net.EV_ROLE, "unit": 0, "role": 3})
	net.on_event(units, {"type": net.EV_PLACE, "id": 900, "kind": net.KIND_SANDBAGS, "unit": 0, "pos": Vector3(1.4, 0.0, 10.0), "yaw": -PI / 2.0})
	net.on_event(units, {"type": net.EV_PLACE, "id": 900, "kind": net.KIND_SANDBAGS, "unit": 0, "pos": Vector3(1.4, 0.0, 10.0), "yaw": -PI / 2.0})
	net.on_event(units, {"type": net.EV_SPOT, "id": 901, "unit": 1, "team": 0, "seconds": 8.0})
	await frames(2)
	var walls := get_nodes_in_group(&"role_sandbags")
	var hit := blue_unit.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(5.0, 0.6, 10.0), Vector3(-3.0, 0.6, 10.0), 1))
	check("a client applies the events: the unit wears the Sapper's prop, the wall stands once (an id counts once) and stops a ray, the spot is on its board",
		R.is_role(blue_unit, &"sapper") and role_script("role_wear").prop_of(blue_unit) != null and walls.size() == 1 and not hit.is_empty() and role_script("spot_board").noticed(red_unit, 0),
		"role %s, %d walls, ray %s" % [R.of(blue_unit).id if R.of(blue_unit) else "-", walls.size(), not hit.is_empty()])
	var pick: PackedByteArray = net.pick_packet(2)
	var seats := [blue_unit]
	var pbuf := NetProtocol.reader(pick)
	pbuf.get_u8()
	net.on_pick(seats, 0, pbuf)
	check("PICK (client -> server): the seat's next life is the picked role, and a human's seat stops picking for itself",
		pick[0] == net.PICK and R.state(blue_unit).next_role.id == &"cook" and not R.state(blue_unit).auto_pick)
	await free_all([floor_body, lookout, enemy, blue_unit, red_unit] + walls)

# ---- D20: each role's body and weapons (GAME_DESIGN 5, "A job and a home range") ---------------------------------

## At spawn and respawn a unit takes its role's health (full), its pace on the ground, its main weapon (where the file
## exists; else the gun it has stays) and the Pug Pistol; online the client derives max health from the role id.
func check_body() -> void:
	var C := role_script("role_combat")
	if not check("D20: the roles and the RoleCombat table are there", R != null and C != null):
		return
	var ground := stage_floor()
	var unit := lone_character(BaseCharacter.Team.BLUE, Vector3(0.0, 0.05, 0.0))
	await frames(2)
	var default_main: String = unit.weapons[0].stats.display_name
	var shown := [0.0, 0.0]
	unit.health_component.health_changed.connect(func(hp: float, top: float) -> void: shown.assign([hp, top]))
	var health_ok := true
	var seen := {}
	for id: StringName in [&"boarder", &"lookout", &"cook", &"sapper"]:
		var want: float = C.of(id).health
		give(unit, id)
		var h := unit.health_component
		seen[id] = "%.0f/%.0f, HUD %.0f/%.0f" % [h.current_hp, h.max_hp, shown[0], shown[1]]
		health_ok = health_ok and h.max_hp == want and h.current_hp == want and shown == [want, want]
	check("D20 health: a unit given a role has that role's health, full, and the HUD hears it (Boarder 125, Lookout 80, Cook 100, Sapper 110)",
		health_ok, str(seen))

	var speeds := {}
	var move_ok := true
	for id: StringName in R.ORDER:
		give(unit, id)
		place(unit, Vector3(0.0, 0.05, 0.0))
		for i in 40:
			await physics_frame
			unit.step_movement(Vector3(0.0, 0.0, -BaseCharacter.RUN_SPEED), 1.0 / 60.0)
		var v := Vector2(unit.velocity.x, unit.velocity.z).length()
		speeds[id] = snappedf(v, 0.01)
		move_ok = move_ok and absf(v - BaseCharacter.RUN_SPEED * float(C.of(id).move)) < 0.05
	check("D20 moves: on flat ground a unit runs at its role's share of 6.5 m/s (Boarder +10 %, Sapper -10 %, the others 6.5)", move_ok, str(speeds))

	give(unit, &"lookout")
	var state: Node = R.state(unit)
	var h := unit.health_component
	state.next_role = R.def(&"boarder")
	h.take_damage(1000.0, false, null)
	h.reset()
	unit.reset_for_respawn()
	var as_boarder := [h.current_hp, h.max_hp, pace(unit)]
	state.next_role = R.def(&"lookout")
	h.take_damage(1000.0, false, null)
	h.reset()
	unit.reset_for_respawn()
	var as_lookout := [h.current_hp, h.max_hp, pace(unit)]
	check("D20 respawn: a Lookout back as a Boarder has 125 of 125 and the Boarder's pace; back as a Lookout, 80 of 80 and 1.0",
		as_boarder == [125.0, 125.0, 1.1] and as_lookout == [80.0, 80.0, 1.0], "%s, %s" % [str(as_boarder), str(as_lookout)])

	var pistol: Resource = C.weapon_or_null(C.PUG_PISTOL)
	var arms_ok := true
	var worn := {}
	for id: StringName in R.ORDER:
		give(unit, id)
		var main: Resource = C.weapon_or_null(C.of(id).primary)
		var want_main: String = main.display_name if main else default_main
		worn[id] = "%s + %s" % [unit.weapons[0].stats.display_name, unit.weapons[1].stats.display_name]
		arms_ok = arms_ok and unit.weapons[0].stats.display_name == want_main and unit.weapons[1].stats.display_name == pistol.display_name
	check("D20 weapons: each role carries its main weapon where the file exists (else the gun it has stays) and the Pug Pistol", arms_ok, str(worn))
	var body := role_script("role_body")
	if check("D20 weapons: the role body (scripts/roles/role_body.gd) puts them on", body != null):
		var w: WeaponBase = unit.weapons[0]
		w.current_ammo = 1
		body.arm(unit, {"primary": C.PUG_PISTOL, "sidearm": C.PUG_PISTOL})
		var stand_in := [w.stats.display_name, w.current_ammo, w.stats.magazine_size]
		give(unit, &"cook")
		check("D20 weapons: a main weapon that exists goes in the main slot, loaded (a stand-in row: the pistol as main); a role change puts the Cook's Pepperbox back",
			stand_in == [pistol.display_name, pistol.magazine_size, pistol.magazine_size] and w.stats.display_name == C.weapon_or_null(C.PEPPERBOX).display_name and w.stats != pistol,
			"%s, then %s" % [str(stand_in), w.stats.display_name])

	var net := role_script("role_net")
	give(unit, &"cook")
	h.take_damage(40.0, false, null)
	net.on_event({0: unit}, {"type": net.EV_ROLE, "unit": 0, "role": R.ORDER.find(&"boarder")})
	check("D20 online: the client derives max health from the role id it receives (a hurt Cook told it is a Boarder: 60 of 125, the server's hp follows)",
		h.max_hp == 125.0 and h.current_hp == 60.0, "%.0f/%.0f" % [h.current_hp, h.max_hp])
	await free_all([unit, ground])

# ---- D20 gate 6: bots keep their home range (GAME_DESIGN 5) -----------------------------------------------------
## A fight: one shooter on one target, no gap of this many seconds between its shots. Its distance is the median of
## its shots' flat distances to the target.
const FIGHT_GAP: float = 3.0
## Fights a role needs before its median counts. If a correct build has 65 % of a role's fights on the inner side of
## a bound, its median of 40 fights falls outside with P(Bin(40, 0.65) < 20) = 1.6 % a bound, about 3 % for both:
## under the 5 % of LANES. The real share is printed (inner_share) so a thin margin shows before it flips.
const RANGE_MIN_FIGHTS: int = 40
## Main's ruling D-10 (the hunter version: "the knife is half the role"): the share of the Corsair's KOs by the knife
## Floor 0.15 (2026-12-03; old floor 0.25): "floor re-based after the reaction gate; old 25 % measured instant stabs". The
## old 26 % included stabs that skipped the bot's reaction time (136dce9 gates the hunt on it, a fairness fix); the gated
## Corsair measures 17.2 % +/- 0.5 at HUNT 26 (120 seeds a map, GitHub run 47092027847). The ceiling stays 0.70.
const CORSAIR_KNIFE_SHARE := Vector2(0.15, 0.70)
const CORSAIR_KNIFE_FLOOR_OLD := 0.25

func _median(values: Array) -> float:
	var sorted := values.duplicate()
	sorted.sort()
	return percentile(sorted, 0.5)

func check_range() -> void:
	var C := role_script("role_combat")
	if not check("D20 range: the combat table exists (scripts/roles/role_combat.gd)", C != null and R != null):
		return
	var seeds: int = arg("range_seeds", 2)
	var seconds: float = arg("range_sim", 150.0)
	var seed_base: int = arg("range_base", 500)
	if float(arg("hunt", 0.0)) > 0.0:
		DeadeyeBot.HUNT_WITHIN_M = float(arg("hunt", 0.0)) # a sweep: the Corsair's hunt range of this run
	var fights := {}
	for id: StringName in R.ORDER:
		fights[id] = []
	var by_map := {}
	var KN: GDScript = load("res://scripts/roles/kit/knife.gd") if ResourceLoader.exists("res://scripts/roles/kit/knife.gd") else null
	var corsair := {"stabs": 0, "knife": 0, "gun": 0}
	for map_id in MapRegistry.ids():
		MapRegistry.select(map_id)
		var map_fights := {}
		for id: StringName in R.ORDER:
			map_fights[id] = []
		for rng_seed in range(1, seeds + 1):
			await boot(seed_base + rng_seed)
			await replace_player_with_bot()
			var open := {} # shooter -> its fight now: {target, role, t, d}
			var on_shot := func(_blazing: bool, unit: BaseCharacter) -> void:
				var brain := brain_of(unit)
				if brain == null or not is_instance_valid(brain.current_target):
					return
				var to := brain.current_target.global_position - unit.global_position
				var role: StringName = R.of(unit).id
				var now := Engine.get_physics_frames() / 60.0
				var f: Dictionary = open.get(unit, {})
				if f.is_empty() or f.target != brain.current_target or f.role != role or now - f.t > FIGHT_GAP:
					if not f.is_empty():
						map_fights[f.role].append(_median(f.d))
					f = {"target": brain.current_target, "role": role, "d": []}
					open[unit] = f
				f.t = now
				f.d.append(Vector2(to.x, to.z).length())
			for unit in characters():
				for w: WeaponBase in unit.weapons:
					w.shot_fired.connect(on_shot.bind(unit))
			# the Corsair's knife half (main's rulings D-10, D-19): a stab that hit, and whose KO it was
			var just_stabbed := func(unit: BaseCharacter) -> bool: return KN != null and KN.carries(unit) and KN.ready_in(unit) >= KN.COOLDOWN_S - 0.0005
			for unit in characters():
				unit.enemy_hit.connect(func(_h: bool) -> void:
					if just_stabbed.call(unit):
						corsair.stabs += 1)
			gm.unit_killed.connect(func(_v: BaseCharacter, killer: BaseCharacter, _hs: bool) -> void:
				if killer != null and is_instance_valid(killer) and R.of(killer) != null and R.of(killer).id == &"lookout":
					corsair["knife" if just_stabbed.call(killer) else "gun"] += 1)
			var t := 0.0
			while t < seconds and not gm.is_game_over:
				await sim_seconds(1.0)
				t += 1.0
			for f: Dictionary in open.values():
				map_fights[f.role].append(_median(f.d))
			await unboot()
		var meds := {}
		for id: StringName in R.ORDER:
			fights[id].append_array(map_fights[id])
			meds[id] = "%.1f (%d)" % [_median(map_fights[id]), map_fights[id].size()]
		by_map[map_id] = meds
	MapRegistry.reset()
	var ok := true
	var out := {}
	var corsair_said := "; no knife (scripts/roles/kit/knife.gd)"
	for id: StringName in R.ORDER:
		var home: Vector2 = C.of(id).home
		var list: Array = fights[id]
		var med := _median(list)
		var inner := 0
		for d: float in list:
			inner += 1 if d >= home.x and d <= home.y else 0
		metric("range_median_" + str(id), med)
		ok = ok and list.size() >= RANGE_MIN_FIGHTS and med >= home.x and med <= home.y
		if id == &"lookout": # the Corsair (D-19): his gun fights keep the far band AND the knife is half the role
			var share: float = corsair.knife / maxf(1.0, corsair.knife + corsair.gun)
			metric("corsair_knife_ko_share", share)
			ok = ok and share >= CORSAIR_KNIFE_SHARE.x and share <= CORSAIR_KNIFE_SHARE.y
			corsair_said = "; the Corsair's KOs: knife %d, gun %d (knife %.0f %%, want %.0f-%.0f %%), %d stabs hit" % [corsair.knife, corsair.gun, 100.0 * share, 100.0 * CORSAIR_KNIFE_SHARE.x, 100.0 * CORSAIR_KNIFE_SHARE.y, corsair.stabs]
		out[id] = "%.1f m in %.0f-%.0f, %d fights, %.0f %% inside" % [med, home.x, home.y, list.size(), 100.0 * inner / maxf(1.0, list.size())]
	check("D20 gate 6: in %d seeded matches a map (%.0f s each) each role's median gun fight distance lies inside its home band, %d fights a role or more; the Corsair's knife makes %.0f-%.0f %% of his KOs (D-10, D-19, D-21; bar change: floor was %.0f %%, now %.0f %%)" % [seeds, seconds, RANGE_MIN_FIGHTS, 100.0 * CORSAIR_KNIFE_SHARE.x, 100.0 * CORSAIR_KNIFE_SHARE.y, 100.0 * CORSAIR_KNIFE_FLOOR_OLD, 100.0 * CORSAIR_KNIFE_SHARE.x],
		ok, "%s%s; by map: %s" % [str(out), corsair_said, str(by_map)])
