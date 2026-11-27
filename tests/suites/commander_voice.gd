extends "res://tests/lib/net_case.gd"
# The commander speaks (GAME_DESIGN 1.2, 4, 9.2, 16.1 and the M1 row of 21, without its gates): the starter line bank
# and its validator, the fact list (no player name can enter a line), the painted radio cards and their subtitles,
# who hears which commander (the own one; the enemy's, marked intercepted, only while that side holds no humans),
# the device-held memory behind the consent "Yes", the Test 1 voice switch, the gibberish voice made in code on its
# own bus, and the line on the wire (packet 70, a real server and two clients).
# The voice is read untyped (its scripts loaded by path): on a build without scripts/commander_voice/ every check
# runs and fails.
#   (no argument)          every part
#   -- part=bank,fuzz      only these parts (bank fuzz audience wire audio offline memory announcer switch online)
#   -- mode=sim voice=character|announcer|off seed=N minutes=M
#                          one bot match, then a VOICE_MATCH {json} line: the switch part starts three of these, one
#                          process each (the first match of a process plays differently from the next ones)

const DIR := "res://scripts/commander_voice/"
const BANK_PATH := "res://data/commander/bank.tres"
const BLUE := BaseCharacter.Team.BLUE
const RED := BaseCharacter.Team.RED
## The brief's ceiling for the starter bank (the 150-line bank waits for gate T3)
const STARTER_MAX := 40
## WCAG AA for body text
const MIN_CONTRAST := 4.5
const MIN_FONT_PX := 20
## Ports of this suite's server (the network block of this lane is 70-79)
const PORTS := Vector2i(9170, 9179)

var _parts: Array = []

func run() -> void:
	timeout_sec = 1450.0
	if str(arg("mode", "")) == "sim":
		await _sim()
		return
	_parts = str(arg("part", "")).split(",", false)
	if want("bank"):
		_bank()
	if want("fuzz"):
		_fuzz()
	if want("audience"):
		_audience()
	if want("wire"):
		_wire()
	if want("audio"):
		_audio()
	if want("offline"):
		await _offline()
	if want("memory"):
		await _memory()
	if want("announcer"):
		await _announcer()
	if want("switch"):
		await _switch()
	if want("online"):
		await _online()
	set_override("")

func want(part: String) -> bool:
	return _parts.is_empty() or part in _parts

# ---- helpers ---------------------------------------------------------------------------------

func sc(file: String) -> Script:
	var path := DIR + file + ".gd"
	return load(path) if ResourceLoader.exists(path) else null

## A static function of a voice script, or `default` where that script is not there
func sx(file: String, method: String, args: Array = [], default: Variant = null) -> Variant:
	var s := sc(file)
	return s.callv(method, args) if s else default

## A constant of a voice script, or `default`
func sk(file: String, constant: String, default: Variant = null) -> Variant:
	var s := sc(file)
	if s == null:
		return default
	var value: Variant = s.get(constant)
	return value if value != null else default

func set_override(voice: String) -> void:
	var s := sc("commander_voice")
	if s:
		s.set("voice_override", voice)

func bank_lines() -> Array:
	var lines: Variant = sx("commander_bank", "starter_lines", [], [])
	return lines if lines is Array else []

## The starter bank and the second bank (feature deeds: deed lines and more chatter, D8): every line a match may show
func all_bank_lines() -> Array:
	var lines: Variant = sx("commander_bank", "all_lines", [], [])
	return lines if lines is Array else []

func voice_node() -> Node:
	return main_node.get_node_or_null("CommanderVoice") if main_node else null

func card_of(voice: Node) -> Control:
	return voice.get("card") as Control if voice else null

## Clean facts with a valid value for every key of the fact list (the first value of a closed list, else 3)
func valid_facts() -> Dictionary:
	var out := {}
	var facts: Variant = sk("commander_facts", "FACTS", {})
	for key: String in (facts as Dictionary):
		var values: Variant = sx("commander_facts", "values_of", [key], [])
		out[key] = (values as Array)[0] if values is Array and not (values as Array).is_empty() else 3
	return out

## The longest value each fact can take (the worst case on the card)
func longest_facts() -> Dictionary:
	var out := {}
	var facts: Variant = sk("commander_facts", "FACTS", {})
	for key: String in (facts as Dictionary):
		var values: Variant = sx("commander_facts", "values_of", [key], [])
		if values is Array and not (values as Array).is_empty():
			var best: String = ""
			for v: Variant in values:
				if str(v).length() > best.length():
					best = str(v)
			out[key] = best
		else:
			out[key] = int((facts[key] as Dictionary).get("max", 999))
	return out

## n hostile player names, each [name, core]: a name carries its core, and a leak shows as the core in a line
func hostile_names(n: int, rng_seed: int = 7070) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = rng_seed
	var shapes := ["{flag}", "{name}", "{player}", "%s", "%d", "[b]", "[color=red]", "[url=x]", "\n", "\t", "\u202e", "\u200b",
		"<i>", "'; --", "${x}", "{{flag}}", "@all", "\\n", "{", "}", "Lighthouse Hill ", "won ", "3 ", "Commodore ", "Aunt ",
		"\u00c5r\u00f8", "\u6f22\u5b57", "\u03a9", "  "]
	var letters := "qzxjkvwyQZXJKVWY0123456789"
	var out: Array = []
	for i in n:
		var core := "Qz%d" % i
		for j in 4:
			core += letters[rng.randi_range(0, letters.length() - 1)]
		var name := ""
		for j in rng.randi_range(0, 2):
			name += shapes[rng.randi_range(0, shapes.size() - 1)]
		name += core
		for j in rng.randi_range(0, 2):
			name += shapes[rng.randi_range(0, shapes.size() - 1)]
		if rng.randf() < 0.1:
			name += "x".repeat(rng.randi_range(20, 60))
		out.append([name, core])
	return out

## A line as the radio card should show it: its bank template with every {slot} as a wildcard
func template_regex(text: String) -> RegEx:
	var pattern := "^"
	var at := 0
	var slot := RegEx.create_from_string("\\{[a-z_]+\\}")
	for m in slot.search_all(text):
		pattern += _escape(text.substr(at, m.get_start() - at)) + ".+?"
		at = m.get_end()
	pattern += _escape(text.substr(at)) + "$"
	return RegEx.create_from_string(pattern)

func _escape(s: String) -> String:
	var out := ""
	for ch in s:
		out += ("\\" + ch) if "\\^$.|?*+()[]{}".contains(ch) else ch
	return out

## WCAG relative luminance and contrast
func luminance(c: Color) -> float:
	var ch := func(v: float) -> float: return v / 12.92 if v <= 0.03928 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * ch.call(c.r) + 0.7152 * ch.call(c.g) + 0.0722 * ch.call(c.b)

func contrast(a: Color, b: Color) -> float:
	var la := luminance(a)
	var lb := luminance(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)

## True when nothing above `node` hides it (a hidden CanvasLayer counts: the killcam hides the HUD layer)
func seen(node: Node) -> bool:
	var at := node
	while at:
		if at is CanvasItem and not (at as CanvasItem).visible:
			return false
		if at is CanvasLayer and not (at as CanvasLayer).visible:
			return false
		at = at.get_parent()
	return true

# ---- 1 the bank and its validator ----------------------------------------------------------------

func _bank() -> void:
	var res: Resource = load(BANK_PATH) if ResourceLoader.exists(BANK_PATH) else null
	var lines := bank_lines()
	check("the starter bank (data/commander/bank.tres) loads with 1-%d lines: what the core moments and the Test 3 clip need; the 150-line bank waits for gate T3" % STARTER_MAX,
		res != null and lines.size() >= 1 and lines.size() <= STARTER_MAX, "%d lines" % lines.size())
	metric("bank_lines", lines.size())
	var problems: Variant = sx("commander_lines", "validate", [lines], ["no validator"])
	check("the validator passes the whole bank: every line has a bank id, its moment, slots only from the fact list, both voices, and fits",
		problems is Array and (problems as Array).is_empty() and not lines.is_empty(), str(problems).left(400))
	var gaps: Variant = sx("commander_lines", "missing_moments", [lines], ["no coverage check"])
	check("every commander has at least one line for every moment (the core moments are covered)", gaps is Array and (gaps as Array).is_empty() and not lines.is_empty(), str(gaps).left(300))

	# the validator is not a rubber stamp: each kind of bad line is refused, a good one passes
	var good := {"id": "test_ok", "commander": "puddifoot", "moment": "flag_taken", "slots": ["flag"], "text": "{flag} is ours!", "plain": "{flag} captured."}
	var bad_cases := {
		"no bank id": _with(good, {"id": ""}),
		"unknown moment": _with(good, {"moment": "dance"}),
		"unknown commander": _with(good, {"commander": "zeus"}),
		"a slot outside the fact list: {name}": _with(good, {"slots": ["flag", "name"], "text": "{flag} is ours, {name}!"}),
		"a player slot: {player}": _with(good, {"slots": ["player"], "text": "Well done, {player}!", "plain": "{player} did it."}),
		"a slot used but not declared": _with(good, {"slots": []}),
		"a slot declared but not used": _with(good, {"slots": ["flag", "tickets"]}),
		"no plain announcer text": _with(good, {"plain": ""}),
		"too long for the card": _with(good, {"text": "{flag} " + "is ours ".repeat(20)}),
		"a stray brace": _with(good, {"text": "{flag is ours!"}),
		"a word its commander never says": _with(good, {"commander": "rook", "text": "Smuggling to {flag}!"}),
		"text that is not a string": _with(good, {"text": 42}),
		"slots that are not a list": _with(good, {"slots": "flag"}),
	}
	var missed: Array = []
	for label: String in bad_cases:
		var p: Variant = sx("commander_lines", "validate", [[bad_cases[label]]], [])
		if not (p is Array) or (p as Array).is_empty():
			missed.append(label)
	var dup: Variant = sx("commander_lines", "validate", [[good, good.duplicate()]], [])
	if not (dup is Array) or (dup as Array).is_empty():
		missed.append("a duplicate bank id")
	var too_many: Array = []
	for i in STARTER_MAX + 1:
		too_many.append(_with(good, {"id": "test_%d" % i}))
	var many: Variant = sx("commander_lines", "validate", [too_many], [])
	if not (many is Array) or (many as Array).is_empty():
		missed.append("more than %d lines" % STARTER_MAX)
	var clean: Variant = sx("commander_lines", "validate", [[good]], ["no validator"])
	check("the validator refuses each of %d kinds of bad line and passes a good one" % (bad_cases.size() + 2),
		missed.is_empty() and clean is Array and (clean as Array).is_empty(), "missed: %s; good line: %s" % [str(missed), str(clean)])

	# the fact list: closed, and what the brief names (flags, counts, times, order names)
	var facts: Variant = sk("commander_facts", "FACTS", {})
	var open: Array = []
	for key: String in (facts as Dictionary):
		var kind: Variant = sx("commander_facts", "kind_of", [key], "")
		var values: Variant = sx("commander_facts", "values_of", [key], [])
		var closed: bool = (kind == "count" and (facts[key] as Dictionary).has("max")) or (kind != "count" and values is Array and not (values as Array).is_empty())
		if not closed or key.contains("name") or key.contains("player"):
			open.append(key)
	check("the fact list is closed: every fact is a count or a value from a fixed list (map data, order names, results); no fact can carry a name",
		(facts as Dictionary).size() >= 8 and open.is_empty(), "%d facts; open: %s" % [(facts as Dictionary).size(), str(open)])
	var needs := ["flag", "flags_held", "tickets", "minute", "order"]
	check("the fact list has flags, counts, times and order names (%s)" % ", ".join(needs), needs.all(func(k: String) -> bool: return (facts as Dictionary).has(k)))

	# the Test 1 voice switch: a character voice or a plain announcer, the same lines count, the same moments
	var counts := {} # commander -> moment -> [character lines, plain lines]
	for line: Dictionary in lines:
		var who := str(line.get("commander", ""))
		var moment := str(line.get("moment", ""))
		if not counts.has(who):
			counts[who] = {}
		var row: Array = counts[who].get(moment, [0, 0])
		row[0] += 1 if str(line.get("text", "")) != "" else 0
		row[1] += 1 if str(line.get("plain", "")) != "" else 0
		counts[who][moment] = row
	var unequal: Array = []
	for who: String in counts:
		for moment: String in counts[who]:
			if counts[who][moment][0] != counts[who][moment][1]:
				unequal.append("%s/%s" % [who, moment])
	var cast: Variant = sx("commander_cast", "ids", [], [])
	check("the voice switch: for each commander the character voice and the plain announcer have the same line count at the same moments",
		cast is Array and (cast as Array).size() == 2 and counts.size() == 2 and unequal.is_empty(), "unequal: %s" % str(unequal))

	# every line fits the card in two rows with its longest slot values, in both voices
	var worst := 0
	var worst_text := ""
	var long := longest_facts()
	for line: Dictionary in lines:
		var filled: Variant = sx("commander_lines", "fill", [line, long], {})
		if not (filled is Dictionary) or (filled as Dictionary).is_empty():
			worst = 99
			worst_text = "(no fill) " + str(line.get("id", ""))
			continue
		for field in ["text", "plain"]:
			var rows: Variant = sx("radio_card", "rows_for", [str(filled[field])], 99)
			if int(rows) > worst:
				worst = int(rows)
				worst_text = str(filled[field])
	check("every line fits the radio card in 2 rows at its font size, with the longest slot values, in both voices",
		not lines.is_empty() and worst >= 1 and worst <= 2, "worst %d rows: %s" % [worst, worst_text])

func _with(base: Dictionary, changes: Dictionary) -> Dictionary:
	var out := base.duplicate(true)
	for key: String in changes:
		out[key] = changes[key]
	return out

# ---- 2 no player name can enter a line -------------------------------------------------------------

func _fuzz() -> void:
	var lines := bank_lines()
	var base := valid_facts()
	var names := hostile_names(1000)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7071
	var keys: Array = base.keys() + ["name", "player", "killer", "victim", "seat", "unit_name", "player_name", "{flag}"]
	var renders := 0
	var refused := 0
	var leaks: Array = []
	for pair: Array in names:
		var facts := base.duplicate()
		for key: String in keys:
			if rng.randf() < 0.35:
				facts[key] = pair[0]
		facts["name"] = pair[0]
		for line: Dictionary in lines:
			var out: Variant = sx("commander_lines", "fill", [line, facts], {})
			if not (out is Dictionary) or (out as Dictionary).is_empty():
				refused += 1
				continue
			renders += 1
			var all_text := str(out.get("text", "")) + "|" + str(out.get("plain", "")) + "|" + str(out.get("slots", {}))
			if all_text.contains(pair[1]):
				leaks.append(all_text.left(120))
	metric("fuzz_renders", renders)
	metric("fuzz_refused", refused)
	check("fuzz: 1,000 hostile player names put into the facts never show up in a line (%d lines rendered, %d refused, %d leaks)" % [renders, refused, leaks.size()],
		renders >= 1000 and refused >= 1000 and leaks.is_empty(), str(leaks.slice(0, 3)))
	var all_render := not lines.is_empty() and lines.all(func(l: Dictionary) -> bool:
		var out: Variant = sx("commander_lines", "fill", [l, base], {})
		return out is Dictionary and not (out as Dictionary).is_empty())
	check("with clean facts every line renders (the fuzz above is not empty by accident)", all_render)
	# a slot value that only looks right: a count written as text, a flag name with a name glued on, a result that is not one
	var near_misses := [["tickets", "12"], ["tickets", 12.5], ["tickets", -1], ["tickets", 100000], ["flag", "Lighthouse Hill "], ["flag", "lighthouse hill"],
		["last_result", "pwned"], ["order", "attack %s"], ["flag_letter", "AB"], ["minute", null]]
	var passed: Array = []
	for miss: Array in near_misses:
		var ok: Variant = sx("commander_facts", "valid", [miss[0], miss[1]], true)
		if ok != false:
			passed.append(str(miss))
	check("the fact list refuses values that only look right (a count as text, a float, out of range, a name next to a flag)", passed.is_empty(), str(passed))

# ---- 3 who hears which commander ---------------------------------------------------------------------

func _audience() -> void:
	var wrong: Array = []
	for line_team in 2:
		for listener in 2:
			for humans in 6:
				var got: Variant = sx("commander_voice", "audience", [line_team, listener, humans], -1)
				var expect := 1 if line_team == listener else (2 if humans == 0 else 0)
				if got != expect:
					wrong.append("line %d listener %d humans %d: %s" % [line_team, listener, humans, str(got)])
	check("who hears a line (all 24 cases): the own commander always; the enemy's only marked intercepted, and only while that side holds no humans",
		wrong.is_empty(), str(wrong.slice(0, 4)))
	var rng := RandomNumberGenerator.new()
	rng.seed = 7072
	var bad: Array = []
	var cases := 0
	for i in 2000:
		var listeners: Array = []
		for s in rng.randi_range(0, 10):
			listeners.append({"peer": 100 + s, "team": rng.randi_range(0, 1)})
		for line_team in 2:
			var out: Variant = sx("commander_voice", "route", [line_team, listeners], null)
			if not (out is Array):
				bad.append("no route()")
				continue
			cases += 1
			var humans := listeners.filter(func(l: Dictionary) -> bool: return l.team == line_team).size()
			for l: Dictionary in listeners:
				var got := (out as Array).filter(func(o: Dictionary) -> bool: return o.peer == l.peer)
				var expect := -1 if l.team != line_team and humans > 0 else (1 if l.team != line_team else 0) # -1 nothing, 0 own, 1 intercepted
				var have := -1 if got.is_empty() else (1 if got[0].intercepted else 0)
				if got.size() > 1 or have != expect:
					bad.append("seating %d line %d peer %d team %d: %s" % [i, line_team, l.peer, l.team, str(got)])
	check("the server's routing over 2,000 random seatings x 2 teams: each client gets its own commander's lines; the enemy's, marked intercepted, only when no human is on that side",
		bad.is_empty() and cases == 4000, "%d cases; %s" % [cases, str(bad.slice(0, 3))])

# ---- 4 the line on the wire ------------------------------------------------------------------------

func _wire() -> void:
	var id_line: Variant = sk("commander_wire", "LINE", -1)
	check("the commander line packet uses an id of this lane's block, 70-79", int(id_line) >= 70 and int(id_line) <= 79, str(id_line))
	var lines := bank_lines()
	var base := valid_facts()
	var mismatched: Array = []
	var shortest_ok := true
	for i in lines.size():
		var line: Dictionary = lines[i]
		var filled: Variant = sx("commander_lines", "fill", [line, base], {})
		if not (filled is Dictionary) or (filled as Dictionary).is_empty():
			mismatched.append(str(line.get("id", "")))
			continue
		var team := i % 2
		var bytes: Variant = sx("commander_wire", "encode", [200 + i, team, i % 3 == 0, i % 2 == 1, filled.id, filled.slots], PackedByteArray())
		var back: Variant = sx("commander_wire", "decode", [bytes], {})
		if not (back is Dictionary) or back.get("match_id") != ((200 + i) & 0xFF) or back.get("team") != team or back.get("intercepted") != (i % 3 == 0) \
				or back.get("announcer") != (i % 2 == 1) or back.get("id") != filled.id or str(back.get("slots")) != str(filled.slots):
			mismatched.append("%s -> %s" % [str(filled.id), str(back)])
		# every strict prefix of a packet reads as nothing
		for cut in range(0, (bytes as PackedByteArray).size()):
			var part: Variant = sx("commander_wire", "decode", [(bytes as PackedByteArray).slice(0, cut)], {})
			if not (part is Dictionary) or not (part as Dictionary).is_empty():
				shortest_ok = false
	check("packet 70 round-trips every bank line: match, team, intercepted, voice, bank id and slot values (%d lines)" % lines.size(),
		not lines.is_empty() and mismatched.is_empty(), str(mismatched.slice(0, 3)))
	check("a cut-off packet reads as nothing (every prefix of every line's packet)", shortest_ok and not lines.is_empty())
	var rng := RandomNumberGenerator.new()
	rng.seed = 7073
	var made_lines := 0
	for i in 500:
		var junk := PackedByteArray()
		junk.append(int(id_line) if i % 2 == 0 else rng.randi_range(0, 255))
		for j in rng.randi_range(0, 40):
			junk.append(rng.randi_range(0, 255))
		var back: Variant = sx("commander_wire", "decode", [junk], null)
		if back is Dictionary and not (back as Dictionary).is_empty():
			var shown: Variant = sx("commander_voice", "line_from_wire", [back, lines], {})
			if shown is Dictionary and not (shown as Dictionary).is_empty():
				made_lines += 1
	check("500 random packets: no crash, and none becomes a line on the card", made_lines == 0 and sc("commander_wire") != null, "%d made a line" % made_lines)
	# a server that sends a name in a slot (a forged or broken server): the client refuses the line
	var names := hostile_names(50, 9)
	var through := 0
	var refusals := 0
	for pair: Array in names:
		for line: Dictionary in lines:
			if (line.get("slots", []) as Array).is_empty():
				continue
			var slots := {}
			for key: String in line.slots:
				slots[key] = pair[0]
			var bytes: Variant = sx("commander_wire", "encode", [1, 0, false, false, line.id, slots], PackedByteArray())
			var back: Variant = sx("commander_wire", "decode", [bytes], {})
			var shown: Variant = sx("commander_voice", "line_from_wire", [back, lines], {})
			if shown is Dictionary and not (shown as Dictionary).is_empty():
				if (str(shown.get("text", "")) + str(shown.get("plain", ""))).contains(pair[1]):
					through += 1
			else:
				refusals += 1
	check("a packet with a name in a slot is refused by the client (%d packets, %d refused, 0 may show the name)" % [refusals + through, refusals],
		through == 0 and refusals >= 50, "%d showed the name" % through)

# ---- 5 the gibberish voice ------------------------------------------------------------------------

## Mean frequency of a 16-bit mono stream's voiced parts, from zero crossings
func pitch_of(stream: AudioStreamWAV) -> float:
	var data := stream.data
	var crossings := 0
	var voiced := 0
	var last := 0
	for i in range(0, data.size() - 1, 2):
		var v := data.decode_s16(i)
		if absi(v) > 200:
			voiced += 1
			if last != 0 and signi(v) != signi(last):
				crossings += 1
			last = v
	return crossings / 2.0 / maxf(1.0, voiced) * stream.mix_rate

## The spread of pitch between the blips of one line, in semitones (0 = a monotone): each blip's frequency from the
## span between its first and last zero crossing
func pitch_spread(stream: AudioStreamWAV) -> float:
	var data := stream.data
	var blips: Array = []
	var first := -1
	var last_cross := -1
	var crossings := 0
	var prev := 0
	var quiet := 0
	for i in data.size() / 2:
		var v := data.decode_s16(i * 2)
		if absi(v) > 200:
			quiet = 0
			if prev != 0 and signi(v) != signi(prev):
				if first < 0:
					first = i
				last_cross = i
				crossings += 1
			prev = v
		else:
			quiet += 1
			if quiet == 80 and crossings >= 6:
				blips.append((crossings - 1) / 2.0 / float(last_cross - first) * stream.mix_rate)
			if quiet >= 80:
				crossings = 0
				first = -1
				prev = 0
	if blips.size() < 2:
		return 0.0
	return 12.0 * log(float(blips.max()) / float(blips.min())) / log(2.0)

func _audio() -> void:
	var cps: float = float(sk("gibberish_voice", "SPEAK_CPS", 0.0))
	var lines := bank_lines()
	var base := valid_facts()
	var worst := 0.0
	var worst_id := ""
	var made := 0
	for line: Dictionary in lines:
		var filled: Variant = sx("commander_lines", "fill", [line, base], {})
		if not (filled is Dictionary) or (filled as Dictionary).is_empty():
			continue
		for announcer in [false, true]:
			var text: String = str(filled.plain if announcer else filled.text)
			var voice: Variant = sx("commander_cast", "voice_of", [str(line.commander), announcer], {})
			var stream: Variant = sx("gibberish_voice", "stream_for", [text, voice], null)
			if not (stream is AudioStreamWAV):
				continue
			made += 1
			var want := text.length() / cps
			var err := absf((stream as AudioStreamWAV).get_length() / want - 1.0)
			if err > worst:
				worst = err
				worst_id = "%s (%s): %.2f s for %d chars" % [str(line.id), "plain" if announcer else "character", (stream as AudioStreamWAV).get_length(), text.length()]
	metric("voice_length_error_worst", worst)
	check("the placeholder voice is made in code from the text, and its length follows the text (%.0f characters a second, within 5 %%) for every line in both voices" % cps,
		cps > 0.0 and made == lines.size() * 2 and made > 0 and worst <= 0.05, "%d streams, worst %.1f %% at %s" % [made, worst * 100.0, worst_id])
	var probe := "By the book, Marines! Take Lighthouse Hill and hold it."
	var pitches := {}
	var spreads := {}
	for who: Array in [["puddifoot", false], ["rook", false], ["announcer", true]]:
		var voice: Variant = sx("commander_cast", "voice_of", [who[0] if who[0] != "announcer" else "puddifoot", who[1]], {})
		var stream: Variant = sx("gibberish_voice", "stream_for", [probe, voice], null)
		pitches[who[0]] = pitch_of(stream) if stream is AudioStreamWAV else 0.0
		spreads[who[0]] = pitch_spread(stream) if stream is AudioStreamWAV else 0.0
	metric("pitch_puddifoot_hz", pitches.puddifoot)
	metric("pitch_rook_hz", pitches.rook)
	metric("pitch_announcer_hz", pitches.announcer)
	check("three voices tell apart: Puddifoot low, the announcer between, Aunt Rook high (each 3 semitones or more apart)",
		pitches.puddifoot > 0.0 and pitches.announcer > pitches.puddifoot * 1.19 and pitches.rook > pitches.announcer * 1.19,
		"%.0f / %.0f / %.0f Hz" % [pitches.puddifoot, pitches.announcer, pitches.rook])
	check("the plain announcer speaks on one note (under 1 semitone of spread); the characters' blips move (2 or more)",
		spreads.announcer < 1.0 and spreads.puddifoot >= 2.0 and spreads.rook >= 2.0, "spread %.1f / %.1f / %.1f semitones" % [spreads.puddifoot, spreads.announcer, spreads.rook])
	# the same text gives the same sound, and making it draws no number from the match's seeded RNG
	seed(4321)
	var before := randi()
	seed(4321)
	var voice_a: Variant = sx("commander_cast", "voice_of", ["rook", false], {})
	var a: Variant = sx("gibberish_voice", "stream_for", [probe, voice_a], null)
	var b: Variant = sx("gibberish_voice", "stream_for", [probe, voice_a], null)
	var after := randi()
	check("the voice is the same for the same text and draws nothing from the match's random numbers",
		a is AudioStreamWAV and b is AudioStreamWAV and (a as AudioStreamWAV).data == (b as AudioStreamWAV).data and before == after)

# ---- 6 an offline match: radio cards, subtitles, who hears what -----------------------------------------

func _offline() -> void:
	set_override("character")
	await boot(7001)
	var voice := voice_node()
	check("a match has one commander voice, wired from Main (offline: it picks lines with the same code as the server)", voice != null)
	var names := hostile_names(12, 11)
	var i := 0
	for c in characters():
		c.character_name = names[i][0]
		i += 1
	var card := card_of(voice)
	if card:
		await _layout(card)
		_readable(card)
	else:
		check("the radio card sits clear of the HUD", false, "no card")
		check("the subtitle is readable", false, "no card")
	await sim_seconds(150.0)
	var picks: Array = voice.get("picks") if voice else []
	var history: Array = card.get("history") if card else []
	metric("offline_picks", picks.size())
	metric("offline_lines_shown", history.size())
	var starts := picks.filter(func(p: Array) -> bool: return p[2] == "match_start").map(func(p: Array) -> int: return p[1])
	var plans := picks.filter(func(p: Array) -> bool: return str(p[2]).begins_with("plan_")).size()
	var flag_news := picks.filter(func(p: Array) -> bool: return p[2] in ["flag_taken", "flag_lost", "enemy_took"]).size()
	check("both commanders speak at the core moments in 150 s: each opens the match, plans out loud and calls the flags (%d lines picked)" % picks.size(),
		starts.has(0) and starts.has(1) and plans >= 2 and flag_news >= 1, "starts %s, plans %d, flag news %d" % [str(starts), plans, flag_news])
	var own_blue := history.filter(func(h: Dictionary) -> bool: return h.team == 0 and not h.intercepted).size()
	var intercepted_red := history.filter(func(h: Dictionary) -> bool: return h.team == 1 and h.intercepted).size()
	var wrong := history.filter(func(h: Dictionary) -> bool: return not ((h.team == 0 and not h.intercepted) or (h.team == 1 and h.intercepted)))
	check("the player, a Marine, hears Commodore Puddifoot as own and Aunt Rook only marked intercepted (offline the Smugglers hold no humans)",
		own_blue >= 3 and intercepted_red >= 1 and wrong.is_empty(), "own %d, intercepted %d, wrong %s" % [own_blue, intercepted_red, str(wrong.slice(0, 2))])
	var done := history.filter(func(h: Dictionary) -> bool: return h.done)
	var short: Array = []
	var margin := INF
	for h: Dictionary in done:
		margin = minf(margin, float(h.seen_s) - float(h.reading_s))
		if float(h.seen_s) + 1.0 / 60.0 < float(h.reading_s) or float(h.reading_s) < float(sk("commander_lines", "MIN_SHOW_S", 99.0)) - 0.001:
			short.append("%s %.2f < %.2f" % [str(h.id), float(h.seen_s), float(h.reading_s)])
	metric("subtitle_min_margin_s", margin if margin < INF else -1.0)
	var cps: float = float(sk("commander_lines", "READING_CPS", 0.0))
	check("every line played shows its subtitle for at least its reading time (%.0f characters a second, 1.5 s at least): %d lines, shortest margin %.2f s" % [cps, done.size(), margin if margin < INF else -1.0],
		done.size() >= 6 and short.is_empty() and cps > 0.0, str(short.slice(0, 3)))
	var overlaps := 0
	for k in range(1, history.size()):
		if float(history[k].start) < float(history[k - 1].end) - 0.0001:
			overlaps += 1
	check("one line on the card at a time: no line cuts another", history.size() >= 6 and overlaps == 0, "%d overlaps" % overlaps)
	var lines := all_bank_lines()
	var off_bank: Array = []
	var leaked: Array = []
	for h: Dictionary in history:
		var line: Variant = sx("commander_lines", "find", [lines, h.id], {})
		if not (line is Dictionary) or (line as Dictionary).is_empty() or template_regex(str(line.text)).search(str(h.text)) == null:
			off_bank.append(str(h.id) + ": " + str(h.text))
		for pair: Array in names:
			if str(h.text).contains(pair[1]) or str(h.header).contains(pair[1]):
				leaked.append(str(h.text))
	check("each subtitle shown is its bank line, filled from the fact list", not history.is_empty() and off_bank.is_empty(), str(off_bank.slice(0, 2)))
	check("no unit name reaches the radio (every unit of the live match wears a hostile name)", not history.is_empty() and leaked.is_empty(), str(leaked.slice(0, 2)))
	var blue_colour: Variant = sx("commander_cast", "colour", [0], null)
	var red_colour: Variant = sx("commander_cast", "colour", [1], null)
	var pud := history.filter(func(h: Dictionary) -> bool: return h.team == 0 and not h.intercepted)
	var rook := history.filter(func(h: Dictionary) -> bool: return h.team == 1 and h.intercepted)
	check("the card names its commander and wears the faction colour: Commodore Puddifoot in Marine blue, Aunt Rook in Smuggler red marked INTERCEPTED",
		not pud.is_empty() and not rook.is_empty() and pud.all(func(h: Dictionary) -> bool: return str(h.header).contains("Commodore Puddifoot") and h.colour == blue_colour and h.portrait == "puddifoot")
		and rook.all(func(h: Dictionary) -> bool: return str(h.header).contains("Aunt Rook") and str(h.header).contains("INTERCEPTED") and h.colour == red_colour and h.portrait == "rook"),
		"%s | %s" % [str(pud.slice(0, 1)), str(rook.slice(0, 1))])
	var portrait: Control = card.get("portrait") as Control if card else null
	var images: Array = card.find_children("*", "TextureRect", true, false) + card.find_children("*", "Sprite2D", true, false) if card else []
	check("the portrait is a placeholder card drawn in the engine (frame, faction colours, a silhouette, the name above it): no image in the card",
		portrait != null and portrait.has_method("_draw") and portrait.custom_minimum_size.x >= 64.0 and images.is_empty(), "%d images" % images.size())
	var busy := 0.0
	for h: Dictionary in history:
		busy += float(h.seen_s)
	metric("card_busy_share", busy / 150.0)
	metric("card_dropped", int(card.get("dropped")) if card else -1)
	metric("lines_picked_per_minute", picks.size() / 2.5)
	# the voice's own bus, and it speaks every line shown
	var bus := AudioServer.get_bus_index("Voice")
	var player: AudioStreamPlayer = voice.get("audio") as AudioStreamPlayer if voice else null
	check("the voice plays on its own bus, Voice, which sends to Master", bus > 0 and str(AudioServer.get_bus_send(bus)) == "Master" and player != null and player.bus == &"Voice",
		"bus %d" % bus)
	var spoken: int = int(voice.get("spoken")) if voice else 0
	var longest_audio := 0.0
	var too_long: Array = []
	for h: Dictionary in done:
		longest_audio = maxf(longest_audio, float(h.audio_s))
		if float(h.audio_s) > float(h.seen_s) + 1.0 / 60.0 or float(h.audio_s) <= 0.0:
			too_long.append(str(h.id))
	check("every line shown is spoken in gibberish, and its subtitle stays up at least as long as the voice (%d spoken)" % spoken,
		spoken >= history.size() and not done.is_empty() and too_long.is_empty(), str(too_long.slice(0, 3)))
	await unboot()

func _layout(card: Control) -> void:
	await frames(2)
	var rect := card.get_global_rect()
	var blocks: Array = []
	for path in ["HUD/TopBanner", "HUD/KillFeed", "HUD/BottomLeft", "HUD/BottomRight", "HUD/BottomCenter", "HUD/Announcer", "HUD/ZoneStatus",
			"HUD/RespawnLabel", "HUD/ReloadLabel", "HUD/SquadLine"]:
		var c := main_node.get_node_or_null(path) as Control
		if c:
			blocks.append([path.get_file(), c.get_global_rect()])
	var feel := main_node.get_node_or_null("FeelLayer")
	var minimap: Control = feel.get("minimap") as Control if feel else null
	if minimap:
		blocks.append(["Minimap", minimap.get_global_rect()])
	blocks.append(["ConsentPanel", Rect2(640.0 - ConsentPanel.WIDTH * 0.5, ConsentPanel.TOP, ConsentPanel.WIDTH, 130.0)])
	var tuning := load("res://data/aim_assist.tres") as AimAssistConfig
	var touch := TouchControls.layout(Rect2(Vector2.ZERO, Vector2(1280.0, 720.0)), 1.0, tuning, false)
	for key: StringName in touch:
		var centre: Vector2 = touch[key]["centre"]
		var radius: float = touch[key]["radius"]
		blocks.append(["touch " + key, Rect2(centre - Vector2(radius, radius), Vector2(radius, radius) * 2.0)])
	var hits: Array = []
	var nearest := INF
	for b: Array in blocks:
		var r: Rect2 = b[1]
		if r.intersects(rect):
			hits.append(b[0])
		else:
			var gap := maxf(maxf(r.position.x - rect.end.x, rect.position.x - r.end.x), maxf(r.position.y - rect.end.y, rect.position.y - r.end.y))
			nearest = minf(nearest, gap)
	metric("card_clearance_px", nearest)
	check("the radio card (%s) sits clear of every HUD block, the minimap, the consent question and every touch button at 1280 x 720" % str(rect),
		rect.size.x >= 400.0 and rect.size.y >= 80.0 and hits.is_empty() and Rect2(0, 0, 1280, 720).encloses(rect), "overlaps %s" % str(hits))

func _readable(card: Control) -> void:
	var label: Label = card.get("subtitle") as Label
	var size := label.get_theme_font_size("font_size") if label else 0
	var text: Color = label.get_theme_color("font_color") if label else Color.BLACK
	var box := card.get_theme_stylebox("panel") as StyleBoxFlat
	var back: Color = box.bg_color if box else Color.WHITE
	var over_white := Color(back.r * back.a + (1.0 - back.a), back.g * back.a + (1.0 - back.a), back.b * back.a + (1.0 - back.a))
	var ratio := contrast(text, over_white)
	metric("subtitle_contrast_over_white", ratio)
	metric("subtitle_font_px", size)
	check("the subtitle is readable: %d px or more, and %.1f:1 contrast or more even over a white frame (WCAG AA)" % [MIN_FONT_PX, MIN_CONTRAST],
		label != null and size >= MIN_FONT_PX and ratio >= MIN_CONTRAST and label.autowrap_mode != TextServer.AUTOWRAP_OFF and label.get_class() == "Label",
		"%d px, %.1f:1" % [size, ratio])

# ---- 7 the commander remembers: on the device only after "Yes" ------------------------------------------

func _memory() -> void:
	set_override("character")
	var tmp := OS.get_environment("TMPDIR")
	var dir := (tmp if tmp != "" else OS.get_user_data_dir()).path_join("toonfront-voice-memory-%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(dir)
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	GameSettings.config_path = dir.path_join("settings.cfg")
	FeelSettings.reset()
	sx("commander_memory", "reset")
	var memory_file: Variant = sx("commander_memory", "path", [], "")
	check("the memory file lives next to the settings file (and nowhere while the settings are memory-only)",
		str(memory_file) == dir.path_join("commander_memory.cfg"), str(memory_file))
	var files_before := Array(DirAccess.get_files_at(dir))
	# match 1, no answer to the question yet: Marines take Lighthouse Hill first, then win
	await boot(7101)
	await freeze_ai()
	var route := _take_for_blue(1)
	await frames(2)
	await _end_match(true)
	var after_one := Array(DirAccess.get_files_at(dir))
	var writes: int = int(sk("commander_memory", "device_writes", -1))
	check("before \"Yes\": a finished match writes nothing to the device (no file, no write: %s)" % str(after_one),
		after_one == files_before and writes == 0, "files %s, writes %d" % [str(after_one), writes])
	var session: Variant = sx("commander_memory", "facts", [], {})
	check("before \"Yes\": the commander remembers for the session (matches 1, the route, the result)",
		session is Dictionary and session.get("matches") == 1 and session.get("last_route") == route and session.get("last_result") == "won", str(session))
	await unboot()
	# match 2 in the same session: both commanders open with what they remember
	await boot(7102)
	await sim_seconds(3.0)
	var voice := voice_node()
	var picks: Array = voice.get("picks") if voice else []
	var opening := picks.filter(func(p: Array) -> bool: return float(p[0]) < 3.0).map(func(p: Array) -> String: return "%d:%s" % [p[1], p[2]])
	check("the next match opens with memory: the own commander recalls the crew's last match, the enemy recalls its route",
		opening.has("0:memory_crew") and opening.has("1:memory_rival"), str(opening))
	var heard: Array = (card_of(voice).get("history") if card_of(voice) else []) + (card_of(voice).get("queue") if card_of(voice) else [])
	var recalls := heard.filter(func(h: Dictionary) -> bool: return str(h.text).contains(route))
	check("and the player hears the route it took (%s) from the enemy commander, marked intercepted" % route,
		recalls.any(func(h: Dictionary) -> bool: return h.team == 1 and h.intercepted), str(heard.map(func(h: Dictionary) -> String: return str(h.text))))
	# "Yes": from now on the match end writes the memory to the device
	FeelSettings.set_statistics(true)
	await freeze_ai()
	await _end_match(false)
	await unboot()
	var exists := FileAccess.file_exists(str(memory_file))
	writes = int(sk("commander_memory", "device_writes", -1))
	check("after \"Yes\": the match end writes the memory file", exists and writes == 1, "exists %s, writes %d" % [str(exists), writes])
	sx("commander_memory", "reset") # a new session: only the device remembers
	sx("commander_memory", "load_device")
	var back: Variant = sx("commander_memory", "facts", [], {})
	check("a new session reads it back from the device: matches 2, the last route, the last result (lost)",
		back is Dictionary and back.get("matches") == 2 and back.get("last_route") == route and back.get("last_result") == "lost", str(back))
	# a planted file: only fact-list values survive the load
	var planted := ConfigFile.new()
	planted.set_value("memory", "matches", "lots")
	planted.set_value("memory", "last_route", "Qz777 the hacker")
	planted.set_value("memory", "last_result", "pwned")
	planted.set_value("memory", "player_name", "Qz778")
	planted.save(str(memory_file))
	sx("commander_memory", "reset")
	sx("commander_memory", "load_device")
	var cleaned: Variant = sx("commander_memory", "facts", [], {"x": 1})
	check("a planted memory file is cleaned on load: nothing outside the fact list survives", cleaned is Dictionary and (cleaned as Dictionary).is_empty(), str(cleaned))
	# "No" later (the pause menu): the file goes, and nothing is written again
	FeelSettings.set_statistics(false)
	sx("commander_memory", "reset")
	await boot(7103)
	await freeze_ai()
	await _end_match(true)
	await unboot()
	check("after a later \"No\": the memory file is gone and the match end writes nothing",
		not FileAccess.file_exists(str(memory_file)) and int(sk("commander_memory", "device_writes", -1)) == 0 and sc("commander_memory") != null)
	FeelSettings.reset()
	GameSettings.config_path = ""
	sx("commander_memory", "reset")
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	DirAccess.remove_absolute(dir)

## Flag `index` (A, B, C = 0, 1, 2) turns Marine, as a capture would; returns its place name
func _take_for_blue(index: int) -> String:
	var f: CapturePoint = flags()[index]
	var old := f.current_owner
	f.current_owner = CapturePoint.OwnerTeam.BLUE
	f.capture_progress = 100.0
	f.ownership_changed.emit(CapturePoint.OwnerTeam.BLUE, old)
	return f.point_name

## Ends the match by tickets: the Marines win or lose
func _end_match(blue_wins: bool) -> void:
	if blue_wins:
		gm.red_tickets = 0
	else:
		gm.blue_tickets = 0
	gm.check_game_over()
	await frames(3)

# ---- 8 the plain announcer -------------------------------------------------------------------------

func _announcer() -> void:
	set_override("announcer")
	await boot(7201)
	var voice := voice_node()
	await sim_seconds(40.0)
	var card := card_of(voice)
	var history: Array = card.get("history") if card else []
	var lines := all_bank_lines()
	var not_plain: Array = []
	for h: Dictionary in history:
		var line: Variant = sx("commander_lines", "find", [lines, h.id], {})
		if not h.announcer or line == null or (line as Dictionary).is_empty() or template_regex(str(line.plain)).search(str(h.text)) == null \
				or str(h.header).contains("Puddifoot") or str(h.header).contains("Rook") or h.portrait != "":
			not_plain.append("%s: %s | %s" % [str(h.id), str(h.header), str(h.text)])
	check("the plain announcer (voice=announcer): the plain text of the same bank lines, and no character on the card (no portrait, no name)",
		history.size() >= 3 and not_plain.is_empty(), "%d lines; %s" % [history.size(), str(not_plain.slice(0, 2))])
	await unboot()
	set_override("")

# ---- 9 the voice switch never changes the match (three processes, one seed) ----------------------------

func _sim() -> void:
	timeout_sec = 1400.0
	var voice := str(arg("voice", "character"))
	set_override(voice)
	await boot(int(arg("seed", 4242)))
	await replace_player_with_bot()
	var flips := [0]
	var kills := [0, 0]
	for f in flags():
		f.ownership_changed.connect(func(_n: int, _o: int) -> void: flips[0] += 1)
	gm.unit_killed.connect(func(_victim: BaseCharacter, killer: BaseCharacter, _h: bool) -> void:
		if killer:
			kills[killer.team] += 1)
	var frames_max := int(float(arg("minutes", 12.0)) * 3600.0)
	var frame := 0
	var wall := Time.get_ticks_msec()
	while not gm.is_game_over and frame < frames_max:
		await physics_frame
		frame += 1
	var node := voice_node()
	var picks: Array = node.get("picks") if node else []
	print("VOICE_MATCH " + JSON.stringify({"voice": voice, "over": gm.is_game_over, "winner": ("blue" if gm.red_tickets <= 0 else "red") if gm.is_game_over else "none",
		"tickets": [gm.blue_tickets, gm.red_tickets], "kills": kills, "flips": flips[0], "frames": frame, "wall_s": (Time.get_ticks_msec() - wall) / 1000.0,
		"picks": picks.map(func(p: Array) -> String: return "%.2f %d %s %s" % [float(p[0]), int(p[1]), str(p[2]), str(p[3])])}))
	check("sim: the match ran", frame > 0)

func _match_line(proc: Dictionary) -> Dictionary:
	var f := FileAccess.open(proc.log, FileAccess.READ)
	if f == null:
		return {}
	while not f.eof_reached():
		var line := f.get_line()
		if line.begins_with("VOICE_MATCH "):
			var parsed: Variant = JSON.parse_string(line.substr(12))
			return parsed if parsed is Dictionary else {}
	return {}

## One work folder for the child processes of the switch and online parts
func _net_ready() -> void:
	if work_dir == "":
		net_setup("voice")

func _switch() -> void:
	_net_ready()
	var minutes := float(arg("sim_minutes", 12.0))
	var results := {}
	# two at a time (this suite already holds one of the machine's slots)
	for group: Array in [["character", "announcer"], ["off"]]:
		var running: Array = []
		for voice: String in group:
			running.append(spawn("sim_" + voice, ["mode=sim", "voice=" + voice, "seed=4242", "minutes=%s" % minutes], ["--fixed-fps", "60", "--script", "res://tests/suites/commander_voice.gd"]))
		var until := Time.get_ticks_msec() + 1300 * 1000
		while Time.get_ticks_msec() < until and running.any(func(p: Dictionary) -> bool: return alive(p) and _match_line(p).is_empty()):
			await wall_wait(2.0)
		for k in group.size():
			results[group[k]] = _match_line(running[k])
			stop(running[k])
	var c: Dictionary = results.get("character", {})
	var a: Dictionary = results.get("announcer", {})
	var o: Dictionary = results.get("off", {})
	for v: Dictionary in [c, a, o]:
		if not v.is_empty():
			metric("switch_wall_s_" + str(v.voice), float(v.wall_s))
	var same := func(x: Dictionary, y: Dictionary) -> bool:
		return not x.is_empty() and not y.is_empty() and x.tickets == y.tickets and x.kills == y.kills and x.flips == y.flips and x.winner == y.winner and x.frames == y.frames
	check("the same seed gives the same match result with either voice, and with no voice at all (tickets, kills, flag flips, winner, length)",
		same.call(c, a) and same.call(c, o) and bool(c.get("over", false)),
		"character %s | announcer %s | off %s" % [_summary(c), _summary(a), _summary(o)])
	var picks_c: Array = c.get("picks", [])
	var picks_a: Array = a.get("picks", [])
	check("both voices pick the same lines at the same moments (%d lines, identical bank ids, moments and times)" % picks_c.size(),
		picks_c.size() >= 20 and picks_c == picks_a, "%d vs %d; first difference: %s" % [picks_c.size(), picks_a.size(), _first_difference(picks_c, picks_a)])
	for p: Dictionary in procs:
		if str(p.name).begins_with("sim_"):
			var bad := log_errors(p)
			check("%s: no engine or script error in its console" % p.name, bad.is_empty(), str(bad.slice(0, 4)))

func _summary(r: Dictionary) -> String:
	if r.is_empty():
		return "(no result)"
	return "%s %s kills %s flips %d frames %d" % [str(r.winner), str(r.tickets), str(r.kills), int(r.flips), int(r.frames)]

func _first_difference(a: Array, b: Array) -> String:
	for k in mini(a.size(), b.size()):
		if a[k] != b[k]:
			return "%s / %s" % [str(a[k]), str(b[k])]
	return "none" if a.size() == b.size() else "length"

# ---- 10 online: the server picks, each team hears its own --------------------------------------------

func _heard(proc: Dictionary) -> Array:
	return events(proc, "voice_heard")

func _online() -> void:
	_net_ready()
	var port := free_port(Ports.at(PORTS.x), Ports.at(PORTS.y))
	check("a free port in %d-%d" % [PORTS.x, PORTS.y], port > 0)
	if port <= 0:
		return
	var server := start_server(port, ["bots=idle", "immortal=1", "voice_drill=2"], "voice_server")
	var up := false
	for i in 120:
		if accepts("127.0.0.1", port):
			up = true
			break
		await wall_wait(0.5)
	check("the server listens", up)
	var blue_name := "QzBlue{flag}%s[b]"
	var red_name := "QzRed{last_route}\u202e"
	var blue := start_client(port, ["team=blue", "name=" + blue_name], "voice_blue")
	# phase 1: only a Marine is human: it hears its own commander, and the Smugglers' as intercepted
	var t := Time.get_ticks_msec() + 90000
	while Time.get_ticks_msec() < t and (_heard(blue).filter(func(r: Dictionary) -> bool: return r.team == 0).size() < 2 or _heard(blue).filter(func(r: Dictionary) -> bool: return r.team == 1).size() < 2):
		await wall_wait(0.5)
	var phase1 := _heard(blue)
	check("online, only Marines human: the Marine client hears Puddifoot as own and Aunt Rook marked intercepted (%d lines)" % phase1.size(),
		phase1.any(func(r: Dictionary) -> bool: return r.team == 0 and not r.intercepted) and phase1.any(func(r: Dictionary) -> bool: return r.team == 1 and r.intercepted)
		and phase1.all(func(r: Dictionary) -> bool: return (r.team == 0) != bool(r.intercepted)), str(phase1.slice(0, 4)))
	# phase 2: a Smuggler joins: from then on each side hears only its own commander
	var red := start_client(port, ["team=red", "name=" + red_name], "voice_red")
	t = Time.get_ticks_msec() + 90000
	while Time.get_ticks_msec() < t and _heard(red).size() < 2:
		await wall_wait(0.5)
	await wall_wait(1.0)
	var mark := _heard(blue).size()
	var red_mark := _heard(red).size()
	t = Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < t and (_heard(blue).size() < mark + 4 or _heard(red).size() < red_mark + 4):
		await wall_wait(0.5)
	var blue2 := _heard(blue).slice(mark)
	var red_all := _heard(red)
	check("online, humans on both sides: the Marine hears only Puddifoot (%d lines), the Smuggler only Aunt Rook (%d lines), nothing intercepted" % [blue2.size(), red_all.size()],
		blue2.size() >= 4 and red_all.size() >= 4 and blue2.all(func(r: Dictionary) -> bool: return r.team == 0 and not r.intercepted)
		and red_all.all(func(r: Dictionary) -> bool: return r.team == 1 and not r.intercepted), "%s | %s" % [str(blue2.slice(0, 3)), str(red_all.slice(0, 3))])
	# phase 3: the Smuggler leaves: its seat is a bot again, and the Marine hears Aunt Rook intercepted again
	stop(red)
	await wall_wait(1.0)
	var mark3 := _heard(blue).size()
	t = Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < t and _heard(blue).slice(mark3).filter(func(r: Dictionary) -> bool: return r.intercepted).size() < 2:
		await wall_wait(0.5)
	var blue3 := _heard(blue).slice(mark3)
	check("online, the Smuggler gone: Aunt Rook is heard intercepted again", blue3.filter(func(r: Dictionary) -> bool: return r.team == 1 and r.intercepted).size() >= 2,
		str(blue3.slice(0, 4)))
	var leaks := (_heard(blue) + _heard(red)).filter(func(r: Dictionary) -> bool: return str(r.text).contains("QzBlue") or str(r.text).contains("QzRed"))
	check("online: the players' names (hostile ones) never reach a line", leaks.is_empty() and not _heard(blue).is_empty(), str(leaks.slice(0, 2)))
	var sent := events(server, "voice_sent")
	check("the server picked the lines and sent each one only to its listeners (%d sends)" % sent.size(),
		not sent.is_empty() and sent.size() >= _heard(blue).size(), "%d sent, %d heard by the Marine" % [sent.size(), _heard(blue).size()])
	stop_all()
	await wall_wait(1.0)
	for p: Dictionary in [server, blue, red]:
		var bad := log_errors(p)
		check("%s: no engine or script error in its console" % p.name, bad.is_empty(), str(bad.slice(0, 4)))
