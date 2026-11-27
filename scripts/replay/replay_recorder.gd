class_name ReplayRecorder
extends Node
# Records the match as it is played: every unit 20 times a second (UnitState.capture), and every shot, hit, kill,
# respawn, flag capture and ticket change as an event. It only listens: no rule, unit or random number is touched,
# so a seeded match plays the same with it as without it.
#
# Two modes:
#   ring (default)  keeps the last RING_SECONDS: the killcam plays from it
#   full            keeps the whole match and writes it to `save_path` when the match ends
#                   (game:  godot --path . -- record=/abs/path.tfr ; tools: ReplayRecorder.attach(gm, path))

const RING_SECONDS: float = 10.0
const RING_MARGIN: float = 1.0 # kept beyond the window, so a killcam asked for at the edge still has its first sample
const TICKS_PER_SAMPLE: int = 60 / ReplayRecording.SAMPLE_HZ
const HIT_MATCH_M: float = 0.05 # a shot's end and a hit's point closer than this are the same bullet

signal saved(path: String)

var recording := ReplayRecording.new()
var window: float = RING_SECONDS
var save_path: String = ""
var game_manager: GameManager = null

## Time this recorder spent working (sampling and its signal handlers), for the frame budget
var cost_usec: int = 0
var cost_frames: int = 0

var _units: Dictionary = {} # id -> unit
var _next_id: int = 0
var _flags: Array[CapturePoint] = []
var _clock: float = 0.0 # match time at the end of the last physics frame: events of this frame are stamped _clock + dt
var _tick: int = 0
var _last_tickets := Vector2i(-1, -1)
var _pending_hit: Dictionary = {} # attacker instance id -> [victim id, headshot, point]
var _started: bool = false
const GAGS_GROUP := &"kill_gags" # KillGags.GROUP, by name

## Adds a recorder next to the match. `path` (or `-- record=<path>` on the command line) records the whole match.
static func attach(gm: GameManager, path: String = "") -> ReplayRecorder:
	var rec := ReplayRecorder.new()
	rec.name = "ReplayRecorder"
	rec.game_manager = gm
	if path == "":
		for a in OS.get_cmdline_user_args():
			if a.begins_with("record="):
				path = a.substr(7)
	if path != "":
		rec.save_path = path
		rec.window = INF
	gm.add_sibling(rec)
	# Main loads the map as its second child, right after GameManager (scripts/main.gd); keep it there
	var map_node := gm.get_parent().get_node_or_null("Map")
	if map_node and rec.get_index() < map_node.get_index():
		gm.get_parent().move_child(rec, map_node.get_index())
	return rec

func _ready() -> void:
	process_physics_priority = 1000 # after every unit and the match rules: a sample shows the frame's end state
	var tree := get_tree()
	_flags = ReplayWorld.flags(tree)
	recording.meta = {"map": ReplayWorld.map_id(tree), "sample_hz": ReplayRecording.SAMPLE_HZ, "flags": ReplayWorld.flag_info(tree),
		"extent": ReplayWorld.extent(tree), "starting_tickets": GameManager.STARTING_TICKETS, "respawn_delay": GameManager.RESPAWN_DELAY}
	for k in _flags.size():
		_flags[k].ownership_changed.connect(_on_flag_owner.bind(k))
	game_manager.unit_spawned.connect(_on_unit_spawned)
	game_manager.unit_killed.connect(_on_unit_killed)
	game_manager.unit_respawned.connect(_on_unit_respawned)
	game_manager.tickets_updated.connect(_on_tickets)
	game_manager.match_ended.connect(_on_match_ended)
	_listen_deeds.call_deferred() # lane clip: the voice is attached after the recorder
	for unit: BaseCharacter in game_manager.scores:
		_on_unit_spawned(unit)

func full_match() -> bool:
	return window == INF

## Stamp for an event happening now (inside the current physics frame)
func now() -> float:
	return _clock + (1.0 / Engine.physics_ticks_per_second if _started else 0.0)

func id_of(unit: Node) -> int:
	return int(unit.get_meta(UnitState.META_ID, -1)) if unit else -1

func _event(e: Array) -> void:
	recording.add_event(e)

# ---- the units ----------------------------------------------------------------------------

func _on_unit_spawned(unit: BaseCharacter) -> void:
	var t0 := Time.get_ticks_usec()
	if not unit.has_meta(UnitState.META_ID):
		unit.set_meta(UnitState.META_ID, _next_id)
	var id := id_of(unit)
	_next_id = maxi(_next_id, id + 1)
	if _units.has(id):
		return
	_units[id] = unit
	recording.units[id] = {"team": int(unit.team), "name": unit.character_name}
	_event([now(), ReplayRecording.Kind.SPAWN, id, int(unit.team), unit.character_name])
	unit.health_component.damage_taken.connect(_on_damage.bind(unit))
	for k in unit.weapons.size():
		unit.weapons[k].shot_resolved.connect(_on_shot.bind(unit, k))
	unit.tree_exiting.connect(_on_unit_left.bind(unit))
	cost_usec += Time.get_ticks_usec() - t0

func _on_unit_left(unit: BaseCharacter) -> void:
	var id := id_of(unit)
	if _units.get(id) == unit:
		_units.erase(id)
		_event([now(), ReplayRecording.Kind.LEAVE, id])

func _on_damage(amount: float, is_headshot: bool, attacker: Node, victim: BaseCharacter) -> void:
	var t0 := Time.get_ticks_usec()
	var vid := id_of(victim)
	var aid := id_of(attacker)
	_event([now(), ReplayRecording.Kind.DAMAGE, vid, aid, amount, is_headshot])
	var at := victim.health_component.last_hit_position
	if attacker and at.is_finite(): # a bullet (a burn tick has no point): the shot that follows in this call is it
		_pending_hit[attacker.get_instance_id()] = [vid, is_headshot, at]
	cost_usec += Time.get_ticks_usec() - t0

func _on_shot(from: Vector3, to: Vector3, normal: Vector3, surface: WeaponBase.Surface, is_blazing: bool, shooter: BaseCharacter, weapon_index: int) -> void:
	var t0 := Time.get_ticks_usec()
	var target := -1
	var headshot := false
	var key := shooter.get_instance_id()
	if _pending_hit.has(key):
		var hit: Array = _pending_hit[key]
		_pending_hit.erase(key)
		if (hit[2] as Vector3).distance_to(to) < HIT_MATCH_M:
			target = hit[0]
			headshot = hit[1]
	_event([now(), ReplayRecording.Kind.SHOT, id_of(shooter), from, to, normal, int(surface), is_blazing, target, headshot, weapon_index])
	cost_usec += Time.get_ticks_usec() - t0

func _on_unit_killed(victim: BaseCharacter, killer: BaseCharacter, is_headshot: bool) -> void:
	var t0 := Time.get_ticks_usec()
	var vid := id_of(victim)
	var weapon_name := ""
	var distance := -1.0
	var killer_hp := 0.0
	if killer:
		weapon_name = killer.current_weapon.weapon_name if killer.current_weapon else ""
		distance = killer.global_position.distance_to(victim.global_position)
		killer_hp = killer.health_component.current_hp
	_event([now(), ReplayRecording.Kind.KILL, vid, id_of(killer), is_headshot, weapon_name, distance, killer_hp])
	_listen_gags()
	cost_usec += Time.get_ticks_usec() - t0

# ---- the kill gags (feature slapstick): the optional gag field of a KILL event -------------------------------------

## KillGags (found by its group name: no load path from here to the charm layer) says which gag it played once the
## victim's death beat is over; the lean server and a client with gags off have none, and their KILL events stay 8 long
func _listen_gags() -> void:
	var g := get_tree().get_first_node_in_group(GAGS_GROUP) if is_inside_tree() else null
	if g and g.has_signal(&"gag_played") and not g.is_connected(&"gag_played", _on_gag_played):
		g.connect(&"gag_played", _on_gag_played)
	_listen_deeds()

## The newest KILL event of this victim gets [gag, accent]: a new array, so a slice taken before keeps its own
func _on_gag_played(victim: Node, _killer: Node, gag: StringName, accent: StringName) -> void:
	var vid := id_of(victim)
	var events := recording.events
	for i in range(events.size() - 1, -1, -1):
		var e: Array = events[i]
		if e[1] == ReplayRecording.Kind.KILL and int(e[2]) == vid:
			if e.size() == ReplayRecording.KILL_GAG:
				events[i] = e + [String(gag), String(accent)]
				_event([now(), ReplayRecording.Kind.ROLE, vid, _role_id(victim), float(e[0])]) # lane clip: the yelp slot
			return

# ---- the commander's deed lines (lane clip): DEED events, the clip scorer's caption -----------------------------

var _deed_voice: Node = null

## The voice (a sibling, by name) says when it picks a deed line for the listener; found again at each kill
func _listen_deeds() -> void:
	var v := get_parent().get_node_or_null("CommanderVoice") if is_inside_tree() and _deed_voice == null else null
	if v and v.has_signal(&"deed_line"):
		_deed_voice = v
		v.connect(&"deed_line", _on_deed_line)

## The line's facts reach the voice's `heard` right after the signal: they fill the event's slot dictionary then
func _on_deed_line(deed: String, step: int, line_id: String) -> void:
	var v := _deed_voice
	var slots := {}
	_event([now(), ReplayRecording.Kind.DEED, id_of(v.call(&"listener")), deed, step, line_id, slots])
	_deed_slots.call_deferred(v, line_id, slots)

func _deed_slots(v: Node, line_id: String, slots: Dictionary) -> void:
	var heard: Array = v.get(&"heard") if is_instance_valid(v) else []
	for i in range(heard.size() - 1, -1, -1):
		if str(heard[i].get("id", "")) == line_id:
			slots.merge(heard[i].get("slots", {}))
			return

static func _role_id(unit: Node) -> String:
	var state := unit.get_node_or_null("RoleState") if unit else null
	var def: Resource = state.get(&"role") if state else null
	return String(def.get(&"id")) if def else ""

func _on_unit_respawned(unit: BaseCharacter) -> void:
	_event([now(), ReplayRecording.Kind.RESPAWN, id_of(unit)])

func _on_flag_owner(new_owner: CapturePoint.OwnerTeam, old_owner: CapturePoint.OwnerTeam, index: int) -> void:
	_event([now(), ReplayRecording.Kind.FLAG, index, int(new_owner), int(old_owner)])

func _on_tickets(blue: int, red: int) -> void:
	var tickets := Vector2i(blue, red)
	if tickets != _last_tickets:
		_last_tickets = tickets
		_event([now(), ReplayRecording.Kind.TICKETS, blue, red])

func _on_match_ended(winner_is_blue: bool) -> void:
	_event([now(), ReplayRecording.Kind.END, winner_is_blue])
	_take_sample(now())
	if save_path != "":
		save()

func save(path: String = save_path) -> Error:
	var err := recording.save(path)
	if err == OK:
		saved.emit(path)
	return err

# ---- the clock and the samples ------------------------------------------------------------

func _physics_process(_delta: float) -> void:
	if game_manager == null or game_manager.is_game_over or _units.is_empty():
		return
	var t0 := Time.get_ticks_usec()
	_started = true
	_clock = game_manager.match_time
	if _tick % TICKS_PER_SAMPLE == 0:
		_take_sample(_clock)
		if not full_match():
			recording.drop_before(_clock - window - RING_MARGIN)
	_tick += 1
	_pending_hit.clear()
	cost_usec += Time.get_ticks_usec() - t0
	cost_frames += 1

func _take_sample(t: float) -> void:
	var states: Array = []
	for id: int in _units:
		var unit: BaseCharacter = _units[id]
		if is_instance_valid(unit) and unit.is_inside_tree():
			states.append(UnitState.capture(unit))
	var flags: Array = []
	for f in _flags:
		flags.append([int(f.current_owner), f.capture_progress, f.is_contested])
	recording.add_sample(ReplayRecording.encode_sample(t, Vector2i(game_manager.blue_tickets, game_manager.red_tickets), flags, states), t)

## Mean milliseconds per physics frame this recorder has cost so far
func cost_ms_per_frame() -> float:
	return cost_usec / 1000.0 / maxf(1.0, cost_frames)

## The last `seconds` of play as a stand-alone recording (the killcam's copy: the ring keeps moving)
func last_seconds(seconds: float) -> ReplayRecording:
	return recording.slice(_clock - seconds, _clock + 1.0)
