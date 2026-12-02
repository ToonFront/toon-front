extends "res://tests/lib/test_case.gd"
# Frames for the death screen's LOOK sheet (lane playui, item 1): each phase of a real death on a busy screen.
# Run it as tools/juice_sheet.gd says (mutter headless on a real GPU; the virtual monitor sets the
# size: 1920x1080 and 1366x768). It runs on the base too: the "before" tiles.

const Busy := preload("res://tests/lib/death_busy.gd")

var out := ""
var tag := ""

func run() -> void:
	timeout_sec = 900.0
	out = str(arg("out", ProjectSettings.globalize_path("user://death_sheet")))
	tag = str(arg("tag", "shot"))
	DirAccess.make_dir_recursive_absolute(out)
	print("WINDOW %s canvas %s" % [root.get_texture().get_size(), root.get_visible_rect().size])
	await _death("killcam", "")
	await _death("skip", "")
	await _death("fall", "")
	await _death("skip", "beginner")
	await _death("skip", "escort")
	await _death("skip", "siege")
	for room in ["escort", "siege"]: # ruling P4: the banners of a living player
		var d := await Busy.start(self, room, 4)
		Busy.busy(self, d.p, d.foe)
		await frames(8)
		await _shot(room + "_0_alive")
		await Busy.stop(self)
	check("death sheet frames taken", true)

func _death(kind: String, room: String) -> void:
	var d := await Busy.start(self, room, 4)
	var p: Player = d.p
	var foe: BaseCharacter = d.foe
	Busy.busy(self, p, foe)
	await frames(2)
	p.health_component.take_damage(1000.0, false, foe if kind != "fall" else null, body_point(p))
	var killcam: Killcam = Busy.killcam(self)
	var t := 0.0
	var last := ""
	var since_skip := -1.0
	var name := room if room != "" else kind
	while p.health_component.is_dead and t < 14.0:
		await frames(1)
		t += TICK
		if since_skip >= 0.0:
			since_skip += TICK
		if kind == "skip" and killcam and killcam.active:
			killcam.finish(true)
			since_skip = 0.0
			Busy.busy(self, p, foe)
			Busy.ko(self, p, 1)
		var shot := ""
		if kind == "killcam" and killcam and killcam.active and t > 2.2: shot = "1_killcam"
		elif kind == "killcam" and t > 1.0 and t < 1.2 and killcam and killcam.active:
			Busy.safety(self, foe)
		elif kind == "killcam" and t > 3.0 and killcam and not killcam.active: shot = "2_after"
		elif kind == "skip" and room == "" and since_skip > 0.35 and since_skip < 0.5: shot = "1_at_skip"
		elif kind == "fall" and t > 0.35 and t < 0.5: shot = "1_at_once"
		elif room == "siege" and t > 2.0: shot = "2_down"
		elif gm.respawn_time_left(p) < 2.2 and gm.respawn_time_left(p) > 1.9 and kind != "killcam": shot = "3_waiting"
		if shot != "" and shot != last:
			last = shot
			if shot == "3_waiting":
				Busy.busy(self, p, foe)
				await frames(6)
			await _shot("%s_%s" % [name, shot])
	await Busy.stop(self)

func _shot(state: String) -> void:
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out.path_join("%s_%s.png" % [tag, state]))
	print("shot ", state)
