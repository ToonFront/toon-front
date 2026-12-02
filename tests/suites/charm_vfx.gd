extends "res://tests/lib/test_case.gd"
# Feature charm, step 6 part 2: the generated VFX sheets in the matching effects (design note 3, 2026-11-23).
#   1 the atlas: one file of at most 1024 px a side, a row of 8 sprites per effect (VfxSheets.ROWS), on the web budget
#   2 the frame cost per device class through a storm (16 shooters at 10 shots a second for 1.5 s, 4 kegs, 6 shots
#     into the sea): draw calls, transparent surfaces, particles, update time (budgets below)
#   3 the right effect in the right place: every shot flashes; black powder smokes, the peashooter does not; a keg
#     blasts and smokes; the sea splashes, a body never does
#   4 the hooks: a real weapon's shot_resolved and a real keg's burst make the sheet effects; sent packing wears the
#     starch and tea rows
#   5 the flash gate: 12 blasts and flashes 3 m in front of the camera (the sheets add no light and no overlay)
#   0 a match server draws nothing: a shot and a keg there make no VfxSheets node (run first, before any node exists)
# Found by its script path (duck-typed), so on a build without it every part FAILs.
# Budgets (GAME_DESIGN 14.1: about 400 draw calls on the web, 20 transparent surfaces a view on the low tier): the
# sheets may take 16 draw calls on a desktop (4 %) and 5 on the weak classes (25 % of the low tier's transparent
# surfaces, which every shot effect of the game shares; the jokes take 3 more).

const FlashProbe := preload("res://tests/lib/flash_probe.gd")
const VFX_PATH := "res://scripts/charm/vfx_sheets.gd"
const ATLAS_PATH := "res://assets/vfx/vfx_atlas.png"
const DRAW_BUDGET: Array[int] = [16, 5, 5, 5]
const PARTICLE_BUDGET: Array[int] = [80, 24, 24, 24]
const UPDATE_BUDGET_US: float = 200.0
const ATLAS_MAX_BYTES: int = 1536 * 1024
const PISTOL := "res://data/weapons/pug_pistol.tres"
const PEASHOOTER := "res://data/weapons/peashooter_smg.tres"

var VFX: GDScript = null

func run() -> void:
	timeout_sec = 420.0
	if not check("the VFX sheets exist (%s)" % VFX_PATH, ResourceLoader.exists(VFX_PATH)):
		return
	VFX = load(VFX_PATH)
	section_server()
	section_atlas()
	await section_frame_cost()
	await section_placement()
	await boot(3)
	freeze_ai()
	await frames(2)
	await section_hooks()
	await section_flash()

func fx() -> Node:
	return VFX.call("for_tree", self)

func used(effect: StringName) -> int:
	return int(fx().get("used").get(effect, 0))

## Ruling V13: the muzzles ToonFX played, and the muzzle pieces it draws now (a play that draws nothing is no flash)
func muzzles() -> int:
	var toon: Variant = CombatFX.for_tree(self).get("toon")
	return int(toon.get("used").get(&"muzzle", 0)) if toon else 0

func muzzle_layers() -> int:
	var toon: Variant = CombatFX.for_tree(self).get("toon")
	return toon.call("shown").filter(func(q: Variant) -> bool: return q.recipe == &"muzzle" and toon.call("size_of", q).x >= 0.002).size() if toon else 0

# ---- 0 a match server draws nothing ----------------------------------------------------------------------------

## Nobody watches a match server: its WeaponFX and kegs still fire the hooks, but they must make no node, no emitter
## and no burst there (CharmLayer makes no joke on a server either; net_session holds the server to 0.25 vCPU)
func section_server() -> void:
	var group: StringName = VFX.get_script_constant_map().get("GROUP", &"charm_vfx")
	var server := Node.new() # a match server is the process with a NetServer under the root (NetBoot.attach)
	server.name = "NetServer"
	root.add_child(server)
	VFX.call("on_shot", self, Vector3(0, 1.4, 0), Vector3(0, 1.0, -20.0), 1, load(PISTOL))
	VFX.call("on_keg", self, Vector3(0, 3.0, -10.0))
	var made := get_first_node_in_group(group)
	server.free()
	check("a match server makes no VFX: a pistol shot and a keg there leave no VfxSheets node", made == null, str(made))
	if made:
		made.free() # the other parts start from no node, as on a build with the guard

# ---- 1 the atlas --------------------------------------------------------------------------------------------

func section_atlas() -> void:
	var tex := load(ATLAS_PATH) as Texture2D if ResourceLoader.exists(ATLAS_PATH) else null
	var rows: Array = VFX.get_script_constant_map().get("ROWS", [])
	var cols: int = VFX.get_script_constant_map().get("COLS", 0)
	var bytes := FileAccess.get_file_as_bytes(ATLAS_PATH).size() if tex else 0
	check("one atlas of at most 1024 px a side and %d KB (%s)" % [ATLAS_MAX_BYTES / 1024, str(tex.get_size()) if tex else "missing"],
		tex != null and tex.get_width() <= 1024 and tex.get_height() <= 1024 and bytes <= ATLAS_MAX_BYTES, "%d B" % bytes)
	var want := [&"powder_smoke", &"starch_puff", &"tea_leaves", &"water_splash", &"keg_blast", &"muzzle_flash"]
	check("a row of 8 sprites for each of the six sheets (%s)" % str(rows),
		tex != null and cols == 8 and want.all(func(e: StringName) -> bool: return rows.has(e)) and tex.get_height() == rows.size() * tex.get_width() / cols)

# ---- 2 the frame cost per device class -------------------------------------------------------------------------

func section_frame_cost() -> void:
	var pistol := load(PISTOL)
	var sea: float = VFX.call("sea_level")
	for kind in DeviceClass.NAMES.size():
		DeviceClass.current = kind as DeviceClass.Kind
		var worst := {"draw": 0, "transparent": 0, "particles": 0}
		var update_us: Array = []
		for f in 90: # 1.5 s at 60 frames a second
			if f % 6 == 0: # each of 16 shooters fires 10 times a second
				for s in 16:
					var muzzle := Vector3(s * 2.0 - 16.0, 1.4, -5.0)
					VFX.call("on_shot", self, muzzle, muzzle + Vector3(0, -1.0, -20.0), 1, pistol)
			if f % 22 == 0:
				VFX.call("on_keg", self, Vector3(f * 0.2, 0.5, -12.0))
			if f % 15 == 0:
				VFX.call("on_shot", self, Vector3(0, 1.4, 0), Vector3(3.0, sea - 0.1, -30.0), 1, pistol)
			await process_frame
			var cost: Dictionary = fx().call("frame_cost")
			for key in worst:
				worst[key] = maxi(worst[key], int(cost[key]))
			if f > 0:
				update_us.append(float(cost.update_us))
		var name: String = DeviceClass.NAMES[kind]
		check("%s: the sheets draw %d draw calls at most (budget %d) through the storm" % [name, worst.draw, DRAW_BUDGET[kind]],
			worst.draw <= DRAW_BUDGET[kind] and worst.draw > 0)
		check("%s: %d transparent surfaces at most (budget %d)" % [name, worst.transparent, DRAW_BUDGET[kind]],
			worst.transparent <= DRAW_BUDGET[kind] and worst.transparent > 0)
		check("%s: %d particles alive at most (budget %d)" % [name, worst.particles, PARTICLE_BUDGET[kind]],
			worst.particles <= PARTICLE_BUDGET[kind] and worst.particles > 0)
		var avg := mean(update_us)
		metric("charm_vfx_update_us_%s" % name, avg)
		metric("charm_vfx_draw_%s" % name, worst.draw)
		metric("charm_vfx_particles_%s" % name, worst.particles)
		check("%s: the update takes %.0f us a frame on average (budget %.0f)" % [name, avg, UPDATE_BUDGET_US],
			not update_us.is_empty() and avg <= UPDATE_BUDGET_US)
	DeviceClass.current = DeviceClass.Kind.DESKTOP
	await frames(120) # every burst over

# ---- 3 the right effect in the right place ----------------------------------------------------------------------

func section_placement() -> void:
	var sea: float = VFX.call("sea_level")
	var before := {}
	for e in [&"muzzle_flash", &"powder_smoke", &"water_splash", &"keg_blast"]:
		before[e] = used(e)
	var plays := muzzles()
	var layers := [muzzle_layers()]
	VFX.call("on_shot", self, Vector3(0, 1.4, 0), Vector3(0, 1.0, -20.0), 1, load(PISTOL))
	layers.append(muzzle_layers())
	var pistol_ok: bool = muzzles() == plays + 1 and layers[1] > layers[0] and used(&"powder_smoke") == before[&"powder_smoke"] + 1
	VFX.call("on_shot", self, Vector3(0, 1.4, 0), Vector3(0, 1.0, -20.0), 1, load(PEASHOOTER))
	layers.append(muzzle_layers())
	check("every shot flashes (%d plays, layers drawn %s); a pistol shot smokes, a peashooter shot does not" % [muzzles() - plays, str(layers)],
		pistol_ok and muzzles() == plays + 2 and layers[2] > layers[1] and used(&"powder_smoke") == before[&"powder_smoke"] + 1)
	VFX.call("on_shot", self, Vector3(0, 1.4, 0), Vector3(0, sea - 0.2, -20.0), 2, load(PISTOL))
	var body_dry: bool = used(&"water_splash") == before[&"water_splash"]
	VFX.call("on_shot", self, Vector3(0, 1.4, 0), Vector3(0, sea - 0.2, -20.0), 1, load(PISTOL))
	check("a shot into the sea splashes, a shot into a body never does (sea level %.2f m)" % sea,
		body_dry and used(&"water_splash") == before[&"water_splash"] + 1)
	VFX.call("on_keg", self, Vector3(0, sea + 3.0, -10.0))
	check("a keg blasts and smokes on land, without a splash",
		used(&"keg_blast") == before[&"keg_blast"] + 1 and used(&"powder_smoke") == before[&"powder_smoke"] + 4 and used(&"water_splash") == before[&"water_splash"] + 1)
	await frames(120)

# ---- 4 the hooks ----------------------------------------------------------------------------------------------

func section_hooks() -> void:
	var p := player()
	var weapon: Node = p.current_weapon if p else null
	var flashes := muzzles()
	var layers := muzzle_layers()
	if weapon:
		var from: Vector3 = p.global_position + Vector3.UP * 1.4
		weapon.emit_signal("shot_resolved", from, from - p.global_transform.basis.z * 20.0, Vector3.UP, 1, false)
	check("a real weapon's shot draws its muzzle flash (WeaponFX hook: %d play, layers drawn %d then %d)" % [muzzles() - flashes, layers, muzzle_layers()],
		weapon != null and muzzles() == flashes + 1 and muzzle_layers() > layers)
	var blasts := used(&"keg_blast")
	var keg: Node = load("res://scripts/arms/arms_keg.gd").new()
	keg.set("cosmetic", true)
	keg.set("to", p.global_position + Vector3(0, 0.2, -8.0) if p else Vector3.ZERO)
	root.add_child(keg)
	keg.call("_burst") # at once: the keg never flies on its own here
	check("a real keg's burst makes the sheet's keg blast (ArmsKeg hook)", used(&"keg_blast") == blasts + 1)
	var packing := get_first_node_in_group("sent_packing")
	var rows := {}
	if packing and p:
		var reds: Array = team_units(BaseCharacter.Team.RED)
		packing.call("send_packing", p) # a Marine: starch
		packing.call("send_packing", reds[0]) # a Smuggler: tea leaves
		for puff in packing.find_children("Puff*", "GPUParticles3D", true, false):
			var process := (puff as GPUParticles3D).process_material as ParticleProcessMaterial
			var m := ((puff as GPUParticles3D).draw_pass_1 as QuadMesh).material as StandardMaterial3D
			if m and m.particles_anim_h_frames == 8 and process:
				rows[int(round(process.anim_offset_min * m.particles_anim_h_frames * m.particles_anim_v_frames)) / 8] = true
	check("sent packing wears the starch and tea rows of the atlas (rows %s)" % str(rows.keys()), rows.has(1) and rows.has(2))

# ---- 5 the flash gate -----------------------------------------------------------------------------------------

func section_flash() -> void:
	var camera := root.get_camera_3d()
	var probe := FlashProbe.new()
	for i in 12:
		if camera:
			var at := camera.global_position - camera.global_transform.basis.z * 3.0
			VFX.call("on_keg", self, at)
			VFX.call("on_shot", self, at, at - camera.global_transform.basis.z * 10.0, 1, load(PISTOL))
		for f in 5:
			await process_frame
			probe.sample(self)
	var lights := fx().find_children("*", "Light3D", true, false).size() + fx().find_children("*", "CanvasItem", true, false).size()
	check("the flash gate: 12 blasts and flashes 3 m in front of the camera make %d flashes in a second at most (limit %d); the sheets add %d lights or overlays" % [probe.max_flashes_per_second(), FlashProbe.MAX_FLASHES, lights],
		camera != null and probe.max_flashes_per_second() <= FlashProbe.MAX_FLASHES and lights == 0, str(probe.loudest))
