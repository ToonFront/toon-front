class_name GameManager
extends Node
# The match rules (PRD section 4): who is on the field, tickets, conquest bleed, respawns, the score sheet
# and the end of the match. It announces everything by signal; the HUD, the kill feed and the scoreboard
# listen. Nothing here draws, plays a sound or reads the keyboard.

signal tickets_updated(blue_tickets: int, red_tickets: int)
## Seconds between two tickets lost through flags, per team (0 = not bleeding)
signal bleed_rates_updated(blue_interval: float, red_interval: float)
signal match_ended(winner_is_blue: bool)
signal player_spawned(player: Player)
signal unit_spawned(unit: BaseCharacter)
signal unit_killed(victim: BaseCharacter, killer: BaseCharacter, is_headshot: bool)
signal unit_respawned(unit: BaseCharacter)

# PRD Section 4.1 & 4.2 constants
const STARTING_TICKETS: int = 165 # 150 until the map grew to 160 x 100 m: 24 sims then gave 7.4 minutes, at the short end of the 7 to 9 wanted
# (each map sets its own in its MapDef.tickets; this is Smuggler's Cove's and the fallback without a map)
const SPAWN_PENALTY: int = 1
# The post-MVP roadmap wants 7-9 minute matches; this delay is the knob (PRD fixes tickets and bleed).
# Measured with tests/suites/sim_match.gd: October's bots 7 s -> 7.4 min. With the bots that hold zones, flank and
# use cover (November) 7 s gave 6.4 min over 6 matches, 8.5 s gives 7.5 min over 24 matches.
const RESPAWN_DELAY: float = 8.5 # seconds a unit lies dead before it comes back
const BLEED_TWO_FLAGS_INTERVAL: float = 5.0
const BLEED_DOMINATION_INTERVAL: float = 2.0

const BLUE_BOT_NAMES: Array[String] = ["Dawson", "Miller", "Hayes", "Brooks"]
const RED_BOT_NAMES: Array[String] = ["Richter", "Vance", "Kane", "Brandt", "Graves"]
const SQUAD_SLOTS: Array[Vector2] = [Vector2(2.0, 3.0), Vector2(0.0, -3.0), Vector2(-2.0, 3.0), Vector2(-4.0, -3.0)]
const LEADER_SLOT: Vector2 = Vector2(-5.0, 0.0) # the player on one side, the fifth bot on the other
# Used when the map carries no base markers (groups "base_blue" / "base_red")
const DEFAULT_BASE := {BaseCharacter.Team.BLUE: Vector3(-48.0, 1.0, 0.0), BaseCharacter.Team.RED: Vector3(48.0, 1.0, 0.0)}

## One row of the scoreboard
class Score extends RefCounted:
	var unit: BaseCharacter
	var kills: int = 0
	var deaths: int = 0
	var flags: int = 0

var blue_tickets: int = STARTING_TICKETS
var red_tickets: int = STARTING_TICKETS
## What each side starts this match with: the active map's tickets
var starting_tickets: int = STARTING_TICKETS

var blue_bleed_timer: float = 0.0
var red_bleed_timer: float = 0.0

var is_game_over: bool = false
## Who won, once the match is over (tickets, overtime or the time cap decided it); a draw: neither (the time cap
## with equal tickets). match_ended then says false: read is_draw.
var winner_is_blue: bool = false
var is_draw: bool = false
## The end of a match (scripts/arc/match_arc.gd): overtime holds the end while the flag is in play
var arc: MatchArc = null
var match_time: float = 0.0
var capture_points: Array[CapturePoint] = []
## unit -> Score
var scores: Dictionary = {}

@export var player_scene: PackedScene = preload("res://scenes/characters/player.tscn")
@export var bot_scene: PackedScene = preload("res://scenes/characters/bot.tscn")
## The player's bot mates' sheet when a room sets its own (the beginner room). Null: the room's tier, which every bot
## takes, the player's mates too (GAME_DESIGN 9.1 "tier per room"; GameSettings.difficulty is that tier offline).
@export var squad_difficulty: BotDifficulty = null

var _respawn_at: Dictionary = {} # unit -> match_time at which it comes back
## Netcode (scripts/net/net_boot.gd). OFFLINE plays as always. SERVER seats a bot where the player would stand (a
## joiner takes over a bot's seat). CLIENT spawns and decides nothing: the server's snapshots fill the match.
enum NetRole { OFFLINE, SERVER, CLIENT }
var net_role: NetRole = NetRole.OFFLINE
## The match's mode (scripts/modes/): conquest's rules, or a Quick mode's. Made by start_match.
var mode: MatchMode = null
var _bleed_intervals: Array[float] = [0.0, 0.0]

func _ready() -> void:
	# Deferred: the map's capture points join their group in their own _ready, which runs after ours
	start_match.call_deferred()

func start_match() -> void:
	mode = MatchMode.begin(self) # conquest unless the match config asks for a Quick mode
	starting_tickets = mode.tickets(MapRegistry.active())
	blue_tickets = starting_tickets
	red_tickets = starting_tickets
	is_game_over = false
	blue_bleed_timer = 0.0
	red_bleed_timer = 0.0
	match_time = 0.0
	tickets_updated.emit(blue_tickets, red_tickets)
	if net_role == NetRole.CLIENT:
		set_process(false)
		set_physics_process(false)
		return

	capture_points.clear()
	for node in get_tree().get_nodes_in_group("capture_points"):
		var flag := node as CapturePoint
		if flag:
			capture_points.append(flag)
			flag.ownership_changed.connect(_on_flag_ownership_changed.bind(flag))

	mode.spawn_units() # spawn_units_5v5 unless the mode fields its own (Harbour Siege)

# ---- spawning ---------------------------------------------------------------------------

func base_position(team: BaseCharacter.Team) -> Vector3:
	var marker := get_tree().get_first_node_in_group("base_blue" if team == BaseCharacter.Team.BLUE else "base_red") as Node3D
	return marker.global_position if marker else DEFAULT_BASE[team]

func spawn_units_5v5() -> void:
	# Both squads stand in the same formation, mirrored: nobody starts a step nearer the middle flag.
	# The player's slot is at the back, so the match opens on the Bluejackets running for the pier and not on
	# the back of a mate's head filling the camera.
	if net_role == NetRole.SERVER:
		spawn_bot(BaseCharacter.Team.BLUE, "Pat", _formation_slot(BaseCharacter.Team.BLUE, LEADER_SLOT))
	else:
		spawn_player(_formation_slot(BaseCharacter.Team.BLUE, LEADER_SLOT))
	for i in BLUE_BOT_NAMES.size():
		spawn_bot(BaseCharacter.Team.BLUE, BLUE_BOT_NAMES[i], _formation_slot(BaseCharacter.Team.BLUE, SQUAD_SLOTS[i]))
	for i in RED_BOT_NAMES.size():
		var slot: Vector2 = SQUAD_SLOTS[i] if i < SQUAD_SLOTS.size() else LEADER_SLOT
		spawn_bot(BaseCharacter.Team.RED, RED_BOT_NAMES[i], _formation_slot(BaseCharacter.Team.RED, slot))

# A formation slot is (metres toward the enemy, metres to the south) from the team's base
func _formation_slot(team: BaseCharacter.Team, slot: Vector2) -> Vector3:
	var toward_enemy := 1.0 if team == BaseCharacter.Team.BLUE else -1.0
	return base_position(team) + Vector3(slot.x * toward_enemy, 0.0, slot.y)

func spawn_player(spawn_pos: Vector3) -> void:
	if not player_scene:
		return
	var player := player_scene.instantiate() as Player
	player.character_name = PlayerNames.session_name() # a generated name, as online: never typed (scripts/safety/)
	PlayerNames.own_name = player.character_name
	_enter_match(player, BaseCharacter.Team.BLUE, spawn_pos)
	player_spawned.emit(player)

func spawn_bot(team: BaseCharacter.Team, bot_name: String, spawn_pos: Vector3) -> void:
	if not bot_scene:
		return
	var bot := bot_scene.instantiate() as BaseCharacter
	bot.character_name = bot_name
	var brain := bot.get_node("BotBrain") as BotBrain
	brain.difficulty = room_sheet(team)
	brain.home_position = base_position(team)
	_enter_match(bot, team, spawn_pos)

func _enter_match(unit: BaseCharacter, team: BaseCharacter.Team, spawn_pos: Vector3) -> void:
	deduct_spawn_ticket(team)
	unit.team = team
	unit.add_to_group("characters")
	add_child(unit)
	unit.global_position = spawn_pos
	unit.rotation.y = get_spawn_yaw(team)
	var score := Score.new()
	score.unit = unit
	scores[unit] = score
	unit.health_component.died.connect(_on_unit_died.bind(unit))
	unit.tree_exiting.connect(_forget_unit.bind(unit))
	unit_spawned.emit(unit)

func _forget_unit(unit: BaseCharacter) -> void:
	scores.erase(unit)
	_respawn_at.erase(unit)

## Every bot in the room takes the difficulty setting (both teams). Only when a match starts (the net server's room
## option): a match keeps the tier it started with (B15); the pause menu's choice waits for the next match.
func apply_enemy_difficulty() -> void:
	for unit: BaseCharacter in scores:
		var brain := unit.get_node_or_null("BotBrain") as BotBrain
		if brain:
			brain.difficulty = room_sheet(unit.team)

## A bot's sheet: the room's tier, or the mates' own sheet where a room sets one (squad_difficulty)
func room_sheet(team: BaseCharacter.Team) -> BotDifficulty:
	if team == BaseCharacter.Team.BLUE and squad_difficulty:
		return squad_difficulty
	return GameSettings.enemy_difficulty()

func deduct_spawn_ticket(team: BaseCharacter.Team) -> void:
	if mode and mode.spawn_penalty() == 0:
		return # a mode where a spawn costs nothing
	if team == BaseCharacter.Team.BLUE:
		blue_tickets = max(0, blue_tickets - SPAWN_PENALTY)
	else:
		red_tickets = max(0, red_tickets - SPAWN_PENALTY)
	tickets_updated.emit(blue_tickets, red_tickets)
	check_game_over()

# ---- deaths, score, respawn -------------------------------------------------------------

func _on_unit_died(killer: Node, victim: BaseCharacter) -> void:
	scores[victim].deaths += 1
	var by := killer as BaseCharacter
	if by and scores.has(by) and by.team != victim.team:
		scores[by].kills += 1
	# Conquest: the next 5 s wave after 6 s (scripts/moves; its mean wait is RESPAWN_DELAY). A Quick mode: its own fixed delay
	var own_delay := mode != null and not is_equal_approx(mode.respawn_delay(), RESPAWN_DELAY)
	_respawn_at[victim] = match_time + mode.respawn_delay() if own_delay else SpawnWaves.respawn_time(match_time)
	unit_killed.emit(victim, by, victim.health_component.last_hit_headshot)

func _on_flag_ownership_changed(new_owner: CapturePoint.OwnerTeam, _old_owner: CapturePoint.OwnerTeam, flag: CapturePoint) -> void:
	# the units standing in the zone when it turns their colour get the flag on their sheet
	for unit in flag.occupants_of(new_owner):
		if scores.has(unit) and not unit.has_meta(NetGuard.META_IDLE): # an idle human earns nothing (net_guard.gd, rule 9)
			scores[unit].flags += 1

## Seconds until a dead unit is back (0 when it is alive or the match is over)
func respawn_time_left(unit: BaseCharacter) -> float:
	return maxf(0.0, _respawn_at[unit] - match_time) if _respawn_at.has(unit) else 0.0

func _physics_process(delta: float) -> void:
	if is_game_over:
		return
	match_time += delta
	for unit: BaseCharacter in _respawn_at.keys():
		# a side with no tickets cannot respawn (in overtime it fights on with who is still standing)
		if match_time >= _respawn_at[unit] and (blue_tickets if unit.team == BaseCharacter.Team.BLUE else red_tickets) > 0:
			_respawn_at.erase(unit)
			_respawn(unit)

func _respawn(unit: BaseCharacter) -> void:
	deduct_spawn_ticket(unit.team)
	if is_game_over:
		return
	# Select spawn: friendly captured flag or base
	unit.global_position = get_team_spawn_position(unit.team)
	unit.rotation.y = get_spawn_yaw(unit.team)
	unit.velocity = Vector3.ZERO
	unit.health_component.reset()
	unit.reset_for_respawn()
	var brain := unit.get_node_or_null("BotBrain") as BotBrain
	if brain:
		brain.reset()
	unit.set_physics_process(true)
	unit.collision_layer = BaseCharacter.TEAM_LAYER[unit.team]
	unit_respawned.emit(unit)

# Blue spawns on the west shore and looks east, Red the other way round (forward is -Z, so yaw -90 deg = +X)
func get_spawn_yaw(team: BaseCharacter.Team) -> float:
	return -PI / 2.0 if team == BaseCharacter.Team.BLUE else PI / 2.0

func get_team_spawn_position(team: BaseCharacter.Team) -> Vector3:
	if FieldKitchen.takes(self, team): return FieldKitchen.point # lane tools t3: the crew's field kitchen (scripts/roles/field_kitchen.gd)
	var mine := CapturePoint.owner_for_team(team)
	var friendly_flags := capture_points.filter(func(f: CapturePoint) -> bool: return f.current_owner == mine and SpawnWaves.is_safe(f, team))
	if friendly_flags.size() > 0 and (mode == null or mode.spawns_on_flags()):
		var flag: CapturePoint = friendly_flags[randi() % friendly_flags.size()]
		return flag.global_position + Vector3(randf_range(-4, 4), 0.5, randf_range(-4, 4))

	# Home base fallback
	return base_position(team) + Vector3(randf_range(-3, 3), 0.0, randf_range(-4, 4))

# ---- tickets ----------------------------------------------------------------------------

func _process(delta: float) -> void:
	if is_game_over:
		return
	update_ticket_bleed(delta)

func flags_held(team: BaseCharacter.Team) -> int:
	var mine := CapturePoint.owner_for_team(team)
	var count := 0
	for flag in capture_points:
		if flag.current_owner == mine:
			count += 1
	return count

## Seconds between two tickets lost by a side whose enemy holds `enemy_flags` flags (PRD 4.2); 0 = no bleed
static func bleed_interval(enemy_flags: int) -> float:
	if enemy_flags >= 3:
		return BLEED_DOMINATION_INTERVAL
	return BLEED_TWO_FLAGS_INTERVAL if enemy_flags == 2 else 0.0

func update_ticket_bleed(delta: float) -> void:
	var blue_interval := bleed_interval(flags_held(BaseCharacter.Team.RED))
	var red_interval := bleed_interval(flags_held(BaseCharacter.Team.BLUE))
	if blue_interval != _bleed_intervals[0] or red_interval != _bleed_intervals[1]:
		_bleed_intervals = [blue_interval, red_interval]
		bleed_rates_updated.emit(blue_interval, red_interval)

	blue_bleed_timer = _bleed_step(blue_bleed_timer, blue_interval, delta)
	if blue_interval > 0.0 and blue_bleed_timer >= blue_interval:
		blue_bleed_timer = 0.0
		blue_tickets = max(0, blue_tickets - 1)
		tickets_updated.emit(blue_tickets, red_tickets)
	red_bleed_timer = _bleed_step(red_bleed_timer, red_interval, delta)
	if red_interval > 0.0 and red_bleed_timer >= red_interval:
		red_bleed_timer = 0.0
		red_tickets = max(0, red_tickets - 1)
		tickets_updated.emit(blue_tickets, red_tickets)

	check_game_over()

# A side that stops bleeding starts its next bleed from zero
func _bleed_step(timer: float, interval: float, delta: float) -> float:
	return timer + delta if interval > 0.0 else 0.0

func check_game_over() -> void:
	if is_game_over:
		return
	if (blue_tickets <= 0 or red_tickets <= 0) and not (arc and arc.holds_end()):
		end_match(blue_tickets > 0)

## Ends the match now: tickets, overtime or the time cap decided it
func end_match(blue_won: bool, draw: bool = false) -> void:
	if is_game_over:
		return
	is_game_over = true
	is_draw = draw
	winner_is_blue = blue_won and not draw
	match_ended.emit(winner_is_blue)
