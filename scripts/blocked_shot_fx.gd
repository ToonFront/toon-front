class_name BlockedShotFX
extends Node3D
# The blocked-shot puff (GAME_DESIGN 7.2 R1 and 7.3): a round that ends on cover while an enemy of the shooter
# stands close behind it, on the round's line, leaves a dust puff and a dull thud there, so the shooter sees that
# the cover took it. A plain miss into a wall or the ground keeps CombatFX's spark alone.
# Cosmetic and local. It hears every shot through WeaponFX: offline the round of WeaponBase.fire, on a net client
# the own predicted round and the others' EV_SHOT end points (NetClient._draw_shot), so a net client draws it too.
# The server's WeaponFX is off, so the server draws nothing. Pooled like CombatFX: no node is made per shot.

const GROUP := "blocked_shot_fx"
const POOL: int = 10
const CORRIDOR_M: float = 0.9 # an enemy's chest or head this close to the round's line, past the impact, was the aim
const BEHIND_MAX_M: float = 25.0 # and at most this far behind the cover
# The line is drawn from the gun's muzzle, which can stand up to about this far from where the round's ray started
# (the camera ray by the right shoulder; a puppet's gun swings with its pose). Pivoting on the impact, that error
# grows with the distance past it, so the corridor does too, up to CORRIDOR_MAX_M.
const ORIGIN_SLACK_M: float = 1.0
const CORRIDOR_MAX_M: float = 2.5
const PUFF_COLOR := Color(0.86, 0.8, 0.7)
const THUD_PITCH: float = 0.55 # the world impact an octave and a bit down: a dull thud, not a ricochet
const THUD_DB: float = -9.0
const SOUND_GAP_MS: int = 80
const SFX_THUD: AudioStream = preload("res://assets/audio/impact_world.wav")

## How many puffs were shown, and where the last one was (the staged tests read these)
var shown: int = 0
var last_at: Vector3 = Vector3.INF

var _puffs: Array[GPUParticles3D] = []
var _next: int = 0
var _voice := AudioStreamPlayer3D.new()
var _last_sound_ms: int = -SOUND_GAP_MS

## The match's puff pool, made on first use when the scene has none
static func for_tree(tree: SceneTree) -> BlockedShotFX:
	var fx := tree.get_first_node_in_group(GROUP) as BlockedShotFX
	if fx == null:
		fx = BlockedShotFX.new()
		fx.name = "BlockedShotFX"
		tree.root.add_child(fx)
	return fx

func _enter_tree() -> void:
	add_to_group(GROUP)

func _ready() -> void:
	for i in POOL:
		var puff := FxKit.emitter({"amount": 9, "lifetime": 0.55, "color": PUFF_COLOR, "spread": 75.0, "speed": Vector2(0.5, 1.6),
			"gravity": Vector3(0, 0.8, 0), "size": Vector2(0.18, 0.38), "additive": false})
		add_child(puff)
		_puffs.append(puff)
	_voice.stream = AudioStreamPolyphonic.new()
	_voice.bus = &"World"
	_voice.max_distance = 40.0
	_voice.unit_size = 5.0
	add_child(_voice)
	_voice.play()

## The enemy of `shooter` that a round from `from` stopped at `to` was on its way to, or null: the nearest one
## whose chest or head lies within CORRIDOR_M of the round's line, beyond the impact.
static func enemy_behind(shooter: BaseCharacter, from: Vector3, to: Vector3) -> BaseCharacter:
	if shooter == null or not shooter.is_inside_tree():
		return null
	var path := to - from
	var reach := path.length()
	if reach < 0.01:
		return null
	var dir := path / reach
	var best: BaseCharacter = null
	var best_t := INF
	for node in shooter.get_tree().get_nodes_in_group("characters"):
		var c := node as BaseCharacter
		if c == null or c.team == shooter.team or c.health_component.is_dead:
			continue
		for height in [c.aim_height, c.head_height]:
			var point: Vector3 = c.global_position + Vector3(0.0, height, 0.0)
			var t := (point - from).dot(dir)
			if t < reach - 0.05 or t > reach + BEHIND_MAX_M or t >= best_t:
				continue
			var corridor := minf(CORRIDOR_MAX_M, CORRIDOR_M + ORIGIN_SLACK_M * maxf(0.0, t - reach) / reach)
			if point.distance_to(from + dir * t) <= corridor:
				best = c
				best_t = t
	return best

## True when the map itself (layer 1) is where a round from `from` ended at `to`. A net client's own round that
## struck a unit's body also says WORLD (NetClient._client_resolve has no hit box to name): that is no cover.
func is_cover(from: Vector3, to: Vector3) -> bool:
	var dir := (to - from).normalized()
	var probe := PhysicsRayQueryParameters3D.create(to - dir * 0.05, to + dir * 0.05, 1)
	return not get_world_3d().direct_space_state.intersect_ray(probe).is_empty()

## A round of `shooter` ended on the world at `to`: a puff when cover stopped it short of an enemy. True if shown.
func on_shot(shooter: BaseCharacter, from: Vector3, to: Vector3, normal: Vector3) -> bool:
	if enemy_behind(shooter, from, to) == null or not is_cover(from, to):
		return false
	shown += 1
	last_at = to
	var puff := _puffs[_next]
	_next = (_next + 1) % POOL
	puff.global_position = to + normal * 0.06
	(puff.process_material as ParticleProcessMaterial).direction = normal
	puff.restart()
	puff.emitting = true
	var now := Time.get_ticks_msec()
	if now - _last_sound_ms >= SOUND_GAP_MS:
		_last_sound_ms = now
		_voice.global_position = to
		var playback := _voice.get_stream_playback() as AudioStreamPlaybackPolyphonic
		if playback:
			playback.play_stream(SFX_THUD, 0.0, THUD_DB, THUD_PITCH)
	return true
