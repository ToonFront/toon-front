class_name SiegeDirector
extends Node
# The Director of a Harbour Siege wave (GAME_DESIGN 9.3; the Left 4 Dead director): a fixed spawn budget a wave, metered
# by the crew's intensity so a wave builds, peaks, fades and relaxes. Server or offline only.
#
#   BUILD_UP --(team intensity >= 0.8)--> SUSTAIN 3-5 s --> FADE --(intensity < 0.5 and no enemy within 15 m of
#   the crew)--> RELAX 10-20 s --> BUILD_UP ...        a spent budget also turns BUILD_UP into FADE
#   FADE also ends after FADE_MAX_S once nobody fights: no hit either way (a crew member hurt, or an enemy hurt) for
#   QUIET_S. A stand-off held the relax off a whole wave (the relax probe: bosun 8009 wave 2.1, one enemy 13 m from the
#   crew for 45 s, COMBAT both ways, no hit; 5 more FADEs of 37-56 s on nearness alone); a fight that lands hits keeps
#   FADE, so the crew still clears the last enemies before it rests.
#   Boss waves ignore it: the boss and BOSS_FIRST of its escort come at once, the rest one every BOSS_GAP_S.
#
# Team intensity (written down here, feature siege): each crew member keeps an intensity in 0..1.
#   + damage taken / HURT_FULL (80 hp of damage takes a calm mate to the top)
#   + NEAR_RATE a second for each enemy within NEAR_M (12 m): pressure without a hit
#   = 1 when the mate goes down
#   - DECAY a second, always; DECAY_CALM a second when no enemy is within CALM_M (15 m)
# The team's intensity is the highest of the crew's (the Director protects the most stressed mate, as L4D's does).
# It is logged every tick in the sims (siege_sims.gd).
#
# Spawns: never in view of a crew member, never under 20 m of one (the 9.3 gate). A spot is in view when it lies
# within VIEW_HALF_DEG of a member's facing and the sight line from the member's eyes to the spot's head height is
# clear. The spots are a grid over the map's navmesh, made once a match.

enum Phase { IDLE, BUILD_UP, SUSTAIN, FADE, RELAX }

const HURT_FULL := 80.0
const NEAR_M := 12.0
const NEAR_RATE := 0.05
const DECAY := 0.04
const DECAY_CALM := 0.12
const CALM_M := 15.0
const PEAK := 0.8
const CALM := 0.5
const SUSTAIN_S := Vector2(3.0, 5.0)
const RELAX_S := Vector2(10.0, 20.0)
## A wave keeps time for one relax: with this long left and no relax yet, BUILD_UP fades on its own. 45 s = the
## longest FADE seen (26 s: the crew still clearing the last enemies within 15 m; trial I, deckhand 8000 wave 3.2 got
## only 3.3 s of relax with 30) + SUSTAIN's 5 s + RELAX's 10 s, rounded up.
const RELAX_RESERVE_S := 45.0
## The longest FADE a stand-off holds: 20 s (design note 00:54, "about 20 s"; the reserve above is FADE_MAX_S + SUSTAIN's
## 5 s + RELAX's 10 s + 10 s of the crew still fighting the last enemies)
const FADE_MAX_S := 20.0
## No hit either way for this long is "nobody fights": a crew of 4 in a fight lands a hit about every second (keg probe
## v2: a killed carrier takes 13 hits in its 11.8 s life), so 5 s without one is a stand-off, not a lull in a fight
const QUIET_S := 5.0
const MIN_SPAWN_M := 20.0
const VIEW_HALF_DEG := 60.0
const EYE_H := 1.6
const HEAD_H := 1.6
const GRID_M := 5.0
## Seconds between two spawn groups in BUILD_UP and SUSTAIN, and the size of a group
const SPAWN_GAP_S := 4.0
const GROUP := 2

## A wave's budget (enemies fielded), by tier. The cap on enemies up at once is the horde sheet's (SiegeHorde.alive_cap)
const BUDGET := {SiegeTuning.DECKHAND: 10, SiegeTuning.BOSUN: 14}
const BUDGET_PER_ROUND := 2 # each round's waves field this many more
const BOSS_ESCORT := {SiegeTuning.DECKHAND: 3, SiegeTuning.BOSUN: 5}
## The boss wave's adds arrive staggered (design note 8, trial J): the whole escort at once wiped a Bosun crew (G2, H,
## I: 1.4 and 2.4 wiped in 16-29 s). A focus-fire model (.runs/boss_probe.py; the crew of 4 against the boss at x3 health
## and a full-sheet escort) wipes the crew in 9 s with all 5 at once, 22 s in a plain Bosun wave the crew survives, and
## 29 s with one escort at once and one more every 8 s: every add still comes, never all at once.
const BOSS_FIRST := 1
const BOSS_GAP_S := 8.0

signal fielded(unit: BaseCharacter, at: Vector3)

var mode: HarbourSiegeMode = null
var phase: Phase = Phase.IDLE
var phase_time: float = 0.0
var phase_length: float = 0.0
var budget: int = 0
var spent: int = 0
var boss_wave: bool = false
var relaxed_this_wave: float = 0.0
## Seconds since the last hit either way between the crew and the enemy (FADE_MAX_S, QUIET_S)
var quiet: float = 0.0
## crew member -> intensity
var intensity: Dictionary = {}
var spots: Array[Vector3] = []
var _gap: float = 0.0
## [match_time, team intensity, phase] every tick when `logging` (the sims)
var logging: bool = false
var log_rows: Array = []

func _ready() -> void:
	for unit in mode.crew:
		watch(unit)
	for unit in mode.pool:
		unit.health_component.damage_taken.connect(func(_a: float, _h: bool, _b: Node) -> void: quiet = 0.0)

## A crew member's hurt feeds the intensity from now on (the landing crew, or a seat taken later)
func watch(unit: BaseCharacter) -> void:
	unit.health_component.damage_taken.connect(_on_hurt.bind(unit))

func team_intensity() -> float:
	var top := 0.0
	for unit in intensity:
		top = maxf(top, intensity[unit])
	return top

## A new wave: its budget, and the Director starts building up (a boss wave: everything at once)
func start_wave(round_no: int, boss: bool) -> void:
	boss_wave = boss
	spent = 0
	relaxed_this_wave = 0.0
	_gap = 0.0
	var tier := SiegeTuning.tier()
	budget = BOSS_ESCORT[tier] + 1 if boss else BUDGET[tier] + BUDGET_PER_ROUND * (round_no - 1)
	_enter(Phase.BUILD_UP)

func stop() -> void:
	_enter(Phase.IDLE)

func _enter(p: Phase) -> void:
	phase = p
	phase_time = 0.0
	phase_length = 0.0
	if p == Phase.SUSTAIN:
		phase_length = randf_range(SUSTAIN_S.x, SUSTAIN_S.y)
	elif p == Phase.RELAX:
		phase_length = randf_range(RELAX_S.x, RELAX_S.y)

func _on_hurt(amount: float, _head: bool, _by: Node, unit: BaseCharacter) -> void:
	quiet = 0.0
	intensity[unit] = minf(1.0, float(intensity.get(unit, 0.0)) + amount / HURT_FULL)
	if unit.health_component.is_dead:
		intensity[unit] = 1.0

func _physics_process(delta: float) -> void:
	if mode == null:
		return
	_tick_intensity(delta)
	if logging and phase != Phase.IDLE:
		log_rows.append([snappedf(mode.gm.match_time, 0.01), snappedf(team_intensity(), 0.001), phase])
	if phase == Phase.IDLE:
		return
	phase_time += delta
	quiet += delta
	if boss_wave:
		_spawn_tick(delta)
		return
	match phase:
		Phase.BUILD_UP:
			_spawn_tick(delta)
			var reserve: bool = relaxed_this_wave <= 0.0 and mode.run.left() <= RELAX_RESERVE_S
			if team_intensity() >= PEAK:
				_enter(Phase.SUSTAIN)
			elif spent >= budget or reserve:
				_enter(Phase.FADE)
		Phase.SUSTAIN:
			_spawn_tick(delta)
			if phase_time >= phase_length:
				_enter(Phase.FADE)
		Phase.FADE:
			if (team_intensity() < CALM and not enemy_near_crew(CALM_M)) or (phase_time >= FADE_MAX_S and quiet >= QUIET_S):
				_enter(Phase.RELAX)
		Phase.RELAX:
			relaxed_this_wave += delta
			if phase_time >= phase_length:
				_enter(Phase.BUILD_UP if spent < budget else Phase.FADE)

func _tick_intensity(delta: float) -> void:
	for unit in mode.crew:
		if not is_instance_valid(unit):
			continue
		var i: float = intensity.get(unit, 0.0)
		if unit.health_component.is_dead:
			intensity[unit] = i if mode.downed(unit) else maxf(0.0, i - DECAY * delta)
			continue
		var near := 0
		for enemy in mode.pool:
			if not enemy.health_component.is_dead and _flat(enemy.global_position, unit.global_position) < NEAR_M:
				near += 1
		var calm := not _enemy_within(unit.global_position, CALM_M)
		i += NEAR_RATE * near * delta - (DECAY_CALM if calm else DECAY) * delta
		intensity[unit] = clampf(i, 0.0, 1.0)

func enemy_near_crew(reach: float) -> bool:
	for unit in mode.crew:
		if not unit.health_component.is_dead and _enemy_within(unit.global_position, reach):
			return true
	return false

func _enemy_within(at: Vector3, reach: float) -> bool:
	for enemy in mode.pool:
		if not enemy.health_component.is_dead and _flat(enemy.global_position, at) < reach:
			return true
	return false

# ---- spawning --------------------------------------------------------------------------------------

func _spawn_tick(delta: float) -> void:
	_gap -= delta
	if _gap > 0.0 or spent >= budget:
		return
	var up := mode.pool.filter(func(e: BaseCharacter) -> bool: return not e.health_component.is_dead).size()
	var horde := SiegeTuning.horde()
	var cap: int = horde.alive_cap + (2 if boss_wave else 0)
	var room := mini(cap - up, budget - spent)
	if boss_wave:
		room = mini(room, 1 + BOSS_FIRST if spent == 0 else 1) # the boss and its first escort, then one at a time
	else:
		room = mini(room, GROUP)
	if room <= 0:
		return
	_gap = BOSS_GAP_S if boss_wave else SPAWN_GAP_S
	var target := mode.carrier_target()
	for n in room:
		var unit := mode.next_benched()
		var carrier := mode.wants_carrier(spent, boss_wave)
		var at := pick_spot(target.global_position if target else HarbourSiegeMode.BOAT_ZONE, SiegeCarriers.MIN_SPAWN_M if carrier and target else 0.0)
		if unit == null or not at.is_finite():
			return
		mode.field(unit, at + Vector3(0.0, 0.6, 0.0), _yaw_toward(at, target.global_position if target else HarbourSiegeMode.BOAT_ZONE))
		spent += 1
		horde.dress(unit, not carrier and not boss_wave) # fodder; a carrier and the boss wave at full strength
		if carrier:
			mode.make_carrier(unit, target, boss_wave and spent == 1)
		fielded.emit(unit, at)

## A spawn spot for an enemy headed for `goal`: out of every crew member's view and 20 m or more from each,
## the nearer to `goal` the likelier (the nearest third of the valid spots, at random). INF when none is valid.
## `min_m`: none nearer `goal` than this (a carrier: SiegeCarriers.MIN_SPAWN_M); the farthest valid spot when none is.
func pick_spot(goal: Vector3, min_m: float = 0.0) -> Vector3:
	if spots.is_empty():
		_make_spots()
	var ok: Array[Vector3] = []
	for spot in spots:
		if spot_valid(spot):
			ok.append(spot)
	if ok.is_empty():
		return Vector3.INF
	var far := ok.filter(func(s: Vector3) -> bool: return _flat(s, goal) >= min_m)
	if far.is_empty():
		ok.sort_custom(func(a: Vector3, b: Vector3) -> bool: return _flat(a, goal) > _flat(b, goal))
		return ok[0]
	ok.assign(far)
	ok.sort_custom(func(a: Vector3, b: Vector3) -> bool: return _flat(a, goal) < _flat(b, goal))
	return ok[randi() % maxi(1, ok.size() / 3)]

func spot_valid(spot: Vector3) -> bool:
	for unit in mode.crew:
		if not is_instance_valid(unit):
			continue
		if _flat(unit.global_position, spot) < MIN_SPAWN_M:
			return false
		if not unit.health_component.is_dead and sees(unit, spot):
			return false
	return true

## Whether `unit` could see a toon standing at `spot`: inside its view cone and with a clear sight line
func sees(unit: BaseCharacter, spot: Vector3) -> bool:
	var eye := unit.global_position + Vector3(0.0, EYE_H, 0.0)
	var to := spot + Vector3(0.0, HEAD_H, 0.0) - eye
	var facing := -unit.global_basis.z
	var flat_to := Vector2(to.x, to.z)
	if flat_to.length() < 0.01:
		return true
	if absf(rad_to_deg(Vector2(facing.x, facing.z).angle_to(flat_to))) > VIEW_HALF_DEG:
		return false
	var q := PhysicsRayQueryParameters3D.create(eye, eye + to, 1)
	return unit.get_world_3d().direct_space_state.intersect_ray(q).is_empty()

func _make_spots() -> void:
	var def := MapRegistry.active()
	var nav: RID = get_viewport().find_world_3d().navigation_map
	var x := -def.play_half_x + 3.0
	while x <= def.play_half_x - 3.0:
		var z := def.play_north + 3.0
		while z <= def.play_south - 3.0:
			var probe := Vector3(x, 10.0, z)
			var p := NavigationServer3D.map_get_closest_point(nav, probe)
			if Vector2(p.x - x, p.z - z).length() < 0.5:
				spots.append(p)
			z += GRID_M
		x += GRID_M

func _yaw_toward(from: Vector3, to: Vector3) -> float:
	var d := to - from
	return atan2(-d.x, -d.z)

static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()
