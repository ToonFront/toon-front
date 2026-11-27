extends "res://tests/lib/test_case.gd"
# The world kit in the engine: every wrapper scene in scenes/kit/ (model + colliders + toon look), the footprint
# that keeps the navmesh out of a closed building, and the dressed look-gate corner (scenes/dev/look_corner.tscn).

const KIT_DIR := "res://scenes/kit"
const MODEL_DIR := "res://assets/kit"
const UNIT_HEIGHT := 1.85 # a 1.80 m unit plus a hand's breadth: art above this cannot snag anybody
const SKIN := 0.05 # how far art may stand proud of its collider
const HERO_DIR := "res://scenes/hero_props"
## The hero props as delivered: height in metres (a wrapper's model must stand within 10 % of it)
const HERO_HEIGHT := {"rowboat": 1.00, "cannon": 1.25, "palm": 6.01, "rocks": 2.61, "ammo_store": 1.31, "anchor_pile": 1.89, "campfire": 1.61, "cargo_crane": 3.91,
	"fish_cart": 1.40, "fountain": 2.62, "lobster_traps": 1.50, "palm_pair": 5.01, "ruins": 3.50, "rum_wagon": 2.01, "sandbags": 1.20, "skull_rock": 6.01, "sloop": 4.51, "statue": 3.21,
	"watchtower": 6.52, "well": 2.60, "wreck": 2.61, "boulders": 2.20, "bushes": 1.60, "smuggler_ship": 9.03,
	"loot_pile": 1.31, "field_tent": 2.79, "market_stall": 2.80, "rock_arch": 4.52, "driftwood": 1.50}
## Small animals (scripts/wildlife.gd draws them): models without a wrapper, by design
const ANIMALS: Array[String] = ["gull", "gull_fly", "crab", "hen", "parrot", "fish"]
## Props whose model is delivered or queued and whose wrapper is still to come: listed out loud, not failed
const HERO_PENDING: Array[String] = []
const HERO_TRIANGLES := Vector2i(1500, 5000)

func names_in(dir: String, ext: String) -> Array:
	var out: Array = []
	var d := DirAccess.open(dir)
	if d:
		for f in d.get_files():
			if f.ends_with(ext):
				out.append(f.trim_suffix(ext))
	out.sort()
	return out

# The triangles of a navigation mesh inside a rectangle on the ground (x0..x1, z0..z1, any height), as an area
# sampled on a 0.1 m grid
func walkable_area(mesh: NavigationMesh, to_local: Transform3D, half: Vector2) -> float:
	var verts := mesh.get_vertices()
	var tris: Array = []
	for p in mesh.get_polygon_count():
		var idx := mesh.get_polygon(p)
		for i in range(1, idx.size() - 1):
			var a: Vector3 = to_local * verts[idx[0]]
			var b: Vector3 = to_local * verts[idx[i]]
			var c: Vector3 = to_local * verts[idx[i + 1]]
			tris.append([Vector2(a.x, a.z), Vector2(b.x, b.z), Vector2(c.x, c.z)])
	var cells := 0
	for ix in range(int(-half.x * 10.0), int(half.x * 10.0)):
		for iz in range(int(-half.y * 10.0), int(half.y * 10.0)):
			var at := Vector2(ix * 0.1 + 0.05, iz * 0.1 + 0.05)
			for t: Array in tris:
				if Geometry2D.point_is_inside_triangle(at, t[0], t[1], t[2]):
					cells += 1
					break
	return cells * 0.01

# Art that stands proud of its colliders, below head height: a point of the model counts when a 5 cm ball around it
# touches none of the piece's shapes. Returns {points, proud, gap (how far out the worst one is), worst}.
func proud_art(piece: Node3D) -> Dictionary:
	var space := root.get_world_3d().direct_space_state
	var probe := SphereShape3D.new()
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = probe
	query.collision_mask = 1
	var seen := {}
	var out := {"points": 0, "proud": 0, "gap": 0.0, "worst": Vector3.ZERO}
	for node in piece.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		for corner in mi.mesh.get_faces():
			var local: Vector3 = piece.global_transform.affine_inverse() * (mi.global_transform * corner)
			var key := Vector3i((local * 200.0).round())
			if seen.has(key) or local.y > UNIT_HEIGHT:
				continue
			seen[key] = true
			query.transform = Transform3D(Basis.IDENTITY, piece.global_transform * local)
			probe.radius = SKIN
			if space.intersect_shape(query, 1).is_empty():
				out["proud"] += 1
				while probe.radius < 2.0 and space.intersect_shape(query, 1).is_empty():
					probe.radius += 0.01 # how far out it is: grow the ball until it touches
				if probe.radius > out["gap"]:
					out["gap"] = probe.radius
					out["worst"] = local
	out["points"] = seen.size()
	return out

func run() -> void:
	# ---------- one wrapper scene per kit model ----------
	var models := names_in(MODEL_DIR, ".glb")
	var scenes := names_in(KIT_DIR, ".tscn")
	check("every kit model has a wrapper scene, and every wrapper a model", models == scenes and models.size() >= 16, "%d models, %d scenes; without a scene: %s" % [models.size(), scenes.size(),
		str(models.filter(func(n: String) -> bool: return not scenes.has(n)))])
	var pieces := {}
	var index := 0
	for piece_name: String in scenes:
		var packed := load("%s/%s.tscn" % [KIT_DIR, piece_name]) as PackedScene
		var piece := packed.instantiate() as KitPiece if packed else null
		if not check("kit %s: the scene loads as a KitPiece (a StaticBody3D on the environment layer)" % piece_name, piece != null and piece.collision_layer == 1):
			continue
		root.add_child(piece)
		piece.global_position = Vector3(200.0 * index, 0.0, 300.0) # each on its own, so a probe meets only its own colliders
		index += 1
		pieces[piece_name] = piece
	await frames(3)
	for piece_name: String in pieces:
		var piece: KitPiece = pieces[piece_name]
		var shapes := piece.find_children("*", "CollisionShape3D", true, false).filter(func(s: CollisionShape3D) -> bool: return s.shape != null)
		var meshes := piece.find_children("*", "MeshInstance3D", true, false)
		check("kit %s: at least one collision shape, and its model" % piece_name, shapes.size() >= 1 and meshes.size() >= 1, "%d shapes, %d meshes" % [shapes.size(), meshes.size()])
		var untoon := 0
		for node in meshes:
			var mi := node as MeshInstance3D
			for surface in mi.mesh.get_surface_count():
				var material := mi.get_active_material(surface) as ShaderMaterial
				if material == null or material.shader != ToonKit.TOON_SHADER or material.get_shader_parameter("albedo_tex") == null:
					untoon += 1
		var art := proud_art(piece)
		var proud: int = art["proud"]
		var worst: Vector3 = art["worst"]
		var worst_gap: float = art["gap"]
		var seen: int = art["points"]
		check("kit %s: every surface wears the toon material with the palette texture" % piece_name, untoon == 0, "%d surfaces do not" % untoon)
		check("kit %s: below head height (%.2f m) no art stands more than 5 cm proud of the colliders" % [piece_name, UNIT_HEIGHT], proud == 0,
			"%d of %d points; the worst is %.2f m out at %s" % [proud, seen, worst_gap, worst.snapped(Vector3.ONE * 0.01)])
		check("kit %s: a closed building carries its footprint, an open piece none" % piece_name, (piece.obstacle != null) == (piece_name in ["hut", "lighthouse", "bastion_wall", "bastion_tower", "warehouse", "fort_wall", "river_wall", "gate_tower", "fish_shop", "bell_tower", "net_shed", "fish_hall"])
			and (piece.obstacle == null or (piece.obstacle.affect_navigation_mesh and piece.obstacle.carve_navigation_mesh and piece.obstacle.height >= piece.footprint_height - 0.001)))
	# the measurement itself: a crate whose collider is 20 cm too small on every side must be caught
	if pieces.has("crate"):
		var crate: KitPiece = pieces["crate"]
		((crate.find_children("*", "CollisionShape3D", true, false)[0] as CollisionShape3D).shape as BoxShape3D).size = Vector3(1.1, 1.1, 1.1)
		await frames(3)
		var caught := proud_art(crate)
		check("the proud-art measurement catches a collider that is too small (a crate in a 1.1 m box)", caught["proud"] > 50 and caught["gap"] > 0.15, "%d points proud, the worst %.2f m out" % [caught["proud"], caught["gap"]])
	for piece_name: String in pieces:
		(pieces[piece_name] as Node).free()
	await frames(2)

	# ---------- the glow row: lit glass on the kit, never on a character or a weapon ----------
	var lamp := (load(KIT_DIR + "/lamp_post.tscn") as PackedScene).instantiate() as KitPiece
	root.add_child(lamp)
	lamp.global_position = Vector3(0.0, 0.0, 450.0)
	var soldier := lone_character(BaseCharacter.Team.BLUE, Vector3(10.0, 0.0, 450.0))
	soldier.remove_from_group("characters")
	await frames(3)
	var lamp_mesh := lamp.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
	var lamp_material := lamp_mesh.get_active_material(0) as ShaderMaterial
	var lit_faces := 0
	for uv in (lamp_mesh.mesh.surface_get_arrays(0)[Mesh.ARRAY_TEX_UV] as PackedVector2Array):
		lit_faces += int(uv.y < 0.5)
	var body_glow := []
	var body_paint := []
	for node in soldier.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		for surface in (mi.mesh.get_surface_count() if mi.mesh else 0):
			var material := mi.get_active_material(surface) as ShaderMaterial
			if material and material.shader == ToonKit.TOON_SHADER:
				body_glow.append(material.get_shader_parameter("palette_glow"))
				body_paint.append(material.get_shader_parameter("paint"))
	var lamp_glow: float = lamp_material.get_shader_parameter("palette_glow")
	check("a kit material has the palette glow on, and the lantern's glass sits in the glow row (UV.y < 0.5)", lamp_glow > 0.3 and lamp_glow <= 2.0 and lit_faces > 0, "palette_glow %.2f, %d glowing vertices" % [lamp_glow, lit_faces])
	check("a kit material carries the painted layer (paint > 0); a character's materials do not", float(lamp_material.get_shader_parameter("paint")) > 0.0
		and body_paint.all(func(g: Variant) -> bool: return g == null or float(g) == 0.0), "kit paint %.2f; character paint %s" % [float(lamp_material.get_shader_parameter("paint")), str(body_paint)])
	check("a character's and its weapons' materials have the palette glow off", body_glow.size() >= 3 and body_glow.all(func(g: Variant) -> bool: return g == null or float(g) == 0.0), "%d toon materials: %s" % [body_glow.size(), str(body_glow)])
	lamp.free()
	soldier.queue_free()

	# ---------- a hero prop: a textured model, its collider made from the mesh ----------
	# The hero props (assets/props/<name>/<name>.glb) are not made yet; a textured Kenney model stands in for the path.
	var hero_dirs := DirAccess.get_directories_at("res://assets/props") if DirAccess.dir_exists_absolute("res://assets/props") else PackedStringArray()
	var unwrapped := []
	var pending := []
	var wrapped: Array[String] = []
	for prop_name in hero_dirs:
		if ANIMALS.has(prop_name):
			continue
		if ResourceLoader.exists("res://scenes/hero_props/%s.tscn" % prop_name):
			wrapped.append(prop_name)
		elif HERO_PENDING.has(prop_name):
			pending.append(prop_name)
		elif FileAccess.file_exists("res://assets/props/%s/%s.glb" % [prop_name, prop_name]):
			unwrapped.append(prop_name)
	if not pending.is_empty():
		skip("hero props without a wrapper yet: load, collider, triangles, height, texture, proud art", "wrapper still to come for: %s" % ", ".join(pending))
	if hero_dirs.is_empty():
		skip("every hero prop in assets/props has a wrapper scene in scenes/hero_props", "no hero prop is installed yet (assets/props does not exist)")
	else:
		check("every hero prop in assets/props has a wrapper scene in scenes/hero_props", unwrapped.is_empty(), str(unwrapped))
	var hero_index := 0
	for prop_name in wrapped:
		var hero_scene := load("%s/%s.tscn" % [HERO_DIR, prop_name]) as PackedScene
		var hero := hero_scene.instantiate() as KitPiece if hero_scene else null
		if not check("hero %s: the wrapper loads as a KitPiece (a StaticBody3D on the environment layer)" % prop_name, hero != null and hero.collision_layer == 1):
			continue
		root.add_child(hero)
		hero.global_position = Vector3(200.0 * hero_index, 0.0, 800.0)
		hero_index += 1
		await frames(3)
		var hero_shapes := hero.find_children("*", "CollisionShape3D", true, false).filter(func(sh: CollisionShape3D) -> bool: return sh.shape != null)
		var hero_tris := 0
		var hero_box := AABB()
		var hero_first := true
		var hero_plain := 0
		var crest := Vector3(0.0, -INF, 0.0) # the highest point of the model
		var high_z := 0.0 # where the top tenth of the model lies, front (-Z) or back
		var high_n := 0
		var foot := Vector2.ZERO # the middle of the lowest 0.3 m
		var foot_lo := Vector2(INF, INF)
		var foot_hi := Vector2(-INF, -INF)
		var hero_points: Array[Vector3] = []
		for node in hero.find_children("*", "MeshInstance3D", true, false):
			var mi := node as MeshInstance3D
			var to_hero := hero.global_transform.affine_inverse() * mi.global_transform
			var part: AABB = to_hero * mi.get_aabb()
			hero_box = part if hero_first else hero_box.merge(part)
			hero_first = false
			var faces := mi.mesh.get_faces()
			hero_tris += faces.size() / 3
			for corner in faces:
				hero_points.append(to_hero * corner)
			for surface in mi.mesh.get_surface_count():
				var material := mi.get_active_material(surface) as ShaderMaterial
				if material == null or material.shader != ToonKit.TOON_SHADER or material.get_shader_parameter("albedo_tex") == null or float(material.get_shader_parameter("palette_glow")) != 0.0:
					hero_plain += 1
		for at in hero_points:
			if at.y > crest.y:
				crest = at
			if at.y > hero_box.end.y - hero_box.size.y * 0.1:
				high_z += at.z
				high_n += 1
			if at.y < 0.3:
				foot_lo = foot_lo.min(Vector2(at.x, at.z))
				foot_hi = foot_hi.max(Vector2(at.x, at.z))
		foot = (foot_lo + foot_hi) * 0.5
		check("hero %s: it has a collider" % prop_name, hero_shapes.size() >= 1, "%d shapes" % hero_shapes.size())
		between("hero %s: its mesh has 1,500 to 5,000 triangles" % prop_name, hero_tris, HERO_TRIANGLES.x, HERO_TRIANGLES.y, " triangles")
		if HERO_HEIGHT.has(prop_name):
			var want: float = HERO_HEIGHT[prop_name]
			between("hero %s: it stands within 10 %% of its delivered height (%.2f m), base on the ground" % [prop_name, want], hero_box.size.y, want * 0.9, want * 1.1, " m")
			# (the cargo crane's model stands on its legs' feet, 11 cm up: reported to the asset side, allowed here)
			check("hero %s: its base is at the wrapper's origin height" % prop_name, absf(hero_box.position.y) <= (0.12 if prop_name == "cargo_crane" else 0.03), "lowest point at y %.3f" % hero_box.position.y)
		else:
			check("hero %s: its delivered height is on record (HERO_HEIGHT in this suite)" % prop_name, false, "measured %.2f m" % hero_box.size.y)
		check("hero %s: the baked texture survives the toon restyle, and the kit's palette glow is off" % prop_name, hero_plain == 0, "%d surfaces without a textured toon material or with glow" % hero_plain)
		# the baked texture is pulled toward the kit's look: softened, and tinted per prop
		var hero_material := (hero.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D).get_active_material(0) as ShaderMaterial
		check("hero %s: its texture is softened toward the kit's look, and the wrapper's soften, saturation, gamma and tint reach the material" % prop_name,
			hero.texture_soften > 0.0 and is_equal_approx(float(hero_material.get_shader_parameter("tex_soften")), hero.texture_soften)
			and is_equal_approx(float(hero_material.get_shader_parameter("tex_saturation")), hero.texture_saturation) and is_equal_approx(float(hero_material.get_shader_parameter("albedo_gamma")), hero.texture_gamma)
			and (hero_material.get_shader_parameter("albedo") as Color).is_equal_approx(Color(hero.tint.r, hero.tint.g, hero.tint.b)),
			"soften %.2f, saturation %.2f, gamma %.2f, tint %s" % [hero.texture_soften, hero.texture_saturation, hero.texture_gamma, hero.tint])
		if prop_name == "cannon":
			# what the shader makes of the texture before light: tint * texture ^ gamma, averaged over the parts of the
			# texture the mesh uses (sampled at its vertices' UVs). As baked the cannon reads 0.167 (its barrel far less).
			var image := (hero_material.get_shader_parameter("albedo_tex") as Texture2D).get_image()
			if image.is_compressed():
				image.decompress()
			var cannon_mesh := hero.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
			var uvs: PackedVector2Array = cannon_mesh.mesh.surface_get_arrays(0)[Mesh.ARRAY_TEX_UV]
			var baked := 0.0
			var shown := 0.0
			for uv in uvs:
				var texel := image.get_pixel(clampi(int(fposmod(uv.x, 1.0) * image.get_width()), 0, image.get_width() - 1), clampi(int(fposmod(uv.y, 1.0) * image.get_height()), 0, image.get_height() - 1))
				baked += texel.get_luminance()
				shown += Color(hero.tint.r * pow(texel.r, hero.texture_gamma), hero.tint.g * pow(texel.g, hero.texture_gamma), hero.tint.b * pow(texel.b, hero.texture_gamma)).get_luminance()
			baked /= maxf(1.0, uvs.size())
			shown /= maxf(1.0, uvs.size())
			metric("cannon_albedo_luminance_baked", baked)
			metric("cannon_albedo_luminance_shown", shown)
			check("hero cannon: lifted from near-black to dark iron (mean albedo luminance at least 0.22, and above the baked texture's)", shown >= 0.22 and shown > baked, "baked %.3f, shown %.3f" % [baked, shown])
		var hero_art := proud_art(hero)
		check("hero %s: below head height no art stands more than 5 cm proud of the collider" % prop_name, hero_art["proud"] == 0 and hero_art["points"] > 20,
			"%d of %d points; the worst is %.2f m out at %s" % [hero_art["proud"], hero_art["points"], hero_art["gap"], (hero_art["worst"] as Vector3).snapped(Vector3.ONE * 0.01)])
		# a wrapper's front is its -Z, and each collider is the kind asked for
		if prop_name == "rowboat":
			check("hero rowboat: the bow (its stem post is the highest point) is at the front (-Z); one convex hull made from the mesh", crest.z < -1.0 and hero.collider_from == KitPiece.ColliderFrom.MODEL_HULL
				and hero_shapes.all(func(sh: CollisionShape3D) -> bool: return sh.shape is ConvexPolygonShape3D), "highest point at %s" % crest.snapped(Vector3.ONE * 0.01))
		elif prop_name == "cannon":
			check("hero cannon: the muzzle end (the barrel's high end) is at the front (-Z); one box around the model", high_n > 0 and high_z / high_n < -0.1 and hero.collider_from == KitPiece.ColliderFrom.MODEL_BOX
				and hero_shapes.size() == 1 and hero_shapes[0].shape is BoxShape3D, "the top tenth lies at z %.2f on average" % (high_z / maxf(1.0, high_n)))
		elif prop_name == "rocks":
			check("hero rocks: a convex hull made from the mesh", hero.collider_from == KitPiece.ColliderFrom.MODEL_HULL and hero_shapes.all(func(sh: CollisionShape3D) -> bool: return sh.shape is ConvexPolygonShape3D))
		elif prop_name == "palm":
			# the trunk only: nothing a shot or a unit can meet where the fronds are
			var space_now := root.get_world_3d().direct_space_state
			var crown_hits := 0
			for i in 24:
				var from := hero.global_position + Vector3(cos(TAU * i / 24.0) * 4.0, 3.4 + 0.1 * i, sin(TAU * i / 24.0) * 4.0)
				var to := hero.global_position + Vector3(-cos(TAU * i / 24.0) * 4.0, 3.4 + 0.1 * i, -sin(TAU * i / 24.0) * 4.0)
				crown_hits += int(not space_now.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, 1)).is_empty())
			var trunk_hit := space_now.intersect_ray(PhysicsRayQueryParameters3D.create(hero.global_position + Vector3(4.0, 1.0, 0.0), hero.global_position + Vector3(-4.0, 1.0, 0.0), 1))
			check("hero palm: the trunk has a collider and stands at the wrapper's origin; the crown has none (24 rays through it, 3.4 to 5.7 m up, meet nothing)",
				not trunk_hit.is_empty() and crown_hits == 0 and foot.length() <= 0.12 and hero_shapes.all(func(sh: CollisionShape3D) -> bool: return sh.shape is CylinderShape3D or sh.shape is CapsuleShape3D),
				"%d crown rays hit; the trunk's foot is %.2f m from the origin" % [crown_hits, foot.length()])
		hero.free()
	await frames(2)
	for mode: int in [KitPiece.ColliderFrom.MODEL_HULL, KitPiece.ColliderFrom.MODEL_BOX]:
		var prop := KitPiece.new()
		prop.palette_glow = 0.0
		prop.collider_from = mode
		var stand_in := (load("res://assets/models/blaster-repeater.glb") as PackedScene).instantiate() as Node3D
		stand_in.scale = Vector3.ONE * 3.0 # about the size of a rowing boat
		prop.add_child(stand_in)
		root.add_child(prop)
		prop.global_position = Vector3(30.0 + 20.0 * mode, 0.0, 450.0)
		await frames(3)
		var made := prop.find_children("*", "CollisionShape3D", true, false)
		var textured := 0
		var glowing := 0
		for node in prop.find_children("*", "MeshInstance3D", true, false):
			var material := (node as MeshInstance3D).get_active_material(0) as ShaderMaterial
			textured += int(material != null and material.shader == ToonKit.TOON_SHADER and material.get_shader_parameter("albedo_tex") != null)
			glowing += int(material != null and float(material.get_shader_parameter("palette_glow")) != 0.0)
		var art := proud_art(prop)
		check("a hero prop with a %s: the collider is made from the model, the model keeps its texture in the toon look, no palette glow, no art proud of the collider" % ("convex hull" if mode == KitPiece.ColliderFrom.MODEL_HULL else "box"),
			made.size() >= 1 and made.all(func(s: CollisionShape3D) -> bool: return s.shape != null) and textured >= 1 and glowing == 0 and art["proud"] == 0 and art["points"] > 20,
			"%d shapes, %d textured toon meshes, %d of %d points proud (worst %.2f m)" % [made.size(), textured, art["proud"], art["points"], art["gap"]])
		prop.free()
	await frames(2)

	# ---------- a closed building leaves no pocket in the navmesh ----------
	# The live map's own bake settings and bake call; the hut stands turned, as a map would place it.
	var cove := (load("res://scenes/environment/map_smugglers_cove.tscn") as PackedScene).instantiate()
	var settings := (cove.get_node("NavigationRegion3D") as NavigationRegion3D).navigation_mesh.duplicate() as NavigationMesh
	cove.free()
	# Two buildings, each baked with and without its footprint: the kit's hut, and a hall with a 4 m ceiling
	# (four walls and a flat roof), the shape that is known to leave a pocket: walkable floor inside, and a roof on top.
	var inside := {}
	for building: String in ["hut", "hall"]:
		for with_footprint: bool in [true, false]:
			var region := NavigationRegion3D.new()
			region.navigation_mesh = settings.duplicate() as NavigationMesh
			root.add_child(region)
			region.global_position = Vector3(0.0, 0.0, 600.0)
			var ground := StaticBody3D.new()
			var slab := CollisionShape3D.new()
			var slab_shape := BoxShape3D.new()
			slab_shape.size = Vector3(30.0, 1.0, 30.0)
			slab.shape = slab_shape
			ground.add_child(slab)
			ground.position = Vector3(0.0, -0.5, 0.0)
			region.add_child(ground)
			var piece: KitPiece = null
			if building == "hut":
				piece = (load(KIT_DIR + "/hut.tscn") as PackedScene).instantiate() as KitPiece
			else:
				piece = KitPiece.new()
				for wall: Array in [[Vector3(-2.85, 2.0, 0.0), Vector3(0.3, 4.0, 6.0)], [Vector3(2.85, 2.0, 0.0), Vector3(0.3, 4.0, 6.0)],
						[Vector3(0.0, 2.0, -2.85), Vector3(6.0, 4.0, 0.3)], [Vector3(0.0, 2.0, 2.85), Vector3(6.0, 4.0, 0.3)], [Vector3(0.0, 4.15, 0.0), Vector3(6.0, 0.3, 6.0)]]:
					var part := CollisionShape3D.new()
					var part_shape := BoxShape3D.new()
					part_shape.size = wall[1]
					part.shape = part_shape
					part.position = wall[0]
					piece.add_child(part)
				piece.footprint = PackedVector2Array([Vector2(-3, -3), Vector2(3, -3), Vector2(3, 3), Vector2(-3, 3)])
				piece.footprint_height = 5.0
			if not with_footprint:
				piece.footprint = PackedVector2Array()
			# turned, and one level down in the tree: as a map would place it
			var district := Node3D.new()
			region.add_child(district)
			piece.rotation.y = deg_to_rad(30.0)
			district.add_child(piece)
			await frames(3)
			region.bake_navigation_mesh(false)
			# (a navigation mesh's vertices are in its region's own space)
			inside[[building, with_footprint]] = walkable_area(region.navigation_mesh, piece.global_transform.affine_inverse() * region.global_transform, Vector2(2.9, 2.4) if building == "hut" else Vector2(2.9, 2.9))
			if with_footprint:
				check("the bake made a navmesh around the %s" % building, region.navigation_mesh.get_polygon_count() > 0, "%d polygons" % region.navigation_mesh.get_polygon_count())
			region.free()
			await frames(2)
	check("a baked region with a closed building (the hut) has no walkable ground inside its footprint, floor or roof", inside[["hut", true]] == 0.0,
		"%.2f m2 inside the hut; without its footprint %.2f m2" % [inside[["hut", true]], inside[["hut", false]]])
	check("a hall with a 4 m ceiling: the footprint removes the pocket and the walkable roof", inside[["hall", true]] == 0.0, "%.2f m2 inside the hall" % inside[["hall", true]])
	check("and the footprint is what does it: the same hall without one keeps them", inside[["hall", false]] > 5.0, "%.2f m2 without the footprint" % inside[["hall", false]])
	# a building that is not under the region hands its footprint over
	var far_region := NavigationRegion3D.new()
	root.add_child(far_region)
	var loose := (load(KIT_DIR + "/hut.tscn") as PackedScene).instantiate() as KitPiece
	root.add_child(loose)
	loose.global_position = Vector3(40.0, 0.0, 640.0)
	KitPiece.register_footprints(root, far_region)
	check("register_footprints moves a building's footprint under the region, where it stood", loose.obstacle.get_parent() == far_region and loose.obstacle.global_position.is_equal_approx(loose.global_position))
	loose.free()
	far_region.free()
	await frames(2)

	# ---------- the look-gate corner ----------
	var packed_corner := load("res://scenes/dev/look_corner.tscn") as PackedScene
	var corner: Node3D = packed_corner.instantiate() if packed_corner else null
	if not check("look_corner.tscn loads", corner != null):
		return
	root.add_child(corner)
	await sim_seconds(1.0)
	var space := root.get_world_3d().direct_space_state
	# the light is the game's own: the same sun, sky, fog and tone as Smuggler's Cove (its preset, applied at load)
	var live := Node3D.new()
	var live_sun := DirectionalLight3D.new()
	live.add_child(live_sun)
	var noon := MapRegistry.get_def(&"cove").light
	noon.apply(live_sun, null, null, null)
	var live_env := noon.environment
	var sun := corner.get_node("Sun") as DirectionalLight3D
	var env := (corner.get_node("WorldEnvironment") as WorldEnvironment).environment
	var differs := []
	for prop: String in ["light_color", "light_energy", "shadow_enabled", "directional_shadow_mode", "directional_shadow_max_distance", "shadow_bias", "shadow_normal_bias"]:
		if sun.get(prop) != live_sun.get(prop):
			differs.append("sun." + prop)
	for prop: String in ["background_mode", "ambient_light_source", "ambient_light_energy", "tonemap_mode", "tonemap_white", "glow_enabled", "glow_hdr_threshold", "fog_enabled", "fog_density",
			"fog_light_color", "fog_aerial_perspective", "adjustment_contrast", "adjustment_saturation", "ssao_enabled", "ssr_enabled", "sdfgi_enabled"]:
		if env.get(prop) != live_env.get(prop):
			differs.append("environment." + prop)
	for prop: String in ["sky_top_color", "sky_horizon_color", "ground_bottom_color", "sun_angle_max"]:
		if env.sky.sky_material.get(prop) != live_env.sky.sky_material.get(prop):
			differs.append("sky." + prop)
	check("the corner stands under the game's own sun, sky and fog (the live map's values), with no SSAO, SSR or SDFGI", differs.is_empty() and sun.transform.basis.is_equal_approx(live_sun.transform.basis)
		and not env.ssao_enabled and not env.ssr_enabled and not env.sdfgi_enabled, str(differs))
	live.free()
	var ground_material := (corner.get_node("Ground/MeshInstance3D") as MeshInstance3D).get_active_material(0) as ShaderMaterial
	var sea_material := (corner.get_node("Sea") as MeshInstance3D).get_active_material(0) as ShaderMaterial
	check("the ground wears the ground shader and the sea the sea shader, its glints pointing at the sun", ground_material != null and ground_material.shader.resource_path == "res://shaders/ground.gdshader"
		and sea_material != null and sea_material.shader.resource_path == "res://shaders/sea.gdshader" and (sea_material.get_shader_parameter("sun_dir") as Vector3).is_equal_approx(sun.global_transform.basis.z))

	# what it is dressed with
	var placed: Array = corner.find_children("*", "StaticBody3D", true, false).filter(func(n: Node) -> bool: return n is KitPiece)
	var count := {}
	for piece: KitPiece in placed:
		var kind: String = piece.scene_file_path.get_file().get_basename()
		count[kind] = count.get(kind, 0) + 1
	var wanted_kinds := ["quay_edge", "pier_section", "terrace_wall", "hut", "stall_blue", "stall_red", "lamp_post", "fence", "stone_steps", "crate", "barrel", "sack_pile", "low_wall"]
	check("the corner is dressed with every kind of piece asked for (and a flag pole)", wanted_kinds.all(func(k: String) -> bool: return count.has(k)) and (count.has("flag_pole_blue") or count.has("flag_pole_red")),
		"%d pieces: %s" % [placed.size(), str(count)])
	# the terrace is held by terrace walls (no mooring bollards up there): quay stones stand at the water only
	var dry_quay := placed.filter(func(piece: KitPiece) -> bool: return piece.scene_file_path.get_file().get_basename() == "quay_edge" and piece.global_position.y > 0.5)
	check("the terrace edge is terrace_wall pieces; quay stones stand only at the water", dry_quay.is_empty() and count.get("terrace_wall", 0) >= 8, "%d terrace walls, %d quay stones up on the terrace" % [count.get("terrace_wall", 0), dry_quay.size()])
	# four named places wait for the hero props (boat at the pier, cannon on the terrace edge, palm by the stalls, rocks at the waterline)
	var slots := corner.get_node_or_null("Slots")
	var slot_names := ["boat", "cannon", "palm", "rocks"]
	var cannon_looks: Vector3 = -(slots.get_node("cannon") as Node3D).global_transform.basis.z if slots and slots.get_node_or_null("cannon") else Vector3.ZERO
	check("four Marker3D slots wait for the hero props: boat (on the water by the pier), cannon (on the terrace, looking out to sea), palm, rocks",
		slots != null and slot_names.all(func(n: String) -> bool: return slots.get_node_or_null(n) is Marker3D) and (slots.get_node("boat") as Node3D).global_position.z > 35.0
		and absf((slots.get_node("cannon") as Node3D).global_position.y - 1.2) < 0.01 and cannon_looks.dot(Vector3.BACK) > 0.9, "the cannon looks to %s" % cannon_looks.snapped(Vector3.ONE * 0.1))
	# the hero props stand at their slots; the boat floats with its keel 0.3 m under the water, the rocks' flat base under it
	var at_slots := {}
	for piece: KitPiece in placed:
		if piece.scene_file_path.begins_with(HERO_DIR) and piece.get_parent() is Marker3D and piece.get_parent().get_parent() == slots and piece.transform.is_equal_approx(Transform3D.IDENTITY):
			at_slots[str(piece.get_parent().name)] = piece.scene_file_path.get_file().get_basename()
	var sea_y: float = (corner.get_node("Sea") as Node3D).global_position.y
	var boat_y: float = (slots.get_node("boat") as Node3D).global_position.y if slots else 99.0
	var rocks_y: float = (slots.get_node("rocks") as Node3D).global_position.y if slots else 99.0
	check("the four hero props stand at their slots: rowboat at boat, cannon at cannon, palm at palm, rocks at rocks", at_slots == {"boat": "rowboat", "cannon": "cannon", "palm": "palm", "rocks": "rocks"}, str(at_slots))
	check("the boat floats: its keel is 0.25 to 0.35 m under the sea's surface (its inside floor, 0.38 m up, stays dry), the rocks' base is under it and their top above the quay", sea_y - boat_y >= 0.25 and sea_y - boat_y <= 0.35 and rocks_y < sea_y - 0.2 and rocks_y + 2.61 > 0.5,
		"sea at %.2f, keel at %.2f, rocks from %.2f to %.2f" % [sea_y, boat_y, rocks_y, rocks_y + 2.61])
	# contact grounding: every piece that stands on ground has one soft blob under it, inside its own footprint;
	# a piece at or over the water, and the stairs, have none; all of them are one MultiMesh
	var holder := corner.get_node_or_null("ContactBlobs") as ContactBlobs
	var blobbed := 0
	var blob_wrong := []
	for piece: KitPiece in placed:
		var kind: String = piece.scene_file_path.get_file().get_basename()
		var on_ground: bool = not (kind in ["quay_edge", "pier_section", "stone_steps", "rowboat", "rocks"])
		if (piece.contact_blob != null) != on_ground:
			blob_wrong.append("%s: blob %s" % [piece.name, piece.contact_blob != null])
		elif piece.contact_blob != null:
			blobbed += 1
			var blob: Transform3D = piece.contact_blob
			var bounds := piece.collider_bounds().grow(0.01)
			var size := blob.basis.get_scale()
			if not bounds.has_point(Vector3(blob.origin.x, bounds.get_center().y, blob.origin.z)) or absf(blob.origin.y - ContactBlobs.LIFT) > 0.001 or size.x < bounds.size.x or size.z < bounds.size.z or size.x > bounds.size.x * 1.3 + 0.8:
				blob_wrong.append("%s: blob at %s size %s" % [piece.name, blob.origin.snapped(Vector3.ONE * 0.01), size.snapped(Vector3.ONE * 0.01)])
	check("every kit piece and hero prop that stands on ground has exactly one contact blob within its footprint, lifted 2 cm; the pier, quay stones, stairs, boat and rocks have none",
		blob_wrong.is_empty() and holder != null and holder.count() == blobbed and holder.multimesh.instance_count == blobbed and blobbed >= 40
		and corner.find_children("*", "MultiMeshInstance3D", true, false).size() == 1, "%d blobs in one MultiMesh; wrong: %s" % [blobbed, str(blob_wrong.slice(0, 5))])
	var unit_blobs := 0
	for unit in corner.get_node("Units").get_children():
		for node in (unit as BaseCharacter).visual.get_children():
			if node is MeshInstance3D and (node as MeshInstance3D).mesh is PlaneMesh and ((node as MeshInstance3D).mesh as PlaneMesh).material == ContactBlobs.material() and (node as Node3D).visible:
				unit_blobs += 1
	check("each unit has a contact blob under its feet (the same material)", unit_blobs == 2, "%d" % unit_blobs)
	# the painted ground: worn ground where units walk, a wet band at the shore, tufts at wall feet, soft variation
	check("the corner's ground is painted from numbers, not from positions in the shader: walk and tuft segments, a wet band, variation",
		int(ground_material.get_shader_parameter("walk_count")) >= 4 and int(ground_material.get_shader_parameter("tuft_count")) >= 3 and float(ground_material.get_shader_parameter("wet_width")) > 1.0
		and float(ground_material.get_shader_parameter("variation")) > 0.0, "%d walk segments, %d tuft segments, wet band %.1f m" % [ground_material.get_shader_parameter("walk_count"), ground_material.get_shader_parameter("tuft_count"), ground_material.get_shader_parameter("wet_width")])
	var code: String = ground_material.shader.code
	check("the painted layer is off unless a map switches it on: the shader's defaults are 0",
		code.contains("uniform int walk_count = 0;") and code.contains("uniform int tuft_count = 0;") and code.contains("uniform float wet_width = 0.0;") and code.contains("variation : hint_range(0.0, 1.0) = 0.0;")
		and code.contains("uniform float wet_level = -1000.0;"))
	# nothing floats and nothing is sunk: under each piece's origin there is ground, a quay cap or another piece.
	# (The quay stones and the pier are themselves the edge: below them is water.)
	var adrift := []
	var twins := []
	var spots := {}
	for piece: KitPiece in placed:
		var key := Vector3i((piece.global_position * 20.0).round())
		if spots.has(key):
			twins.append(str(piece.name))
		spots[key] = true
		if piece.scene_file_path.get_file().get_basename() in ["quay_edge", "pier_section", "rowboat", "rocks"]:
			continue # these stand at or in the water
		var from := piece.global_position + Vector3(0.0, 0.4, 0.0)
		var ray := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 1.5, 1)
		ray.exclude = [piece.get_rid()]
		var hit := space.intersect_ray(ray)
		if hit.is_empty() or absf((hit.position as Vector3).y - piece.global_position.y) > 0.03:
			adrift.append("%s %.2f m" % [piece.name, ((hit.position as Vector3).y - piece.global_position.y) if not hit.is_empty() else -9.99])
	check("nothing floats or is sunk: every piece stands within 3 cm of what is under it", adrift.is_empty(), str(adrift))
	check("no two pieces stand in the same spot (a doubled piece z-fights itself)", twins.is_empty(), str(twins))

	# a real height change: the terrace is 1.2 m above the square, and a unit runs up the stone steps to it
	var steps := corner.find_child("StoneSteps1", true, false) as Node3D
	var climber := lone_character(BaseCharacter.Team.BLUE, steps.global_position + Vector3(0.0, 0.1, 1.6))
	climber.remove_from_group("characters")
	await frames(3)
	for i in 15: # it settles on the square first
		climber.step_movement(Vector3.ZERO, TICK)
		await frames(1)
	var foot_y: float = climber.global_position.y
	for i in 150:
		climber.step_movement(Vector3.FORWARD * BaseCharacter.RUN_SPEED, TICK)
		await frames(1)
	check("a unit runs up the stone steps: from the square to the terrace, 1.2 m higher", absf(foot_y) < 0.05 and absf(climber.global_position.y - 1.2) < 0.05 and climber.is_on_floor() and climber.global_position.z < steps.global_position.z - 2.4,
		"from y %.2f to y %.2f, %.1f m past the top step" % [foot_y, climber.global_position.y, steps.global_position.z - 2.4 - climber.global_position.z])
	climber.queue_free()

	# the two units, for scale: on the ground, in idle, at a fight distance
	var pair := corner.get_node("Units").get_children()
	var standing := pair.size() == 2
	for unit: BaseCharacter in pair:
		standing = standing and unit.is_on_floor() and unit.visual.locomotion_state() == &"idle" and absf(unit.global_position.y) < 0.03
	var apart: float = (pair[0] as Node3D).global_position.distance_to((pair[1] as Node3D).global_position) if pair.size() == 2 else 0.0
	check("a Bluejacket and a Crimson stand in the corner in idle, 6 to 20 m apart", standing and (pair[0] as BaseCharacter).team != (pair[1] as BaseCharacter).team and apart >= 6.0 and apart <= 20.0, "%.1f m apart" % apart)

	# the three views the snapshot tool shoots
	var shots := corner.get_node("Shots")
	var eye := shots.get_node_or_null("corner_eye") as Camera3D
	var detail := shots.get_node_or_null("corner_detail") as Camera3D
	var blue: Node3D = pair[0] if (pair[0] as BaseCharacter).team == BaseCharacter.Team.BLUE else pair[1]
	# what the detail camera looks at, and from how far
	var subject := {}
	if detail:
		subject = space.intersect_ray(PhysicsRayQueryParameters3D.create(detail.global_position, detail.global_position - detail.global_transform.basis.z * 8.0, 1))
	var subject_kind: String = (subject["collider"] as Node).scene_file_path.get_file().get_basename() if not subject.is_empty() else "nothing"
	var subject_far: float = detail.global_position.distance_to(subject["position"]) if not subject.is_empty() else 0.0
	var behind: float = Vector2(eye.global_position.x - blue.global_position.x, eye.global_position.z - blue.global_position.z).length() if eye else 0.0
	check("three shots: corner_wide, corner_eye (eye height, third-person distance behind the Bluejacket), corner_detail (2 to 3 m from a piece of cover)",
		shots.get_node_or_null("corner_wide") is Camera3D and eye != null and detail != null and eye.global_position.y >= 1.5 and eye.global_position.y <= 1.9
		and behind >= 2.5 and behind <= 3.6 and subject_kind in ["crate", "barrel", "sack_pile", "low_wall"] and subject_far >= 2.0 and subject_far <= 3.0,
		"eye camera %.2f m up, %.1f m from the Bluejacket; detail camera looks at a %s %.1f m away" % [eye.global_position.y if eye else 0.0, behind, subject_kind, subject_far])

	# What it costs. A headless engine draws nothing, so this counts what is there: one draw call per mesh surface
	# and pass, one primitive per triangle and pass. The per-frame counters of a real window are printed by
	# tools/snapshot_corner.gd (RENDER lines), with and without the units.
	var surfaces := 0
	var world_tris := 0
	var unit_tris := 0
	var hero_world_tris := 0
	for node in corner.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null or not mi.is_visible_in_tree():
			continue
		surfaces += mi.mesh.get_surface_count()
		var tris: int = mi.mesh.get_faces().size() / 3
		if corner.get_node("Units").is_ancestor_of(mi):
			unit_tris += tris
		else:
			world_tris += tris
			if corner.get_node("Slots").is_ancestor_of(mi):
				hero_world_tris += tris
	metric("corner_hero_prop_triangles", hero_world_tris)
	metric("corner_mesh_surfaces", surfaces)
	metric("corner_world_triangles", world_tris)
	metric("corner_unit_triangles", unit_tris)
	check("the corner holds fewer than 250 mesh surfaces (one draw call each per pass)", surfaces < 250, "%d surfaces" % surfaces)
	# Two budgets: the kit and ground are the repeated world, the hero props are few and one of a kind (5,000 each at most).
	var kit_world_tris := world_tris - hero_world_tris
	check("the corner's kit and ground are under 150k triangles even drawn in four passes (main, depth, two sun cascades)", kit_world_tris * 4 < 150000, "%d triangles, x 4 = %d; the two units add %d" % [kit_world_tris, kit_world_tris * 4, unit_tris])
	check("the corner's hero props together are under 20k triangles", hero_world_tris < 20000, "%d triangles in the hero props" % hero_world_tris)
	corner.queue_free()
	await frames(3)
