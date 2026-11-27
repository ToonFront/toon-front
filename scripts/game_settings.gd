class_name GameSettings
extends RefCounted
# The player's preferences: mouse sensitivity, master volume, enemy difficulty. Kept in user://settings.cfg and
# changed from the pause menu. Static, so any script reads GameSettings.sensitivity_scale without a node path.

const DEFAULT_PATH := "user://settings.cfg"
const SECTION := "settings"
const SENSITIVITY_RANGE := Vector2(0.25, 3.0)
const DIFFICULTY_PATHS := {
	"easy": "res://data/bots/easy.tres",
	"normal": "res://data/bots/normal.tres",
	"touch": "res://data/bots/touch.tres", # D21: the bots of a public touch room (InputPool.TOUCH_ROOM_TIER); not in the pause menu
	"hard": "res://data/bots/hard.tres",
}

## Where the settings are stored. Empty = memory only (the test suites, so a run never reads or writes the
## player's real file).
static var config_path: String = DEFAULT_PATH
## Multiplies Player.mouse_sensitivity
static var sensitivity_scale: float = 1.0
## Linear 0..1 on the Master bus
static var master_volume: float = 0.8
## A key of DIFFICULTY_PATHS: the enemy team's bots
static var difficulty: String = "normal"
## The map a game starts on (an id of MapRegistry; empty = the first of the rotation). The command line wins.
static var map_id: String = ""

static func load_from_disk() -> void:
	if config_path == "":
		return
	var config := ConfigFile.new()
	if config.load(config_path) != OK:
		return
	set_sensitivity(config.get_value(SECTION, "sensitivity_scale", sensitivity_scale))
	set_master_volume(config.get_value(SECTION, "master_volume", master_volume))
	set_difficulty(config.get_value(SECTION, "difficulty", difficulty))
	map_id = str(config.get_value(SECTION, "map_id", map_id))

static func save() -> void:
	if config_path == "":
		return
	var config := ConfigFile.new()
	config.load(config_path) # keep the file's other sections (FeelSettings keeps the minimap and privacy there)
	config.set_value(SECTION, "sensitivity_scale", sensitivity_scale)
	config.set_value(SECTION, "master_volume", master_volume)
	config.set_value(SECTION, "difficulty", difficulty)
	config.set_value(SECTION, "map_id", map_id)
	config.save(config_path)

static func set_sensitivity(value: float) -> void:
	sensitivity_scale = clampf(value, SENSITIVITY_RANGE.x, SENSITIVITY_RANGE.y)

static func set_master_volume(value: float) -> void:
	master_volume = clampf(value, 0.0, 1.0)
	apply_audio()

static func set_difficulty(value: String) -> void:
	if DIFFICULTY_PATHS.has(value):
		difficulty = value

## Pushes the volume to the audio server
static func apply_audio() -> void:
	AudioServer.set_bus_mute(0, master_volume <= 0.001)
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(master_volume, 0.001)))

static func enemy_difficulty() -> BotDifficulty:
	return load(DIFFICULTY_PATHS[difficulty]) as BotDifficulty
