class_name GibberishVoice
extends RefCounted
# The placeholder voice: toon gibberish made in code, until the recorded lines come (D8: about 40 core lines in
# English by real voices, the rest human-recorded gibberish; both wait for gate T3). Each run of up to three letters
# of the line is one blip; spaces and punctuation are pauses. Every character takes 1 / SPEAK_CPS seconds, so the
# voice is exactly as long as the text says. A blip's pitch is the voice's base moved by one of its steps (semitones),
# chosen from the text itself (a hash, never the match's random numbers): the same line always sounds the same.
# The blips are made once a voice and joined per line (no sample loop at line time). It plays on its own bus, Voice.

const BUS := &"Voice"
## Speaking rate, in characters a second (about 170 words a minute: a brisk cartoon radio)
const SPEAK_CPS: float = 14.0
const MIX_RATE: int = 16000
const LETTERS_PER_BLIP: int = 3
const AMPLITUDE: float = 0.42
const ATTACK_S: float = 0.008
const RELEASE_S: float = 0.03

## voice key -> step index -> letters (1..3) -> PackedByteArray of one blip
static var _blips: Dictionary = {}
## How many whole lines are kept: a line heard again reuses its buffer (a web build keeps every buffer it was ever
## given, so a new stream per line was a leak there and churn here). 64 lines of about 3 s are about 6 MB.
const LINES_KEPT: int = 64
## "text|voice key|gain" -> AudioStreamWAV, least recently heard first (a hit moves its key to the end)
static var _lines: Dictionary = {}

## The bus the voice plays on (in data/audio/bus_layout.tres; made here if a layout lacks it)
static func ensure_bus() -> StringName:
	if AudioServer.get_bus_index(BUS) < 0:
		AudioServer.add_bus()
		var index := AudioServer.bus_count - 1
		AudioServer.set_bus_name(index, BUS)
		AudioServer.set_bus_send(index, &"Master")
	return BUS

## How long a line is spoken
static func seconds_for(text: String) -> float:
	return text.length() / SPEAK_CPS

## The line as sound: 16-bit mono at MIX_RATE, seconds_for(text) long, `gain_db` on every sample. The stream is shared
## by every caller that asks for the same line: never change its data (ask for the gain here instead).
static func stream_for(text: String, voice: Dictionary, gain_db: float = 0.0) -> AudioStreamWAV:
	var steps: Array = voice.get("steps", [0.0])
	var key := "%s|%s|%s" % [str(voice.get("wave", "sine")), str(voice.get("base_hz", 200.0)), str(steps)]
	var line_key := "%s|%s|%s" % [text, key, str(gain_db)]
	var kept: AudioStreamWAV = _lines.get(line_key)
	if kept != null:
		_lines.erase(line_key)
	else:
		kept = _make(text, voice, key, gain_db)
		while _lines.size() >= LINES_KEPT:
			_lines.erase(_lines.keys()[0])
	_lines[line_key] = kept
	return kept

## Drops the kept lines and blips (a test starts from none)
static func clear() -> void:
	_lines.clear()
	_blips.clear()

static func _make(text: String, voice: Dictionary, key: String, gain_db: float) -> AudioStreamWAV:
	var per_char := int(roundf(MIX_RATE / SPEAK_CPS))
	var steps: Array = voice.get("steps", [0.0])
	var data := PackedByteArray()
	var silence := PackedByteArray()
	silence.resize(per_char * 2)
	var run := 0
	var blip_no := 0
	var seed_of := text.hash()
	for i in text.length() + 1:
		var letter := i < text.length() and _is_letter(text.unicode_at(i))
		if letter:
			run += 1
		if run > 0 and (not letter or run == LETTERS_PER_BLIP):
			var step := absi(hash(seed_of + blip_no * 7919)) % steps.size()
			data.append_array(_blip(key, voice, step, run, per_char))
			blip_no += 1
			run = 0
		if i < text.length() and not letter:
			data.append_array(silence)
	if gain_db != 0.0:
		var gain := db_to_linear(gain_db)
		for at in range(0, data.size(), 2):
			data.encode_s16(at, int(data.decode_s16(at) * gain))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = MIX_RATE
	stream.stereo = false
	stream.data = data
	return stream

static func _is_letter(code: int) -> bool:
	return (code >= 48 and code <= 57) or (code >= 65 and code <= 90) or (code >= 97 and code <= 122) or code > 127

## One blip `letters` characters long at the voice's step `step`, made once and kept
static func _blip(key: String, voice: Dictionary, step: int, letters: int, per_char: int) -> PackedByteArray:
	if not _blips.has(key):
		_blips[key] = {}
	var cache: Dictionary = _blips[key]
	var id := step * 8 + letters
	if cache.has(id):
		return cache[id]
	var hz := float(voice.get("base_hz", 200.0)) * pow(2.0, float((voice.get("steps", [0.0]) as Array)[step]) / 12.0)
	var wave := str(voice.get("wave", "sine"))
	var count := per_char * letters
	var gap := int(per_char * 0.25) # a breath between two blips, inside the blip's own time
	var voiced := count - gap
	var out := PackedByteArray()
	out.resize(count * 2)
	var attack := maxi(1, int(ATTACK_S * MIX_RATE))
	var release := maxi(1, int(RELEASE_S * MIX_RATE))
	for n in voiced:
		var phase := fmod(n * hz / MIX_RATE, 1.0)
		var v := 0.0
		match wave:
			"square": # a soft square: the fundamental and its odd partials
				v = sin(TAU * phase) + sin(TAU * phase * 3.0) / 3.0 + sin(TAU * phase * 5.0) / 5.0
				v *= 0.8
			"triangle":
				v = 1.0 - 4.0 * absf(phase - 0.5)
			_:
				v = sin(TAU * phase)
		var envelope := minf(1.0, minf(float(n) / attack, float(voiced - n) / release))
		out.encode_s16(n * 2, int(clampf(v * envelope * AMPLITUDE, -1.0, 1.0) * 32767.0))
	cache[id] = out
	return out
