extends "res://tests/lib/test_case.gd"
# Frames for the LOOK sheet of the commander puppet's ghost (lane fuse, item 11). Runs on the old tree and the head
# alike. A headless engine draws nothing: run it in a headless mutter, once per screen (as tools/calmhud_sheet.gd):
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1920x1080 --wayland-display fuse-shots -- \
#     sh -c 'env -u WAYLAND_DISPLAY timeout 600 godot --display-driver x11 --fullscreen --fixed-fps 60 --path . \
#       --script tools/fuse_ghost_sheet.gd -- out=/abs/dir tag=head_1920'
#
# Output: <out>/<tag>_under.png (the commander speaks, a foe stands behind the puppet) and <out>/<tag>_clear.png (the
# foe stepped aside 0.5 s later). tools/fuse_ghost_sheet.py lays them out.

func run() -> void:
	timeout_sec = 600.0
	var out := str(arg("out", ProjectSettings.globalize_path("user://fuse_ghost_sheet")))
	var tag := str(arg("tag", "shot"))
	DirAccess.make_dir_recursive_absolute(out)
	await boot(7)
	await sim_seconds(8.0)
	await freeze_ai()
	var p := player()
	var foe: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	var card := main_node.find_child("RadioCard", true, false) as RadioCard
	card.enqueue({"team": p.team, "announcer": false, "commander": CommanderCast.of_team(p.team), "intercepted": false,
		"priority": 2, "text": "Hold that flag, all of you!"})
	await frames(4)
	var cam := root.get_camera_3d()
	var rect := card.portrait.puppet.get_global_rect()
	var above := Rect2(rect.position, Vector2(rect.size.x, maxf(card.get_global_rect().position.y - rect.position.y, 1.0)))
	var spot := cam.project_position(above.get_center(), 16.0)
	place(foe, spot - Vector3(0.0, head_height(foe) * 0.5, 0.0), yaw_towards(spot, p.global_position))
	await frames(6)
	await _shot(out.path_join("%s_under.png" % tag))
	place(foe, cam.project_position(Vector2(root.get_visible_rect().size.x * 0.75, above.get_center().y), 16.0) - Vector3(0.0, head_height(foe) * 0.5, 0.0), 0.0)
	await sim_seconds(0.5)
	await _shot(out.path_join("%s_clear.png" % tag))
	check("fuse ghost sheet frames taken", true)
	await unboot()

func _shot(path: String) -> void:
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(path)
	print("SHOT %s" % path)
