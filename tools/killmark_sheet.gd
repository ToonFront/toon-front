extends "res://tests/lib/test_case.gd"
# Frames for the kill confirm's LOOK sheet (lane killmark): a body hit, a headshot, a kill and a killing headshot,
# each through the HUD's own handlers, with a foe in the sights. A headless engine draws nothing: run it in a headless
# mutter (as tools/snapshot_portrait.gd), once for each screen:
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1920x1080 --wayland-display killmark-shots -- \
#     sh -c 'env -u WAYLAND_DISPLAY timeout 600 godot --display-driver x11 --fullscreen --fixed-fps 60 --path . \
#       --script tools/killmark_sheet.gd -- out=/abs/dir tag=desktop touch=0'
#   (the phone: --virtual-monitor 360x640, tag=portrait touch=1)
#
# --fixed-fps 60 makes each frame 1/60 s of game time, so "5 frames after the kill" is the same instant on any machine.
# Output: <out>/<tag>_<state>_before.png (one frame before the event) and <out>/<tag>_<state>.png (the event at its
# shot frame). tools/killmark_sheet.py builds the sheet from them and measures the markers on the pixels.

# state -> frames between the event and the shot. A body X is at full strength for 0.06 s and a head X for 0.11 s;
# the kill ring pops for 0.12 s and then holds to 0.6 s. "kill_early" is the kill alone at the killing headshot's
# instant: the sheet script compares the two to see how much of the ring the head X hides.
const STATES := {"hit": 3, "headshot": 5, "kill_early": 5, "kill": 18, "kill_headshot": 5}
const ORDER := ["hit", "headshot", "kill_early", "kill", "kill_headshot"]
const GAP_SECONDS: float = 7.0 # between two states: both markers are gone and the last kill's feed row has left

func run() -> void:
	timeout_sec = 600.0
	var out := str(arg("out", ProjectSettings.globalize_path("user://killmark_sheet")))
	var tag := str(arg("tag", "shot"))
	DirAccess.make_dir_recursive_absolute(out)
	await boot(4)
	await freeze_ai()
	var p := player()
	var foe: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	var ahead := -p.global_transform.basis.z
	ahead.y = 0.0
	var spot := p.global_position + ahead.normalized() * float(arg("range", 9.0))
	place(foe, spot, yaw_towards(spot, p.global_position))
	await sim_seconds(0.5)
	aim_at(p, body_point(foe))
	if str(arg("touch", "0")) == "1":
		var touch := main_node.get_node_or_null("TouchControls") as TouchControls
		if touch:
			touch._activate()
	var hud: HUD = main_node.get_node("HUD")
	# The world stands still from the frame before the event to the shot (the tree is paused; the two markers and
	# their tweens run on), so the only pixels that change are the markers and the feed row. Without it the foe's
	# idle sway moved its red outline a few px from the crosshair, and the sheet script took it for a part of the X.
	hud.kill_marker.process_mode = Node.PROCESS_MODE_ALWAYS
	hud.hit_marker.process_mode = Node.PROCESS_MODE_ALWAYS
	var size := root.get_visible_rect().size
	var window := root.get_texture().get_size()
	print("WINDOW %dx%d canvas %dx%d" % [window.x, window.y, size.x, size.y])
	for state: String in ORDER:
		await sim_seconds(GAP_SECONDS)
		aim_at(p, body_point(foe))
		root.get_tree().paused = true
		await frames(3)
		await _shot(out.path_join("%s_%s_before.png" % [tag, state]))
		match state:
			"hit":
				hud.show_hit_marker(false)
			"headshot":
				hud.show_hit_marker(true)
			"kill", "kill_early":
				hud.show_hit_marker(false) # the killing shot is a hit too: the game shows both
				hud.call("_on_unit_killed", foe, p, false)
			"kill_headshot":
				hud.show_hit_marker(true)
				hud.call("_on_unit_killed", foe, p, true)
		await frames(int(STATES[state]))
		await _shot(out.path_join("%s_%s.png" % [tag, state]))
		root.get_tree().paused = false
		print("TILE %s_%s frames=%d kill a=%.2f scale=%.2f shown=%d  hit a=%.2f scale=%.2f head=%s" % [tag, state, int(STATES[state]),
			hud.kill_marker.modulate.a, hud.kill_marker.scale.x, hud.kill_marker.shown, hud.hit_marker.modulate.a, hud.hit_marker.scale.x, str(hud.hit_marker.is_headshot)])
	check("killmark sheet frames taken", true)
	await unboot()

func _shot(path: String) -> void:
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(path)
