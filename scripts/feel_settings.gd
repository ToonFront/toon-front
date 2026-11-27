class_name FeelSettings
extends RefCounted
# The player's choices that came with the feel pass: the corner minimap, and whether anonymous play statistics may
# be sent. They live in the same file as GameSettings (GameSettings.config_path), in sections of their own, and
# memory-only where that path is empty (the test suites).
# Privacy: the statistics answer is kept so the question is asked once. The anonymous id exists only after a yes;
# a no (or a later change to no) removes it from the file.

const SECTION_VIEW := "view"
const SECTION_PRIVACY := "privacy"
const CONSENT_UNASKED := ""
const CONSENT_YES := "yes"
const CONSENT_NO := "no"

static var minimap_enabled: bool = true
## CONSENT_UNASKED, CONSENT_YES or CONSENT_NO
static var statistics_consent: String = CONSENT_UNASKED
## A random id for the statistics: made on a yes, never before, and dropped on a no
static var anonymous_id: String = ""

static func load_from_disk() -> void:
	var config := ConfigFile.new()
	if GameSettings.config_path == "" or config.load(GameSettings.config_path) != OK:
		return
	minimap_enabled = bool(config.get_value(SECTION_VIEW, "minimap", minimap_enabled))
	var answer := str(config.get_value(SECTION_PRIVACY, "statistics", CONSENT_UNASKED))
	statistics_consent = answer if answer in [CONSENT_YES, CONSENT_NO] else CONSENT_UNASKED
	anonymous_id = str(config.get_value(SECTION_PRIVACY, "anonymous_id", "")) if statistics_consent == CONSENT_YES else ""

## Writes these sections into the settings file and leaves every other section in it as it was
static func save() -> void:
	if GameSettings.config_path == "":
		return
	var config := ConfigFile.new()
	config.load(GameSettings.config_path) # a missing file is fine: it is made
	config.set_value(SECTION_VIEW, "minimap", minimap_enabled)
	if statistics_consent == CONSENT_UNASKED:
		if config.has_section(SECTION_PRIVACY):
			config.erase_section(SECTION_PRIVACY)
	else:
		config.set_value(SECTION_PRIVACY, "statistics", statistics_consent)
		if anonymous_id != "":
			config.set_value(SECTION_PRIVACY, "anonymous_id", anonymous_id)
		elif config.has_section_key(SECTION_PRIVACY, "anonymous_id"):
			config.erase_section_key(SECTION_PRIVACY, "anonymous_id")
	config.save(GameSettings.config_path)

## The player's answer to the statistics question. A yes makes the anonymous id (if there is none yet), a no drops
## it. Saved at once.
static func set_statistics(allowed: bool) -> void:
	statistics_consent = CONSENT_YES if allowed else CONSENT_NO
	if allowed and anonymous_id == "":
		anonymous_id = Crypto.new().generate_random_bytes(16).hex_encode()
	elif not allowed:
		anonymous_id = ""
	save()

static func set_minimap(shown: bool) -> void:
	minimap_enabled = shown
	save()

## Back to a first launch (the checks use it; nothing in the game calls it)
static func reset() -> void:
	minimap_enabled = true
	statistics_consent = CONSENT_UNASKED
	anonymous_id = ""
