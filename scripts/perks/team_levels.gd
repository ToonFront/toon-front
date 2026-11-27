class_name TeamLevels
extends Node
# Team levels and perks inside one match (GAME_DESIGN 6, milestone M6). Each team has one XP bar: a trickle that is
# the floor (zero kills still reaches level 2 at 3:00 and level 3 at 6:00) plus what the crew earns from kills,
# assists, flag captures and flag holds. Level 2 offers two of the three minor perks, level 3 two of the three major
# ones; one tap picks, and when nobody picks in PICK_TIMEOUT_S the bots' choice is taken. A bot crew picks at once.
# Everything resets with the match.
#
# The rubber band (GAME_DESIGN 6): the team one level behind earns +50 % XP, the team ahead -30 %. It scales what is
# earned, never the trickle, so the floor holds for both teams. A team is never two levels behind: when the leader
# reaches level 3, a crew still at level 1 is lifted to level 2 at once.
#
# The commander's seam (M8): `leveled` is the moment the enemy commander will answer a crew level. Nothing answers in
# M6; the scripted commander does not listen.
#
# Wired from ONE line in Main. Switches, read once per match:
#   -- perks=on|off            off: no XP, no levels, no perks (the game before M6)
#   -- perks_lead=blue|red     the causal perk gate's forced one-level gap: that team is held one level above the
#                              other team's own level (at most 3); the other team levels by its XP as always
#   TeamLevels.mode_override / lead_override    the same switches for tests, set before the match is booted
#
# Deterministic: it reads the match clock and draws only from the global, seeded RNG (which two of the three cards
# an offer shows).

signal xp_changed(team: int, total_xp: float, level: int)
## A crew reached `level` (2 or 3). The seam for M8's commander answers.
signal leveled(team: int, level: int)
## A crew has a pick to make: `offer` holds two PerkDef; `human` = a human may pick (else the bots took it at once)
signal offer_made(team: int, level: int, offer: Array, human: bool)
signal perk_picked(team: int, perk: PerkDef, by_timeout: bool)

const GROUP := &"team_levels"
const MAX_LEVEL: int = 3
## Total XP at which level 1, 2 and 3 start
const LEVEL_XP: Array[float] = [0.0, 100.0, 200.0]
## The floor: the trickle alone gives level 2 at this match time and level 3 at twice it (GAME_DESIGN 6: 3:00, 6:00)
const TRICKLE_LEVEL2_S: float = 180.0
## Earned XP (scaled by the rubber band). The bot sims kill about 13 times a team a minute and take about 6 flags a
## team a match; these numbers give an even crew about 26 XP a minute on top of the trickle's 33, so level 2 comes
## near 1:40 and level 3 near 3:30: good play is worth a minute or more a level (PROGRESS.md has the measurement).
const KILL_XP: float = 1.5
const ASSIST_XP: float = 0.5
const CAPTURE_XP: float = 3.0
const HOLD_XP_PER_FLAG_S: float = 0.02
const BEHIND_SCALE: float = 1.5
const AHEAD_SCALE: float = 0.7
## Seconds a human has for a pick before the default (the bots' choice) is taken. The research's playtest bar is a
## pick within 3 s; 8 s leaves room for a fight first without leaving the crew unperked for long.
const PICK_TIMEOUT_S: float = 8.0

## Tests: "on" / "off" for the matches booted from now on ("" = the command line, else on)
static var mode_override: String = ""
## Tests: "blue" / "red" = that team is forced one level ahead ("" = the command line, else nobody)
static var lead_override: String = ""

## The team (BaseCharacter.Team) held one level ahead, -1 = none (the causal perk gate)
var forced_lead: int = -1
## Online client: a copy of the server's crew levels (PerkNet fills it). It keeps no XP of its own; a pick is sent.
var mirror: bool = false
var send_pick: Callable = Callable()
## The match server: team -> whether a seated human plays on it (PerkNet sets it); unset = the offline player
var human_on_team: Callable = Callable()
## XP earned by each team (after the rubber band), without the trickle
var earned: Array[float] = [0.0, 0.0]
var level: Array[int] = [1, 1]
## Each team's picked perks, in pick order
var picks: Array = [[], []]
## Each team's open offer (two PerkDef; empty = no pick waiting), the level it is for and its deadline (match time)
var offer: Array = [[], []]
var offer_level: Array[int] = [0, 0]
var offer_deadline: Array[float] = [0.0, 0.0]
## Seconds of match time with a level gap of 0, 1 and 2 between the teams
var gap_seconds: Array[float] = [0.0, 0.0, 0.0]
## Match time at which each team reached level 1, 2, 3 (-1 = not yet)
var level_times: Array = [[0.0, -1.0, -1.0], [0.0, -1.0, -1.0]]

var _match: GameManager = null
var _flags: Array[CapturePoint] = []
var _waiting: Array = [[], []] # levels whose offer waits for the open one
var _hurt_by: Dictionary = {} # victim -> {attacker: true}: who damaged it in this life (assists)

## Called by Main._ready for every match scene, after NetBoot.attach has named the match's role
static func attach(main: Main) -> TeamLevels:
	var gm := main.game_manager
	NetBoot.parse()
	var mode := mode_override if mode_override != "" else str(NetBoot.options.get("perks", "on"))
	if mode == "off":
		return null
	var levels := TeamLevels.new()
	levels.name = "TeamLevels"
	levels._match = gm
	levels.mirror = gm.net_role == GameManager.NetRole.CLIENT
	var lead := lead_override if lead_override != "" else str(NetBoot.options.get("perks_lead", ""))
	levels.forced_lead = {"blue": BaseCharacter.Team.BLUE, "red": BaseCharacter.Team.RED}.get(lead, -1)
	gm.unit_spawned.connect(levels._on_unit_spawned)
	if not levels.mirror:
		gm.unit_killed.connect(levels._on_unit_killed)
	main.add_child(levels)
	if gm.net_role != GameManager.NetRole.SERVER:
		main.hud.add_child(PerkBar.create(levels, gm))
	if gm.net_role != GameManager.NetRole.OFFLINE:
		PerkNet.bind.call_deferred(main, levels) # after NetBoot's deferred calls made the server or client node
	return levels

func _ready() -> void:
	add_to_group(GROUP)
	if mirror:
		return
	for node in get_tree().get_nodes_in_group("capture_points"):
		var flag := node as CapturePoint
		if flag:
			_flags.append(flag)
			flag.ownership_changed.connect(_on_flag_taken)

# ---- the XP bar ------------------------------------------------------------------------------

## The floor's share of a team's XP at match time `t`
static func trickle(t: float) -> float:
	return t * LEVEL_XP[1] / TRICKLE_LEVEL2_S

## The level that `total` XP buys
static func level_for(total: float) -> int:
	var out := 1
	for i in LEVEL_XP.size():
		if total >= LEVEL_XP[i] - 1e-4: # (the trickle lands on the threshold to the frame; float steps must not miss it)
			out = i + 1
	return mini(out, MAX_LEVEL)

func total_xp(team: int) -> float:
	return trickle(_match.match_time) + earned[team]

## The rubber band on earned XP: one level behind x1.5, one level ahead x0.7
func band(team: int) -> float:
	if level[team] < level[1 - team]:
		return BEHIND_SCALE
	if level[team] > level[1 - team]:
		return AHEAD_SCALE
	return 1.0

func earn(team: int, amount: float) -> void:
	if mirror or amount <= 0.0 or level[team] >= MAX_LEVEL:
		return
	earned[team] += amount * band(team)
	xp_changed.emit(team, total_xp(team), level[team])

## How far the team's bar is from its level's start to the next (1.0 at the top level)
func bar_fill(team: int) -> float:
	if level[team] >= MAX_LEVEL:
		return 1.0
	var lo := LEVEL_XP[level[team] - 1]
	var hi := LEVEL_XP[level[team]]
	return clampf((total_xp(team) - lo) / (hi - lo), 0.0, 1.0)

func _physics_process(delta: float) -> void:
	if mirror or _match == null or _match.is_game_over:
		return
	for flag in _flags:
		if flag.current_owner != CapturePoint.OwnerTeam.NEUTRAL:
			earn(_team_of(flag.current_owner), HOLD_XP_PER_FLAG_S * delta)
	_update_levels()
	gap_seconds[absi(level[0] - level[1])] += delta
	for team in 2:
		if offer[team].is_empty():
			continue
		# the time is up, or the human left the crew (a client dropped): the default card, at once
		var late := _match.match_time >= offer_deadline[team]
		if late or not has_human(team):
			_pick(team, PerkTable.bot_choice(offer[team], MapRegistry.active().id), late)

func _update_levels() -> void:
	var target: Array[int] = [maxi(level[0], level_for(total_xp(0))), maxi(level[1], level_for(total_xp(1)))]
	if forced_lead >= 0:
		target[forced_lead] = maxi(target[forced_lead], mini(MAX_LEVEL, target[1 - forced_lead] + 1))
	for team in 2:
		if target[1 - team] - target[team] >= 2:
			# never two levels behind: lifted to one below the leader, and its bar shows that level's start
			target[team] = target[1 - team] - 1
			earned[team] = maxf(earned[team], LEVEL_XP[target[team] - 1] - trickle(_match.match_time))
	for team in 2:
		while level[team] < target[team]:
			level[team] += 1
			level_times[team][level[team] - 1] = _match.match_time
			leveled.emit(team, level[team])
			xp_changed.emit(team, total_xp(team), level[team])
			_waiting[team].append(level[team])
		if offer[team].is_empty() and not _waiting[team].is_empty():
			_offer(team, _waiting[team].pop_front())

# ---- sources of XP ---------------------------------------------------------------------------

static func _team_of(flag_owner: CapturePoint.OwnerTeam) -> int:
	return BaseCharacter.Team.BLUE if flag_owner == CapturePoint.OwnerTeam.BLUE else BaseCharacter.Team.RED

func _on_flag_taken(new_owner: CapturePoint.OwnerTeam, _old_owner: CapturePoint.OwnerTeam) -> void:
	if new_owner != CapturePoint.OwnerTeam.NEUTRAL and not _match.is_game_over:
		earn(_team_of(new_owner), CAPTURE_XP)

func _on_unit_spawned(unit: BaseCharacter) -> void:
	PerkTable.apply_to_unit(unit, picks[unit.team])
	if mirror:
		return
	unit.health_component.damage_taken.connect(_on_hurt.bind(unit))
	unit.ability_bandage_used.connect(_on_bandage.bind(unit))

func _on_hurt(_amount: float, _is_headshot: bool, attacker: Node, victim: BaseCharacter) -> void:
	var by := attacker as BaseCharacter
	if by and by.team != victim.team:
		if not _hurt_by.has(victim):
			_hurt_by[victim] = {}
		_hurt_by[victim][by] = true

func _on_unit_killed(victim: BaseCharacter, killer: BaseCharacter, _is_headshot: bool) -> void:
	var helpers: Dictionary = _hurt_by.get(victim, {})
	_hurt_by.erase(victim)
	if killer == null or not is_instance_valid(killer) or killer.team == victim.team:
		return
	earn(killer.team, KILL_XP)
	for helper in helpers:
		if is_instance_valid(helper) and helper != killer and (helper as BaseCharacter).team == killer.team:
			earn(killer.team, ASSIST_XP)
	if PerkTable.refills_on_kill(picks[killer.team]) and killer.current_weapon and not killer.health_component.is_dead:
		killer.current_weapon.finish_reload()

# ---- perks -----------------------------------------------------------------------------------

func _team_units(team: int) -> Array[BaseCharacter]:
	var out: Array[BaseCharacter] = []
	for unit: BaseCharacter in _match.scores:
		if is_instance_valid(unit) and unit.team == team:
			out.append(unit)
	return out

## True when a human plays on the team (offline: the player's crew), so its pick waits for a tap
func has_human(team: int) -> bool:
	if human_on_team.is_valid():
		return human_on_team.call(team)
	return _team_units(team).any(func(u: BaseCharacter) -> bool: return u.is_player_controlled())

func _offer(team: int, for_level: int) -> void:
	var pool: Array = PerkTable.of_tier(for_level).filter(func(p: PerkDef) -> bool: return not picks[team].has(p))
	while pool.size() > PerkTable.OFFER_SIZE:
		pool.remove_at(randi() % pool.size())
	if pool.is_empty():
		return
	var human := has_human(team)
	offer[team] = pool
	offer_level[team] = for_level
	offer_deadline[team] = _match.match_time + PICK_TIMEOUT_S
	offer_made.emit(team, for_level, pool, human)
	if not human:
		_pick(team, PerkTable.bot_choice(pool, MapRegistry.active().id), false)

## A human's one tap: card 0 or 1 of the team's open offer. False when there is no such card.
func pick_card(team: int, card: int) -> bool:
	if card < 0 or card >= offer[team].size():
		return false
	if mirror:
		if send_pick.is_valid():
			send_pick.call(card)
		return send_pick.is_valid()
	_pick(team, offer[team][card], false)
	return true

## The card the timeout takes for the team's open offer (null when no pick waits)
func default_card(team: int) -> PerkDef:
	return PerkTable.bot_choice(offer[team], MapRegistry.active().id) if not offer[team].is_empty() else null

func _pick(team: int, perk: PerkDef, by_timeout: bool) -> void:
	offer[team] = []
	picks[team].append(perk)
	for unit in _team_units(team):
		PerkTable.apply_to_unit(unit, picks[team])
	var scale := PerkTable.scale_of(picks[team], "capture_rate_scale")
	for flag in _flags:
		flag.team_capture_scale[CapturePoint.owner_for_team(team)] = scale
	perk_picked.emit(team, perk, by_timeout)
	if not _waiting[team].is_empty():
		_offer(team, _waiting[team].pop_front())

func _on_bandage(unit: BaseCharacter) -> void:
	var picked: Array = picks[unit.team]
	unit.bandage_cooldown_timer *= PerkTable.scale_of(picked, "bandage_cooldown_scale")
	var radius := PerkTable.share_radius(picked)
	if radius <= 0.0:
		return
	KitAbilities.share_bandage(unit, radius) # feature kits: Mess Kit heals the second-nearest hurt mate

# ---- the online client's copy (PerkNet) ---------------------------------------------------------

## Takes the server's state of both crews (PerkNet.EV_TEAM_LEVELS): XP, levels, picks, the open offers and their
## time left. Announces what changed by the same signals as the server's own, and puts the picks on this end's units
## (the own unit predicts its reload with them).
func apply_state(state: Dictionary) -> void:
	var t := _match.match_time
	for team in 2:
		earned[team] = float(state.xp[team]) - trickle(t)
		while level[team] < int(state.level[team]):
			level[team] += 1
			level_times[team][level[team] - 1] = t
			leveled.emit(team, level[team])
		var server_picks: Array = state.picks[team].map(func(i: int) -> PerkDef: return PerkTable.table().perks[i])
		if server_picks != picks[team]:
			var fresh: Array = server_picks.filter(func(p: PerkDef) -> bool: return not picks[team].has(p))
			picks[team] = server_picks
			for unit in _team_units(team):
				PerkTable.apply_to_unit(unit, picks[team])
			for perk: PerkDef in fresh:
				perk_picked.emit(team, perk, false)
		var cards: Array = state.offer[team].map(func(i: int) -> PerkDef: return PerkTable.table().perks[i])
		var was: Array = offer[team]
		offer[team] = cards
		offer_deadline[team] = t + float(state.left[team])
		if not cards.is_empty():
			offer_level[team] = cards[0].tier
			if cards != was:
				offer_made.emit(team, offer_level[team], cards, true)
		xp_changed.emit(team, total_xp(team), level[team])
