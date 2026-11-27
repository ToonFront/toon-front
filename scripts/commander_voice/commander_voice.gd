class_name CommanderVoice
extends Node
# The commanders speak (GAME_DESIGN 1.2, 4, 9.2; M1 without its gates). Wired from ONE line in Main.
#   director (offline and on the match server): watches the match (the start, the scripted commander's plan, the
#     flags, the ticket bleed, low tickets, crew down) and at each moment picks a line of the bank for that team's
#     commander (CommanderLines.pick) with slots from the fact list only. Offline it hands the line to the local
#     listener; the server sends the bank id and slot values to each client that should hear it (packet 70).
#   listener (offline and on a client): the radio card with the subtitle, and the gibberish voice on the Voice bus.
# Who hears what (audience): each team hears its own commander; it also hears the enemy commander, marked
# intercepted, while the enemy side holds no humans (offline: always, the Smugglers are bots).
# The voice switch for Test 1: `-- voice=character|announcer|off` (default character); the server's choice goes to
# its clients in every line. Both voices pick the same lines at the same moments; the announcer says the plain text.
# It never changes the match: it only reads, it draws no number from the match's seeded RNG (its own RNG picks among
# a moment's lines), and `voice=off` plays the same match (tests/suites/commander_voice.gd, three processes).
# Memory: offline it remembers this device's crew (CommanderMemory; on the device only after the consent "Yes").
# Test switch: `voice_drill=<s>` makes both commanders say their opening line every s seconds (the online check).
# The player's own deeds (feature deeds): on the player's own device (offline and on a net client, never on a server) the
# tap DeedWatch reads the listener's deeds and `deed` makes the listener's commander say a line for one: the next rung
# of that deed's ladder (DeedLines), a line this device has not heard (LineMemory), with the callsign or the role in
# the closed slot {who}. Every line picked is announced on `deed_line`. After a big deed the two commanders heckle
# each other (the feud). A deed line takes the place of quiet chatter (hush); it does not add talk.
# Switch: `-- deeds=on|off` (default on).

const VOICES: Array[String] = ["character", "announcer"]
## Seconds into the match before the opening lines
const START_S: float = 1.5
## The least time between two lines of one commander for the quiet moments (plans, bleed, crew down)
const MIN_GAP_S: float = 6.0
## A chatter moment speaks at most once a match a commander, unless the commander has this many lines for it or more
## (2026-11-25: less chatter, so the deed lines stand out)
const AGAIN_LINES: int = 12
## A side is low on tickets below this share of its start
const LOW_TICKETS_SHARE: float = 0.25
## Units down at once before a commander calls it
const DOWNED_CALL: int = 3
const RNG_SEED: int = 7070
const STANCE_MOMENT := {"attack": "plan_attack", "flank": "plan_flank", "regroup": "plan_regroup", "guard": "plan_guard"}

## A deed line was picked for the listener: the deed id (DeedLines.DEEDS), its ladder step 1-4 and the bank id of the
## line. Emitted once a line, before it reaches the card (the clip scorer reads it)
signal deed_line(deed: String, step: int, line_id: String)

## Tests: the voice of the matches booted from now on ("" = the command line, else character)
static var voice_override: String = ""
## Tests: the deed lines of the matches booted from now on ("" = the command line `deeds`, default on; "off")
static var deeds_override: String = ""
## Tests: the hush after a deed line in seconds (-1 = DeedLines.HUSH_S); the busy-card check runs it at 0 to show it fails
static var hush_override: float = -1.0

var voice: String = "character"
var role: GameManager.NetRole = GameManager.NetRole.OFFLINE
## Every line picked: [match time, team, moment, bank id] (the checks compare it between voices)
var picks: Array = []
## Lines this screen's listener was handed: {id, team, intercepted, announcer, text}
var heard: Array = []
## Lines spoken (a voice stream played)
var spoken: int = 0
var card: RadioCard = null
var audio: AudioStreamPlayer = null
## The radio click (a chatter line ended early for a deed line) and how often it played
var click: AudioStreamPlayer = null
var clicks: int = 0
var drill_seconds: float = 0.0
## The deed tap (null: deed lines are off, or this is a match server)
var watch: DeedWatch = null
## Quiet chatter lines held back because a deed line took their place
var hushed: int = 0

var _main: Node = null
var _gm: GameManager = null
var _command: SquadCommand = null
var _lines: Array = []
var _player: Player = null
var _flags: Array = []
var _started: bool = false
var _rng: Array[RandomNumberGenerator] = []
var _last_at: Array[float] = [-INF, -INF] # a team's last line
var _said_at: Array[Dictionary] = [{}, {}] # team -> cooldown key -> match time
var _once: Array[Dictionary] = [{}, {}]
var _moment_lines: Dictionary = {} # "commander|moment" -> lines in the bank
var _last_id: Array[Dictionary] = [{}, {}] # team -> moment -> last bank id
var _stance: Array = [["", -1], ["", -1]] # what each commander last planned (a plan key)
var _plan_due: Array = [null, null] # a plan change still to be said
var _bleeding: Array[bool] = [false, false]
var _downed_called: Array[bool] = [false, false]
var _route: String = "" # the first flag this device's crew took (memory)
var _next_drill: float = 0.0
var _deed_rng := RandomNumberGenerator.new()
var _deed_counts: Dictionary = {} # deed -> lines said for it this match (the ladder)
var _deed_at: float = -INF # the last deed line, and the weight of its deed
var _deed_weight: int = 0
var _hush_until: float = -INF
var _feud_due: float = INF
var _feud_at: float = -INF
var _feud_turn: int = 0
var _feud_who: String = ""

static func attach(main: Node) -> CommanderVoice:
	NetBoot.parse()
	var asked := voice_override if voice_override != "" else str(NetBoot.options.get("voice", "character"))
	if asked == "off":
		return null
	var node := CommanderVoice.new()
	node.name = "CommanderVoice"
	node.voice = asked if asked in VOICES else "character"
	node._main = main
	node._gm = main.get_node("GameManager") as GameManager
	node.role = node._gm.net_role
	node.drill_seconds = float(NetBoot.options.get("voice_drill", "0"))
	main.add_child(node)
	return node

func _ready() -> void:
	_lines = CommanderBank.all_lines()
	if role != GameManager.NetRole.SERVER:
		LineMemory.load_device()
	LineMemory.next_match()
	if role != GameManager.NetRole.SERVER:
		_add_listener()
		var deeds := deeds_override if deeds_override != "" else str(NetBoot.options.get("deeds", "on"))
		if deeds != "off":
			_deed_rng.seed = RNG_SEED + 2
			watch = DeedWatch.new()
			watch.name = "DeedWatch"
			watch.voice = self
			add_child(watch)
	if role == GameManager.NetRole.CLIENT:
		set_physics_process(false) # the server picks: a client only listens
		return
	for team in 2:
		var rng := RandomNumberGenerator.new()
		rng.seed = RNG_SEED + team
		_rng.append(rng)
	_command = _main.get_node_or_null("SquadCommand") as SquadCommand
	_gm.player_spawned.connect(func(p: Player) -> void: _player = p)
	_gm.bleed_rates_updated.connect(_on_bleed)
	_gm.tickets_updated.connect(_on_tickets)
	_gm.unit_killed.connect(_on_unit_killed)
	_gm.unit_respawned.connect(_on_unit_respawned)
	_gm.match_ended.connect(_on_match_ended)
	if role == GameManager.NetRole.OFFLINE:
		CommanderMemory.load_device()

func _add_listener() -> void:
	var hud := _main.get_node_or_null("HUD")
	if hud == null:
		return
	card = RadioCard.new()
	hud.add_child(card)
	audio = AudioStreamPlayer.new()
	audio.name = "VoicePlayer"
	audio.bus = GibberishVoice.ensure_bus()
	add_child(audio)
	VoiceAudio.prepare_radio(audio)
	click = AudioStreamPlayer.new()
	click.name = "ClickPlayer"
	click.bus = audio.bus
	click.stream = VoiceAudio.click_stream()
	click.volume_db = VoiceAudio.CLICK_DB
	add_child(click)
	card.line_shown.connect(_speak_aloud)
	card.line_cut.connect(_stop_aloud)
	card.line_dropped.connect(func(entry: Dictionary) -> void: LineMemory.forget(str(entry.get("id", ""))))

func _exit_tree() -> void:
	if role != GameManager.NetRole.SERVER:
		LineMemory.store()

# ---- who hears what -----------------------------------------------------------------------------

## 0: the listener does not hear a line of `line_team`'s commander; 1: as its own; 2: intercepted (the line's side
## holds no humans)
static func audience(line_team: int, listener_team: int, humans_on_line_team: int) -> int:
	if line_team == listener_team:
		return 1
	return 2 if humans_on_line_team == 0 else 0

## The server's sends for one line: listeners [{peer, team}] (the seated humans) -> [{peer, intercepted}]
static func route(line_team: int, listeners: Array) -> Array:
	var humans := 0
	for l: Dictionary in listeners:
		humans += int(l.team == line_team)
	var out: Array = []
	for l: Dictionary in listeners:
		var hears := audience(line_team, int(l.team), humans)
		if hears > 0:
			out.append({"peer": l.peer, "intercepted": hears == 2})
	return out

## A decoded packet 70 as a line for the card ({} when it names no line of `lines`, or a slot is not clean)
static func line_from_wire(packet: Dictionary, lines: Array) -> Dictionary:
	if packet.is_empty() or not packet.has("id"):
		return {}
	var line := CommanderLines.find(lines, str(packet.id))
	if line.is_empty() or CommanderCast.team_of(str(line.commander)) != int(packet.team):
		return {}
	return CommanderLines.fill(line, packet.slots)

# ---- the director ---------------------------------------------------------------------------------

func _physics_process(_delta: float) -> void:
	if _gm.is_game_over:
		return
	var now := _gm.match_time
	if _flags.is_empty() and now > 0.0:
		_flags = NetBoot.flags_in_order(get_tree())
		for index in _flags.size():
			(_flags[index] as CapturePoint).ownership_changed.connect(_on_flag.bind(index))
	if not _started and now >= START_S:
		_started = true
		_open_match()
	if not _started:
		return
	if drill_seconds > 0.0 and now >= _next_drill:
		_next_drill = now + drill_seconds
		for team in 2:
			speak(team, "match_start", {}, true)
	_follow_plans(now)

func _open_match() -> void:
	var memory := CommanderMemory.facts() if role == GameManager.NetRole.OFFLINE and is_instance_valid(_player) else {}
	for team in 2:
		if memory.is_empty():
			speak(team, "match_start")
		else:
			speak(team, "memory_crew" if team == _player.team else "memory_rival", memory)

# The scripted commander's plan, as it changes: said when the plan cooldown allows, the newest plan only. A new
# objective or a switch between going (attack, flank), regrouping and guarding is a new plan; attack and flank on the
# same flag are one plan (the commander swaps them as the route fills and empties).
func _follow_plans(now: float) -> void:
	if _command == null:
		return
	for team: int in _command.commanders:
		var commander: ScriptedCommander = _command.commanders[team]
		var key := ["go" if commander.stance in ["attack", "flank"] else commander.stance, commander.objective]
		if commander.stance != "" and key != _stance[team]:
			_stance[team] = key
			_plan_due[team] = [commander.stance, commander.objective]
		if _plan_due[team] != null and _may_say(team, STANCE_MOMENT.get(_plan_due[team][0], ""), now):
			var due: Array = _plan_due[team]
			_plan_due[team] = null
			speak(team, STANCE_MOMENT[due[0]], _flag_facts(int(due[1])).merged({"order": due[0]}))

func _on_flag(new_owner: int, old_owner: int, index: int) -> void:
	if _gm.is_game_over:
		return
	var facts := _flag_facts(index)
	if role == GameManager.NetRole.OFFLINE and _route == "" and is_instance_valid(_player) and new_owner == int(CapturePoint.owner_for_team(_player.team)):
		_route = str(facts.get("flag", ""))
	if not _started:
		return
	# the listener's own flag deed goes first: its line names the flag, so that team's flag line is not said too
	var deed_team := -1
	if watch and watch.flag_changed(_flags[index], new_owner, old_owner):
		deed_team = listener().team
	for team in 2:
		var mine := int(CapturePoint.owner_for_team(team))
		if new_owner == mine and team == deed_team:
			continue
		if new_owner == mine:
			speak(team, "flag_taken", facts)
		elif old_owner == mine:
			speak(team, "flag_lost", facts)
		elif old_owner == int(CapturePoint.OwnerTeam.NEUTRAL):
			speak(team, "enemy_took", facts)

func _on_bleed(blue_interval: float, red_interval: float) -> void:
	if not _started:
		return
	var intervals := [blue_interval, red_interval]
	for team in 2:
		var now_bleeding: bool = intervals[team] > 0.0
		if now_bleeding and not _bleeding[team]:
			speak(team, "bleeding")
			speak(1 - team, "pressing")
		_bleeding[team] = now_bleeding

func _on_tickets(blue: int, red: int) -> void:
	if not _started:
		return
	var low := int(_gm.starting_tickets * LOW_TICKETS_SHARE)
	var tickets := [blue, red]
	for team in 2:
		if tickets[team] < low and tickets[team] > 0:
			speak(team, "tickets_low")
			speak(1 - team, "enemy_tickets_low")

func _on_unit_killed(victim: BaseCharacter, _killer: BaseCharacter, _headshot: bool) -> void:
	if not _started or victim == null:
		return
	var team: int = victim.team
	var down := _downed(team)
	if down >= DOWNED_CALL and not _downed_called[team]:
		if not speak(team, "crew_down").is_empty():
			_downed_called[team] = true

func _on_unit_respawned(unit: BaseCharacter) -> void:
	if _downed(unit.team) < DOWNED_CALL:
		_downed_called[unit.team] = false

func _on_match_ended(winner_is_blue: bool) -> void:
	# this device's crew: remembered for the next match (on the device only after "Yes")
	if role == GameManager.NetRole.OFFLINE and is_instance_valid(_player):
		CommanderMemory.remember(_route, (_player.team == BaseCharacter.Team.BLUE) == winner_is_blue)
	if role == GameManager.NetRole.OFFLINE:
		LineMemory.store()

func _downed(team: int) -> int:
	var n := 0
	for unit: BaseCharacter in _gm.scores:
		if is_instance_valid(unit) and unit.team == team and unit.health_component.is_dead:
			n += 1
	return n

## The facts every line of `team` may use, and the flag a moment is about (-1: none)
func facts_for(team: int, extra: Dictionary = {}) -> Dictionary:
	var facts := {
		"flags_held": _gm.flags_held(team),
		"enemy_flags": _gm.flags_held(1 - team),
		"tickets": _gm.blue_tickets if team == 0 else _gm.red_tickets,
		"enemy_tickets": _gm.red_tickets if team == 0 else _gm.blue_tickets,
		"downed": _downed(team),
		"minute": int(_gm.match_time / 60.0),
	}
	facts.merge(extra, true)
	return CommanderFacts.clean(facts)

func _flag_facts(index: int) -> Dictionary:
	if index < 0 or index >= _flags.size():
		return {}
	var point: CapturePoint = _flags[index]
	var def := MapRegistry.active().flag(StringName(point.point_id))
	return {"flag": def.name if def else point.point_name, "flag_letter": def.short_name if def else point.short_name}

func _may_say(team: int, moment: String, now: float) -> bool:
	var rule: Dictionary = CommanderLines.MOMENTS.get(moment, {})
	if rule.is_empty():
		return false
	if _once[team].has(moment) and (rule.get("once", false) or lines_for_moment(CommanderCast.of_team(team), moment) < AGAIN_LINES):
		return false
	var key: String = rule.get("group", moment)
	if now - float(_said_at[team].get(key, -INF)) < float(rule.get("cooldown", 0.0)):
		return false
	if rule.get("quiet", false) and now < _hush_until:
		return false # a deed line took this line's place
	return not rule.get("quiet", false) or now - _last_at[team] >= MIN_GAP_S

## How many bank lines `commander` has for `moment`
func lines_for_moment(commander: String, moment: String) -> int:
	var key := commander + "|" + moment
	if not _moment_lines.has(key):
		_moment_lines[key] = _lines.filter(func(l: Dictionary) -> bool: return l.get("commander") == commander and l.get("moment") == moment).size()
	return int(_moment_lines[key])

## Team `team`'s commander says a line for `moment` if the moment's rules allow it (`force`: the drill); returns the
## line picked ({} for none)
func speak(team: int, moment: String, extra: Dictionary = {}, force: bool = false) -> Dictionary:
	var now := _gm.match_time
	if not force and not _may_say(team, moment, now):
		return {}
	var commander := CommanderCast.of_team(team)
	var line := choose(_lines, commander, moment, facts_for(team, extra), _rng[team], 0, force)
	if line.is_empty():
		return {}
	var rule: Dictionary = CommanderLines.MOMENTS[moment]
	_once[team][moment] = true
	_said_at[team][str(rule.get("group", moment))] = now
	_last_at[team] = now
	_last_id[team][moment] = line.id
	picks.append([snappedf(now, 0.01), team, moment, line.id])
	_deliver(team, line)
	return line

func _deliver(team: int, line: Dictionary) -> void:
	if role == GameManager.NetRole.SERVER:
		_send(team, line)
		return
	if not is_instance_valid(_player):
		return
	var hears := audience(team, _player.team, 0 if _player.team != team else 1)
	if hears > 0:
		hear(team, line, hears == 2, voice == "announcer")

# The server: to each seated human that hears it, the bank id and the slot values
func _send(team: int, line: Dictionary) -> void:
	var server := get_tree().root.get_node_or_null("NetServer") as NetServer
	if server == null:
		return
	var listeners: Array = []
	for c: NetServer.Client in server.clients.values():
		if c.seat >= 0 and c.seat < server.seats.size() and is_instance_valid(server.seats[c.seat]):
			listeners.append({"peer": c.peer, "team": int(server.seats[c.seat].team)})
	for target: Dictionary in route(team, listeners):
		server.transport.send(target.peer, CommanderWire.encode(server.match_id, team, target.intercepted, voice == "announcer", line.id, line.slots))
		server.call("_report", {"event": "voice_sent", "peer": target.peer, "team": team, "intercepted": target.intercepted, "id": line.id})

# ---- the picker -------------------------------------------------------------------------------------

## One line for a commander's moment, filled, that this device has not heard (LineMemory): among the lines whose
## slots all have clean facts, drawn with the voice's own RNG (never the match's). For a deed moment (deed_<id>) at
## ladder `step`: a line written for that deed while a fresh one exists, else a frame that names the deed through
## {deed}. When no fresh line fits: the line heard longest ago, but never one heard in the last
## LineMemory.AGAIN_AFTER matches; then {} (the commander says nothing). A deed is never silent (2026-11-25):
## with no line older than that, a deed moment takes its least recently heard line that was not said in this match.
## `any_line` (the drill) skips the memory. The line picked is noted in the memory. A deed line also carries `deed`
## and `step`.
static func choose(lines: Array, commander: String, moment: String, facts: Dictionary, rng: RandomNumberGenerator, step: int = 0, any_line: bool = false) -> Dictionary:
	var deed := DeedLines.deed_of(moment)
	var pool: Array = []
	if deed != "":
		facts = facts.merged({"deed": DeedLines.word(deed)}, true)
		pool = DeedLines.lines_for(lines, commander, deed, step)
	else:
		for line: Dictionary in lines:
			if line.get("commander") == commander and line.get("moment") == moment:
				pool.append(line)
	var fresh: Array = []
	var frames: Array = []
	var old: Array = []
	# the youngest age a not-fresh line may have, minus one: chatter and the feud skip the last AGAIN_AFTER matches,
	# a deed skips only this match (age 0)
	var floor_age := LineMemory.AGAIN_AFTER if deed == "" else 0
	var oldest := floor_age
	for line: Dictionary in pool:
		var filled := CommanderLines.fill(line, facts)
		if filled.is_empty():
			continue
		var age := LineMemory.age(str(filled.id))
		if any_line or age >= LineMemory.WINDOW:
			(frames if deed != "" and line.get("moment") == DeedLines.ANY else fresh).append(filled)
		elif age > oldest:
			oldest = age
			old = [filled]
		elif age == oldest and age > floor_age:
			old.append(filled)
	var from: Array = fresh if not fresh.is_empty() else (frames if not frames.is_empty() else old)
	if from.is_empty():
		return {}
	var out: Dictionary = from[rng.randi_range(0, from.size() - 1)]
	LineMemory.note(out.id)
	if deed != "":
		out["moment"] = DeedLines.moment(deed)
		out["deed"] = deed
		out["step"] = step
	return out

# ---- the player's own deeds (on the player's device: offline and on a net client) -------------------

## The unit this screen plays (null while there is none)
func listener() -> BaseCharacter:
	if role == GameManager.NetRole.CLIENT:
		var client := get_tree().root.get_node_or_null("NetClient")
		var mine: Variant = client.get("player") if client else null
		return mine as BaseCharacter if mine != null and is_instance_valid(mine) else null
	return _player if is_instance_valid(_player) else null

## The rung the next line for this deed takes (0: the commander has quit this deed for the match)
func next_deed_step(deed_id: String) -> int:
	return DeedLines.next_step(_deed_counts, deed_id)

## The ladder and the gap start again (a deed test; DeedWatch.forget)
func forget_deeds() -> void:
	_deed_counts = {}
	_deed_at = -INF
	_deed_weight = 0

## A deed is settling: quiet chatter waits, and the card keeps free for the deed line. `admitted`: the budget lets
## this deed speak; then, when the ladder and the gap let it too, a chatter line that is up ends now (radio_card)
func expect_deed(settle: float, deed_id: String = "", admitted: bool = false) -> void:
	_hush_until = maxf(_hush_until, _gm.match_time + settle + 1.0)
	if card:
		card.reserve(settle + 0.1, admitted and _deed_may_speak(deed_id, _gm.match_time))

# The ladder and the gap rule of `deed` (the budget is the tap's)
func _deed_may_speak(deed_id: String, now: float) -> bool:
	if not DeedLines.DEEDS.has(deed_id) or next_deed_step(deed_id) == 0:
		return false
	return not (now - _deed_at < DeedLines.DEED_GAP_S and now >= _deed_at and DeedLines.weight(deed_id) <= _deed_weight)

## The listener's commander says a line for the listener's own deed (DeedLines.DEEDS; `extra`: its facts, like the
## flag or the metres): the next rung of that deed's ladder. {} when it says none: not the listener's deed, the
## commander has quit this deed (past the top step), a deed line was said less than DeedLines.DEED_GAP_S ago and this
## deed is no heavier, or no line fits. DeedWatch calls it for the deeds it reads; the budget is the tap's.
func deed(deed_id: String, unit: Node, extra: Dictionary = {}) -> Dictionary:
	if watch == null or not DeedLines.DEEDS.has(deed_id) or unit == null or unit != listener() or _gm.is_game_over:
		return {}
	var now := _gm.match_time
	var weight := DeedLines.weight(deed_id)
	if not _deed_may_speak(deed_id, now):
		return {}
	var step := next_deed_step(deed_id)
	var team := int(unit.get("team"))
	var who := CommanderFacts.who_of(unit)
	var line := choose(_lines, CommanderCast.of_team(team), DeedLines.moment(deed_id), facts_for(team, extra.merged({"who": who}, true)), _deed_rng, step)
	if line.is_empty():
		return {}
	_deed_counts[deed_id] = step
	_deed_at = now
	_deed_weight = weight
	_last_at[team] = now
	_hush_until = maxf(_hush_until, now + _hush_s())
	if (weight >= 2 or step >= 3) and not DeedLines.GENTLE.has(deed_id):
		_feud_due = now + DeedLines.FEUD_AFTER_S
		_feud_who = who
	picks.append([snappedf(now, 0.01), team, line.moment, line.id])
	deed_line.emit(deed_id, step, str(line.id))
	hear(team, line, false, voice == "announcer")
	return line

## The feud: some seconds after a big deed one commander heckles the other by name, in turn the listener's own (a
## gloat that names the player) and the enemy's (a grumble, heard as intercepted; it never names a player)
func _hush_s() -> float:
	return DeedLines.HUSH_S if hush_override < 0.0 else hush_override

func feud_tick(now: float) -> void:
	if now < _feud_due:
		return
	_feud_due = INF
	var me := listener()
	if me == null or now - _feud_at < float(DeedLines.FEUD_RULE.cooldown) or _feud_turn >= DeedLines.FEUD_A_MATCH:
		return
	var gloat := (_feud_turn + LineMemory.match_no) % 2 == 0
	var team: int = me.team if gloat else 1 - me.team
	var line := choose(_lines, CommanderCast.of_team(team), DeedLines.FEUD_GLOAT if gloat else DeedLines.FEUD_GRUMBLE,
		facts_for(team, {"who": _feud_who} if gloat else {}), _deed_rng)
	if line.is_empty():
		return
	_feud_turn += 1
	_feud_at = now
	_hush_until = maxf(_hush_until, now + _hush_s() * 0.5)
	picks.append([snappedf(now, 0.01), team, line.moment, line.id])
	hear(team, line, not gloat, voice == "announcer")

# ---- the listener ---------------------------------------------------------------------------------

## The line reaches this screen: onto the radio card (and its voice)
func hear(team: int, line: Dictionary, intercepted: bool, announcer: bool) -> void:
	var text: String = line.plain if announcer else line.text
	var quiet: bool = (CommanderLines.MOMENTS.get(line.get("moment", ""), {}) as Dictionary).get("quiet", false)
	if quiet and role == GameManager.NetRole.CLIENT and _gm.match_time < _hush_until:
		hushed += 1 # the server's quiet chatter: on this screen a deed line took its place
		return
	var entry := {"id": line.id, "team": team, "commander": CommanderCast.of_team(team), "intercepted": intercepted, "announcer": announcer,
		"text": text, "audio_s": GibberishVoice.seconds_for(text), "moment": str(line.get("moment", "")), "deed": str(line.get("deed", "")),
		"step": int(line.get("step", 0)), "slots": line.get("slots", {}), "priority": 2 if line.has("deed") else (0 if intercepted else 1)}
	entry["sound"] = VoiceAudio.sound_for(_lines, line, announcer) # the rendered voice ({} = the blips)
	if not entry.sound.is_empty():
		entry.audio_s = entry.sound.seconds
	heard.append(entry)
	if card:
		card.enqueue(entry)
	var client := get_tree().root.get_node_or_null("NetClient")
	if role == GameManager.NetRole.CLIENT and client:
		client.call("_report", {"event": "voice_heard", "id": line.id, "team": team, "intercepted": intercepted, "announcer": announcer, "text": text,
			"deed": str(line.get("deed", "")), "step": int(line.get("step", 0))})

## A packet 70 from the server (CommanderWire.receive): checked against this match, this seat's team and the bank
func hear_packet(bytes: PackedByteArray) -> void:
	var packet := CommanderWire.decode(bytes)
	var client := get_tree().root.get_node_or_null("NetClient") as NetClient
	if packet.is_empty() or client == null or packet.match_id != (client.match_id & 0xFF):
		return
	var own_team := int(client.player.team) if client.player and is_instance_valid(client.player) else -1
	if own_team < 0 or (packet.team != own_team and not packet.intercepted) or (packet.team == own_team and packet.intercepted):
		return
	var line := line_from_wire(packet, _lines)
	if not line.is_empty() and watch and line.moment == "flag_taken" and absf(_gm.match_time - watch.flag_line_at) < 3.0:
		return # the listener's own flag deed line said it
	if not line.is_empty():
		hear(packet.team, line, packet.intercepted, packet.announcer)

## A deed line ended a chatter line early, at a word gap: its voice stops there, with the radio click
func _stop_aloud(_entry: Dictionary) -> void:
	if audio == null:
		return
	audio.stop()
	clicks += 1
	if click:
		click.play()
	for other: Node in audio.get_parent().get_children():
		if other is AudioStreamPlayer and other.name == "RadioPlayer":
			(other as AudioStreamPlayer).stop()
			for under: Node in other.get_children():
				if under is AudioStreamPlayer:
					(under as AudioStreamPlayer).stop()

func _speak_aloud(entry: Dictionary) -> void:
	if audio == null:
		return
	if not VoiceAudio.play(audio, entry):
		audio.stream = GibberishVoice.stream_for(entry.text, CommanderCast.voice_of(entry.commander, entry.announcer))
		audio.volume_db = -6.0 if entry.intercepted else 0.0
		audio.play()
	spoken += 1
	# the statistics count radio lines heard (the vote option "The Commander" needs it; the telemetry lane's call)
	var telemetry := get_node_or_null("/root/Telemetry")
	if telemetry and telemetry.has_method("note_commander_line"):
		telemetry.call("note_commander_line")
