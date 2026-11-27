class_name HarbourSiegeMode
extends MatchMode
# Harbour Siege, the co-op horde (GAME_DESIGN 9.3; feature siege, M8, pulled before gate T1 by D22). A crew of 4 (humans,
# bots fill) holds the three flags of Lighthouse Point against waves of enemy bots. A room option and an offline
# choice (MatchModes.SIEGE), never the public queue: no map plays it by default.
#
# The map: Lighthouse Point, the one Small map with a built quay (PROGRESS.md, step 1). The crew lands at the boat
# zone on the south quay and extracts from it.
#
# Who runs what: this node is the mode's glue (the crew, the benched enemy pool, the flags); scripts/siege/ holds the
# run (rounds, waves, breaks, the vote), the Director, the carriers and the crew's revives and shop. Only a server
# (or an offline match) runs the rules; a client shows them (SiegeNet).

const MAP_ID := &"lighthouse"
## The boat zone on the south quay: the crew lands here and extracts from here (2 or more humans in it, 9.3)
const BOAT_ZONE := Vector3(0.0, 0.0, 37.0)
const BOAT_RADIUS := 6.0
## Where a benched enemy waits: under the sea, out of every sight line, physics off
const BENCH := Vector3(0.0, -40.0, 90.0)
const CREW_NAMES: Array[String] = ["Dawson", "Miller", "Hayes"]
const POOL_NAMES: Array[String] = ["Richter", "Vance", "Kane", "Brandt", "Graves", "Mallow", "Crane", "Pike", "Sorrel", "Fitch"]
## The crew's landing formation around the boat zone (x, z offsets), facing north toward the flags
const CREW_SLOTS: Array[Vector2] = [Vector2(0.0, 0.0), Vector2(-3.0, -1.0), Vector2(3.0, -1.0), Vector2(0.0, -3.0)]

var crew: Array[BaseCharacter] = []
var pool: Array[BaseCharacter] = []
var siege_flags: Array[CapturePoint] = []
## The run (rounds, waves, breaks, the vote): a child node, server or offline only
var run: SiegeRun = null
## The Director (spawns, metered by the crew's intensity): a child node, server or offline only
var director: SiegeDirector = null
## The crew's downed state and revives: a child node, server or offline only
var crew_lives: SiegeCrew = null
## The crew's salvage this run (one pot for the whole crew)
var salvage_earned: int = 0
## The shop (SiegeShop): what the crew spent from the pot, and each upgrade's level
var salvage_spent: int = 0
var shop_levels: Dictionary = {}

static func _static_init() -> void: # the character chain reaches the siege through SiegeHooks (scripts/siege/siege_hooks.gd)
	SiegeHooks.bot_think = func(brain: BotBrain, seen: BaseCharacter, delta: float) -> bool:
		return SiegeCarriers.think(brain, seen, delta) or SiegeCrew.bot_think(brain, seen, delta)
	SiegeHooks.revive = func(unit: BaseCharacter) -> bool:
		return SiegeCrew.current != null and SiegeCrew.current.press(unit)

func id() -> StringName:
	return MatchModes.SIEGE

func respawn_delay() -> float:
	return INF # nobody comes back by the clock: the Director fields enemies, the crew returns at a break (SiegeCrew)

func spawn_penalty() -> int:
	return 0

func spawns_on_flags() -> bool:
	return false

func setup() -> void:
	SiegeKit.dress(self, BOAT_ZONE) # the longboat and the shop board (tools/world_kit/siege_kit.py)
	if gm.arc:
		gm.arc.time_cap_seconds = 0.0 # a run lasts 15-19 min and ends the match itself: the arc's 15-min cap is off

## The crew of 4 at the boat zone and the benched enemy pool (offline the player is the crew's first seat)
func spawn_units() -> void:
	var slot := func(i: int) -> Vector3:
		return BOAT_ZONE + Vector3(CREW_SLOTS[i].x, 1.0, CREW_SLOTS[i].y)
	if gm.net_role == GameManager.NetRole.SERVER:
		_field(BaseCharacter.Team.BLUE, "Pat", slot.call(0))
	else:
		gm.spawn_player(slot.call(0))
		crew.append(gm.get_children().back())
	for i in CREW_NAMES.size():
		_field(BaseCharacter.Team.BLUE, CREW_NAMES[i], slot.call(i + 1))
	for i in SiegeTuning.POOL:
		_field(BaseCharacter.Team.RED, POOL_NAMES[i % POOL_NAMES.size()], BENCH)
	for unit in crew:
		unit.rotation.y = 0.0
		_seat(unit)
	for unit in pool:
		var brain := unit.get_node_or_null("BotBrain") as BotBrain
		brain.difficulty = SiegeTuning.enemy_sheet()
		bench(unit)
	_hold_flags()
	gm.unit_killed.connect(_on_unit_killed)
	for unit in crew:
		_wire(unit)
	crew_lives = SiegeCrew.new()
	crew_lives.name = "SiegeCrew"
	crew_lives.mode = self
	add_child(crew_lives)
	director = SiegeDirector.new()
	director.name = "SiegeDirector"
	director.mode = self
	add_child(director)
	run = SiegeRun.new()
	run.name = "SiegeRun"
	run.mode = self
	add_child(run)
	if gm.net_role != GameManager.NetRole.CLIENT: # the waves on the radio: the enemy commander's existing plan lines
		var voice := SiegeVoice.new()
		voice.name = "SiegeVoice"
		voice.mode = self
		add_child(voice)
	if gm.net_role == GameManager.NetRole.OFFLINE: # online a client's SiegeView reads the snapshots (SiegeNet)
		var view := SiegeView.new()
		view.mode = self
		add_child(view)
	_crew_leads_itself.call_deferred()

## The crew's bots pick their own flag (steer_bot: one guard flag, together); the scripted commander leads only the
## enemy (9.3: the enemy commander runs the waves). A standing order would come before steer_bot (OrderGoal.decide).
func _crew_leads_itself() -> void:
	var command := get_tree().get_first_node_in_group(SquadCommand.GROUP) as SquadCommand
	if command:
		command.commanders.erase(BaseCharacter.Team.BLUE)
	for unit in crew:
		var brain := unit.get_node_or_null("BotBrain") as BotBrain
		if brain:
			brain.order = null

## `unit` takes a crew seat after the landing (a test swaps the player for a bot; online, a seat taken late)
func adopt(unit: BaseCharacter) -> void:
	if crew.has(unit) or unit.team != BaseCharacter.Team.BLUE:
		return
	crew.append(unit)
	_seat(unit)
	_wire(unit)
	if is_instance_valid(crew_lives):
		crew_lives.watch(unit)
	if is_instance_valid(director):
		director.watch(unit)

## A crew bot plays the ally sheet and calls the boat zone home
func _seat(unit: BaseCharacter) -> void:
	var brain := unit.get_node_or_null("BotBrain") as BotBrain
	if brain:
		brain.difficulty = SiegeTuning.ally_sheet()
		brain.home_position = BOAT_ZONE

func _wire(unit: BaseCharacter) -> void:
	unit.health_component.damage_taken.connect(SiegeCarriers.mirror.bind(unit))
	unit.tree_exiting.connect(_left.bind(unit))

## A crew member that leaves the match (a client gone, a test's swap) leaves the crew and every siege list: their typed
## loops must never meet a freed unit
func _left(unit: BaseCharacter) -> void:
	crew.erase(unit)
	if is_instance_valid(crew_lives):
		crew_lives.forget(unit)
	if is_instance_valid(director):
		director.intensity.erase(unit)

func _field(team: BaseCharacter.Team, unit_name: String, at: Vector3) -> void:
	gm.spawn_bot(team, unit_name, at)
	var unit := gm.get_children().back() as BaseCharacter
	(crew if team == BaseCharacter.Team.BLUE else pool).append(unit)

## The crew holds every flag; enemies on a flag only contest it (a keg takes it: SiegeCarriers). The flags leave the
## GameManager's list, so conquest's ticket bleed never runs: a siege is won and lost by its waves (SiegeRun).
func _hold_flags() -> void:
	siege_flags.assign(gm.capture_points)
	gm.capture_points.clear()
	for flag in siege_flags:
		flag.current_owner = CapturePoint.OwnerTeam.BLUE
		flag.capture_progress = 100.0
		flag.team_can_capture[CapturePoint.OwnerTeam.RED] = false
		flag.update_visuals()

## Takes an enemy off the field: dead without a death (no kill, no respawn clock), parked under the sea
func bench(unit: BaseCharacter) -> void:
	unit.health_component.is_dead = true
	unit.health_component.current_hp = 0.0
	unit._on_died(null)
	unit.global_position = BENCH + Vector3(pool.find(unit) * 2.0, 0.0, 0.0)
	unit.visible = false

## Puts a benched enemy on the field at `at` with a fresh life (the Director's spawn)
func field(unit: BaseCharacter, at: Vector3, yaw: float) -> void:
	gm._respawn_at.erase(unit)
	unit.global_position = at
	unit.rotation.y = yaw
	unit.velocity = Vector3.ZERO
	unit.visible = true
	unit.health_component.reset()
	unit.reset_for_respawn()
	var brain := unit.get_node_or_null("BotBrain") as BotBrain
	if brain:
		brain.reset()
	unit.set_physics_process(true)
	unit.collision_layer = BaseCharacter.TEAM_LAYER[unit.team]
	gm.unit_respawned.emit(unit)

func benched(unit: BaseCharacter) -> bool:
	return pool.has(unit) and unit.health_component.is_dead and not unit.visible

func next_benched() -> BaseCharacter:
	for unit in pool:
		if benched(unit):
			return unit
	return null

func _on_unit_killed(victim: BaseCharacter, _by: BaseCharacter, _head: bool) -> void:
	if not pool.has(victim):
		return
	var keg := SiegeKeg.of(victim)
	salvage_earned += SiegeShop.kill_pay(self, SiegeTuning.SALVAGE_CARRIER if keg else SiegeTuning.SALVAGE_KILL) # the Salvage hook
	if keg:
		keg.drop()
	get_tree().create_timer(SiegeTuning.BENCH_AFTER_S, false).timeout.connect(_bench_fallen.bind(victim))

func _bench_fallen(victim: BaseCharacter) -> void:
	if is_instance_valid(victim) and victim.health_component.is_dead and victim.visible:
		bench(victim)

# ---- the run's questions and its calls (SiegeRun) -----------------------------------------------------

func flags_held() -> int:
	return siege_flags.filter(func(f: CapturePoint) -> bool: return f.current_owner == CapturePoint.OwnerTeam.BLUE).size()

func crew_alive() -> Array[BaseCharacter]:
	var up: Array[BaseCharacter] = []
	for unit in crew:
		if is_instance_valid(unit) and not unit.health_component.is_dead:
			up.append(unit)
	return up

## The whole crew down at once (a downed mate counts as down)
func crew_wiped() -> bool:
	return crew_alive().is_empty()

## The crew's humans (offline the Player; online the seats a client took)
func humans() -> Array[BaseCharacter]:
	var out: Array[BaseCharacter] = []
	for unit in crew:
		if is_instance_valid(unit) and not BotTag.is_bot(unit):
			out.append(unit)
	return out

func in_boat_zone(unit: BaseCharacter) -> bool:
	return not unit.health_component.is_dead and Vector2(unit.global_position.x - BOAT_ZONE.x, unit.global_position.z - BOAT_ZONE.z).length() <= BOAT_RADIUS

## Every flag back to the crew (a lost wave is played again with all three)
func restore_flags() -> void:
	for flag in siege_flags:
		flag.current_owner = CapturePoint.OwnerTeam.BLUE
		flag.capture_progress = 100.0
		flag.update_visuals()

func wave_started() -> void:
	if run.wave_no == 1 and not run.lost.has("%d.1" % run.round_no):
		crew_lives.new_round()
	director.start_wave(run.round_no, run.boss())

func wave_cleared() -> void:
	salvage_earned += SiegeTuning.SALVAGE_BOSS if run.boss() else SiegeTuning.SALVAGE_WAVE
	_clear_field()

func wave_lost() -> void:
	_clear_field()

## A break: the tide pulls the enemies back, the crew raises its colours on every flag again (each wave starts with
## three: the wave is the unit a siege is lost by), and the crew that went down rows back in from the boat
func break_started() -> void:
	_clear_field()
	restore_flags()
	crew_lives.clear()
	for i in crew.size():
		var unit := crew[i]
		if is_instance_valid(unit) and unit.health_component.is_dead:
			field(unit, BOAT_ZONE + Vector3(CREW_SLOTS[i].x, 1.0, CREW_SLOTS[i].y), 0.0)
		if is_instance_valid(unit):
			SiegeShop.fit(self, unit) # a mate fielded again wears the crew's upgrades too

## The free respec: in a break or at the vote a crew member's next role goes on at once (SiegeShop.respec)
func _physics_process(_delta: float) -> void:
	_no_red_cart()
	if run and SiegeShop.is_open(self):
		SiegeShop.respec(self)

## The horde walks (GAME_DESIGN 9.3; design note 2026-11-24): no RED cart in the siege, the crew's blue cart stays.
## The depot (cart lane's) spawns one cart a team at its setup and again only after a wreck or 45 s abandoned, so the
## red one goes the tick it comes and never returns. Server or offline: a client forgets a cart the snapshots drop.
func _no_red_cart() -> void:
	var depot := CartDepot.of(self)
	if depot and gm and gm.net_role != GameManager.NetRole.CLIENT and depot.cart_of_team(BaseCharacter.Team.RED):
		depot.remove(depot.cart_of_team(BaseCharacter.Team.RED))

func _clear_field() -> void:
	director.stop()
	for unit in pool:
		var keg := SiegeKeg.of(unit)
		if keg:
			keg.drop()
		if not benched(unit):
			bench(unit)

# ---- the Director's questions (SiegeDirector) ---------------------------------------------------------

## A downed mate (dead but revivable, SiegeCrew)
func downed(unit: BaseCharacter) -> bool:
	return crew_lives != null and crew_lives.is_downed(unit)

## The crew's bots defend together: four on one flag beat the same four spread over three (Lanchester; agent 5's sims:
## a crew split over the flags was wiped in wave 1 by as many enemies). In DECIDE_GOAL a crew bot goes to the guard
## flag; it holds there while the flag is contested, then picks again. Enemy bots keep conquest's flag logic.
func steer_bot(brain: BotBrain, _delta: float) -> bool:
	if not crew.has(brain.bot_character):
		return false
	var flag := guard_flag()
	if flag == null:
		return false
	brain.go_to_flag(flag)
	return true

## The flag the crew defends together: the one a keg is nearest to; with no keg out, the held flag nearest an enemy up;
## with no enemy up, null (each bot picks its own)
func guard_flag() -> CapturePoint:
	var best: CapturePoint = null
	var best_score := INF
	for enemy in pool:
		if enemy.health_component.is_dead:
			continue
		var keg := SiegeKeg.of(enemy)
		for flag in siege_flags:
			if flag.current_owner != CapturePoint.OwnerTeam.BLUE or (keg and keg.target != flag):
				continue
			var score := SiegeKeg.flat(enemy.global_position, flag.global_position) - (1000.0 if keg else 0.0)
			if score < best_score:
				best_score = score
				best = flag
	return best

## The flag the next enemies head for: one the crew still holds, at random (null when none is held)
func carrier_target() -> CapturePoint:
	var held := siege_flags.filter(func(f: CapturePoint) -> bool: return f.current_owner == CapturePoint.OwnerTeam.BLUE)
	return held[randi() % held.size()] if not held.is_empty() else null

## Whether the next fielded enemy carries a keg (SiegeCarriers: one on the field at a time; the boss)
func wants_carrier(spent: int, boss: bool) -> bool:
	return SiegeCarriers.wants(spent, boss, SiegeKeg.up(pool))

func make_carrier(unit: BaseCharacter, target: CapturePoint, is_boss: bool) -> void:
	if target:
		SiegeCarriers.make(unit, target, is_boss)
