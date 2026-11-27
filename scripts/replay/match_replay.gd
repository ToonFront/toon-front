class_name MatchReplay
extends Node
# "Watch the finish" on the game-over screen: the last seconds of the match (the recorder's ring) play again,
# following the unit that made the most of them, then the screen comes back. Any key or tap ends it early.
# The match stays paused behind it: this node and its replay run while the tree is paused.

signal started()
signal ended(skipped: bool)

const LABEL := "Watch the finish"

var game_manager: GameManager = null
var recorder: ReplayRecorder = null
var screen: Control = null
var button: Button = null
var replay: ReplayPlayer = null
var camera: ReplayCamera = null
var active: bool = false
## The unit the camera follows and why: {id, name, reason}
var hero: Dictionary = {}

var _hidden: Array = []
var _fx_mode: int = Node.PROCESS_MODE_INHERIT
var _ui: CanvasLayer = null
var _line: Label = null
var _was_camera: Camera3D = null

static func attach(main: Node, gm: GameManager, rec: ReplayRecorder, game_over: Control) -> MatchReplay:
	var node := MatchReplay.new()
	node.name = "MatchReplay"
	node.game_manager = gm
	node.recorder = rec
	node.screen = game_over
	main.add_child(node)
	return node

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)
	game_manager.match_ended.connect(_on_match_ended)

func _on_match_ended(_winner_is_blue: bool) -> void:
	if button == null:
		var play_again := screen.find_child("PlayAgainButton", true, false) as Button
		if play_again == null:
			return
		button = Button.new()
		button.name = "WatchFinishButton"
		button.text = LABEL
		play_again.add_sibling(button)
		play_again.get_parent().move_child(button, play_again.get_index())
		button.pressed.connect(play)
	button.visible = recorder != null and recorder.recording.duration() >= 2.0

## Plays the finish (the last RING_SECONDS) over the paused match. `clip`, `focus` ({id, name, reason}) and `line`
## play another stretch instead: the Play of the Match (scripts/arc/play_of_match.gd)
func play(clip: ReplayRecording = null, focus: Dictionary = {}, line: String = "") -> void:
	if active or recorder == null:
		return
	var rec := clip if clip else recorder.last_seconds(ReplayRecorder.RING_SECONDS)
	if rec.duration() < 2.0:
		return
	active = true
	hero = focus if not focus.is_empty() else pick_hero(rec)
	var plan := {"hero": hero["id"], "kills": rec.events_of(ReplayRecording.Kind.KILL).filter(func(e: Array) -> bool: return int(e[3]) == hero["id"])
		.map(func(e: Array) -> Array: return [float(e[0]), int(e[2]), bool(e[4])]), "wide": []}
	screen.visible = false
	_hidden = ReplayPlayer.hide_live(game_manager.scores.keys())
	var fx := CombatFX.for_tree(get_tree())
	_fx_mode = fx.process_mode
	fx.process_mode = Node.PROCESS_MODE_ALWAYS # the tracers fly while the match is paused
	replay = ReplayPlayer.new()
	replay.name = "Replay"
	add_child(replay)
	KillmarkReplay.attach(replay, int(hero["id"])) # the kill confirm for the followed unit's kills (lane killmark)
	replay.play(rec, rec.start_time(), rec.end_time())
	camera = ReplayCamera.new()
	add_child(camera)
	camera.setup(replay, plan, (rec.meta.get("flags", []) as Array).map(func(f: Dictionary) -> Vector3: return f["pos"]), false)
	_was_camera = get_viewport().get_camera_3d()
	camera.make_current()
	_show_line(line if line != "" else "THE FINISH  -  following %s  -  any key to skip" % ("you" if hero["name"] in ["Player", PlayerNames.own_name] else Moderation.shown_name(hero["name"])))
	set_process(true)
	started.emit()

## The unit to follow: the hero of the best moment in the finish, else whoever killed most in it, else a unit of
## the winning side
static func pick_hero(rec: ReplayRecording) -> Dictionary:
	var moments := ReplayHighlights.find(rec)
	if not moments.is_empty():
		return {"id": int(moments[0]["hero"]), "name": rec.unit_name(moments[0]["hero"]), "reason": moments[0]["kind"]}
	var tally := {}
	for e: Array in rec.events_of(ReplayRecording.Kind.KILL):
		if int(e[3]) >= 0:
			tally[int(e[3])] = int(tally.get(int(e[3]), 0)) + 1
	var best := -1
	for id: int in tally:
		if best < 0 or tally[id] >= tally[best]:
			best = id
	if best >= 0:
		return {"id": best, "name": rec.unit_name(best), "reason": "most kills"}
	var ends := rec.events_of(ReplayRecording.Kind.END)
	var winner := (0 if ends[0][2] else 1) if not ends.is_empty() else 0
	for id: int in rec.units:
		if rec.unit_team(id) == winner:
			return {"id": id, "name": rec.unit_name(id), "reason": "winning side"}
	return {"id": rec.units.keys()[0], "name": rec.unit_name(rec.units.keys()[0]), "reason": "first unit"}

func _process(delta: float) -> void:
	if not active:
		return
	camera.frame(delta)
	if not replay.playing:
		finish(false)

func _input(event: InputEvent) -> void:
	if not active:
		return
	if (event is InputEventKey and event.pressed and not event.is_echo()) or (event is InputEventMouseButton and event.pressed) \
			or (event is InputEventScreenTouch and event.pressed):
		get_viewport().set_input_as_handled()
		finish(true)

func finish(skipped: bool) -> void:
	if not active:
		return
	active = false
	set_process(false)
	replay.stop()
	for p: Node in replay.spare:
		p.queue_free()
	replay.queue_free()
	camera.queue_free()
	ReplayPlayer.show_live(_hidden)
	_hidden.clear()
	CombatFX.for_tree(get_tree()).process_mode = _fx_mode as Node.ProcessMode
	if is_instance_valid(_was_camera):
		_was_camera.make_current()
	if _ui:
		_ui.visible = false
	screen.visible = true
	ended.emit(skipped)

func _show_line(text: String) -> void:
	if _ui == null:
		_ui = CanvasLayer.new()
		_ui.layer = 40
		add_child(_ui)
		_line = Label.new()
		_line.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE)
		_line.grow_horizontal = Control.GROW_DIRECTION_BOTH
		_line.offset_top = 24.0
		_line.add_theme_font_size_override("font_size", 20)
		_line.add_theme_color_override("font_color", Color(1.0, 0.82, 0.25))
		_line.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
		_line.add_theme_constant_override("outline_size", 6)
		_ui.add_child(_line)
	_line.text = text
	_ui.visible = true
