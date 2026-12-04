class_name KitFx
extends Node3D
# Feature kits: what an ability does to a body, shown on that body for as long as it lasts (2026-11-25: "The
# character you hit visually caught on fire and said ow, ow, ouch: it was very clear"). One KitFx a unit, a child
# named "KitFx". Each effect kind has an effect node ("Fx_<kind>", on the body while the effect runs) and a comic
# word ("Word_<kind>", a Label3D over the head: it pops when the effect starts and stays WORD_SECONDS, or the
# effect's length if shorter), plus a short non-voice sound and a named, empty voice slot (D8: no synthetic voice).
#
# Presentation only: the sim never reads a KitFx. The ability code calls mark() where it applies the effect (offline
# and on the server). A match server draws nothing; it keeps the marks and RoleNet sends them (EV_FX) to the clients,
# which call mark() with the time left. The timers here run on _process (frame time): no sim path reads them.

const WORD_SECONDS: float = 1.5
## kind -> [word, colour of the word and the effect, the voice slot (empty until a person records it)]
## Word colours: kit.PALETTE entries only (burn brass, pepper tile_a, barge bone, launch ochre, spot glass_warm,
## heal leaf, party ice, dash bone); tears ice, soot rubber, bandage bone, rope badge rope. kits_abilities checks it.
const KINDS := {
	&"burn": ["HOT HOT HOT!", Color("c9973a"), &"voice_kit_burn"],
	&"pepper": ["ACHOO!", Color("c2603c"), &"voice_kit_pepper"],
	&"barge": ["OOF!", Color("e6dcc6"), &"voice_kit_barge"],
	&"launch": ["OW!", Color("c99a2e"), &"voice_kit_launch"],
	&"spot": ["HUH?!", Color("ffd98a"), &"voice_kit_spot"],
	&"heal": ["AHH...", Color("5f9e45"), &"voice_kit_heal"],
	&"party": ["HEAVE HO!", Color("cfe6ee"), &"voice_kit_party"],
	&"dash": ["", Color("e6dcc6"), &""], # the user's own cue while the barge runs: a trail, no word
	&"stagger": ["DIZZY!", Color("e6dcc6"), &""], # role wave, contract 2: cannot shoot or use a tool; stars and a wobble (no voice: an object sound only)
	&"glint": ["", Color("ffd98a"), &""], # lane deadeye: a charged Long Rifle's scope glints (RifleGlint draws it; no word, no sound)
	&"cloak": ["", Color("e6dcc6"), &""], # lane deadeye: the Stealth's smoke and the faded body (CloakVeil; no word)
	&"stab": ["", Color("e6dcc6"), &""], # lane deadeye: the Corsair's knife stab (KnifeSwing: the blade thrust; no word)
	&"cutlass": ["", Color("ffd98a"), &""], # lane cutlass: the Q's run is on (KnifeSwing: the knife grows into a cutlass; no word)
	&"lunge": ["", Color("ffd98a"), &""], # lane cutlass: a lunge of the run (the smear behind the body; no word)
}
## The voice slots a person still has to record (empty on purpose: D8). The gibberish bank stands in.
const VOICE_SLOTS: Array[StringName] = [&"voice_kit_burn", &"voice_kit_pepper", &"voice_kit_barge", &"voice_kit_launch",
	&"voice_kit_spot", &"voice_kit_heal", &"voice_kit_party"]
## kind -> the non-voice sound (made by tools/make_kit_sounds.py; a missing file plays nothing)
const SOUNDS := {&"burn": "res://assets/audio/kits/sizzle.ogg", &"pepper": "res://assets/audio/kits/pepper_puff.ogg",
	&"barge": "res://assets/audio/kits/thud.ogg", &"launch": "res://assets/audio/kits/boing.ogg", &"spot": "res://assets/audio/kits/ting.ogg",
	&"heal": "res://assets/audio/kits/chime.ogg", &"party": "res://assets/audio/kits/whoosh.ogg",
	&"stab": "res://assets/audio/kits/knife_swish.ogg"} # lane deadeye (tools/make_deadeye_sounds.py)
const HEAD_Y: float = 2.15

## kind -> seconds left of the effect; kind -> seconds left of the word
var left: Dictionary = {}
var word_left: Dictionary = {}
var _unit: Node3D = null

## Server: the marks to send, [unit, kind] -> the physics frame the effect ends on (RoleNet drains it)
static var server_marks: Dictionary = {}

## Visual and sound work (effect nodes, words, particles, sounds) only where something draws. A headless engine (the
## match server, the sims, the tests) keeps the timers alone: its dummy renderer logs 'Parameter "m" is null' for each
## runtime mesh or Label3D freed (Godot 4.3, probed in feature kits), and nobody sees or hears it there.
static func draws() -> bool:
	return DisplayServer.get_name() != "headless"

## The KitFx of a unit (made on first use)
static func of(unit: Node3D) -> KitFx:
	var fx := unit.get_node_or_null(^"KitFx") as KitFx
	if fx == null:
		fx = KitFx.new()
		fx.name = "KitFx"
		fx._unit = unit
		unit.add_child(fx)
	return fx

## An ability put effect `kind` on `unit` for `seconds` (a longer mark wins over a shorter one)
static func mark(unit: Node3D, kind: StringName, seconds: float) -> void:
	if unit == null or not is_instance_valid(unit) or not unit.is_inside_tree() or not KINDS.has(kind):
		return
	if unit.get_tree().root.has_node(^"NetServer"):
		var key := [unit, kind]
		var until := Engine.get_physics_frames() + int(ceilf(seconds * Engine.physics_ticks_per_second))
		server_marks[key] = maxi(int(server_marks.get(key, 0)), until)
		return
	of(unit).start(kind, seconds)

## Is effect `kind` showing on `unit` now (its node and, while it pops, its word): [effect node shown, word shown]
static func showing(unit: Node3D, kind: StringName) -> Array:
	var fx := unit.get_node_or_null(^"KitFx") as KitFx if unit else null
	if fx == null:
		return [false, false]
	var node := fx.get_node_or_null(NodePath("Fx_%s" % kind)) as Node3D
	var word := fx.get_node_or_null(NodePath("Word_%s" % kind)) as Node3D
	return [node != null and node.visible, word != null and word.visible]

## Is effect `kind` running on `unit` by its timers (drawn or not): [effect running, word up]
static func live(unit: Node3D, kind: StringName) -> Array:
	var fx := unit.get_node_or_null(^"KitFx") as KitFx if unit else null
	if fx == null:
		return [false, false]
	return [float(fx.left.get(kind, 0.0)) > 0.0, float(fx.left.get(kind, 0.0)) > 0.0 and float(fx.word_left.get(kind, 0.0)) > 0.0]

## The effect nodes and words built under a unit (0 where nothing draws)
static func drawn(unit: Node3D) -> int:
	var fx := unit.get_node_or_null(^"KitFx") if unit else null
	return 0 if fx == null else fx.get_children().filter(func(n: Node) -> bool: return n is VisualInstance3D or String(n.name).begins_with("Fx_") or String(n.name).begins_with("Word_")).size()

func start(kind: StringName, seconds: float) -> void:
	var fresh := float(left.get(kind, 0.0)) <= 0.0
	left[kind] = maxf(float(left.get(kind, 0.0)), seconds)
	if fresh:
		if String(KINDS[kind][0]) != "":
			word_left[kind] = minf(WORD_SECONDS, seconds)
		_play(kind)
	_show(kind, true)

func _process(delta: float) -> void:
	if _unit and is_instance_valid(_unit):
		var hc: Node = _unit.get(&"health_component")
		if hc and hc.get(&"is_dead") == true:
			for kind: StringName in left.keys():
				left[kind] = 0.0
				word_left[kind] = 0.0
	for kind: StringName in left.keys():
		left[kind] = maxf(0.0, float(left[kind]) - delta)
		word_left[kind] = maxf(0.0, float(word_left.get(kind, 0.0)) - delta)
		var on := float(left[kind]) > 0.0
		_show(kind, on)
		if not on:
			left.erase(kind)
			word_left.erase(kind)

func _show(kind: StringName, on: bool) -> void:
	if not draws():
		return
	var node := get_node_or_null(NodePath("Fx_%s" % kind)) as Node3D
	if node == null and on:
		node = _build(kind)
	if node:
		node.visible = on
		var p := node as GPUParticles3D
		if p:
			p.emitting = on
		for child in node.get_children():
			if child is GPUParticles3D:
				(child as GPUParticles3D).emitting = on
	var word := get_node_or_null(NodePath("Word_%s" % kind)) as Label3D
	var word_on := on and float(word_left.get(kind, 0.0)) > 0.0
	if word == null and word_on:
		word = _build_word(kind)
	if word:
		word.visible = word_on
		if word_on: # the pop: up and out over its life
			word.position.y = HEAD_Y + 0.35 + 0.25 * (1.0 - float(word_left[kind]) / WORD_SECONDS)

func _build_word(kind: StringName) -> Label3D:
	var word := Label3D.new()
	word.name = "Word_%s" % kind
	word.text = KINDS[kind][0]
	word.modulate = KINDS[kind][1]
	word.outline_modulate = Color("22242a") # kit.PALETTE rubber
	word.outline_size = 14
	word.font_size = 56
	word.pixel_size = 0.006
	word.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	word.no_depth_test = true
	word.fixed_size = false
	word.position = Vector3(0.0, HEAD_Y + 0.35, 0.0)
	add_child(word)
	return word

## The effect node of each kind: simple, cheap pieces (particles from FxKit, a few primitive meshes)
func _build(kind: StringName) -> Node3D:
	var colour: Color = KINDS[kind][1]
	var node := Node3D.new()
	match kind:
		&"burn": # the body's own flames (character_visual) burn too; this adds the rising embers
			node.add_child(FxKit.emitter({"amount": 10, "lifetime": 0.6, "one_shot": false, "color": colour, "direction": Vector3.UP,
				"spread": 25.0, "speed": Vector2(1.0, 2.2), "gravity": Vector3(0, 1.0, 0), "size": Vector2(0.06, 0.12)}))
			node.position = Vector3(0.0, 1.0, 0.0)
		&"pepper": # a red-orange puff on the head, and tears
			node.add_child(FxKit.emitter({"amount": 12, "lifetime": 0.7, "one_shot": false, "color": colour, "direction": Vector3.UP,
				"spread": 60.0, "speed": Vector2(0.3, 0.8), "gravity": Vector3(0, 0.3, 0), "size": Vector2(0.12, 0.22), "additive": false}))
			var tears := FxKit.emitter({"amount": 6, "lifetime": 0.5, "one_shot": false, "color": Color("cfe6ee"), "direction": Vector3.DOWN,
				"spread": 15.0, "speed": Vector2(0.2, 0.5), "size": Vector2(0.03, 0.05)})
			tears.position = Vector3(0.0, -0.15, -0.12)
			node.add_child(tears)
			node.position = Vector3(0.0, HEAD_Y - 0.25, 0.0)
		&"barge", &"launch": # stars round the head (and soot for the keg)
			node.add_child(FxKit.emitter({"amount": 8, "lifetime": 0.6, "one_shot": false, "color": colour, "direction": Vector3.UP,
				"spread": 80.0, "speed": Vector2(0.4, 1.0), "gravity": Vector3.ZERO, "size": Vector2(0.06, 0.1)}))
			if kind == &"launch":
				node.add_child(FxKit.emitter({"amount": 10, "lifetime": 0.8, "one_shot": false, "color": Color("22242a"), "direction": Vector3.UP,
					"spread": 50.0, "speed": Vector2(0.3, 0.9), "gravity": Vector3(0, 0.5, 0), "size": Vector2(0.12, 0.2), "additive": false}))
			node.position = Vector3(0.0, HEAD_Y - 0.1, 0.0)
		&"spot": # a short flash on the body (SpotBoard draws the marker over the head)
			node.add_child(FxKit.emitter({"amount": 10, "lifetime": 0.4, "one_shot": false, "color": colour, "direction": Vector3.UP,
				"spread": 180.0, "speed": Vector2(0.6, 1.4), "gravity": Vector3.ZERO, "size": Vector2(0.05, 0.09)}))
			node.position = Vector3(0.0, 1.0, 0.0)
		&"heal": # green sparkles and a bandage wrap round the arm
			node.add_child(FxKit.emitter({"amount": 10, "lifetime": 0.8, "one_shot": false, "color": colour, "direction": Vector3.UP,
				"spread": 40.0, "speed": Vector2(0.3, 0.8), "gravity": Vector3(0, 0.4, 0), "size": Vector2(0.05, 0.09)}))
			node.add_child(_ring(Color("e6dcc6"), 0.2, 0.05, Vector3(0.28, 0.25, 0.0)))
			node.position = Vector3(0.0, 1.0, 0.0)
		&"party": # a speed trail at the feet and a rope badge over the head
			node.add_child(FxKit.emitter({"amount": 14, "lifetime": 0.45, "one_shot": false, "color": colour, "direction": Vector3.UP,
				"spread": 10.0, "speed": Vector2(0.05, 0.2), "gravity": Vector3.ZERO, "size": Vector2(0.08, 0.14)}))
			node.add_child(_ring(Color("c8ae7a"), 0.16, 0.04, Vector3(0.0, HEAD_Y - 0.1, 0.0)))
			node.position = Vector3(0.0, 0.3, 0.0)
		&"stagger": # stars circling the head, and the body sways (StaggerWobble; the look only, never the sim)
			node.add_child(FxKit.emitter({"amount": 10, "lifetime": 0.5, "one_shot": false, "color": colour, "direction": Vector3.UP,
				"spread": 90.0, "speed": Vector2(0.5, 1.1), "gravity": Vector3.ZERO, "size": Vector2(0.07, 0.11)}))
			node.add_child((load("res://scripts/roles/kit/stagger_wobble.gd") as GDScript).new()) # by path: a new class_name needs an import first
			node.position = Vector3(0.0, HEAD_Y - 0.1, 0.0)
		&"dash": # the barging body's own trail
			node.add_child(FxKit.emitter({"amount": 16, "lifetime": 0.35, "one_shot": false, "color": colour, "direction": Vector3.UP,
				"spread": 20.0, "speed": Vector2(0.05, 0.2), "gravity": Vector3.ZERO, "size": Vector2(0.1, 0.18)}))
			node.position = Vector3(0.0, 0.9, 0.0)
		&"glint": # lane deadeye: the scope of a charged Long Rifle (it places itself at the muzzle, toward the camera)
			node.add_child(RifleGlint.new())
		&"cloak": # lane deadeye: Slip Away (the body fades for foes beyond 6 m, smoke at the feet, the knife in the hand)
			node.add_child(CloakVeil.new())
		&"stab": # lane deadeye: the Corsair's knife thrust
			node.add_child(KnifeSwing.new())
	node.name = "Fx_%s" % kind
	add_child(node)
	return node

static func _ring(colour: Color, radius: float, thick: float, at: Vector3) -> MeshInstance3D:
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = radius - thick
	torus.outer_radius = radius
	torus.rings = 12
	torus.ring_segments = 6
	ring.mesh = torus
	var m := StandardMaterial3D.new()
	m.albedo_color = colour
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ring.material_override = m
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.position = at
	return ring

func _play(kind: StringName) -> void:
	if not draws():
		return
	var path: String = SOUNDS.get(kind, "")
	if path == "" or not ResourceLoader.exists(path):
		return
	var player := AudioStreamPlayer3D.new()
	player.stream = load(path)
	player.bus = &"SFX" if AudioServer.get_bus_index(&"SFX") >= 0 else &"Master"
	player.unit_size = 8.0
	add_child(player)
	player.play()
	player.finished.connect(player.queue_free)
