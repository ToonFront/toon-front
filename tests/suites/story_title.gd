extends "res://tests/lib/test_case.gd"
# The bathtub title (lane story, goal 1): the front door's backdrop is Commodore Puddifoot's bath
# (scripts/story/story_title.gd), with the living portrait.
#   1 there      the door has the bath right behind its column, it takes no input, and the portrait is Puddifoot's rig
#   2 placed     on each screen the portrait, its nameplate and its bubble are on screen and clear of the column, the
#                portrait is MIN_PORTRAIT_PX wide or more, and every greeting fits its bubble
#   3 alive      in ALIVE_S seconds he blinks, greets twice and his mouth moves with the greeting; the bubbles rise
#   4 words      no banned word in the title's texts (they go to the public repo)
#   5 door       PLAY still routes a new player into the beginner room

const DOOR_SCENE := "res://scenes/front/front_door.tscn"
const SCREENS := [["desktop 16:9", Vector2i(1280, 720)], ["laptop 16:10", Vector2i(1440, 900)], ["phone on its side", Vector2i(1560, 720)], ["phone held upright", Vector2i(720, 1560)]]
const MIN_PORTRAIT_PX := 150.0 # on the screen's own pixels
const ALIVE_S := 12.0
const BANNED := ["battlefield", "heroes", "kids", "unblocked"]

func run() -> void:
	var was := root.size
	FrontProfile.use_memory()
	NetBoot.mode = NetBoot.Mode.OFFLINE
	var routes: Array = []
	var door: Control = load(DOOR_SCENE).instantiate()
	door.set("scene_changer", func(path: String) -> void: routes.append(path))
	root.add_child(door)
	await frames(4)
	var title := door.get_node_or_null("StoryTitle") as Control
	if not check("there: the front door has the bath behind its column (StoryTitle)", title != null, "no StoryTitle node"):
		door.queue_free()
		return
	var column: Control = door.get("_rows")
	var puppet: Control = title.get("puppet")
	check("there: the bath is drawn right after the backdrop and under the column, and takes no input",
		title.get_index() == 1 and title.get_index() < column.get_index() and title.mouse_filter == Control.MOUSE_FILTER_IGNORE and puppet.mouse_filter == Control.MOUSE_FILTER_IGNORE)
	check("there: the portrait is Commodore Puddifoot's living rig", puppet.get("commander") == "puddifoot" and puppet.call("has_rig") and puppet.visible)
	# 2 placed
	var font := title.get_theme_default_font()
	var consts: Dictionary = (title.get_script() as Script).get_script_constant_map()
	for s: Array in SCREENS:
		root.size = s[1]
		await frames(4)
		var view := Rect2(Vector2.ZERO, door.size)
		var scale := float(s[1].x) / view.size.x
		var col := column.get_global_rect()
		var box: Rect2 = title.call("portrait_rect")
		var plate: Rect2 = title.call("plate_rect")
		var speech: Rect2 = title.call("speech_rect")
		var px: int = title.call("speech_font")
		var fits := true
		for line: String in consts.GREETINGS:
			if font.get_multiline_string_size(line, HORIZONTAL_ALIGNMENT_CENTER, speech.size.x - 16.0, px).y > speech.size.y - 4.0:
				fits = false
		metric("title_portrait_px_%dx%d" % [s[1].x, s[1].y], box.size.x * scale)
		check("placed, %s: the portrait (%d px wide on the screen), its nameplate and its bubble are on screen and clear of the column; the greetings fit the bubble" % [s[0], roundi(box.size.x * scale)],
			box.has_area() and box.size.x * scale >= MIN_PORTRAIT_PX and view.encloses(box.grow(8.0)) and view.encloses(plate) and view.encloses(speech)
			and not col.intersects(box.grow(8.0)) and not col.intersects(plate) and not col.intersects(speech) and not plate.intersects(box) and not speech.intersects(box) and fits,
			"view %s column %s portrait %s plate %s bubble %s fits %s" % [view.size, col, box, plate, speech, fits])
	root.size = Vector2i(1280, 720)
	await frames(4)
	# 3 alive
	var seen: Dictionary = {}
	var spoke := false
	var rested := false
	var b0: Vector2 = title.call("bubble_at", 0, float(title.get("clock")), door.size)
	var n := roundi(ALIVE_S * 60.0)
	for i in n:
		await physics_frame
		var g: String = title.get("greeting")
		if g != "":
			seen[g] = true
			spoke = spoke or puppet.get("speaking")
		elif not seen.is_empty():
			rested = rested or not puppet.get("speaking")
	var b1: Vector2 = title.call("bubble_at", 0, float(title.get("clock")), door.size)
	check("alive: in %d s he blinked %d times, gave %d different greetings, his mouth changed shape %d times, and he rested between two" % [ALIVE_S, puppet.get("blinks"), seen.size(), puppet.get("mouth_changes")],
		int(puppet.get("blinks")) >= 1 and seen.size() >= 2 and spoke and rested and int(puppet.get("mouth_changes")) >= 6)
	check("alive: the bubbles rise (bubble 0 moved %.0f px)" % b0.distance_to(b1), b0.distance_to(b1) > 30.0 and float(title.get("clock")) > ALIVE_S * 0.8)
	# 4 words
	var texts: Array = [consts.NAMEPLATE, consts.PLATE_SUB] + Array(consts.GREETINGS)
	var bad: Array = texts.filter(func(t: String) -> bool: return BANNED.any(func(w: String) -> bool: return t.to_lower().contains(w)))
	check("words: none of the title's %d texts has a banned word" % texts.size(), texts.size() >= 5 and bad.is_empty(), str(bad))
	# 5 door
	door.call("press_play")
	await frames(2)
	check("door: PLAY still takes a new player into the beginner room (route \"%s\")" % door.get("route"), door.get("route") == "beginner" and routes.size() == 1)
	door.queue_free()
	FrontDoor.room = ""
	FrontDoor.joined_via = ""
	root.size = was
	await frames(2)
