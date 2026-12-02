class_name JuiceSound
extends RefCounted
# The streak banner's chimes (lane juice), made in code: a bell arpeggio, one more note and a higher root for each
# rung of the ladder. No voice, no file (D8; PROVENANCE.csv row "scripts/juice/juice_sound.gd").

const RATE: int = 22050
const NOTE_S: float = 0.09
const RING_S: float = 0.5
const STEPS := [0, 4, 7, 12, 16] # semitones of the arpeggio

static var _cache: Dictionary = {}

## The chime of rung `rung` (0 = the first step of the ladder)
static func chime(rung: int) -> AudioStreamWAV:
	if _cache.has(rung):
		return _cache[rung]
	var root := 523.25 * pow(2.0, 2.0 * rung / 12.0)
	var notes := mini(rung + 2, STEPS.size())
	var length := int((NOTE_S * (notes - 1) + RING_S) * RATE)
	var data := PackedByteArray()
	data.resize(length * 2)
	for i in length:
		var t := float(i) / RATE
		var v := 0.0
		for n in notes:
			var start := NOTE_S * n
			if t < start:
				continue
			var u := t - start
			var f := root * pow(2.0, STEPS[n] / 12.0)
			v += (sin(TAU * f * u) + 0.35 * sin(TAU * f * 2.76 * u)) * exp(-u * 7.0) * minf(1.0, u * 400.0)
		data.encode_s16(i * 2, int(clampf(v * 0.28, -1.0, 1.0) * 32000.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = RATE
	wav.data = data
	_cache[rung] = wav
	return wav
