extends "res://tests/lib/test_case.gd"
# The mood pixel bar (lane portrait; 2026-11-26): a mood must read from the corner of the eye, so for every pair of
# moods of one commander at least SHARE of the portrait's pixels differ by more than DIFF (main's bar: the mean absolute
# RGB difference over 24 of 255), in a still frame with the mouth shut, at phone size (1560 x 720). A headless engine draws nothing: run it in a headless
# mutter, as tools/snapshot_portrait.gd:
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1560x720 --wayland-display mood-diff -- \
#     sh -c 'env -u WAYLAND_DISPLAY timeout 600 godot --display-driver x11 --fullscreen --path . \
#       --script tools/portrait_mood_diff.gd -- out=/abs/dir'
#
# Output: PAIR lines, RESULT min share per commander, and <out>/still_<commander>_<mood>.png (the portrait's pixels).

const MOODS := ["smug", "furious", "plotting", "panicking", "proud", "sulking"]
const SHARE: float = 0.15
const DIFF: float = 24.0 / 255.0
const STILL_T: float = 1.0

func run() -> void:
	timeout_sec = 600.0
	var out := str(arg("out", ProjectSettings.globalize_path("user://portrait_diff")))
	DirAccess.make_dir_recursive_absolute(out)
	var cs := load("res://scripts/commander_voice/commander_voice.gd")
	cs.set("voice_override", "character")
	await boot(4)
	await freeze_ai()
	await sim_seconds(0.5)
	var voice := main_node.get_node("CommanderVoice")
	var card: Control = voice.get("card")
	var slot: Control = card.get("portrait")
	var puppet := slot.get_node("CommanderPuppet") as Control
	for who: String in ["puddifoot", "rook"]:
		var shots := {}
		for mood: String in MOODS:
			card.set_process(true)
			card.set("queue", [])
			card.set("current", {})
			card.call("enqueue", {"id": "diff", "team": 0 if who == "puddifoot" else 1, "commander": who, "intercepted": who == "rook",
				"announcer": false, "text": "Steady now, steady.", "audio_s": 30.0, "priority": 2, "deed": ""})
			await frames(3)
			slot.call("show_speaker", who, 0 if who == "puddifoot" else 1, mood)
			card.set_process(false) # the card holds still; the puppet is posed by hand
			puppet.call("stop_speaking")
			if puppet.has_method("pose_still"):
				puppet.call("pose_still", STILL_T)
			else: # the build before pose_still: stop its clocks the same way
				puppet.set_process(false)
				puppet.set("_clock", STILL_T)
				puppet.set("blinking", false)
				for g: Node in puppet.get_children():
					if g is Control:
						g.set_process(false)
						g.set("t", STILL_T)
						(g as Control).queue_redraw()
				puppet.queue_redraw()
			await frames(4)
			await RenderingServer.frame_post_draw
			var img := root.get_texture().get_image()
			var k := Vector2(img.get_width(), img.get_height()) / root.get_visible_rect().size
			var r := puppet.get_global_rect()
			var px := Rect2i(Vector2i(r.position * k), Vector2i(r.size * k)).intersection(Rect2i(0, 0, img.get_width(), img.get_height()))
			var shot := img.get_region(px)
			shot.convert(Image.FORMAT_RGB8)
			shot.save_png(out.path_join("still_%s_%s.png" % [who, mood]))
			shots[mood] = shot
			print("STILL %s %s mouth=%d rect=%s" % [who, mood, int(puppet.get("mouth")), str(px)])
		var worst := 1.0
		var worst_pair := ""
		for i in MOODS.size():
			for j in range(i + 1, MOODS.size()):
				var share := _differ(shots[MOODS[i]], shots[MOODS[j]])
				print("PAIR %s %s-%s %.3f" % [who, MOODS[i], MOODS[j], share])
				if share < worst:
					worst = share
					worst_pair = "%s-%s" % [MOODS[i], MOODS[j]]
		print("RESULT %s min pair share %.3f (%s)" % [who, worst, worst_pair])
		metric("mood_min_pair_share_" + who, worst)
		check("%s: every pair of moods differs in >= %d %% of the portrait's pixels by a mean RGB step > 24 (min %.1f %%, %s)" % [who, int(SHARE * 100.0), worst * 100.0, worst_pair],
			worst >= SHARE)
	card.set_process(true)
	await unboot()

## The share of pixels whose mean absolute channel difference is over DIFF
func _differ(a: Image, b: Image) -> float:
	var w := mini(a.get_width(), b.get_width())
	var h := mini(a.get_height(), b.get_height())
	var n := 0
	for y in h:
		for x in w:
			var ca := a.get_pixel(x, y)
			var cb := b.get_pixel(x, y)
			if (absf(ca.r - cb.r) + absf(ca.g - cb.g) + absf(ca.b - cb.b)) / 3.0 > DIFF:
				n += 1
	return float(n) / float(maxi(w * h, 1))
