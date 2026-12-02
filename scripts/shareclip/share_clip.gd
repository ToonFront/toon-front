class_name ShareClip
extends Node
# The Play of the Match as a real clip (lane shareclip, 2026-11-27; showpiece pillar 5, rubric D2):
#   - In the web build the canvas and the game's sound are recorded while the Play of the Match replays (tools/web/
#     shareclip.js, window.TFShareClip): a 1.5 s posed intro (the commander, the quip, the byline with its BOT tag),
#     then the slice. "Save clip" on the results downloads the WebM in one click. A build that cannot record (native,
#     a browser with no MediaRecorder) never shows the button.
#   - "Copy link" puts https://<public host>/clip.html#<the moment> on the clipboard (scripts/shareclip/clip_link.gd):
#     the slice rides in the fragment, so no server stores anything. That page (clip_view.gd) boots an offline match,
#     and this node, finding `link` set, plays the moment over it with PLAY under it.
# One line in GameOverScreen._ready attaches it; it adds itself to Main once Main is done with _ready.

const VIEW_SCENE := "res://scripts/shareclip/clip_view.tscn" # the link page; tools/web/packs.json lists it in boot_roots
const INTRO_S: float = 1.6 # 1.5 left a 6.0 s slice at 7.49 s in the file (the recorder starts a frame late)
const INTRO_LAYER: int = 41 # over the replay's line (MatchReplay, layer 40)
const EARLY_CARD := "ShareClipEarlyCard" # the link page's card on the root while Main loads (clip_view.gd)
const END_CARD := "ShareClipEndCard" # the link page after the moment
const SKIP_TAIL := "  -  any key to skip"
const FILE_NAME := "toon-front-play"
const PLAY_TEXT := "PLAY"
const AGAIN_TEXT := "Watch again"

## The moment a shared link opened ({rec, potm, map}, ClipLink.decode); Main's ShareClip plays it, then clears it
static var link: Dictionary = {}
## Tests: show the intro even when nothing records
static var force_intro: bool = false

var screen: Control = null
var gm: GameManager = null
var replay: MatchReplay = null
var results: ArcResults = null
var row: HBoxContainer = null
var save_button: Button = null
var copy_button: Button = null
## What is happening to the clip: "" none, "recording", "finishing", "ready", "failed", "cancelled"
var clip_state: String = ""
var clip_info: Dictionary = {}
var last_url: String = ""
var intro: CanvasLayer = null
var intro_shown_ms: int = -1
var viewing: bool = false
var view: Dictionary = {}
var view_ui: CanvasLayer = null
var play_button: Button = null
var again_button: Button = null
var _results_ms: int = -1
var _end_ms: int = -1
var _started_ms: int = -1

## GameOverScreen._ready: `over` is the results screen, a child of Main
static func attach(over: Control) -> void:
	var main := over.get_parent()
	if main == null:
		return
	var node := ShareClip.new()
	node.name = "ShareClip"
	node.screen = over
	main.add_child.call_deferred(node) # Main is inside its own _ready (its children readied first)

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)
	var main := get_parent()
	if gm == null: # the link page's stage (clip_stage.gd) hands them over
		gm = main.get_node_or_null("GameManager") as GameManager
	if replay == null:
		replay = main.get_node_or_null("MatchReplay") as MatchReplay
	results = main.get_node_or_null("ArcResults") as ArcResults
	if gm == null or replay == null:
		return
	replay.started.connect(_on_started)
	replay.ended.connect(_on_ended)
	gm.match_ended.connect(func(_winner_is_blue: bool) -> void: _on_match_ended.call_deferred())
	if not link.is_empty():
		view = link
		link = {}
		viewing = true
		_start_view()

# ---- the browser's recorder (tools/web/shareclip.js) -------------------------------------------------------------

## One console line for tools/web/shareclip_check.mjs to read ("[shareclip] ... ms=..."): the browser check's clock, not
## debugging. print_rich, as the web probes do (scripts/web_perf_probe.gd); a "[word]" that is no BBCode tag prints as is.
static func note(line: String) -> void:
	print_rich(line)

static func _js(code: String) -> Variant:
	if not OS.has_feature("web"):
		return null
	return JavaScriptBridge.eval(code, true)

## True when this build can record the canvas: the web build in a browser with MediaRecorder and captureStream
static func can_record() -> bool:
	return OS.has_feature("web") and bool(_js("!!(window.TFShareClip && window.TFShareClip.can())"))

static func _js_state() -> Dictionary:
	var s: Variant = _js("window.TFShareClip ? window.TFShareClip.state() : '{}'")
	var parsed: Variant = JSON.parse_string(str(s)) if s != null else {}
	return parsed if parsed is Dictionary else {}

# ---- the results: Save clip, Copy link ----------------------------------------------------------------------------

func _potm() -> Dictionary:
	if results == null or results.arc == null:
		return {}
	return results.potm if not results.potm.is_empty() else results.arc.play_of_match()

func _on_match_ended() -> void:
	_results_ms = Time.get_ticks_msec()
	if viewing:
		return
	var rows := screen.get_node_or_null("Panel/VBoxContainer") as VBoxContainer
	if rows == null:
		return
	if row == null:
		row = HBoxContainer.new()
		row.name = "ShareClipRow"
		row.alignment = BoxContainer.ALIGNMENT_CENTER
		row.add_theme_constant_override("separation", 12)
		save_button = _button(row, "SaveClipButton", "Save clip", _on_save)
		copy_button = _button(row, "CopyLinkButton", "Copy link", _on_copy)
		rows.add_child(row)
		var after: Control = results.potm_button if results and results.potm_button else null
		if after and after.get_parent() == rows:
			rows.move_child(row, after.get_index() + 1)
	_refresh()

func _button(parent: Node, button_name: String, text: String, on_press: Callable) -> Button:
	var b := Button.new()
	b.name = button_name
	b.text = text
	b.visible = false
	b.pressed.connect(on_press)
	parent.add_child(b)
	return b

func _refresh() -> void:
	if row == null:
		return
	save_button.visible = clip_state == "ready"
	copy_button.visible = not _potm().is_empty()
	row.visible = save_button.visible or copy_button.visible
	if results:
		results._fit()
	_print_centres.call_deferred()

## Where each visible button is on the page, in CSS pixels at DPR 1 (the browser check clicks there)
func _print_centres() -> void:
	await get_tree().process_frame
	if not is_inside_tree() or row == null:
		return
	var parts: Array[String] = []
	for b: Button in [save_button, copy_button]:
		if b.is_visible_in_tree():
			var c := get_viewport().get_final_transform() * (b.get_global_transform_with_canvas() * (b.size / 2.0))
			parts.append("%s=%d,%d" % [b.name, roundi(c.x), roundi(c.y)])
	note("[shareclip] buttons %s" % " ".join(parts))

## A press on Save clip or Copy link counts as Stay: the results hold their Home countdown (main's ruling 15)
func _hold() -> void:
	if results and results.has_method("stay"):
		results.call("stay")

func _on_save() -> void:
	_hold()
	if clip_state == "ready":
		var ok := bool(_js("window.TFShareClip.save('%s')" % FILE_NAME))
		note("[shareclip] save ok=%s bytes=%d" % [ok, int(clip_info.get("bytes", 0))])

func _on_copy() -> void:
	_hold()
	last_url = link_url()
	if last_url == "":
		note("[shareclip] copy: no link")
		return
	# the web: TFShareClip.copy writes through the page's copy command and the Clipboard API (either one fills it;
	# the API alone is missing or refused in some browsers and contexts); natively the display server's clipboard
	var copied: Variant = _js("!!(window.TFShareClip && window.TFShareClip.copy(%s))" % JSON.stringify(last_url))
	if not (copied is bool and copied): # natively _js gives null (bool(null) is a script error: share_hold caught it)
		DisplayServer.clipboard_set(last_url)
	copy_button.text = "Link copied"
	note("[shareclip] link copied bytes=%d" % last_url.length())

## The link to this match's Play of the Match ("" when there is none or it cannot fit)
func link_url() -> String:
	var potm := _potm()
	if potm.is_empty() or replay == null or replay.recorder == null:
		return ""
	var humans: Array = []
	for unit: BaseCharacter in gm.scores:
		if is_instance_valid(unit) and unit.is_player_controlled():
			humans.append(int(unit.get_meta(UnitState.META_ID, -1)))
	return ClipLink.url(potm, replay.recorder.recording, humans)

# ---- the replay: record it, pose the intro ------------------------------------------------------------------------

func _is_potm(potm: Dictionary) -> bool:
	return not potm.is_empty() and replay.replay != null and int(replay.hero.get("id", -1)) == int(potm["hero"]) \
		and absf(replay.replay.end_time - float(potm["to"])) < 0.11

func _on_started() -> void:
	_started_ms = Time.get_ticks_msec()
	var potm: Dictionary = view.get("potm", {}) if viewing else _potm()
	if not viewing and not _is_potm(potm):
		return
	if not viewing and can_record():
		if bool(_js("window.TFShareClip.start()")):
			clip_state = "recording"
	note("[shareclip] potm replay started ms_after_results=%d recording=%s" % [_started_ms - _results_ms if _results_ms >= 0 else -1, clip_state == "recording"])
	if clip_state == "recording" or viewing or force_intro:
		_strip_skip_line()
		_show_intro(potm)

func _strip_skip_line() -> void:
	var line := replay.get("_line") as Label
	if line and line.text.ends_with(SKIP_TAIL):
		line.text = line.text.trim_suffix(SKIP_TAIL)

func _show_intro(potm: Dictionary) -> void:
	if replay.replay == null:
		return
	intro = make_card(potm)
	if intro == null:
		return
	replay.replay.speed = 0.0 # the slice waits on its first frame under the card
	var early := get_tree().root.get_node_or_null(EARLY_CARD)
	if early:
		early.queue_free() # the link page's card from before Main loaded: this one has the portrait
	add_child(intro)
	intro_shown_ms = Time.get_ticks_msec()
	var spec := ShareCard.spec(potm)
	note("[shareclip] intro shown portrait=%s headline=%s byline=%s" % [spec["portrait"] != "", spec["headline"], ShareCard.byline(spec)])
	get_tree().create_timer(INTRO_S, true, false, true).timeout.connect(_end_intro)

## The posed card of `potm`: the commander's portrait (when its file is loaded), the quip, the byline with the BOT tag
## on an opaque ink ground; null when there is no moment
static func make_card(potm: Dictionary) -> CanvasLayer:
	var s := ShareCard.spec(potm)
	if s.is_empty():
		return null
	var card := CanvasLayer.new()
	card.name = "ShareClipIntro"
	card.layer = INTRO_LAYER
	var back := ColorRect.new()
	back.color = Color(ShareCard.INK, 1.0) # opaque: the slice waits underneath
	back.set_anchors_preset(Control.PRESET_FULL_RECT)
	card.add_child(back)
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	box.grow_vertical = Control.GROW_DIRECTION_BOTH
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 14)
	card.add_child(box)
	_intro_label(box, PlayOfMatch.SCREEN_NAME.to_upper(), 22, ShareCard.GOLD)
	if s["portrait"] != "":
		var pic := TextureRect.new()
		pic.texture = load(s["portrait"]) as Texture2D
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		pic.custom_minimum_size = Vector2(260, 260)
		box.add_child(pic)
		_intro_label(box, str(s["commander_name"]), 18, ShareCard.CREAM)
	_intro_label(box, "\"%s\"" % s["headline"] if s["quip"] != "" else str(s["headline"]), 40, ShareCard.CREAM)
	_intro_label(box, ShareCard.byline(s), 22, ShareCard.GOLD)
	return card

static func _intro_label(box: Container, text: String, size: int, color: Color) -> void:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	box.add_child(l)

func _end_intro() -> void:
	if intro:
		intro.queue_free()
		intro = null
	if replay.active and replay.replay:
		replay.replay.speed = 1.0

func _on_ended(skipped: bool) -> void:
	_end_intro()
	var now := Time.get_ticks_msec()
	if viewing:
		screen.visible = false # MatchReplay shows the results; the link page has none
		_view_ended()
		return
	if clip_state != "recording":
		return
	if skipped:
		_js("window.TFShareClip.cancel()")
		clip_state = "cancelled"
		note("[shareclip] clip cancelled (skipped)")
		return
	_js("window.TFShareClip.stop()")
	clip_state = "finishing"
	_end_ms = now
	note("[shareclip] replay ended secs=%.2f" % ((now - _started_ms) / 1000.0))
	set_process(true)

func _process(_delta: float) -> void:
	if clip_state != "finishing":
		set_process(false)
		return
	var s := _js_state()
	var st := str(s.get("state", ""))
	if st == "ready" or st == "failed":
		clip_state = st
		clip_info = s
		set_process(false)
		var now := Time.get_ticks_msec()
		note("[shareclip] clip %s bytes=%d secs=%.2f ms_after_end=%d ms_after_results=%d audio=%s mime=%s" % [st,
			int(s.get("bytes", 0)), float(s.get("secs", 0.0)), now - _end_ms, now - _results_ms, s.get("audio", false), s.get("mime", "")])
		_refresh()

# ---- the link page: the moment over a paused offline match, PLAY under it ----------------------------------------

func _start_view() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	if not is_inside_tree():
		return
	get_tree().paused = true
	var main := get_parent()
	# the live match's screen (HUD, minimap, bars, banners) is not the moment's: every layer under the replay's goes
	for layer: Node in main.find_children("*", "CanvasLayer", true, false):
		if (layer as CanvasLayer).layer < INTRO_LAYER - 1 and not replay.is_ancestor_of(layer) and not is_ancestor_of(layer):
			(layer as CanvasLayer).visible = false
	for n: String in ["HUD", "TouchControls"]:
		var c := main.get_node_or_null(n)
		if c and "visible" in c:
			c.set("visible", false)
	_view_ui()
	_play_view()

func _play_view() -> void:
	var end_card := get_node_or_null(END_CARD)
	if end_card:
		end_card.queue_free()
	var potm: Dictionary = view["potm"]
	var rec: ReplayRecording = view["rec"]
	replay.play(rec, {"id": potm["hero"], "name": potm["hero_name"], "reason": potm["kind"]},
		"%s  -  %s" % [PlayOfMatch.SCREEN_NAME.to_upper(), PlayOfMatch.label(potm)])
	if replay.active:
		ShareCardMoment.attach(replay, potm)
		again_button.visible = false
		note("[shareclip] view first frame ms=%d" % Time.get_ticks_msec())
	else:
		note("[shareclip] view could not play the moment")

func _view_ui() -> void:
	view_ui = CanvasLayer.new()
	view_ui.name = "ShareClipView"
	view_ui.layer = INTRO_LAYER + 1
	add_child(view_ui)
	var bar := HBoxContainer.new()
	bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE)
	bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	bar.offset_bottom = -40.0
	bar.add_theme_constant_override("separation", 16)
	view_ui.add_child(bar)
	play_button = _button(bar, "ClipPlayButton", PLAY_TEXT, _on_play)
	play_button.add_theme_font_size_override("font_size", 34)
	play_button.custom_minimum_size = Vector2(220, 64)
	play_button.visible = true
	again_button = _button(bar, "WatchAgainButton", AGAIN_TEXT, _play_view)
	again_button.add_theme_font_size_override("font_size", 22)

func _view_ended() -> void:
	again_button.visible = true
	# the stage has no match behind the replay (an empty screen): the moment's card stands under PLAY and Watch again
	var end_card := make_card(view.get("potm", {}))
	if end_card:
		end_card.name = END_CARD
		add_child(end_card)
	note("[shareclip] view ended")

## MatchReplay skips on any click and eats it: the page's buttons are read here first (a later sibling's _input runs
## earlier)
func _input(event: InputEvent) -> void:
	if not viewing or view_ui == null or not (event is InputEventMouseButton and event.pressed):
		return
	for b: Button in [play_button, again_button]:
		if b.is_visible_in_tree() and b.get_global_rect().has_point(b.get_global_mouse_position()):
			get_viewport().set_input_as_handled()
			b.pressed.emit()
			return

func _on_play() -> void:
	note("[shareclip] play pressed")
	if OS.has_feature("web"):
		_js("location.href = location.href.replace(/clip\\.html.*$/, '')")
		return
	get_tree().paused = false
	FrontDoor.go_home(get_tree())
