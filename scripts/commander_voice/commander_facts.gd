class_name CommanderFacts
extends RefCounted
# The fact list: the only things a commander line may say besides its own words (GAME_DESIGN 9.2 rule 4, D8). The
# server (or, offline, the same code on this device) reads them from the match: flags, counts, times, order names
# and what the device remembers. Every fact is closed: a count with a ceiling, or one value of a fixed list (the
# maps' own flag names, the order names, a result). Nothing a player typed fits any of them, so no player name can
# ever enter a line: a value that is not on its list is dropped before a line is filled (clean), and a line whose
# slot has no clean value is not said.

const COUNT := "count"
const FLAG := "flag" # a flag's place name, from the maps' data (MapRegistry)
const LETTER := "letter" # a flag's letter, from the maps' data
const WORD := "word" # one of `values`
const WHO := "who" # the player a deed line names: a generated callsign or a role (who_values), never anything typed

## What the commander's stance (ScriptedCommander.stance) is called in a line
const ORDER_WORDS: Array[String] = ["attack", "flank", "regroup", "guard"]
const RESULT_WORDS: Array[String] = ["won", "lost"]
## What each deed is called inside a line (feature deeds). DeedLines.DEEDS gives each deed its word; the list is closed.
## Nobody dies here: a beaten toon is "sent packing" and leaves its hat (GAME_DESIGN 4), so no word says "kill".
const DEED_WORDS: Array[String] = ["the first hat", "a close one", "a long shot", "a hat shot", "a double", "a triple",
	"a streak", "a keg shot", "a last-gasp win", "a payback", "a mid-air shot", "a shutdown", "a flag taken alone",
	"a flag taken", "a flag defended", "a flag saved", "a quick bandage", "a tool trick", "a cart wrecked", "a silly exit"]

const FACTS := {
	"flag": {"kind": FLAG}, # the flag a moment is about
	"flag_letter": {"kind": LETTER},
	"flags_held": {"kind": COUNT, "max": 9}, # flags the speaker's team holds
	"enemy_flags": {"kind": COUNT, "max": 9},
	"tickets": {"kind": COUNT, "max": 9999}, # the speaker's team's tickets
	"enemy_tickets": {"kind": COUNT, "max": 9999},
	"downed": {"kind": COUNT, "max": 16}, # the speaker's units down right now
	"minute": {"kind": COUNT, "max": 99}, # minutes into the match
	"order": {"kind": WORD, "values": ORDER_WORDS},
	# what the device remembers of its crew (CommanderMemory)
	"matches": {"kind": COUNT, "max": 9999},
	"last_route": {"kind": FLAG},
	"last_result": {"kind": WORD, "values": RESULT_WORDS},
	# the player's own deed (feature deeds; appended, so the wire index of every older fact stays)
	"who": {"kind": WHO}, # "Kind Buoy" (the generated callsign without its number) or "our Cook" (the role)
	"deed": {"kind": WORD, "values": DEED_WORDS},
	"count": {"kind": COUNT, "max": 99}, # kills in a row, kills at once
	"metres": {"kind": COUNT, "max": 999}, # the range of a kill
}

static var _flag_names: Array = []
static var _flag_letters: Array = []
static var _who: Array = []
static var _who_set: Dictionary = {}

static func keys() -> Array:
	return FACTS.keys()

static func kind_of(key: String) -> String:
	return str(FACTS[key].kind) if FACTS.has(key) else ""

## The closed list a fact's value comes from ([] for a count)
static func values_of(key: String) -> Array:
	match kind_of(key):
		FLAG:
			return flag_names()
		LETTER:
			return flag_letters()
		WORD:
			return FACTS[key].values
		WHO:
			return who_values()
	return []

## Every value the name slot may take: "our <role>" for each role first, then every callsign the name generator can
## make (adjective + noun of PlayerNames, through its filter, without the number). Nothing typed is on this list.
static func who_values() -> Array:
	if _who.is_empty():
		for role: RoleDef in Roles.all():
			if role and role.display_name != "":
				_who.append("our %s" % role.display_name)
		for adjective: String in PlayerNames.ADJECTIVES:
			for noun: String in PlayerNames.NOUNS:
				var callsign := "%s %s" % [adjective, noun]
				if PlayerNames.is_clean(callsign):
					_who.append(callsign)
		for value: String in _who:
			_who_set[value] = true
	return _who

## The name slot's value for a unit: its callsign when its name is a generated one, else its role, else ""
static func who_of(unit: Node) -> String:
	who_values()
	var parts := str(unit.get("character_name")).split(" ")
	if parts.size() == 3 and PlayerNames.is_generated(str(unit.get("character_name"))) and _who_set.has("%s %s" % [parts[0], parts[1]]):
		return "%s %s" % [parts[0], parts[1]]
	var role := Roles.of(unit)
	var as_role := "our %s" % role.display_name if role else ""
	return as_role if _who_set.has(as_role) else ""

## Every flag's place name on every map of the rotation
static func flag_names() -> Array:
	if _flag_names.is_empty():
		_read_maps()
	return _flag_names

static func flag_letters() -> Array:
	if _flag_letters.is_empty():
		_read_maps()
	return _flag_letters

static func _read_maps() -> void:
	for path: String in MapRegistry.ROTATION:
		var def := load(path) as MapDef
		if def == null:
			continue
		for flag: MapFlag in def.flags:
			if flag.name != "" and not _flag_names.has(flag.name):
				_flag_names.append(flag.name)
			if flag.short_name != "" and not _flag_letters.has(flag.short_name):
				_flag_letters.append(flag.short_name)

## True when `value` is a value fact `key` may take: a whole number in range for a count, else exactly one of its list
static func valid(key: String, value: Variant) -> bool:
	if not FACTS.has(key):
		return false
	if kind_of(key) == COUNT:
		return typeof(value) == TYPE_INT and int(value) >= 0 and int(value) <= int(FACTS[key].max)
	if kind_of(key) == WHO:
		who_values()
		return typeof(value) == TYPE_STRING and _who_set.has(value)
	return typeof(value) == TYPE_STRING and values_of(key).has(value)

## Only the facts that are on the list and valid; everything else is dropped
static func clean(facts: Dictionary) -> Dictionary:
	var out := {}
	for key: Variant in facts:
		if typeof(key) == TYPE_STRING and valid(key, facts[key]):
			out[key] = facts[key]
	return out
