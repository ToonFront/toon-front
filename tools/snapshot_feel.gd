extends SceneTree
# Screenshots of the feel pass, from the real match (a headless engine draws nothing, so this needs a window: run it
# inside a headless mutter, as tools/snapshot.gd says):
#
#   godot --display-driver x11 --path . --script tools/snapshot_feel.gd -- out=/abs/dir [shots=minimap,touch,consent,flinch,share]
#
# minimap   the HUD in a fight, and the minimap enlarged (<out>/feel_minimap.png, feel_minimap_zoom.png)
# touch     the thumbs' layout with the minimap moved clear of the pause button (feel_touch.png)
# consent   the statistics question, with a statistics host set for this run only (feel_consent.png)
# flinch    a Trooper at rest and at the peak of a pistol hit, side by side (feel_flinch.png)
# share     the 1200 x 630 picture for the web page's link preview (feel_share.png; tools/web/share.jpg is it as a JPEG)
# cost      what the minimap adds to a frame: the hill view measured with it shown and hidden, three times each,
#           alternating (RENDER tag=cost config=minimap_on / minimap_off)
# Each shot also prints RENDER lines like tools/snapshot.gd.

const ALL := "minimap,cost,touch,consent,flinch,share"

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
	_run(String(args.get("shots", ALL)).split(","))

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

func _units(team: int, player_too: bool = false) -> Array:
	return get_nodes_in_group("characters").filter(func(c): return c.team == team and (player_too or not c is Player))

func _player() -> Player:
	for c in get_nodes_in_group("characters"):
		if c is Player:
			return c
	return null

func _park(unit: Node3D, pos: Vector3, yaw_deg: float) -> void:
	var brain: Node = unit.get_node_or_null("BotBrain")
	if brain:
		brain.set_physics_process(false)
	unit.global_position = pos
	unit.rotation.y = deg_to_rad(yaw_deg)
	unit.set("velocity", Vector3.ZERO)

func _image() -> Image:
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()

func _save(image: Image, name: String) -> void:
	var path := "%s/%s.png" % [_out, name]
	image.save_png(path)
	print("SHOT ", path)

func _render_line(tag: String) -> void:
	await _frames(30)
	print("RENDER tag=%s draw_calls=%d primitives=%d fps=%.0f" % [tag, int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)), Performance.get_monitor(Performance.TIME_FPS)])

func _run(shots: PackedStringArray) -> void:
	await process_frame
	if "minimap" in shots:
		var main := await _boot()
		var p := _player()
		p.force_mouse_focus = true
		await _frames(60)
		p.global_position = Vector3(-38.0, 0.1, -12.0)
		p.rotation.y = deg_to_rad(-90.0)
		var foe: BaseCharacter = _units(1)[0]
		_park(foe, Vector3(-20.0, 0.1, -12.0), 90.0)
		foe.current_weapon.reset_state()
		foe.fire_weapon(foe.global_position + Vector3(0, 1.2, 0), Vector3.LEFT)
		await _render_line("minimap")
		var shot := await _image()
		_save(shot, "feel_minimap")
		var mm: Control = main.get_node("HUD/Minimap")
		var area := Rect2i(mm.get_global_rect().grow(4.0))
		var zoom := shot.get_region(area)
		zoom.resize(zoom.get_width() * 3, zoom.get_height() * 3, Image.INTERPOLATE_NEAREST)
		_save(zoom, "feel_minimap_zoom")

	if "cost" in shots:
		var main := await _boot()
		var p := _player()
		p.force_mouse_focus = true
		await _frames(60)
		p.global_position = Vector3(-6.0, 3.9, 2.0)
		p.rotation.y = deg_to_rad(-90.0)
		p.camera_pivot.rotation.x = deg_to_rad(-6.0)
		var mm: Control = main.get_node("HUD/Minimap")
		var vp := root.get_viewport_rid()
		RenderingServer.viewport_set_measure_render_time(vp, true)
		for round_no in 3:
			for shown: bool in [true, false]:
				mm.visible = shown
				await _frames(20)
				var cpu := 0.0
				var gpu := 0.0
				for i in 120:
					await process_frame
					cpu += RenderingServer.viewport_get_measured_render_time_cpu(vp) + RenderingServer.get_frame_setup_time_cpu()
					gpu += RenderingServer.viewport_get_measured_render_time_gpu(vp)
				print("RENDER tag=cost config=%s cpu_ms=%.2f gpu_ms=%.2f draw_calls=%d primitives=%d" % ["minimap_on" if shown else "minimap_off", cpu / 120.0, gpu / 120.0,
					int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)), int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))])
		mm.visible = true

	if "touch" in shots:
		TouchControls.force_on = true
		await _boot()
		await _frames(30)
		_save(await _image(), "feel_touch")
		TouchControls.force_on = false

	if "consent" in shots:
		ProjectSettings.set_setting(TelemetryService.HOST_SETTING, "https://statistics.invalid") # this run only, never saved
		ProjectSettings.set_setting(TelemetryService.KEY_SETTING, "phc_preview")
		FeelSettings.reset()
		await _boot()
		await _frames(40)
		_save(await _image(), "feel_consent")
		ProjectSettings.set_setting(TelemetryService.HOST_SETTING, "")
		ProjectSettings.set_setting(TelemetryService.KEY_SETTING, "")

	if "flinch" in shots:
		var main := await _boot()
		await _frames(20)
		var hud: CanvasLayer = main.get_node("HUD")
		hud.visible = false
		var unit: BaseCharacter = _units(0)[0]
		var foe: BaseCharacter = _units(1)[0]
		_park(unit, Vector3(-20.0, 0.0, 27.0), -90.0) # facing east, the camera on its left
		_park(foe, Vector3(-12.0, 0.0, 27.0), 90.0)
		foe.visible = false
		var cam := Camera3D.new()
		root.add_child(cam)
		cam.fov = 40.0
		cam.global_position = Vector3(-20.0, 1.2, 23.2)
		cam.look_at(Vector3(-20.0, 1.05, 27.0))
		cam.make_current()
		await _frames(30)
		var rest := await _image()
		unit.health_component.take_damage(36.0, true, foe, unit.global_position + Vector3(0, 1.4, 0))
		await _frames(2)
		var hit := await _image()
		var w := rest.get_width()
		var h := rest.get_height()
		var pair := Image.create(w, h / 2, false, rest.get_format())
		var half := Rect2i(w / 4, h / 4, w / 2, h / 2)
		pair.blit_rect(rest, half, Vector2i(0, 0))
		pair.blit_rect(hit, half, Vector2i(w / 2, 0))
		_save(pair, "feel_flinch")
		cam.queue_free()

	if "share" in shots:
		# the framing used for tools/web/share.png is "share" (south grass, the hill and the lighthouse behind);
		# share_alt=1 also shoots two other framings to compare
		var framings := {"share": [Vector3(-12.0, 0.0, 24.0), Vector3(-3.0, 1.3, 3.5), Vector3(5.0, 1.5, -2.0)]}
		if "share_alt" in shots:
			framings["share_north"] = [Vector3(-16.0, 0.0, -16.0), Vector3(-3.2, 1.25, 3.6), Vector3(5.0, 1.35, 0.0)]
			framings["share_lane"] = [Vector3(-22.0, 0.0, -24.0), Vector3(-3.0, 1.2, -3.0), Vector3(5.0, 1.4, 1.0)]
		for framing: String in framings:
			await _share(framing, framings[framing][0], framings[framing][1], framings[framing][2])
	quit(0)

# Two Bluejackets fire on two Crimsons across open ground, seen over the first one's shoulder, with the title
func _share(tag: String, spot: Vector3, eye: Vector3, target: Vector3) -> void:
	var main := await _boot()
	await _frames(40)
	(main.get_node("HUD") as CanvasLayer).visible = false
	var mates := _units(0)
	var foes := _units(1)
	_park(mates[0], spot, -80.0)
	_park(mates[1], spot + Vector3(-1.6, 0.0, 2.2), -95.0)
	_park(foes[0], spot + Vector3(11.0, 0.0, -1.0), 100.0)
	_park(foes[1], spot + Vector3(13.5, 0.0, 2.8), 85.0)
	var p := _player()
	_park(p, spot + Vector3(-30.0, 0.0, 0.0), 0.0)
	for unit in mates + foes:
		unit.health_component.max_hp = 100000.0
		unit.health_component.reset()
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.fov = 48.0
	cam.global_position = spot + eye
	cam.look_at(spot + target)
	cam.make_current()
	var title := Label.new()
	title.text = "TOON FRONT"
	title.add_theme_font_size_override("font_size", 78)
	title.add_theme_color_override("font_color", Color(1.0, 0.97, 0.88))
	title.add_theme_color_override("font_outline_color", Color(0.05, 0.08, 0.16))
	title.add_theme_constant_override("outline_size", 18)
	title.position = Vector2(56, 70)
	var subtitle := Label.new()
	subtitle.text = "5 v 5 toon shooter by the sea  -  free, in the browser"
	subtitle.add_theme_font_size_override("font_size", 30)
	subtitle.add_theme_color_override("font_color", Color(1.0, 0.97, 0.88))
	subtitle.add_theme_color_override("font_outline_color", Color(0.05, 0.08, 0.16))
	subtitle.add_theme_constant_override("outline_size", 10)
	subtitle.position = Vector2(60, 168)
	var overlay := CanvasLayer.new()
	overlay.layer = 20
	overlay.add_child(title)
	overlay.add_child(subtitle)
	root.add_child(overlay)
	await _frames(20)
	for i in 9:
		for pair in [[mates[0], foes[0]], [mates[1], foes[1]], [foes[0], mates[0]]]:
			var from: BaseCharacter = pair[0]
			var to: BaseCharacter = pair[1]
			from.current_weapon.reset_state()
			var muzzle := from.global_position + Vector3(0, 1.3, 0)
			from.fire_weapon(muzzle, (to.global_position + Vector3(0, 1.1, 0) - muzzle).normalized())
		await _frames(2)
	await _render_line(tag)
	var image := await _image()
	var tall := roundi(image.get_width() * 630.0 / 1200.0)
	var crop := image.get_region(Rect2i(0, (image.get_height() - tall) / 2, image.get_width(), tall))
	crop.resize(1200, 630, Image.INTERPOLATE_LANCZOS)
	_save(crop, "feel_" + tag)
	overlay.queue_free()
	cam.queue_free()
