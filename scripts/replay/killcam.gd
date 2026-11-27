class_name Killcam
extends Node
# When the player falls: DELAY seconds later the last BEFORE seconds of the fight play again from over the killer's
# shoulder, with a bar "Killed by <name> - <weapon>, <distance> m". Any key, click or touch skips it, and it is
# always over RESPAWN_MARGIN before the player is back.
# Cheap on a phone: two puppets (made at the death, inside the delay, and freed when it ends), one camera, the live
# units hidden and their gunfire muted while it runs. It reads the recorder's ring buffer and never touches the match.
# Feature slapstick (B2): when the kill had a gag (KillGags, found by its group), the last TAIL seconds fly the victim's
# puppet in that gag from a still wide view (the bar stays up); BEFORE gives way so the tail ends by stop_time. The live
# match's gags are kept quiet and cleared while it runs: they are not its picture.

signal started()
signal ended(skipped: bool)

const DELAY: float = 0.8
const BEFORE: float = 4.0
const AFTER: float = 0.5
const RESPAWN_MARGIN: float = 1.0
const TURN_TO_VICTIM: Vector2 = Vector2(2.2, 0.7) # seconds before the kill: the view starts turning to the victim, and is on it
const CAMERA_BACK: float = 2.7
const CAMERA_UP: float = 1.75
const CAMERA_SIDE: float = 0.75
const CAMERA_FOLLOW: float = 9.0 # 1/s: how fast the camera catches up with where it wants to be
const CAMERA_CLEARANCE: float = 0.3
const GAGS_GROUP := &"kill_gags" # KillGags.GROUP (by name: no load path from here to the charm layer)
const MIN_BEFORE: float = 1.5 # the replay keeps at least this much fight before the kill when the tail needs room
const TAIL_BACK: Vector2 = Vector2(14.0, 0.75) # the wide view stands back max(x, the gag's height * y) along its path
const TAIL_SIDE: float = 5.0
const TAIL_UP: float = 1.5

var game_manager: GameManager = null
var recorder: ReplayRecorder = null
var hud: CanvasLayer = null
var replay: ReplayPlayer = null
var camera: Camera3D = null
var active: bool = false
## What the bar says, and the numbers behind it: {killer, weapon, distance}
var info: Dictionary = {}
## Match times of this killcam: the death, when it starts, the latest it may run to
var death_time: float = -1.0
var start_time: float = -1.0
var stop_time: float = -1.0
## Milliseconds the last death spent making the two puppets
var setup_ms: float = 0.0
## (event) -> bool: true for a click the safety menu's Report and Mute buttons take, not a skip (scripts/safety/)
var keep_input: Callable = Callable()

var _victim: BaseCharacter = null
var _killer_id: int = -1
var _victim_id: int = -1
var _hidden: Array = [] # live units hidden while the killcam runs, with their effects switches
var _ui: CanvasLayer = null
var _title: Label = null
var _tag: Label = null
var _hint: Label = null
var _cam_pos := Vector3.ZERO
var _cam_look := Vector3.ZERO
var _tail: Dictionary = {} # the victim's last gag (KillGags.tail_for), empty: no tail
var tail_until: float = -1.0 # match time the tail ends; < 0: not in the tail

static func attach(main: Node, gm: GameManager, rec: ReplayRecorder, display: CanvasLayer) -> Killcam:
	var cam := Killcam.new()
	cam.name = "Killcam"
	cam.game_manager = gm
	cam.recorder = rec
	cam.hud = display
	main.add_child(cam)
	return cam

func _ready() -> void:
	process_priority = 10 # after the replay has posed the puppets: the camera follows this frame's pose
	var stage := Node3D.new()
	stage.name = "Stage"
	add_child(stage)
	replay = ReplayPlayer.new()
	replay.name = "Replay"
	stage.add_child(replay)
	camera = Camera3D.new()
	camera.fov = 70.0
	stage.add_child(camera)
	_build_ui()
	game_manager.unit_killed.connect(_on_unit_killed)
	game_manager.unit_respawned.connect(func(unit: BaseCharacter) -> void:
		if unit == _victim:
			cancel())
	game_manager.match_ended.connect(func(_winner_is_blue: bool) -> void: cancel())

func _build_ui() -> void:
	_ui = CanvasLayer.new()
	_ui.layer = 40
	_ui.visible = false
	add_child(_ui)
	var panel := PanelContainer.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE)
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	panel.offset_bottom = -90.0
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.add_child(panel)
	var rows := VBoxContainer.new()
	rows.alignment = BoxContainer.ALIGNMENT_CENTER
	panel.add_child(rows)
	_tag = Label.new()
	_tag.text = "KILLCAM"
	_tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_tag.add_theme_color_override("font_color", Color(1.0, 0.82, 0.25))
	_tag.add_theme_font_size_override("font_size", 14)
	rows.add_child(_tag)
	_title = Label.new()
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.add_theme_font_size_override("font_size", 24)
	rows.add_child(_title)
	_hint = Label.new()
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.add_theme_font_size_override("font_size", 13)
	_hint.modulate = Color(1, 1, 1, 0.6)
	rows.add_child(_hint)

## The bar's line for a kill
static func caption(killer: String, weapon: String, distance: float) -> String:
	return "Killed by %s  -  %s, %d m" % [killer, weapon if weapon != "" else "unknown weapon", roundi(distance)]

func _on_unit_killed(victim: BaseCharacter, killer: BaseCharacter, _is_headshot: bool) -> void:
	if not victim.is_player_controlled() or killer == null or recorder == null or game_manager.is_game_over:
		return
	cancel()
	_victim = victim
	_victim_id = recorder.id_of(victim)
	_killer_id = recorder.id_of(killer)
	if _victim_id < 0 or _killer_id < 0:
		return
	death_time = recorder.now()
	start_time = death_time + DELAY
	stop_time = death_time + game_manager.respawn_time_left(victim) - RESPAWN_MARGIN
	info = {"killer": killer.character_name, "weapon": killer.current_weapon.weapon_name if killer.current_weapon else "",
		"distance": killer.global_position.distance_to(victim.global_position)}
	# the two puppets are made now, while the player watches their own fall, not at the cut
	var t0 := Time.get_ticks_usec()
	for team in [victim.team, killer.team]:
		replay.spare.append(ReplayPlayer.make_puppet(replay, team))
	setup_ms = (Time.get_ticks_usec() - t0) / 1000.0

## Drops a killcam that is waiting or running (the player is back, the match is over)
func cancel() -> void:
	start_time = -1.0
	if active:
		finish(false)
	else:
		_release()

# Frees the puppets: between deaths the match carries no extra models, guns or voices
func _release() -> void:
	replay.stop()
	for p: Node in replay.spare:
		p.queue_free()
	replay.spare.clear()

func _process(delta: float) -> void:
	if not active:
		if start_time >= 0.0 and game_manager.match_time >= start_time:
			start_time = -1.0
			_begin()
		return
	if game_manager.match_time >= stop_time or (tail_until >= 0.0 and game_manager.match_time >= tail_until):
		finish(false)
		return
	if not replay.playing and tail_until < 0.0:
		if _tail.is_empty() or not _start_tail():
			finish(false)
		return
	_hint.text = "any key or tap to skip   -   back in %d" % ceili(game_manager.respawn_time_left(_victim))
	_follow(delta)

func _gags() -> Node:
	return get_tree().get_first_node_in_group(GAGS_GROUP) if is_inside_tree() else null

func _begin() -> void:
	var gags := _gags()
	_tail = gags.call("tail_for", _victim) if gags and is_instance_valid(_victim) else {}
	tail_until = -1.0
	var before := BEFORE
	if not _tail.is_empty(): # the tail must end by stop_time: the fight before the kill gives way, down to MIN_BEFORE
		before = clampf(stop_time - game_manager.match_time - AFTER - float(_tail.seconds), MIN_BEFORE, BEFORE)
	var rec := recorder.recording.slice(death_time - before - 0.2, death_time + AFTER + 0.2)
	if rec.unit_at(_killer_id, death_time).is_empty() or rec.unit_at(_victim_id, death_time).is_empty():
		_release()
		return
	active = true
	if not _tail.is_empty():
		gags.set("quiet", true)
		gags.call("clear")
	replay.only_ids = [_killer_id, _victim_id]
	replay.play(rec, death_time - before, death_time + AFTER)
	# the live match goes quiet and out of sight behind the killcam (it keeps running)
	_hidden = ReplayPlayer.hide_live(game_manager.scores.keys())
	if hud:
		hud.visible = false
	_title.text = caption(info["killer"], info["weapon"], info["distance"])
	# the killer's streak, when this kill made one ("TRIPLE KILL", "3 HEADSHOTS IN A ROW", "34 M SHOT")
	info["streak"] = ""
	for m: Dictionary in ReplayHighlights.find(rec):
		if m["hero"] == _killer_id and absf(float(m["key_time"]) - death_time) < 0.05:
			info["streak"] = m["hook"]
			break
	_tag.text = "KILLCAM" if info["streak"] == "" else "KILLCAM  -  " + String(info["streak"])
	_hint.text = "any key or tap to skip"
	_ui.visible = true
	_place_camera(true)
	camera.make_current()
	started.emit()

## The replay is over: the victim's puppet flies its gag again from where it stands, seen from a still wide view
func _start_tail() -> bool:
	var gags := _gags()
	var victim := replay.puppet(_victim_id)
	if gags == null or victim == null:
		return false
	var dir: Vector3 = _tail.dir
	if dir.length_squared() < 0.01:
		dir = Vector3.FORWARD
	var at := victim.global_position
	var team := int(victim.get("team"))
	var model := victim
	victim.visible = false
	gags.call("replay_gag", at, dir, team, _tail.gag, _tail.accent, model)
	var side := dir.cross(Vector3.UP).normalized()
	var up := float(_tail.up)
	_cam_pos = at - dir * maxf(TAIL_BACK.x, up * TAIL_BACK.y) + side * TAIL_SIDE + Vector3.UP * TAIL_UP
	_cam_look = at + dir * float(_tail.far) * 0.5 + Vector3.UP * up * 0.5 # the middle of the arc
	camera.global_position = _cam_pos
	camera.look_at(_cam_look, Vector3.UP)
	tail_until = minf(game_manager.match_time + float(_tail.seconds), stop_time)
	return true

## Ends the killcam (skipped by the player, or run out) and gives the view back
func finish(skipped: bool) -> void:
	if not active:
		return
	active = false
	tail_until = -1.0
	var gags := _gags()
	if gags and not _tail.is_empty():
		gags.call("clear") # a skip mid-tail takes the replayed flight out of the live view
		gags.set("quiet", false)
	_tail = {}
	_release()
	ReplayPlayer.show_live(_hidden)
	_hidden.clear()
	_ui.visible = false
	if hud and not game_manager.is_game_over:
		hud.visible = true
	var player_camera = _victim.get("camera") if is_instance_valid(_victim) else null
	if player_camera is Camera3D:
		(player_camera as Camera3D).make_current()
	ended.emit(skipped)

func _input(event: InputEvent) -> void:
	if not active or event.is_action("pause") or (keep_input.is_valid() and keep_input.call(event)):
		return
	var press: bool = (event is InputEventKey and event.pressed and not event.is_echo()) \
		or (event is InputEventMouseButton and event.pressed) or (event is InputEventScreenTouch and event.pressed)
	if press:
		get_viewport().set_input_as_handled()
		finish(true)

func _follow(delta: float) -> void:
	if tail_until < 0.0: # the tail's view stands still
		_place_camera(false, delta)

# Over the killer's shoulder, looking where the killer aims; in the last seconds before the kill the view turns
# onto the victim, so the moment itself shows both of them
func _place_camera(snap: bool, delta: float = 0.0) -> void:
	var killer := replay.puppet(_killer_id)
	var victim := replay.puppet(_victim_id)
	if killer == null or victim == null:
		return
	var head := killer.global_position + Vector3(0.0, CAMERA_UP, 0.0)
	var pitch := float(killer.get_meta(UnitState.META_PITCH, 0.0))
	var aim := -Basis(Vector3.UP, killer.rotation.y).z
	aim = Vector3(aim.x * cos(pitch), sin(pitch), aim.z * cos(pitch))
	var to_victim := (victim.global_position + Vector3(0.0, 1.0, 0.0) - head).normalized()
	var w := smoothstep(death_time - TURN_TO_VICTIM.x, death_time - TURN_TO_VICTIM.y, replay.time)
	var look_dir := aim.slerp(to_victim, w) if aim.angle_to(to_victim) < PI - 0.01 else to_victim
	var flat := Vector3(look_dir.x, 0.0, look_dir.z).normalized()
	if flat.length_squared() < 0.01:
		flat = -Basis(Vector3.UP, killer.rotation.y).z
	var side := flat.cross(Vector3.UP).normalized()
	var want := head - flat * CAMERA_BACK + side * CAMERA_SIDE
	var hit := killer.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(head, want, 1))
	if not hit.is_empty():
		want = head + (hit.position - head) * maxf(0.0, 1.0 - CAMERA_CLEARANCE / maxf(0.01, head.distance_to(hit.position)))
	var look := head + look_dir * 12.0
	var k := 1.0 if snap else 1.0 - exp(-CAMERA_FOLLOW * delta)
	_cam_pos = _cam_pos.lerp(want, k)
	_cam_look = _cam_look.lerp(look, k)
	camera.global_position = _cam_pos
	if _cam_pos.distance_to(_cam_look) > 0.01:
		camera.look_at(_cam_look, Vector3.UP)
