class_name VoiceAudio
extends Resource
# The commander lines in real voices: rendered clips in place of the gibberish blips (GAME_DESIGN 4; D8 keeps the
# voice source open, so these are text-to-speech placeholders until real voices: the swap is a data change).
# One resource, data/commander/voices.tres, names the voice of each speaker (both commanders and the plain announcer
# of the voice switch). Every clip is a file assets/audio/commander/<speaker>/<hash>.ogg, the hash of (voice, rate,
# text): a line whose text or voice changed has no file until tools/voices/render.py renders it, and the check
# (tests/suites/commander_audio.gd) says so.
# Slots: a slot of a finite domain (a flag name, a letter, an order word, a count up to FINITE_COUNT_MAX) is rendered
# into its line, one clip a value, so the sentence keeps its own intonation. A free number (tickets, matches) cannot be
# rendered ahead: the line is cut there into clips, and that number is said in the speaker's gibberish voice, never
# silence. A clip that is missing (a bank line merged before its render) is said in gibberish too.
# Own lines play on the Voice bus; an intercepted enemy line plays on VoiceRadio (a band-pass with a little
# distortion, and a crackle bed under it), so it sounds overheard. Nothing here touches the match: no match RNG, no
# simulation state.

const SET_PATH := "res://data/commander/voices.tres"
const DIR := "res://assets/audio/commander/"
const ANNOUNCER := "announcer"
## A count with a ceiling up to this is a finite domain (flags held, crew down): each value is rendered
const FINITE_COUNT_MAX: int = 16
const RADIO_BUS := &"VoiceRadio"
## The radio's pass band (a high-pass and a low-pass in series: the band of a voice radio)
const RADIO_LOW_HZ: float = 400.0
const RADIO_HIGH_HZ: float = 3200.0
const RADIO_DRIVE: float = 0.25
const CRACKLE_DB: float = -20.0
## The radio click that ends a chatter line early for a deed line
const CLICK_S: float = 0.12
const CLICK_DB: float = -9.0
## The gibberish of a free number, matched to the clips' loudness (measured: the blips sit at -14 to -15.5 LUFS, the clips at -18)
const GIBBERISH_GAIN_DB: float = -3.0
## Two clips of one line overlap this long (a click-free join)
const JOIN_FADE_S: float = 0.02

## Who sells the voices (the provenance row says the same)
@export var service: String = ""
## speaker (a CommanderCast id or ANNOUNCER) -> {"voice": the service's voice name, "rate": speaking rate}
@export var speakers: Dictionary = {}

## Tests: "off" plays the blips, "on" the clips, "" follows `-- voice_audio=on|off` (default on)
static var override: String = ""
static var _set: VoiceAudio = null
static var _crackle: AudioStreamWAV = null
static var _click: AudioStreamWAV = null
static var _crackles: Dictionary = {} # whole seconds -> the crackle of that length (crackle_for)

## The voice set in use (data/commander/voices.tres)
static func current() -> VoiceAudio:
	if _set == null:
		_set = load(SET_PATH) as VoiceAudio
		if _set == null:
			_set = VoiceAudio.new()
	return _set

static func enabled() -> bool:
	if override != "":
		return override != "off"
	NetBoot.parse()
	return str(NetBoot.options.get("voice_audio", "on")) != "off"

## The speaker of a line: its commander, or the plain announcer
static func speaker_of(commander: String, announcer: bool) -> String:
	return ANNOUNCER if announcer else commander

## "<voice>@<rate>": what a clip's hash is of, besides its text ("" for a speaker with no voice)
static func voice_key(speaker: String) -> String:
	var spec: Dictionary = current().speakers.get(speaker, {})
	if str(spec.get("voice", "")) == "":
		return ""
	return "%s@%.2f" % [str(spec.voice), float(spec.get("rate", 1.0))]

## The file of a clip: assets/audio/commander/<speaker>/<16 hex of sha256("<voice>@<rate>|<text>")>.ogg
static func clip_path(speaker: String, text: String) -> String:
	return DIR + speaker + "/" + ("%s|%s" % [voice_key(speaker), text]).sha256_text().substr(0, 16) + ".ogg"

## True for a slot whose values cannot all be rendered ahead
static func is_free(slot: String) -> bool:
	if CommanderFacts.kind_of(slot) == CommanderFacts.WHO:
		return true # thousands of callsigns: said in gibberish, never rendered ahead
	return CommanderFacts.kind_of(slot) == CommanderFacts.COUNT and int(CommanderFacts.FACTS[slot].max) > FINITE_COUNT_MAX

## Every value of a finite slot, as the fact list gives it (ints for a count)
static func domain(slot: String) -> Array:
	if CommanderFacts.kind_of(slot) == CommanderFacts.COUNT:
		return range(int(CommanderFacts.FACTS[slot].max) + 1)
	return CommanderFacts.values_of(slot)

## A line's text cut at its free slots: [{"text": a piece with its finite slots}, {"slot": a free slot}, ...]
static func pieces(template: String) -> Array:
	var out: Array = []
	var rest := template
	for slot: String in CommanderLines.slots_in(template):
		if not is_free(slot):
			continue
		var at := rest.find("{%s}" % slot)
		if at < 0:
			continue
		out.append({"text": rest.substr(0, at)})
		out.append({"slot": slot})
		rest = rest.substr(at + slot.length() + 2)
	out.append({"text": rest})
	return out.filter(func(p: Dictionary) -> bool: return p.has("slot") or speech(p.text) != "")

static var _lead_re: RegEx = null

## What a piece says: its words without the spaces and the punctuation it starts with ("" for no word at all)
static func speech(text: String) -> String:
	if _lead_re == null:
		_lead_re = RegEx.create_from_string("^[\\s.,;:!?\\-]+")
	var out := _lead_re.sub(text.strip_edges(), "").strip_edges()
	for code in out.to_utf8_buffer():
		if (code >= 48 and code <= 57) or (code >= 65 and code <= 90) or (code >= 97 and code <= 122) or code > 127:
			return out
	return ""

## How a filled line is said: [{"clip": path, "text": its words} | {"gibberish": the free value's text}]; the
## commander's own place names (CommanderCast.PLACE_ALIAS) fill its slots, as in its subtitle
static func parts_for(template: String, speaker: String, values: Dictionary, commander: String = "") -> Array:
	var out: Array = []
	for piece: Dictionary in pieces(template):
		if piece.has("slot"):
			out.append({"gibberish": str(values.get(piece.slot, ""))})
		else:
			var said := speech(CommanderLines.fill_slots(piece.text, values, commander if commander != "" else speaker))
			out.append({"clip": clip_path(speaker, said), "text": said})
	return out

## Every filled piece a line is said in: both fields, each piece with every value of its finite slots
## [{"field", "speaker", "text"}] (what all_clips renders and what CommanderLines.validate checks for NEVER_SAYS)
static func said_pieces(line: Dictionary) -> Array:
	var out: Array = []
	for field: String in ["text", "plain"]:
		var speaker := speaker_of(str(line.get("commander", "")), field == "plain")
		for piece: Dictionary in pieces(str(line.get(field, ""))):
			if piece.has("slot"):
				continue
			for values: Dictionary in _combos(CommanderLines.slots_in(piece.text)):
				var said := speech(CommanderLines.fill_slots(piece.text, values, str(line.get("commander", ""))))
				if said != "":
					out.append({"field": field, "speaker": speaker, "text": said})
	return out

## Every clip the bank needs, once each: [{speaker, voice, rate, text, hash, path, line, field}] (the render tool's list)
static func all_clips(lines: Array) -> Array:
	var out: Array = []
	var seen := {}
	for line: Dictionary in lines:
		for said: Dictionary in said_pieces(line):
			var path := clip_path(said.speaker, said.text)
			if seen.has(path):
				continue
			seen[path] = true
			var spec: Dictionary = current().speakers.get(said.speaker, {})
			out.append({"speaker": said.speaker, "voice": str(spec.get("voice", "")), "rate": snappedf(float(spec.get("rate", 1.0)), 0.01),
				"text": said.text, "hash": path.get_file().get_basename(), "path": path, "line": str(line.get("id", "")), "field": said.field})
	return out

## Every assignment of values to these finite slots (one empty assignment for none)
static func _combos(slots: Array) -> Array:
	var out: Array = [{}]
	var done := {}
	for slot: String in slots:
		if done.has(slot) or is_free(slot):
			continue
		done[slot] = true
		var grown: Array = []
		for base: Dictionary in out:
			for value: Variant in domain(slot):
				var next := base.duplicate()
				next[slot] = value
				grown.append(next)
		out = grown
	return out

# ---- at line time -----------------------------------------------------------------------------------------------

## The sound of a heard line: {"stream", "seconds", "clips": clips found, "gibberish": pieces in gibberish, "parts"}.
## {} when the voice audio is off (the caller plays the blips).
static func sound_for(lines: Array, line: Dictionary, announcer: bool) -> Dictionary:
	if not enabled():
		return {}
	var bank_line := CommanderLines.find(lines, str(line.get("id", "")))
	if bank_line.is_empty():
		return {}
	var commander := str(bank_line.commander)
	var blips := CommanderCast.voice_of(commander, announcer)
	var streams: Array = []
	var found := 0
	var gibberish := 0
	var parts := parts_for(str(bank_line.plain if announcer else bank_line.text), speaker_of(commander, announcer), line.get("slots", {}), commander)
	for part: Dictionary in parts:
		if part.has("clip") and ResourceLoader.exists(part.clip):
			streams.append(load(part.clip))
			found += 1
		else:
			streams.append(_gibberish(str(part.get("gibberish", part.get("text", ""))), blips))
			gibberish += 1
	var stream: AudioStream = streams[0] if streams.size() == 1 else _join(streams)
	return {"stream": stream, "seconds": stream.get_length(), "clips": found, "gibberish": gibberish, "parts": parts.size()}

static func _gibberish(text: String, voice: Dictionary) -> AudioStreamWAV:
	var stream := GibberishVoice.stream_for(text, voice)
	var gain := db_to_linear(GIBBERISH_GAIN_DB)
	var data := stream.data
	for at in range(0, data.size(), 2):
		data.encode_s16(at, int(data.decode_s16(at) * gain))
	stream.data = data
	return stream

static func _join(streams: Array) -> AudioStreamPlaylist:
	var list := AudioStreamPlaylist.new()
	list.loop = false
	list.fade_time = JOIN_FADE_S
	list.stream_count = streams.size()
	for at in streams.size():
		list.set_list_stream(at, streams[at])
	return list

## Plays a heard line's sound (entry.sound, from sound_for): an own line on `player` (the Voice bus), an intercepted
## one on a radio player beside it (VoiceRadio) with the crackle under it. False when there is no sound to play.
static func play(player: AudioStreamPlayer, entry: Dictionary) -> bool:
	var sound: Dictionary = entry.get("sound", {})
	if sound.is_empty():
		return false
	var out := player
	if entry.get("intercepted", false):
		out = _radio_player(player)
		var crackle := out.get_node("Crackle") as AudioStreamPlayer
		crackle.stream = crackle_for(float(sound.seconds))
		crackle.play()
	out.stream = sound.stream
	out.volume_db = -6.0 if entry.get("intercepted", false) else 0.0
	out.play()
	entry["bus"] = str(out.bus)
	return true

## The radio path (VoiceRadio bus, radio player, crackle) built up front, when the listener is made: building it on the
## first intercepted line put the bus and its effects into the audio server mid-match (cart_net's drive)
static func prepare_radio(player: AudioStreamPlayer) -> void:
	_radio_player(player)

static func _radio_player(beside: AudioStreamPlayer) -> AudioStreamPlayer:
	var radio := beside.get_parent().get_node_or_null("RadioPlayer") as AudioStreamPlayer
	if radio:
		return radio
	radio = AudioStreamPlayer.new()
	radio.name = "RadioPlayer"
	radio.bus = ensure_radio_bus()
	beside.get_parent().add_child(radio)
	var crackle := AudioStreamPlayer.new()
	crackle.name = "Crackle"
	crackle.bus = radio.bus
	crackle.stream = crackle_stream()
	crackle.volume_db = CRACKLE_DB
	radio.add_child(crackle)
	radio.finished.connect(crackle.stop)
	return radio

## The radio bus: made here when the layout lacks it (no edit of the shared bus layout), sending into Voice
static func ensure_radio_bus() -> StringName:
	var voice_bus := GibberishVoice.ensure_bus()
	if AudioServer.get_bus_index(RADIO_BUS) >= 0:
		return RADIO_BUS
	AudioServer.add_bus()
	var index := AudioServer.bus_count - 1
	AudioServer.set_bus_name(index, RADIO_BUS)
	AudioServer.set_bus_send(index, voice_bus)
	var low_cut := AudioEffectHighPassFilter.new()
	low_cut.cutoff_hz = RADIO_LOW_HZ
	var high_cut := AudioEffectLowPassFilter.new()
	high_cut.cutoff_hz = RADIO_HIGH_HZ
	var grit := AudioEffectDistortion.new()
	grit.mode = AudioEffectDistortion.MODE_ATAN
	grit.drive = RADIO_DRIVE
	grit.post_gain = -3.0
	AudioServer.add_bus_effect(index, low_cut)
	AudioServer.add_bus_effect(index, high_cut)
	AudioServer.add_bus_effect(index, grit)
	return RADIO_BUS

## The crackle under one intercepted line: the one-second bed laid end to end for the line's length (whole seconds),
## played once, no loop; the player stops it when the line ends. Made once for each length.
static func crackle_for(seconds: float) -> AudioStreamWAV:
	var whole := maxi(1, ceili(seconds))
	if _crackles.has(whole):
		return _crackles[whole]
	var bed := crackle_stream()
	var data := PackedByteArray()
	for n in whole:
		data.append_array(bed.data)
	var stream := AudioStreamWAV.new()
	stream.format = bed.format
	stream.mix_rate = bed.mix_rate
	stream.data = data
	_crackles[whole] = stream
	return stream

## The radio click when a deed line ends a chatter line early (CommanderVoice._stop_aloud): a key-up tick and a short
## burst of squelch, CLICK_S long, made once from a fixed seed (not the match's RNG). No voice in it (D8).
static func click_stream() -> AudioStreamWAV:
	if _click:
		return _click
	var rate := 16000
	var rng := RandomNumberGenerator.new()
	rng.seed = 7072
	var count := int(rate * CLICK_S)
	var data := PackedByteArray()
	data.resize(count * 2)
	for n in count:
		var t := float(n) / count
		var tick := (0.8 if n < 24 else 0.0) * (1.0 if n % 8 < 4 else -1.0)
		var v := tick + rng.randf_range(-0.28, 0.28) * (1.0 - t) * (1.0 - t)
		data.encode_s16(n * 2, int(clampf(v, -1.0, 1.0) * 32767.0))
	_click = AudioStreamWAV.new()
	_click.format = AudioStreamWAV.FORMAT_16_BITS
	_click.mix_rate = rate
	_click.data = data
	return _click

## A second of radio crackle (not looped): a soft hiss with sparse clicks, made once from a fixed seed (not the
## match's RNG)
static func crackle_stream() -> AudioStreamWAV:
	if _crackle:
		return _crackle
	var rate := 16000
	var rng := RandomNumberGenerator.new()
	rng.seed = 7071
	var data := PackedByteArray()
	data.resize(rate * 2)
	var click := 0.0
	for n in rate:
		if rng.randf() < 0.0025:
			click = rng.randf_range(0.3, 0.8) * (1.0 if rng.randf() < 0.5 else -1.0)
		var v := rng.randf_range(-0.04, 0.04) + click
		click *= 0.82
		data.encode_s16(n * 2, int(clampf(v, -1.0, 1.0) * 32767.0))
	_crackle = AudioStreamWAV.new()
	_crackle.format = AudioStreamWAV.FORMAT_16_BITS
	_crackle.mix_rate = rate
	_crackle.data = data
	return _crackle
