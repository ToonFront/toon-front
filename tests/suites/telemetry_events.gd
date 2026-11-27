extends "res://tests/lib/test_case.gd"
# The statistics' new events (GAME_DESIGN.md 16.2), the device's counts for the return rates and the one-tap vote on
# Results, with a recorder in place of the network (no check ever sends):
#   A. with no key, or before a yes, a whole match (shot, kill, capture, death, Results, Play Again) sends and stores
#      nothing: no id, no counts, no arm, and Results ask no question;
#   B. after a yes: match_start with the device's counts, first_match_step, death on the 4 m grid, capture, match_end,
#      perf, the vote and results_choice; every payload passes the schema (bools, whole numbers, fixed words); the id
#      is renewed once it is 7 days old; a no deletes the counts;
#   C. a simulated week of ten devices: day-1 and day-7 return, back within a week, the second-match rate and
#      matches per session, computed from the events alone, equal the plan's; the arm is half and half and stays;
#   D. the vote is optional: Play Again and leaving work without it, one tap sends one answer, and "The Commander"
#      shows only after a commander line (match 1 runs with feature voice's voice=off, so it has none).
# The new game classes are reached by path or by name at run time, so on a tree without them the checks FAIL
# instead of the suite failing to parse.

const FunNumbers := preload("res://tests/lib/fun_numbers.gd")
const TEST_HOST := "https://statistics.invalid"
const TEST_KEY := "phc_test_public_key"
const SCHEMA_PATH := "res://scripts/stats/stat_schema.gd"
const COUNTERS_PATH := "res://scripts/stats/device_counters.gd"
const VOTE_SET_PATH := "res://data/stats/end_vote.tres"
const DAY_S := 86400.0
## Where the player dies: the death must say cell (3, -3) and nothing finer
const DEATH_AT := Vector3(13.7, 1.0, -9.2)
## What MatchStats would say about a match (the week's matches are started by hand)
const MATCH_PROPS := {"difficulty": "normal", "map": "cove", "mode": "conquest", "size": 5, "humans": 1, "bots": 9, "net": "offline",
	"party_size": 1, "joined_via": "direct"}
## Ten devices: each launch is [UTC day from the start of the week, matches started]
const WEEK_PLAN := [
	[[0, 2], [0, 1], [1, 1], [7, 1]], # back on day 1 and on day 7
	[[0, 1], [1, 3]],                 # back on day 1
	[[0, 3], [3, 1]],                 # back within the week (day 3)
	[[0, 1]],                         # never back
	[[0, 2], [7, 2]],                 # back on day 7
	[[0, 1], [9, 1]],                 # back only after the week
	[[1, 1], [2, 2]],                 # new on day 1, back the next day
	[[1, 2]],                         # new on day 1, never back
	[[0, 1], [0, 1]],                 # two launches on its first day, never back
	[[0, 4], [2, 1], [4, 1]],         # back twice within the week (counts once)
]

var sent: Array = [] # [url, body] for every batch handed to the sender
var telemetry: Node = null
var schema: GDScript = null
var settings_path := ""
var counts_path := ""
var made_paths: Array = [] # every device's settings and counts file, all removed at the end (the player's folder)
## The simulated clock, seconds since the epoch (UTC)
var clock_s: float = 20000.0 * DAY_S + 10.0 * 3600.0

func configure(on: bool) -> void:
	ProjectSettings.set_setting(TelemetryService.HOST_SETTING, TEST_HOST if on else "")
	ProjectSettings.set_setting(TelemetryService.KEY_SETTING, TEST_KEY if on else "")

func file_text(path: String) -> String:
	return FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else ""

func remove(path: String) -> void:
	if path != "" and FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

## A fresh device: no answer, no settings file, no counts
func fresh_device(path: String) -> void:
	FeelSettings.reset()
	GameSettings.config_path = path
	settings_path = path
	counts_path = path.get_basename() + "_statistics.cfg"
	made_paths.append_array([settings_path, counts_path])
	remove(settings_path)
	remove(counts_path)
	if telemetry.has_method("new_launch"):
		telemetry.call("new_launch")

## A whole-number property of the service (-1 where it has none)
func number(property: String) -> int:
	var value: Variant = telemetry.get(property)
	return int(value) if value != null else -1

func events_since(batch_index: int) -> Array:
	return FunNumbers.events_of(sent.slice(batch_index))

func names_of(list: Array) -> Array:
	return list.map(func(e: Dictionary) -> String: return e["event"])

func props_of(list: Array, event_name: String) -> Array:
	return FunNumbers.named(list, event_name).map(func(e: Dictionary) -> Dictionary: return e["properties"])

## Feature voice's switch for the matches booted from now on: "off" has no commander line, "" is the default voice
func set_voice(voice: String) -> void:
	var path := "res://scripts/commander_voice/commander_voice.gd"
	if ResourceLoader.exists(path):
		load(path).set("voice_override", voice)

func results_screen() -> Control:
	return main_node.get_node("GameOverScreen") as Control

func vote_node() -> Control:
	return results_screen().get_node_or_null("EndVote") as Control

func vote_buttons() -> Array:
	var vote := vote_node()
	if vote == null:
		return []
	return vote.find_children("Option_*", "Button", true, false).filter(func(b: Button) -> bool: return b.visible)

## Results' Play Again, as a click: the match reloads, on the next map of the rotation
func play_again() -> void:
	(results_screen().find_child("PlayAgainButton", true, false) as Button).pressed.emit()
	await frames(4)
	main_node = current_scene
	gm = main_node.get_node("GameManager")
	await frames(2)

## One match's moments, in order: a shot; a contested capture of flag A with a kill in it; the player's death at
## DEATH_AT; a mate's death (not the player's: no death event); red leads, then blue (a lead change); blue wins
func play_flow() -> void:
	await freeze_ai()
	for f: CapturePoint in flags():
		f.set_process(true)
	var p := player()
	p.attempt_shoot()
	var alpha: CapturePoint = flag("alpha")
	var reds: Array = team_units(BaseCharacter.Team.RED)
	var foe: BaseCharacter = reds[0]
	place(p, alpha.global_position + Vector3(1.0, 0.3, 0.0))
	place(foe, alpha.global_position + Vector3(-1.0, 0.3, 0.0))
	await sim_seconds(1.0) # both in the zone: contested
	foe.health_component.take_damage(1000.0, true, p, head_point(foe))
	await sim_seconds(CapturePoint.CAPTURE_TIME_BASE + 1.0)
	place(p, DEATH_AT)
	await frames(2)
	p.health_component.take_damage(1000.0, false, reds[1], body_point(p))
	var mate: BaseCharacter = team_units(BaseCharacter.Team.BLUE).filter(func(c: BaseCharacter) -> bool: return c != p)[0]
	mate.health_component.take_damage(1000.0, false, reds[1], body_point(mate))
	await frames(2)
	gm.red_tickets = gm.blue_tickets + 20
	gm.tickets_updated.emit(gm.blue_tickets, gm.red_tickets)
	await frames(2)
	gm.red_tickets = gm.blue_tickets - 45
	gm.tickets_updated.emit(gm.blue_tickets, gm.red_tickets)
	await frames(2)
	gm.red_tickets = 0
	gm.check_game_over()
	await frames(3)

func run() -> void:
	telemetry = root.get_node_or_null("Telemetry")
	if not check("the Telemetry autoload is running", telemetry != null):
		return
	telemetry.set("sender", func(url: String, body: String) -> void: sent.append([url, body]))
	telemetry.set("now_unix", func() -> float: return clock_s)
	schema = load(SCHEMA_PATH) as GDScript if ResourceLoader.exists(SCHEMA_PATH) else null
	var base := "user://telemetry_events_%d" % OS.get_process_id()

	# ---------- A. no key, or no yes: nothing sent, nothing stored, no question on Results ----------
	var cases := [["no key, though the player once said yes", false, "yes"], ["a key, the question still open", true, ""], ["a key, the answer no", true, "no"]]
	for i in cases.size():
		var label: String = cases[i][0]
		fresh_device("%s_a%d.cfg" % [base, i])
		configure(cases[i][1])
		if cases[i][2] != "":
			FeelSettings.set_statistics(cases[i][2] == "yes")
		var before := sent.size()
		await boot(30 + i)
		await play_flow()
		var asked := vote_node() != null
		await play_again()
		await sim_seconds(1.0)
		telemetry.call("flush")
		await unboot()
		MapRegistry.reset()
		check("%s: a whole match (shot, kill, capture, death, Results, Play Again) sends nothing" % label, sent.size() == before, "%d batches" % (sent.size() - before))
		check("%s: Results ask no question" % label, not asked)
		check("%s: nothing stored for the statistics (no counts file, no id unless an old yes made one, no arm)" % label,
			not FileAccess.file_exists(counts_path) and (cases[i][2] == "yes" or not file_text(settings_path).contains("anonymous_id")) and telemetry.get("counters") == null)

	# ---------- B. a yes in the first match ----------
	fresh_device(base + "_b.cfg")
	configure(true)
	var start := sent.size()
	set_voice("off") # match 1 has no commander line (part D); the next matches speak again
	await boot(40)
	player().attempt_shoot() # reached before the yes: held in memory only
	await frames(2)
	check("before the yes: nothing queued or sent, and nothing stored: no counts file, no id, no arm",
		sent.size() == start and (telemetry.get("queue") as Array).is_empty() and not FileAccess.file_exists(counts_path)
		and FeelSettings.anonymous_id == "" and not file_text(settings_path).contains("anonymous_id") and not file_text(settings_path).contains("arm"))
	var panel := main_node.get_node_or_null("FeelLayer/ConsentPanel") as ConsentPanel
	if panel:
		panel.yes_button.pressed.emit()
	await frames(2)
	var made := FeelSettings.anonymous_id
	check("the yes makes the counts file, with the device's arm (a or b)", FileAccess.file_exists(counts_path)
		and (file_text(counts_path).contains("arm=\"a\"") or file_text(counts_path).contains("arm=\"b\"")), file_text(counts_path).replace("\n", " | "))
	telemetry.call("flush")
	var early := events_since(start)
	check("a yes during the first match sends its match_start and the steps it already reached (loaded, first_shot)",
		names_of(early).has("match_start") and props_of(early, "first_match_step").map(func(e: Dictionary) -> String: return e["step"]) == ["loaded", "first_shot"], str(names_of(early)))
	await play_flow()
	var first := events_since(start)
	var ms: Dictionary = props_of(first, "match_start")[0] if not props_of(first, "match_start").is_empty() else {}
	check("match_start: map, mode, size, humans, bots, net, party_size, joined_via",
		ms.get("map") == "cove" and ms.get("mode") == "conquest" and ms.get("size") == 5 and ms.get("humans") == 1 and ms.get("bots") == 9
		and ms.get("net") == "offline" and ms.get("party_size") == 1 and ms.get("joined_via") == "direct", str(ms))
	check("match_start: the device's counts for a new device's first match (day 0, first of the day, new, first launch, match 1) and its arm",
		ms.get("day_n") == "0" and ms.get("first_of_day") == true and ms.get("new_device") == true and ms.get("first_return") == false
		and ms.get("first_session") == true and ms.get("session_match") == 1 and ms.get("lifetime_matches") == "1" and ms.get("arm") in ["a", "b"], str(ms))
	var steps: Array = props_of(first, "first_match_step")
	check("first_match_step: loaded, first_shot, first_kill, first_capture, match_done, each once, in order, with a seconds bucket",
		steps.map(func(e: Dictionary) -> String: return e["step"]) == ["loaded", "first_shot", "first_kill", "first_capture", "match_done"]
		and steps.all(func(e: Dictionary) -> bool: return e.get("seconds") is String), str(steps))
	var deaths: Array = props_of(first, "death")
	var reds_weapon := ""
	var red_one := team_units(BaseCharacter.Team.RED)[1] as BaseCharacter
	if red_one.current_weapon:
		reds_weapon = red_one.current_weapon.scene_file_path.get_file().get_basename() # scenes/weapons/<id>.tscn
	check("death: one, the player's only (a mate's death sends none), in 4 m cell (3, -3), the killer's weapon, killer_is_bot, time alive, minute",
		deaths.size() == 1 and deaths[0].get("cell_x") == 3 and deaths[0].get("cell_z") == -3 and deaths[0].get("weapon") == reds_weapon and reds_weapon != ""
		and deaths[0].get("killer_is_bot") == true and deaths[0].get("alive") is String and deaths[0].get("minute") == 0 and deaths[0].get("map") == "cove", str(deaths))
	var captures: Array = props_of(first, "capture")
	check("capture: flag A, taken by the player while an enemy stood in it (contested), minute 0",
		captures.size() == 1 and captures[0].get("flag") == "a" and captures[0].get("contested") == true and captures[0].get("minute") == 0, str(captures))
	var flag_c: CapturePoint = flag("charlie")
	flag_c.current_owner = CapturePoint.OwnerTeam.BLUE
	flag_c.ownership_changed.emit(CapturePoint.OwnerTeam.BLUE, CapturePoint.OwnerTeam.NEUTRAL) # taken by nobody the player is
	telemetry.call("flush")
	check("a flag that turns blue without the player in it sends no capture", props_of(events_since(start), "capture").size() == 1)
	var me: Dictionary = props_of(first, "match_end")[0] if not props_of(first, "match_end").is_empty() else {}
	check("match_end: finished, a win, the margin and last lead change as words, the launch's match 1, input, map",
		me.get("outcome") == "finished" and me.get("result") == "win" and me.get("margin") == "60_up" and me.get("lead_change") == "under_60"
		and me.get("session_match") == 1 and me.get("input") == "pointer" and me.get("map") == "cove" and not me.has("quit_state"), str(me))
	var perfs: Array = props_of(first, "perf")
	check("perf at the end of the first match: fps, load time, ping (offline), disconnects, device class",
		perfs.size() == 1 and perfs[0].get("ping") == "offline" and perfs[0].get("disconnects") == 0 and perfs[0].get("device") == "desktop"
		and perfs[0].get("fps") is String and perfs[0].get("load") is String, str(perfs))

	# ---------- D. the vote on Results ----------
	var vote := vote_node()
	var set: Resource = load(VOTE_SET_PATH) if ResourceLoader.exists(VOTE_SET_PATH) else null
	var labels := vote_buttons().map(func(b: Button) -> String: return b.text)
	check("Results ask \"Best thing this match?\" with the options of data/stats/end_vote.tres, The Commander hidden (no commander line this match)",
		vote != null and set != null and labels == ["A fight", "My crew", "Nothing"] and str(vote.get("question").get("prompt")) == "Best thing this match?", str(labels))
	if vote:
		var panel_rect := (results_screen().get_node("Panel") as Control).get_global_rect()
		var rect := vote.get_global_rect()
		check("the vote sits under the results panel, on screen, and covers neither the panel nor Play Again",
			not rect.intersects(panel_rect) and Rect2(Vector2.ZERO, Vector2(root.size)).encloses(rect) and rect.size.x > 200.0, "%s vs %s" % [str(rect), str(panel_rect)])
		check("the vote takes no focus (Play Again keeps the keys)", vote_buttons().all(func(b: Button) -> bool: return b.focus_mode == Control.FOCUS_NONE))
		var mark := sent.size()
		vote_buttons()[0].pressed.emit() # "A fight"
		await frames(1)
		var hidden_after := vote_buttons().is_empty()
		(vote.find_child("Option_crew", true, false) as Button).pressed.emit() # a second tap on a hidden button
		await frames(1)
		telemetry.call("flush")
		var voted := props_of(events_since(mark), "best_thing_vote")
		var thanks := vote.find_child("Thanks", true, false) as Label
		check("one tap sends one best_thing_vote (fight, commander_spoke false, map, result, margin); the panel then only thanks",
			voted.size() == 1 and voted[0].get("choice") == "fight" and voted[0].get("commander_spoke") == false and voted[0].get("result") == "win"
			and voted[0].get("margin") == "60_up" and hidden_after and thanks != null and thanks.visible, str(voted))
	var before_again := sent.size()
	set_voice("")
	await play_again()
	telemetry.call("flush")
	var second := events_since(before_again)
	var choice: Array = props_of(second, "results_choice")
	check("Play Again sends results_choice stay, with the vote asked and answered, no share, no replay, seconds on Results",
		choice.size() == 1 and choice[0].get("choice") == "stay" and choice[0].get("vote") == "best_thing" and choice[0].get("voted") == true
		and choice[0].get("share") == false and choice[0].get("replay") == false and choice[0].get("seconds") is String, str(choice))
	var ms2: Dictionary = props_of(second, "match_start")[0] if not props_of(second, "match_start").is_empty() else {}
	check("the next match_start: match 2 of the first launch, joined by Play Again, not new, not the first of the day",
		ms2.get("session_match") == 2 and ms2.get("first_session") == true and ms2.get("joined_via") == "play_again" and ms2.get("new_device") == false
		and ms2.get("first_of_day") == false and ms2.get("lifetime_matches") == "2" and ms2.get("map") == String(MapRegistry.active().id), str(ms2))
	check("first_match_step only in the launch's first match", props_of(second, "first_match_step").is_empty())

	# match 2: a commander line, a loss; Results left without a vote
	if telemetry.has_method("note_commander_line"):
		telemetry.call("note_commander_line")
	gm.blue_tickets = 0
	gm.check_game_over()
	await frames(3)
	labels = vote_buttons().map(func(b: Button) -> String: return b.text)
	check("after a commander line Results offer \"The Commander\" too", labels == ["The Commander", "A fight", "My crew", "Nothing"], str(labels))
	var mark2 := sent.size()
	await unboot()
	telemetry.call("flush")
	var left := events_since(mark2)
	choice = props_of(left, "results_choice")
	check("Results left without a tap: results_choice leave, the vote asked and not answered, no vote event (the vote is skippable)",
		choice.size() == 1 and choice[0].get("choice") == "leave" and choice[0].get("voted") == false and choice[0].get("vote") == "best_thing"
		and props_of(left, "best_thing_vote").is_empty() and props_of(left, "fun_vote").is_empty(), str(names_of(left)))
	check("perf once a launch", props_of(events_since(start), "perf").size() == 1)

	# match 3: the device's third match asks the fun question, 1-5
	MapRegistry.reset()
	await boot(41)
	gm.red_tickets = 0
	gm.check_game_over()
	await frames(3)
	labels = vote_buttons().map(func(b: Button) -> String: return b.text)
	check("on the device's third match Results ask \"How fun was that match?\" 1-5 (one match in three)", labels == ["1", "2", "3", "4", "5"], str(labels))
	var mark3 := sent.size()
	if vote_node():
		(vote_node().find_child("Option_4", true, false) as Button).pressed.emit()
	await frames(1)
	telemetry.call("flush")
	var fun: Array = props_of(events_since(mark3), "fun_vote")
	check("a tap on 4 sends fun_vote score 4 with map, mode, result and margin", fun.size() == 1 and fun[0].get("score") == 4 and fun[0].get("result") == "win" and fun[0].get("mode") == "conquest", str(fun))
	await unboot()

	# match 4: quit while far behind
	await boot(42)
	await sim_seconds(1.0)
	gm.blue_tickets = gm.red_tickets - 60
	gm.tickets_updated.emit(gm.blue_tickets, gm.red_tickets)
	var mark4 := sent.size()
	await unboot()
	telemetry.call("flush")
	var quit := props_of(events_since(mark4), "match_end")
	check("a match left before its end: match_end quit, no winner, its minute and \"behind\"; no results_choice",
		quit.size() == 1 and quit[0].get("outcome") == "quit" and quit[0].get("result") == "none" and quit[0].get("quit_minute") == 0
		and quit[0].get("quit_state") == "behind" and props_of(events_since(mark4), "results_choice").is_empty(), str(quit))

	# ---------- B. the schema and privacy over every event so far ----------
	var all_events := events_since(start)
	var problems := []
	for e: Dictionary in all_events:
		problems.append_array(schema.problems(e) if schema else ["no StatSchema"])
	check("every event since the yes passes the schema: known event, known keys, bools, whole numbers in range, fixed words, map and weapon ids",
		problems.is_empty() and all_events.size() >= 20, "%d events, %s" % [all_events.size(), str(problems.slice(0, 6))])
	var fractions := sent.slice(start).filter(func(b: Array) -> bool: return RegEx.create_from_string("\\d\\.\\d").search(b[1]) != null)
	check("no number with a fraction in any batch (positions only as 4 m cells), and the death's coordinates appear nowhere",
		fractions.is_empty() and not sent.slice(start).any(func(b: Array) -> bool: return b[1].contains("13.7") or b[1].contains("-9.2")))
	check("the schema refused nothing the game sent", number("dropped") == 0, str(number("dropped")))
	var ids := {}
	for e: Dictionary in all_events:
		ids[e["properties"]["distinct_id"]] = true
	check("one id for the device, the one the yes made (32 hex digits); none before the yes", ids.keys() == [made] and made.length() == 32)
	if schema:
		var item := func(event: String, props: Dictionary) -> Dictionary:
			var full := props.duplicate()
			full.merge({"distinct_id": made, "$process_person_profile": false, "$geoip_disable": true, "$lib": "toon-front"})
			return {"event": event, "properties": full, "timestamp": "2026-11-22T10:00:00Z"}
		var good: Dictionary = item.call("capture", {"map": "cove", "flag": "a", "contested": false, "minute": 3})
		var bad_cases := {
			"free text in a word": item.call("capture", {"map": "Smuggler's Cove", "flag": "a", "contested": false, "minute": 3}),
			"a coordinate": item.call("death", {"map": "cove", "cell_x": 12.5, "cell_z": -3, "weapon": "pug_pistol", "killer_is_bot": true, "alive": "0_9", "minute": 1}),
			"a name": item.call("capture", {"map": "cove", "flag": "a", "contested": false, "minute": 3, "name": "Ann"}),
			"a weapon's display name": item.call("death", {"map": "cove", "cell_x": 1, "cell_z": -3, "weapon": "Pug Pistol", "killer_is_bot": true, "alive": "0_9", "minute": 1}),
			"an unknown event": item.call("chat", {}),
			"a missing property": item.call("capture", {"map": "cove", "flag": "a", "minute": 3}),
			"a vote option not in the data": item.call("best_thing_vote", {"choice": "the_sea", "commander_spoke": false, "map": "cove", "mode": "conquest", "result": "win", "margin": "0_9"}),
		}
		var let_through := bad_cases.keys().filter(func(k: String) -> bool: return (schema.problems(bad_cases[k]) as Array).is_empty())
		check("the schema refuses free text, a coordinate, a name, a display name, an unknown event, a missing property, a vote option not in the data",
			let_through.is_empty() and (schema.problems(good) as Array).is_empty(), "let through: %s; good: %s" % [str(let_through), str(schema.problems(good))])
		var queued := (telemetry.get("queue") as Array).size()
		var dropped := number("dropped")
		telemetry.call("track", "capture", {"map": "cove", "flag": "a", "contested": false, "minute": 3, "name": "Ann"})
		check("track() drops an event the schema refuses: it is never queued", (telemetry.get("queue") as Array).size() == queued and number("dropped") == dropped + 1)
		telemetry.set("dropped", dropped)
	else:
		check("the schema exists (scripts/stats/stat_schema.gd)", false)

	# ---------- B. the id lives at most 7 days ----------
	var day_zero := clock_s
	clock_s = day_zero + 6.0 * DAY_S
	var mark5 := sent.size()
	telemetry.call("track", "settings_changed", {"changed": ["volume"]})
	clock_s = day_zero + 7.0 * DAY_S
	telemetry.call("track", "settings_changed", {"changed": ["minimap"]})
	telemetry.call("flush")
	var week := events_since(mark5).map(func(e: Dictionary) -> String: return e["properties"]["distinct_id"])
	check("the id is kept 6 days and renewed on the day it is 7 days old (a new random id, stored in place of the old)",
		week.size() == 2 and week[0] == made and week[1] != made and week[1] == FeelSettings.anonymous_id and str(week[1]).length() == 32
		and not file_text(settings_path).contains(made), str(week))
	clock_s = day_zero

	# ---------- B. a no deletes the counts ----------
	telemetry.call("answer", false)
	check("a no deletes the counts file and the id", not FileAccess.file_exists(counts_path) and FeelSettings.anonymous_id == "" and not file_text(settings_path).contains("anonymous_id"))

	# ---------- C. a simulated week of ten devices ----------
	if not telemetry.has_method("track_match_start"):
		check("the device's counts (TelemetryService.track_match_start, DeviceCounters)", false, "missing")
	else:
		await simulated_week(base)

	configure(false)
	FeelSettings.reset()
	GameSettings.config_path = ""
	telemetry.set("now_unix", Time.get_unix_time_from_system)
	for path in made_paths:
		remove(path)
	var leftover := own_files(base)
	check("the suite leaves none of its device files in the user folder (in-process, that is the player's own folder)",
		made_paths.size() > 0 and leftover.is_empty(), "%d device files made, %d left: %s" % [made_paths.size(), leftover.size(), ", ".join(leftover)])

## The files of this run's devices still in user:// (every device path starts with `base`)
func own_files(base: String) -> PackedStringArray:
	var out := PackedStringArray()
	for f in DirAccess.get_files_at("user://"):
		if f.begins_with(base.get_file()):
			out.append(f)
	return out

func simulated_week(base: String) -> void:
	var week_start := 20100
	var mark := sent.size()
	var per_device: Array = [] # each device's [match_start properties], in order
	for d in WEEK_PLAN.size():
		fresh_device("%s_week%d.cfg" % [base, d])
		configure(true)
		var plan: Array = WEEK_PLAN[d]
		clock_s = (week_start + int(plan[0][0])) * DAY_S + 9.0 * 3600.0
		telemetry.call("answer", true)
		var from := sent.size()
		for s in plan.size():
			if s > 0:
				telemetry.call("new_launch") # the game closed and opened again
			for m in int(plan[s][1]):
				clock_s = (week_start + int(plan[s][0])) * DAY_S + (9.0 + s * 0.5) * 3600.0 + m * 600.0
				telemetry.call("track_match_start", MATCH_PROPS)
			telemetry.call("flush")
		per_device.append(props_of(events_since(from), "match_start"))
		remove(counts_path)
		remove(settings_path)
	var events := events_since(mark)

	# one device, launch by launch: [day_n, first_of_day, new_device, first_return, session_match, first_session, lifetime]
	var want := [["0", true, true, false, 1, true, "1"], ["0", false, false, false, 2, true, "2"], ["0", false, false, false, 1, false, "3_5"],
		["1", true, false, true, 1, false, "3_5"], ["7", true, false, false, 1, false, "3_5"]]
	var got: Array = per_device[0].map(func(p: Dictionary) -> Array: return [p.get("day_n"), p.get("first_of_day"), p.get("new_device"), p.get("first_return"),
		p.get("session_match"), p.get("first_session"), p.get("lifetime_matches")])
	check("one device's week, match by match: days since its first, first of the day, new, first return, match of the launch, first launch, lifetime count",
		got == want, str(got))
	var arms_kept := per_device.all(func(list: Array) -> bool: return not list.is_empty() and list.all(func(p: Dictionary) -> bool: return p.get("arm") == list[0].get("arm")))
	check("each device keeps its arm in every launch", arms_kept)

	# the rates from the events alone against the plan
	var cohort_size := {}
	var back := {"d1": {}, "d7": {}, "week": {}}
	var first_launches := 0
	var first_with_two := 0
	var launches := 0
	var matches := 0
	for plan: Array in WEEK_PLAN:
		var first_day: int = plan[0][0]
		cohort_size[first_day] = int(cohort_size.get(first_day, 0)) + 1
		var days := plan.map(func(launch: Array) -> int: return launch[0])
		for key: String in back:
			var hit := days.has(first_day + 1) if key == "d1" else days.has(first_day + 7) if key == "d7" else days.any(func(x: int) -> bool: return x > first_day and x <= first_day + 7)
			if hit:
				back[key][first_day] = int(back[key].get(first_day, 0)) + 1
		first_launches += 1
		first_with_two += 1 if int(plan[0][1]) >= 2 else 0
		for launch: Array in plan:
			launches += 1
			matches += int(launch[1])
	var wrong := []
	for cohort: int in cohort_size:
		var expect_d1: float = float(back["d1"].get(cohort, 0)) / cohort_size[cohort]
		var expect_d7: float = float(back["d7"].get(cohort, 0)) / cohort_size[cohort]
		var expect_week: float = float(back["week"].get(cohort, 0)) / cohort_size[cohort]
		var got_d1 := FunNumbers.day_n_return(events, week_start + cohort, 1)
		var got_d7 := FunNumbers.day_n_return(events, week_start + cohort, 7)
		var got_week := FunNumbers.week_return(events, week_start + cohort)
		if not is_equal_approx(got_d1, expect_d1) or not is_equal_approx(got_d7, expect_d7) or not is_equal_approx(got_week, expect_week):
			wrong.append("cohort %d: D1 %.3f/%.3f D7 %.3f/%.3f week %.3f/%.3f" % [cohort, got_d1, expect_d1, got_d7, expect_d7, got_week, expect_week])
	check("day-1 return, day-7 return and back-within-a-week of each day's new devices, from the counts alone, equal the plan (D1 2/8, D7 2/8, week 5/8 on day 0)",
		wrong.is_empty() and cohort_size.size() == 2, str(wrong))
	near("second-match rate in the first launch (F1), from session_match and first_session", FunNumbers.second_match_rate(events), float(first_with_two) / first_launches, 0.0001)
	near("matches per launch, from session_match", FunNumbers.matches_per_session(events), float(matches) / launches, 0.0001)
	var ids := {}
	for e: Dictionary in events:
		var id: String = e["properties"]["distinct_id"]
		var day := FunNumbers.day_of(e)
		ids[id] = [mini(day, ids.get(id, [day, day])[0]), maxi(day, ids.get(id, [day, day])[1])]
	check("no id is sent over more than 7 days (a device back on day 7 or 9 carries a new one)",
		ids.values().all(func(span: Array) -> bool: return span[1] - span[0] < 7) and ids.size() > WEEK_PLAN.size(), "%d ids" % ids.size())

	# the arm: drawn half and half from the system's random source, never from the seeded game RNG
	if ResourceLoader.exists(COUNTERS_PATH):
		var counters_script := load(COUNTERS_PATH) as GDScript
		seed(7)
		var before := randi()
		seed(7)
		var a := 0
		for i in 200:
			var c: RefCounted = counters_script.new("")
			c.call("begin_session")
			a += 1 if c.get("arm") == "a" else 0
		between("arm a's share over 200 devices (half and half)", a / 200.0, 0.35, 0.65)
		check("drawing arms leaves the seeded game RNG where it was", randi() == before)
	else:
		check("DeviceCounters exists (scripts/stats/device_counters.gd)", false)
