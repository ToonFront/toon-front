class_name Shouts
extends Node3D
# The shout (GAME_DESIGN 4, "one ritual, one button"): a player presses H (or the HUZ touch button) and calls
# "Hip, hip!"; a mate within 15 m who shouts within 3 s answers "Huzzah!"; the third voice makes a chant (a bigger
# HUZZAH over the place of the call and a small burst of bunting). Bot mates answer sometimes. The rules are ShoutRules;
# a networked match runs them on the server (scripts/charm/charm_net.gd, ids 160-162), an offline match runs them here.
# The switch "Shouts" (Accessibility, Sound; on by default) stops it both ways: off, the player sends none and sees and
# hears none. A muted player's shout, and any chant with its voice, is never shown. Reduced motion keeps every cue but
# drops the rise, the bunting and the cheer clip.

const GROUP := &"charm_shouts"
const ACTION := &"shout"
const SECTION := "charm"
const KEY := "shouts"
const SEED: int = 20261123
const OPEN_TEXT := "Hip, hip!"
const ANSWER_TEXT := "Huzzah!"
const CHANT_TEXT := "HUZZAH!"
## The cue over a toon's head: its height over the feet (m), how far it rises, how long it stays (s)
const CUE_Y: float = 2.35
const CUE_RISE: float = 0.25
const CUE_S: float = 1.4
## The chant over the place of the call
const CHANT_Y: float = 3.2
const CHANT_S: float = 2.2
const BUNTING: int = 24
const CHEER := &"cheer"
const GESTURE_META := CharacterVisual.GESTURE_META

## The player's switch (config section [charm], key shouts; GameSettings.config_path "" keeps it in memory)
static var on: bool = true
static var _loaded: bool = false

## The offline match's rules (a networked match uses the server's)
var rules := ShoutRules.new(SEED)
var shown_shouts: int = 0
var shown_chants: int = 0
## Shouts this player made (a packet sent, or a shout the offline rules took)
var presses: int = 0
## What was shown: {t, unit, answer, chant}
var history: Array = []

var _gm: GameManager = null
var _player: Player = null
var _clock: float = 0.0
var _cues: Dictionary = {} # unit -> its live Label3D
var _live: Array = [] # {node, born, life, rise, y}

static func make(gm: GameManager) -> Shouts:
	var node := Shouts.new()
	node.name = "Shouts"
	node._gm = gm
	return node

static func set_on(value: bool) -> void:
	on = value
	_loaded = true
	if GameSettings.config_path == "":
		return
	var config := ConfigFile.new()
	config.load(GameSettings.config_path) # a missing file is fine: it is made
	config.set_value(SECTION, KEY, value)
	config.save(GameSettings.config_path)

static func load_setting() -> void:
	_loaded = true
	if GameSettings.config_path == "":
		return
	var config := ConfigFile.new()
	if config.load(GameSettings.config_path) == OK:
		on = bool(config.get_value(SECTION, KEY, true))

## The shout key: H (a key no other action uses), remappable through the Accessibility panel
static func ensure_action() -> void:
	if InputMap.has_action(ACTION):
		return
	InputMap.add_action(ACTION)
	var key := InputEventKey.new()
	key.physical_keycode = KEY_H
	InputMap.action_add_event(ACTION, key)

func _ready() -> void:
	add_to_group(GROUP)
	if not _loaded:
		load_setting()
	ensure_action()

func _physics_process(delta: float) -> void:
	_clock += delta
	var p := _local_player()
	if p and Input.is_action_just_pressed(ACTION) and p.has_mouse_focus():
		press()
	if _gm and _gm.net_role != GameManager.NetRole.CLIENT and rules.pending_bots() > 0:
		var units := _offline_units()
		for due: Array in rules.due_bots(_clock):
			var bot: BaseCharacter = units.get(int(due[0]))
			if is_instance_valid(bot) and not bot.health_component.is_dead:
				_show_result(rules.shout(int(due[0]), int(due[1]), bot.global_position, _clock, false), int(due[0]), units)
	_age_cues()

## The player shouts. False: the switch is off, the player is down, or the offline rules dropped it.
func press() -> bool:
	var p := _local_player()
	if not on or p == null or p.health_component.is_dead:
		return false
	if _gm and _gm.net_role == GameManager.NetRole.CLIENT:
		var client := get_tree().root.get_node_or_null("NetClient") as NetClient
		if client == null:
			return false
		client.transport.send(NetTransport.SERVER_PEER, CharmNet.shout_packet())
		presses += 1
		return true
	var units := _offline_units()
	var index := units.values().find(p)
	if index < 0:
		return false
	var key := int(units.keys()[index])
	var team := int(p.team)
	var r := rules.shout(key, team, p.global_position, _clock)
	if r.kind == ShoutRules.Kind.DROPPED:
		return false
	presses += 1
	_show_result(r, key, units)
	if r.kind == ShoutRules.Kind.OPEN:
		var bots: Array = []
		for k: int in units:
			var u: BaseCharacter = units[k]
			if not u is Player and is_instance_valid(u) and not u.health_component.is_dead:
				bots.append([k, int(u.team), u.global_position])
		rules.roll_bots(r, team, bots, _clock)
	return true

## Shows a shout event (EV_SHOUT or EV_CHANT); `units` maps a seat to its unit. False: not shown (the switch is
## off, another crew's, or a muted voice).
func show_event(e: Dictionary, units: Dictionary) -> bool:
	var p := _local_player()
	if not on or p == null:
		return false
	match int(e.type):
		CharmNet.EV_SHOUT:
			var u: BaseCharacter = units.get(int(e.shouter))
			if not is_instance_valid(u) or int(u.team) != int(p.team) or not Moderation.allows_from(u):
				return false
			_cue(u, bool(e.answer))
			shown_shouts += 1
			history.append({"t": _clock, "unit": u, "answer": bool(e.answer), "chant": false})
			return true
		CharmNet.EV_CHANT:
			var voices: Array = []
			for seat in e.voices:
				var v: BaseCharacter = units.get(int(seat))
				if is_instance_valid(v):
					voices.append(v)
			if voices.is_empty() or int(voices[0].team) != int(p.team):
				return false
			for v: BaseCharacter in voices:
				if not Moderation.allows_from(v):
					return false
			_chant(e.at, int(p.team))
			shown_chants += 1
			history.append({"t": _clock, "unit": voices[0], "answer": true, "chant": true})
			return true
	return false

## The live cue over a unit's head, or null
func cue_of(unit: Node) -> Node3D:
	var cue = _cues.get(unit)
	return cue if is_instance_valid(cue) else null

func _show_result(r: Dictionary, key: int, units: Dictionary) -> void:
	if r.kind == ShoutRules.Kind.DROPPED:
		return
	show_event({"type": CharmNet.EV_SHOUT, "id": -1, "shouter": key, "answer": r.kind == ShoutRules.Kind.ANSWER}, units)
	if r.chant:
		show_event({"type": CharmNet.EV_CHANT, "id": -1, "voices": (r.voices as Array).slice(0, ShoutRules.CHANT_VOICES), "at": r.at}, units)

func _cue(unit: BaseCharacter, answer: bool) -> void:
	var old := cue_of(unit)
	if old:
		old.queue_free()
	var text := ANSWER_TEXT if answer else OPEN_TEXT
	var label := _label(text, 44, TeamPalette.color(int(unit.team)))
	unit.add_child(label)
	label.position = Vector3(0.0, CUE_Y, 0.0)
	_cues[unit] = label
	_live.append({"node": label, "born": _clock, "life": CUE_S, "rise": 0.0 if AccessSettings.reduced_motion else CUE_RISE, "y": CUE_Y})
	_voice(label, text, _voice_of(unit))
	var visual := unit.get("visual") as CharacterVisual
	var anim := visual.animation_player if visual else null
	if anim and anim.has_animation(CHEER) and not AccessSettings.reduced_motion:
		anim.play(CHEER)
		unit.set_meta(GESTURE_META, anim.get_animation(CHEER).length) # seconds; CharacterVisual counts them down

func _chant(at: Vector3, team: int) -> void:
	var label := _label(CHANT_TEXT, 72, TeamPalette.color(team))
	add_child(label)
	label.global_position = at + Vector3(0.0, CHANT_Y, 0.0)
	_live.append({"node": label, "born": _clock, "life": CHANT_S, "rise": 0.0 if AccessSettings.reduced_motion else CUE_RISE, "y": label.position.y})
	_voice(label, CHANT_TEXT, {"base_hz": 140.0, "steps": [0.0, 4.0, 7.0], "wave": "square"})
	if AccessSettings.reduced_motion:
		return
	var burst := CPUParticles3D.new()
	burst.one_shot = true
	burst.amount = BUNTING
	burst.lifetime = 1.2
	burst.explosiveness = 1.0
	burst.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	burst.emission_sphere_radius = 0.4
	burst.direction = Vector3.UP
	burst.spread = 55.0
	burst.initial_velocity_min = 3.0
	burst.initial_velocity_max = 5.0
	burst.gravity = Vector3(0.0, -6.0, 0.0)
	burst.angular_velocity_min = -360.0
	burst.angular_velocity_max = 360.0
	var gradient := Gradient.new() # bunting: the crew's colour and starch cream, flag by flag
	gradient.set_color(0, TeamPalette.color(team))
	gradient.set_color(1, SentPacking.STARCH)
	gradient.interpolation_mode = Gradient.GRADIENT_INTERPOLATE_CONSTANT
	burst.color_initial_ramp = gradient
	var flag := QuadMesh.new()
	flag.size = Vector2(0.14, 0.1)
	var look := StandardMaterial3D.new()
	look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	look.vertex_color_use_as_albedo = true
	look.cull_mode = BaseMaterial3D.CULL_DISABLED
	look.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES # every flag faces the camera (a flat quad seen along X is an edge); the spin turns it in view
	flag.material = look
	burst.mesh = flag
	burst.position = to_local(at + Vector3(0.0, 2.0, 0.0)) # placed BEFORE add_child: a one-shot burst emits every flag in world space as it enters the tree
	add_child(burst)
	_live.append({"node": burst, "born": _clock, "life": 1.6, "rise": 0.0, "y": burst.position.y})

func _label(text: String, size: int, outline: Color) -> Label3D:
	var label := Label3D.new()
	label.text = text
	label.font_size = size
	label.outline_size = 12
	label.outline_modulate = outline.darkened(0.35)
	label.pixel_size = 0.006
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.fixed_size = false
	label.render_priority = 2
	return label

func _voice(at: Node3D, text: String, voice: Dictionary) -> void:
	var audio := AudioStreamPlayer3D.new()
	audio.stream = GibberishVoice.stream_for(text, voice)
	audio.bus = GibberishVoice.ensure_bus()
	audio.max_distance = ShoutRules.RANGE_M * 3.0
	at.add_child(audio)
	audio.play()

## A pitch of its own per toon, from its name (the same toon always sounds the same)
func _voice_of(unit: BaseCharacter) -> Dictionary:
	var n := absi(str(unit.character_name).hash())
	return {"base_hz": 170.0 + float(n % 5) * 28.0, "steps": [0.0, 4.0, 7.0], "wave": "square" if n % 2 == 0 else "triangle"}

func _age_cues() -> void:
	if _live.is_empty():
		return
	var keep: Array = []
	for cue: Dictionary in _live:
		var node: Node3D = cue.node
		if not is_instance_valid(node):
			continue
		var age := (_clock - float(cue.born)) / float(cue.life)
		if age >= 1.0:
			node.queue_free()
			continue
		if float(cue.rise) > 0.0:
			node.position.y = float(cue.y) + float(cue.rise) * age
		if node is Label3D and age > 0.7:
			(node as Label3D).modulate.a = (1.0 - age) / 0.3
			(node as Label3D).outline_modulate.a = (1.0 - age) / 0.3
		keep.append(cue)
	_live = keep

func _local_player() -> Player:
	if is_instance_valid(_player):
		return _player
	_player = null
	for node in get_tree().get_nodes_in_group("characters"):
		if node is Player:
			_player = node
			break
	return _player

## The offline match's units by key (their order in the score table)
func _offline_units() -> Dictionary:
	var out := {}
	if _gm == null:
		return out
	var i := 0
	for unit in _gm.scores.keys():
		out[i] = unit
		i += 1
	return out
