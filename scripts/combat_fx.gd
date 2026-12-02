class_name CombatFX
extends Node3D
# Pooled bullet effects for the whole match: tracer streaks and impact bursts. A shot borrows one of each and
# they go back to the pool on their own, so ten units firing ten rounds a second make no nodes and free none.
# One CombatFX lives in the main scene; a test that fires a lone weapon gets one made on demand.
# Lane vfx (wave 5): a hit on a body, the muzzles and the heal zones are drawn by its ToonFX (scripts/vfx/).

const GROUP := "combat_fx"
const TRACER_POOL: int = 48
const IMPACT_POOL: int = 20
const TRACER_SPEED: float = 260.0 # metres per second: fast enough to read as a bullet, slow enough to see
const TRACER_LENGTH: float = 7.0
const TRACER_WIDTH: float = 0.07
const TRACER_MAX_DISTANCE: float = 60.0 # a miss into the sky is drawn this far, not to the end of the ray
const FLASH_SECONDS: float = 0.09
const BLAZING_COLOR := Color(1.0, 0.42, 0.08)
const SPARK_COLOR := Color(1.0, 0.7, 0.25)
const PLAIN_DAMAGE: float = 25.0 ## a hit whose damage the caller does not know
const IMPACT_SOUND_GAP_MS: int = 55 # ten guns firing at once must not stack ten impact sounds in one frame

const SFX_IMPACT_WORLD: AudioStream = preload("res://assets/audio/impact_world.wav")
const SFX_IMPACT_BODY: AudioStream = preload("res://assets/audio/impact_body.wav")

var _tracers: Array[MeshInstance3D] = []
var _tracer_data: Array[Dictionary] = [] # parallel to _tracers: {from, dir, dist, head}; empty = free
var _next_tracer: int = 0
var toon: ToonFX = null
var _sparks: Array[GPUParticles3D] = []
var _flashes: Array[MeshInstance3D] = []
var _flash_left: Array[float] = []
var _next_impact: int = 0
var _voice := AudioStreamPlayer3D.new()
var _last_impact_sound_ms: int = -IMPACT_SOUND_GAP_MS
var _rng := RandomNumberGenerator.new() # effects never draw from the global generator (seeded matches)

## The match's effect pool, made on first use when the scene has none
static func for_tree(tree: SceneTree) -> CombatFX:
	var fx := tree.get_first_node_in_group(GROUP) as CombatFX
	if fx == null:
		fx = CombatFX.new()
		fx.name = "CombatFX"
		tree.root.add_child(fx)
	return fx

func _enter_tree() -> void:
	add_to_group(GROUP)

func _ready() -> void:
	_rng.seed = 20261115
	make_toon.call_deferred() # a match server is known as one only after the whole scene is ready
	for i in TRACER_POOL:
		var tracer := MeshInstance3D.new()
		tracer.mesh = FxKit.tracer_mesh()
		tracer.material_override = FxKit.own_glow(true, 3.5, false)
		tracer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		tracer.visible = false
		add_child(tracer)
		_tracers.append(tracer)
		_tracer_data.append({})
	for i in IMPACT_POOL:
		var spark := FxKit.emitter({"amount": 7, "lifetime": 0.28, "color": SPARK_COLOR, "spread": 55.0, "speed": Vector2(2.5, 6.0),
			"gravity": Vector3(0, -12.0, 0), "size": Vector2(0.05, 0.11)})
		var flash := MeshInstance3D.new()
		flash.mesh = FxKit.quad()
		flash.material_override = FxKit.own_glow(false, 3.0, true)
		flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		flash.visible = false
		for node: Node3D in [spark, flash]:
			add_child(node)
		_sparks.append(spark)
		_flashes.append(flash)
		_flash_left.append(0.0)
	_voice.stream = AudioStreamPolyphonic.new()
	_voice.bus = &"World"
	_voice.max_distance = 40.0
	_voice.unit_size = 5.0
	add_child(_voice)
	_voice.play()

## The toon shapes' pool, made once; null on a match server, which draws nothing
func make_toon() -> ToonFX:
	if toon == null and _draws():
		toon = ToonFX.new()
		add_child(toon)
	return toon

func _draws() -> bool:
	if not is_inside_tree() or get_tree().root.has_node(^"NetServer"):
		return false
	var match_manager := get_parent().get_node_or_null(^"GameManager") # duck-typed (a load cycle); role 1 is SERVER
	return match_manager == null or match_manager.get("net_role") != 1

## How many tracers are in flight
func active_tracers() -> int:
	return _tracer_data.filter(func(d: Dictionary) -> bool: return not d.is_empty()).size()

func tracer(from: Vector3, to: Vector3, colour: Color, is_blazing: bool) -> void:
	var path := to - from
	var dist := minf(path.length(), TRACER_MAX_DISTANCE)
	if dist < 0.5:
		return
	var index := _next_tracer
	_next_tracer = (_next_tracer + 1) % TRACER_POOL
	_tracer_data[index] = {"from": from, "dir": path.normalized(), "dist": dist, "head": 0.0}
	var node := _tracers[index]
	FxKit.tint(node, BLAZING_COLOR if is_blazing else colour)
	node.visible = true
	_place_tracer(index)

## `along` is the way the round flew, `damage` what it did, `struck` ToonFX.struck: a body hit is drawn by its size
func impact(at: Vector3, normal: Vector3, surface: WeaponBase.Surface, is_blazing: bool, along: Vector3 = Vector3.ZERO, damage: float = PLAIN_DAMAGE,
		struck: Dictionary = {}) -> void:
	var on_unit := surface == WeaponBase.Surface.CHARACTER
	if _draws():
		if on_unit:
			make_toon().hit(at, along if along != Vector3.ZERO else -normal, damage, struck.get("head", false), struck.get("unit"))
		else:
			_world_burst(at, normal, is_blazing)
	var now := Time.get_ticks_msec()
	if now - _last_impact_sound_ms < IMPACT_SOUND_GAP_MS:
		return
	_last_impact_sound_ms = now
	_voice.global_position = at
	var playback := FxKit.voice(_voice)
	if playback:
		playback.play_stream(SFX_IMPACT_BODY if on_unit else SFX_IMPACT_WORLD, 0.0, -12.0, _rng.randf_range(0.85, 1.2))

func _world_burst(at: Vector3, normal: Vector3, is_blazing: bool) -> void:
	var index := _next_impact
	_next_impact = (_next_impact + 1) % IMPACT_POOL
	var burst := _sparks[index]
	burst.global_position = at + normal * 0.03
	(burst.process_material as ParticleProcessMaterial).direction = normal
	burst.restart()
	burst.emitting = true
	var flash := _flashes[index]
	flash.global_position = at + normal * 0.05
	flash.scale = Vector3.ONE * (0.55 if is_blazing else 0.36)
	FxKit.tint(flash, BLAZING_COLOR if is_blazing else SPARK_COLOR)
	flash.visible = true
	_flash_left[index] = FLASH_SECONDS

func _process(delta: float) -> void:
	for index in TRACER_POOL:
		var data := _tracer_data[index]
		if data.is_empty():
			continue
		data["head"] += TRACER_SPEED * delta
		if data["head"] - TRACER_LENGTH >= data["dist"]:
			_tracer_data[index] = {}
			_tracers[index].visible = false
		else:
			_place_tracer(index)
	for index in IMPACT_POOL:
		if _flash_left[index] > 0.0:
			_flash_left[index] -= delta
			if _flash_left[index] <= 0.0:
				_flashes[index].visible = false

# The streak runs from its tail to its head along the bullet's path, clipped to the path's two ends
func _place_tracer(index: int) -> void:
	var data := _tracer_data[index]
	var dist: float = data["dist"]
	var head := minf(data["head"], dist)
	var tail := clampf(data["head"] - TRACER_LENGTH, 0.0, dist)
	var length := maxf(0.05, head - tail)
	var dir: Vector3 = data["dir"]
	var up := Vector3.UP if absf(dir.y) < 0.99 else Vector3.RIGHT
	var facing := Basis.looking_at(dir, up)
	_tracers[index].global_transform = Transform3D(facing.scaled(Vector3(TRACER_WIDTH, TRACER_WIDTH, length)), data["from"] + dir * tail)

# A node made in a member's initializer joins the tree in _ready; when this node is freed without ever entering the tree
# (a Main the web build's guard drops, scripts/front/match_loader.gd), it goes with this one instead of leaking
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for held: Variant in [_voice]:
			if is_instance_valid(held) and (held as Node).get_parent() == null:
				(held as Node).free()
