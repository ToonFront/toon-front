class_name DeviceCounters
extends RefCounted
# What the device counts so the statistics show return rates with no long-lived id (GAME_DESIGN.md 16.2): the day of
# its first match, the last day it played, its launches and its matches; also the day the statistics id was made
# (TelemetryService renews the id after ID_MAX_DAYS) and the device's arm of the commander test (GAME_DESIGN.md 1.4,
# Test 1). They live in a file of their own beside the settings (path_for), made at the first event after a yes,
# never before, and deleted at a no.
# match_start carries what they say about that match (begin_match), as fixed words and small numbers:
#   day_n             days since the device's first match: "0".."7", then "8_13", "14_29", "30_up"
#   first_of_day      the device's first match on this UTC day
#   new_device        the device's first match ever
#   first_return      the first match on a day 1-7 after the first day (once a device: "came back within a week")
#   session_match     the match's number in this launch (1.., capped); first_session: the device's first launch
#   lifetime_matches  matches so far, as a bucket
#   arm               "a" or "b", drawn once a device, half and half: Test 1's arms (a: commander lines on, b: off)
# What follows from them alone (the formulas: tests/lib/fun_numbers.gd and docs/PLAYTEST.md):
#   day-1 return of the devices new on day D = (first_of_day, day_n "1") on day D+1 / new_device on day D
#   day-7 return: the same with "7" on day D+7; back within a week: first_return / new_device
#   second-match rate (F1) = (first_session, session_match 2) / (first_session, session_match 1)
#   matches per session = match_start / match_start with session_match 1
# Counts start at the yes: a device that said yes in its fifth launch counts that launch as its first.

const SECTION := "counts"
const ARMS: Array[String] = ["a", "b"]

## The file ("" = memory only, as in the test suites)
var path: String = ""
## UTC day number of the first match (-1: none yet)
var first_day: int = -1
## UTC day number of the last match
var last_day: int = -1
## A match started on a day 1-7 after the first
var returned: bool = false
var sessions: int = 0
var matches: int = 0
## Matches started in this launch
var session_matches: int = 0
## UTC day number the statistics id was made (-1: unknown, so it is renewed)
var id_day: int = -1
## The device's arm of the commander test ("" until the first launch with statistics on)
var arm: String = ""

func _init(file_path: String = "") -> void:
	path = file_path
	var file := ConfigFile.new()
	if path == "" or file.load(path) != OK:
		return
	first_day = int(file.get_value(SECTION, "first_day", -1))
	last_day = int(file.get_value(SECTION, "last_day", -1))
	returned = bool(file.get_value(SECTION, "returned", false))
	sessions = int(file.get_value(SECTION, "sessions", 0))
	matches = int(file.get_value(SECTION, "matches", 0))
	id_day = int(file.get_value(SECTION, "id_day", -1))
	var drawn := str(file.get_value(SECTION, "arm", ""))
	arm = drawn if drawn in ARMS else ""

## The counts' file for a settings file: user://settings.cfg -> user://settings_statistics.cfg ("" stays "")
static func path_for(settings_path: String) -> String:
	return "" if settings_path == "" else settings_path.get_basename() + "_statistics.cfg"

## Deletes the counts' file (a no)
static func erase(file_path: String) -> void:
	if file_path != "" and FileAccess.file_exists(file_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(file_path))

## A launch with statistics on starts. The arm is drawn once, from the system's random source (the seeded game RNG
## stays untouched: a draw from it would change every match after it)
func begin_session() -> void:
	sessions += 1
	session_matches = 0
	if arm == "":
		arm = ARMS[Crypto.new().generate_random_bytes(1)[0] % ARMS.size()]
	_save()

## True in the device's first launch (with statistics on)
func first_session() -> bool:
	return sessions == 1

## A match starts on UTC day `day`: counts it and returns what match_start says about it
func begin_match(day: int) -> Dictionary:
	if first_day < 0:
		first_day = day
	var day_n := maxi(0, day - first_day)
	var first_of_day := day != last_day
	var first_return := first_of_day and day_n >= 1 and day_n <= 7 and not returned
	returned = returned or first_return
	matches += 1
	session_matches += 1
	last_day = day
	_save()
	return {"day_n": StatSchema.bucket(day_n, StatSchema.DAY_N), "first_of_day": first_of_day, "new_device": matches == 1,
		"first_return": first_return, "session_match": mini(session_matches, StatSchema.SESSION_MATCH_CAP),
		"first_session": first_session(), "lifetime_matches": StatSchema.bucket(matches, StatSchema.LIFETIME_MATCHES), "arm": arm}

## Remembers the day a new statistics id was made
func id_made(day: int) -> void:
	id_day = day
	_save()

func _save() -> void:
	if path == "":
		return
	var file := ConfigFile.new()
	for field: String in ["first_day", "last_day", "returned", "sessions", "matches", "id_day", "arm"]:
		file.set_value(SECTION, field, get(field))
	file.save(path)
