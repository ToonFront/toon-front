class_name DistrictAmbience
extends Node
# The sound of a place: the harbour round flag A (water on the piles, gulls, a creaking rope), the village round
# flag C (wind, a market's murmur), the wind on the hill at B. Each district's loop is as loud as the listener (the
# camera) is near its flag: full within NEAR_M, silent from FAR_M on, blended between. Which district a flag is
# comes from the flag (meta "district"), else from its point_id; the flags come from MapReader, so a new map only
# has to say which flag is which place. The loops play on the Ambience bus, so the mix and the master volume apply,
# and a loop that is silent is paused: nothing is decoded for nothing. The sea under it all is the map's own.

const LOOPS := {
	&"harbour": preload("res://assets/audio/ambience/amb_harbour.ogg"),
	&"village": preload("res://assets/audio/ambience/amb_village.ogg"),
	&"hill": preload("res://assets/audio/ambience/amb_hill.ogg"),
}
## The district of a flag that does not name its own
const BY_FLAG := {"alpha": &"harbour", "bravo": &"hill", "charlie": &"village"}
const META: StringName = &"district"
const NEAR_M: float = 10.0
const FAR_M: float = 34.0
## Each loop's level at full weight (decibels on the Ambience bus)
const LEVEL_DB := {&"harbour": -2.0, &"village": -5.0, &"hill": -6.0}
const BUS: StringName = &"Ambience"

var _players: Dictionary = {} # district -> AudioStreamPlayer
var _spots: Dictionary = {} # district -> Array of flag positions

func _ready() -> void:
	for flag: CapturePoint in MapReader.read(self)["flags"]:
		var district := StringName(flag.get_meta(META, BY_FLAG.get(flag.point_id, &"")))
		if LOOPS.has(district):
			if not _spots.has(district):
				_spots[district] = []
			(_spots[district] as Array).append(flag.global_position)
	for district: StringName in _spots:
		var stream := LOOPS[district] as AudioStreamOggVorbis
		stream.loop = true
		var player := AudioStreamPlayer.new()
		player.name = "Ambience_%s" % district
		player.stream = stream
		player.bus = BUS
		player.volume_db = -80.0
		add_child(player)
		player.play()
		player.stream_paused = true
		_players[district] = player

## How much of a district's loop is heard at `distance` metres from its flag (0..1)
static func weight(distance: float) -> float:
	return 1.0 - smoothstep(NEAR_M, FAR_M, distance)

## Each district's weight for a listener at `at` (the nearest of its flags counts)
func weights(at: Vector3) -> Dictionary:
	var out := {}
	for district: StringName in _spots:
		var best := 0.0
		for spot: Vector3 in _spots[district]:
			best = maxf(best, weight(Vector2(at.x - spot.x, at.z - spot.z).length()))
		out[district] = best
	return out

## The loop playing for a district (null when the map has no flag of it)
func player_of(district: StringName) -> AudioStreamPlayer:
	return _players.get(district) as AudioStreamPlayer

func _process(_delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var heard := weights(camera.global_position)
	for district: StringName in _players:
		var player: AudioStreamPlayer = _players[district]
		var share: float = heard[district]
		var paused := share <= 0.001
		if player.stream_paused != paused: # the web runtime (4.3) rebuilds an AudioBuffer on every write
			player.stream_paused = paused
		player.volume_db = (LEVEL_DB[district] as float) + linear_to_db(maxf(share, 0.001))
