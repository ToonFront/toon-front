class_name LineMemory
extends RefCounted
# Which commander lines this device has heard, so the picker does not say one again (feature deeds; rubric C3: under
# 10 % repeats over 10 matches). It holds bank ids only, each with the number of the match it was said in; a line is
# free again once it is WINDOW matches old. Always kept for the session (static). Written to the device ONLY while the
# player has said "Yes" to the consent question, like CommanderMemory: before that, and after a later "No", nothing is
# written and an old file is removed. A file that is read back keeps only ids the bank holds: a planted id is dropped.
# The file sits next to the settings file; where that path is empty (the test suites) there is no file at all.
# The deed lines are picked on the player's own device, offline and online, so this memory is always the device's.
# A match server picks the chatter for its clients with the same code: there the memory is the server's session only
# (no "Yes" on a server, so no file).

const FILE_NAME := "commander_lines.cfg"
const SECTION := "said"
## A line said this many matches ago may be said again
const WINDOW: int = 10
## When no fresh line fits, the picker may take the line heard longest ago, but never one heard in the last
## AGAIN_AFTER matches (2026-11-25); then the commander says nothing
const AGAIN_AFTER: int = 3

## bank id -> the match it was last said in
static var said: Dictionary = {}
static var match_no: int = 0
## Writes to the device since the last reset (the checks read it)
static var device_writes: int = 0
static var _bank_ids: Dictionary = {}

static func path() -> String:
	if GameSettings.config_path == "":
		return ""
	return GameSettings.config_path.get_base_dir().path_join(FILE_NAME)

static func allowed() -> bool:
	return FeelSettings.statistics_consent == FeelSettings.CONSENT_YES

static func _is_bank_id(id: Variant) -> bool:
	if _bank_ids.is_empty():
		for line: Dictionary in CommanderBank.all_lines():
			_bank_ids[line.get("id", "")] = true
	return typeof(id) == TYPE_STRING and _bank_ids.has(id)

## True while the device remembers hearing this line
static func has(id: String) -> bool:
	return said.has(id)

## A line was said (bank ids only: anything else is dropped)
static func note(id: Variant) -> void:
	if _is_bank_id(id):
		said[id] = match_no

## A line was picked but never reached the card: it was not heard, so it is free again
static func forget(id: String) -> void:
	if int(said.get(id, -1)) == match_no:
		said.erase(id)

## How many matches ago the device heard this line (0 = in this match; WINDOW for a line it does not remember)
static func age(id: String) -> int:
	return match_no - int(said[id]) if said.has(id) else WINDOW

## The ids the device remembers
static func ids() -> Array:
	return said.keys()

## A match has ended (or the next begins): the lines WINDOW matches old are free again, and the device keeps the rest
static func next_match() -> void:
	match_no += 1
	for id: String in said.keys():
		if match_no - int(said[id]) >= WINDOW:
			said.erase(id)
	_store()

## Reads the device's memory into the session (after a "Yes" only); without a "Yes" an old file is removed
static func load_device() -> void:
	var at := path()
	if at == "" or not FileAccess.file_exists(at):
		return
	if not allowed():
		DirAccess.remove_absolute(at)
		return
	var config := ConfigFile.new()
	if config.load(at) != OK or not config.has_section(SECTION):
		return
	var newest := 0
	for id: String in config.get_section_keys(SECTION):
		var at_match: Variant = config.get_value(SECTION, id, null)
		if _is_bank_id(id) and typeof(at_match) == TYPE_INT and int(at_match) >= 0 and not said.has(id):
			said[id] = int(at_match)
			newest = maxi(newest, int(at_match))
	match_no = maxi(match_no, newest)

## Writes the memory to the device now (the match ended, or the game closes)
static func store() -> void:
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
	for id: String in said:
		config.set_value(SECTION, id, int(said[id]))
	if config.save(at) == OK:
		device_writes += 1

## A new session (the checks use it; nothing in the game calls it)
static func reset() -> void:
	said = {}
	match_no = 0
	device_writes = 0
