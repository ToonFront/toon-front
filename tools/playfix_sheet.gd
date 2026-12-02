extends "res://tests/lib/test_case.gd"
# Frames for the LOOK sheet of lane playfix, item 2 (play-test 2 b): the Sapper with sandbags ready walking along the
# lane (F not held), then F held (the ghost wall shows where they land), then released (the wall stands, no ghost).
# The Cook the same. A headless engine draws nothing: run it as tools/juice_sheet.gd says (mutter headless, the virtual
# monitor sets the size: 1366x768). It runs on the base too: the "before" tiles.

const STRIP := Vector3(-25.0, 0.05, -26.0)

var out := ""
var tag := ""

func run() -> void:
	timeout_sec = 300.0
	out = str(arg("out", ProjectSettings.globalize_path("user://playfix_sheet")))
	tag = str(arg("tag", "shot"))
	DirAccess.make_dir_recursive_absolute(out)
	print("WINDOW %s canvas %s" % [root.get_texture().get_size(), root.get_visible_rect().size])
	MatchModes.reset()
	MapRegistry.reset()
	await boot(5)
	var p := player()
	await sim_seconds(1.0)
	await freeze_ai()
	p.set_physics_process(true)
	p.force_mouse_focus = true
	await sim_seconds(10.0) # the match's opening lines are gone
	var R: GDScript = load("res://scripts/roles/roles.gd")
	for id: StringName in [&"sapper", &"cook"]:
		var state: Node = R.assign(p, id)
		place(p, STRIP)
		var ahead := STRIP + Vector3(10.0, 0.5, 0.0)
		p.rotation.y = yaw_towards(STRIP, Vector3(ahead.x, STRIP.y, ahead.z))
		await frames(8)
		state.tool_cooldown = 0.0
		await aim_at(p, ahead)
		await sim_seconds(0.5)
		await _shot("%s_1_ready_F_not_held" % id)
		Input.action_press(&"role_tool")
		await sim_seconds(0.4)
		await _shot("%s_2_F_held" % id)
		Input.action_release(&"role_tool")
		await sim_seconds(0.6)
		await _shot("%s_3_F_released" % id)
	await unboot()

func _shot(label: String) -> void:
	await process_frame
	await process_frame
	var path := "%s/%s_%s.png" % [out, tag, label]
	root.get_texture().get_image().save_png(path)
	print("SHOT %s" % path)
