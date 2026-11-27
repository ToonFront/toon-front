class_name MatchStats
extends RefCounted
# One match as the statistics see it (GAME_DESIGN.md 16.2). TelemetryService.bind_match makes one for every match
# where statistics are configured. It listens to what the match already announces and sends, only while the player
# said yes (StatSchema holds what each event may carry):
#   match_start       map, mode, size, humans, bots, net, difficulty, party_size, joined_via, and the device's counts
#                     and test arm (DeviceCounters)
#   first_match_step  the device's first launch, its first match: loaded, first_shot, first_kill, first_capture,
#                     match_done, each once, with the seconds since the launch as a bucket
#   death             the player's own: the 4 m grid cell, the killer's weapon, killer_is_bot, time alive, minute
#   capture           a flag that turned the player's colour with the player in it: flag, contested on the way, minute
#   match_end         outcome, winner, seconds, own kills / deaths / captures, result, margin, last lead change, the
#                     launch's match number, input; a quit adds its minute and whether the team was ahead
#   fun_vote, best_thing_vote  the one-tap question on Results (EndVote): optional
#   results_choice    what the player did on Results: stay (Play Again), home, leave (closed or left the match), timeout
#                     (none on the base: a Results countdown would send it); share and replay pressed; the vote
#   perf              once a launch, at the end of its first match (TelemetryService.send_perf)
# A match that started before the yes sends its match_start and its first steps at the yes.
# Arc fields for after the arc lane's merge (overtime, reprieve, final stand, Play of the Match): docs/PLAYTEST.md.

var telemetry: TelemetryService = null
var gm: GameManager = null
var main: Node = null
var player: BaseCharacter = null
## The player's score row (held here: a match being torn down forgets its units first)
var own: GameManager.Score = null
## Commander radio lines shown to the player in this match (TelemetryService.note_commander_line)
var commander_lines: int = 0
## The end-of-match question, while Results show one
var vote: EndVote = null

var _team: int = BaseCharacter.Team.BLUE
var _joined_via: String = ""
var _first_match: bool = false
var _start_sent: bool = false
var _done: bool = false
var _spawned_at: float = 0.0
var _lead: int = 0 # +1 blue leads, -1 red leads (the last side that led)
var _lead_changed_at: float = -1.0
var _contested: Dictionary = {} # CapturePoint -> contested since it last turned a colour
var _steps: Dictionary = {} # step -> seconds since the launch, reached (held in memory until the yes)
var _steps_sent: Dictionary = {}
var _results_ms: int = -1
var _choice_sent: bool = false
var _share: bool = false
var _replay: bool = false
var _voted: bool = false
var _vote_question: String = "none"

func _init(service: TelemetryService, game_manager: GameManager) -> void:
	telemetry = service
	gm = game_manager
	main = gm.get_parent()
	_first_match = service.matches_bound == 1
	_joined_via = service.next_joined_via
	service.next_joined_via = "restart" # unless Results' Play Again says otherwise
	gm.player_spawned.connect(_on_player_spawned)
	gm.unit_killed.connect(_on_unit_killed)
	gm.unit_respawned.connect(_on_unit_respawned)
	gm.tickets_updated.connect(_on_tickets)
	gm.match_ended.connect(_on_match_ended)
	gm.tree_exiting.connect(_on_left)
	service.statistics_on.connect(_on_statistics_on)
	_start.call_deferred() # after GameManager.start_match (deferred before us) has spawned the units and read the flags

## What match_start says about the match (the device's counts are added by TelemetryService.track_match_start)
func start_properties() -> Dictionary:
	var humans := 0
	var bots := 0
	for unit: BaseCharacter in gm.scores:
		if unit.get_node_or_null("BotBrain"):
			bots += 1
		else:
			humans += 1
	return {"difficulty": GameSettings.difficulty, "map": map_id(), "mode": "conquest", "size": maxi(1, ceili((humans + bots) / 2.0)),
		"humans": humans, "bots": bots, "net": "client" if gm.net_role == GameManager.NetRole.CLIENT else "offline",
		# no parties yet: a party of one (the front door's rooms will set it)
		"party_size": 1, "joined_via": _joined_via if _joined_via != "" else ("link" if gm.net_role == GameManager.NetRole.CLIENT else "direct")}

func map_id() -> String:
	return String(MapRegistry.active().id)

func minute() -> int:
	return clampi(int(gm.match_time / 60.0), 0, 120)

## The window is closing (TelemetryService): a match still running ends as a quit, Results left as "leave"
func closing() -> void:
	if not _done and is_instance_valid(gm):
		_end("quit", "none")
	_leave_results()

func _start() -> void:
	if not is_instance_valid(gm):
		return
	telemetry.note_loaded()
	for flag: CapturePoint in gm.capture_points:
		_contested[flag] = false
		flag.state_changed.connect(_on_flag_state.bind(flag))
		flag.ownership_changed.connect(_on_flag_changed.bind(flag))
	_send_start()
	_step("loaded")

func _send_start() -> void:
	if not _start_sent and is_instance_valid(gm) and telemetry.track_match_start(start_properties()):
		_start_sent = true

func _on_statistics_on() -> void:
	if not _done:
		_send_start()
	_send_steps()

func _on_player_spawned(spawned: Player) -> void:
	player = spawned
	own = gm.scores.get(spawned)
	_team = spawned.team
	_spawned_at = gm.match_time
	for weapon: WeaponBase in spawned.weapons:
		weapon.shot_fired.connect(func(_blazing: bool) -> void: _step("first_shot"))

# ---- the match's events -------------------------------------------------------------------

func _on_unit_respawned(unit: BaseCharacter) -> void:
	if unit == player:
		_spawned_at = gm.match_time

func _on_flag_state(flag: CapturePoint) -> void:
	if flag.is_contested:
		_contested[flag] = true

func _on_unit_killed(victim: BaseCharacter, killer: BaseCharacter, _is_headshot: bool) -> void:
	if player == null:
		return
	if killer == player and victim.team != _team:
		_step("first_kill")
	if victim != player:
		return
	var cell := StatSchema.grid_cell(victim.global_position)
	telemetry.track("death", {"map": map_id(), "cell_x": clampi(cell.x, -128, 128), "cell_z": clampi(cell.y, -128, 128),
		"weapon": _weapon_id(killer), "killer_is_bot": killer != null and killer.get_node_or_null("BotBrain") != null,
		"alive": StatSchema.bucket(gm.match_time - _spawned_at, StatSchema.ALIVE_SECONDS), "minute": minute()})

func _on_flag_changed(new_owner: CapturePoint.OwnerTeam, _old_owner: CapturePoint.OwnerTeam, flag: CapturePoint) -> void:
	if new_owner == CapturePoint.OwnerTeam.NEUTRAL:
		return
	var was_contested: bool = _contested.get(flag, false)
	_contested[flag] = false
	if player == null or not is_instance_valid(player) or new_owner != CapturePoint.owner_for_team(_team) or not flag.occupants_of(new_owner).has(player):
		return
	_step("first_capture")
	telemetry.track("capture", {"map": map_id(), "flag": flag.short_name.to_lower(), "contested": was_contested, "minute": minute()})

# A lead change: the side ahead on tickets is another than the side that last led (the spawn's ticket costs at
# second 0 do not count)
func _on_tickets(blue: int, red: int) -> void:
	if gm.match_time <= 0.0 or blue == red:
		return
	var leader := 1 if blue > red else -1
	if _lead != 0 and leader != _lead:
		_lead_changed_at = gm.match_time
	_lead = leader

func _on_match_ended(winner_is_blue: bool) -> void:
	_step("match_done")
	telemetry.send_perf() # before match_end, whose flush sends both
	_end("finished", "blue" if winner_is_blue else "red")
	_results_ms = Time.get_ticks_msec()
	_offer_results()

func _on_left() -> void:
	if not _done:
		_end("quit", "none")
	if _results_ms >= 0 and not _choice_sent:
		# Play Again reloads the scene from its own handler, which runs before ours: wait for the next frame, by then
		# its "stay" has been sent (the lambda holds this object until then)
		telemetry.get_tree().process_frame.connect(func() -> void: _leave_results(), CONNECT_ONE_SHOT)

func _end(outcome: String, winner: String) -> void:
	_done = true
	var props := {"outcome": outcome, "winner": winner, "duration_s": clampi(roundi(gm.match_time), 0, 7200),
		"kills": mini(own.kills, 999) if own else 0, "deaths": mini(own.deaths, 999) if own else 0, "captures": mini(own.flags, 99) if own else 0,
		"map": map_id(), "result": _result(winner), "margin": _margin(), "session_match": _session_match(),
		"lead_change": "never" if _lead_changed_at < 0.0 else StatSchema.bucket(gm.match_time - _lead_changed_at, StatSchema.LEAD_CHANGE_SECONDS),
		"input": "touch" if _touch_used() else "pointer"}
	if outcome == "quit":
		props["quit_minute"] = minute()
		props["quit_state"] = _quit_state()
	telemetry.track("match_end", props)
	telemetry.flush()

# ---- Results --------------------------------------------------------------------------------

func _offer_results() -> void:
	var screen: Control = null
	if is_instance_valid(main):
		screen = main.get("game_over_screen") as Control
	if screen == null:
		return
	var play_again := screen.find_child("PlayAgainButton", true, false) as Button
	if play_again:
		play_again.pressed.connect(_choose.bind("stay"))
	# a share button, when Results get one, is found by its name
	var share := screen.find_child("ShareButton", true, false) as Button
	if share:
		share.pressed.connect(func() -> void: _share = true)
	var replay := main.get_node_or_null("MatchReplay")
	if replay and replay.has_signal("started"):
		replay.connect("started", func() -> void: _replay = true)
	if not telemetry.enabled():
		return
	var question := EndVote.pick(telemetry.counters.matches if telemetry.counters else 0)
	if question:
		vote = EndVote.create(screen, question, {"commander_speaks": commander_lines > 0})
		vote.voted.connect(_on_voted)
		_vote_question = question.id

func _on_voted(_question_id: String, option_id: String) -> void:
	_voted = true
	var q := vote.question
	var props := {q.property: option_id.to_int() if q.numeric else option_id, "map": map_id(), "mode": "conquest",
		"result": _result(_winner()), "margin": _margin()}
	if q.option_needs.has("commander_speaks"):
		props["commander_spoke"] = commander_lines > 0
	telemetry.track(q.event, props)

func _choose(choice: String) -> void:
	if _choice_sent or _results_ms < 0:
		return
	_choice_sent = true
	if choice == "stay":
		telemetry.next_joined_via = "play_again"
	telemetry.track("results_choice", {"choice": choice, "share": _share, "replay": _replay, "vote": _vote_question, "voted": _voted,
		"seconds": StatSchema.bucket((Time.get_ticks_msec() - _results_ms) / 1000.0, StatSchema.RESULTS_SECONDS)})
	telemetry.flush()

func _leave_results() -> void:
	if _results_ms >= 0:
		_choose("leave")

# ---- helpers ----------------------------------------------------------------------------------

func _winner() -> String:
	if not is_instance_valid(gm) or not gm.is_game_over:
		return "none"
	return "blue" if gm.blue_tickets > 0 else "red"

func _result(winner: String) -> String:
	if winner == "none":
		return "none"
	return "win" if (winner == "blue") == (_team == BaseCharacter.Team.BLUE) else "loss"

func _margin() -> String:
	return StatSchema.bucket(absi(gm.blue_tickets - gm.red_tickets), StatSchema.MARGIN_TICKETS)

# Ahead or behind by more than a tenth of the starting tickets (at least 10), else close
func _quit_state() -> String:
	var lead := (gm.blue_tickets - gm.red_tickets) * (1 if _team == BaseCharacter.Team.BLUE else -1)
	if absi(lead) <= maxi(10, gm.starting_tickets / 10):
		return "close"
	return "ahead" if lead > 0 else "behind"

func _session_match() -> int:
	return mini(telemetry.counters.session_matches, StatSchema.SESSION_MATCH_CAP) if telemetry.counters else 0

func _touch_used() -> bool:
	if not is_instance_valid(main):
		return false
	var touch := main.get("touch_controls") as Node
	return touch != null and bool(touch.get("active"))

# The killer's gun by its scene's file name (scenes/weapons/<id>.tscn: peashooter_smg, pug_pistol), "none" without one
func _weapon_id(killer: BaseCharacter) -> String:
	if killer == null or not is_instance_valid(killer) or killer.current_weapon == null:
		return "none"
	var file := killer.current_weapon.scene_file_path.get_file().get_basename()
	return file if file != "" else "none"

# first_match_step: only the launch's first match, sent in the device's first launch
func _step(step: String) -> void:
	if not _first_match or _steps.has(step):
		return
	_steps[step] = telemetry.clock()
	_send_steps()

func _send_steps() -> void:
	if _steps.is_empty() or not telemetry.enabled():
		return
	telemetry.ensure_session()
	if not telemetry.counters.first_session():
		return
	for step: String in StatSchema.STEPS:
		if _steps.has(step) and not _steps_sent.has(step):
			_steps_sent[step] = true
			telemetry.track("first_match_step", {"step": step, "seconds": StatSchema.bucket(_steps[step], StatSchema.STEP_SECONDS)})
