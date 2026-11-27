extends SceneTree
# Contact image of the aim pitch (feature aimpitch): a bot (blue) and a net client's puppet (red) seen from the side, each
# role holding its main at -30, 0 and +30 deg of aim (UnitState.META_PITCH, the value the brain and the snapshot set).
# A headless engine draws nothing: run it inside a headless mutter, as tools/snapshot_hero_arms.gd says:
#
#   godot --display-driver x11 --path . --fullscreen --script tools/snapshot_aim_pitch.gd -- out=/abs/dir [tile=300]
#
# Output: <out>/aim_pitch_contact.png, one row per body (bot, puppet), a column per role and pitch, each tile labelled
# "<body> <role> <pitch>". A TILE line per tile prints the barrel's pitch (-Z of the drawn gun, degrees).

const ROLE_BODY := "res://scripts/roles/role_body.gd"
const ROLE_COMBAT := "res://scripts/roles/role_combat.gd"
const SPOT := Vector3(-20.0, 0.0, 27.0)
const PITCHES: Array[float] = [-30.0, 0.0, 30.0]

var _out := ""
var _tile := 300

func _initialize() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.split("=", true, 1)
		if kv.size() == 2:
			args[kv[0]] = kv[1]
	GameSettings.config_path = "" # a probe never reads or writes the player's settings
	_out = args.get("out", "user://")
	_tile = int(args.get("tile", "300"))
	DirAccess.make_dir_recursive_absolute(_out)
	_run()

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _run() -> void:
	await process_frame
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	await _frames(40)
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var hud: Node = main.get_node_or_null("HUD")
	if hud:
		hud.visible = false
	var rb: Script = load(ROLE_BODY)
	var rc: Script = load(ROLE_COMBAT)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.fov = 40.0
	var layer := CanvasLayer.new()
	root.add_child(layer)
	var label := Label.new()
	label.add_theme_font_size_override("font_size", 30)
	label.add_theme_color_override("font_color", Color.WHITE)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 8)
	layer.add_child(label)

	var tiles: Array[Image] = []
	var columns := 0
	for team: int in [BaseCharacter.Team.BLUE, BaseCharacter.Team.RED]:
		var u: BaseCharacter = null
		for c in get_nodes_in_group("characters"):
			if c.team == team and not c is Player and c.ride == null and c.visual and c.visual.holds_weapon():
				u = c
				break
		if u == null:
			push_error("no %d unit on foot holds a weapon" % team)
			quit(1)
			return
		var body := "bot" if team == BaseCharacter.Team.BLUE else "puppet"
		if body == "puppet":
			UnitState.make_puppet(u)
		for c in get_nodes_in_group("characters"):
			c.visible = c == u
			var brain: Node = c.get_node_or_null("BotBrain")
			if brain:
				brain.set_physics_process(false) # the meta below is what the brain would set; the brain does not move it
		columns = rc.TABLE.size() * PITCHES.size()
		for role: StringName in rc.TABLE:
			rb.apply(u, role)
			await _frames(2)
			u.switch_weapon(0)
			for p: float in PITCHES:
				u.set_meta(UnitState.META_PITCH, deg_to_rad(p))
				u.global_position = SPOT
				u.rotation.y = deg_to_rad(-90.0) # facing +X; its right side (the gun hand) faces +Z, the camera
				u.set("velocity", Vector3.ZERO)
				cam.global_position = SPOT + Vector3(0.9, 1.2, 3.6)
				cam.look_at(SPOT + Vector3(0.6, 1.1, 0.0))
				cam.make_current()
				var size := root.get_visible_rect().size
				var side := int(minf(size.x, size.y) * 0.9)
				var crop := Rect2i(int((size.x - side) / 2.0), int((size.y - side) / 2.0), side, side)
				label.text = "%s %s %+.0f" % [body, role, p]
				label.position = Vector2(crop.position) + Vector2(16, 10)
				await _frames(45)
				await RenderingServer.frame_post_draw
				var image := root.get_texture().get_image().get_region(crop)
				image.resize(_tile, _tile, Image.INTERPOLATE_LANCZOS)
				tiles.append(image)
				var w := u.current_weapon
				var barrel := rad_to_deg(asin(clampf((-w.global_basis.z).normalized().y, -1.0, 1.0))) if w else NAN
				print("TILE %s %s %+.0f barrel=%.1f" % [body, role, p, barrel])
	var sheet := Image.create(_tile * columns, _tile * (tiles.size() / columns), false, tiles[0].get_format())
	for i in tiles.size():
		sheet.blit_rect(tiles[i], Rect2i(0, 0, _tile, _tile), Vector2i((i % columns) * _tile, (i / columns) * _tile))
	var path := "%s/aim_pitch_contact.png" % _out
	sheet.save_png(path)
	print("SHOT ", path)
	quit(0)
