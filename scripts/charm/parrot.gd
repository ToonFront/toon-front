class_name Parrot
extends Node3D
# The lighthouse parrot repeats the last announcer line, badly (GAME_DESIGN 4, running jokes). It sits on the map's
# perch (Wildlife.parrot_perch) and listens to the player's radio card: 2-6 s after a line it says it again with the
# words cut short or shuffled and a squawk, as a subtitle over the perch and a pitched-up bark - but only when the
# player stands within RANGE_M of it (out of range the line is dropped, not saved). A newer line replaces one waiting.
# It never says a player's name: every word of any unit's name is struck out before it speaks.
# Display only, client side (each player hears its own commander): no network, its own seeded generator.
# Until wildlife has a parrot model (assets/props/parrot/) the bird is a few kit-coloured parts made here.

const GROUP := &"charm_parrot"
const RANGE_M: float = 25.0
const DELAY_S := Vector2(2.0, 6.0)
const SQUAWKS: Array = ["Squawk!", "Rawk!", "Brawk!"]
const SHOW_S: float = 3.0
## The subtitle: fixed on-screen size (about 17 px tall on a 720-px view, whatever the distance)
const FONT_SIZE: int = 32
const PIXEL_SIZE: float = 0.0011
const SUBTITLE_Y: float = 0.85
const BARK_PITCH: float = 1.6
const BARK_VOICE := {"base_hz": 480.0, "steps": [0.0, 5.0, 9.0, 12.0], "wave": "square"}
const SEED: int = 1789
## Kit palette (tools/world_kit/kit.py PALETTE): leaf, leaf_dark, tile_a, ochre, rubber
const GREEN := Color("5f9e45")
const GREEN_DARK := Color("3f7a3a")
const RED := Color("c2603c")
const BEAK := Color("c99a2e")

var perch: Vector3 = Vector3.ZERO:
	set(value):
		perch = value
		if bird:
			bird.position = value
## Repeats spoken: {t, line, text}
var said: Array = []
## Lines heard while the player was out of range at the time to speak
var missed: int = 0
var clock: float = 0.0
var bird: Node3D = null
var subtitle: Label3D = null
var bark: AudioStreamPlayer3D = null

var _main: Node = null
var _gm: GameManager = null
var _card: Node = null
var _pending: Dictionary = {}
var _rng := RandomNumberGenerator.new()

## The parrot of this map, or null when the map has no perch
static func make(main: Node, gm: GameManager) -> Parrot:
	var wild := main.find_child("Wildlife", true, false)
	if wild == null or wild.get("parrot_perch") == null:
		return null
	var node := Parrot.new()
	node.name = "Parrot"
	node._main = main
	node._gm = gm
	node._has_model = wild.get("_kinds") is Dictionary and (wild.get("_kinds") as Dictionary).has(&"parrot")
	node.perch = wild.get("parrot_perch")
	return node

var _has_model: bool = false

func _ready() -> void:
	add_to_group(GROUP)
	_rng.seed = SEED
	if not _has_model:
		bird = _make_bird()
		add_child(bird)
		bird.position = perch

func _physics_process(delta: float) -> void:
	clock += delta
	if _card == null:
		_listen()
	if not _pending.is_empty() and clock >= float(_pending.due):
		var line: String = _pending.line
		_pending = {}
		_speak(line)
	if subtitle and is_instance_valid(subtitle) and clock - float(subtitle.get_meta(&"born", 0.0)) > SHOW_S:
		subtitle.queue_free()
		subtitle = null

## A line on the radio card: repeat it 2-6 s from now (a newer one replaces it)
func hear(entry: Dictionary) -> void:
	var line := str(entry.get("text", "")).strip_edges()
	if line == "":
		return
	_pending = {"line": line, "due": clock + _rng.randf_range(DELAY_S.x, DELAY_S.y)}

## The line said badly: names struck out, then the words cut short or shuffled, and a squawk
static func garble(line: String, names: Array, rng: RandomNumberGenerator) -> String:
	var banned := {}
	for n in names:
		for part in str(n).split(" ", false):
			if _clean(part) != "":
				banned[_clean(part)] = true
	var words: Array = []
	for w in line.split(" ", false):
		if not banned.has(_clean(w)) and _clean(w) != "":
			words.append(w)
	var squawk: String = SQUAWKS[rng.randi() % SQUAWKS.size()]
	if words.size() <= 1:
		return " ".join(PackedStringArray(words + [squawk]))
	var out: Array = []
	if rng.randf() < 0.5: # cut short: it loses interest halfway
		out = words.slice(0, rng.randi_range(1, words.size() - 1))
		out.append(out[out.size() - 1]) # and says the last word twice
	else:
		out = words.duplicate()
		for i in range(out.size() - 1, 0, -1): # its own shuffle: never the global generator
			var j := rng.randi_range(0, i)
			var keep = out[i]
			out[i] = out[j]
			out[j] = keep
		if out == words:
			out.push_back(out.pop_front())
	out.append(squawk)
	return " ".join(PackedStringArray(out))

func _speak(line: String) -> void:
	var p := _local_player()
	if p == null or p.global_position.distance_to(perch) > RANGE_M:
		missed += 1
		return
	var text := garble(line, _names(), _rng)
	if subtitle and is_instance_valid(subtitle):
		subtitle.queue_free()
	subtitle = Label3D.new()
	subtitle.text = text
	subtitle.font_size = FONT_SIZE
	subtitle.pixel_size = PIXEL_SIZE
	subtitle.fixed_size = true
	subtitle.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	subtitle.no_depth_test = true
	subtitle.outline_size = 10
	subtitle.outline_modulate = GREEN_DARK.darkened(0.4)
	subtitle.render_priority = 2
	subtitle.set_meta(&"born", clock)
	add_child(subtitle)
	subtitle.position = perch + Vector3(0.0, SUBTITLE_Y, 0.0)
	if bark == null:
		bark = AudioStreamPlayer3D.new()
		bark.bus = GibberishVoice.ensure_bus()
		bark.max_distance = RANGE_M * 1.5
		add_child(bark)
	bark.position = perch
	bark.stream = GibberishVoice.stream_for(text, BARK_VOICE)
	bark.pitch_scale = BARK_PITCH
	bark.play()
	said.append({"t": clock, "line": line, "text": text})

func _listen() -> void:
	var cv := _main.get_node_or_null("CommanderVoice") if is_instance_valid(_main) else null
	var card = cv.get("card") if cv else null
	if card is Node and is_instance_valid(card) and card.has_signal(&"line_shown"):
		_card = card
		_card.line_shown.connect(hear)

## Every name a unit of the match goes by (the shown name and the server's)
func _names() -> Array:
	var out: Array = []
	if _gm:
		for unit in _gm.scores.keys():
			if is_instance_valid(unit):
				out.append(str(unit.character_name))
				out.append(Moderation.true_name(unit))
	return out

func _local_player() -> Player:
	for node in get_tree().get_nodes_in_group("characters"):
		if node is Player:
			return node
	return null

static func _clean(w: String) -> String:
	var out := ""
	for i in w.length():
		var c := w[i]
		if c.to_lower() != c.to_upper() or c.is_valid_int():
			out += c.to_lower()
	return out

## A small parrot of four kit-coloured parts, facing the sea like wildlife's would (yaw 2.4)
func _make_bird() -> Node3D:
	var root := Node3D.new()
	root.name = "Bird"
	root.rotation.y = 2.4
	var body := CapsuleMesh.new()
	body.radius = 0.09
	body.height = 0.3
	_part(root, body, GREEN, Vector3(0.0, 0.17, 0.0), Vector3(-0.35, 0.0, 0.0))
	var head := SphereMesh.new()
	head.radius = 0.075
	head.height = 0.15
	_part(root, head, RED, Vector3(0.0, 0.34, -0.05), Vector3.ZERO)
	var beak := PrismMesh.new()
	beak.size = Vector3(0.05, 0.07, 0.05)
	_part(root, beak, BEAK, Vector3(0.0, 0.33, -0.13), Vector3(-1.6, 0.0, 0.0))
	var tail := BoxMesh.new()
	tail.size = Vector3(0.07, 0.2, 0.02)
	_part(root, tail, GREEN_DARK, Vector3(0.0, 0.05, 0.1), Vector3(0.5, 0.0, 0.0))
	return root

func _part(root: Node3D, mesh: Mesh, colour: Color, at: Vector3, tilt: Vector3) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = ToonKit.flat(colour, 0.3)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = at
	mi.rotation = tilt
	root.add_child(mi)
