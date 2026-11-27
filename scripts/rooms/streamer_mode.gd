class_name StreamerMode
extends RefCounted
# Streamer mode (GAME_DESIGN 21, S5, the M7 row; feature rooms5): one setting. On, no room code and no other player's
# name is on screen, so a stream shows neither who plays nor how to join them:
#   names  every other player's name reads "Player N" (N in the order this screen first met them; the same name keeps
#          its N). The hook is Moderation.shown_name, the one line every online name already passes for mute: the
#          roster (NetClient), the safety menu's renames and the play of the match. So the scoreboard, the kill feed,
#          the killcam, the safety list and the commander's lines read the alias. Your own name stays (NetClient marks
#          it). A report still goes by the true name (the roster meta, Moderation.true_name).
#   codes  the Rooms screen's code field shows dots, the pause menu's party link reads LINK_HIDDEN (Copy still copies
#          it), and a friend's link on the front door reads "A friend invited you" (the host's name is a name too).
# The switch is on the Rooms screen; the setting lives in the settings file (GameSettings.config_path), section
# [streamer], so it holds across sessions. Offline (bots only) the scoreboard keeps the bots' names: they pass no hook.

const SECTION := "streamer"
const ALIAS := "Player %d"
const LINK_HIDDEN := "Invite link hidden (streamer mode): Copy still copies it"
const SWITCH_TEXT := "Streamer mode: hide room codes and names"

static var on: bool = false
static var _loaded: bool = false
static var _aliases: Dictionary = {} # true name -> alias
static var _own: Dictionary = {} # names that are this player's own

## The setting (read once from the settings file)
static func is_on() -> bool:
	if not _loaded:
		load_from_disk()
	return on

static func set_on(value: bool) -> void:
	on = value
	_loaded = true
	save()

static func load_from_disk() -> void:
	_loaded = true
	if GameSettings.config_path == "":
		return
	var config := ConfigFile.new()
	if config.load(GameSettings.config_path) == OK:
		on = bool(config.get_value(SECTION, "on", on))

static func save() -> void:
	if GameSettings.config_path == "":
		return
	var config := ConfigFile.new()
	config.load(GameSettings.config_path) # keep the file's other sections
	config.set_value(SECTION, "on", on)
	config.save(GameSettings.config_path)

## THE NAME HOOK (Moderation.shown_name): the name this screen shows for `player_name`
static func shown(player_name: String) -> String:
	if not is_on() or player_name == "" or _own.has(player_name) or player_name == PlayerNames.own_name or is_alias(player_name):
		return player_name
	if not _aliases.has(player_name):
		_aliases[player_name] = ALIAS % (_aliases.size() + 1)
	return _aliases[player_name]

static func is_alias(text: String) -> bool:
	return _aliases.values().has(text)

## NetClient's roster line for the own seat: this name is yours and is never hidden from you
static func own(player_name: String) -> String:
	_own[player_name] = true
	return player_name

## A text that carries a code (an invite link): LINK_HIDDEN when on
static func link_text(text: String) -> String:
	return LINK_HIDDEN if is_on() and text != "" else text

## A name that may only be shown when off ("" when on: the front door's host)
static func name_or_empty(player_name: String) -> String:
	return "" if is_on() else player_name
