extends "res://tests/lib/test_case.gd"
# The end of a match (scripts/arc/, GAME_DESIGN.md section 8): final stand, overtime, the reprieve, the time cap and
# its draw, the music states, the HUD banner, the Play of the Match (a person's moment first), the results step
# (Stay needs a tap; no tap: Home) and the arc on the wire. The sims' A1-A10 are tests/arc_checks.py.
# The arc is read untyped (`arc`, scripts loaded by path): on a build without scripts/arc/ every check runs and fails.

const B := CapturePoint.OwnerTeam.BLUE
const R := CapturePoint.OwnerTeam.RED
const N := CapturePoint.OwnerTeam.NEUTRAL
const BLUE := BaseCharacter.Team.BLUE
const RED := BaseCharacter.Team.RED

var arc: Node = null

func run() -> void:
	timeout_sec = 300.0
	_stats()
	_play_of_match_prefers_people()
	await _final_stand_and_music()
	await _overtime_reprieve_and_results()
	await _overtime_lost_by_leaving()
	await _no_respawn_line()
	await _overtime_time_up_without_reprieve()
	await _time_cap()
	await _play_of_match_plays()
	await _on_the_wire()

# ---- helpers ---------------------------------------------------------------------------------

func script_at(path: String) -> Script:
	return load(path) if ResourceLoader.exists(path) else null

func fresh(rng_seed: int) -> void:
	if main_node:
		await unboot()
	MapRegistry.reset() # Play on Home moved the rotation on: every part starts on the same map
	await boot(rng_seed)
	await freeze_ai()
	arc = main_node.get_node_or_null("MatchArc")

## The arc's field, or `default` without an arc
func av(key: String, default: Variant = null) -> Variant:
	return arc.get(key) if arc else default

func set_flags(a: int, b: int, c: int) -> void:
	var f := flags()
	f[0].current_owner = a
	f[1].current_owner = b
	f[2].current_owner = c

## Stands a frozen unit inside a flag's zone (or anywhere) and lets the zone see it
func stand(unit: BaseCharacter, at: Vector3) -> void:
	place(unit, at + Vector3(1.0, 0.3, 0.0))
	await frames(4)

func banner_text() -> String:
	var banner := main_node.get_node_or_null("HUD/ArcBanner") as Label
	return banner.text if banner and banner.visible else "(no banner)"

## Lane finale: a wait only. The arc's rows come at the reveal, after the quiet beat (Finale); at once on a tree with
## no finale; at most 8 s
func to_rows() -> void:
	for i in 480:
		var line := row("ArcResultLine")
		if line and line.is_visible_in_tree():
			return
		await frames(1)

func row(node_name: String) -> Control:
	return main_node.get_node_or_null("GameOverScreen/Panel/VBoxContainer/" + node_name) as Control

func team_name(owner: int) -> String:
	return str(HUD.TEAM_NAMES[owner])

# ---- the numbers of one match (scripts/arc/arc_stats.gd) ---------------------------------------

func _stats() -> void:
	var stats := script_at("res://scripts/arc/arc_stats.gd")
	if not check("the arc's measures exist (scripts/arc/arc_stats.gd)", stats != null):
		for label in ["A2 lead for good", "A1/A3 margins", "A4 comeback", "A5 half-time leader", "A7 final peak", "results line"]:
			check("arc measure: " + label, false, "no scripts/arc/arc_stats.gd")
		return
	# red wins 48 up after leading from 5:00; blue led at half-time; 30 kills before the last 90 s, 15 in them
	var steady := [[0.0, 165, 165], [60.0, 150, 140], [120.0, 120, 130], [200.0, 100, 90], [300.0, 40, 60], [400.0, 10, 50], [430.0, 0, 48]]
	var kills := PackedFloat32Array()
	for i in 30:
		kills.append(10.0 + i * 11.0)
	for i in 15:
		kills.append(341.0 + i * 6.0)
	var m: Dictionary = stats.measure(steady, kills, 1, 430.0, 165)
	check("A2: the winner's lead for good starts when it last went ahead (5:00), so it was not decided late",
		absf(m.get("lead_for_good_at", -1.0) - 300.0) < 0.01 and not m.get("decided_late", true), str(m.get("lead_for_good_at")))
	check("A1/A3: a 48-ticket margin of 165 is neither close (15 %) nor a blowout (50 %)", m.get("margin") == 48 and not m.get("close_finish", true) and not m.get("blowout", true))
	check("A5: blue led at half-time (3:35) and lost", m.get("halftime_leader") == 0 and m.get("halftime_leader_won") == false)
	near("A7: kills a minute in the last 90 s over the match mean", m.get("final_peak_ratio", 0.0), (15.0 / 1.5) / (45.0 / (430.0 / 60.0)), 0.01)
	# red trails by 30 at 6:20 and wins by 12 in the last frame: close, decided late, a comeback
	var late := [[0.0, 165, 165], [100.0, 150, 160], [200.0, 100, 140], [350.0, 60, 70], [380.0, 60, 30], [400.0, 20, 15], [430.0, 0, 12]]
	var m2: Dictionary = stats.measure(late, kills, 1, 430.0, 165)
	check("A1/A2/A4: a 12-ticket win taken in the last frame after trailing by 30 is close, late and a comeback",
		m2.get("close_finish", false) and m2.get("decided_late", false) and m2.get("comeback", false) and m2.get("worst_deficit_after_2min") == 30, str(m2))
	var line: String = stats.result_line(m2, ["Bluejackets", "Crimson"])
	check("the results line: who won, what was left, when it was decided", line == "Crimson win with 12 tickets left, decided in the last 1 s", line)

# ---- the Play of the Match: a person's moment first (audit S8) ---------------------------------

func _play_of_match_prefers_people() -> void:
	var potm := script_at("res://scripts/arc/play_of_match.gd")
	if not check("the Play of the Match exists (scripts/arc/play_of_match.gd)", potm != null):
		check("1 human and 11 bots: the human's double kill beats a bot's triple kill", false, "no scripts/arc/play_of_match.gd")
		check("with no human moment the best bot moment is the pick", false, "no scripts/arc/play_of_match.gd")
		return
	# twelve units (6 v 6), unit 0 a person, 1-11 bots; bot 3 makes a triple kill, the person a double kill
	var rec := _six_a_side(true)
	var pick: Dictionary = potm.choose(rec, [0])
	var all_bots: Dictionary = potm.choose(rec, [])
	check("1 human and 11 bots: the human's double kill beats a bot's triple kill", pick.get("hero") == 0 and pick.get("kind") == "multi_kill" and pick.get("title") == "Double kill" and pick.get("bot") == false,
		"picked %s (%s), the best overall is %s (%s)" % [pick.get("hero_name"), pick.get("title"), all_bots.get("hero_name"), all_bots.get("title")])
	var no_human: Dictionary = potm.choose(_six_a_side(false), [0])
	check("with no human moment the best bot moment is the pick, tagged BOT", no_human.get("hero") == 3 and no_human.get("title") == "Triple kill" and no_human.get("bot") == true and potm.label(no_human).ends_with("[BOT]"), potm.label(no_human))
	var span: float = float(pick.get("to", 0.0)) - float(pick.get("from", 0.0))
	check("the clip lasts 6-8 s and ends 1.5 s after the decisive kill", span >= 6.0 and span <= 8.0 and absf(float(pick.get("to", 0.0)) - 22.5) < 0.01, "%.2f s, ends at %.2f" % [span, pick.get("to", 0.0)])

func _six_a_side(human_kills: bool) -> ReplayRecording:
	var rec := ReplayRecording.new()
	rec.meta = {"flags": [{"id": "alpha", "name": "Pier", "short": "A", "pos": Vector3(-28, 0, 0)}, {"id": "bravo", "name": "Hill", "short": "B", "pos": Vector3(0, 0, 0)},
		{"id": "charlie", "name": "Bastion", "short": "C", "pos": Vector3(28, 0, 0)}], "starting_tickets": 165}
	for id in 12:
		rec.units[id] = {"team": 0 if id < 6 else 1, "name": "Player" if id == 0 else "Bot%d" % id}
	for k in 600:
		var t := k * 0.05
		var states: Array = []
		for id in 12:
			states.append({"id": id, "pos": Vector3(-50.0 + id * 2.0 if id < 6 else 40.0 + id, 0.0, id * 3.0), "yaw": 0.0, "pitch": 0.0, "vel": Vector3.ZERO,
				"hp": 100.0, "alive": true, "reloading": false, "floor": true, "burning": false, "bandaging": false, "weapon": 0, "ammo": 30})
		rec.add_sample(ReplayRecording.encode_sample(t, Vector2i(120, 120), [[0, 0.0, false], [0, 0.0, false], [0, 0.0, false]], states), t)
	var kills := [[10.0, 6, 3], [11.0, 7, 3], [12.0, 8, 3]]
	if human_kills:
		kills += [[20.0, 9, 0], [21.0, 10, 0]]
	for e: Array in kills:
		rec.add_event([e[0], ReplayRecording.Kind.KILL, e[1], e[2], false, "Peashooter SMG", 18.0, 100.0])
	return rec

# ---- final stand, the music, the banner --------------------------------------------------------

func _final_stand_and_music() -> void:
	await fresh(21)
	check("the match carries its arc (scripts/arc/match_arc.gd)", arc != null)
	var recorder := main_node.get_node_or_null("ReplayRecorder") as ReplayRecorder
	check("the recorder keeps the whole match (the Play of the Match picks from all of it)", recorder != null and recorder.window == INF, str(recorder.window if recorder else -1))
	var music := main_node.get_node_or_null("MatchMusic")
	var state := func() -> String: return music.STATE_NAMES[music.state] if music else "(no music)"
	check("music: calm at the start", state.call() == "calm", state.call())
	flags()[1].is_contested = true
	await frames(3)
	check("music: a contested flag makes it contest", state.call() == "contest", state.call())
	flags()[1].is_contested = false
	await sim_seconds(4.0)
	var held: String = state.call()
	await sim_seconds(4.5)
	check("music: contest holds 8 s after the last contested flag, then calm", held == "contest" and state.call() == "calm", "%s at 4 s, %s at 8.5 s" % [held, state.call()])
	# blue against all three flags: 2 s a ticket, so 45 tickets are 90 s to zero
	set_flags(R, R, R)
	gm.blue_bleed_timer = 0.0
	gm.blue_tickets = 46
	await frames(5)
	var before: Variant = av("final_stand_team", -2)
	gm.blue_tickets = 45
	await frames(3)
	check("final stand by projection: 46 tickets at 2 s a ticket (92 s) is not in it, 45 (90 s) is: blue's final stand",
		before == -1 and av("final_stand_team", -2) == BLUE, "%s, then %s" % [before, av("final_stand_team", -2)])
	check("the banner says FINAL STAND: %s" % team_name(B), banner_text() == "FINAL STAND: " + team_name(B), banner_text())
	check("music: final stand", state.call() == "final_stand", state.call())
	flags()[1].is_contested = true
	await frames(3)
	check("music only moves forward: a contested flag leaves it in final stand", state.call() == "final_stand", state.call())
	var pulses_before: int = music.pulses if music else 0
	var blue_counter := main_node.get_node("HUD/TopBanner/HBoxContainer/BlueContainer/BlueTickets") as Label
	var red_counter := main_node.get_node("HUD/TopBanner/HBoxContainer/RedContainer/RedTickets") as Label
	var alphas: Array = []
	for i in 60:
		await frames(1)
		alphas.append(blue_counter.modulate.a)
	check("the counter of the side in its final stand pulses (and only that one)", alphas.min() < 0.7 and alphas.max() > 0.95 and red_counter.modulate == Color.WHITE, "alpha %.2f..%.2f" % [alphas.min(), alphas.max()])
	check("the final-stand pulse ticks once a second", music != null and music.pulses - pulses_before >= 1, str(music.pulses - pulses_before if music else -1))
	var banner_script := script_at("res://scripts/arc/arc_banner.gd")
	if banner_script:
		banner_script.reduced_motion = true
		await frames(2)
		var steady := blue_counter.modulate
		await frames(20)
		check("reduced motion: the counter turns a steady colour instead of pulsing", steady == blue_counter.modulate and steady != Color.WHITE, str(steady))
		banner_script.reduced_motion = false
	else:
		check("reduced motion: the counter turns a steady colour instead of pulsing", false, "no scripts/arc/arc_banner.gd")
	gm.blue_tickets = 150
	await frames(5)
	check("the final stand comes once and stays (tickets back up do not end it)", av("final_stand_team", -2) == BLUE)

# ---- overtime, the reprieve, the results step and Home -----------------------------------------

func _overtime_reprieve_and_results() -> void:
	await fresh(22)
	set_flags(B, B, N)
	var reds := team_units(RED)
	var bar := roundi(gm.starting_tickets * 0.2)
	gm.red_tickets = bar + 1
	await frames(3)
	var before: Variant = av("final_stand_team", -2)
	gm.red_tickets = bar
	await frames(3)
	check("final stand at 20 %% of the start tickets (%d of %d): red's" % [bar, gm.starting_tickets], before == -1 and av("final_stand_team", -2) == RED, "%s, then %s" % [before, av("final_stand_team", -2)])
	check("the banner says FINAL STAND: %s" % team_name(R), banner_text() == "FINAL STAND: " + team_name(R), banner_text())
	var flag_a := flags()[0] as CapturePoint
	await stand(reds[0], flag_a.global_position)
	reds[1].health_component.take_damage(1000.0, false, team_units(BLUE)[1])
	gm.red_tickets = 0
	await frames(3)
	check("red at 0 tickets with a red unit on blue's flag A: the match goes on, in overtime", not gm.is_game_over and av("overtime_team", -1) == RED, "game over: %s" % gm.is_game_over)
	check("the overtime runs at most 30 s", absf(float(av("overtime_left", 0.0)) - 30.0) < 0.2, str(av("overtime_left", 0.0)))
	check("the banner names the cause: OVERTIME: %s on flag A" % team_name(R), banner_text().begins_with("OVERTIME: %s on flag A" % team_name(R)), banner_text())
	await sim_seconds(GameManager.RESPAWN_DELAY + 1.0)
	check("a side in overtime cannot respawn", reds[1].health_component.is_dead and gm.red_tickets == 0 and not gm.is_game_over)
	flag_a.capture_progress = -95.0 # the red unit is a breath away from taking it
	flag_a.set_process(true)
	await frames(45)
	flag_a.set_process(false)
	var reprieved: bool = arc != null and float(arc.reprieve_at[RED]) >= 0.0
	check("a capture in overtime: a one-time reprieve of 10 tickets, the overtime ends, the match goes on",
		reprieved and gm.red_tickets >= 9 and gm.red_tickets <= 10 and av("overtime_team", -2) == -1 and not gm.is_game_over, "red %d, over %s" % [gm.red_tickets, gm.is_game_over])
	check("the banner says REPRIEVE: %s +10 tickets" % team_name(R), banner_text() == "REPRIEVE: %s +10 tickets" % team_name(R), banner_text())
	check("after the reprieve the side respawns again", not reds[1].health_component.is_dead)
	await stand(reds[0], flags()[1].global_position) # on blue's flag B
	gm.red_tickets = 0
	await frames(3)
	check("overtime and the reprieve are once a match: red at 0 again ends it at once, blue wins", gm.is_game_over and gm.get("winner_is_blue") == true, "over %s" % gm.is_game_over)
	await frames(3)
	await to_rows()
	var stay := row("PlayAgainButton") as Button
	check("results: Stay is the first choice and holds the focus", stay != null and stay.text == "Stay" and stay.has_focus(), stay.text if stay else "")
	var result := row("ArcResultLine") as Label
	check("results: one line on how it was won", result != null and result.text.begins_with("%s win with" % team_name(B)), result.text if result else "(none)")
	# The panel's size: at 1280x720 and on a phone held sideways (844x390, telemetry_consent's small screen)
	var fit_problems := []
	for canvas: Vector2i in [Vector2i(1280, 720), Vector2i(844, 390)]:
		root.size = canvas
		await frames(3)
		var panel := main_node.get_node("GameOverScreen/Panel") as Control
		var rows := panel.get_node("VBoxContainer") as Control
		var screen := root.get_visible_rect()
		print("INFO  results panel at %s: %s on %s, rows %s" % [canvas, panel.get_global_rect(), screen, rows.get_global_rect()])
		if not screen.encloses(panel.get_global_rect()) or not panel.get_global_rect().encloses(rows.get_global_rect()):
			fit_problems.append("%s: panel %s, rows %s on %s" % [canvas, panel.get_global_rect(), rows.get_global_rect(), screen])
	root.size = Vector2i(1280, 720)
	await frames(3)
	check("results: the panel fits on screen and holds its rows, at 1280x720 and on a phone (844x390)", fit_problems.is_empty(), str(fit_problems))
	var old_main := main_node
	await sim_seconds(10.5)
	var home := main_node.get_node_or_null("HomeScreen") as Control
	check("no tap on Stay for 10 s: Home, never the next match (same scene, still paused, the match over)",
		home != null and home.visible and not main_node.get_node("GameOverScreen").visible and current_scene == old_main and paused and gm.is_game_over)
	var play := home.get("play_button") as Button if home else null
	check("Home has one way on: Play, with the focus", play != null and play.has_focus())
	if play:
		play.pressed.emit()
		await frames(5)
		main_node = current_scene
		gm = main_node.get_node("GameManager")
		await frames(5)
	check("Play on Home starts the next match", main_node != old_main and not paused and not gm.is_game_over)

func _overtime_lost_by_leaving() -> void:
	await fresh(23)
	set_flags(B, N, N)
	var red := team_units(RED)[0] as BaseCharacter
	await stand(red, flags()[0].global_position)
	gm.red_tickets = 0
	await frames(3)
	var in_overtime: bool = av("overtime_team", -1) == RED and not gm.is_game_over
	await stand(red, Vector3(60.0, 1.0, 0.0))
	await frames(2)
	check("the last red unit leaves the zone: the overtime ends at once and blue wins", in_overtime and gm.is_game_over and gm.get("winner_is_blue") == true and av("end_reason", "") == "overtime_left_zone",
		"overtime %s, over %s, %s" % [in_overtime, gm.is_game_over, av("end_reason", "")])
	await frames(3)
	await to_rows()
	var result := row("ArcResultLine") as Label
	check("the results line says it went to overtime", result != null and result.text.ends_with("(after overtime)"), result.text if result else "(none)")

func _no_respawn_line() -> void:
	await fresh(30)
	set_flags(R, N, N)
	var mate := team_units(BLUE).filter(func(u: BaseCharacter) -> bool: return not u.is_player_controlled())[0] as BaseCharacter
	await stand(mate, flags()[0].global_position)
	player().health_component.take_damage(1000.0, false, team_units(RED)[0])
	gm.blue_tickets = 0
	await frames(4)
	var down := main_node.get_node("HUD/RespawnLabel") as Label
	check("the player down in its side's overtime is told there is no respawn (not \"back in 0\")", av("overtime_team", -1) == BLUE and down.visible and down.text == "Down. No respawn in overtime", down.text)

func _overtime_time_up_without_reprieve() -> void:
	await fresh(24)
	if arc:
		arc.reprieve_tickets = 0 # the D10 switch, off for this match
	set_flags(B, B, N)
	var reds := team_units(RED)
	await stand(reds[0], flags()[0].global_position)
	await stand(reds[1], flags()[1].global_position)
	gm.red_tickets = 0
	await frames(3)
	var started: float = gm.match_time
	var flag_a := flags()[0] as CapturePoint
	flag_a.capture_progress = -95.0
	flag_a.set_process(true)
	await frames(45)
	flag_a.set_process(false)
	check("the reprieve switched off: a capture in overtime gives no tickets and the overtime goes on",
		flag_a.current_owner == R and gm.red_tickets == 0 and av("overtime_team", -1) == RED and not gm.is_game_over)
	while not gm.is_game_over and gm.match_time - started < 35.0:
		await frames(10)
	var lasted: float = gm.match_time - started
	check("with a unit still on flag B the overtime ends after 30 s and the side in it loses",
		gm.is_game_over and gm.get("winner_is_blue") == true and av("end_reason", "") == "overtime_time_up" and lasted <= 30.2 and lasted >= 29.8, "%.2f s, %s" % [lasted, av("end_reason", "")])

# ---- the 15-minute cap ---------------------------------------------------------------------------

func _time_cap() -> void:
	await fresh(25)
	gm.blue_tickets = 50
	gm.red_tickets = 60
	gm.match_time = 899.0
	await sim_seconds(1.5)
	check("the 15-minute cap ends the match: the ticket leader (red, 60 to 50) wins",
		gm.is_game_over and gm.get("winner_is_blue") == false and gm.get("is_draw") == false and av("end_reason", "") == "time_cap", "over %s at %.1f s" % [gm.is_game_over, gm.match_time])
	await frames(3)
	await to_rows()
	var result := row("ArcResultLine") as Label
	check("the results line says the time cap ended it", result != null and result.text.contains("time cap"), result.text if result else "(none)")
	await fresh(26)
	gm.blue_tickets = 70
	gm.red_tickets = 70
	gm.match_time = 899.0
	await sim_seconds(1.5)
	await frames(3)
	await to_rows()
	var title := main_node.get_node("GameOverScreen/Panel/VBoxContainer/TitleLabel") as Label
	check("equal tickets at the cap: a draw, and the results say DRAW", gm.is_game_over and gm.get("is_draw") == true and title.text == "DRAW", title.text)

# ---- the Play of the Match after a real match ---------------------------------------------------

func _play_of_match_plays() -> void:
	await fresh(27)
	var recorder := main_node.get_node("ReplayRecorder") as ReplayRecorder
	var hero := team_units(BLUE).filter(func(u: BaseCharacter) -> bool: return not u.is_player_controlled())[0] as BaseCharacter
	var hero_id := int(hero.get_meta(UnitState.META_ID))
	var reds := team_units(RED)
	await sim_seconds(3.0)
	for i in 3: # three kills in 3 s, written into the recording the way the recorder writes them
		recorder.recording.add_event([recorder.now(), ReplayRecording.Kind.KILL, int(reds[i].get_meta(UnitState.META_ID)), hero_id, false, "Peashooter SMG", 18.0, 100.0])
		await sim_seconds(1.5)
	await sim_seconds(4.0)
	gm.red_tickets = 0
	await frames(3)
	await sim_seconds(1.8)
	var watch := main_node.get_node("MatchReplay") as MatchReplay
	for i in 600: # lane finale: a wait only: the replay starts after the finale's excuse (reveal + 4.5 s); at most 10 s more
		if watch.active:
			break
		await frames(1)
	var line: String = watch._line.text if watch._line else ""
	check("the Play of the Match plays by itself after the end: %s's triple kill" % hero.character_name,
		watch.active and int(watch.hero.get("id", -1)) == hero_id and watch.hero.get("reason") == "multi_kill", "active %s, %s" % [watch.active, watch.hero])
	var potm := script_at("res://scripts/arc/play_of_match.gd")
	check("it carries its in-world name, its title and the BOT tag", potm != null and line.contains(str(potm.SCREEN_NAME).to_upper()) and line.contains("Triple kill") and line.contains("[BOT]"), line)
	var length: float = watch.replay.recording.duration() if watch.active else 0.0
	check("it lasts 6-8 s", length >= 5.9 and length <= 8.2, "%.2f s" % length)
	var key := InputEventKey.new()
	key.keycode = KEY_SPACE
	key.pressed = true
	Input.parse_input_event(key)
	await frames(2)
	key.pressed = false
	Input.parse_input_event(key)
	await frames(2)
	var button := row("PlayOfMatchButton") as Button
	check("any key skips it; the results are back with its button", not watch.active and main_node.get_node("GameOverScreen").visible and button != null and button.visible and button.text.contains("Triple kill"), button.text if button else "(none)")

# ---- the arc on the wire --------------------------------------------------------------------------

func _on_the_wire() -> void:
	var ids := (NetProtocol as Script).get_script_constant_map()
	check("the arc's packet id sits in its block 30-39; the protocol version is 3 (release 2026-11-25)", int(ids.get("ARC", -1)) >= 30 and int(ids.get("ARC", -1)) <= 39 and NetProtocol.VERSION == 3, str(ids.get("ARC", "none")))
	var net := script_at("res://scripts/arc/arc_net.gd")
	await fresh(28)
	if net == null or arc == null:
		check("the arc's packet reads back what was written", false, "no scripts/arc/arc_net.gd")
		check("a net client shows the server's final stand and overtime", false, "no scripts/arc/arc_net.gd")
		return
	arc.final_stand_team = RED
	arc.overtime_team = BLUE
	arc.overtime_flag = flags()[1]
	arc.overtime_left = 23.4
	arc.reprieve_at[RED] = 300.0
	arc.end_reason = ""
	var bytes: PackedByteArray = net.encode(arc, 7)
	var buf := NetProtocol.reader(bytes)
	var kind := buf.get_u8()
	var got: Dictionary = net.decode(buf)
	check("the arc's packet reads back what was written (%d bytes)" % bytes.size(), kind == ids.get("ARC") and got.match_id == 7 and got.final_stand_team == RED and got.overtime_team == BLUE
		and got.overtime_flag == 1 and absf(got.overtime_left - 23.4) < 0.01 and got.reprieved == [false, true] and not got.draw and got.end_reason == "" and bytes.size() <= 12, str(got))
	arc.overtime_team = -1 # the fields were set by hand: no overtime is running in this match
	arc.overtime_flag = null
	await fresh(29)
	gm.net_role = GameManager.NetRole.CLIENT # this match now only shows what a server says
	var heard: Array = []
	arc.overtime_started.connect(func(team: int, flag_name: String) -> void: heard.append("overtime %d %s" % [team, flag_name]))
	arc.final_stand_started.connect(func(team: int) -> void: heard.append("final stand %d" % team))
	var state := {"final_stand_team": RED, "overtime_team": BLUE, "overtime_flag": flags()[1], "overtime_left": 23.4, "end_reason": "", "draw": false}
	arc.final_stand_team = -1
	var packet: PackedByteArray = _packet(net, state, 3)
	var other: PackedByteArray = _packet(net, state, 4)
	var rb := NetProtocol.reader(other)
	rb.get_u8()
	net.receive(main_node, rb, 3)
	var ignored: bool = arc.final_stand_team == -1
	rb = NetProtocol.reader(packet)
	rb.get_u8()
	net.receive(main_node, rb, 3)
	await frames(2)
	var music := main_node.get_node_or_null("MatchMusic")
	check("a net client shows the server's state: final stand red, overtime blue on flag B, its banner and music (another match's packet ignored)",
		ignored and heard == ["final stand 1", "overtime 0 B"] and banner_text().begins_with("OVERTIME: %s on flag B  -  2" % team_name(B)) and music and music.STATE_NAMES[music.state] == "final_stand",
		"%s, %s" % [heard, banner_text()])
	# the server ends the match; this client does not tap Stay: before the server's next match it leaves, to Home
	gm.is_game_over = true
	gm.match_ended.emit(true)
	await frames(3)
	var stay := row("StayButton") as Button
	check("a net client's results: our Stay (focused) replaces Play Again, and it counts the server's next match down",
		stay != null and stay.has_focus() and not (row("PlayAgainButton") as Button).visible and (row("ResultsTimer") as Label).text.contains("for those who stay"))
	var scene := current_scene
	await sim_seconds(NetServer.NEXT_MATCH_SECONDS - 1.5)
	var home := main_node.get_node_or_null("HomeScreen") as Control
	check("a net client that does not tap Stay is Home before the server's next match starts", home != null and home.visible and current_scene == scene)

## An ARC packet for `match_id` saying `state` (a server arc's fields), made by the real encoder from a scratch arc
func _packet(net: Script, state: Dictionary, match_id: int) -> PackedByteArray:
	var scratch: Node = (script_at("res://scripts/arc/match_arc.gd") as GDScript).new()
	scratch._flags = flags()
	for key: String in state:
		scratch.set(key, state[key])
	var bytes: PackedByteArray = net.encode(scratch, match_id)
	scratch.free()
	return bytes
