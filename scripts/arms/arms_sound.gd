class_name ArmsSound
extends RefCounted
# The D20 weapons' sounds (GAME_DESIGN 4.7, "play by sound": a shot tells which role fired it). Each main brings its
# own shot (WeaponStats.shot_sound, made by tools/make_arms_sounds.py); the Pepperbox and the pistol keep their
# scenes' own. A lobbed keg resolves no ray, so WeaponFX (which plays on shot_resolved) never hears it: shot() plays
# its launch and burst() its burst. The pitch has its own RNG: a sound never moves the seeded match RNG.

const BURST_STREAM := preload("res://assets/audio/arms/arms_keg_burst.wav")
const BURST_REACH_M := 60.0 ## as far as the loudest gun carries (the SMG scene's max_distance)
const BURST_UNIT_SIZE := 9.0 ## the guns' own (scenes/weapons/*.tscn)
const SCENE_SHOT_META := &"arms_scene_shot" ## the scene's own stream, kept on the ShootAudio for a weapon that names none

static var _rng := RandomNumberGenerator.new()

static func _static_init() -> void:
	_rng.seed = 20261122 # a fixed seed, like combat_fx's: the moves randf lint wants every generator seeded

static func audio_of(weapon: WeaponBase) -> AudioStreamPlayer3D:
	return weapon.get_node_or_null("FX/ShootAudio") as AudioStreamPlayer3D if weapon else null

## Arms.equip: the weapon's own shot in its ShootAudio, or the scene's own back when the stats name none
static func bind(weapon: WeaponBase) -> void:
	var audio := audio_of(weapon)
	if audio == null:
		return
	if not audio.has_meta(SCENE_SHOT_META):
		audio.set_meta(SCENE_SHOT_META, audio.stream)
	audio.stream = weapon.stats.shot_sound if weapon.stats.shot_sound else audio.get_meta(SCENE_SHOT_META)

## A lobbed shot left the muzzle (ArmsKeg.launch; ArmsNet.draw_keg on a net client): its ShootAudio, as WeaponFX plays it
static func shot(weapon: WeaponBase) -> void:
	var audio := audio_of(weapon)
	if audio == null or audio.stream == null or not audio.is_inside_tree():
		return
	var wielder := weapon.get_parent()
	while wielder and not wielder is BaseCharacter:
		wielder = wielder.get_parent()
	var own := wielder != null and (wielder as BaseCharacter).is_player_controlled()
	audio.pitch_scale = _rng.randf_range(0.95, 1.05)
	audio.volume_db = weapon.stats.shot_volume_db + (0.0 if own else WeaponFX.OTHERS_VOLUME_DB)
	audio.play()

## The keg's burst at `at`: a positional player on the Weapons bus that frees itself when done (not a ShootAudio:
## match_flow counts those)
static func burst(tree: SceneTree, at: Vector3) -> AudioStreamPlayer3D:
	if tree == null:
		return null
	var player := AudioStreamPlayer3D.new()
	player.name = "KegBurstAudio"
	player.stream = BURST_STREAM
	player.bus = &"Weapons"
	player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	player.unit_size = BURST_UNIT_SIZE
	player.max_distance = BURST_REACH_M
	player.pitch_scale = _rng.randf_range(0.95, 1.05)
	(tree.current_scene if tree.current_scene else tree.root).add_child(player)
	player.global_position = at
	player.finished.connect(player.queue_free)
	player.play()
	return player
