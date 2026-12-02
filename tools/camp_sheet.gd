extends "res://tests/lib/test_case.gd"
# Frames for the LOOK sheet of the role change in the camp (lane playui, item 3): the hint in the camp, the open row,
# the row with a moved mark, the frame after the pick (and 0.5 s later, with the wait in the hint), the same spot one
# step outside the camp. By the keys. Run it as tools/death_sheet.gd (mutter headless, the monitor sets the size).

var out := ""
var p: Player

func run() -> void:
	timeout_sec = 240.0
	out = str(arg("out", ProjectSettings.globalize_path("user://camp_sheet")))
	DirAccess.make_dir_recursive_absolute(out)
	print("WINDOW %s canvas %s" % [root.get_texture().get_size(), root.get_visible_rect().size])
	MatchModes.reset()
	MapRegistry.reset()
	await boot(5)
	p = player()
	await sim_seconds(1.0)
	await freeze_ai()
	p.set_physics_process(true)
	p.force_mouse_focus = true
	await sim_seconds(12.0) # the match's opening lines are gone
	var radius: float = MapRegistry.active().camp_radius
	await _stand(radius - 0.5)
	await _shot("1_hint")
	await _press(&"role_menu")
	await frames(6)
	await _shot("2_open")
	await _press(&"move_right")
	await frames(4)
	await _shot("3_marked")
	await _press(&"role_menu")
	await _shot("4_after")
	await sim_seconds(0.5)
	await _shot("5_after_half_second")
	await sim_seconds(3.0)
	await _stand(radius - 0.5)
	await _stand(radius + 0.5)
	await _press(&"role_menu") # nothing opens
	await _shot("6_outside")
	await unboot()

func _stand(metres: float) -> void:
	var c: Vector3 = gm.base_position(p.team)
	place(p, c + Vector3(-signf(c.x) * metres, 0.3, 0.0), rad_to_deg(gm.get_spawn_yaw(p.team)))
	await sim_seconds(0.5)

func _press(action: StringName) -> void:
	for down: bool in [true, false]:
		var e := (InputMap.action_get_events(action).filter(func(x: InputEvent) -> bool: return x is InputEventKey)[0] as InputEventKey).duplicate() as InputEventKey
		if e.keycode == KEY_NONE:
			e.keycode = e.physical_keycode
		e.pressed = down
		Input.parse_input_event(e)
		await frames(2)

func _shot(label: String) -> void:
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("%s/%s.png" % [out, label])
	print("SHOT %s role %s at %.1f m" % [label, Roles.of(p).id, Vector2(p.global_position.x - gm.base_position(p.team).x, p.global_position.z - gm.base_position(p.team).z).length()])
