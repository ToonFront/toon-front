class_name BotTag
extends RefCounted
# B12 of the bot contract (GAME_DESIGN 9.1): a bot is named as a bot wherever names are shown: the kill feed, the
# scoreboard, and online the roster the scoreboard is built from. The tag is never part of the name (a name may
# change; the tag follows who drives the body). Who drives a body comes from the one human flag there is:
#   offline   the Player is the human, a unit with a BotBrain is a bot
#   server    the seat a client took is human (NetServer._seat), and a bot again when it leaves (NetServer._drop)
#   client    the roster's human bit, which only the server sets (NetProtocol.roster); no new protocol field

const TEXT: String = "BOT"
const _HUMAN_META: StringName = &"seat_is_human"

## Records who drives the unit now: the server seats or frees a human, a client reads the server's roster
static func set_human(unit: BaseCharacter, human: bool) -> void:
	unit.set_meta(_HUMAN_META, human)

## True when the unit is driven by the game, not by a person
static func is_bot(unit: BaseCharacter) -> bool:
	if unit == null:
		return false
	if unit.has_meta(_HUMAN_META):
		return not bool(unit.get_meta(_HUMAN_META))
	return not unit.is_player_controlled() and unit.has_node("BotBrain")

## What is shown beside the unit's name: "BOT", or "" for a human
static func label(unit: BaseCharacter) -> String:
	return TEXT if is_bot(unit) else ""
