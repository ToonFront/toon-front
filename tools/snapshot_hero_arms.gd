extends SceneTree
# Contact image of the hero guns in the game: each D20 role on each skin holding its main, and each skin's pistol,
# from the real match (a headless engine draws nothing, so this needs a window: run it inside a headless mutter on a
# virtual monitor, with --fullscreen, as tools/clips/make_clips.sh does):
#
#   godot --display-driver x11 --path . --fullscreen --script tools/snapshot_hero_arms.gd -- out=/abs/dir [tile=440]
#
# Output: <out>/hero_arms_contact.png, one row per skin (blue, red), one column per role main and the pistol, each
# tile labelled "<skin> / <role> / <weapon>". A TILE line per tile names the model the gun wears.

const ROLE_BODY := "res://scripts/roles/role_body.gd"
const ROLE_COMBAT := "res://scripts/roles/role_combat.gd"
const SPOT := Vector3(-20.0, 0.0, 27.0)

var _out := ""
var _tile := 440

func _initialize() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.split("=", true, 1)
		if kv.size() == 2:
			args[kv[0]] = kv[1]
	GameSettings.config_path = "" # a probe never reads or writes the player's settings
	_out = args.get("out", "user://")
	_tile = int(args.get("tile", "440"))
	DirAccess.make_dir_recursive_absolute(_out)
	_run()

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _image() -> Image:
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()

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
	cam.fov = 36.0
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
			if c.team == team and not c is Player and c.visual and c.visual.holds_weapon() and c.weapons.size() >= 2:
				u = c
				break
		if u == null:
			push_error("no %d unit holds a weapon" % team)
			quit(1)
			return
		var skin := String(u.visual.skin.resource_path.get_file().get_basename()) if u.visual.skin else "?"
		var shots: Array = [] # [role, slot]
		for role: StringName in rc.TABLE:
			shots.append([role, 0])
		shots.append([rc.TABLE.keys()[0], 1])
		columns = shots.size()
		for shot: Array in shots:
			rb.apply(u, shot[0])
			await _frames(2)
			u.switch_weapon(shot[1])
			for c in get_nodes_in_group("characters"):
				c.visible = c == u
				var brain: Node = c.get_node_or_null("BotBrain")
				if brain:
					brain.set_physics_process(false)
			u.global_position = SPOT
			u.rotation.y = deg_to_rad(-90.0) # facing +X; its right side (the gun hand) faces +Z, the camera
			u.set("velocity", Vector3.ZERO)
			cam.global_position = SPOT + Vector3(1.3, 1.45, 3.1)
			cam.look_at(SPOT + Vector3(0.6, 1.15, 0.0)) # the guns point +X: the frame leads them
			cam.make_current()
			var w: Node = u.weapons[shot[1]]
			var id := String(rc.TABLE[shot[0]]["primary" if shot[1] == 0 else "sidearm"])
			var size := root.get_visible_rect().size
			var side := int(minf(size.x, size.y) * 0.9)
			var crop := Rect2i(int((size.x - side) / 2.0), int((size.y - side) / 2.0), side, side)
			label.text = "%s / %s / %s" % [skin, String(shot[0]) if shot[1] == 0 else "sidearm", id]
			label.position = Vector2(crop.position) + Vector2(16, 10)
			await _frames(45)
			var image := (await _image()).get_region(crop)
			image.resize(_tile, _tile, Image.INTERPOLATE_LANCZOS)
			tiles.append(image)
			var model: Node = w.get_node_or_null("Model")
			print("TILE %s %s %s model=%s" % [skin, shot[0], id, model.scene_file_path if model else "?"])
	var sheet := Image.create(_tile * columns, _tile * (tiles.size() / columns), false, tiles[0].get_format())
	for i in tiles.size():
		sheet.blit_rect(tiles[i], Rect2i(0, 0, _tile, _tile), Vector2i((i % columns) * _tile, (i / columns) * _tile))
	var path := "%s/hero_arms_contact.png" % _out
	sheet.save_png(path)
	print("SHOT ", path)
	quit(0)
