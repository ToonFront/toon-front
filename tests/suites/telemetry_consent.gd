extends "res://tests/lib/test_case.gd"
# The statistics question and the statistics, with a recorder in place of the network (no check ever sends).
# Off by default: no host or key, no question, nothing stored or sent. Configured: the question shows once and
# never after an answer; a no stores the answer only and sends nothing; a yes makes the anonymous id (only then),
# and the events go out in the PostHog batch shape carrying numbers, flags and fixed words only; a switch to no in
# the pause menu drops the id. The settings file keeps every other section through all of it.

const TEST_HOST := "https://statistics.invalid"
const TEST_KEY := "phc_test_public_key"
const FunNumbers := preload("res://tests/lib/fun_numbers.gd")

var sent: Array = [] # [url, body] for every batch handed to the sender
var telemetry: TelemetryService = null
var settings_path := ""

func configure(on: bool) -> void:
	ProjectSettings.set_setting(TelemetryService.HOST_SETTING, TEST_HOST if on else "")
	ProjectSettings.set_setting(TelemetryService.KEY_SETTING, TEST_KEY if on else "")

func file_text() -> String:
	return FileAccess.get_file_as_string(settings_path) if FileAccess.file_exists(settings_path) else ""

func panel_of(main: Node) -> ConsentPanel:
	return main.get_node_or_null("FeelLayer/ConsentPanel") as ConsentPanel

func key(code: Key) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = true
	Input.parse_input_event(ev)
	await frames(1)
	ev.pressed = false
	Input.parse_input_event(ev)
	await frames(1)

func events() -> Array:
	var out := []
	for batch: Array in sent:
		var parsed: Variant = JSON.parse_string(batch[1])
		if parsed is Dictionary:
			out.append_array((parsed as Dictionary).get("batch", []))
	return out

func names_of(list: Array) -> Array:
	return list.map(func(e): return e.get("event", ""))

func run() -> void:
	telemetry = root.get_node_or_null("Telemetry") as TelemetryService
	if not check("the Telemetry autoload is running", telemetry != null):
		return
	telemetry.sender = func(url: String, body: String) -> void: sent.append([url, body])
	settings_path = "user://feel_telemetry_check_%d.cfg" % OS.get_process_id()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(settings_path))
	GameSettings.config_path = settings_path
	# another part of the game keeps its own section in the same file: it must survive everything below
	var other := ConfigFile.new()
	other.set_value("other_lane", "kept", 42)
	other.save(settings_path)

	# ---------- off by default ----------
	check("the project ships with no statistics host and no key", str(ProjectSettings.get_setting(TelemetryService.HOST_SETTING, "")) == "" and str(ProjectSettings.get_setting(TelemetryService.KEY_SETTING, "")) == "")
	FeelSettings.reset()
	configure(false)
	await boot(5)
	await sim_seconds(TelemetryService.SESSION_DELAY_S + 2.0)
	gm.red_tickets = 0
	gm.check_game_over()
	await frames(3)
	telemetry.flush()
	await unboot()
	check("with no host or key: no question, no anonymous id, no request, nothing in the settings file about it",
		sent.is_empty() and telemetry.sent_batches == 0 and FeelSettings.anonymous_id == "" and not file_text().contains("privacy") and not file_text().contains("anonymous"),
		"%d requests" % sent.size())

	# ---------- configured, unanswered: asked, nothing sent ----------
	configure(true)
	await boot(6)
	var panel := panel_of(main_node)
	check("configured and unanswered, the question shows when the match starts", panel != null and panel.visible and panel.yes_button != null)
	if panel:
		var rect := panel.panel.get_global_rect()
		var banner := (main_node.get_node("HUD/TopBanner") as Control).get_global_rect()
		check("the question sits under the banner and does not stop the match (the match clock runs)", rect.position.y >= banner.end.y and not paused, str(rect))
	var clock_then := gm.match_time
	await sim_seconds(TelemetryService.SESSION_DELAY_S + 1.0)
	check("while it is unanswered nothing is queued or sent", sent.is_empty() and telemetry.queue.is_empty() and gm.match_time > clock_then + 30.0)
	await unboot()
	check("an unanswered question stores nothing (it is asked again next time)", FeelSettings.statistics_consent == FeelSettings.CONSENT_UNASKED and not file_text().contains("privacy"))

	# ---------- the answer is no ----------
	await boot(7)
	panel = panel_of(main_node)
	await key(KEY_N)
	check("N answers no and the panel is gone", panel_of(main_node) == null and FeelSettings.statistics_consent == FeelSettings.CONSENT_NO)
	await sim_seconds(TelemetryService.SESSION_DELAY_S + 1.0)
	gm.red_tickets = 0
	gm.check_game_over()
	await frames(3)
	telemetry.flush()
	check("after a no: no anonymous id, no request, the answer (and only the answer) in the file",
		sent.is_empty() and FeelSettings.anonymous_id == "" and file_text().contains("statistics=\"no\"") and not file_text().contains("anonymous_id"), file_text().replace("\n", " | "))
	await unboot()
	FeelSettings.load_from_disk()
	await boot(8)
	check("after an answer the question never comes back", panel_of(main_node) == null)
	await unboot()

	# ---------- the answer is yes ----------
	FeelSettings.reset()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(settings_path))
	other.save(settings_path)
	await boot(9)
	check("no anonymous id exists before the answer", FeelSettings.anonymous_id == "" and not file_text().contains("anonymous_id"))
	panel = panel_of(main_node)
	if panel:
		panel.yes_button.pressed.emit() # a click or a tap on Yes
	await frames(2)
	var made := FeelSettings.anonymous_id
	check("Yes makes one random anonymous id (128 bits, hex) and stores it with the answer",
		panel_of(main_node) == null and made.length() == 32 and made.is_valid_hex_number() and file_text().contains(made) and file_text().contains("statistics=\"yes\""))
	var switch := main_node.get_node_or_null("PauseMenu/Root/Panel/Rows/StatisticsSwitch") as CheckButton
	check("the pause menu has a statistics switch that shows the answer", switch != null and switch.button_pressed)
	await sim_seconds(TelemetryService.SESSION_DELAY_S + 1.0)
	# a settings change in the pause menu
	var menu: PauseMenu = main_node.get_node("PauseMenu")
	menu.open()
	await frames(1)
	menu.volume_slider.value = 0.35
	menu.close()
	await frames(2)
	# the player takes a flag and a kill, then the match is decided
	var p := player()
	var foe: BaseCharacter = team_units(BaseCharacter.Team.RED).filter(func(c): return not c.health_component.is_dead)[0] # a dead one waits for its wave
	gm.scores[p].flags += 1
	foe.health_component.take_damage(1000.0, true, p, head_point(foe))
	gm.red_tickets = 0
	# Decided by tickets, through end_match: check_game_over() alone lets the arc's overtime hold the end whenever a red
	# unit stands in a zone red does not own (scripts/arc/match_arc.gd holds_end), and whether one does at this frame
	# is luck of the bots' routes (feature intfix4, 2026-11-23: red at 0 tickets went to overtime, no match_end was sent).
	gm.end_match(true)
	await frames(3)
	var got := events()
	var by_name := {}
	for e: Dictionary in got:
		by_name[e["event"]] = e
	check("a yes sends session_start, settings_changed and match_end (the match had started before the yes)",
		by_name.has("session_start") and by_name.has("settings_changed") and by_name.has("match_end") and sent.size() >= 1, str(names_of(got)))
	var url_ok := sent.all(func(b): return b[0] == TEST_HOST + "/batch/")
	var bodies_ok := sent.all(func(b): return (JSON.parse_string(b[1]) as Dictionary).get("api_key") == TEST_KEY)
	check("batches go to <host>/batch/ with the public project key, in the PostHog batch shape", url_ok and bodies_ok and got.all(func(e): return e.has("event") and e.has("properties") and e.has("timestamp")))
	var session: Dictionary = by_name.get("session_start", {}).get("properties", {})
	check("session_start: renderer, platform, touch or not, screen class, fps bucket",
		session.get("renderer") in ["forward_plus", "mobile", "gl_compatibility", "dummy"] and session.get("platform") is String and session.get("touch") is bool
		and session.get("screen") in ["small", "medium", "large"] and TelemetryService.FPS_BUCKETS.map(func(b): return b[1]).has(session.get("fps")), str(session))
	var ending: Dictionary = by_name.get("match_end", {}).get("properties", {})
	check("match_end: finished, the winner, the seconds played and the player's own kills, deaths and captures",
		ending.get("outcome") == "finished" and ending.get("winner") == "blue" and int(ending.get("duration_s", -1)) >= 30 and int(ending.get("kills", 0)) == 1 and int(ending.get("captures", 0)) == 1 and int(ending.get("deaths", -1)) == 0, str(ending))
	var changed: Array = by_name.get("settings_changed", {}).get("properties", {}).get("changed", [])
	check("settings_changed names what changed, never the value", changed == ["volume"] and not str(by_name.get("settings_changed", {})).contains("0.35"), str(changed))
	# nothing personal: every event passes the statistics' schema (StatSchema: the id, bools, whole numbers, fixed words)
	var bad := []
	for e: Dictionary in FunNumbers.events_of(sent):
		bad.append_array(StatSchema.problems(e))
		if e["properties"].get("distinct_id") != made or e["properties"].get("$process_person_profile") != false:
			bad.append("%s: id or anonymous flag" % e["event"])
	check("every event is anonymous: the id, flags, numbers and fixed words only (no name, no address, no free text)", bad.is_empty() and not got.is_empty(), str(bad))
	await unboot()

	# a new match after a yes: match_start, and a match left early ends as "quit"
	sent.clear()
	await boot(10)
	check("the question does not come back after a yes", panel_of(main_node) == null)
	await sim_seconds(2.0)
	await unboot()
	got = events()
	by_name.clear()
	for e: Dictionary in got:
		by_name[e["event"]] = e
	check("a match left before its end sends match_start, then match_end as quit",
		by_name.has("match_start") and by_name.get("match_end", {}).get("properties", {}).get("outcome") == "quit", str(names_of(got)))

	# ---------- changing the answer to no in the pause menu ----------
	sent.clear()
	await boot(11)
	switch = main_node.get_node_or_null("PauseMenu/Root/Panel/Rows/StatisticsSwitch") as CheckButton
	if switch:
		switch.button_pressed = false
	await frames(2)
	check("switching statistics off in the pause menu drops the anonymous id, from memory and from the file",
		FeelSettings.anonymous_id == "" and FeelSettings.statistics_consent == FeelSettings.CONSENT_NO and not file_text().contains("anonymous_id") and file_text().contains("statistics=\"no\""))
	gm.red_tickets = 0
	gm.check_game_over()
	await frames(3)
	telemetry.flush()
	check("and nothing more is sent", sent.is_empty(), "%d requests" % sent.size())
	await unboot()
	var reread := ConfigFile.new()
	reread.load(settings_path)
	check("the settings file kept every other section through all of it (GameSettings.save keeps them too)", reread.get_value("other_lane", "kept", 0) == 42 and reread.has_section_key("settings", "master_volume"))

	# ---------- pure helpers ----------
	check("fps buckets and screen classes", TelemetryService.fps_bucket(12.0) == "under_20" and TelemetryService.fps_bucket(59.0) == "58_up" and TelemetryService.fps_bucket(33.0) == "30_44"
		and TelemetryService.screen_class(Vector2(844, 390)) == "small" and TelemetryService.screen_class(Vector2(1024, 768)) == "medium" and TelemetryService.screen_class(Vector2(1920, 1080)) == "large")

	configure(false)
	FeelSettings.reset()
	GameSettings.config_path = ""
	DirAccess.remove_absolute(ProjectSettings.globalize_path(settings_path))
