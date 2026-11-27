class_name MatchMusic
extends Node
# The match's music in four states (GAME_DESIGN.md section 8.3), ready for the faction motif: nothing here is
# composed. A state only moves forward, except Contest back to Calm:
#   CALM         no flag contested (the district ambience carries the sound)
#   CONTEST      a flag is contested; it holds CONTEST_HOLD_S after the last one, so a fight does not flicker
#   FINAL_STAND  the match arc's final stand (and its overtime: the pulse turns into a faster fuse tick)
#   RESULT       the match is over (the game-over screen plays the victory or defeat sting)
# `tracks` holds a stream a state (a looped AudioStream, or an AudioStreamInteractive later): when one is set it plays
# from that state on, crossfaded. Today only FINAL_STAND sounds: a soft tick from the existing UI click, once a
# second, twice a second in overtime. `state_changed` is the hook for whatever plays the motif later.

signal state_changed(state: int, state_name: String)

enum State { CALM, CONTEST, FINAL_STAND, RESULT }
const STATE_NAMES: Array[String] = ["calm", "contest", "final_stand", "result"]
const CONTEST_HOLD_S: float = 8.0
const FADE_S: float = 1.0
const BUS := &"UI" # a Music bus comes with the motif (data/audio/bus_layout.tres)
const PULSE_STREAM: AudioStream = preload("res://assets/audio/ui_click.wav")
const PULSE_SECONDS: float = 1.0
const FUSE_SECONDS: float = 0.5
const PULSE_DB: float = -16.0

var arc: MatchArc = null
var state: State = State.CALM
## A stream for each state (State -> AudioStream); empty slots are silent
var tracks: Dictionary = {State.CALM: null, State.CONTEST: null, State.FINAL_STAND: null, State.RESULT: null}
## Seconds since a flag was last seen contested
var calm_for: float = INF
## Pulses played so far (a test counts them; the sound itself cannot be heard headless)
var pulses: int = 0

var _flags: Array = []
var _pulse_clock: float = 0.0
var _pulse := AudioStreamPlayer.new()
var _track := AudioStreamPlayer.new()

static func attach(main: Node, match_arc: MatchArc) -> MatchMusic:
	var music := MatchMusic.new()
	music.name = "MatchMusic"
	music.arc = match_arc
	main.add_child(music)
	return music

func _ready() -> void:
	_flags = NetBoot.flags_in_order(get_tree())
	for player: AudioStreamPlayer in [_pulse, _track]:
		player.bus = BUS
		add_child(player)
	_pulse.stream = PULSE_STREAM
	_pulse.volume_db = PULSE_DB
	arc.final_stand_started.connect(func(_team: int) -> void: advance(State.FINAL_STAND))
	arc.gm.match_ended.connect(func(_winner_is_blue: bool) -> void: advance(State.RESULT))

func _physics_process(delta: float) -> void:
	if state >= State.FINAL_STAND:
		_tick_pulse(delta)
		return
	calm_for = 0.0 if _flags.any(func(f: CapturePoint) -> bool: return f.is_contested) else calm_for + delta
	if calm_for == 0.0:
		advance(State.CONTEST)
	elif state == State.CONTEST and calm_for >= CONTEST_HOLD_S:
		_set_state(State.CALM)

## Moves to `to` if it is ahead of the state now (the only way back is Contest to Calm, after the hold)
func advance(to: State) -> void:
	if to > state:
		_set_state(to)

func _set_state(to: State) -> void:
	state = to
	_pulse_clock = 0.0
	var stream: AudioStream = tracks.get(to)
	if stream:
		_track.stream = stream
		_track.volume_db = -40.0
		_track.play()
		create_tween().tween_property(_track, "volume_db", 0.0, FADE_S)
	elif _track.playing:
		_track.stop()
	state_changed.emit(to, STATE_NAMES[to])

func _tick_pulse(delta: float) -> void:
	if state != State.FINAL_STAND or tracks.get(State.FINAL_STAND) != null:
		return
	_pulse_clock += delta
	if _pulse_clock >= (FUSE_SECONDS if arc.in_overtime() else PULSE_SECONDS):
		_pulse_clock = 0.0
		pulses += 1
		_pulse.play()

# A node made in a member's initializer joins the tree in _ready; when this node is freed without ever entering the tree
# (a Main the web build's guard drops, scripts/front/match_loader.gd), it goes with this one instead of leaking
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for held: Variant in [_pulse, _track]:
			if is_instance_valid(held) and (held as Node).get_parent() == null:
				(held as Node).free()
