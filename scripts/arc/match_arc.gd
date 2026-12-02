class_name MatchArc
extends Node
# The end of a match (GAME_DESIGN.md section 8): the final stand, overtime with its one-time reprieve and the time cap,
# plus the log that the results line, the Play of the Match and the sim checks A1-A10 read (scripts/arc/arc_stats.gd).
# The rules run where the match is decided (offline and on a match server); a net client is told the state
# (scripts/arc/arc_net.gd) and only shows it.
#
#   final stand  a side falls to FINAL_STAND_SHARE of its start tickets, or the bleed would empty it within
#                FINAL_STAND_PROJECT_S: the match enters the final stand once, for good. Only the reading changes.
#   overtime     a side at 0 tickets does not lose while one of its living units stands in a zone it does not own
#                ("the flag is in play"). It cannot respawn. It loses when none of them stands in such a zone, or
#                after OVERTIME_SECONDS. One overtime a side a match.
#   reprieve     a capture by that side during its overtime gives it REPRIEVE_TICKETS, once a match (decision D10)
#   time cap     at TIME_CAP_SECONDS the match ends: the side with more tickets wins; equal tickets are a draw
#
# Each rule has its switch: the constant (0 = off) is the game's default; the same-named var on the node is what a
# test or a mode changes for one match.

signal final_stand_started(team: int)
signal overtime_started(team: int, flag_name: String)
## reason: "reprieve", "left_zone", "time_up", "both_out" or "match_over"
signal overtime_ended(team: int, reason: String)
signal reprieve_granted(team: int, tickets: int)
signal time_cap_reached()
## Anything a viewer shows changed (the banner, the music, the net)
signal changed()

const FINAL_STAND_SHARE: float = 0.2
const FINAL_STAND_PROJECT_S: float = 90.0
const OVERTIME_SECONDS: float = 30.0
const REPRIEVE_TICKETS: int = 10
const TIME_CAP_SECONDS: float = 900.0
## How a match ended (summary()["end_reason"]): tickets ran out; an overtime was lost (nobody left in a zone, its
## 30 s ran out, or the other side ran out too); the time cap
const END_REASONS: Array[String] = ["", "tickets", "overtime_left_zone", "overtime_time_up", "overtime_both_out", "time_cap"]
const NET_REFRESH_S: float = 1.0

var final_stand_share: float = FINAL_STAND_SHARE
var final_stand_project_s: float = FINAL_STAND_PROJECT_S
var overtime_seconds: float = OVERTIME_SECONDS
var reprieve_tickets: int = REPRIEVE_TICKETS
var time_cap_seconds: float = TIME_CAP_SECONDS

var gm: GameManager = null
## The side in its final stand (BaseCharacter.Team), -1 before
var final_stand_team: int = -1
var final_stand_at: float = -1.0
## The side in overtime, -1 when none
var overtime_team: int = -1
var overtime_left: float = 0.0
## The zone that keeps the overtime going (the first, west to east, with one of the side's units in it)
var overtime_flag: CapturePoint = null
var had_overtime: Array[bool] = [false, false]
## Match time of each side's reprieve, -1 = not given
var reprieve_at: Array[float] = [-1.0, -1.0]
var end_reason: String = ""
## 0 blue, 1 red, -1 while the match runs (and after a draw)
var winner: int = -1
var draw: bool = false
## The log: [t, blue, red] at every ticket change; the time of every kill; [team, start, end, reason] per overtime
var timeline: Array = []
var kill_times: PackedFloat32Array = PackedFloat32Array()
var overtimes: Array = []

var _flags: Array = []
var _net_clock: float = 0.0
var _potm: Variant = null

## Adds the arc to a match scene (Main calls it after NetBoot, which sets the match's net role)
static func attach(main: Node) -> MatchArc:
	var arc := MatchArc.new()
	arc.name = "MatchArc"
	arc.gm = main.get_node("GameManager") as GameManager
	arc.gm.arc = arc
	main.add_child(arc)
	if arc.gm.net_role != GameManager.NetRole.SERVER:
		# the Play of the Match is picked from the whole match: the recorder keeps all of it (about 100 KB a minute)
		# instead of its 10 s ring. Not on a server: there the recorder is a viewer node and goes.
		var recorder := main.get_node_or_null("ReplayRecorder") as ReplayRecorder
		if recorder:
			recorder.window = INF
		ArcBanner.attach(main, arc)
		MatchMusic.attach(main, arc)
		ArcResults.attach(main, arc)
		Finale.attach(main, arc) # lane finale: the quiet beat, the reveal and the rows after it (scripts/finale/)
	return arc

func _ready() -> void:
	_flags = NetBoot.flags_in_order(get_tree())
	for f: CapturePoint in _flags:
		f.ownership_changed.connect(_on_flag_owner.bind(f))
	gm.tickets_updated.connect(_on_tickets)
	gm.unit_killed.connect(func(_victim: BaseCharacter, _killer: BaseCharacter, _head: bool) -> void: kill_times.append(gm.match_time))
	gm.match_ended.connect(_on_match_ended)

func is_client() -> bool:
	return gm.net_role == GameManager.NetRole.CLIENT

func tickets(team: int) -> int:
	return gm.blue_tickets if team == BaseCharacter.Team.BLUE else gm.red_tickets

func start_tickets() -> int:
	return maxi(1, gm.starting_tickets)

func in_final_stand() -> bool:
	return final_stand_team >= 0

func in_overtime() -> bool:
	return overtime_team >= 0

func overtime_flag_name() -> String:
	return overtime_flag.short_name if overtime_flag else ""

# ---- the rules ----------------------------------------------------------------------------

## GameManager asks this when a side is at 0 tickets: true = the match goes on (or the arc has ended it itself)
func holds_end() -> bool:
	if gm.is_game_over or is_client():
		return false
	var blue_out := gm.blue_tickets <= 0
	var red_out := gm.red_tickets <= 0
	if in_overtime():
		if blue_out and red_out:
			_lose_overtime("both_out")
		return true
	if blue_out == red_out or overtime_seconds <= 0.0:
		return false # both out in the same frame: GameManager's rule decides, as it always did
	var team := BaseCharacter.Team.BLUE if blue_out else BaseCharacter.Team.RED
	if had_overtime[team]:
		return false
	var flag := flag_in_play(team)
	if flag == null:
		return false
	_start_overtime(team, flag)
	return true

## The first zone (west to east) the side does not own with one of its living units in it; null when none
func flag_in_play(team: int) -> CapturePoint:
	var mine := CapturePoint.owner_for_team(team as BaseCharacter.Team)
	for f: CapturePoint in _flags:
		if f.current_owner == mine:
			continue
		for unit: BaseCharacter in f.occupants_of(mine):
			if is_instance_valid(unit) and not unit.health_component.is_dead:
				return f
	return null

func _physics_process(delta: float) -> void:
	if gm == null or gm.is_game_over:
		return
	if is_client():
		overtime_left = maxf(0.0, overtime_left - delta) # shown only: the server's packets correct it
		return
	if timeline.is_empty() or timeline[-1][1] != gm.blue_tickets or timeline[-1][2] != gm.red_tickets:
		_on_tickets(gm.blue_tickets, gm.red_tickets) # a change made without the signal (a mode, a test) counts too
	_watch_final_stand()
	if in_overtime():
		overtime_left -= delta
		var flag := flag_in_play(overtime_team)
		if flag == null:
			_lose_overtime("left_zone")
		elif overtime_left <= 0.0:
			_lose_overtime("time_up")
		elif flag != overtime_flag:
			overtime_flag = flag
			changed.emit()
	if not gm.is_game_over and time_cap_seconds > 0.0 and gm.match_time >= time_cap_seconds:
		_time_cap()
	if gm.net_role == GameManager.NetRole.SERVER:
		_net_clock += delta
		if _net_clock >= NET_REFRESH_S:
			_net_clock = 0.0
			ArcNet.broadcast(self)

func _watch_final_stand() -> void:
	if in_final_stand():
		return
	for team: int in [BaseCharacter.Team.BLUE, BaseCharacter.Team.RED]:
		var left := tickets(team)
		var interval := GameManager.bleed_interval(gm.flags_held((1 - team) as BaseCharacter.Team))
		if left <= roundi(start_tickets() * final_stand_share) or (interval > 0.0 and left * interval <= final_stand_project_s):
			_enter_final_stand(team)
			return

func _enter_final_stand(team: int) -> void:
	final_stand_team = team
	final_stand_at = gm.match_time
	final_stand_started.emit(team)
	_changed()

func _start_overtime(team: int, flag: CapturePoint) -> void:
	overtime_team = team
	overtime_flag = flag
	overtime_left = overtime_seconds
	had_overtime[team] = true
	overtimes.append([team, gm.match_time, -1.0, ""])
	if not in_final_stand():
		_enter_final_stand(team) # a side that goes from above the bar to 0 at once still gets its final stand
	overtime_started.emit(team, flag.short_name)
	_changed()

func _close_overtime(reason: String) -> void:
	var team := overtime_team
	if team < 0:
		return
	overtime_team = -1
	overtime_flag = null
	overtime_left = 0.0
	if not overtimes.is_empty():
		overtimes[-1][2] = gm.match_time
		overtimes[-1][3] = reason
	overtime_ended.emit(team, reason)
	_changed()

## The side in overtime loses: the other side wins the match
func _lose_overtime(reason: String) -> void:
	var team := overtime_team
	_close_overtime(reason)
	end_reason = "overtime_" + reason
	gm.end_match(team == BaseCharacter.Team.RED)

func _on_flag_owner(new_owner: CapturePoint.OwnerTeam, _old_owner: CapturePoint.OwnerTeam, _flag: CapturePoint) -> void:
	if not in_overtime() or is_client() or new_owner != CapturePoint.owner_for_team(overtime_team as BaseCharacter.Team):
		return
	if reprieve_tickets <= 0 or reprieve_at[overtime_team] >= 0.0:
		return # no reprieve (switched off, or given already): the capture only moves the bleed
	var team := overtime_team
	reprieve_at[team] = gm.match_time
	if team == BaseCharacter.Team.BLUE:
		gm.blue_tickets = reprieve_tickets
	else:
		gm.red_tickets = reprieve_tickets
	gm.tickets_updated.emit(gm.blue_tickets, gm.red_tickets)
	reprieve_granted.emit(team, reprieve_tickets)
	_close_overtime("reprieve")

func _time_cap() -> void:
	end_reason = "time_cap"
	time_cap_reached.emit()
	if in_overtime():
		_close_overtime("match_over")
	gm.end_match(gm.blue_tickets > gm.red_tickets, gm.blue_tickets == gm.red_tickets)

# ---- the log ------------------------------------------------------------------------------

func _on_tickets(blue: int, red: int) -> void:
	if timeline.is_empty() or timeline[-1][1] != blue or timeline[-1][2] != red:
		timeline.append([gm.match_time, blue, red])

func _on_match_ended(winner_is_blue: bool) -> void:
	draw = draw or gm.is_draw
	winner = -1 if draw else (BaseCharacter.Team.BLUE if winner_is_blue else BaseCharacter.Team.RED)
	if end_reason == "":
		end_reason = "tickets"
	if in_overtime():
		_close_overtime("match_over")
	_changed()

func _changed() -> void:
	changed.emit()
	if gm.net_role == GameManager.NetRole.SERVER:
		_net_clock = 0.0
		ArcNet.broadcast(self)

## Everything the match arc knows about this match: the MATCH line of the sims, the results line, telemetry.
## `with_potm`: also pick the Play of the Match (it reads the whole recording: once, at the end)
func summary(with_potm: bool = true) -> Dictionary:
	var out := ArcStats.measure(timeline, kill_times, winner, gm.match_time, start_tickets())
	out["end_reason"] = end_reason
	out["final_stand_team"] = final_stand_team
	out["final_stand_s"] = gm.match_time - final_stand_at if final_stand_at >= 0.0 else -1.0
	out["overtimes"] = overtimes.duplicate(true)
	out["reprieves"] = reprieve_at.duplicate()
	out["reprieve_win"] = winner >= 0 and reprieve_at[winner] >= 0.0
	out["time_cap"] = end_reason == "time_cap"
	out["draw"] = draw
	if with_potm:
		out["potm_kind"] = play_of_match().get("kind", "none")
	return out

## The Play of the Match (scripts/arc/play_of_match.gd), picked once from the recorder's whole match; {} when the
## match had no moment worth it (or nothing recorded it)
func play_of_match() -> Dictionary:
	if _potm == null:
		var recorder := get_parent().get_node_or_null("ReplayRecorder") as ReplayRecorder
		var humans: Array = []
		for unit: BaseCharacter in gm.scores:
			if is_instance_valid(unit) and unit.is_player_controlled():
				humans.append(int(unit.get_meta(UnitState.META_ID, -1)))
		_potm = PlayOfMatch.choose(recorder.recording, humans) if recorder and gm.is_game_over else {}
	return _potm

# ---- a net client: the server's state -----------------------------------------------------

## The state as the server sent it (ArcNet.decode): signals fire for every step it moved
func apply_remote(state: Dictionary) -> void:
	var was_final := final_stand_team
	var was_overtime := overtime_team
	if state.end_reason != "":
		end_reason = state.end_reason
	if state.draw and not draw:
		draw = true
		winner = -1
	if state.final_stand_team >= 0 and was_final < 0:
		final_stand_team = state.final_stand_team
		final_stand_at = gm.match_time
		final_stand_started.emit(final_stand_team)
	for team in 2:
		if state.reprieved[team] and reprieve_at[team] < 0.0:
			reprieve_at[team] = gm.match_time
			reprieve_granted.emit(team, reprieve_tickets)
	if state.overtime_team != was_overtime and was_overtime >= 0:
		overtime_team = -1
		overtime_flag = null
		var reason := "match_over"
		if end_reason.begins_with("overtime_"):
			reason = end_reason.trim_prefix("overtime_")
		elif end_reason == "" and reprieve_at[was_overtime] >= 0.0:
			reason = "reprieve"
		overtime_ended.emit(was_overtime, reason)
	overtime_left = state.overtime_left
	var flag_index: int = state.overtime_flag
	overtime_flag = _flags[flag_index] if flag_index >= 0 and flag_index < _flags.size() else null
	if state.overtime_team >= 0 and state.overtime_team != was_overtime:
		overtime_team = state.overtime_team
		had_overtime[overtime_team] = true
		overtime_started.emit(overtime_team, overtime_flag_name())
	changed.emit()

## The index of a flag in the order both ends agree on (NetBoot.flags_in_order), -1 for none
func flag_index(flag: CapturePoint) -> int:
	return _flags.find(flag) if flag else -1
