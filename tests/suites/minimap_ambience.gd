extends "res://tests/lib/test_case.gd"
# The minimap and the district ambience. Minimap: the map is read from the scene (MapReader), world points land on
# the right pixels and the picture's camera sees exactly the play area, the widget stays clear of the HUD and of
# every touch button on desktop, phone and tablet canvases, the map is rendered once and its viewport freed, mates
# always show and an enemy only for 2 s after it fires, and the pause menu switches it off. Ambience: each district
# is loudest at its flag and silent far from it, on the Ambience bus, paused when silent.

const CANVASES: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(1560, 720), Vector2i(1600, 720), Vector2i(960, 720), Vector2i(1280, 800), Vector2i(1024, 768)]

func layer_of(main: Node) -> FeelLayer:
	return main.get_node("FeelLayer") as FeelLayer

func run() -> void:
	# ---------- pure: mapping and placement ----------
	var area := Rect2(-80, -50, 160, 100)
	var widget := Vector2(200, 125)
	check("a world point lands on its pixel: the play area's corners on the widget's corners, its middle in the middle, north up",
		Minimap.to_widget(Vector3(-80, 0, -50), area, widget).is_equal_approx(Vector2.ZERO) and Minimap.to_widget(Vector3(80, 5, 50), area, widget).is_equal_approx(widget)
		and Minimap.to_widget(Vector3(0, 0, 0), area, widget).is_equal_approx(widget * 0.5) and Minimap.to_widget(Vector3(40, 0, -25), area, widget).is_equal_approx(Vector2(150, 31.25)))
	check("a point outside the play area stays on the widget's edge", Minimap.to_widget(Vector3(500, 0, -500), area, widget).is_equal_approx(Vector2(200, 0)))
	var free := Minimap.place(Vector2(1280, 720), 1.6, [])
	check("with nothing in the way the widget sits in the top left corner, as wide as the map is (aspect kept)", free.position == Vector2(Minimap.MARGIN, Minimap.MARGIN) and is_equal_approx(free.size.x / free.size.y, 1.6), str(free))
	var below := Minimap.place(Vector2(1280, 720), 1.6, [Rect2(10, 10, 80, 80)])
	var narrower := Minimap.place(Vector2(1280, 720), 1.6, [Rect2(190, 0, 500, 100)])
	check("a button in the corner pushes it down; a block to its right makes it narrower", below.position.y >= 90.0 + Minimap.GAP and narrower.end.x <= 190.0 - Minimap.GAP + 0.01 and narrower.size.x >= Minimap.MIN_WIDTH,
		"below %s, narrower %s" % [below, narrower])

	# the picture's camera sees exactly the play area
	var vp := SubViewport.new()
	vp.size = Minimap.picture_size(area)
	var cam := Minimap.capture_camera(area)
	vp.add_child(cam)
	root.add_child(vp)
	await frames(1)
	var nw := cam.unproject_position(Vector3(area.position.x, 0, area.position.y))
	var se := cam.unproject_position(Vector3(area.end.x, 0, area.end.y))
	var mid := cam.unproject_position(Vector3(area.get_center().x, 3, area.get_center().y))
	check("the picture's camera sees exactly the play area: its north-west corner on pixel (0, 0), south-east on the last pixel",
		nw.distance_to(Vector2.ZERO) < 1.0 and se.distance_to(Vector2(vp.size)) < 1.0 and mid.distance_to(Vector2(vp.size) * 0.5) < 1.0, "nw %s se %s mid %s, picture %s" % [nw, se, mid, vp.size])
	check("the picture is at most %d px on its long side" % Minimap.MAX_PICTURE_PX, maxi(Minimap.picture_size(Rect2(0, 0, 400, 300)).x, Minimap.picture_size(Rect2(0, 0, 400, 300)).y) <= Minimap.MAX_PICTURE_PX)
	vp.queue_free()

	# ---------- the match ----------
	await boot(23)
	var layer := layer_of(main_node)
	var mm := layer.minimap if layer else null
	if not check("the match has a minimap on its HUD", mm != null and mm.get_parent() == main_node.get_node("HUD") and mm.visible):
		return
	var layout := MapReader.read(main_node)
	var extent: Rect2 = layout["extent"]
	var flag_list: Array = layout["flags"]
	var all_in := true
	for f in flag_list:
		all_in = all_in and extent.has_point(Vector2(f.global_position.x, f.global_position.z))
	for b: Vector3 in (layout["bases"] as Dictionary).values():
		all_in = all_in and extent.has_point(Vector2(b.x, b.z))
	check("the map is read from the scene: its play area from the boundary walls, all flags and both camps inside it",
		layout["source"] == "boundary" and flag_list.size() == flags().size() and flag_list.size() >= 3 and all_in and extent.size.x > 50.0, "%s from %s, %d flags" % [extent, layout["source"], flag_list.size()])
	check("the minimap shows the same play area and the same flags", mm.extent == extent and mm.flags.size() == flag_list.size())
	await sim_seconds(1.0)
	check("the map is rendered once at the start and its viewport is gone: after that a frame is only the widget",
		mm.renders == 1 and mm.find_children("*", "SubViewport", true, false).is_empty() and mm.find_children("*", "Camera3D", true, false).is_empty(), "renders %d" % mm.renders)
	var units_visible := characters().all(func(c): return c.visible)
	check("the units are back on the map after the render", units_visible)
	await sim_seconds(1.0)
	check("still one render 2 s later", mm.renders == 1)

	# ---------- who is shown ----------
	await freeze_ai()
	var p := player()
	var foes: Array = team_units(BaseCharacter.Team.RED)
	var mates: Array = team_units(BaseCharacter.Team.BLUE).filter(func(c): return c != p)
	var shown := mm.shown_units()
	check("team-mates are always shown, enemies not until they fire", (shown["mates"] as Array).size() == mates.size() and (shown["enemies"] as Array).is_empty(), "%d mates, %d enemies" % [shown["mates"].size(), shown["enemies"].size()])
	# a cart's driver holds the reins and cannot fire (MuleCart.blocks_fire): the shooter is a foe on foot or a passenger
	var shooter: BaseCharacter = foes.filter(func(c): return c.ride == null or not c.ride.blocks_fire(c))[0]
	shooter.current_weapon.reset_state()
	shooter.fire_weapon(shooter.global_position + Vector3(0, 30, 0), Vector3.UP)
	await frames(2)
	check("an enemy that fires shows at once", mm.shown_units()["enemies"] == [shooter])
	await sim_seconds(1.8)
	check("and still 1.8 s later", mm.shown_units()["enemies"] == [shooter])
	await sim_seconds(0.4)
	check("and is gone %.0f s after its last shot" % Minimap.ENEMY_SHOWN_S, (mm.shown_units()["enemies"] as Array).is_empty())
	var fallen: BaseCharacter = mates[0]
	fallen.health_component.take_damage(1000.0, false, shooter, body_point(fallen))
	await frames(2)
	check("a fallen mate is not shown", not fallen in mm.shown_units()["mates"])
	fallen.health_component.reset()

	# ---------- placement on the real HUD, desktop and touch ----------
	var hud: HUD = main_node.get_node("HUD")
	var touch: TouchControls = main_node.get_node("TouchControls")
	var problems := []
	for touch_on: bool in [false, true]:
		if touch_on:
			touch._activate()
		for canvas in CANVASES:
			root.size = canvas
			await frames(3)
			mm.relayout()
			var rect := mm.get_global_rect()
			var screen := get_root().get_visible_rect()
			if not screen.encloses(rect):
				problems.append("%s %s: off the screen %s" % [canvas, "touch" if touch_on else "desktop", rect])
			var blocked: Array = FeelLayer.blocked_rects(hud, touch)
			if blocked.size() < (13 if touch_on else 5):
				problems.append("%s: only %d blocks to stay clear of" % [canvas, blocked.size()])
			if touch_on and canvas == Vector2i(1280, 720):
				print("INFO  touch layout 1280x720: minimap %s, pause button %s" % [rect, touch.controls[&"pause"]])
			for other: Rect2 in blocked:
				if rect.intersects(other):
					problems.append("%s %s: covers %s" % [canvas, "touch" if touch_on else "desktop", other])
			if rect.size.x < Minimap.MIN_WIDTH * 0.75:
				problems.append("%s: too small %s" % [canvas, rect])
	check("on desktop and touch, at 1280x720, 1560x720, 1600x720, 960x720, 1280x800 and 1024x768, the minimap is on screen and covers no HUD block and no touch button",
		problems.is_empty(), str(problems.slice(0, 4)))
	touch.force_on = false
	touch._deactivate()
	root.size = Vector2i(1280, 720)
	await frames(3)
	mm.relayout()

	# ---------- the pause menu's switch ----------
	var switch := main_node.get_node_or_null("PauseMenu/Root/Panel/Rows/MinimapSwitch") as CheckButton
	var restart := main_node.get_node("PauseMenu/Root/Panel/Rows/RestartButton") as Control
	check("the pause menu has a Minimap switch, above Restart", switch != null and switch.get_index() < restart.get_index() and switch.button_pressed)
	if switch:
		switch.button_pressed = false
		await frames(1)
		check("switching it off hides the minimap and remembers it", not mm.visible and not FeelSettings.minimap_enabled)
		switch.button_pressed = true
		await frames(1)
		check("and on again shows it", mm.visible and FeelSettings.minimap_enabled)

	# ---------- district ambience ----------
	var amb := layer.ambience
	var ids := {}
	for f in flags():
		ids[f.point_id] = f
	check("three district loops play on the Ambience bus: harbour, village and hill",
		amb != null and [&"harbour", &"village", &"hill"].all(func(d): return amb.player_of(d) != null and amb.player_of(d).bus == &"Ambience" and amb.player_of(d).stream.get_length() > 5.0 and (amb.player_of(d).stream as AudioStreamOggVorbis).loop))
	var at_a: Dictionary = amb.weights(ids["alpha"].global_position)
	var at_b: Dictionary = amb.weights(ids["bravo"].global_position)
	var at_c: Dictionary = amb.weights(ids["charlie"].global_position)
	var at_camp: Dictionary = amb.weights(get_first_node_in_group("base_blue").global_position)
	check("at flag A the harbour is full and the village silent; at C the village; on the hill at B its wind",
		at_a[&"harbour"] == 1.0 and at_a[&"village"] == 0.0 and at_c[&"village"] == 1.0 and at_c[&"harbour"] == 0.0 and at_b[&"hill"] == 1.0,
		"A %s, B %s, C %s" % [at_a, at_b, at_c])
	var halfway: Dictionary = amb.weights((ids["alpha"].global_position + ids["bravo"].global_position) * 0.5)
	check("half way from A to B the harbour and the hill blend (both heard, neither full)",
		halfway[&"harbour"] > 0.05 and halfway[&"harbour"] < 1.0 and halfway[&"hill"] > 0.05 and halfway[&"hill"] < 1.0, str(halfway))
	check("at the blue camp no district plays (the sea is the map's own)", at_camp.values().all(func(w): return w == 0.0), str(at_camp))
	# the loops follow the camera
	place(p, ids["alpha"].global_position + Vector3(0, 0.1, 3), 0.0)
	await frames(4)
	var harbour := amb.player_of(&"harbour")
	var village := amb.player_of(&"village")
	check("with the camera at flag A the harbour loop plays at its level and the village loop is paused",
		not harbour.stream_paused and harbour.playing and harbour.volume_db > -12.0 and village.stream_paused, "harbour %.1f dB paused %s, village paused %s" % [harbour.volume_db, harbour.stream_paused, village.stream_paused])
	place(p, ids["charlie"].global_position + Vector3(0, 0.1, 3), 0.0)
	await frames(4)
	check("at flag C it is the other way round", harbour.stream_paused and not village.stream_paused and village.volume_db > -12.0)
	check("the Ambience bus sits under the fight (the master volume and the mix apply to the districts too)", AudioServer.get_bus_volume_db(AudioServer.get_bus_index(&"Ambience")) <= -10.0 and AudioServer.get_bus_send(AudioServer.get_bus_index(&"Ambience")) == &"Master")
	await unboot()
