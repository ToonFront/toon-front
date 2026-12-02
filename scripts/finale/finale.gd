class_name Finale
extends Node
# Lane finale (2026-11-28): the end of a match is its peak (rubric peak-end; WAVE3_PLAN finale). On a viewer (not on
# a server) the results come in this order, on one clock that counts from the match's end (s):
#   0.0          the quiet beat: the world freezes and goes silent (every sound still playing is stopped), the poses
#                hold still, no screen yet. Nothing sounds for QUIET_S.
#   QUIET_S = R  the reveal: the results screen and its victory or defeat sting (the loudest moment of the end, and
#                the first edge of the result music), the ticket bars race to the final count (FinaleRace, RACE_S),
#                the crews move: winners a big cheer into the victory loop, losers a pratfall (existing clips only).
#   R            (the same frame) the match arc's rows (ArcResults: result line, Play of the Match button, Stay, the
#                Home clock): they write a draw, an overtime and a time cap over the screen's title (main's ruling 4).
#   R + 2.0      the award lines: one award a player (FinaleAwards), bots tagged; the player's own line first.
#   R + 3.0      the losers' excuse, the last line, under the comic outro (FinaleSound): the second music edge.
#   R + 4.5      the Play of the Match plays by itself (ArcResults._autoplay), as before only later.
# The screen, ArcResults._show and ArcResults._autoplay each call Finale.defer() first: the call is held and made
# again at its time. A net client does not hold ArcResults._show (its Home clock runs against the server's).
# Presentation only: nothing here touches the sim, the match RNG or the wire.

const QUIET_S := 2.5
const RESULTS_AT_S := 0.0
const AWARDS_AT_S := 2.0
const EXCUSE_AT_S := 3.0
const REPLAY_AT_S := 4.5
const SHOWN_AWARDS := 4
const WIN_CLIP := &"cheer"
const WIN_LOOP := &"victory"
const LOSE_CLIP := &"death_fwd"
const BLEND_S := 0.12
const OUTRO_DB := 0.0
const STING_DB := 2.0
## The last stretch (main's rulings 4b/4c): when the end can be seen coming, the battle (the World bus) ducks by
## DUCK_DB over DUCK_RAMP_S, so the reveal's sting is the loudest moment of the last 10 s of the match. The end is near
## when the time cap is DUCK_LEAD_S away, an overtime has DUCK_LEAD_S left, or (outside an overtime) a side's tickets
## run out within DUCK_LEAD_S at the rate it lost them over the last RATE_S (main's ruling 7). It ramps back if the end goes away (an overtime starts, a reprieve) and when the replay plays,
## and (main's rulings 6 and 8) after DUCK_MAX_S of a ticket prediction whose end does not come: ducked and ramped
## back within 16 s; it re-arms when the prediction is REARM_S or less. The time cap and the overtime clock are exact,
## so their duck has no cap.
const DUCK_DB := -12.0
const DUCK_LEAD_S := 12.0
const RATE_S := 10.0
const DUCK_RAMP_S := 1.5
const DUCK_MAX_S := 14.0
const REARM_S := 4.0
const DUCK_BUS := &"World"
const GROUP := &"finale"
const EXCUSES: Array[String] = [
	"The sun was in our eyes.",
	"We were letting you win.",
	"Our boots were on the wrong feet.",
	"A seagull took our map.",
	"That was only the warm-up.",
	"The sand was extra slippy today.",
	"Somebody moved the flags.",
	"We were busy with lunch.",
]

signal revealed()

var arc: MatchArc = null
var gm: GameManager = null
var screen: GameOverScreen = null
## Seconds since the match ended (< 0: not ended)
var t := -1.0
## `t` at the reveal (< 0: not yet)
var reveal_at := -1.0
## `t` when the Play of the Match's autoplay was released (< 0: not yet; lane fuse, main's ruling R2 counts from it)
var autoplay_at := -1.0
var awards: Array = []
var excuse_text := ""
var race: FinaleRace = null
var award_rows: Array[Label] = []
var excuse_label: Label = null
## The time (`t`) each finale row was shown, by node name
var shown_at := {}
var _stage := 0
var _held := {}
var _let := {}
var _kills: Array = []
var _outro := AudioStreamPlayer.new()
## The victory or defeat sting at the reveal: the finale is the one owner of the end music (GameOverScreen plays it
## only when there is no finale). Each edge stops on the game clock at its stream's end, the way it sounds. Lane fuse
## (main's ruling R3): the sting is one player made at the reveal that frees itself when it has played out.
var _sting: AudioStreamPlayer = null
var _duck := AudioEffectAmplify.new()
## Seconds the ticket prediction has said "near" since it last armed; 0 when it does not
var _near_for := 0.0
## The ticket duck's cap ran out: it waits for a prediction of REARM_S or less
var _expired := false
## [seconds, blue tickets, red tickets], one a frame, the last RATE_S before the end
var _tickets_seen: Array = []
var _clock := 0.0

static func attach(main: Node, match_arc: MatchArc) -> Finale:
	var over := main.get_node_or_null("GameOverScreen") as GameOverScreen
	if over == null:
		return null
	var node := Finale.new()
	node.name = "Finale"
	node.arc = match_arc
	node.gm = match_arc.gm
	node.screen = over
	main.add_child(node)
	return node

static func of(node: Node) -> Finale:
	return node.get_tree().get_first_node_in_group(GROUP) as Finale if node.is_inside_tree() else null

## Called first by a step of the results: true = held, the finale makes the call again at its time
static func defer(node: Node, call: Callable) -> bool:
	var f := of(node)
	if f == null:
		return false
	var key := "%d:%s" % [node.get_instance_id(), call.get_method()]
	if f._let.has(key):
		f._let.erase(key)
		return false
	if call.get_method() == "_show" and f.arc.is_client():
		return false
	if f._passed(call.get_method()):
		return false # its time has come already: it runs now
	f._begin()
	f._held[key] = call
	return true

## The award line of the player named `who` ("" if none): what the share card shows under the name
static func award_line(node: Node, who: String) -> String:
	var f := of(node)
	if f:
		for a: Dictionary in f.awards:
			if a["who"] == who:
				return a["line"]
	return ""

func _ready() -> void:
	add_to_group(GROUP)
	process_mode = Node.PROCESS_MODE_ALWAYS
	_outro.bus = &"UI"
	_outro.volume_db = OUTRO_DB
	_outro.stream = FinaleSound.outro()
	add_child(_outro)
	var bus := AudioServer.get_bus_index(DUCK_BUS)
	if bus >= 0:
		_duck.volume_db = 0.0
		AudioServer.add_bus_effect(bus, _duck)
	gm.unit_killed.connect(func(victim: BaseCharacter, killer: BaseCharacter, _head: bool) -> void: _kills.append([killer, victim]))
	gm.match_ended.connect(func(_winner_is_blue: bool) -> void: _begin())

func _begin() -> void:
	if t >= 0.0:
		return
	t = 0.0
	get_tree().paused = true
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_hush()
	_hold_poses.call_deferred()

func _exit_tree() -> void:
	var bus := AudioServer.get_bus_index(DUCK_BUS)
	if bus < 0:
		return
	for k in range(AudioServer.get_bus_effect_count(bus) - 1, -1, -1):
		if AudioServer.get_bus_effect(bus, k) == _duck:
			AudioServer.remove_bus_effect(bus, k)

## The battle's duck now, dB (0 = none)
func duck_db() -> float:
	return _duck.volume_db

## The exact clocks: the time cap or an overtime ends within DUCK_LEAD_S
func _clock_near() -> bool:
	if arc == null or gm == null:
		return false
	if arc.time_cap_seconds > 0.0 and gm.match_time >= arc.time_cap_seconds - DUCK_LEAD_S:
		return true
	return arc.in_overtime() and arc.overtime_left <= DUCK_LEAD_S

## Seconds until the side that runs out first is out, at the rate it lost tickets over the last RATE_S (INF: never;
## not counted in an overtime, whose own clock is exact)
func _ticket_eta() -> float:
	if arc == null or gm == null or arc.in_overtime() or _tickets_seen.is_empty():
		return INF
	var first: Array = _tickets_seen[0]
	var span := _clock - float(first[0])
	var eta := INF
	if span <= 0.0:
		return eta
	for side: int in [1, 2]:
		var now := maxi(0, gm.blue_tickets if side == 1 else gm.red_tickets)
		var rate := (int(first[side]) - now) / span
		if rate > 0.0:
			eta = minf(eta, now / rate)
	return eta

## The ticket duck: on while the prediction is near, at most DUCK_MAX_S; re-armed at REARM_S or less
func _ticket_duck(delta: float) -> bool:
	var eta := _ticket_eta()
	if eta > DUCK_LEAD_S:
		_near_for = 0.0
		_expired = false
		return false
	if _expired and eta <= REARM_S:
		_expired = false
		_near_for = 0.0
	if _expired:
		return false
	_near_for += delta
	if _near_for > DUCK_MAX_S:
		_expired = true
		return false
	return true

func _watch_tickets(delta: float) -> void:
	_clock += delta
	_tickets_seen.append([_clock, gm.blue_tickets, gm.red_tickets])
	while _clock - float(_tickets_seen[0][0]) > RATE_S:
		_tickets_seen.pop_front()

func _duck_to(target_db: float, delta: float) -> void:
	_duck.volume_db = move_toward(_duck.volume_db, target_db, absf(DUCK_DB) * delta / DUCK_RAMP_S)

func _process(delta: float) -> void:
	if t < 0.0 and gm:
		_watch_tickets(delta)
	var ended := t >= 0.0
	var ducked := (_stage < 4) if ended else (_ticket_duck(delta) or _clock_near())
	_duck_to(DUCK_DB if ducked else 0.0, delta)
	if t < 0.0:
		return
	t += delta
	if reveal_at < 0.0:
		_hush()
		if t >= QUIET_S:
			_reveal()
		return
	var s := t - reveal_at
	if is_instance_valid(_sting) and s >= _sting.stream.get_length():
		_sting.queue_free() # played out on the game clock
		_sting = null
	_end_edge(_outro, s, EXCUSE_AT_S)
	if _stage == 0 and s >= RESULTS_AT_S:
		_stage = 1
		_release("_show")
	if _stage == 1 and s >= AWARDS_AT_S:
		_stage = 2
		_show_awards()
	if _stage == 2 and s >= EXCUSE_AT_S:
		_stage = 3
		_show_excuse()
	if _stage == 3 and s >= REPLAY_AT_S:
		_stage = 4
		autoplay_at = t
		_release("_autoplay")
		_tag_potm()

## The Play of the Match's hero gets its award as closed facts (kind id + count): the share card's award line
func _tag_potm() -> void:
	var results := get_parent().get_node_or_null("ArcResults")
	var potm: Dictionary = results.get("potm") if results else {}
	for a: Dictionary in awards:
		if not potm.is_empty() and a["who"] == str(potm.get("hero_name", "")):
			potm["award_kind"] = a["kind"]
			potm["award_count"] = a["value"]

## Stops `edge` once its stream has played out on the game clock (`s` from the reveal, `from` its start)
func _end_edge(edge: AudioStreamPlayer, s: float, from: float) -> void:
	if edge.playing and edge.stream and s - from >= edge.stream.get_length():
		edge.stop()

func _passed(method: String) -> bool:
	match method:
		"show_screen": return reveal_at >= 0.0
		"_show": return _stage >= 1
		"_autoplay": return _stage >= 4
	return false

## Makes the held calls whose method is `method`
func _release(method: String) -> void:
	for key: String in _held.keys():
		if key.ends_with(":" + method):
			var call: Callable = _held[key]
			_held.erase(key)
			_let[key] = true
			if call.is_valid():
				call.call()

## Stops every sound still playing that can play (the world's, paused with the tree, stays paused and silent)
func _hush() -> void:
	var out: Array = []
	_sources(get_tree().root, out)
	for p: Node in out:
		if p.get_parent() != self: # the finale's own edges (the outro, the sting)
			p.call("stop")

func _sources(node: Node, out: Array) -> void:
	if (node is AudioStreamPlayer or node is AudioStreamPlayer2D or node is AudioStreamPlayer3D) and node.get("playing") \
			and not node.get("stream_paused") and node.can_process():
		out.append(node)
	for child in node.get_children():
		_sources(child, out)

func _rows() -> VBoxContainer:
	return screen.get_node_or_null("Panel/VBoxContainer") as VBoxContainer

func _standing() -> Array:
	return get_tree().get_nodes_in_group("characters").filter(func(n: Node) -> bool:
		return n is BaseCharacter and not (n as BaseCharacter).health_component.is_dead and (n as BaseCharacter).visual != null)

## The quiet beat: the winners' and losers' clips (BodyClips, on the same emit) hold their first frame
func _hold_poses() -> void:
	for unit: BaseCharacter in _standing():
		var ap: AnimationPlayer = unit.visual.animation_player
		if ap and unit.visual.has_meta(BodyClips.META_VICTORY):
			ap.speed_scale = 0.0

func _reveal() -> void:
	reveal_at = t
	_release("show_screen")
	_sting = AudioStreamPlayer.new()
	_sting.name = "Sting"
	_sting.bus = &"UI"
	_sting.volume_db = STING_DB
	_sting.stream = FinaleSound.sting(gm.winner_is_blue)
	_sting.finished.connect(_sting.queue_free)
	add_child(_sting)
	_sting.play()
	# The screen's own title is a win or a loss; the arc's rows write the draw, the overtime and the time cap over it.
	# So the rows come in the same frame (main's ruling 4: a draw never shows VICTORY), and on a net client, whose rows
	# came before the screen, they are written again over the screen's title.
	_stage = 1
	_release("_show")
	var results := get_parent().get_node_or_null("ArcResults")
	if results and results.get("result_label") != null:
		results.call("_write_result")
	var rows := _rows()
	if rows:
		race = FinaleRace.new()
		race.name = "FinaleRace"
		race.setup(gm.starting_tickets, maxi(0, gm.blue_tickets), maxi(0, gm.red_tickets))
		rows.add_child(race)
		rows.move_child(race, screen.stats_label.get_index() + 1)
		shown_at[race.name] = t
		rows.child_order_changed.connect(_keep_excuse_last)
	if not gm.is_draw:
		var won := BaseCharacter.Team.BLUE if gm.winner_is_blue else BaseCharacter.Team.RED
		for unit: BaseCharacter in _standing():
			_pose(unit, unit.team == won)
	_fit()
	revealed.emit()

## A winner: the big cheer, then the victory loop. A loser: the pratfall, held where it lands.
func _pose(unit: BaseCharacter, won: bool) -> void:
	var visual = unit.visual
	var ap: AnimationPlayer = visual.animation_player
	var clip := WIN_CLIP if won else LOSE_CLIP
	if ap == null or not ap.has_animation(clip):
		return
	if not visual.has_meta(BodyClips.META_VICTORY):
		BodyClips.celebrate(unit, WIN_LOOP if won else BodyClips.DEFEATED)
	visual.model.process_mode = Node.PROCESS_MODE_ALWAYS
	ap.speed_scale = 1.0
	if AccessSettings.reduced_motion:
		ap.play(clip, 0.0)
		ap.seek(ap.get_animation(clip).length - 0.02, true)
		ap.speed_scale = 0.0
		return
	ap.play(clip, BLEND_S)
	if won and ap.has_animation(WIN_LOOP):
		ap.queue(WIN_LOOP)

func _label(rows: VBoxContainer, label_name: String, text: String, size: int) -> Label:
	var label := Label.new()
	label.name = label_name
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", size)
	rows.add_child(label)
	shown_at[label_name] = t
	return label

func _show_awards() -> void:
	awards = FinaleAwards.give(gm.scores, _kills)
	var rows := _rows()
	if rows == null:
		return
	var picked: Array = awards.filter(func(a: Dictionary) -> bool: return a["human"])
	for a: Dictionary in awards:
		if picked.size() >= SHOWN_AWARDS:
			break
		if not a["human"] and a["kind"] != FinaleAwards.STEADY[0]:
			picked.append(a)
	var at := race.get_index() + 1 if race else rows.get_child_count()
	for i in picked.size():
		var label := _label(rows, "FinaleAward%d" % i, picked[i]["line"], 13)
		rows.move_child(label, at + i)
		award_rows.append(label)
	_fit()

func _show_excuse() -> void:
	var rows := _rows()
	if rows == null:
		return
	if gm.is_draw:
		excuse_text = "Both crews: \"We will call it a draw. This time.\""
	else:
		var loser := BaseCharacter.Team.RED if gm.winner_is_blue else BaseCharacter.Team.BLUE
		var pick := absi(gm.blue_tickets * 7 + gm.red_tickets * 13 + int(gm.match_time)) % EXCUSES.size()
		excuse_text = "%s: \"%s\"" % [ArcBanner.team_name(loser), EXCUSES[pick]]
	excuse_label = _label(rows, "FinaleExcuse", excuse_text, 14)
	excuse_label.modulate = Color(1.0, 0.92, 0.6)
	_keep_excuse_last()
	_outro.play()
	_fit()

func _keep_excuse_last() -> void:
	var rows := _rows()
	if excuse_label and rows and excuse_label.get_parent() == rows and excuse_label.get_index() != rows.get_child_count() - 1:
		rows.move_child.call_deferred(excuse_label, rows.get_child_count() - 1)

func _fit() -> void:
	var results := get_parent().get_node_or_null("ArcResults")
	if results and results.has_method("_fit"):
		results.call("_fit")

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		if is_instance_valid(_outro) and _outro.get_parent() == null:
			_outro.free()
