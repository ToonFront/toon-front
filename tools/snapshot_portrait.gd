extends "res://tests/lib/test_case.gd"
# Portrait shots (lane portrait): the living portrait on the radio card, each commander in each of its 6 moods, plus
# one whole in-match frame with the crosshair. A headless engine draws nothing: run it in a headless mutter (as
# tools/snapshot_ownview.gd):
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1280x720 --wayland-display portrait-shots -- \
#     sh -c 'env -u WAYLAND_DISPLAY timeout 600 godot --display-driver x11 --fullscreen --path . \
#       --script tools/snapshot_portrait.gd -- out=/abs/dir tag=16x9 touch=0'
#
# Output: <out>/<tag>_<commander>_<mood>.png (the card and the portrait, cropped), <tag>_frame.png (the whole screen)

const MOODS := ["smug", "furious", "plotting", "panicking", "proud", "sulking"]
const LINES := {
	"smug": "Another hat in the water. I did tell them, didn't I?",
	"furious": "WHO let them take the pier? I am boiling, BOILING!",
	"plotting": "Quietly now. Round the back, by the nets. Tell nobody.",
	"panicking": "Bail out! Bail out! Every hand to the bath plug!",
	"proud": "Magnificent! A shot for the history books, that one!",
	"sulking": "Fine. Lose the flag. See if I care. I do not care.",
}

func run() -> void:
	timeout_sec = 600.0
	var out := str(arg("out", ProjectSettings.globalize_path("user://portrait")))
	var tag := str(arg("tag", "shot"))
	DirAccess.make_dir_recursive_absolute(out)
	var cs := load("res://scripts/commander_voice/commander_voice.gd")
	cs.set("voice_override", "character")
	await boot(4)
	await freeze_ai()
	await sim_seconds(0.5)
	if str(arg("touch", "0")) == "1":
		var touch := main_node.get_node_or_null("TouchControls") as TouchControls
		if touch:
			touch._activate()
	var voice := main_node.get_node("CommanderVoice")
	var card: Control = voice.get("card")
	var slot: Control = card.get("portrait")
	var puppet := slot.get_node("CommanderPuppet") as Control
	var size := root.get_visible_rect().size
	print("WINDOW %dx%d" % [size.x, size.y])
	for who: String in ["puddifoot", "rook"]:
		for mood: String in MOODS:
			card.set("queue", [])
			card.set("current", {})
			var text: String = LINES[mood]
			card.call("enqueue", {"id": "shot", "team": 0 if who == "puddifoot" else 1, "commander": who, "intercepted": who == "rook", "announcer": false,
				"text": text, "audio_s": GibberishVoice.seconds_for(text), "priority": 2, "deed": ""})
			await frames(3)
			slot.call("show_speaker", who, 0 if who == "puddifoot" else 1, mood)
			await frames(40) # the gag has popped in and plays; the mouth is mid-line
			await RenderingServer.frame_post_draw
			var img := root.get_texture().get_image()
			var rect := card.get_global_rect().merge(puppet.get_global_rect()).grow(12.0)
			var k := Vector2(img.get_width(), img.get_height()) / size
			var px := Rect2i(Vector2i(rect.position * k), Vector2i(rect.size * k)).intersection(Rect2i(0, 0, img.get_width(), img.get_height()))
			img.get_region(px).save_png(out.path_join("%s_%s_%s.png" % [tag, who, mood]))
			print("TILE %s_%s_%s mouth=%d puppet=%s" % [tag, who, mood, int(puppet.get("mouth")), str(puppet.get_global_rect())])
			if who == "puddifoot" and mood == "smug":
				root.get_texture().get_image().save_png(out.path_join("%s_frame.png" % tag))
	# One frame with a line playing and the scoreboard held open: the card must not draw over the sheet.
	card.set("queue", [])
	card.set("current", {})
	card.call("enqueue", {"id": "shot", "team": 0, "commander": "puddifoot", "intercepted": false, "announcer": false,
		"text": LINES["furious"], "audio_s": GibberishVoice.seconds_for(LINES["furious"]), "priority": 2, "deed": ""})
	await frames(3)
	Input.action_press("scoreboard")
	await frames(20)
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out.path_join("%s_scoreboard.png" % tag))
	print("TILE %s_scoreboard puppet_visible=%s" % [tag, str(puppet.is_visible_in_tree())])
	Input.action_release("scoreboard")
	check("portrait shots taken", true)
	await unboot()
