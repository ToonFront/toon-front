extends SceneTree
# Screenshots of the squad orders, from the real match (needs a window: run it inside a headless mutter, as
# tools/snapshot.gd says):
#
#   godot --display-driver x11 --path . --script tools/snapshot_orders.gd -- out=/abs/dir
#
# orders_wheel.png    the wheel open, the pointer on Defend
# orders_defend.png   six seconds after Defend: the HUD line, the minimap ring on the flag, the squad at the flag
# orders_touch.png    the thumbs' layout with the ORD button

var _out := ""

func _initialize() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.split("=", true, 1)
		if kv.size() == 2:
			args[kv[0]] = kv[1]
	GameSettings.config_path = "" # a probe never reads or writes the player's settings
	_out = args.get("out", "user://")
	DirAccess.make_dir_recursive_absolute(_out)
	_run()

func _boot() -> Node:
	for child in root.get_children():
		if child.name == "Main":
			child.queue_free()
	paused = false
	await _frames(2)
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	await _frames(3)
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	return main

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _player() -> Player:
	for c in get_nodes_in_group("characters"):
		if c is Player:
			return c
	return null

func _save(name: String) -> void:
	await RenderingServer.frame_post_draw
	var path := "%s/%s.png" % [_out, name]
	root.get_texture().get_image().save_png(path)
	print("SHOT ", path)

func _run() -> void:
	await process_frame
	var main := await _boot()
	var p := _player()
	p.force_mouse_focus = true
	await _frames(240) # the squad leaves the camp
	var command := main.get_node("SquadCommand") as SquadCommand
	command.wheel.open()
	command.wheel.point(OrderWheel.segment_direction(OrderWheel.Choice.DEFEND) * OrderWheel.REACH)
	await _frames(10)
	await _save("orders_wheel")
	command.wheel.release()
	await _frames(360)
	await _save("orders_defend")

	TouchControls.force_on = true
	await _boot()
	await _frames(40)
	await _save("orders_touch")
	TouchControls.force_on = false
	quit(0)
