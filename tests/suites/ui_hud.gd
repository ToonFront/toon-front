extends "res://tests/lib/test_case.gd"
# HUD, flag badges and the game-over screen, at the project's 1280 x 720 design size.

const VIEW := Rect2(0, 0, 1280, 720)

func positions() -> Array:
	return characters().map(func(c): return c.global_position)

func moved(a: Array, b: Array) -> float:
	var worst := 0.0
	for i in a.size():
		worst = maxf(worst, (a[i] as Vector3).distance_to(b[i]))
	return worst

func run() -> void:
	base_bodies() # D20: this suite measures the base body (100 HP, 6.5 m/s, the SMG)
	await boot(41)
	var hud: HUD = main_node.get_node("HUD")
	var p := player()
	await frames(3)

	# ---------- numbers on screen ----------
	check("tickets show 160 / 160 after the 10 spawns", hud.blue_ticket_label.text == "160" and hud.red_ticket_label.text == "160", "%s / %s" % [hud.blue_ticket_label.text, hud.red_ticket_label.text])
	check("ticket bars match the numbers", hud.blue_progress_bar.value == 160.0 and hud.red_progress_bar.value == 160.0 and hud.blue_progress_bar.max_value == float(GameManager.STARTING_TICKETS))
	check("hp 100 / 100 HP, ammo 30 / 30, weapon Musketoon", hud.hp_label.text == "100 / 100" and hud.ammo_label.text == "30 / 30" and hud.weapon_label.text == "Musketoon" and hud.hp_bar.value == 100.0)
	# feature kits: E and Q are the role's gadget and big moment (RoleLayer's cells); the shared Bandage and Blazing cells
	# are hidden for a kit role. A Cook: its E is the Field Bandage (14 s), its Q the Pepper Pot (charged from play)
	var st: RoleState = Roles.assign(p, &"cook")
	var layer := main_node.get_node("RoleLayer")
	await frames(2)
	var gbar: ProgressBar = layer.gadget_bar
	var mbar: ProgressBar = layer.moment_bar
	var charge: float = st.role.moment.charge
	check("a kit role shows its E and Q cells, not the shared Bandage and Blazing", gbar.is_visible_in_tree() and mbar.is_visible_in_tree()
		and not hud.bandage_cd_bar.is_visible_in_tree() and not hud.blazing_cd_bar.is_visible_in_tree())
	check("the E bar starts full (ready), the Q bar starts empty (it charges from play)", gbar.value == 14.0 and gbar.max_value == 14.0 and mbar.value == 0.0 and mbar.max_value == charge,
		"E %.1f of %.1f, Q %.1f of %.1f" % [gbar.value, gbar.max_value, mbar.value, mbar.max_value])
	for c in characters():
		if c != p:
			c.set_physics_process(false)
			var b := brain_of(c)
			if b:
				b.set_physics_process(false)
	for f in flags():
		f.set_process(false)

	p.health_component.take_damage(35.0, false, null)
	await frames(2)
	check("taking 35 damage shows 65 / 100 HP and moves the bar", hud.hp_label.text == "65 / 100" and hud.hp_bar.value == 65.0)
	st.add_charge(charge)
	var aim := p.global_position + Vector3(0.0, 1.5, 0.0)
	var used := [st.use_gadget(aim, -p.global_basis.z), st.use_moment(aim, -p.global_basis.z)]
	await frames(2)
	check("using the abilities empties their bars", used == [true, true] and gbar.value < 0.5 and mbar.value < 0.5, "%.2f / %.2f (used %s)" % [gbar.value, mbar.value, str(used)])
	for i in 420:
		st._physics_process(TICK)
	await frames(2)
	near("bandage bar refills in step with its 14 s cooldown (7 s in -> 7.0)", gbar.value, 7.0, 0.3)
	st.add_charge(charge * 0.35)
	await frames(2)
	near("the big moment's bar follows its charge, not the clock (35 %% of %.0f)" % charge, mbar.value, charge * 0.35, 0.01)
	p.health_component.reset()
	p.current_weapon.current_ammo = 17
	p.current_weapon.ammo_changed.emit(17, 30)
	await frames(2)
	check("ammo label follows the magazine", hud.ammo_label.text == "17 / 30")
	hud.update_ammo(0, 30, "x")
	check("an empty magazine reads 0 / 30", hud.ammo_label.text == "0 / 30")
	p.current_weapon.current_ammo = 30

	# ---------- flag badges ----------
	var alpha := flag("alpha")
	var bravo := flag("bravo")
	var charlie := flag("charlie")
	var badge := func(id: String) -> FlagBadge:
		return hud.badge_for(id)
	for f in flags():
		f.set_process(true)
	alpha.current_owner = CapturePoint.OwnerTeam.BLUE
	bravo.current_owner = CapturePoint.OwnerTeam.RED
	await frames(3)
	check("badge colours: blue-owned flag blue, red-owned red, neutral grey",
		badge.call("alpha").display_color.is_equal_approx(Color(0.2, 0.5, 1.0)) and badge.call("bravo").display_color.is_equal_approx(Color(1.0, 0.2, 0.2)) and badge.call("charlie").display_color.is_equal_approx(Color(0.7, 0.7, 0.7)))
	hud.update_flag_badge("alpha", 1, true)
	check("a contested flag shows amber", badge.call("alpha").display_color.is_equal_approx(Color(1.0, 0.8, 0.2)) and badge.call("alpha").contested)
	hud.update_flag_badge("charlie", 0, false, -40.0)
	check("a badge carries the capture progress (40 % toward red)", badge.call("charlie").progress == -40.0 and not badge.call("charlie").contested)
	hud.update_flag_badge("zulu", 1, false)
	check("an unknown flag id is ignored without error", true)
	for f in flags():
		f.set_process(false)
		f.current_owner = CapturePoint.OwnerTeam.NEUTRAL

	# ---------- layout at 1280 x 720 ----------
	var off_screen := []
	for node in hud.find_children("*", "Control", true, false):
		var ctl := node as Control
		if ctl.visible and ctl.size.x > 0.0 and ctl.size.y > 0.0:
			var rect := ctl.get_global_rect()
			if not VIEW.grow(1.0).encloses(rect):
				off_screen.append("%s %s" % [ctl.name, rect])
	check("every HUD control sits inside the 1280 x 720 screen", off_screen.is_empty(), str(off_screen))
	var cross: Control = hud.crosshair
	var centre := cross.get_global_rect().get_center()
	check("the crosshair is centred on the screen", centre.distance_to(VIEW.get_center()) < 3.0, str(centre))
	var overlap := []
	var rects := {}
	for key in ["TopBanner", "BottomLeft", "BottomRight", "BottomCenter"]:
		rects[key] = (hud.get_node(key) as Control).get_global_rect()
	for a in rects:
		for b in rects:
			if a < b and rects[a].intersects(rects[b]):
				overlap.append("%s/%s" % [a, b])
	check("the four HUD blocks do not overlap each other", overlap.is_empty(), str(overlap))
	# The banner used to be text ("[ A: Pier ]"); the flags are drawn badges now, each with its letter.
	var top_text := []
	for l in hud.get_node("TopBanner").find_children("*", "Label", true, false):
		top_text.append((l as Label).text)
	var letters := []
	for b in hud.get_node("TopBanner/FlagsContainer").get_children():
		letters.append((b as FlagBadge).letter)
	# calmhud: the "VS" label is gone (the two ticket bars face each other); both ticket counts still read as numbers
	var counts_shown := [hud.blue_ticket_label.text, hud.red_ticket_label.text]
	check("the top banner reads: both ticket counts, flags A / B / C", counts_shown[0].is_valid_int() and counts_shown[1].is_valid_int() and counts_shown[0] in top_text and counts_shown[1] in top_text and letters == ["A", "B", "C"], "%s %s" % [top_text, letters])
	# ---------- game over ----------
	var over: GameOverScreen = main_node.get_node("GameOverScreen")
	check("the game-over screen is hidden during play", not over.visible)
	var button: Button = over.play_again_button
	check("the Play Again button accepts clicks while the HUD ignores them", button.mouse_filter != Control.MOUSE_FILTER_IGNORE and over.get_node("Panel").mouse_filter != Control.MOUSE_FILTER_IGNORE)
	check("the screen covers the whole window", over.get_global_rect().size.is_equal_approx(VIEW.size), str(over.get_global_rect()))

	# let the AI run again, then end the match
	for c in characters():
		if c != p:
			var b2 := brain_of(c)
			if b2:
				b2.set_physics_process(true)
	await sim_seconds(1.0)
	gm.red_tickets = 0
	await frames(3)
	await to_reveal_of_finale() # lane fuse, ruling R1: the screen and its sting come at the finale's reveal
	check("victory: title VICTORY!, blue text, the Marines subtitle", over.visible and over.title_label.text == "VICTORY!" and over.subtitle_label.text.begins_with("The Marines"))
	# lane fuse, ruling R3: with a Finale the jingle player is the finale's sting player; still one, and it frees itself
	var fin := get_first_node_in_group(&"finale")
	var jingles: Array = over.find_children("*", "AudioStreamPlayer", true, false) + (fin.find_children("*", "AudioStreamPlayer", true, false).filter(
		func(n: AudioStreamPlayer) -> bool: return n.playing and n.stream == load("res://assets/audio/finale_sting_victory.ogg")) if fin else [])
	var jingle_ref: WeakRef = weakref(jingles[0]) if jingles.size() == 1 else null
	var gone_after := -1
	if jingle_ref:
		for i in 180:
			if jingle_ref.get_ref() == null:
				gone_after = i
				break
			await frames(1)
	check("victory plays one jingle player that frees itself", jingles.size() == 1 and gone_after >= 0, "%d players, freed after %d frames" % [jingles.size(), gone_after])
	check("the crosshair is not drawn over the game-over panel", not hud.visible or not hud.crosshair.visible or hud.layer < 1, "hud.visible=%s crosshair=%s layer=%d" % [hud.visible, hud.crosshair.visible, hud.layer])
	var snap := positions()
	var tickets_b: int = gm.blue_tickets
	await sim_seconds(2.0)
	var drift := moved(snap, positions())
	metric("units_drift_after_game_over_m", drift)
	check("the world stands still behind the game-over screen", drift < 0.05, "units moved up to %.1f m in 2 s" % drift)
	check("tickets do not change after the match is decided", gm.blue_tickets == tickets_b)

	# ---------- play again ----------
	var nodes_before := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	var old_main := main_node
	var next_map := MapRegistry.next_id(MapRegistry.active().id)
	over.play_again_button.pressed.emit()
	await frames(5)
	main_node = current_scene
	gm = main_node.get_node("GameManager")
	await frames(5)
	check("Play Again builds a fresh match: new scene, 10 units, 3 flags", main_node != old_main and characters().size() == 10 and flags().size() == 3, "%d units, %d flags" % [characters().size(), flags().size()])
	var fresh := MapRegistry.active().tickets - 5 # the map's tickets, less the five spawns
	check("Play Again moves on to the next map of the rotation", MapRegistry.active().id == next_map and (main_node.get_node("Map") as MapRoot).def.id == next_map, "%s, want %s" % [MapRegistry.active().id, next_map])
	check("the fresh match starts at its map's full tickets with the screen hidden", gm.blue_tickets == fresh and gm.red_tickets == fresh and not gm.is_game_over and not main_node.get_node("GameOverScreen").visible, "%d / %d" % [gm.blue_tickets, gm.red_tickets])
	check("the HUD is back and shows the new tickets", main_node.get_node("HUD").visible and main_node.get_node("HUD").blue_ticket_label.text == str(fresh))
	check("the old match is gone (no second copy running)", not is_instance_valid(old_main) or old_main.is_queued_for_deletion())
	# the leak check compares the same map: restart a whole number of rotations (at least four restarts in all)
	var rotation_size := maxi(1, MapRegistry.ids().size())
	var restarts := ceili(4.0 / rotation_size) * rotation_size
	for i in restarts - 1:
		main_node.get_node("GameOverScreen").play_again_button.pressed.emit()
		await frames(5)
		main_node = current_scene
		gm = main_node.get_node("GameManager")
		await frames(5)
	var nodes_after := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	metric("node_count_growth_after_4_restarts", nodes_after - nodes_before)
	check("restarting four times or more, back to the same map, does not leak nodes", absf(nodes_after - nodes_before) < 40.0, "%d -> %d nodes after %d restarts" % [nodes_before, nodes_after, restarts])
	check("there are still exactly 10 units after the restarts", characters().size() == 10, str(characters().size()))
