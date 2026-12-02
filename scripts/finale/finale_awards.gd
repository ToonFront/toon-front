class_name FinaleAwards
extends RefCounted
# Lane finale (2026-11-28, item 6): one award line per player at the end of a match. Each kind goes to one player and
# each player gets one line, so a human never gets more than one. A bot's line carries the bot tag (BotTag, B12).
# The kinds read only what the match already counts (GameManager.Score and the kill order), so no new event is sent.
# The line is plain text (`line`), the form the share card can show under the player's name.

## [id, title, what the number counts]; the order is the order they are given in
const KINDS: Array = [
	["top_gun", "Top Gun", "kills"],
	["flag_hog", "Flag Hog", "flags taken"],
	["last_word", "Last Word", "the last kill"],
	["first_blood", "First Blood", "the first kill"],
	["bounce_back", "Bounce-Back Kid", "times back on their feet"],
	["iron_hide", "Iron Hide", "falls"],
]
## Everyone left over gets this one
const STEADY := ["steady_hand", "Steady Hand", "kept their crew going"]

## One award a player: [{kind, title, who, team, bot, human, value, line}], the given kinds first.
## `scores`: GameManager.scores (unit -> Score); `kills`: [[killer, victim], ...] in the order they fell.
static func give(scores: Dictionary, kills: Array) -> Array:
	var units: Array = scores.keys().filter(func(u: Object) -> bool: return is_instance_valid(u))
	units.sort_custom(func(a: BaseCharacter, b: BaseCharacter) -> bool: return a.character_name < b.character_name)
	var out: Array = []
	var taken := {}
	var last_killer: Object = null
	var first_killer: Object = null
	for k: Array in kills:
		var who: Object = k[0]
		if is_instance_valid(who) and who != k[1]:
			last_killer = who
			if first_killer == null:
				first_killer = who
	for kind: Array in KINDS:
		var best: BaseCharacter = null
		var best_value := 0
		for u: BaseCharacter in units:
			if taken.has(u):
				continue
			var s: GameManager.Score = scores[u]
			var v := 0
			match kind[0]:
				"top_gun": v = s.kills
				"flag_hog": v = s.flags
				"last_word": v = 1 if u == last_killer else 0
				"first_blood": v = 1 if u == first_killer else 0
				"bounce_back": v = s.deaths
				"iron_hide": v = (1000 - s.deaths) if s.kills > 0 else 0
			if v > best_value:
				best = u
				best_value = v
		if best:
			taken[best] = true
			var shown := best_value if kind[0] != "iron_hide" else 1000 - best_value
			out.append(_award(best, kind, shown))
	for u: BaseCharacter in units:
		if not taken.has(u):
			out.append(_award(u, STEADY, 0))
	return out

## The card's award line from closed facts: "Top Gun: Bright Raft 79  [BOT]  -  7 kills" ("" for an unknown kind)
static func card_line(kind_id: String, count: int, shown_name: String, bot: bool) -> String:
	for kind: Array in KINDS + [STEADY]:
		if kind[0] == kind_id:
			return "%s: %s%s  -  %s" % [kind[1], shown_name, ("  [%s]" % BotTag.TEXT) if bot else "", _what(kind, count)]
	return ""

static func _what(kind: Array, value: int) -> String:
	match kind[0]:
		"last_word", "first_blood", "steady_hand": return str(kind[2])
		"iron_hide": return "only %d %s" % [value, kind[2]]
	return "%d %s" % [value, kind[2]]

static func _award(u: BaseCharacter, kind: Array, value: int) -> Dictionary:
	var bot := BotTag.is_bot(u)
	var what := _what(kind, value)
	var line := "%s: %s%s - %s" % [kind[1], u.character_name, ("  [%s]" % BotTag.TEXT) if bot else "", what]
	return {"kind": kind[0], "title": kind[1], "who": u.character_name, "team": int(u.team), "bot": bot, "human": not bot,
		"value": value, "line": line}
