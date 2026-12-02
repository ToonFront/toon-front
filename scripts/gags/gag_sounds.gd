class_name GagSounds
extends RefCounted
# Lane gags: the world gags' sounds, made in code when a match starts (own work, no third-party audio, no voice: D8).
# Each is a short mono 16-bit AudioStreamWAV at RATE, built once and cached for the whole run (never one per play: a
# web build keeps every sample it is handed). They add no byte to the web pack. PROVENANCE row: assets/PROVENANCE.csv
# ("scripts/gags/gag_sounds.gd").
#   crab_pinch   three dry claw clacks           barrel_roll  a hollow rumble and a clonk
#   stall_boing  a spring's boing                bell_ring    a ship's bell: struck, with its partials
#   buoy_honk    a reed horn's honk, twice       chest_burst  a cork pop and a rustle of leaves
#   wash_flap    cloth flapping in a gust        gull_queue   three indignant squawks (a bird, not a person)
#   hen_scatter  a cluck burst and a flutter     fish_leap    a slap and a splash
#   tool_*       the role tools' punchlines (KillGags.tool_word): twang, pop, bong, whump (KillGags keeps its own files)

const RATE := 22050
const PEAK := 0.8

static var _cache: Dictionary = {}

static func stream(kind: StringName) -> AudioStreamWAV:
	if _cache.has(kind):
		return _cache[kind]
	var s := _make(kind)
	_cache[kind] = s
	return s

static func _make(kind: StringName) -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(String(kind))
	var out := PackedFloat32Array()
	match kind:
		&"crab_pinch":
			out = _silence(0.5)
			for i in 3:
				_mix(out, _click(rng, 0.035, 2600.0 + 400.0 * i), 0.04 + 0.13 * i, 0.9)
		&"barrel_roll":
			out = _silence(0.9)
			_mix(out, _rumble(rng, 0.75, 70.0), 0.0, 0.8)
			_mix(out, _knock(0.18, 180.0), 0.7, 1.0)
		&"stall_boing":
			out = _sweep(0.55, 140.0, 420.0, 9.0)
		&"bell_ring":
			out = _bell(1.2, 520.0)
		&"buoy_honk":
			out = _silence(0.75)
			_mix(out, _horn(0.28, 233.0), 0.0, 1.0)
			_mix(out, _horn(0.3, 208.0), 0.38, 1.0)
		&"chest_burst":
			out = _silence(0.6)
			_mix(out, _knock(0.06, 900.0), 0.0, 1.0)
			_mix(out, _noise(rng, 0.45, 0.25), 0.05, 0.5)
		&"wash_flap":
			out = _silence(0.7)
			for i in 5:
				_mix(out, _noise(rng, 0.07, 0.6), 0.02 + 0.12 * i, 0.7 - 0.08 * i)
		&"gull_queue":
			out = _silence(0.9)
			for i in 3:
				_mix(out, _squawk(0.2, 1500.0 + 180.0 * i), 0.02 + 0.27 * i, 0.9)
		&"hen_scatter":
			out = _silence(0.8)
			for i in 4:
				_mix(out, _squawk(0.09, 700.0 + 90.0 * (i % 2)), 0.02 + 0.11 * i, 0.8)
			_mix(out, _noise(rng, 0.35, 0.5), 0.3, 0.45)
		&"fish_leap":
			out = _silence(0.7)
			_mix(out, _knock(0.05, 1300.0), 0.0, 1.0)
			_mix(out, _noise(rng, 0.5, 0.15), 0.08, 0.7)
		&"tool_twang":
			out = _pluck(0.5, 196.0)
		&"tool_pop":
			out = _silence(0.4)
			_mix(out, _knock(0.04, 1200.0), 0.0, 1.0)
			_mix(out, _bell(0.35, 1760.0), 0.03, 0.5)
		&"tool_bong":
			out = _bell(0.5, 330.0)
		_: # tool_whump and anything unknown
			out = _sweep(0.35, 110.0, 45.0, 0.0)
	return _wav(out)

static func _silence(s: float) -> PackedFloat32Array:
	var a := PackedFloat32Array()
	a.resize(int(s * RATE))
	return a

static func _mix(into: PackedFloat32Array, add: PackedFloat32Array, at_s: float, gain: float) -> void:
	var o := int(at_s * RATE)
	for i in add.size():
		if o + i < into.size():
			into[o + i] += add[i] * gain

static func _env(i: int, n: int, attack: float) -> float:
	var t := float(i) / float(RATE)
	var a := clampf(t / maxf(attack, 0.001), 0.0, 1.0)
	return a * pow(1.0 - float(i) / float(n), 2.0)

static func _click(rng: RandomNumberGenerator, s: float, freq: float) -> PackedFloat32Array:
	var a := _silence(s)
	for i in a.size():
		a[i] = (sin(TAU * freq * i / RATE) * 0.6 + rng.randf_range(-0.4, 0.4)) * pow(1.0 - float(i) / a.size(), 4.0)
	return a

static func _knock(s: float, freq: float) -> PackedFloat32Array:
	var a := _silence(s)
	for i in a.size():
		var f := freq * (1.0 - 0.4 * float(i) / a.size())
		a[i] = sin(TAU * f * i / RATE) * pow(1.0 - float(i) / a.size(), 3.0)
	return a

static func _rumble(rng: RandomNumberGenerator, s: float, freq: float) -> PackedFloat32Array:
	var a := _silence(s)
	var lp := 0.0
	for i in a.size():
		lp += (rng.randf_range(-1.0, 1.0) - lp) * 0.05
		var wob := 0.6 + 0.4 * sin(TAU * 6.0 * i / RATE)
		a[i] = (lp * 3.0 + sin(TAU * freq * i / RATE) * 0.4) * wob * _env(i, a.size(), 0.05)
	return a

static func _sweep(s: float, f0: float, f1: float, vib: float) -> PackedFloat32Array:
	var a := _silence(s)
	var ph := 0.0
	for i in a.size():
		var u := float(i) / a.size()
		var f := lerpf(f0, f1, sqrt(u)) * (1.0 + 0.12 * sin(TAU * vib * i / RATE))
		ph += TAU * f / RATE
		a[i] = sin(ph) * _env(i, a.size(), 0.005)
	return a

static func _bell(s: float, f: float) -> PackedFloat32Array:
	var a := _silence(s)
	for i in a.size():
		var t := float(i) / RATE
		var v := sin(TAU * f * t) * exp(-t * 3.0) + 0.5 * sin(TAU * f * 2.76 * t) * exp(-t * 5.0) + 0.3 * sin(TAU * f * 5.4 * t) * exp(-t * 9.0)
		a[i] = v * clampf(t / 0.003, 0.0, 1.0)
	return a

static func _horn(s: float, f: float) -> PackedFloat32Array:
	var a := _silence(s)
	for i in a.size():
		var t := float(i) / RATE
		var saw := fmod(f * t, 1.0) * 2.0 - 1.0
		a[i] = (saw * 0.6 + sin(TAU * f * 2.0 * t) * 0.3) * clampf(t / 0.02, 0.0, 1.0) * clampf((s - t) / 0.04, 0.0, 1.0)
	return a

static func _noise(rng: RandomNumberGenerator, s: float, bright: float) -> PackedFloat32Array:
	var a := _silence(s)
	var lp := 0.0
	for i in a.size():
		lp += (rng.randf_range(-1.0, 1.0) - lp) * bright
		a[i] = lp * _env(i, a.size(), 0.01)
	return a

static func _squawk(s: float, f: float) -> PackedFloat32Array:
	var a := _silence(s)
	var ph := 0.0
	for i in a.size():
		var u := float(i) / a.size()
		ph += TAU * f * (1.0 - 0.35 * u) / RATE
		var v := sin(ph) + 0.5 * sin(ph * 2.0) + 0.3 * sin(ph * 3.0)
		a[i] = clampf(v * 1.5, -1.0, 1.0) * sin(u * PI)
	return a

static func _pluck(s: float, f: float) -> PackedFloat32Array:
	var a := _silence(s)
	for i in a.size():
		var t := float(i) / RATE
		var bend := 1.0 + 0.08 * exp(-t * 12.0)
		a[i] = (sin(TAU * f * bend * t) + 0.4 * sin(TAU * f * 2.0 * bend * t)) * exp(-t * 6.0)
	return a

static func _wav(samples: PackedFloat32Array) -> AudioStreamWAV:
	var top := 0.0001
	for v in samples:
		top = maxf(top, absf(v))
	var bytes := PackedByteArray()
	bytes.resize(samples.size() * 2)
	for i in samples.size():
		bytes.encode_s16(i * 2, int(clampf(samples[i] / top * PEAK, -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = bytes
	return w
