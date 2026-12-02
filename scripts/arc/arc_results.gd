class_name ArcResults
extends Node
# The match arc on the results step (GAME_DESIGN.md section 8.5), added to the game-over screen when the match ends:
#   - one line on how it was won ("Bluejackets win with 7 tickets left, decided in the last 40 s"); a draw (equal
#     tickets at the time cap) gets its own title
#   - the Play of the Match: offline it plays by itself AUTOPLAY_AFTER_S after the end (any key skips it); its button
#     plays it (again). A net client picks it from its own recording (no hits there: no "capture under fire")
#   - Stay is the first choice and holds the focus, but it needs a tap (audit S8, UK Children's Code standard 13).
#     Nobody taps within RESULTS_SECONDS: Home (scripts/arc/home_screen.gd), never the next match. Offline the clock
#     only runs while the results are on screen (a replay stops it). On a net client the server starts the next match
#     NetServer.NEXT_MATCH_SECONDS after the end for those who stay: a client that has not tapped Stay
#     CLIENT_MARGIN_S before that leaves the server and goes Home. Test switch `-- stay=1`: a scripted client taps Stay
#     at every results step (tests/suites/net_session.gd).
#   - the share card (lane clip; rubric D3; scripts/arc/share_card.gd): the Play of the Match's frame is grabbed as
#     its replay passes the decisive instant, and once the replay ends the card shows under its button (a screen
#     that draws nothing, or a match whose clip was not played, keeps the card unshown; `share_card()` builds it)
# The screen's own nodes keep their names; this only adds nodes and sets texts.

const AUTOPLAY_AFTER_S: float = 1.5
const RESULTS_SECONDS: float = 10.0
const CLIENT_MARGIN_S: float = 2.0
const STAY_TEXT: String = "Stay"

var arc: MatchArc = null
var screen: GameOverScreen = null
var home: HomeScreen = null
var result_label: Label = null
var timer_label: Label = null
var potm_button: Button = null
## The Stay button: offline the screen's own Play Again; on a net client one of ours (theirs reloads offline)
var stay_button: Button = null
## The Play of the Match once picked ({} = none worth it)
var potm: Dictionary = {}
var autoplayed: bool = false
## Seconds left before Home (counts down only while it applies; < 0 = not running)
var time_left: float = -1.0
var stayed: bool = false
var went_home: bool = false
## The Play of the Match's frame, grabbed from the screen during its replay (null: not played, or nothing drawn)
var share_frame: Texture2D = null
var _grabbing := false # one grab per match: it renders the world once more, two frames later
## The card shown on the results (a small copy of the 16:9 card), or null
var share_preview: Control = null

static func attach(main: Node, match_arc: MatchArc) -> ArcResults:
	var over := main.get_node_or_null("GameOverScreen") as GameOverScreen
	if over == null:
		return null
	var node := ArcResults.new()
	node.name = "ArcResults"
	node.arc = match_arc
	node.screen = over
	main.add_child(node)
	return node

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS # the match is paused behind the results
	set_process(false)
	home = HomeScreen.attach(get_parent())
	home.play_pressed.connect(_play_from_home)
	arc.gm.match_ended.connect(func(_winner_is_blue: bool) -> void: _show.call_deferred())
	arc.changed.connect(func() -> void:
		if result_label:
			_write_result())

func _replay() -> MatchReplay:
	return get_parent().get_node_or_null("MatchReplay") as MatchReplay

func _rows() -> VBoxContainer:
	return screen.get_node_or_null("Panel/VBoxContainer") as VBoxContainer

func _show() -> void:
	if Finale.defer(self, _show): # lane finale: the rows come after the reveal
		return
	var rows := _rows()
	if rows == null:
		return
	var play_again := screen.play_again_button
	if result_label == null:
		result_label = _label(rows, "ArcResultLine", 15)
		rows.move_child(result_label, screen.subtitle_label.get_index() + 1)
		potm_button = Button.new()
		potm_button.name = "PlayOfMatchButton"
		potm_button.visible = false
		potm_button.pressed.connect(play_potm)
		rows.add_child(potm_button)
		rows.move_child(potm_button, play_again.get_index())
		if arc.is_client():
			# the screen's Play Again would load the next map offline (NetClient disables it): Stay is ours
			play_again.visible = false
			stay_button = Button.new()
			stay_button.name = "StayButton"
			rows.add_child(stay_button)
			rows.move_child(stay_button, play_again.get_index())
		else:
			stay_button = play_again
		stay_button.pressed.connect(_on_stay)
		timer_label = _label(rows, "ResultsTimer", 13)
		rows.move_child(timer_label, stay_button.get_index() + 1)
	_write_result()
	stay_button.text = STAY_TEXT
	stay_button.disabled = false
	stay_button.grab_focus()
	time_left = NetServer.NEXT_MATCH_SECONDS - CLIENT_MARGIN_S if arc.is_client() else RESULTS_SECONDS
	_tick_label()
	set_process(true)
	_fit()
	get_tree().create_timer(AUTOPLAY_AFTER_S, true, false, true).timeout.connect(_autoplay)
	if arc.is_client() and str(NetBoot.options.get("stay", "0")) == "1":
		_on_stay()

func _label(rows: VBoxContainer, label_name: String, size: int) -> Label:
	var label := Label.new()
	label.name = label_name
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", size)
	rows.add_child(label)
	return label

func _write_result() -> void:
	var summary := arc.summary(false)
	if arc.draw:
		screen.title_label.text = "DRAW"
		screen.title_label.modulate = Color(0.85, 0.85, 0.85)
		screen.subtitle_label.text = "Neither side broke the other before the time cap."
		result_label.text = "A draw: %d tickets each at the %d-minute cap" % [arc.gm.blue_tickets, int(arc.time_cap_seconds / 60.0)]
		return
	result_label.text = ArcStats.result_line(summary, [ArcBanner.team_name(0), ArcBanner.team_name(1)])

## The panel grows to hold what was added (the rows keep their order and spacing)
func _fit() -> void:
	var rows := _rows()
	var panel := rows.get_parent() as Control
	# A label added this frame is 0 px wide until the rows lay out, and a wrapping label 0 px wide is one letter a
	# line (the panel grew to 2044 px): wrap each one at the rows' width before measuring.
	for label: Label in rows.get_children().filter(func(c: Node) -> bool: return c is Label and (c as Label).autowrap_mode != TextServer.AUTOWRAP_OFF):
		label.size.x = rows.size.x
		label.update_minimum_size()
	var need := rows.get_combined_minimum_size().y + 40.0
	if need > panel.size.y:
		panel.offset_top = -need / 2.0
		panel.offset_bottom = need / 2.0

func _process(delta: float) -> void:
	_grab_frame()
	if time_left < 0.0 or stayed or went_home:
		return
	if arc.is_client() or screen.visible:
		time_left -= delta
		_tick_label()
	if time_left <= 0.0:
		_go_home()

func _tick_label() -> void:
	if timer_label == null:
		return
	var secs := maxi(0, ceili(time_left))
	if stayed:
		timer_label.text = "Next match in a moment"
	elif arc.is_client():
		timer_label.text = "The next match starts in %d s for those who stay" % (secs + int(CLIENT_MARGIN_S))
	else:
		timer_label.text = "Home in %d s" % secs

func _on_stay() -> void:
	if not arc.is_client():
		stayed = true # the screen's own Play Again handler loads the next match
		return
	stayed = true
	stay_button.disabled = true
	stay_button.text = "Staying"
	_tick_label()

func stay() -> void: _on_stay() # public Stay: Save clip / Copy link count as Stay (lane shareclip, main's ruling 15)
## Nobody tapped Stay: Home, and nothing starts by itself
func _go_home() -> void:
	went_home = true
	var replay := _replay()
	if replay and replay.active:
		replay.finish(true)
	if arc.is_client():
		NetBoot._drop_client(get_tree()) # BYE: the server gives the seat back to its bot
	screen.visible = false
	home.open(MapRegistry.get_def(MapRegistry.next_id(MapRegistry.active().id)).display_name)

func _play_from_home() -> void:
	if arc.is_client():
		if NetBoot.server_url != "":
			NetBoot.go_online(get_tree())
		else:
			NetBoot.go_offline(get_tree())
		return
	screen.play_again_button.pressed.emit()

func _autoplay() -> void:
	if Finale.defer(self, _autoplay): # lane finale: the replay waits for the excuse
		return
	if not is_inside_tree() or autoplayed or went_home:
		return
	_pick_potm()
	if arc.is_client():
		return # the server's next match does not wait for a replay: its button is there
	var replay := _replay()
	# a player who already pressed a replay has chosen; the screen away means something else is showing
	if potm.is_empty() or replay == null or replay.active or not screen.visible:
		return
	autoplayed = play_potm()

func _pick_potm() -> void:
	potm = arc.play_of_match()
	if potm_button:
		potm_button.text = "%s: %s" % [PlayOfMatch.SCREEN_NAME, PlayOfMatch.label(potm)]
		potm_button.visible = not potm.is_empty()
		_fit()

## Plays the Play of the Match (the button, and offline once by itself)
func play_potm() -> bool:
	if potm.is_empty():
		_pick_potm()
	var played := PlayOfMatch.play(_replay(), potm)
	autoplayed = autoplayed or played
	if played and not _replay().ended.is_connected(_show_card):
		_replay().ended.connect(_show_card)
	return played

# ---- the share card (lane clip) -----------------------------------------------------------------------

## The share card of this match's Play of the Match in `layout` ("wide" 16:9 or "phone"), with the grabbed frame;
## null when there is no Play of the Match
func share_card(layout: String = "wide") -> ShareCard:
	var s := ShareCard.spec(potm)
	return ShareCard.make(s, layout, share_frame) if not s.is_empty() else null

func _grab_frame() -> void:
	var replay := _replay()
	if share_frame or _grabbing or potm.is_empty() or replay == null or not replay.active or replay.replay == null:
		return
	# the gag in flight (ShareCardMoment: the victim's body out of the KO puff), else the moment's own key time
	var moment := ShareCardMoment.of(replay)
	if (moment.ready() if moment else replay.replay.time >= float(potm["key_time"])):
		_grabbing = true
		share_frame = await ShareCard.grab(get_viewport(), moment.target() if moment else {})

func _show_card(_skipped: bool = false) -> void:
	var rows := _rows()
	if share_frame == null or rows == null or potm_button == null:
		return
	if share_preview:
		share_preview.queue_free()
	var card := share_card("wide")
	share_preview = Control.new()
	share_preview.name = "ShareCardPreview"
	share_preview.custom_minimum_size = Vector2(ShareCard.SIZES["wide"]) * 0.25
	share_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.scale = Vector2(0.25, 0.25)
	share_preview.add_child(card)
	rows.add_child(share_preview)
	rows.move_child(share_preview, potm_button.get_index() + 1)
	_fit()
