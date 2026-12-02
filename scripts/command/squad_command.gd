class_name SquadCommand
extends Node
# The match's chain of command: who gives the bots their squad orders (SquadOrder). One scripted commander a team
# (ScriptedCommander), on for both teams by default, also on the headless match server. Offline the player commands
# the own team's bots from the order wheel (OrderWheel); a player order stands until the player picks Auto.
# Wired from ONE line in Main; a net client gets none of it (orders are not in the protocol).
#
#   -- commander=both|blue|red|off     which teams the scripted commander leads (default both)
#   SquadCommand.mode_override         the same switch for tests, set before the match is booted
#
# Deterministic: the commanders think on the match clock and draw from the global, seeded RNG. With `off` nothing
# here draws a number or gives an order, and the match is the match the bots play alone.

const GROUP := &"squad_command"
const MODES: Array[String] = ["both", "blue", "red", "off"]
const C := OrderWheel.Choice
## TAKE from the wheel: a flag within this angle of the crosshair is "the one I am looking at"
const TAKE_CONE_DEG: float = 25.0

## Tests: which teams are commanded in the matches booted from now on ("" = the command line, else both)
static var mode_override: String = ""

var mode: String = "both"
## Every unit of the match in spawn order: a unit id is its index here (a freed unit leaves a null)
var units: Array[BaseCharacter] = []
## The flags in id order (NetBoot.flags_in_order): a flag index counts here
var flags: Array = []
## Match time at which each flag last changed owner
var flag_changed_at: Array[float] = []
## team -> ScriptedCommander (only the commanded teams)
var commanders: Dictionary = {}
## What the player last picked on the wheel (OrderWheel.Choice); AUTO = the scripted commander leads the squad
var player_choice: int = C.AUTO
## The flag a player order names (-1: none)
var player_flag: int = -1
var wheel: OrderWheel = null
var hud_line: Label = null
## Cost: microseconds spent in this node's physics frames, and how many frames
var spent_usec: int = 0
var frames: int = 0

var _match: GameManager = null
var _player: Player = null
var _minimap: Minimap = null
var _touch: TouchControls = null
var _first: int = 0 # which commander may think first this frame

## Called by Main._ready for every match scene, after NetBoot.attach has named the match's role
static func attach(main: Main) -> SquadCommand:
	var gm := main.game_manager
	if gm.net_role == GameManager.NetRole.CLIENT:
		return null # the server commands; a client has no orders to give
	NetBoot.parse()
	var command := SquadCommand.new()
	command.name = "SquadCommand"
	command._match = gm
	var asked := mode_override if mode_override != "" else str(NetBoot.options.get("commander", "both"))
	command.mode = asked if asked in MODES else "both"
	gm.unit_spawned.connect(command._on_unit_spawned)
	gm.player_spawned.connect(command._on_player_spawned)
	main.add_child(command)
	if gm.net_role == GameManager.NetRole.OFFLINE:
		command._add_player_ui(main)
	return command

func _ready() -> void:
	add_to_group(GROUP)
	process_physics_priority = -100 # orders are given before the bots act in a frame
	if mode in ["both", "blue"]:
		commanders[BaseCharacter.Team.BLUE] = ScriptedCommander.new(self, BaseCharacter.Team.BLUE)
	if mode in ["both", "red"]:
		commanders[BaseCharacter.Team.RED] = ScriptedCommander.new(self, BaseCharacter.Team.RED)

# ---- the match ----------------------------------------------------------------------------

func _on_unit_spawned(spawned: BaseCharacter) -> void:
	units.append(spawned)

func _on_player_spawned(player: Player) -> void:
	_player = player

## The unit with this id, or null (no such id, or the unit is gone)
func unit(unit_id: int) -> BaseCharacter:
	if unit_id < 0 or unit_id >= units.size() or not is_instance_valid(units[unit_id]):
		return null
	return units[unit_id]

func id_of(which: BaseCharacter) -> int:
	return units.find(which)

func match_time() -> float:
	return _match.match_time

## The tickets a team has left
func tickets(team: int) -> int:
	return _match.blue_tickets if team == BaseCharacter.Team.BLUE else _match.red_tickets

func base(team: int) -> Vector3:
	return _match.base_position(team)

## The bots of a team that take orders now: [unit id, unit, brain]. A seat a human holds takes none.
func squad(team: int) -> Array:
	var out: Array = []
	for unit_id in units.size():
		var member := unit(unit_id)
		if member == null or member.team != team or member.is_queued_for_deletion():
			continue
		var brain := member.get_node_or_null("BotBrain") as BotBrain
		if brain and brain.is_physics_processing():
			out.append([unit_id, member, brain])
	return out

## True while the player's own order stands for this team (the scripted commander waits)
func player_leads(team: int) -> bool:
	return player_choice != C.AUTO and is_instance_valid(_player) and _player.team == team

func _read_flags() -> void:
	flags = NetBoot.flags_in_order(get_tree())
	flag_changed_at.resize(flags.size())
	flag_changed_at.fill(0.0)
	for index in flags.size():
		(flags[index] as CapturePoint).ownership_changed.connect(func(_new_owner: int, _old_owner: int) -> void: flag_changed_at[index] = _match.match_time)

func _physics_process(_delta: float) -> void:
	if _match.is_game_over or commanders.is_empty() or units.is_empty():
		return # (a match spawns its units in a deferred call: the first physics frame can come before them)
	var started := Time.get_ticks_usec()
	if flags.is_empty():
		_read_flags()
		_first = randi() % 2 # which side's commander speaks first is the seed's call, not always Blue's
	# one commander a frame: the two never think in the same frame
	var now := _match.match_time
	var teams := commanders.keys()
	for step in teams.size():
		var team: int = teams[(step + _first) % teams.size()]
		var commander: ScriptedCommander = commanders[team]
		if now >= commander.next_think and not player_leads(team):
			commander.think(now)
			_first = (step + _first + 1) % teams.size()
			break
	spent_usec += Time.get_ticks_usec() - started
	frames += 1

## The commander's mean cost a physics frame, in milliseconds
func cost_ms_per_frame() -> float:
	return spent_usec / 1000.0 / maxf(1.0, frames)

# ---- the player's orders (offline) -----------------------------------------------------------

func _add_player_ui(main: Main) -> void:
	wheel = OrderWheel.new()
	wheel.name = "OrderWheel"
	wheel.picked.connect(player_pick)
	main.hud.add_child(wheel)
	hud_line = Label.new()
	hud_line.name = "SquadLine"
	hud_line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# the weapon label's size and colour, above the health block
	hud_line.add_theme_font_size_override("font_size", main.hud.weapon_label.get_theme_font_size("font_size"))
	hud_line.add_theme_color_override("font_color", main.hud.weapon_label.get_theme_color("font_color"))
	hud_line.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	hud_line.offset_left = 28.0
	hud_line.offset_right = 420.0
	hud_line.offset_top = -120.0
	hud_line.offset_bottom = -96.0
	main.hud.add_child(hud_line)
	var feel := main.get_node_or_null("FeelLayer") as FeelLayer
	_minimap = feel.minimap if feel else null
	_touch = main.touch_controls
	if _touch:
		_touch.orders = wheel
		_touch.orders_changed()
	_show_order()

## The player picked a segment of the wheel: every bot of the own team gets that order, until Auto
func player_pick(choice: int) -> void:
	if not is_instance_valid(_player):
		return
	if flags.is_empty():
		_read_flags()
	var team: int = _player.team
	var mine := CapturePoint.owner_for_team(_player.team)
	var here := _player.global_position
	player_choice = choice
	player_flag = -1
	var order: SquadOrder = null
	match choice:
		C.FOLLOW_ME:
			order = SquadOrder.make(SquadOrder.Kind.FOLLOW, -1, id_of(_player))
		C.PUSH:
			order = SquadOrder.make(SquadOrder.Kind.PUSH)
		C.FLANK:
			player_flag = _nearest_flag(here, mine, false)
			order = SquadOrder.make(SquadOrder.Kind.FLANK, player_flag)
		C.DEFEND:
			player_flag = _nearest_flag(here, mine, true, true)
			order = SquadOrder.make(SquadOrder.Kind.DEFEND, player_flag)
		C.TAKE:
			player_flag = _flag_in_view(mine)
			order = SquadOrder.make(SquadOrder.Kind.TAKE_FLAG, player_flag)
		C.HOLD:
			order = SquadOrder.make(SquadOrder.Kind.HOLD)
	for member: Array in squad(team):
		(member[2] as BotBrain).order = SquadOrder.make(order.kind, order.flag, order.unit) if order else null
	if commanders.has(team):
		# back to Auto: the commander plans at once, with a clean slate
		(commanders[team] as ScriptedCommander).forget()
	_show_order()

## The player's standing order as the HUD says it: "Auto", "Follow me", "Defend A", ...
func player_order_text() -> String:
	var flag_name: String = (flags[player_flag] as CapturePoint).short_name if player_flag >= 0 and player_flag < flags.size() else ""
	return (OrderWheel.LABELS[player_choice] + " " + flag_name).strip_edges()

## The flag the player's order points at (the minimap marks it), or null
func marked_flag() -> CapturePoint:
	if player_flag >= 0 and player_flag < flags.size():
		return flags[player_flag]
	if player_choice == C.PUSH and is_instance_valid(_player):
		var at := _nearest_flag(_player.global_position, CapturePoint.owner_for_team(_player.team), false)
		return flags[at] if at >= 0 else null
	return null

func _show_order() -> void:
	if hud_line:
		var on_touch := _touch != null and _touch.active
		hud_line.text = "[%s] Squad: %s" % [TouchControls.LABELS[&"orders"] if on_touch else "C", player_order_text()]
		OnNeed.on_change(hud_line, hud_line.text) # shown on need, then it fades (lane calmhud)
	if _minimap:
		_minimap.ordered_flag = marked_flag()

func _process(_delta: float) -> void:
	if hud_line:
		_show_order() # (the marked flag of a Push moves with the player; the key hint follows the touch layer)

# The index of the flag nearest `from` that the team holds (`held`) or does not; `any`: whoever holds it. -1: none.
func _nearest_flag(from: Vector3, mine: CapturePoint.OwnerTeam, held: bool, any: bool = false) -> int:
	var best := -1
	var best_dist := INF
	for index in flags.size():
		var flag: CapturePoint = flags[index]
		if not any and (flag.current_owner == mine) != held:
			continue
		var dist := Vector2(from.x - flag.global_position.x, from.z - flag.global_position.z).length()
		if dist < best_dist:
			best_dist = dist
			best = index
	return best if best >= 0 or any else _nearest_flag(from, mine, held, true)

# TAKE: the flag the crosshair points at (not held first), else the nearest not held
func _flag_in_view(mine: CapturePoint.OwnerTeam) -> int:
	var ahead := -_player.camera.global_transform.basis.z
	var look := Vector2(ahead.x, ahead.z).normalized()
	var best := -1
	var best_angle := deg_to_rad(TAKE_CONE_DEG)
	for held: bool in [false, true]:
		for index in flags.size():
			var flag: CapturePoint = flags[index]
			if (flag.current_owner == mine) != held:
				continue
			var to_flag := Vector2(flag.global_position.x - _player.global_position.x, flag.global_position.z - _player.global_position.z)
			var angle := absf(look.angle_to(to_flag.normalized())) if to_flag.length() > 0.5 else 0.0
			if angle < best_angle:
				best_angle = angle
				best = index
		if best >= 0:
			return best
	return _nearest_flag(_player.global_position, mine, false)
