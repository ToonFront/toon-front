class_name DeedWatch
extends Node
# The deed tap (feature deeds; showpiece pillar 1; rubric C1): it reads the listener's own deeds off the signals the
# game already emits, decides which deed deserves a line (the settle time, the rank, the budget) and hands that one
# to the voice (CommanderVoice.deed, which owns the ladder and picks the line). A child of CommanderVoice, node
# "DeedWatch", on the player's own device only: offline and on a net client, never on a match server.
#   It only reads: no RNG, no wall clock (GameManager.match_time), nothing of the match is written. A match plays
#   the same with it and without it (tests/suites/deeds.gd, part `same`).
#   Signals read: GameManager.unit_killed (kills, the listener's own exit), CapturePoint.ownership_changed (through
#   the voice offline, here on a client), BaseCharacter.ability_bandage_used, RoleState.tool_used, MuleCart.wrecked_by.
#   One kill is one deed: the first of DeedLines.KILL_ORDER that fits. A kill deed settles SETTLE_S before it is
#   said, and a bigger deed in that time takes its place (a double must not take the card just before the triple).
#   The budget (DeedLines.admits): about 10 deed lines a match; the big deeds and every top step always pass.

## Kills without going down for the streak deed (and again at every multiple)
const STREAK: int = 5
## Kills inside this many seconds are a double, then a triple
const MULTI_S: float = 4.0
## Ending an enemy that sent this many packing since it last went down is a shutdown
const SHUTDOWN_STREAK: int = 3
const CLOSE_M: float = 5.0
const LONG_M: float = 35.0
## A win with this share of the health left, or less, is a last-gasp win
const CLUTCH_HP: float = 0.2
## A flag this close to flipping (capture progress, of 100) is saved, not just defended
const SAVE_PROGRESS: float = 25.0
const SETTLE_S: float = 0.75
const SCAN_S: float = 1.0

var voice: CommanderVoice = null
## Deeds of the listener the tap read
var seen: int = 0
## Kills in the match, anyone's (the first one is the first hat of the day)
var kills_seen: int = 0
## Deed lines said in this match (the budget counts them)
var lines: int = 0
## Deeds that got no line (a bigger deed took it, the budget, the ladder's end, the gap, no fresh line)
var held: int = 0
## Match time of the last flag deed line (the voice drops the flag chatter line that would say the same)
var flag_line_at: float = -INF

var _gm: GameManager = null
var _streaks: Dictionary = {} # unit instance id -> kills since it last went down
var _multi: Array = [] # match times of the listener's last kills
var _nemesis: int = 0 # instance id of the unit that last sent the listener packing
var _pending: Dictionary = {} # {deed, extra, due}
var _wired: Dictionary = {}
var _flags: Array = []
var _scan_at: float = -INF
## Test switch `deed_drill=<s>` (the net check, like the voice's `voice_drill`): every s seconds the tap reads a hat
## shot by the listener on a unit of the other team. No game signal is emitted and nothing of the match is written.
var drill_seconds: float = 0.0
var _next_drill: float = 0.0

func _ready() -> void:
	_gm = voice._gm
	_gm.unit_killed.connect(_on_kill)
	drill_seconds = float(NetBoot.options.get("deed_drill", "0"))
	voice.deed_line.connect(func(_deed: String, _step: int, _id: String) -> void: lines += 1)

func _physics_process(_delta: float) -> void:
	if _gm.is_game_over:
		return
	var now := _gm.match_time
	if absf(now - _scan_at) >= SCAN_S:
		_scan_at = now
		_wire()
	if drill_seconds > 0.0 and now >= _next_drill:
		_next_drill = now + drill_seconds
		_drill()
	if not _pending.is_empty() and now >= float(_pending.due):
		_flush()
	voice.feud_tick(now)

## A new unit for the listener, or a deed test: the kill runs, the pending deed, the budget and the ladder start again
func forget(unit: Node) -> void:
	if unit:
		_streaks.erase(unit.get_instance_id())
	_multi.clear()
	_nemesis = 0
	_pending = {}
	lines = 0
	voice.forget_deeds()

## A deed of the listener: it waits `settle` seconds (a bigger deed in that time takes its place), then the budget
## decides and the voice says it
func offer(deed: String, extra: Dictionary = {}, settle: float = 0.0) -> void:
	if not DeedLines.DEEDS.has(deed):
		return
	seen += 1
	var now := _gm.match_time
	if not _pending.is_empty():
		held += 1
		if DeedLines.rank(deed) >= DeedLines.rank(str(_pending.deed)):
			return
	_pending = {"deed": deed, "extra": extra, "due": now + settle}
	voice.expect_deed(settle, deed, DeedLines.admits(lines, deed, voice.next_deed_step(deed), now))
	if settle <= 0.0:
		_flush()

func _flush() -> void:
	var due := _pending
	_pending = {}
	var me := voice.listener()
	if me == null:
		return
	var deed := str(due.deed)
	if not DeedLines.admits(lines, deed, voice.next_deed_step(deed), _gm.match_time):
		held += 1
		return
	if voice.deed(deed, me, due.extra).is_empty():
		held += 1
	elif deed.begins_with("flag_"):
		flag_line_at = _gm.match_time

func _wire() -> void:
	var me := voice.listener()
	if me:
		if not _wired.has(me.get_instance_id()):
			_wired[me.get_instance_id()] = true
			me.ability_bandage_used.connect(_on_bandage.bind(me))
		var state := Roles.state(me)
		if state and not _wired.has(state.get_instance_id()):
			_wired[state.get_instance_id()] = true
			state.tool_used.connect(_on_tool.bind(me))
	for cart: Node in get_tree().get_nodes_in_group("mule_carts"):
		if not _wired.has(cart.get_instance_id()) and cart.has_signal("wrecked_by"):
			_wired[cart.get_instance_id()] = true
			cart.connect("wrecked_by", _on_wreck.bind(cart))
	if _flags.is_empty():
		_flags = NetBoot.flags_in_order(get_tree())
		if voice.role == GameManager.NetRole.CLIENT: # offline the voice's director calls flag_changed first
			for point: CapturePoint in _flags:
				point.ownership_changed.connect(func(new_owner: int, old_owner: int) -> void: flag_changed(point, new_owner, old_owner))

func _on_bandage(unit: BaseCharacter) -> void:
	if unit == voice.listener():
		offer("bandage")

func _on_tool(_role_id: StringName, unit: BaseCharacter) -> void:
	if unit == voice.listener():
		offer("tool")

func _on_wreck(by: BaseCharacter, cart: Node) -> void:
	var me := voice.listener()
	if me and by == me and int(cart.get("team")) != int(me.team):
		offer("cart_wreck")

## A flag flipped: the listener's deed when it stands on it and its team took it (alone, or with the crew). True when
## the commander said the deed line (the caller then drops the flag line that would say the same)
func flag_changed(point: CapturePoint, new_owner: int, _old_owner: int) -> bool:
	var me := voice.listener()
	if me == null or point == null or new_owner != int(CapturePoint.owner_for_team(me.team)):
		return false
	var crew: Array = point.blue_occupants if me.team == BaseCharacter.Team.BLUE else point.red_occupants
	if not crew.has(me):
		return false
	var others := crew.filter(func(c: BaseCharacter) -> bool: return c != me and is_instance_valid(c) and not c.health_component.is_dead).size()
	var before := lines
	offer("flag_solo" if others == 0 else "flag_team", _flag_facts(point))
	return lines > before

func _flag_facts(point: CapturePoint) -> Dictionary:
	var def := MapRegistry.active().flag(StringName(point.point_id))
	return {"flag": def.name if def else point.point_name, "flag_letter": def.short_name if def else point.short_name}

func _on_kill(victim: BaseCharacter, killer: BaseCharacter, headshot: bool) -> void:
	if victim == null or not is_instance_valid(victim):
		return
	kills_seen += 1
	var by: BaseCharacter = killer if killer != null and is_instance_valid(killer) and killer != victim else null
	var victim_streak := int(_streaks.get(victim.get_instance_id(), 0))
	_streaks.erase(victim.get_instance_id())
	if by:
		_streaks[by.get_instance_id()] = int(_streaks.get(by.get_instance_id(), 0)) + 1
	var me := voice.listener()
	if me == null:
		return
	if victim == me:
		_multi.clear()
		_nemesis = by.get_instance_id() if by else 0
		if by == null:
			offer("silly_death")
		return
	if by != me or victim.team == me.team:
		return
	var now := _gm.match_time
	var fits := {}
	var extra := {}
	_multi = _multi.filter(func(t: float) -> bool: return now - t <= MULTI_S and t <= now)
	_multi.append(now)
	if _multi.size() >= 3:
		fits["kill_triple"] = true
		_multi.clear()
	elif _multi.size() == 2:
		fits["kill_double"] = true
	var streak := int(_streaks.get(me.get_instance_id(), 0))
	fits["kill_streak"] = streak > 0 and streak % STREAK == 0
	fits["shutdown"] = victim_streak >= SHUTDOWN_STREAK
	fits["first_blood"] = kills_seen == 1
	fits["kill_revenge"] = _nemesis != 0 and victim.get_instance_id() == _nemesis
	if fits["kill_revenge"]:
		_nemesis = 0
	var weapon: Node = me.current_weapon
	fits["kill_keg"] = weapon != null and weapon.get("stats") != null and bool(weapon.get("stats").get("lobbed"))
	var metres := me.global_position.distance_to(victim.global_position)
	fits["kill_long"] = metres >= LONG_M
	fits["kill_close"] = metres <= CLOSE_M
	fits["kill_head"] = headshot
	var up: bool = not me.health_component.is_dead
	fits["kill_air"] = up and not me.is_on_floor()
	fits["kill_clutch"] = up and me.health_component.current_hp <= me.health_component.max_hp * CLUTCH_HP
	for point: CapturePoint in _flags:
		var foes: Array = point.red_occupants if me.team == BaseCharacter.Team.BLUE else point.blue_occupants
		if point.current_owner == CapturePoint.owner_for_team(me.team) and foes.has(victim):
			fits["flag_save" if absf(point.capture_progress) <= SAVE_PROGRESS else "flag_defend"] = true
			extra = _flag_facts(point)
	for deed: String in DeedLines.KILL_ORDER:
		if fits.get(deed, false):
			if deed == "kill_long":
				extra = {"metres": int(metres)}
			elif deed in ["kill_double", "kill_triple", "kill_streak"]:
				extra = {"count": 2 if deed == "kill_double" else (3 if deed == "kill_triple" else streak)}
			elif not deed.begins_with("flag_"):
				extra = {}
			offer(deed, extra, SETTLE_S)
			return

## The drill (`deed_drill`): a hat shot by the listener on a unit of the other team, read as if the game had said it
func _drill() -> void:
	var me := voice.listener()
	var client := get_tree().root.get_node_or_null("NetClient")
	if me == null or client == null:
		return
	for unit in (client.get("units") as Dictionary).values():
		if unit is BaseCharacter and is_instance_valid(unit) and unit != me and (unit as BaseCharacter).team != me.team:
			_on_kill(unit, me, true)
			return
