class_name CommanderMemory
extends RefCounted
# What the commanders remember of this device's crew across matches (GAME_DESIGN 1.2: "remembers you" stays light,
# held on the device): how many matches the crew has played, its route (the flag it took first, in its last match
# that took one) and how its last match ended. Always kept for the session (static). Written to the device ONLY
# while the player has said "Yes" to the consent question (FeelSettings.statistics_consent); before that, and after
# a later "No", nothing is written and an old file is removed. A file that is read back passes the fact list
# (CommanderFacts.clean): a planted value is dropped.
# The file sits next to the settings file (GameSettings.config_path); where that path is empty (the test suites),
# there is no file at all.

const FILE_NAME := "commander_memory.cfg"
const SECTION := "memory"
const KEYS: Array[String] = ["matches", "last_route", "last_result"]

## {matches, last_route, last_result}: clean facts only
static var session: Dictionary = {}
## Writes to the device since the last reset (the checks read it)
static var device_writes: int = 0

## Where the memory lives on the device ("" = nowhere)
static func path() -> String:
	if GameSettings.config_path == "":
		return ""
	return GameSettings.config_path.get_base_dir().path_join(FILE_NAME)

## True while the device may keep it: the player said "Yes"
static func allowed() -> bool:
	return FeelSettings.statistics_consent == FeelSettings.CONSENT_YES

## Reads the device's memory into the session (after a "Yes" only); without a "Yes" an old file is removed
static func load_device() -> void:
	var at := path()
	if at == "" or not FileAccess.file_exists(at):
		return
	if not allowed():
		DirAccess.remove_absolute(at)
		return
	var config := ConfigFile.new()
	if config.load(at) != OK:
		return
	var read := {}
	for key in KEYS:
		read[key] = config.get_value(SECTION, key, null)
	var clean := CommanderFacts.clean(read)
	for key: String in clean:
		session[key] = clean[key]

## The facts a commander may use from memory ({} when this crew has played no match yet)
static func facts() -> Dictionary:
	return CommanderFacts.clean(session) if int(session.get("matches", 0)) > 0 else {}

## A match of this device's crew has ended: `route` the place name of the flag it took first ("" for none)
static func remember(route: String, won: bool) -> void:
	session["matches"] = mini(int(session.get("matches", 0)) + 1, int(CommanderFacts.FACTS.matches.max))
	session["last_result"] = "won" if won else "lost"
	if CommanderFacts.valid("last_route", route): # a match where the crew took no flag keeps the route before it
		session["last_route"] = route
	_store()

static func _store() -> void:
	var at := path()
	if at == "":
		return
	if not allowed():
		if FileAccess.file_exists(at):
			DirAccess.remove_absolute(at)
		return
	var config := ConfigFile.new()
	for key: String in CommanderFacts.clean(session):
		config.set_value(SECTION, key, session[key])
	if config.save(at) == OK:
		device_writes += 1

## A new session (the checks use it; nothing in the game calls it)
static func reset() -> void:
	session = {}
	device_writes = 0
