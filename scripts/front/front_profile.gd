class_name FrontProfile
extends RefCounted
# What the device remembers about the player's first session (GAME_DESIGN 11): how many matches, how the beginner
# room went, and whether the graduation line has been said. Functional storage for the game itself (like
# settings.cfg): no id, nothing sent anywhere, so it needs no statistics consent.
#
#   graduation: after the first win in the beginner room, or after its second match, whichever comes first
#   callsign (feature party, D5): the device's 3 generated names and which one the player wears. The file holds a seed
#     and an index only, never a name: an edited file still gives a name PlayerNames made

const SECTION: String = "front"
const GRADUATE_AFTER_MATCHES: int = 2

## The file; "" keeps the profile in memory only (the test suites)
static var path: String = "user://front.cfg"
static var _current: FrontProfile = null

var matches: int = 0 ## finished matches of any kind
var beginner_matches: int = 0
var beginner_wins: int = 0
var graduated: bool = false
var graduation_said: bool = false
var callsign_seed: int = 0 ## drawn once for the device (0 = not yet); its 3 names are PlayerNames.options(seed)
var callsign_pick: int = 0 ## which of the 3 the player wears
const KEYS: Array[String] = ["matches", "beginner_matches", "beginner_wins", "graduated", "graduation_said", "callsign_seed", "callsign_pick"]

## The player's profile (read from disk the first time)
static func current() -> FrontProfile:
	if _current == null:
		if GameSettings.config_path == "":
			path = "" # a test run (test_case.gd): the player's own file is never read or written
		_current = FrontProfile.new()
		_current._load()
	return _current

## A fresh profile that never touches the disk (tests)
static func use_memory() -> void:
	path = ""
	_current = FrontProfile.new()

## The 3 callsigns this device offers (the seed is drawn and saved the first time)
func callsign_options() -> PackedStringArray:
	if callsign_seed == 0:
		callsign_seed = PlayerNames.new_callsign_seed()
		save()
	return PlayerNames.options(callsign_seed)

## The callsign the player wears: the pick, or the first of the 3 until they pick
func callsign() -> String:
	return callsign_options()[clampi(callsign_pick, 0, PlayerNames.OPTION_COUNT - 1)]

## The player picks option `index` (0-2); anything else changes nothing
func pick_callsign(index: int) -> void:
	if index < 0 or index >= PlayerNames.OPTION_COUNT or index == callsign_pick:
		return
	callsign_pick = index
	save()

func needs_beginner_room() -> bool:
	return not graduated

## A match ended. Returns true when this match graduates the player (the line is said by the caller, once).
func record(beginner: bool, won: bool) -> bool:
	matches += 1
	var graduates := false
	if beginner and not graduated:
		beginner_matches += 1
		beginner_wins += 1 if won else 0
		graduates = won or beginner_matches >= GRADUATE_AFTER_MATCHES
		graduated = graduates
	save()
	return graduates

func save() -> void:
	if path == "":
		return
	var config := ConfigFile.new()
	for key in KEYS:
		config.set_value(SECTION, key, get(key))
	config.save(path)

func _load() -> void:
	if path == "":
		return
	var config := ConfigFile.new()
	if config.load(path) != OK:
		return
	for key in KEYS:
		var value: Variant = config.get_value(SECTION, key, get(key))
		if typeof(value) == typeof(get(key)): # an edited file: a value of another type is dropped
			set(key, value)
