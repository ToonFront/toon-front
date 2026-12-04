extends Node
# Lane breakable (2026-12-02): what a break looks and sounds like. Decoration only: Breakables' `broke` signal comes
# in, nothing goes back to the sim. No physics body, no match RNG (a local generator, seeded by prop and state), no
# node outlives LIFE_S. A headless process (a server, a sim) makes nothing; a test sets `headless_too`.
#   sound   the stuff's object sound (wood, stone, sack) in 3D on the World bus, under the kill sound's level;
#           each later stage plays it lower (STEP_PITCH a stage): the ruin's step is the heaviest
#   dust    one puff that swells fast and settles slowly: DUST_S of the stuff (stone hangs longest)
#   pieces  PIECES_MIN to PIECES_MAX boxes on a thrown arc that come to rest; at most PIECES_CAP alive in all
#   shake   the local player's camera, within SHAKE_M of the prop

## Each stuff's sound by its whole path: static_lint and the web pack plan (scripts/front/pack_plan.gd) find a path
## only when it is written out (a "break_%s" pattern put the three WAVs in no pack)
const SOUNDS := {
	"wood": "res://assets/audio/breakables/break_wood.wav",
	"stone": "res://assets/audio/breakables/break_stone.wav",
	"sack": "res://assets/audio/breakables/break_sack.wav",
}
const SOUND_DB := -2.0 # the loudest of the three (sack, -13.3 dBFS) plays 7 dB under the kill sound (-7.8 dB)
const SOUND_UNIT_M := 9.0
const SOUND_REACH_M := 60.0
const LIFE_S := 3.0
const DUST_S := {"wood": 1.4, "stone": 3.0, "sack": 1.6}
const STEP_PITCH := 0.06
const PIECES_MIN := 4
const PIECES_MAX := 8
const PIECES_CAP := 24
const GRAVITY := 16.0
const SHAKE_M := 6.0
const SHAKE_TRAUMA := 0.4
const COLOURS := {"wood": Color(0.74, 0.55, 0.32), "stone": Color(0.78, 0.72, 0.6), "sack": Color(0.71, 0.6, 0.4)}
const DUST := Color(0.86, 0.8, 0.68)

## A test sets this to see the decoration in a headless run
static var headless_too: bool = false
static var _box: BoxMesh = null
static var _ball: SphereMesh = null

## Every burst alive: {node, age, floor, pieces: [{node, vel, spin}]}
var _bursts: Array[Dictionary] = []
var _owner: Node = null

static func attach(breakables: Node) -> Node:
	var fx: Node = (load("res://scripts/world/breakable_fx.gd") as GDScript).new()
	fx.name = "BreakableFx"
	fx.set(&"_owner", breakables)
	breakables.add_child(fx)
	breakables.connect(&"broke", Callable(fx, &"_on_broke"))
	fx.set_process(false)
	return fx

## The stuff's sound, and how loud it plays (its loudest 50 ms + SOUND_DB): the suite holds it under the kill sound
static func stream_of(stuff: String) -> AudioStream:
	var path := String(SOUNDS.get(stuff, ""))
	return load(path) as AudioStream if path != "" and ResourceLoader.exists(path) else null

static func level_db(stuff: String) -> float:
	return SoundCues.loudness_db(stream_of(stuff)) + SOUND_DB

func pieces_alive() -> int:
	var n := 0
	for burst in _bursts:
		n += (burst.pieces as Array).size()
	return n

func _on_broke(index: int, state: int, at: Vector3) -> void:
	if DisplayServer.get_name() == "headless" and not headless_too:
		return
	var props: Array = _owner.get(&"props")
	if index < 0 or index >= props.size():
		return
	var body: Node3D = props[index].body
	var box: AABB = props[index].box
	var stuff := String((props[index].kind as Dictionary).get("stuff", "wood"))
	var centre := body.global_transform * box.get_center()
	var floor_y := (body.global_transform * Vector3(box.get_center().x, box.position.y, box.get_center().z)).y
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([index, state])
	var burst := Node3D.new()
	burst.name = "Break"
	add_child(burst)
	burst.global_position = centre
	_sound(burst, stuff, rng, state)
	_dust(burst, maxf(box.size.x, box.size.z), float(DUST_S.get(stuff, 1.4)))
	var away := centre - at
	away.y = 0.0
	away = away.normalized() if away.length() > 0.05 else Vector3.ZERO
	var pieces: Array = []
	var count := rng.randi_range(PIECES_MIN, PIECES_MAX)
	while not _bursts.is_empty() and pieces_alive() + count > PIECES_CAP:
		_end(0)
	for i in count:
		var piece := MeshInstance3D.new()
		if _box == null:
			_box = BoxMesh.new()
			_box.size = Vector3.ONE
		piece.mesh = _box
		piece.material_override = ToonKit.flat(COLOURS.get(stuff, COLOURS["wood"]))
		piece.scale = Vector3(rng.randf_range(0.14, 0.34), rng.randf_range(0.08, 0.2), rng.randf_range(0.14, 0.42))
		burst.add_child(piece)
		piece.position = Vector3(rng.randf_range(-0.5, 0.5) * box.size.x, rng.randf_range(-0.2, 0.4) * box.size.y, rng.randf_range(-0.5, 0.5) * box.size.z)
		var turn := rng.randf_range(0.0, TAU)
		var vel := Vector3(cos(turn), 0.0, sin(turn)) * rng.randf_range(1.2, 3.4) + away * rng.randf_range(1.0, 3.0)
		vel.y = rng.randf_range(3.5, 6.5)
		pieces.append({"node": piece, "vel": vel, "spin": Vector3(rng.randf_range(-9.0, 9.0), rng.randf_range(-9.0, 9.0), rng.randf_range(-9.0, 9.0))})
	_bursts.append({"node": burst, "age": 0.0, "floor": floor_y, "pieces": pieces})
	set_process(true)
	_shake(centre)

func _sound(burst: Node3D, stuff: String, rng: RandomNumberGenerator, state: int) -> void:
	var stream := stream_of(stuff)
	if stream == null:
		return
	var player := AudioStreamPlayer3D.new()
	player.name = "BreakAudio"
	player.stream = stream
	player.bus = &"World"
	player.volume_db = SOUND_DB
	player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	player.unit_size = SOUND_UNIT_M
	player.max_distance = SOUND_REACH_M
	player.pitch_scale = rng.randf_range(0.94, 1.06) * (1.1 - STEP_PITCH * state)
	burst.add_child(player)
	player.play()

func _dust(burst: Node3D, width: float, seconds: float) -> void:
	var puff := MeshInstance3D.new()
	puff.name = "BreakDust"
	if _ball == null:
		_ball = SphereMesh.new()
		_ball.radius = 0.5
		_ball.height = 1.0
		_ball.radial_segments = 12
		_ball.rings = 6
	puff.mesh = _ball
	puff.material_override = ToonKit.flat(DUST)
	puff.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	burst.add_child(puff)
	puff.scale = Vector3.ONE * 0.5
	var full := clampf(width, 1.2, 2.6)
	var tween := puff.create_tween()
	tween.tween_property(puff, "scale", Vector3(full, full * 0.7, full), 0.25).set_ease(Tween.EASE_OUT)
	tween.tween_property(puff, "scale", Vector3.ONE * 0.01, seconds - 0.25).set_ease(Tween.EASE_IN)
	tween.tween_callback(puff.queue_free)

func _shake(centre: Vector3) -> void:
	for node in get_tree().get_nodes_in_group(&"characters"):
		var rig: Variant = node.get(&"camera_pivot") # only the local player has a camera rig
		if rig is Node and (node as Node3D).global_position.distance_to(centre) <= SHAKE_M:
			(rig as Node).call(&"add_trauma", SHAKE_TRAUMA * (1.0 - 0.5 * (node as Node3D).global_position.distance_to(centre) / SHAKE_M))

func _process(delta: float) -> void:
	var i := 0
	while i < _bursts.size():
		var burst := _bursts[i]
		burst.age += delta
		if burst.age >= LIFE_S:
			_end(i)
			continue
		var shrink := clampf((LIFE_S - float(burst.age)) / 0.4, 0.0, 1.0) # the last 0.4 s: the pieces shrink away
		for piece: Dictionary in burst.pieces:
			var node: MeshInstance3D = piece.node
			var vel: Vector3 = piece.vel
			if vel != Vector3.ZERO:
				vel.y -= GRAVITY * delta
				node.global_position += vel * delta
				node.rotation += (piece.spin as Vector3) * delta
				var rest := float(burst.floor) + node.scale.y * 0.5
				if node.global_position.y <= rest and vel.y < 0.0:
					node.global_position.y = rest
					node.rotation = Vector3(0.0, node.rotation.y, 0.0)
					vel = Vector3.ZERO
				piece.vel = vel
			if shrink < 1.0:
				node.scale *= maxf(shrink, 0.01) / maxf(float(piece.get("shrunk", 1.0)), 0.01)
				piece["shrunk"] = maxf(shrink, 0.01)
		i += 1
	if _bursts.is_empty():
		set_process(false)

func _end(i: int) -> void:
	var node: Node = _bursts[i].node
	_bursts.remove_at(i)
	if is_instance_valid(node):
		node.queue_free()
