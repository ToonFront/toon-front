class_name AccessSettings
extends RefCounted
# The player's accessibility choices (GAME_DESIGN 13.3). They live in the same file as GameSettings
# (GameSettings.config_path): section [access] for the choices, section [keys] for the bindings the player changed.
# Memory only where that path is empty (the test suites). Static, so any script reads them without a node path.
# This lane is the one place that adds player settings: other code reads these, it does not add its own.
#
#   key                       default     what it does, and who reads it
#   access/enemy_cue          true        a diamond over every enemy you can see (EnemyCue); false = the outline alone
#   access/colour_preset      "default"   the team colours on this screen: default, deuteranopia, protanopia,
#                                         tritanopia, high_contrast (TeamPalette)
#   access/aim_mode           "hold"      "hold" or "toggle": aim down sights (AccessInput.held)
#   access/scoreboard_mode    "hold"      the same for the scoreboard (Tab)
#   access/orders_mode        "hold"      the same for the order wheel (C): toggle = press to open, press to give
#   access/crouch_mode        "hold"      the same for crouch (X, scripts/moves)
#   access/reduced_motion     false       no camera shake, no hit roll (CameraRig, HitFlinch). On the web the
#                                         browser's prefers-reduced-motion is the default
#   access/shake_scale        1.0         0..1 "less shake": scales the camera shake and the hit roll
#   access/show_sounds        false       direction cues for enemy gunfire and footsteps near you (SoundCues)
#   access/volume_<bus>       1.0         0..1 on every bus but Master, by its lower-case name (world, weapons, ui,
#                                         ambience, and any bus added later). Master stays settings/master_volume
#   keys/<action>             (none)      a binding the player changed: "key:<physical keycode>" or "mouse:<button>"
#                                         (AccessInput.REMAPPABLE; "pause_alt" is the second pause key, P by default;
#                                         in a browser "pause" stays Esc)

const SECTION := "access"
const KEYS_SECTION := "keys"
const PRESETS: Array[String] = ["default", "deuteranopia", "protanopia", "tritanopia", "high_contrast"]
const MODES: Array[String] = ["hold", "toggle"]
## The held actions that may be a toggle instead, and the key that says which
const MODE_KEYS := {&"aim": "aim_mode", &"scoreboard": "scoreboard_mode", &"squad_orders": "orders_mode", &"crouch": "crouch_mode"}

static var enemy_cue: bool = true
static var colour_preset: String = "default"
## action -> "hold" or "toggle" (an action not in here is held)
static var modes: Dictionary = {}
static var reduced_motion: bool = false
static var shake_scale: float = 1.0
static var show_sounds: bool = false
## bus name -> 0..1 (a bus not in here is at 1.0)
static var bus_volumes: Dictionary = {}
## action -> "key:<code>" or "mouse:<button>": the bindings the player changed (an action not in here keeps the
## project's binding)
static var bindings: Dictionary = {}

# Each bus's own level in the mix (data/audio/bus_layout.tres), read once: a player's volume is on top of it
static var _design_db: Dictionary = {}

## A bus's own level in the mix, in dB, whatever the player's volume on it
static func design_db(bus: String) -> float:
	var index := AudioServer.get_bus_index(bus)
	return float(_design_db.get(bus, AudioServer.get_bus_volume_db(index) if index >= 0 else 0.0))

## Reads the file. A key the file does not have takes its default; with no file the values stay as they are.
static func load_from_disk() -> void:
	AccessInput.ensure_actions()
	if GameSettings.config_path == "":
		return
	var config := ConfigFile.new()
	if config.load(GameSettings.config_path) != OK:
		reduced_motion = reduced_motion or browser_prefers_reduced_motion()
		apply()
		return
	enemy_cue = bool(config.get_value(SECTION, "enemy_cue", true))
	set_colour_preset(str(config.get_value(SECTION, "colour_preset", "default")))
	modes.clear()
	for action: StringName in MODE_KEYS:
		set_mode(action, str(config.get_value(SECTION, MODE_KEYS[action], "hold")))
	reduced_motion = bool(config.get_value(SECTION, "reduced_motion", browser_prefers_reduced_motion()))
	set_shake_scale(float(config.get_value(SECTION, "shake_scale", 1.0)))
	show_sounds = bool(config.get_value(SECTION, "show_sounds", false))
	bus_volumes.clear()
	for bus in volume_buses():
		set_bus_volume(bus, float(config.get_value(SECTION, volume_key(bus), 1.0)))
	bindings.clear()
	if config.has_section(KEYS_SECTION):
		for action in config.get_section_keys(KEYS_SECTION):
			if AccessInput.event_from_text(str(config.get_value(KEYS_SECTION, action))) != null and InputMap.has_action(action):
				bindings[StringName(action)] = str(config.get_value(KEYS_SECTION, action))
	apply()

## Writes these two sections and leaves every other section in the file as it was
static func save() -> void:
	if GameSettings.config_path == "":
		return
	var config := ConfigFile.new()
	config.load(GameSettings.config_path) # a missing file is fine: it is made
	config.set_value(SECTION, "enemy_cue", enemy_cue)
	config.set_value(SECTION, "colour_preset", colour_preset)
	for action: StringName in MODE_KEYS:
		config.set_value(SECTION, MODE_KEYS[action], mode(action))
	config.set_value(SECTION, "reduced_motion", reduced_motion)
	config.set_value(SECTION, "shake_scale", shake_scale)
	config.set_value(SECTION, "show_sounds", show_sounds)
	for bus in volume_buses():
		config.set_value(SECTION, volume_key(bus), bus_volume(bus))
	if config.has_section(KEYS_SECTION):
		config.erase_section(KEYS_SECTION)
	for action: StringName in bindings:
		config.set_value(KEYS_SECTION, str(action), bindings[action])
	config.save(GameSettings.config_path)

## Back to the defaults (the checks use it; the panel's "Reset" calls it)
static func reset() -> void:
	enemy_cue = true
	colour_preset = "default"
	modes.clear()
	reduced_motion = false
	shake_scale = 1.0
	show_sounds = false
	bus_volumes.clear()
	bindings.clear()
	apply()

## Pushes what the engine holds itself: the key bindings and the bus volumes
static func apply() -> void:
	AccessInput.apply_bindings(bindings)
	apply_audio()

# ---- the values -------------------------------------------------------------------------

static func set_colour_preset(value: String) -> void:
	if value in PRESETS:
		colour_preset = value

static func mode(action: StringName) -> String:
	return str(modes.get(action, "hold"))

static func set_mode(action: StringName, value: String) -> void:
	if MODE_KEYS.has(action) and value in MODES:
		modes[action] = value

static func is_toggle(action: StringName) -> bool:
	return mode(action) == "toggle"

static func set_shake_scale(value: float) -> void:
	shake_scale = clampf(value, 0.0, 1.0)

## What the camera's shake and the hit roll are multiplied by: 0 with reduced motion, else the shake scale.
## The one place the camera reads it (CameraRig._update_shake, HitFlinch._apply_view).
static func motion_scale() -> float:
	return 0.0 if reduced_motion else shake_scale

# ---- volume per bus ----------------------------------------------------------------------

## Every bus a player can set on its own: all but Master (the pause menu's Volume is Master)
static func volume_buses() -> Array[String]:
	var out: Array[String] = []
	for i in range(1, AudioServer.bus_count):
		out.append(str(AudioServer.get_bus_name(i)))
	return out

static func volume_key(bus: String) -> String:
	return "volume_" + bus.to_lower()

static func bus_volume(bus: String) -> float:
	return float(bus_volumes.get(bus, 1.0))

static func set_bus_volume(bus: String, value: float) -> void:
	bus_volumes[bus] = clampf(value, 0.0, 1.0)
	apply_audio()

## A player's volume sits on top of the bus's own level in the mix; 0 mutes the bus
static func apply_audio() -> void:
	for bus in volume_buses():
		var index := AudioServer.get_bus_index(bus)
		if not _design_db.has(bus):
			_design_db[bus] = AudioServer.get_bus_volume_db(index)
		var volume := bus_volume(bus)
		AudioServer.set_bus_mute(index, volume <= 0.001)
		AudioServer.set_bus_volume_db(index, float(_design_db[bus]) + linear_to_db(maxf(volume, 0.001)))

## On the web: whether the browser asks for less motion (the system's "reduce motion" switch)
static func browser_prefers_reduced_motion() -> bool:
	if not OS.has_feature("web"):
		return false
	return bool(JavaScriptBridge.eval("window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches", true))
