class_name SoundCues
extends Control
# "Show sounds" (AccessSettings.show_sounds): which way the enemy's gunfire and footsteps come from, for a player
# who cannot hear them (a phone without headphones, a muted laptop, a deaf player). A mark on a ring round the
# crosshair points to the sound, relative to where the camera looks (top = ahead, right = to your right): a wedge
# with three strokes for gunfire, two dots for a footstep. It fades in CUE_SECONDS.
# Only what a hearing player would hear, and no more. A mark comes only from a sound this client plays anyway (a
# unit's shot_fired, a Footsteps.stepped), never the player's own or a mate's, and only inside that sound's own
# hearing range from the listener (the player's AudioListener3D): the distance at which the sound, as the audio code plays it, falls
# to HEARING_FLOOR_DB. That is read from the sound itself: the stream's loudness (its loudest 50 ms), the level it is
# played at (Footsteps.GAIN_DB per surface; the gun's shot_volume_db and WeaponFX.OTHERS_VOLUME_DB), the bus chain's
# own levels, the player node's attenuation model and unit_size, and never past its max_distance (the engine plays
# nothing beyond it). A mark past that range would give a player with the sound off more than a hearing player gets,
# and break the server's rule to cull what is beyond hearing. A mark gives the way, never the spot or the distance;
# a wall does not hide it (it does not hide the sound).

const RING_SHARE: float = 0.2 # the ring's radius, as a share of the view's height
const CUE_SECONDS: float = 1.2
## The quietest level a sound is still heard at, in dBFS after its bus chain. Set so the loudest footstep surface
## (wood) carries about 20 m, the range the 2026-11-22 audit heard in a match; every other range follows from each
## sound's own numbers (sand about 11 m, stone about 9 m, grass about 16 m, the pistol about 32 m, the SMG its 60 m).
const HEARING_FLOOR_DB: float = -33.0
## Loudness (loudest 50 ms RMS, dBFS) of streams whose samples the engine does not hand to a script (Ogg Vorbis),
## measured with: ffmpeg -i <file> -af "asetnsamples=1102,astats=metadata=1:reset=1,ametadata=print:key=lavfi.astats.Overall.RMS_level" -f null -
## A stream in neither form counts as full scale (0 dBFS): its range is then its max_distance, and the suite fails
## until it is measured here (tests/suites/access.gd).
const MEASURED_LOUDNESS_DB := {"res://assets/audio/blaster.ogg": -7.9, "res://assets/audio/blaster_repeater.ogg": -0.6,
	# the finale: tools/make_finale_sounds.py prints these the same way
	"res://assets/audio/finale_sting_victory.ogg": -4.6,
	"res://assets/audio/finale_sting_defeat.ogg": -3.9,
	"res://assets/audio/finale_outro.ogg": -20.5,
	# the kill gags: tools/make_gag_sounds.py prints these from the decoded Ogg (same window) and fails when they drift
	"res://assets/audio/gags/gag_plain_arc.ogg": -6.8,
	"res://assets/audio/gags/gag_blunderbuss_blowback.ogg": -7.8,
	"res://assets/audio/gags/gag_keg_skyhigh.ogg": -7.5,
	"res://assets/audio/gags/gag_rifle_zip.ogg": -9.5,
	"res://assets/audio/gags/gag_pepper_corkscrew.ogg": -6.8,
	"res://assets/audio/gags/gag_pug_bounce.ogg": -8.4,
	"res://assets/audio/gags/gag_grapnel_twang.ogg": -8.6,
	"res://assets/audio/gags/gag_spyglass_pop.ogg": -12.3,
	"res://assets/audio/gags/gag_ladle_bell.ogg": -10.4,
	"res://assets/audio/gags/gag_sandbag_whump.ogg": -7.7}
const LOUDNESS_WINDOW_S: float = 0.05
const MAX_CUES: int = 16
const SCAN_SECONDS: float = 1.0 # how often units that came into the match since are listened to
const OUTLINE := Color(0.0, 0.0, 0.0, 0.7)

## The marks on screen: {kind: &"gunfire" or &"footstep", at: Vector3 where the sound was, age: seconds}
var cues: Array[Dictionary] = []

static var _loudness: Dictionary = {} # stream path -> dBFS, measured once
var _heard: Dictionary = {} # instance id of each unit already listened to
var _drawn: bool = false # marks were on screen last frame
var _scan_left: float = 0.0

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_scan()

## Where each mark points now: [{kind, angle_deg (0 ahead, +90 right, +-180 behind), age}]
func shown() -> Array:
	var out: Array = []
	var camera := get_viewport().get_camera_3d()
	if camera == null or not AccessSettings.show_sounds:
		return out
	for cue in cues:
		out.append({"kind": cue["kind"], "angle_deg": rad_to_deg(angle_to(ear_view(camera), cue["at"])), "age": cue["age"]})
	return out

## The way to `at` as the listener hears it, in radians: 0 ahead, + to the right
static func angle_to(view: Transform3D, at: Vector3) -> float:
	var local := view.basis.inverse() * (at - view.origin)
	return atan2(local.x, -local.z)

## Where the sound is heard from, turned the way the camera looks (the ear stands at the listener, not at the lens)
func ear_view(camera: Camera3D) -> Transform3D:
	return Transform3D(camera.global_transform.basis.orthonormalized(), listener())

func _process(delta: float) -> void:
	_scan_left -= delta
	if _scan_left <= 0.0:
		_scan()
	if cues.is_empty() and not _drawn:
		return
	for cue in cues:
		cue["age"] += delta
	cues = cues.filter(func(c: Dictionary) -> bool: return c["age"] < CUE_SECONDS)
	_drawn = not cues.is_empty()
	queue_redraw() # once more after the last mark fades, to clear it

# ---- hearing ranges ----------------------------------------------------------------------

## How far a sound is heard: where `loudness_db + volume_db + bus_db`, attenuated the way `player` attenuates, falls
## to HEARING_FLOOR_DB; never past the player's max_distance
static func hearing_range(loudness_db: float, volume_db: float, bus_db: float, player: AudioStreamPlayer3D) -> float:
	var headroom := loudness_db + volume_db + bus_db - HEARING_FLOOR_DB
	var reach := INF
	match player.attenuation_model: # as AudioStreamPlayer3D._get_attenuation_db computes it
		AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE:
			reach = player.unit_size * pow(10.0, headroom / 20.0)
		AudioStreamPlayer3D.ATTENUATION_INVERSE_SQUARE_DISTANCE:
			reach = player.unit_size * pow(10.0, headroom / 40.0)
		AudioStreamPlayer3D.ATTENUATION_LOGARITHMIC:
			reach = player.unit_size * exp(-headroom / -20.0)
	return minf(reach, player.max_distance) if player.max_distance > 0.0 else reach

## A footstep on `surface`, played on `voice` (the unit's voice): its loudest variant, at Footsteps.GAIN_DB
static func step_range_m(surface: StringName, voice: AudioStreamPlayer3D) -> float:
	var loudest := -INF
	for stream: AudioStream in Footsteps.STREAMS.get(surface, []):
		loudest = maxf(loudest, loudness_db(stream))
	if voice == null or loudest == -INF:
		return 0.0
	return hearing_range(loudest, float(Footsteps.GAIN_DB.get(surface, 0.0)), bus_chain_db(voice.bus), voice)

## Another unit's shot from `weapon`: its ShootAudio at the gun's shot volume, under the player's own guns
static func gun_range_m(weapon: WeaponBase) -> float:
	var audio := weapon.get_node_or_null("ShootAudio") as AudioStreamPlayer3D
	if audio == null:
		audio = weapon.find_child("ShootAudio", true, false) as AudioStreamPlayer3D
	if audio == null or audio.stream == null:
		return 0.0
	var volume := (weapon.stats.shot_volume_db if weapon.stats else 0.0) + WeaponFX.OTHERS_VOLUME_DB
	return hearing_range(loudness_db(audio.stream), volume, bus_chain_db(audio.bus), audio)

## A bus's own level plus every bus it sends to, down to Master (the mix as designed, not the player's volumes)
static func bus_chain_db(bus: StringName) -> float:
	var total := 0.0
	var name := str(bus)
	for i in AudioServer.bus_count:
		var index := AudioServer.get_bus_index(name)
		if index <= 0:
			break
		total += AccessSettings.design_db(name)
		name = str(AudioServer.get_bus_send(index))
	return total

## Whether a stream's loudness is known (its samples, or a measurement in MEASURED_LOUDNESS_DB)
static func loudness_known(stream: AudioStream) -> bool:
	var wav := stream as AudioStreamWAV
	return (wav != null and wav.format == AudioStreamWAV.FORMAT_16_BITS and not wav.data.is_empty()) or MEASURED_LOUDNESS_DB.has(stream.resource_path)

## The loudest LOUDNESS_WINDOW_S of a stream, RMS, in dBFS: from its samples (16-bit WAV), else the measured table,
## else 0 dBFS
static func loudness_db(stream: AudioStream) -> float:
	if stream == null:
		return -INF
	var key := stream.resource_path if stream.resource_path != "" else str(stream.get_instance_id())
	if _loudness.has(key):
		return _loudness[key]
	var level := float(MEASURED_LOUDNESS_DB.get(stream.resource_path, 0.0))
	var wav := stream as AudioStreamWAV
	if wav and wav.format == AudioStreamWAV.FORMAT_16_BITS and not wav.data.is_empty():
		var channels := 2 if wav.stereo else 1
		var count := wav.data.size() / 2
		var window := maxi(1, int(wav.mix_rate * LOUDNESS_WINDOW_S) * channels)
		var best := 0.0
		var start := 0
		while start < count:
			var sum := 0.0
			var end := mini(count, start + window)
			for i in range(start, end):
				var v := wav.data.decode_s16(i * 2) / 32768.0
				sum += v * v
			best = maxf(best, sum / maxf(1.0, end - start))
			start += window / 4
		level = 10.0 * log(maxf(best, 1e-12)) / log(10.0)
	_loudness[key] = level
	return level

# ---- listening ---------------------------------------------------------------------------

# Listens to every unit in the match (a scan catches units that came in by other ways than the GameManager's
# unit_spawned, such as an online client's)
func _scan() -> void:
	_scan_left = SCAN_SECONDS
	for node in get_tree().get_nodes_in_group("characters"):
		if node is BaseCharacter:
			listen(node)

## Listens to one unit's guns and footfalls, once
func listen(unit: BaseCharacter) -> void:
	if unit == null or _heard.has(unit.get_instance_id()):
		return
	_heard[unit.get_instance_id()] = true
	for weapon in unit.weapons:
		var reach := gun_range_m(weapon)
		weapon.shot_fired.connect(func(_is_blazing: bool) -> void: _hear(unit, &"gunfire", weapon.global_position, reach))
	var feet := unit.get_node_or_null("CharacterModel/Footsteps") as Footsteps
	var voice := _voice_of(unit)
	if feet and voice:
		var ranges := {}
		for surface: StringName in Footsteps.STREAMS:
			ranges[surface] = step_range_m(surface, voice)
		feet.stepped.connect(func(surface: StringName, at: Vector3) -> void: _hear(unit, &"footstep", at, float(ranges.get(surface, 0.0))))

# The unit's voice: the 3D player its footsteps sound on (CharacterVisual's polyphonic one)
static func _voice_of(unit: BaseCharacter) -> AudioStreamPlayer3D:
	var visual := unit.get_node_or_null("CharacterModel")
	if visual == null:
		return null
	for child in visual.get_children():
		if child is AudioStreamPlayer3D and (child as AudioStreamPlayer3D).stream is AudioStreamPolyphonic:
			return child
	return null

## Where this screen hears from: the current AudioListener3D (the player's head), else the current camera, as the
## engine does
func listener() -> Vector3:
	var me := EnemyCue.viewer(get_tree())
	var ear := me.get_node_or_null("AudioListener3D") as AudioListener3D if me else null
	if ear and ear.is_current():
		return ear.global_position
	var camera := get_viewport().get_camera_3d()
	return camera.global_position if camera else Vector3.INF

func _hear(unit: BaseCharacter, kind: StringName, at: Vector3, reach: float) -> void:
	if not AccessSettings.show_sounds or not is_instance_valid(unit):
		return
	var me := EnemyCue.viewer(get_tree())
	if me == null or unit == me or unit.team == me.team or not (listener().distance_to(at) <= reach):
		return
	cues.append({"kind": kind, "at": at, "age": 0.0})
	if cues.size() > MAX_CUES:
		cues.pop_front()

## Where it draws now: the ring the marks sit on
func drawn_rects() -> Array:
	var r := size.y * RING_SHARE + 24.0
	return [Rect2(size * 0.5 - Vector2(r, r), Vector2(r, r) * 2.0)] if AccessSettings.show_sounds and not cues.is_empty() else []

func _draw() -> void:
	if not AccessSettings.show_sounds or cues.is_empty():
		return
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var centre := size * 0.5
	var radius := size.y * RING_SHARE
	var me := EnemyCue.viewer(get_tree())
	var colour := TeamPalette.color(1 - int(me.team)) if me else Color.WHITE
	for cue in cues:
		var angle := angle_to(ear_view(camera), cue["at"])
		var dir := Vector2(sin(angle), -cos(angle))
		var side := Vector2(-dir.y, dir.x)
		var alpha := clampf(1.0 - cue["age"] / CUE_SECONDS, 0.0, 1.0)
		var tint := Color(colour.lightened(0.25), alpha)
		var back := Color(OUTLINE, OUTLINE.a * alpha)
		var at := centre + dir * radius
		if cue["kind"] == &"gunfire":
			var from := angle - PI / 2.0 - 0.2
			draw_arc(centre, radius, from, from + 0.4, 12, back, 9.0, true)
			draw_arc(centre, radius, from, from + 0.4, 12, tint, 5.0, true)
			for k in [-1.0, 0.0, 1.0]:
				var stroke: Vector2 = (dir + side * k * 0.35).normalized()
				draw_line(at + stroke * 8.0, at + stroke * 20.0, back, 6.0, true)
				draw_line(at + stroke * 8.0, at + stroke * 20.0, tint, 3.0, true)
		else:
			for k in [-1.0, 1.0]:
				draw_circle(at + side * k * 6.0, 5.5, back)
				draw_circle(at + side * k * 6.0, 4.0, tint)
