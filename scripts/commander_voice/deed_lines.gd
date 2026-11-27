class_name DeedLines
extends RefCounted
# The player's own deeds, as the commander sees them (feature deeds; showpiece pillar 1; rubric C1, C2). The table of the
# 20 deeds the game can read from its own signals (DeedWatch), each with its word inside a line (a value of the closed
# fact `deed`) and its weight; the ladder; and which bank lines fit a deed at a rung.
#   A deed line is a bank line with `step` 1-4. Its moment is `deed_<id>` (a line of that deed alone) or ANY (a frame:
#   it names the deed through the {deed} slot, so it fits every deed). Step 4 is the composure-loss set; past it the
#   commander has quit that deed for the match, in character: silence.
#   The feud (FEUD): after a big deed the two commanders heckle each other by name. A gloat is the player's own
#   commander; a grumble is the enemy's, and it never names the player (feud_problems): a player is never mocked.
# Deed moments are NOT in CommanderLines.MOMENTS: the starter bank covers every moment there, and it has no deed line.

const STEPS: int = 4
## The least time between two deed lines of one commander; a heavier deed than the last one may speak inside it
const DEED_GAP_S: float = 6.0
const PREFIX := "deed_"
const ANY := "deed_any"
const FEUD_GLOAT := "feud_gloat"
const FEUD_GRUMBLE := "feud_grumble"
## How often a feud line may come (as a row of CommanderLines.MOMENTS)
const FEUD_RULE := {"group": "feud", "cooldown": 40.0, "quiet": true}
## The longest values of the long slots, in characters (the validator fills a line with them): the longest callsign
## ("Friendly Lighthouse") and the count ceilings; the deed word is measured from the fact list
const LONGEST := {"who": 19, "count": 2, "metres": 3}

## id -> {word: a value of CommanderFacts.DEED_WORDS, weight: 1 a common deed, 2 a good one, 3 a rare one}.
## DeedWatch reads the deed off the game's signals; one kill gives one deed, the first of KILL_ORDER that fits.
const DEEDS := {
	"first_blood": {"word": "the first hat", "weight": 2},
	"kill_close": {"word": "a close one", "weight": 1},
	"kill_long": {"word": "a long shot", "weight": 1},
	"kill_head": {"word": "a hat shot", "weight": 1},
	"kill_double": {"word": "a double", "weight": 2},
	"kill_triple": {"word": "a triple", "weight": 3},
	"kill_streak": {"word": "a streak", "weight": 3},
	"kill_keg": {"word": "a keg shot", "weight": 2},
	"kill_clutch": {"word": "a last-gasp win", "weight": 2},
	"kill_revenge": {"word": "a payback", "weight": 2},
	"kill_air": {"word": "a mid-air shot", "weight": 2},
	"shutdown": {"word": "a shutdown", "weight": 2},
	"flag_solo": {"word": "a flag taken alone", "weight": 3},
	"flag_team": {"word": "a flag taken", "weight": 1},
	"flag_defend": {"word": "a flag defended", "weight": 2},
	"flag_save": {"word": "a flag saved", "weight": 3},
	"bandage": {"word": "a quick bandage", "weight": 1},
	"tool": {"word": "a tool trick", "weight": 1},
	"cart_wreck": {"word": "a cart wrecked", "weight": 3},
	"silly_death": {"word": "a silly exit", "weight": 1},
}
const KILL_ORDER: Array[String] = ["kill_triple", "kill_double", "shutdown", "flag_save", "kill_streak", "first_blood", "kill_revenge",
	"kill_keg", "kill_long", "kill_head", "kill_air", "kill_clutch", "flag_defend", "kill_close"]

## The deeds from the biggest to the smallest: when two compete for one line, the earlier one gets it
const RANK: Array[String] = ["kill_triple", "flag_solo", "cart_wreck", "flag_save", "kill_streak", "shutdown", "first_blood", "kill_double",
	"kill_clutch", "kill_revenge", "kill_keg", "kill_air", "flag_defend", "kill_long", "kill_head", "flag_team", "tool", "bandage", "kill_close",
	"silly_death"]
## The big deeds: they always get their line, as does every top step of a ladder (2026-11-25)
const ALWAYS: Array[String] = ["kill_triple", "flag_solo", "first_blood"]
## A deed that is never mocked (a silly exit: the commander takes the blame): only lines written for it, no {deed}
## frame, and no feud after it
const GENTLE: Array[String] = ["silly_death"]
## The deed budget of one match for one player (main: about 8-12 lines; the commander is not a ticker). BUDGET_START
## lines are free at the start and one more is earned every BUDGET_EVERY_S, so the budget cannot be spent in the first
## minute. From the last BUDGET_LOW lines on only a deed of weight 2 or more gets one.
const BUDGET: int = 10
const BUDGET_START: int = 2
const BUDGET_EVERY_S: float = 30.0
const BUDGET_LOW: int = 3
## Quiet chatter is held back this long after a deed line: the deed line takes its place (it does not add talk)
const HUSH_S: float = 14.0
## The feud line comes this long after a big deed's line
const FEUD_AFTER_S: float = 6.0
## Feud lines a match (agent 6, 2026-11-25: C3b, a deed line is not a repeat; the gloat and the grumble take turns
## across the matches, so 6 lines each last 12 matches)
const FEUD_A_MATCH: int = 1

static var _longest_deed: int = 0

## The place of a deed in RANK (0 = the biggest; an unknown deed is last)
static func rank(deed: String) -> int:
	var at := RANK.find(deed)
	return at if at >= 0 else RANK.size()

## True for a deed that always gets its line: a big deed, or the top step of any ladder
static func is_big(deed: String, step: int) -> bool:
	return step >= STEPS or ALWAYS.has(deed)

## Tests: a flat deed budget for the matches booted from now on (-1 = BUDGET with its start and its ramp). The busy-card
## check's negative control runs it at 99 (deeds unlimited) to show the bar fails when deed lines add talk.
static var budget_override: int = -1

## The budget: may a deed at ladder `step` get a line now, when `said` deed lines were said in this match so far?
static func admits(said: int, deed: String, step: int, now: float) -> bool:
	if step <= 0 or not DEEDS.has(deed):
		return false
	if is_big(deed, step):
		return true
	if budget_override >= 0:
		return said < budget_override
	if said >= mini(BUDGET, BUDGET_START + int(now / BUDGET_EVERY_S)):
		return false
	return weight(deed) >= 2 or BUDGET - said > BUDGET_LOW

static func moment(deed: String) -> String:
	return PREFIX + deed

## The deed of a deed moment ("" for a frame or any other moment)
static func deed_of(a_moment: String) -> String:
	var deed := a_moment.trim_prefix(PREFIX)
	return deed if a_moment.begins_with(PREFIX) and DEEDS.has(deed) else ""

## True for a moment whose lines carry a ladder step
static func is_deed_moment(a_moment: String) -> bool:
	return a_moment == ANY or deed_of(a_moment) != ""

## True for every moment this file adds to the bank: a deed, the frames, the feud
static func is_moment(a_moment: String) -> bool:
	return is_deed_moment(a_moment) or a_moment in [FEUD_GLOAT, FEUD_GRUMBLE]

static func word(deed: String) -> String:
	return str(DEEDS[deed].word) if DEEDS.has(deed) else ""

static func weight(deed: String) -> int:
	return int(DEEDS[deed].weight) if DEEDS.has(deed) else 0

## The bank lines `commander` may say for `deed` at ladder `step`: the deed's own lines first, then the frames
static func lines_for(lines: Array, commander: String, deed: String, step: int) -> Array:
	var own: Array = []
	var frames: Array = []
	if not DEEDS.has(deed):
		return own
	var mine := moment(deed)
	for line: Dictionary in lines:
		if line.get("commander") != commander or int(line.get("step", 0)) != step:
			continue
		if line.get("moment") == mine:
			own.append(line)
		elif line.get("moment") == ANY and not GENTLE.has(deed):
			frames.append(line)
	return own + frames

## The ladder: counts this deed in `counts` (deed -> times this match) and returns its rung, 1 to STEPS; 0 past the
## top (the commander has quit this deed for the match)
static func step_for(counts: Dictionary, deed: String) -> int:
	counts[deed] = int(counts.get(deed, 0)) + 1
	return int(counts[deed]) if int(counts[deed]) <= STEPS else 0

## The rung the next line of this deed takes, without counting it (`counts`: deed -> lines said this match)
static func next_step(counts: Dictionary, deed: String) -> int:
	var step := int(counts.get(deed, 0)) + 1
	return step if step <= STEPS else 0

## A text's length with its long slots at their longest values (the callsign, the deed word, the counts)
static func longest_fill(text: String) -> int:
	if _longest_deed == 0:
		for value: String in CommanderFacts.DEED_WORDS:
			_longest_deed = maxi(_longest_deed, value.length())
	var out := text.length()
	for slot: String in CommanderLines.slots_in(text):
		var longest: int = _longest_deed if slot == "deed" else int(LONGEST.get(slot, 0))
		if longest > 0:
			out += longest - (slot.length() + 2)
	return out

## Every problem of the deed table and the feud lines ([] = fine): each deed's word is on the fact list; a feud line
## names the other commander; a grumble (the enemy commander's) never names the player; no feud line has a step
static func feud_problems(lines: Array) -> Array:
	var problems: Array = []
	for deed: String in DEEDS:
		if not CommanderFacts.DEED_WORDS.has(word(deed)):
			problems.append("deed %s: its word is not on the fact list" % deed)
	for line: Dictionary in lines:
		var at := str(line.get("moment", ""))
		if not at in [FEUD_GLOAT, FEUD_GRUMBLE]:
			continue
		var speaker := str(line.get("commander", ""))
		for other: String in CommanderCast.ids():
			if other != speaker and not str(line.get("text", "")).contains(CommanderCast.display_name(other).get_slice(" ", 1)):
				problems.append("%s: a feud line names the other commander" % str(line.get("id", "")))
		if at == FEUD_GRUMBLE and (line.get("slots", []) as Array).has("who"):
			problems.append("%s: the enemy commander never names the player" % str(line.get("id", "")))
	return problems
