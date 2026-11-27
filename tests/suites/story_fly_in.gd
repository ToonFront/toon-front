extends "res://tests/lib/net_case.gd"
# The opening of a match (lane story, goals 2 and 3): the fly-in, the place card, the commander's opening line and the
# controls card (scripts/story/story_layer.gd, story_fly_in.gd, story_controls_card.gd).
#   1 flight     with `flyin=1` the match opens on the fly-in's camera, out at sea; the match runs underneath; the place
#                card and the controls card are up; the map's name is drawn once (the HUD's own opening line is hidden
#                while the place card shows, and back after it); the commander's opening line is heard inside the flight; it ends
#                MAX_END_S or less into the match on the player's own camera; the cards go; the player can shoot at once
#   2 skip       a 2 px mouse move does not end it; a mouse button does, in that frame, and the same press fires the gun
#   3 once       through the door the first match of a launch flies, the second does not; a match booted without the
#                door (every other suite) never flies; `flyin=0` forbids it
#   4 respawn    in the beginner room the controls card is up during the player's own respawn countdown, clear of the
#                role row's cards, and gone in play; with the touch layer in use it shows the touch buttons' jobs. In
#                every other match the respawn countdown shows no controls card (and without the flight the HUD's
#                opening line names the map)
#   5 same match three child processes play the same seeded match for STATE_FRAMES frames with an idle player: two
#                without the flight (they must agree: the precondition) and one with it. All three states are equal,
#                byte for byte (unit positions, velocities, health, tickets, flags, the clock).
# Every part asserts that its subject ran (LANES: a PASS counts only then): the flight flew, the child reported it.
#   -- role=state seed=N flyin=0|1     one child: prints STATE {json}

const MAX_END_S := 4.0
const STATE_FRAMES := [300, 600]
const SEED := 4107

func layer_of() -> Node:
	return main_node.get_node_or_null("StoryLayer") if main_node else null

func current_camera() -> Camera3D:
	return root.get_camera_3d()

## The labels on screen right now that draw `text` (in the tree, visible, not faded out), as node paths
func drawn(text: String) -> Array:
	var out: Array = []
	for node: Node in main_node.find_children("*", "Label", true, false):
		var label := node as Label
		if not label.is_visible_in_tree() or not label.text.to_upper().contains(text.to_upper()):
			continue
		var alpha := 1.0
		var item: Node = label
		while item is CanvasItem:
			alpha *= (item as CanvasItem).modulate.a * (item as CanvasItem).self_modulate.a
			item = item.get_parent()
		if alpha > 0.05:
			out.append(str(main_node.get_path_to(label)))
	return out

func _voice_on() -> void:
	var s: Script = load("res://scripts/commander_voice/commander_voice.gd")
	if s:
		s.set("voice_override", "character")

func _fresh(flyin: String) -> void:
	if flyin == "":
		NetBoot.options.erase("flyin")
	else:
		NetBoot.options["flyin"] = flyin
	FrontDoor.joined_via = ""
	FrontDoor.room = ""

func run() -> void:
	net_setup("story-fly-in")
	FrontProfile.use_memory()
	_voice_on()
	await _flight()
	await _skip()
	await _once()
	await _respawn()
	await _same_match()
	_fresh("")
	check_logs_clean()

# ---- 1 the flight ------------------------------------------------------------------------------

func _flight() -> void:
	_fresh("1")
	await boot(SEED)
	var layer := layer_of()
	if not check("flight: the match scene has the story layer (StoryLayer) and it is flying after boot", layer != null and layer.call("flying"),
			"no StoryLayer" if layer == null else "not flying"):
		await unboot()
		return
	var p := player()
	var fly: Node3D = layer.get("fly")
	var def := MapRegistry.active()
	var cam0 := current_camera()
	var start: Vector3 = cam0.global_position if cam0 else Vector3.ZERO
	check("flight: the view is the fly-in's own camera, out at sea south of the map and well above it (%.0f m past the waterline, %.0f m up)" % [start.z - def.play_south, start.y],
		cam0 != null and cam0 == fly.get("camera") and cam0 != p.camera and start.z > def.play_south + 10.0 and start.y > 15.0)
	var card: Control = layer.get("card")
	var place: Control = layer.get("place")
	await frames(20) # the cards fade in
	var rows: Array = card.get("rows")
	var jobs: Array = rows.map(func(r: Array) -> String: return str(r[1]))
	var role := Roles.of(p)
	check("flight: the controls card is up with this role's desktop controls %s" % str(jobs), card.get("showing") and card.visible and float(card.get("alpha")) > 0.9
		and jobs.has("Move") and jobs.has("Shoot") and jobs.has("Reload") and (role == null or role.tool_name == "" or jobs.has(role.tool_name)))
	var title: Label = layer.get("place_title")
	var sub: Label = layer.get("place_sub")
	check("flight: the place card names the map and the commander's harbour (\"%s\" / \"%s\")" % [title.text, sub.text],
		place.visible and place.modulate.a > 0.9 and title.text == def.display_name.to_upper() and sub.text.contains("Puddifoot"))
	var line := main_node.get_node_or_null("HUD/Announcer") as Label
	var names := drawn(def.display_name)
	check("flight: the map's name is drawn once while the place card shows, the HUD's opening line is hidden (%s)" % str(names),
		line != null and line.text.to_upper().contains(def.display_name.to_upper()) and not line.is_visible_in_tree() and names.size() == 1,
		"the HUD's line \"%s\" %s" % [line.text if line else "-", "shows" if line and line.is_visible_in_tree() else "is hidden"])
	var view := root.get_visible_rect()
	var aim_box := Rect2(view.size * 0.5 - Vector2(120.0, 120.0), Vector2(240.0, 240.0))
	var card_rect: Rect2 = card.call("card_rect")
	check("flight: the controls card is on screen and clear of the middle of the view, the place card is above it",
		view.encloses(card_rect) and not card_rect.intersects(aim_box) and place.get_global_rect().end.y < aim_box.position.y,
		"view %s, card %s, place %s, the middle %s" % [str(view), str(card_rect), str(place.get_global_rect()), str(aim_box)])
	var far := cam0.global_position.distance_to(p.camera.global_position)
	var pos0: Dictionary = {}
	for unit: BaseCharacter in gm.scores:
		pos0[unit] = unit.global_position
	var end_time := -1.0
	var end_frames := 20 + 3
	while end_frames < 400:
		await physics_frame
		end_frames += 1
		if not layer.call("flying"):
			end_time = gm.match_time
			break
	var moved := 0
	for unit: BaseCharacter in pos0:
		if is_instance_valid(unit) and unit != p and unit.global_position.distance_to(pos0[unit]) > 2.0:
			moved += 1
	check("flight: the match ran underneath it (%d of %d bots moved 2 m or more during the flight)" % [moved, pos0.size() - 1], moved >= (pos0.size() - 1) / 2)
	metric("fly_in_end_match_s", end_time)
	metric("fly_in_seconds", float(layer.get("fly_seconds")))
	check("flight: it ended %.2f s into the match (the bar: %.1f s or less) after %d frames, not skipped, from %.0f m away" % [end_time, MAX_END_S, end_frames, far],
		end_time > 3.0 and end_time <= MAX_END_S and end_frames <= roundi(MAX_END_S * 60.0) and not layer.get("fly_skipped") and far > 40.0)
	check("flight: it handed the view to the player's own camera", current_camera() == p.camera)
	var heard: Array = main_node.get_node("CommanderVoice").get("heard")
	var opening: Array = heard.filter(func(h: Dictionary) -> bool: return str(h.get("moment", "")) == "match_start" and str(h.get("commander", "")) == "puddifoot")
	check("flight: the commander's opening line was heard inside the flight (\"%s\")" % (str(opening[0].text) if not opening.is_empty() else "-"),
		not opening.is_empty() and CommanderVoice.START_S < end_time)
	var shots: Array = []
	p.force_mouse_focus = true # a headless engine cannot capture the cursor (tests/suites/input_player.gd)
	p.current_weapon.shot_fired.connect(func(_blazing: bool) -> void: shots.append(gm.match_time))
	Input.action_press("shoot")
	await frames(15)
	Input.action_release("shoot")
	check("flight: the player can shoot when it ends (first shot %.2f s after the end)" % ((shots[0] - end_time) if not shots.is_empty() else -1.0),
		not shots.is_empty() and shots[0] - end_time <= 0.25)
	await frames(15)
	check("flight: both cards are gone half a second after it", not card.get("showing") and not card.visible and not place.visible)
	check("flight: the HUD's line is back once the place card is gone (%.1f s into the match)" % gm.match_time, line != null and line.is_visible_in_tree())
	await unboot()

# ---- 2 skip ------------------------------------------------------------------------------------

func _skip() -> void:
	_fresh("1")
	await boot(SEED)
	var layer := layer_of()
	if layer == null or not layer.call("flying"):
		check("skip: a flight to skip", false, "no flight")
		await unboot()
		return
	var p := player()
	p.force_mouse_focus = true # a headless engine cannot capture the cursor (tests/suites/input_player.gd)
	await sim_seconds(0.8)
	var nudge := InputEventMouseMotion.new()
	nudge.relative = Vector2(2.0, 0.0)
	Input.parse_input_event(nudge)
	await frames(2)
	check("skip: a 2 px mouse move does not end the flight", layer.call("flying"))
	var shots: Array = []
	p.current_weapon.shot_fired.connect(func(_blazing: bool) -> void: shots.append(gm.match_time))
	var before := gm.match_time
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	Input.parse_input_event(press)
	await frames(2)
	var ended: bool = not layer.call("flying")
	check("skip: a mouse button ends it at once (%.2f s into the match), on the player's own camera, marked as skipped" % before,
		ended and layer.get("fly_skipped") and current_camera() == p.camera and float(layer.get("fly_seconds")) < 1.2)
	await frames(12)
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	Input.parse_input_event(release)
	check("skip: the press that ended it also fired the gun (first shot %.2f s after the press)" % ((shots[0] - before) if not shots.is_empty() else -1.0),
		not shots.is_empty() and shots[0] - before <= 0.25)
	await unboot()
	# a key ends it too
	await boot(SEED)
	layer = layer_of()
	await sim_seconds(0.5)
	var key := InputEventKey.new()
	key.keycode = KEY_W
	key.physical_keycode = KEY_W
	key.pressed = true
	Input.parse_input_event(key)
	await frames(2)
	check("skip: a key ends it too", layer != null and not layer.call("flying") and layer.get("fly_skipped"))
	key = key.duplicate()
	key.pressed = false
	Input.parse_input_event(key)
	await unboot()

# ---- 3 once a launch, and never without the door ---------------------------------------------

func _once() -> void:
	var script: Script = load("res://scripts/story/story_layer.gd")
	_fresh("")
	script.set("flown", false)
	await boot(SEED)
	var layer := layer_of()
	check("once: a match booted without the door has no flight (every other suite boots like this)", layer != null and not layer.get("flew") and current_camera() == player().camera)
	await unboot()
	FrontDoor.joined_via = "beginner"
	await boot(SEED)
	layer = layer_of()
	var first: bool = layer != null and layer.get("flew")
	await unboot()
	await boot(SEED)
	layer = layer_of()
	var second: bool = layer != null and layer.get("flew")
	await unboot()
	check("once: through the door the first match of a launch flies and the second does not", first and not second, "first %s, second %s" % [first, second])
	script.set("flown", false)
	_fresh("0")
	FrontDoor.joined_via = "beginner"
	await boot(SEED)
	layer = layer_of()
	check("once: flyin=0 forbids it", layer != null and not layer.get("flew"))
	await unboot()
	script.set("flown", false)

# ---- 4 the controls card on the respawn countdown ---------------------------------------------

func _respawn() -> void:
	await _respawn_in(false)
	await _respawn_in(true)
	FrontDoor.room = ""

func _respawn_in(beginner: bool) -> void:
	_fresh("0")
	FrontDoor.room = "beginner" if beginner else ""
	var where := "the beginner room" if beginner else "a match that is not the beginner room"
	await boot(SEED)
	var layer := layer_of()
	if not check("respawn: a story layer in %s (its beginner flag: %s)" % [where, str(layer.get("beginner")) if layer else "-"],
			layer != null and (main_node.get_node_or_null("BeginnerRoom") != null) == beginner):
		await unboot()
		return
	var p := player()
	var card: Control = layer.get("card")
	freeze_ai()
	await sim_seconds(0.5)
	check("respawn: no card in play", not card.get("showing") and not card.visible)
	if not beginner:
		var names := drawn(MapRegistry.active().display_name)
		check("respawn: without the flight the HUD's opening line names the map %s" % str(names), names.size() == 1 and str(names[0]).ends_with("Announcer"))
	p.health_component.take_damage(1000.0, false)
	await sim_seconds(0.6)
	var left := gm.respawn_time_left(p)
	var row := main_node.get_node_or_null("HUD/RoleRow") as RoleRow
	var down := p.health_component.is_dead and left > 0.0 and row != null and row.is_visible_in_tree()
	if not beginner:
		check("respawn: in %s the respawn countdown (%.1f s left, the role row up) shows no controls card" % [where, left],
			down and not card.get("showing") and not card.visible)
		await unboot()
		return
	check("respawn: in %s the card is up during the player's own respawn countdown (%.1f s left)" % [where, left], down and card.get("showing") and card.visible)
	await frames(20) # the card fades in, the role row is laid out
	var card_rect: Rect2 = card.call("card_rect")
	var over: Array = []
	for role_card: PanelContainer in (row.cards if row else []):
		if role_card.is_visible_in_tree() and role_card.get_global_rect().intersects(card_rect):
			over.append(str(role_card.name))
	check("respawn: the card is clear of the role row's %d cards (the card %s)" % [row.cards.size() if row else 0, str(card_rect)],
		row != null and row.cards.size() >= 2 and float(card.get("alpha")) > 0.9 and over.is_empty(), "over %s" % str(over))
	var touch := main_node.get_node_or_null("TouchControls") as TouchControls
	if touch:
		touch._activate()
		touch._relayout()
		await frames(3)
		var rows: Array = card.get("rows")
		check("respawn: with the touch layer in use the card names the touch buttons' jobs %s" % str(rows.map(func(r: Array) -> String: return str(r[1]))),
			card.call("on_touch") and rows.size() >= 3 and rows.any(func(r: Array) -> bool: return str(r[1]) == "Shoot"))
	var waited := 0
	while p.health_component.is_dead and waited < 60 * 30:
		await physics_frame
		waited += 1
	await frames(20)
	check("respawn: the card is gone once the player is back in play (after %.1f s)" % (waited / 60.0), not p.health_component.is_dead and not card.get("showing") and not card.visible)
	await unboot()

# ---- 5 the same match with and without it ------------------------------------------------------

func _same_match() -> void:
	var runs: Array = []
	var flights: Array = []
	for flyin: String in ["0", "0", "0", "1"]: # the first boot of a process warms caches: compare boots 2, 3 and 4 (tests/suites/determinism.gd)
		_fresh(flyin)
		(load("res://scripts/story/story_layer.gd") as Script).set("flown", false)
		await boot(SEED)
		var layer := layer_of()
		var samples: Array = []
		var frame := 3 # boot ran 3
		for at: int in STATE_FRAMES:
			while frame < at:
				await physics_frame
				frame += 1
			samples.append(_state())
		runs.append(samples)
		flights.append({"flew": layer != null and layer.get("flew"), "skipped": layer != null and layer.get("fly_skipped"),
			"fly_seconds": float(layer.get("fly_seconds")) if layer else -1.0})
		await unboot()
	check("same match: the boot with the flight flew it to its end (%.2f s) and the plain boots did not fly" % float(flights[3].fly_seconds),
		flights[3].flew and not flights[3].skipped and float(flights[3].fly_seconds) >= 3.5 and not flights[1].flew and not flights[2].flew)
	var plain := _first_diff(runs[1], runs[2])
	check("same match: two plain boots of the seed agree (the precondition; %d units)" % ((runs[1][0] as Array).size() - 1), plain == "" and (runs[1][0] as Array).size() > 10, plain)
	var flight := _first_diff(runs[1], runs[3])
	check("same match: the boot with the flight has the same state as the boot without it at frames %s (every unit's place, speed, facing and health, the tickets, the flags, the clock)" % str(STATE_FRAMES),
		flight == "" and plain == "", flight)

## One row a unit, then one row for the clock, the tickets and the flags
func _state() -> Array:
	var state: Array = []
	for unit: BaseCharacter in gm.scores:
		state.append([unit.character_name, int(unit.team), unit.health_component.is_dead, unit.global_position, unit.velocity, unit.rotation, unit.health_component.current_hp])
	var rest: Array = [gm.match_time, gm.blue_tickets, gm.red_tickets]
	for f: CapturePoint in flags():
		rest.append([f.point_id, int(f.current_owner), f.capture_progress])
	state.append(rest)
	return state

## "" when two runs agree at every sampled frame (0.001 on places, speeds, facings and health; exact on the rest)
func _first_diff(a: Array, b: Array) -> String:
	for k in a.size():
		var ra: Array = a[k]
		var rb: Array = b[k]
		if ra.size() != rb.size() or ra.back() != rb.back():
			return "frame %d: %s against %s" % [STATE_FRAMES[k], str(ra.back()), str(rb.back())]
		for j in ra.size() - 1:
			var ua: Array = ra[j]
			var ub: Array = rb[j]
			var same: bool = ua[0] == ub[0] and ua[1] == ub[1] and ua[2] == ub[2] and absf(float(ua[6]) - float(ub[6])) <= 0.001
			for v in [3, 4, 5]:
				same = same and (ua[v] as Vector3).distance_to(ub[v]) <= 0.001
			if not same:
				return "frame %d, %s: %s against %s" % [STATE_FRAMES[k], str(ua[0]), str(ua), str(ub)]
	return ""
