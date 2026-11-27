class_name MatchMode
extends Node
# The rules a match plays by beside the ones GameManager always had. MatchModes settles which one; GameManager makes
# it in start_match (begin) and keeps it as `mode`, under itself as the node "MatchMode".
# This base class IS conquest: every answer is what GameManager did before modes existed, and it adds nothing to
# the match. A Quick mode (quick_mode.gd) changes some answers and runs its own rules in its own physics frame.
#
#   GameManager asks: respawn_delay, spawn_penalty (0 = a spawn costs nothing), spawns_on_flags
#   BotBrain asks:     steer (a goal for a bot that has no flag to go for, every frame it would choose one)

var gm: GameManager = null

## Makes the settled mode's node for this match and adds it under the GameManager
static func begin(game_manager: GameManager) -> MatchMode:
	var old := game_manager.get_node_or_null("MatchMode")
	if old:
		game_manager.remove_child(old)
		old.queue_free()
	var mode := MatchModes.make()
	mode.name = "MatchMode"
	mode.gm = game_manager
	game_manager.add_child(mode)
	mode.setup()
	if game_manager.net_role == GameManager.NetRole.OFFLINE:
		MatchModes.add_menu_row(game_manager.get_parent(), mode.id())
	return mode

## BotBrain's hook: true when the match's mode gave the bot its goal for this frame
static func steer(brain: BotBrain, delta: float) -> bool:
	var game := brain.bot_character.get_parent() as GameManager if brain.bot_character else null
	return game != null and game.mode != null and game.mode.steer_bot(brain, delta)

func id() -> StringName:
	return MatchModes.CONQUEST

func display_name() -> String:
	return MatchModes.NAMES[id()]

## Once, when the match starts (offline, on a server and on a client)
func setup() -> void:
	pass

## The tickets each side starts with on `def`: the map's own, unless the map gives this mode its own count
## (ArenaMap.mode_tickets). A mode's score runs at its own pace, so one count cannot time two modes.
func tickets(def: MapDef) -> int:
	var per: Variant = def.get("mode_tickets")
	return int(per.get(id(), def.tickets)) if per is Dictionary else def.tickets

## Puts the match's units on the field when it starts (Harbour Siege: a crew of 4 and a benched enemy pool)
func spawn_units() -> void:
	gm.spawn_units_5v5()

## Seconds a unit lies dead before it comes back
func respawn_delay() -> float:
	return GameManager.RESPAWN_DELAY

## Tickets a spawn costs its side: GameManager.SPAWN_PENALTY, or 0
func spawn_penalty() -> int:
	return GameManager.SPAWN_PENALTY

## Whether a unit comes back at a flag its team holds (else always at its camp)
func spawns_on_flags() -> bool:
	return true

## The bot has no order and would choose a flag: true = this mode moved it this frame instead
func steer_bot(_brain: BotBrain, _delta: float) -> bool:
	return false

## BotBrain -> [stuck_timer, _stuck_long] of a bot a mode walks (feature intfix4)
var _stuck_clocks: Dictionary = {}

## The stuck watch for a bot a mode walks: call it once from steer_bot each frame the mode moves the bot (after the
## frame's _follow_route). Such a bot walks in DECIDE_GOAL, where BotBrain zeroes BOTH stuck clocks after the steer,
## so neither its unstick (STUCK_TIME) nor B8's long recovery (LONG_STUCK_TIME: a wedged bot is moved on where no
## human sees it) ever fired. Here both clocks carry over between the frames the mode walks the bot, across new goals
## and short breaks too (a wedged hunter that glimpses a foe for a frame is in COMBAT for that frame, and a restart
## there kept B8 from ever firing: probe, seed 1002); B8's own 1.5 m anchor resets the long clock when the bot moves.
func watch_steered(brain: BotBrain, delta: float) -> void:
	var kept: Array = _stuck_clocks.get(brain, [0.0, 0.0])
	brain.stuck_timer = kept[0]
	brain._stuck_long = kept[1]
	brain.watch_for_stuck(delta, brain._wish_velocity)
	_stuck_clocks[brain] = [brain.stuck_timer, brain._stuck_long]

## Match seconds after which the clock decides (INF: no cap)
func time_cap() -> float:
	return INF

func in_sudden_death() -> bool:
	return false
