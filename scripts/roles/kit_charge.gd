class_name KitCharge
extends Node
# Feature kits: the big moment (Q) charges from the player's own play (BRIEF step 3): kills, assists, captures, heals,
# spots, tool uses. One node per match, a child of RoleLayer, offline and on the server only (clients get the charge
# from the server). It reads the match's own signals: no wall clock, no RNG.

# Lane moments (main's rulings M-6, M-12): the bar also follows the fight. Each HP of damage done to an enemy gives
# DAMAGE_PER_HP; KILL went 30 -> 24 and ASSIST 12 -> 10, so a kill a unit made alone is 24 + 100 x 0.20 = 44. The cost
# of a Q stays (240). 0.20 (was 0.12 in the first batch): with the bots keeping a Q for its trigger, the first Q came at
# 155 s (Cove) and 165 s (Lighthouse) at 0.12; M-12 wants 100-150 s on both.
const KILL: float = 24.0
const ASSIST: float = 10.0
## A point for each HP of damage done to an enemy (one hit counts at most the victim's full health)
const DAMAGE_PER_HP: float = 0.20
## Each unit standing in a zone when its side takes it
const CAPTURE: float = 25.0
## A point for each HP healed on a mate or self (the Stew Pot, the Field Bandage)
const HEAL_PER_HP: float = 0.25
## A fresh spot of an enemy (the Spyglass, the Signal Bell, the Flare)
const SPOT: float = 6.0
## A role tool that did something (RoleState.tool_used)
const TOOL: float = 12.0

var _match: Node = null # untyped: naming GameManager here closes a class cycle through its preloads
var _hurt_by: Dictionary = {} # victim -> {attacker: true}: who hurt it in this life (assists)
var _flags_bound: bool = false
## Charge points gained this match per source (after the cap): the report's no-single-source-over-60 % table
static var by_source: Dictionary = {}

static func heal(unit: Node, hp: float) -> void:
	_add(unit, hp * HEAL_PER_HP, &"heals")

static func on_spot(by: Node) -> void:
	_add(by, SPOT, &"spots")

static func _add(unit: Node, points: float, source: StringName) -> void:
	if unit == null or not is_instance_valid(unit):
		return
	if CutlassRun.running(unit) and CutlassRun.plant != &"charge_on": return # lane cutlass: no charge while the Q's run is on (spec 2.3.9)
	var s := Roles.state(unit)
	if s:
		var before := s.moment_charge
		s.add_charge(points)
		by_source[source] = float(by_source.get(source, 0.0)) + s.moment_charge - before

func bind(game: Node) -> void:
	_match = game
	by_source = {}
	game.unit_spawned.connect(_on_unit_spawned)
	game.unit_killed.connect(_on_unit_killed)

func _on_unit_spawned(unit: BaseCharacter) -> void:
	_bind_flags()
	unit.health_component.damage_taken.connect(_on_hurt.bind(unit))
	var s := Roles.state(unit)
	if s and not s.tool_used.is_connected(_on_tool):
		s.tool_used.connect(_on_tool.bind(unit))

func _bind_flags() -> void:
	if _flags_bound:
		return
	for node in get_tree().get_nodes_in_group("capture_points"):
		var flag := node as CapturePoint
		if flag:
			flag.ownership_changed.connect(_on_flag_taken.bind(flag))
			_flags_bound = true

func _on_tool(_id: StringName, unit: BaseCharacter) -> void:
	_add(unit, TOOL, &"tool uses")

func _on_hurt(_amount: float, _is_headshot: bool, attacker: Node, victim: BaseCharacter) -> void:
	var by := attacker as BaseCharacter
	if by and by.team != victim.team:
		_add(by, minf(_amount, victim.health_component.max_hp) * DAMAGE_PER_HP, &"damage") # lane moments (M-6)
		if not _hurt_by.has(victim):
			_hurt_by[victim] = {}
		_hurt_by[victim][by] = true

func _on_unit_killed(victim: BaseCharacter, killer: BaseCharacter, _is_headshot: bool) -> void:
	var helpers: Dictionary = _hurt_by.get(victim, {})
	_hurt_by.erase(victim)
	if killer == null or not is_instance_valid(killer) or killer.team == victim.team:
		return
	_add(killer, KILL, &"kills")
	for helper in helpers:
		if is_instance_valid(helper) and helper != killer and (helper as BaseCharacter).team == killer.team:
			_add(helper, ASSIST, &"assists")

func _on_flag_taken(new_owner: CapturePoint.OwnerTeam, _old_owner: CapturePoint.OwnerTeam, flag: CapturePoint) -> void:
	if new_owner == CapturePoint.OwnerTeam.NEUTRAL or (_match and _match.get(&"is_game_over")):
		return
	for unit in flag.occupants_of(new_owner):
		if is_instance_valid(unit) and not unit.health_component.is_dead:
			_add(unit, CAPTURE, &"captures")
