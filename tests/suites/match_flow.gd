extends "res://tests/lib/test_case.gd"
# The match around the shooting: score sheet and kill feed, the scoreboard on Tab, the respawn countdown, the
# pause menu and its settings (sensitivity, volume, enemy difficulty, saved to disk), what the HUD tells about
# flags and tickets, and where each sound is routed.

func key(code: Key, pressed: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = pressed
	Input.parse_input_event(ev)

func motion(dx: float, dy: float) -> void:
	var ev := InputEventMouseMotion.new()
	ev.relative = Vector2(dx, dy)
	Input.parse_input_event(ev)

func run() -> void:
	base_bodies() # D20: this suite measures the base body (100 HP, 6.5 m/s, the SMG)
	await boot(81)
	var hud: HUD = main_node.get_node("HUD")
	var menu: PauseMenu = main_node.get_node("PauseMenu")
	var p := player()
	var blues: Array = team_units(BaseCharacter.Team.BLUE).filter(func(c): return c != p)
	var reds: Array = team_units(BaseCharacter.Team.RED)
	var player_at_back: bool = blues.all(func(c): return c.global_position.x > p.global_position.x + 0.5)
	for c in characters():
		c.set_physics_process(c == p)
		var b := brain_of(c)
		if b:
			b.set_physics_process(false)
	for i in reds.size():
		place(reds[i], Vector3(55, 0, 28 - i * 2))
	for i in blues.size():
		place(blues[i], Vector3(55, 0, 10 - i * 2))
	place(p, Vector3(-20, 0.1, 25), -90.0)
	p.force_mouse_focus = true
	await sim_seconds(0.3)

	# ---------- the start of the match ----------
	check("the match opens with a line that says what to do", hud.announcer.text == HUD.intro_text() and hud.announcer.text.begins_with(MapRegistry.active().display_name.to_upper()) and hud.announcer.modulate.a > 0.9)
	check("the player starts behind the squad (the camera opens on the Bluejackets, not on a mate's back)", blues.size() == 4 and player_at_back)
	check("the bases come from the map's markers", gm.base_position(BaseCharacter.Team.BLUE).is_equal_approx(main_node.get_node("Map/Bases/BlueBase").global_position)
		and gm.base_position(BaseCharacter.Team.RED).is_equal_approx(main_node.get_node("Map/Bases/RedBase").global_position))
	check("both teams spawn at ground level (red no longer drops in from 3 m)", is_equal_approx(gm.base_position(BaseCharacter.Team.RED).y, gm.base_position(BaseCharacter.Team.BLUE).y))

	# ---------- kills: signal, score sheet, kill feed ----------
	var killed: Array = []
	gm.unit_killed.connect(func(victim, killer, headshot): killed.append([victim, killer, headshot]))
	check("ten score rows, all zero, at the start", gm.scores.size() == 10 and gm.scores.values().all(func(s): return s.kills == 0 and s.deaths == 0 and s.flags == 0))
	reds[0].health_component.take_damage(40.0, false, p)
	reds[0].health_component.take_damage(1000.0, true, p)
	check("a kill is announced once with victim, killer and the headshot flag of the last hit", killed.size() == 1 and killed[0] == [reds[0], p, true], str(killed.size()))
	check("the killer gets a kill and the victim a death on the score sheet", gm.scores[p].kills == 1 and gm.scores[p].deaths == 0 and gm.scores[reds[0]].deaths == 1 and gm.scores[reds[0]].kills == 0)
	var row: Dictionary = hud.kill_feed.entries[0]
	check("the kill feed's newest row names both, flags the headshot and marks it as the player's", hud.kill_feed.entries.size() == 1 and row["killer"] == p.character_name and row["victim"] == reds[0].character_name and row["headshot"] == true and row["mine"] == true, str(row))
	reds[1].health_component.take_damage(1000.0, false, blues[0])
	check("a bot's kill is on the feed too, not marked as the player's, newest first", hud.kill_feed.entries.size() == 2 and hud.kill_feed.entries[0]["killer"] == blues[0].character_name and hud.kill_feed.entries[0]["mine"] == false and not hud.kill_feed.entries[0]["headshot"])
	reds[2].health_component.take_damage(1000.0, false, null)
	check("a death with no killer (a burn whose owner is gone) scores a death and nobody's kill", gm.scores[reds[2]].deaths == 1 and killed[2][1] == null and hud.kill_feed.entries[0]["killer"] == "")
	for i in 5:
		hud.kill_feed.add_kill(reds[3], blues[1], false)
	check("the feed keeps the last %d rows" % KillFeed.MAX_ROWS, hud.kill_feed.entries.size() == KillFeed.MAX_ROWS)
	await sim_seconds(KillFeed.ROW_SECONDS + 0.3)
	check("rows leave the feed after %.0f s" % KillFeed.ROW_SECONDS, hud.kill_feed.entries.is_empty())

	# ---------- scoreboard on Tab ----------
	check("the scoreboard is hidden during play", not hud.scoreboard.visible)
	Input.action_press("scoreboard")
	await frames(3)
	var blue_rows: Array = hud.scoreboard.rows(BaseCharacter.Team.BLUE)
	var red_rows: Array = hud.scoreboard.rows(BaseCharacter.Team.RED)
	check("holding Tab shows the scoreboard", hud.scoreboard.visible)
	# the player's name is generated (scripts/safety/player_names.gd): the two leaders stand in name order
	var leaders := ["Dawson", p.character_name]
	leaders.sort()
	check("five rows a side, best first: the player (1 kill) and Dawson (1 kill) lead blue, in name order", blue_rows.size() == 5 and red_rows.size() == 5 and blue_rows[0]["kills"] == 1 and blue_rows[1]["kills"] == 1 and blue_rows[2]["kills"] == 0
		and [blue_rows[0]["name"], blue_rows[1]["name"]] == leaders and blue_rows[leaders.find(p.character_name)]["is_player"], str(blue_rows.map(func(r): return "%s %d" % [r["name"], r["kills"]])))
	check("a dead unit's row says so", red_rows.filter(func(r): return not r["alive"]).size() == 3)
	Input.action_release("scoreboard")
	await frames(3)
	check("releasing Tab hides it", not hud.scoreboard.visible)

	# ---------- flags on the score sheet, in the HUD and in the news line ----------
	for f in flags():
		f.set_process(true)
	var alpha := flag("alpha")
	place(blues[2], alpha.global_position + Vector3(2.0, 0.6, 1.0))
	await sim_seconds(4.0)
	check("the badge fills as the capture goes on (half-way after 4 s)", absf(hud.flag_a_badge.progress - 50.0) < 3.0 and hud.flag_a_badge.display_color.is_equal_approx(FlagBadge.NEUTRAL_COLOR), "%.0f" % hud.flag_a_badge.progress)
	check("the ring on the ground already shows who is taking the zone while the cloth is still neutral", alpha.ring_material.albedo_color.is_equal_approx(CapturePoint.BLUE_COLOR) and alpha.flag_material.albedo_color.is_equal_approx(CapturePoint.NEUTRAL_COLOR))
	check("the player is not in a zone: no zone status", not hud.zone_status.visible)
	place(p, alpha.global_position + Vector3(-2.0, 0.2, 3.0), -90.0)
	await sim_seconds(0.5)
	check("standing in a zone shows its name, 'capturing' and the progress", hud.zone_status.visible and hud.zone_label.text == "Pier Outpost: capturing" and absf(hud.zone_bar.value - absf(alpha.capture_progress)) < 2.0, hud.zone_label.text)
	place(reds[4], alpha.global_position + Vector3(0.0, 0.6, -3.0))
	await sim_seconds(0.3)
	check("an enemy in the zone turns the status to 'contested' and the badge amber", hud.zone_label.text == "Pier Outpost: contested" and hud.flag_a_badge.contested and hud.flag_a_badge.display_color.is_equal_approx(FlagBadge.CONTESTED_COLOR))
	place(reds[4], Vector3(55, 0, 20))
	await sim_seconds(4.5)
	check("the capture is announced under the banner", alpha.current_owner == CapturePoint.OwnerTeam.BLUE and hud.announcer.text == "Marines took A: Pier Outpost" and hud.announcer.modulate.a > 0.9, hud.announcer.text)
	check("the units in the zone when it turned get the flag on their sheet; the others do not", gm.scores[blues[2]].flags == 1 and gm.scores[p].flags == 1 and gm.scores[blues[0]].flags == 0)
	check("a taken zone reads 'secured'", hud.zone_label.text == "Pier Outpost: secured")
	place(p, Vector3(-20, 0.1, 25), -90.0)
	place(blues[2], Vector3(55, 0, 6))
	for f in flags():
		f.set_process(false)

	# ---------- tickets: who is bleeding ----------
	var rates: Array = []
	gm.bleed_rates_updated.connect(func(b, r): rates.append([b, r]))
	check("nobody bleeds with one flag held: no bleed notice", not hud.blue_bleed_label.visible and not hud.red_bleed_label.visible)
	flag("bravo").current_owner = CapturePoint.OwnerTeam.BLUE
	await frames(3)
	check("blue holds two: the match announces red's bleed (one ticket per 5 s) and the HUD says 'bleeding' on red's side only", rates.back() == [0.0, 5.0] and hud.red_bleed_label.visible and hud.red_bleed_label.text == "bleeding" and not hud.blue_bleed_label.visible, str(rates))
	flag("charlie").current_owner = CapturePoint.OwnerTeam.BLUE
	await frames(3)
	check("all three: 'bleeding fast' (one per 2 s)", rates.back() == [0.0, 2.0] and hud.red_bleed_label.text == "bleeding fast")
	for f in flags():
		f.current_owner = CapturePoint.OwnerTeam.NEUTRAL
	await frames(3)
	check("the notice goes when the bleed stops", rates.back() == [0.0, 0.0] and not hud.red_bleed_label.visible)

	# ---------- hurt, down, back ----------
	check("at full health the screen edge is clear", (hud.vignette.material as ShaderMaterial).get_shader_parameter("strength") == 0.0)
	p.health_component.take_damage(80.0, false, null)
	check("at 20 hp the screen edge reddens", (hud.vignette.material as ShaderMaterial).get_shader_parameter("strength") > 0.3)
	p.weapons[0].current_ammo = 5
	p.weapons[0].start_reload()
	check("a reload shows RELOADING at the crosshair", hud.reload_label.visible)
	p.weapons[0].finish_reload()
	check("and it goes when the magazine is in", not hud.reload_label.visible)
	var back: Array = []
	gm.unit_respawned.connect(func(unit): back.append(unit))
	p.health_component.take_damage(1000.0, false, reds[3])
	await frames(3)
	var down_for := gm.respawn_time_left(p) # to the next 5 s wave at least 6 s on (SpawnWaves): 6-11 s
	check("down: the countdown is on screen, the crosshair is not", hud.respawn_label.visible and not hud.crosshair.visible and hud.respawn_label.text.ends_with(" %d" % ceili(down_for)), hud.respawn_label.text)
	between("the match knows how long the player stays down (to its wave)", down_for, 6.0 - 3.0 / 60.0, 11.0, " s")
	await sim_seconds(3.0)
	check("the countdown counts", hud.respawn_label.text.ends_with(" %d" % ceili(down_for - 3.0)), hud.respawn_label.text)
	await sim_seconds(down_for - 2.8)
	check("back up: the respawn is announced, the countdown is gone, the crosshair and full health are back", back.has(p) and not hud.respawn_label.visible and hud.crosshair.visible and hud.hp_label.text == "100 / 100" and gm.respawn_time_left(p) == 0.0)
	check("and the screen edge is clear again", (hud.vignette.material as ShaderMaterial).get_shader_parameter("strength") == 0.0)

	# ---------- pause menu ----------
	place(p, Vector3(-20, 0.1, 25), -90.0)
	await sim_seconds(0.3)
	check("the pause menu is closed during play", not menu.is_open and not menu.root_control.visible and not paused)
	var time_then: float = gm.match_time
	key(KEY_ESCAPE, true)
	await frames(2)
	key(KEY_ESCAPE, false)
	await frames(30)
	check("Esc opens it and freezes the match (the clock stands still)", menu.is_open and menu.root_control.visible and paused and gm.match_time - time_then < 0.1, "%.2f s passed" % (gm.match_time - time_then))
	check("the menu shows the current settings", is_equal_approx(menu.sensitivity_slider.value, 1.0) and is_equal_approx(menu.volume_slider.value, GameSettings.master_volume) and menu.difficulty_option.get_item_text(menu.difficulty_option.selected) == "Normal")
	menu.sensitivity_slider.value = 2.0
	menu.volume_slider.value = 0.5
	check("the sliders apply at once: sensitivity x2, the Master bus at -6 dB", GameSettings.sensitivity_scale == 2.0 and absf(AudioServer.get_bus_volume_db(0) - linear_to_db(0.5)) < 0.01 and menu.sensitivity_value.text == "2.00x" and menu.volume_value.text == "50 %")
	menu.volume_slider.value = 0.0
	check("volume 0 mutes the Master bus", AudioServer.is_bus_mute(0))
	menu.volume_slider.value = 0.8
	check("and raising it un-mutes", not AudioServer.is_bus_mute(0))
	menu.difficulty_option.select(2)
	menu.difficulty_option.item_selected.emit(2)
	check("choosing Hard is saved for the next match; this match keeps its tier (bot contract B15): both teams stay Normal",
		reds.all(func(c): return brain_of(c).difficulty.display_name == "Normal") and blues.all(func(c): return brain_of(c).difficulty.display_name == "Normal") and GameSettings.difficulty == "hard")
	var easy: BotDifficulty = load(GameSettings.DIFFICULTY_PATHS["easy"])
	var normal: BotDifficulty = load(GameSettings.DIFFICULTY_PATHS["normal"])
	var hard: BotDifficulty = load(GameSettings.DIFFICULTY_PATHS["hard"])
	check("the three sheets are ordered: harder bots aim tighter, react sooner, see wider and use cover more",
		easy.aim_error_radius > normal.aim_error_radius and normal.aim_error_radius > hard.aim_error_radius
		and easy.reaction_time.x > normal.reaction_time.x and normal.reaction_time.x > hard.reaction_time.x
		and easy.view_cone_deg < normal.view_cone_deg and normal.view_cone_deg < hard.view_cone_deg
		and easy.cover_use < normal.cover_use and normal.cover_use < hard.cover_use)
	key(KEY_ESCAPE, true)
	await frames(2)
	key(KEY_ESCAPE, false)
	await frames(2)
	check("Esc again closes it and the match runs on", not menu.is_open and not menu.root_control.visible and not paused)
	var yaw_then := p.rotation.y
	motion(100, 0)
	await frames(2)
	near("the new sensitivity is what the mouse does (100 px = -0.44 rad at x2)", p.rotation.y - yaw_then, -0.44, 0.002, " rad")

	# ---------- settings survive a restart of the game ----------
	GameSettings.config_path = "user://toonfront_suite_settings_%d.cfg" % OS.get_process_id()
	GameSettings.save()
	GameSettings.set_sensitivity(1.0)
	GameSettings.set_master_volume(0.3)
	GameSettings.set_difficulty("normal")
	GameSettings.load_from_disk()
	check("settings are written to disk and read back (x2, 80 %, hard)", GameSettings.sensitivity_scale == 2.0 and is_equal_approx(GameSettings.master_volume, 0.8) and GameSettings.difficulty == "hard")
	GameSettings.set_sensitivity(99.0)
	GameSettings.set_difficulty("nightmare")
	check("out-of-range values are clamped or refused", GameSettings.sensitivity_scale == GameSettings.SENSITIVITY_RANGE.y and GameSettings.difficulty == "hard")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(GameSettings.config_path))
	GameSettings.config_path = ""
	GameSettings.set_sensitivity(1.0)
	GameSettings.set_master_volume(0.8)
	GameSettings.set_difficulty("normal")
	gm.apply_enemy_difficulty()

	# ---------- where the sounds go ----------
	var on_master := []
	var players := main_node.find_children("*", "AudioStreamPlayer", true, false) + main_node.find_children("*", "AudioStreamPlayer3D", true, false)
	for node in players:
		if str(node.get("bus")) == "Master":
			on_master.append(str(main_node.get_path_to(node)))
	check("no sound player in the match plays straight to Master: each is on World, Weapons, UI or Ambience", players.size() > 30 and on_master.is_empty(), "%d players, on Master: %s" % [players.size(), str(on_master.slice(0, 4))])
	var guns := players.filter(func(n): return n.name == "ShootAudio")
	check("every gun's report is positional, on the Weapons bus, heard to 50-60 m and limited to two voices",
		guns.size() == 20 and guns.all(func(n): return n is AudioStreamPlayer3D and str(n.bus) == "Weapons" and n.max_distance >= 50.0 and n.max_distance <= 60.0 and n.max_polyphony == 2))
	var foe_gun: WeaponBase = reds[3].current_weapon
	var my_gun: WeaponBase = p.current_weapon
	for w in [foe_gun, my_gun]:
		w.fire_cooldown = 0.0
		w.current_ammo = 30
	foe_gun.fire(reds[3].global_position + Vector3(0, 1.3, 0), Vector3.UP, false, reds[3])
	my_gun.fire(p.global_position + Vector3(0, 1.3, 0), Vector3.UP, false, p)
	var foe_db: float = foe_gun.get_node("FX/ShootAudio").volume_db
	var my_db: float = my_gun.get_node("FX/ShootAudio").volume_db
	check("other units' guns sit under the player's own in the mix", foe_db < my_db - 3.0 and my_db <= -3.0, "%.0f dB vs %.0f dB" % [foe_db, my_db])
	var sea := main_node.get_node("Map").find_children("*", "AudioStreamPlayer", true, false)
	check("the sea loop plays on the Ambience bus and loops", sea.size() == 1 and str(sea[0].bus) == "Ambience" and (sea[0].stream as AudioStreamWAV).loop_mode == AudioStreamWAV.LOOP_FORWARD)

	# ---------- the end ----------
	gm.red_tickets = 0
	await frames(3)
	await to_reveal_of_finale() # lane fuse, ruling R1: the screen shows at the finale's reveal
	var over: GameOverScreen = main_node.get_node("GameOverScreen")
	check("the game-over screen carries the final tickets and the player's own sheet", over.visible and over.stats_label.text.contains("Tickets") and over.stats_label.text.contains("You: 1 kills, 1 deaths, 1 flags"), over.stats_label.text)
	key(KEY_ESCAPE, true)
	await frames(2)
	key(KEY_ESCAPE, false)
	await frames(2)
	check("the pause menu does not open over the game-over screen", not menu.is_open and paused)
