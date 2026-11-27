extends "res://tests/lib/net_case.gd"
# The commander lines in real voices (feature voices; GAME_DESIGN 4, D8 keeps the source open: Chirp 3 HD placeholders):
# every bank line in every voice has a rendered clip named by the hash of its current voice and text (exhaustive over
# every value of every finite slot); a free number is said in gibberish, never silence; the subtitle stays up for
# max(its reading time, the audio + 0.3 s); each team hears its own commander, the enemy's only intercepted (through
# the radio bus) while that side holds no humans; the same seed plays the same match with the voice audio on or off;
# every clip sits within 1.5 LU of -18 LUFS with at most 0.3 s of silence at either end; every clip together fits the
# web budget (Main 23:18); a line whose clip is missing (a stale bank, the web pack not loaded yet) plays the blips.
# The voice is read untyped (its scripts loaded by path): on a build without voice_audio.gd every check runs and fails.
#   (no argument)            every part
#   -- part=clips,timing     only these parts (words clips slots timing radio match loudness size fallback switch)
#   -- mode=sim audio=on|off voice=character|off seed=N minutes=M
#                            one bot match, then a VOICE_AUDIO {json} line (the switch part starts three of these)
#   -- mode=missing          one line whose clip is missing, then a VOICE_MISSING {json} line (the fallback part)

const DIR := "res://scripts/commander_voice/"
const AUDIO_DIR := "res://assets/audio/commander/"
const SET_PATH := "res://data/commander/voices.tres"
const SPEAKERS := ["puddifoot", "rook", "announcer"]
## The loudness every clip is set to (tools/voices/render.py), and how far one may sit from it
const TARGET_LUFS := -18.0
const MAX_LU_OFF := 1.5
const MAX_END_SILENCE_S := 0.3
## The subtitle outlasts its voice by this much at least
const SUBTITLE_PAD_S := 0.3
## A count with a ceiling above this is a free number (said in gibberish)
const FINITE_COUNT_MAX := 16
## The web budget of every file under AUDIO_DIR together (Main 23:18: 515 clips were 13.2 MiB at 48 kbps)
const SIZE_BUDGET_MIB := 7.0
## The opening lines with no clip by ruling (lane story; D8): said in the blips, never silent
const OPENING := preload("res://tests/lib/opening_lines.gd")

var _parts: Array = []

func run() -> void:
	timeout_sec = 1450.0
	if str(arg("mode", "")) == "sim":
		await _sim()
		return
	if str(arg("mode", "")) == "missing":
		await _missing()
		return
	_parts = str(arg("part", "")).split(",", false)
	if want("words"):
		_words()
	if want("clips"):
		_clips()
	if want("slots"):
		_slots()
	if want("timing"):
		_timing()
	if want("radio"):
		await _radio()
	if want("match"):
		await _match()
	if want("loudness"):
		_loudness()
	if want("size"):
		_size()
	if want("fallback"):
		await _fallback()
	if want("switch"):
		await _switch()
	_set_audio("")

func want(part: String) -> bool:
	return _parts.is_empty() or part in _parts

# ---- helpers ---------------------------------------------------------------------------------

func sc(file: String) -> Script:
	var path := DIR + file + ".gd"
	return load(path) if ResourceLoader.exists(path) else null

func sx(file: String, method: String, args: Array = [], default: Variant = null) -> Variant:
	var s := sc(file)
	return s.callv(method, args) if s and s.has_method(method) else default

func _set_audio(value: String) -> void:
	var s := sc("voice_audio")
	if s:
		s.set("override", value)

func bank_lines() -> Array:
	var lines: Variant = sx("commander_bank", "starter_lines", [], [])
	return lines if lines is Array else []

## speaker -> "<voice>@<rate>", read from the data file itself (not through VoiceAudio)
func voice_keys() -> Dictionary:
	var out := {}
	var set_res: Resource = load(SET_PATH) if ResourceLoader.exists(SET_PATH) else null
	var speakers: Variant = set_res.get("speakers") if set_res else null
	if not (speakers is Dictionary):
		return out
	for who: String in (speakers as Dictionary):
		var spec: Dictionary = speakers[who]
		out[who] = "%s@%.2f" % [str(spec.get("voice", "")), float(spec.get("rate", 1.0))]
	return out

## The file a clip must have: the test's own hash of (voice, rate, text)
func expected_path(keys: Dictionary, speaker: String, text: String) -> String:
	return AUDIO_DIR + speaker + "/" + ("%s|%s" % [str(keys.get(speaker, "")), text]).sha256_text().substr(0, 16) + ".ogg"

func is_free(slot: String) -> bool:
	var facts: Dictionary = CommanderFacts.FACTS
	return facts.has(slot) and str(facts[slot].kind) == CommanderFacts.COUNT and int(facts[slot].max) > FINITE_COUNT_MAX

## Every value of a finite slot; for a free one a few that cover its digits (0, 7, 42, its ceiling)
func values_of(slot: String) -> Array:
	var facts: Dictionary = CommanderFacts.FACTS
	if str(facts[slot].kind) == CommanderFacts.COUNT:
		return [0, 7, 42, int(facts[slot].max)] if is_free(slot) else range(int(facts[slot].max) + 1)
	return CommanderFacts.values_of(slot)

## Every assignment of values to a line's slots (free slots: their sample values)
func combos(slots: Array) -> Array:
	var out: Array = [{}]
	for slot: String in slots:
		var grown: Array = []
		for base: Dictionary in out:
			for v: Variant in values_of(slot):
				var next := base.duplicate()
				next[slot] = v
				grown.append(next)
		out = grown
	return out

## Letters and digits only, lower case: two texts that say the same words compare equal
func words(text: String) -> String:
	var out := ""
	for ch in text.to_lower():
		var code := ch.unicode_at(0)
		if (code >= 48 and code <= 57) or (code >= 97 and code <= 122) or code > 127:
			out += ch
	return out

## Every (line, field, filled values) the game can say: both commanders' text, the announcer's plain
func every_saying() -> Array:
	var out: Array = []
	for line: Dictionary in bank_lines():
		for values: Dictionary in combos(line.get("slots", [])):
			var filled := CommanderLines.fill(line, values)
			if filled.is_empty():
				continue
			for announcer: bool in [false, true]:
				out.append({"line": line, "filled": filled, "announcer": announcer, "values": values,
					"speaker": "announcer" if announcer else str(line.commander), "text": str(filled.plain if announcer else filled.text)})
	return out

func audio_files() -> Array:
	var out: Array = []
	for who: String in SPEAKERS:
		var d := DirAccess.open(AUDIO_DIR + who)
		if d == null:
			continue
		for f in d.get_files():
			if f.ends_with(".ogg"):
				out.append(AUDIO_DIR + who + "/" + f)
	return out

# ---- 0 no filled sentence says a word its commander never says (Main 22:38) ----------------------------------
func _words() -> void:
	var lines := bank_lines()
	var never: Dictionary = CommanderCast.NEVER_SAYS
	var bad: Array = []
	var n := 0
	for s: Dictionary in every_saying():
		n += 1
		for word: String in never.get(str(s.line.commander), []):
			if str(s.text).to_lower().contains(word):
				bad.append("%s/%s: %s" % [s.line.id, s.speaker, s.text])
	check("no filled sentence (every line, both voices, every slot value) says a word its commander never says (%d sayings)" % n,
		n > 0 and bad.is_empty(), "%d bad: %s" % [bad.size(), str(bad.slice(0, 3))])
	var problems: Array = CommanderLines.validate(lines).filter(func(p: Variant) -> bool: return str(p).contains("never says"))
	check("the validator checks every filled piece the voice render builds against NEVER_SAYS, and the bank passes it",
		problems.is_empty(), "%d: %s" % [problems.size(), str(problems.slice(0, 2))])
	var wharf := "Smugglers' Wharf"
	var rook_line := CommanderLines.find(lines, "rook_taken_1")
	var rook := CommanderLines.fill(rook_line, {"flag": wharf})
	var pud := CommanderLines.fill(CommanderLines.find(lines, "pud_taken_1"), {"flag": wharf})
	var parts: Variant = sx("voice_audio", "parts_for", [str(rook_line.get("text", "")), "rook", {"flag": wharf}], [])
	var clip_text := str((parts as Array)[0].get("text", "")) if parts is Array and (parts as Array).size() == 1 else ""
	check("Aunt Rook calls Smugglers' Wharf \"the Wharf\" (a capital at a sentence start) in her subtitle and her clip; the Commodore keeps the name",
		CommanderFacts.flag_names().has(wharf) and str(rook.get("text", "")).begins_with("The Wharf is ours") and words(clip_text) == words(str(rook.get("text", "")))
		and str(pud.get("text", "")).begins_with(wharf), "rook \"%s\", clip \"%s\", pud \"%s\"" % [rook.get("text", ""), clip_text, pud.get("text", "")])

# ---- 1 every line has fresh audio (exhaustive) -----------------------------------------------

## A part with no clip is still said: its line is one of the opening lines (OPENING.BLIP_ONLY) and its blips are audible
## (a stream longer than 0 s with a sample above silence)
func blip_ok(id: String, text: String, commander: String, announcer: bool) -> bool:
	if not OPENING.BLIP_ONLY.has(id):
		return false
	var blips: Variant = sx("voice_audio", "_gibberish", [text, CommanderCast.voice_of(commander, announcer)], null)
	if not (blips is AudioStreamWAV) or (blips as AudioStreamWAV).get_length() <= 0.0:
		return false
	var data := (blips as AudioStreamWAV).data
	for at in range(0, data.size() - 1, 2):
		if absi(data.decode_s16(at)) > 0:
			return true
	return false


func _clips() -> void:
	var keys := voice_keys()
	check("the voice set names a Chirp 3 HD voice for each of the three speakers (data/commander/voices.tres)",
		SPEAKERS.all(func(w: String) -> bool: return str(keys.get(w, "")).contains("Chirp3-HD")), str(keys))
	var sayings := every_saying()
	var wanted := {}
	var missing: Array = []
	var stale: Array = []
	var uncovered: Array = []
	var blip_parts := 0
	var clip_parts := 0
	for s: Dictionary in sayings:
		var parts: Variant = sx("voice_audio", "parts_for", [str(s.line.plain if s.announcer else s.line.text), s.speaker, s.values, str(s.line.commander)], [])
		if not (parts is Array) or (parts as Array).is_empty():
			uncovered.append("%s %s: no parts" % [s.line.id, s.speaker])
			continue
		var said := ""
		for part: Dictionary in parts:
			if part.has("clip"):
				clip_parts += 1
				said += str(part.text)
				var want_path := expected_path(keys, s.speaker, str(part.text))
				wanted[want_path] = true
				if str(part.clip) != want_path:
					stale.append("%s: %s is not the hash of its voice and text" % [s.line.id, str(part.clip).get_file()])
				elif not FileAccess.file_exists(want_path) or not ResourceLoader.exists(want_path):
					if blip_ok(str(s.line.id), str(part.text), str(s.line.commander), bool(s.announcer)):
						blip_parts += 1
						continue
					missing.append("%s (%s): \"%s\"" % [s.line.id, s.speaker, str(part.text)])
			else:
				said += str(part.get("gibberish", ""))
		if words(said) != words(s.text):
			uncovered.append("%s %s: parts say \"%s\", the line \"%s\"" % [s.line.id, s.speaker, said, s.text])
	metric("clips_needed", wanted.size())
	metric("clips_missing", missing.size())
	metric("clips_blip_only", blip_parts)
	# fail-first of the exemption (2026-11-27): a line with neither a clip nor an audible blip still fails, and an
	# old line is never exempt; the opening lines pass only on their blips
	var pud_text := ""
	for line: Dictionary in bank_lines():
		if str(line.id) == str(OPENING.BLIP_ONLY[0]):
			pud_text = str(line.text)
	var cases := {"opening line, its blips": blip_ok(str(OPENING.BLIP_ONLY[0]), pud_text, "puddifoot", false),
		"opening line said as \"... !\" (no letters, no blip)": blip_ok(str(OPENING.BLIP_ONLY[0]), "... !", "puddifoot", false),
		"old line pud_start_1 with blips but no clip": blip_ok("pud_start_1", pud_text, "puddifoot", false)}
	check("only the opening lines %s may lack a clip, and only while their blip fallback is audible: a line with neither a clip nor a blip fails, an old line is never exempt (%d blip-only parts)" % [str(OPENING.BLIP_ONLY), blip_parts],
		pud_text != "" and cases.values() == [true, false, false], str(cases))
	check("every bank line in every voice (both commanders, both teams, the announcer variant) and every value of its finite slots has an audio file named by the hash of its current voice and text (%d sayings, %d clips)" % [sayings.size(), wanted.size()],
		sayings.size() > 0 and wanted.size() > 0 and missing.is_empty() and stale.is_empty(), "%d missing, %d stale: %s" % [missing.size(), stale.size(), str((stale + missing).slice(0, 3))])
	check("the clips of a line say the whole line: its words in order, a free number in gibberish where it stands",
		sayings.size() > 0 and uncovered.is_empty() and clip_parts > 0, "%d uncovered: %s" % [uncovered.size(), str(uncovered.slice(0, 3))])
	var orphans := audio_files().filter(func(p: String) -> bool: return not wanted.has(p))
	metric("clips_orphaned", orphans.size())
	check("no stale audio: every file under assets/audio/commander/ is a clip some bank line says now (render.py prune drops the rest)",
		wanted.size() > 0 and orphans.is_empty(), "%d orphans: %s" % [orphans.size(), str(orphans.slice(0, 3))])

# ---- 2 every slot value resolves to audio -----------------------------------------------------

func _slots() -> void:
	var lines := bank_lines()
	var used := {}
	for line: Dictionary in lines:
		for slot: String in line.get("slots", []):
			used[slot] = true
	var finite_bad: Array = []
	var finite_values := 0
	var free_bad: Array = []
	var free_slots: Array = []
	for slot: String in used:
		for v: Variant in values_of(slot):
			for line: Dictionary in lines:
				if not (line.get("slots", []) as Array).has(slot):
					continue
				var values := {}
				for other: String in line.slots:
					values[other] = v if other == slot else values_of(other)[0]
				for announcer: bool in [false, true]:
					var speaker := "announcer" if announcer else str(line.commander)
					var template := str(line.plain if announcer else line.text)
					if not template.contains("{%s}" % slot): # a slot only the other voice's sentence says
						continue
					var parts: Variant = sx("voice_audio", "parts_for", [template, speaker, values, str(line.commander)], [])
					var said_v := false
					var spoken := str(sx("commander_cast", "spoken", [str(line.commander), v], str(v)))
					var capital := spoken.left(1).to_upper() + spoken.substr(1) # the same word at a sentence start
					for part: Dictionary in (parts if parts is Array else []):
						var says_v := part.has("clip") and (str(part.text).contains(spoken) or str(part.text).contains(capital))
						if says_v and FileAccess.file_exists(str(part.clip)):
							said_v = true
						if part.has("gibberish") and str(part.gibberish) == str(v):
							said_v = true
							var blips: Variant = sx("voice_audio", "_gibberish", [str(v), CommanderCast.voice_of(str(line.commander), announcer)], null)
							if not (blips is AudioStreamWAV) or (blips as AudioStreamWAV).get_length() <= 0.0 or not is_free(slot):
								free_bad.append("%s=%s in %s" % [slot, str(v), line.id])
					if not said_v:
						(free_bad if is_free(slot) else finite_bad).append("%s=%s in %s (%s)" % [slot, str(v), line.id, speaker])
			if not is_free(slot):
				finite_values += 1
		if is_free(slot):
			free_slots.append(slot)
	metric("finite_slot_values", finite_values)
	check("every value of every finite slot (flag names, letters, order and result words, counts up to %d) resolves to a rendered clip in every line and voice that uses it (%d values)" % [FINITE_COUNT_MAX, finite_values],
		finite_values > 0 and finite_bad.is_empty() and sc("voice_audio") != null, "%d unresolved: %s" % [finite_bad.size(), str(finite_bad.slice(0, 4))])
	check("a free number (%s) is said in the speaker's gibberish voice where it stands, never silence" % ", ".join(free_slots),
		not free_slots.is_empty() and free_bad.is_empty() and sc("voice_audio") != null, "%d bad: %s" % [free_bad.size(), str(free_bad.slice(0, 4))])

# ---- 3 the subtitle time rule over every line -------------------------------------------------

func _timing() -> void:
	_set_audio("on")
	var bad: Array = []
	var no_audio: Array = []
	var n := 0
	var longest := 0.0
	for s: Dictionary in every_saying():
		var sound: Variant = sx("voice_audio", "sound_for", [bank_lines(), s.filled, s.announcer], {})
		if not (sound is Dictionary) or (sound as Dictionary).is_empty():
			no_audio.append(str(s.line.id))
			continue
		n += 1
		var seconds: float = float(sound.seconds)
		var real := (sound.stream as AudioStream).get_length() if sound.stream is AudioStream else 0.0
		if seconds <= 0.0 or absf(seconds - real) > 0.01 or int(sound.clips) + int(sound.gibberish) != int(sound.parts):
			no_audio.append("%s: %.2f s, stream %.2f s" % [s.line.id, seconds, real])
		longest = maxf(longest, seconds)
		var hold: float = CommanderLines.hold_seconds(s.text, seconds)
		var rule := maxf(CommanderLines.reading_seconds(s.text), seconds + SUBTITLE_PAD_S)
		if hold + 1e-6 < rule:
			bad.append("%s (%s): %.2f s up, %.2f s audio, rule %.2f s" % [s.line.id, s.speaker, hold, seconds, rule])
	metric("longest_line_audio_s", longest)
	check("every line's sound is its clips (and gibberish for a free number), as long as the stream that plays (%d sayings)" % n,
		n > 0 and no_audio.is_empty(), "%d without: %s" % [no_audio.size(), str(no_audio.slice(0, 3))])
	check("every subtitle stays up for at least max(its reading time, its audio + %.1f s) (%d sayings, longest audio %.1f s)" % [SUBTITLE_PAD_S, n, longest],
		n > 0 and bad.is_empty(), "%d short: %s" % [bad.size(), str(bad.slice(0, 3))])
	_set_audio("")

# ---- 4 own line on Voice, intercepted on the radio --------------------------------------------

func _radio() -> void:
	_set_audio("on")
	var voice_script := sc("commander_voice")
	if voice_script:
		voice_script.set("voice_override", "character")
	await boot(7002)
	var voice := main_node.get_node_or_null("CommanderVoice") if main_node else null
	var me := player()
	check("a match has a commander voice and a player", voice != null and me != null)
	if voice == null or me == null:
		await unboot()
		return
	voice.set_physics_process(false) # no director: only the two lines below reach the card
	var lines := bank_lines()
	var own_line := CommanderLines.fill(CommanderLines.find(lines, "pud_taken_1" if me.team == 0 else "rook_taken_1"), {"flag": CommanderFacts.flag_names()[1]})
	var enemy_line := CommanderLines.fill(CommanderLines.find(lines, "rook_taken_1" if me.team == 0 else "pud_taken_1"), {"flag": CommanderFacts.flag_names()[1]})
	voice.call("hear", me.team, own_line, false, false)
	await frames(2)
	var player_node := voice.get("audio") as AudioStreamPlayer
	var own_stream: AudioStream = player_node.stream if player_node else null
	check("an own line plays its rendered voice (not the blips) on the Voice bus",
		player_node != null and player_node.bus == &"Voice" and (own_stream is AudioStreamOggVorbis or own_stream is AudioStreamPlaylist),
		"%s on %s" % [str(own_stream), str(player_node.bus) if player_node else "-"])
	# the card shows one line at a time: let the own line end before the intercepted one
	await sim_seconds(8.0)
	voice.call("hear", 1 - me.team, enemy_line, true, false)
	await sim_seconds(1.5)
	var radio := voice.get_node_or_null("RadioPlayer") as AudioStreamPlayer
	var crackle := radio.get_node_or_null("Crackle") as AudioStreamPlayer if radio else null
	check("an intercepted enemy line plays its rendered voice on its own bus, VoiceRadio, with the crackle under it",
		radio != null and radio.bus == &"VoiceRadio" and (radio.stream is AudioStreamOggVorbis or radio.stream is AudioStreamPlaylist) and crackle != null and crackle.bus == &"VoiceRadio" and crackle.stream is AudioStreamWAV,
		"%s / %s" % [str(radio.stream) if radio else "no radio player", str(crackle)])
	var bus := AudioServer.get_bus_index("VoiceRadio")
	var low := 0.0
	var high := 0.0
	var grit := false
	for e in (AudioServer.get_bus_effect_count(bus) if bus >= 0 else 0):
		var fx := AudioServer.get_bus_effect(bus, e)
		if fx is AudioEffectHighPassFilter:
			low = (fx as AudioEffectHighPassFilter).cutoff_hz
		elif fx is AudioEffectLowPassFilter:
			high = (fx as AudioEffectLowPassFilter).cutoff_hz
		elif fx is AudioEffectDistortion:
			grit = true
	check("the radio bus is a band-pass of a voice radio (a high-pass at 300-500 Hz and a low-pass at 2.8-3.6 kHz) with a little distortion, and sends into Voice",
		bus > 0 and low >= 300.0 and low <= 500.0 and high >= 2800.0 and high <= 3600.0 and grit and AudioServer.get_bus_send(bus) == &"Voice",
		"bus %d: %.0f-%.0f Hz, distortion %s, send %s" % [bus, low, high, str(grit), str(AudioServer.get_bus_send(bus)) if bus >= 0 else "-"])
	# the crackle is made from a fixed seed: the same every time, and it draws no number from the match's RNG
	seed(99)
	var before := randi()
	seed(99)
	var a: Variant = sx("voice_audio", "crackle_stream", [], null)
	var after := randi()
	check("the crackle is the same every time and draws nothing from the match's random numbers",
		a is AudioStreamWAV and (a as AudioStreamWAV).data.size() > 0 and before == after)
	await unboot()
	_set_audio("")

# ---- 5 an offline match with the voices on: who hears what, and the card's time ---------------

func _match() -> void:
	_set_audio("on")
	var voice_script := sc("commander_voice")
	if voice_script:
		voice_script.set("voice_override", "character")
	await boot(7003)
	var voice := main_node.get_node_or_null("CommanderVoice") if main_node else null
	var me := player()
	await sim_seconds(120.0)
	var card: Control = voice.get("card") as Control if voice else null
	var history: Array = card.get("history") if card else []
	var done := history.filter(func(h: Dictionary) -> bool: return h.get("done", false))
	var wrong: Array = []
	var own := 0
	var heard_enemy := 0
	var second := 0
	var starter_ids := {}
	for line: Dictionary in bank_lines():
		starter_ids[str(line.id)] = true
	for h: Dictionary in history:
		var mine: bool = me != null and int(h.team) == me.team
		var sound: Dictionary = h.get("sound", {})
		own += int(mine)
		heard_enemy += int(not mine)
		if mine == bool(h.intercepted):
			wrong.append("%s: team %d intercepted %s" % [str(h.id), int(h.team), str(h.intercepted)])
		elif not starter_ids.has(str(h.id)): # a second-bank line (feature deeds, D8): no clip yet, every part in gibberish, never silent
			second += 1
			if sound.is_empty() or int(sound.get("clips", -1)) != 0 or int(sound.get("parts", 0)) <= 0 or int(sound.get("gibberish", -1)) != int(sound.get("parts", -2)) \
					or float(sound.get("seconds", 0.0)) <= 0.0:
				wrong.append("%s: second bank, sound %s" % [str(h.id), str(sound)])
			elif str(h.get("bus", "")) != ("VoiceRadio" if h.intercepted else "Voice"):
				wrong.append("%s: played on %s" % [str(h.id), str(h.get("bus", ""))])
		elif sound.is_empty() or int(sound.get("clips", 0)) == 0 or int(sound.get("clips", 0)) + _free_parts(h) != int(sound.get("parts", -1)):
			wrong.append("%s: sound %s" % [str(h.id), str(sound.get("clips", "-"))])
		elif str(h.get("bus", "")) != ("VoiceRadio" if h.intercepted else "Voice"):
			wrong.append("%s: played on %s" % [str(h.id), str(h.get("bus", ""))])
	metric("match_lines_heard", history.size())
	check("offline with the voices on: the player's team hears its own commander on Voice, the bot side's commander only intercepted on VoiceRadio, every starter line in its rendered clips, every second-bank line in audible gibberish (%d own, %d intercepted, %d second-bank)" % [own, heard_enemy, second],
		own > 0 and heard_enemy > 0 and wrong.is_empty(), "%d wrong: %s" % [wrong.size(), str(wrong.slice(0, 3))])
	var short: Array = []
	for h: Dictionary in done:
		var rule := maxf(float(h.reading_s), float(h.audio_s) + SUBTITLE_PAD_S)
		if float(h.seen_s) + 1.0 / 60.0 < rule:
			short.append("%s: up %.2f s, audio %.2f s" % [str(h.id), float(h.seen_s), float(h.audio_s)])
	check("on the card, every line stayed up for max(its reading time, its audio + %.1f s) (%d lines done)" % [SUBTITLE_PAD_S, done.size()],
		not done.is_empty() and short.is_empty(), str(short.slice(0, 3)))
	# online the server routes each line: a side with a human never has its commander intercepted
	var route: Variant = sx("commander_voice", "route", [1, [{"peer": 1, "team": 0}, {"peer": 2, "team": 1}]], [])
	var route_bots: Variant = sx("commander_voice", "route", [1, [{"peer": 1, "team": 0}]], [])
	check("online the routing still holds: a side with a human hears only its own commander; a side without one is heard intercepted",
		route is Array and (route as Array).size() == 1 and int(route[0].peer) == 2 and not bool(route[0].intercepted)
		and route_bots is Array and (route_bots as Array).size() == 1 and bool(route_bots[0].intercepted), "%s | %s" % [str(route), str(route_bots)])
	await unboot()
	_set_audio("")

## How many parts of a heard line are a free number (said in gibberish by design)
func _free_parts(h: Dictionary) -> int:
	var line := CommanderLines.find(bank_lines(), str(h.id))
	var n := 0
	for slot: String in CommanderLines.slots_in(str(line.get("plain" if h.announcer else "text", ""))):
		n += int(is_free(slot))
	return n

# ---- 6 loudness and end silence of every file --------------------------------------------------

func _loudness() -> void:
	var files := audio_files()
	var off: Array = []
	var ends: Array = []
	var worst_lu := 0.0
	var worst_end := 0.0
	var failed: Array = []
	for path: String in files:
		var abs_path := ProjectSettings.globalize_path(path)
		var stream := load(path) as AudioStream
		var length := stream.get_length() if stream else 0.0
		if length <= 0.0:
			failed.append(path.get_file())
			continue
		var loops := maxi(0, ceili(4.0 / length) - 1)
		var out: Array = []
		OS.execute("ffmpeg", ["-hide_banner", "-nostats", "-stream_loop", str(loops), "-i", abs_path, "-af", "ebur128", "-f", "null", "-"], out, true)
		var log_text := str(out[0]) if not out.is_empty() else ""
		var summary := log_text.substr(log_text.rfind("Summary:"))
		var m := RegEx.create_from_string("I:\\s+(-?[0-9.]+) LUFS").search(summary)
		if m == null:
			failed.append(path.get_file())
			continue
		var lu := absf(float(m.get_string(1)) - TARGET_LUFS)
		worst_lu = maxf(worst_lu, lu)
		if lu > MAX_LU_OFF:
			off.append("%s %.1f LUFS" % [path.get_file(), float(m.get_string(1))])
		out = []
		OS.execute("ffmpeg", ["-hide_banner", "-nostats", "-i", abs_path, "-af", "silencedetect=noise=-50dB:d=0.05", "-f", "null", "-"], out, true)
		var sil := str(out[0]) if not out.is_empty() else ""
		var starts := RegEx.create_from_string("silence_start: (-?[0-9.]+)").search_all(sil)
		var stops := RegEx.create_from_string("silence_end: (-?[0-9.]+)").search_all(sil)
		var lead := 0.0
		var trail := 0.0
		if not starts.is_empty() and float(starts[0].get_string(1)) <= 0.01 and not stops.is_empty():
			lead = float(stops[0].get_string(1))
		if not starts.is_empty() and (stops.size() < starts.size() or float(stops[-1].get_string(1)) >= length - 0.02):
			trail = length - float(starts[-1].get_string(1))
		worst_end = maxf(worst_end, maxf(lead, trail))
		if lead > MAX_END_SILENCE_S or trail > MAX_END_SILENCE_S:
			ends.append("%s lead %.2f s trail %.2f s" % [path.get_file(), lead, trail])
	metric("loudness_worst_lu_off", worst_lu)
	metric("end_silence_worst_s", worst_end)
	check("every clip's loudness is within %.1f LU of %.0f LUFS (%d files, worst %.2f LU off)" % [MAX_LU_OFF, TARGET_LUFS, files.size(), worst_lu],
		files.size() > 0 and off.is_empty() and failed.is_empty(), "%d off, %d unmeasured: %s" % [off.size(), failed.size(), str((off + failed).slice(0, 3))])
	check("no clip has more than %.1f s of silence at either end (worst %.2f s)" % [MAX_END_SILENCE_S, worst_end],
		files.size() > 0 and ends.is_empty() and failed.is_empty(), str(ends.slice(0, 3)))

# ---- 6b every clip together fits the web budget (Main 23:18) ---------------------------------------

func _size() -> void:
	var total := 0
	var files := 0
	var dirs := [AUDIO_DIR]
	while not dirs.is_empty():
		var dir: String = dirs.pop_back()
		var d := DirAccess.open(dir)
		if d == null:
			continue
		for sub in d.get_directories():
			dirs.append(dir.path_join(sub))
		for f in d.get_files():
			if f.ends_with(".import"): # the importer's note; the pack holds the imported stream instead
				continue
			var fa := FileAccess.open(dir.path_join(f), FileAccess.READ)
			if fa:
				total += fa.get_length()
				files += 1
	var seconds := 0.0
	for path: String in audio_files():
		var stream := load(path) as AudioStream
		seconds += stream.get_length() if stream else 0.0
	var mib := total / 1048576.0
	metric("commander_audio_mib", mib)
	metric("commander_audio_kbps", total * 8.0 / 1000.0 / maxf(seconds, 0.001))
	check("every file under %s together fits the web budget of %.1f MiB (%d files, %.2f MiB, %.0f s of speech, %.1f kbps with the headers)" % [AUDIO_DIR, SIZE_BUDGET_MIB, files, mib, seconds, total * 8.0 / 1000.0 / maxf(seconds, 0.001)],
		files > 0 and mib < SIZE_BUDGET_MIB, "%d bytes" % total)

# ---- 6c a missing clip plays the blips, without an error (a stale bank, the web pack still loading) ----

func _fallback() -> void:
	if work_dir == "":
		net_setup("voices")
	var proc := spawn("missing", ["mode=missing"], ["--fixed-fps", "60", "--script", "res://tests/suites/commander_audio.gd"])
	var until := Time.get_ticks_msec() + 300 * 1000
	while Time.get_ticks_msec() < until and alive(proc) and _result(proc, "VOICE_MISSING ").is_empty():
		await wall_wait(1.0)
	var r := _result(proc, "VOICE_MISSING ")
	stop(proc)
	var gone: Dictionary = r.get("missing", {})
	var kept: Dictionary = r.get("kept", {})
	check("a line whose clip is missing plays the blips on the Voice bus: gibberish for every piece, no clip, the card's time from the blips",
		not gone.is_empty() and not bool(gone.clip_exists) and gone.stream == "AudioStreamWAV" and bool(gone.playing) and gone.bus == "Voice"
		and int(gone.clips) == 0 and int(gone.gibberish) == int(gone.parts) and int(gone.parts) > 0 and absf(float(gone.audio_s) - float(gone.stream_s)) < 0.01 and float(gone.audio_s) > 0.0,
		str(gone) if not gone.is_empty() else "(no result)")
	check("in the same match a line whose clip exists still plays its clip", not kept.is_empty() and bool(kept.clip_exists) and int(kept.clips) == int(kept.parts) and bool(kept.playing),
		str(kept) if not kept.is_empty() else "(no result)")
	var bad := log_errors(proc)
	check("missing: no engine or script error in its console", not r.is_empty() and bad.is_empty(), str(bad.slice(0, 4)))

## The child of _fallback: an own line whose bank text changed after the render (its clip is not on disk), then the
## same line as rendered, each heard as a real one is (CommanderVoice.hear -> the card -> _speak_aloud)
func _missing() -> void:
	timeout_sec = 240.0
	_set_audio("on")
	var voice_script := sc("commander_voice")
	if voice_script:
		voice_script.set("voice_override", "character")
	await boot(7003)
	var voice := main_node.get_node_or_null("CommanderVoice") if main_node else null
	var me := player()
	var out := {}
	if voice and me:
		voice.set_physics_process(false) # no director: only the two lines below reach the card
		var bank: Array = voice.get("_lines")
		var id := "pud_taken_1" if me.team == 0 else "rook_taken_1"
		var slots := {"flag": CommanderFacts.flag_names()[1]}
		var changed: Array = bank.duplicate()
		var at := changed.find(CommanderLines.find(bank, id))
		changed[at] = (changed[at] as Dictionary).duplicate()
		changed[at].text = str(changed[at].text) + " Stand fast."
		changed[at].plain = str(changed[at].plain) + " Stand fast."
		voice.set("_lines", changed)
		out["missing"] = await _heard_as(voice, me.team, changed[at], slots)
		voice.set("_lines", bank)
		out["kept"] = await _heard_as(voice, me.team, bank[at], slots)
	print("VOICE_MISSING " + JSON.stringify(out))
	check("missing: the lines were heard", out.size() == 2)
	await unboot()
	_set_audio("")

func _heard_as(voice: Node, team: int, bank_line: Dictionary, slots: Dictionary) -> Dictionary:
	var commander := CommanderCast.of_team(team)
	var clip := ""
	for part: Dictionary in sx("voice_audio", "parts_for", [str(bank_line.text), commander, slots, commander], []):
		clip = str(part.get("clip", clip))
	voice.call("hear", team, CommanderLines.fill(bank_line, slots), false, false)
	await frames(2)
	var entry: Dictionary = (voice.get("heard") as Array)[-1]
	var sound: Dictionary = entry.get("sound", {})
	var p := voice.get("audio") as AudioStreamPlayer
	var result := {"text": str(entry.text), "clip_exists": clip != "" and ResourceLoader.exists(clip), "stream": p.stream.get_class() if p and p.stream else "",
		"playing": p != null and p.stream != null and p.stream == sound.get("stream"), "bus": str(p.bus) if p else "",
		"clips": int(sound.get("clips", -1)), "gibberish": int(sound.get("gibberish", -1)), "parts": int(sound.get("parts", -1)),
		"audio_s": float(entry.get("audio_s", 0.0)), "stream_s": p.stream.get_length() if p and p.stream else -1.0}
	await sim_seconds(8.0) # the card shows one line at a time: let this one end
	return result

# ---- 7 the voice audio never changes the match (three processes, one seed) -----------------------

func _sim() -> void:
	timeout_sec = 1400.0
	_set_audio(str(arg("audio", "on")))
	var voice_script := sc("commander_voice")
	if voice_script:
		voice_script.set("voice_override", str(arg("voice", "character")))
	await boot(int(arg("seed", 4242)))
	# the player stays, idle (no input): offline, this screen hears through the player's team, and a match with no
	# player hears nothing (the first switch runs swapped the player for a bot and played 0 clips with the audio on)
	var flips := [0]
	var kills := [0, 0]
	for f in flags():
		f.ownership_changed.connect(func(_n: int, _o: int) -> void: flips[0] += 1)
	gm.unit_killed.connect(func(_victim: BaseCharacter, killer: BaseCharacter, _h: bool) -> void:
		if killer:
			kills[killer.team] += 1)
	var frames_max := int(float(arg("minutes", 6.0)) * 3600.0)
	var frame := 0
	var wall := Time.get_ticks_msec()
	while not gm.is_game_over and frame < frames_max:
		await physics_frame
		frame += 1
	var node := main_node.get_node_or_null("CommanderVoice")
	var picks: Array = node.get("picks") if node else []
	var card: Control = node.get("card") as Control if node else null
	var history: Array = card.get("history") if card else []
	var clips := 0
	for h: Dictionary in history:
		clips += int((h.get("sound", {}) as Dictionary).get("clips", 0))
	var heard := history.size()
	var positions := []
	for c in characters():
		positions.append("%.3f,%.3f" % [c.global_position.x, c.global_position.z])
	print("VOICE_AUDIO " + JSON.stringify({"audio": str(arg("audio", "on")), "voice": str(arg("voice", "character")), "over": gm.is_game_over,
		"tickets": [gm.blue_tickets, gm.red_tickets], "kills": kills, "flips": flips[0], "frames": frame, "heard": heard, "clips_played": clips,
		"wall_s": (Time.get_ticks_msec() - wall) / 1000.0, "positions": positions,
		"picks": picks.map(func(p: Array) -> String: return "%.2f %d %s %s" % [float(p[0]), int(p[1]), str(p[2]), str(p[3])])}))
	check("sim: the match ran", frame > 0)

func _result(proc: Dictionary, tag: String = "VOICE_AUDIO ") -> Dictionary:
	var f := FileAccess.open(proc.log, FileAccess.READ)
	if f == null:
		return {}
	while not f.eof_reached():
		var line := f.get_line()
		if line.begins_with(tag):
			var parsed: Variant = JSON.parse_string(line.substr(tag.length()))
			return parsed if parsed is Dictionary else {}
	return {}

func _switch() -> void:
	if work_dir == "":
		net_setup("voices")
	var minutes := float(arg("sim_minutes", 6.0))
	var results := {}
	# two at a time (this suite already holds one of the machine's slots)
	for group: Array in [[["on", "character"], ["off", "character"]], [["on", "off"]]]:
		var running: Array = []
		for run_as: Array in group:
			running.append(spawn("sim_%s_%s" % run_as, ["mode=sim", "audio=" + run_as[0], "voice=" + run_as[1], "seed=4242", "minutes=%s" % minutes],
				["--fixed-fps", "60", "--script", "res://tests/suites/commander_audio.gd"]))
		var until := Time.get_ticks_msec() + 1300 * 1000
		while Time.get_ticks_msec() < until and running.any(func(p: Dictionary) -> bool: return alive(p) and _result(p).is_empty()):
			await wall_wait(2.0)
		for k in group.size():
			results["%s_%s" % group[k]] = _result(running[k])
			stop(running[k])
	var on: Dictionary = results.get("on_character", {})
	var off: Dictionary = results.get("off_character", {})
	var silent: Dictionary = results.get("on_off", {})
	var same := func(x: Dictionary, y: Dictionary) -> bool:
		return not x.is_empty() and not y.is_empty() and x.tickets == y.tickets and x.kills == y.kills and x.flips == y.flips and x.frames == y.frames
	check("the same seed gives the same match with the voice audio on, off (the blips) and with no voice at all (tickets, kills, flag flips, frames; on and off also every unit's position)",
		same.call(on, off) and same.call(on, silent) and on.get("positions", []) == off.get("positions", [0]) and int(on.get("clips_played", 0)) > 0 and int(off.get("clips_played", -1)) == 0,
		"on %s | off %s | none %s" % [_summary(on), _summary(off), _summary(silent)])
	check("the audio on and off pick the same lines at the same moments (%d lines)" % (on.get("picks", []) as Array).size(),
		(on.get("picks", []) as Array).size() >= 10 and on.get("picks", []) == off.get("picks", []), "%d vs %d" % [(on.get("picks", []) as Array).size(), (off.get("picks", []) as Array).size()])
	for p: Dictionary in procs:
		var bad := log_errors(p)
		check("%s: no engine or script error in its console" % p.name, bad.is_empty(), str(bad.slice(0, 4)))

func _summary(r: Dictionary) -> String:
	if r.is_empty():
		return "(no result)"
	return "tickets %s kills %s flips %d frames %d heard %d clips %d wall %.0f s" % [str(r.tickets), str(r.kills), int(r.flips), int(r.frames), int(r.get("heard", -1)), int(r.clips_played), float(r.wall_s)]
