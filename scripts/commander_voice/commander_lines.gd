class_name CommanderLines
extends RefCounted
# The line engine: the moments a commander speaks at, the validator of a line bank, and filling a line's slots from
# the fact list (GAME_DESIGN 9.2 rule 4, D8). A line is a Dictionary of the bank (data/commander/bank.tres):
#   id        the bank id ("pud_taken_1"): the server sends it, the client looks it up in its own bank
#   commander CommanderCast id
#   moment    one of MOMENTS: what triggers it
#   slots     the facts it names ({flag}, {tickets}, ...), each a key of CommanderFacts.FACTS
#   text      the character's words; `plain` the plain announcer's (the Test 1 voice switch: same line, same moment)
# A line is said only when every slot has a clean fact; its text is the bank's words with those values in them.
# Nothing else can reach it: no free text, no names.

const MAX_LINES: int = 40 # the starter bank; the 150-line bank waits for gate T3
## Two rows of the radio card at its font size (RadioCard.rows_for measures the filled line)
const MAX_CHARS: int = 84
## Reading speed for the subtitles, in characters a second. 12: Netflix's children's-programme rule is 13 a second
## (17 for adults) and the BBC's about 12-15; the readers here are 10-15 and read while they play, so the slow end.
const READING_CPS: float = 12.0
## The least time any line stays up, however short
const MIN_SHOW_S: float = 1.5

## moment -> how often a commander may say it. `once`: once a match; `cooldown`: seconds between two of it (shared by
## a `group`); `quiet`: it waits for the commander's minimum gap after its last line (CommanderVoice.MIN_GAP_S),
## where news (a flag, the start) does not.
const MOMENTS := {
	"match_start": {"once": true},
	"memory_crew": {"once": true}, # the device's crew is back: its own commander recalls the last match
	"memory_rival": {"once": true}, # ... and the enemy commander recalls the route it came by
	"plan_attack": {"group": "plan", "cooldown": 60.0, "quiet": true},
	"plan_flank": {"group": "plan", "cooldown": 60.0, "quiet": true},
	"plan_regroup": {"group": "plan", "cooldown": 60.0, "quiet": true},
	"plan_guard": {"group": "plan", "cooldown": 60.0, "quiet": true},
	"flag_taken": {"cooldown": 15.0},
	"flag_lost": {"cooldown": 15.0},
	"enemy_took": {"cooldown": 15.0},
	"bleeding": {"cooldown": 25.0, "quiet": true}, # the enemy holds two flags or more: our tickets drain
	"pressing": {"cooldown": 25.0, "quiet": true}, # we hold two or more: theirs drain
	"tickets_low": {"once": true},
	"enemy_tickets_low": {"once": true},
	"crew_down": {"cooldown": 90.0, "quiet": true},
}

static var _slot_re: RegEx = null

## The {slot} names in a text, in order
static func slots_in(text: String) -> Array:
	if _slot_re == null:
		_slot_re = RegEx.create_from_string("\\{([a-z_]+)\\}")
	var out: Array = []
	for m in _slot_re.search_all(text):
		out.append(m.get_string(1))
	return out

## Every problem of a bank, as text ([] = a valid bank). Each line: a bank id (unique), a known commander and moment,
## slots that are a list of fact-list keys, a character text and a plain text that use exactly the declared slots
## (between them), no stray braces, within MAX_CHARS, and no word its commander never says. The bank: MAX_LINES at most.
## A deed line (moment deed_<id> of DeedLines, or its shared frames) also carries `step`, 1-4: its rung on the ladder.
## Its text is measured filled with the longest callsign and deed word, since those values are long.
static func validate(lines: Array, max_lines: int = MAX_LINES) -> Array:
	var problems: Array = []
	if lines.size() > max_lines:
		problems.append("%d lines: the bank holds %d at most" % [lines.size(), max_lines])
	var seen := {}
	for at in lines.size():
		var line: Variant = lines[at]
		if not (line is Dictionary):
			problems.append("line %d is not a dictionary" % at)
			continue
		var id: Variant = line.get("id", "")
		var tag := "line %d (%s)" % [at, str(id)]
		if typeof(id) != TYPE_STRING or str(id) == "" or str(id).length() > 32:
			problems.append(tag + ": no bank id")
		elif seen.has(id):
			problems.append(tag + ": bank id used twice")
		seen[id] = true
		if not CommanderCast.CAST.has(line.get("commander", "")):
			problems.append(tag + ": unknown commander")
		var moment := str(line.get("moment", ""))
		if not MOMENTS.has(moment) and not DeedLines.is_moment(moment):
			problems.append(tag + ": unknown moment")
		var step: Variant = line.get("step", 0)
		if typeof(step) != TYPE_INT or int(step) < 0 or int(step) > DeedLines.STEPS or (int(step) > 0) != DeedLines.is_deed_moment(moment):
			problems.append(tag + ": step %s does not fit its moment (a deed line has a step from 1 to %d, no other line has one)" % [str(step), DeedLines.STEPS])
		var slots: Variant = line.get("slots", [])
		if not (slots is Array):
			problems.append(tag + ": slots is not a list")
			slots = []
		for slot: Variant in slots:
			if typeof(slot) != TYPE_STRING or not CommanderFacts.FACTS.has(slot):
				problems.append(tag + ": slot %s is not in the fact list" % str(slot))
		var used := {}
		for field in ["text", "plain"]:
			var text: Variant = line.get(field, "")
			if typeof(text) != TYPE_STRING or str(text).strip_edges() == "":
				problems.append(tag + ": no %s" % field)
				continue
			var longest := DeedLines.longest_fill(str(text))
			if longest > MAX_CHARS:
				problems.append(tag + ": %s is %d characters filled (%d at most)" % [field, longest, MAX_CHARS])
			var named := slots_in(text)
			for slot: String in named:
				used[slot] = true
				if not (slots as Array).has(slot):
					problems.append(tag + ": %s names {%s}, which the line does not declare" % [field, slot])
			var bare: String = str(text)
			for slot: String in named:
				bare = bare.replace("{%s}" % slot, "")
			if bare.contains("{") or bare.contains("}"):
				problems.append(tag + ": a stray brace in its %s" % field)
			for word: String in CommanderCast.NEVER_SAYS.get(line.get("commander", ""), []):
				if str(text).to_lower().contains(word):
					problems.append(tag + ": %s never says \"%s\"" % [str(line.get("commander", "")), word])
		for slot: Variant in slots:
			if not used.has(slot):
				problems.append(tag + ": slot %s is declared but not used" % str(slot))
		# the filled sentences too (a map's place name is a slot value): every piece the voice render builds
		for said: Dictionary in VoiceAudio.said_pieces(line):
			for word: String in CommanderCast.NEVER_SAYS.get(line.get("commander", ""), []):
				if said.text.to_lower().contains(word):
					problems.append(tag + ": %s never says \"%s\", filled: %s" % [str(line.get("commander", "")), word, said.text])
	return problems

## The moments a commander has no line for, as "commander/moment" ([] = every commander covers every moment)
static func missing_moments(lines: Array) -> Array:
	var have := {}
	for line: Dictionary in lines:
		have["%s/%s" % [line.get("commander", ""), line.get("moment", "")]] = true
	var out: Array = []
	for who: String in CommanderCast.ids():
		for moment: String in MOMENTS:
			if not have.has("%s/%s" % [who, moment]):
				out.append("%s/%s" % [who, moment])
	return out

## A text with its slots filled from clean facts, as `commander` says them; "" when a slot has no clean fact
static func render(text: String, facts: Dictionary, commander: String = "") -> String:
	var clean := CommanderFacts.clean(facts)
	for slot: String in slots_in(text):
		if not clean.has(slot):
			return ""
	return fill_slots(text, clean, commander)

## A text with these values in its slots, each as `commander` says it (CommanderCast.spoken); a slot with no value stays
static func fill_slots(text: String, values: Dictionary, commander: String = "") -> String:
	var out := text
	for slot: String in slots_in(text):
		var at := out.find("{%s}" % slot)
		if at < 0 or not values.has(slot):
			continue
		var head := out.left(at).strip_edges()
		var said := CommanderCast.spoken(commander, values[slot], head == "" or head.right(1) in [".", "!", "?"])
		out = out.left(at) + said + out.substr(at + slot.length() + 2)
	return out

## A line ready to say: {id, commander, moment, slots: {slot: clean value}, text, plain}; {} when a slot has no
## clean fact (the line is not said)
static func fill(line: Dictionary, facts: Dictionary) -> Dictionary:
	var clean := CommanderFacts.clean(facts)
	var values := {}
	for slot: Variant in line.get("slots", []):
		if not clean.has(slot):
			return {}
		values[slot] = clean[slot]
	var text := render(str(line.get("text", "")), values, str(line.get("commander", "")))
	var plain := render(str(line.get("plain", "")), values, str(line.get("commander", "")))
	if text == "" or plain == "":
		return {}
	return {"id": str(line.id), "commander": str(line.commander), "moment": str(line.moment), "slots": values, "text": text, "plain": plain}

## One line for a commander's moment, filled: among the lines whose slots all have clean facts, a different one
## from `last_id` where there is a choice, drawn with the voice's own RNG (never the match's). {} when none fits.
static func pick(lines: Array, commander: String, moment: String, facts: Dictionary, rng: RandomNumberGenerator, last_id: String = "") -> Dictionary:
	var fits: Array = []
	for line: Dictionary in lines:
		if line.get("commander") == commander and line.get("moment") == moment:
			var filled := fill(line, facts)
			if not filled.is_empty():
				fits.append(filled)
	if fits.size() > 1:
		fits = fits.filter(func(f: Dictionary) -> bool: return f.id != last_id)
	if fits.is_empty():
		return {}
	return fits[rng.randi_range(0, fits.size() - 1)]

## The bank line with this id, or {}
static func find(lines: Array, id: String) -> Dictionary:
	for line: Dictionary in lines:
		if line.get("id") == id:
			return line
	return {}

## How long a text takes to read at READING_CPS (MIN_SHOW_S at least)
static func reading_seconds(text: String) -> float:
	return maxf(MIN_SHOW_S, text.length() / READING_CPS)

## How long a subtitle stays up: its reading time, and never shorter than its voice + 0.3 s (feature voices)
static func hold_seconds(text: String, audio_s: float) -> float:
	return maxf(reading_seconds(text), audio_s + 0.3)
