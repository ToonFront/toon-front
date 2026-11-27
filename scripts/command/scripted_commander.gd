class_name ScriptedCommander
extends RefCounted
# One team's scripted commander (PRD 3.4): always on, used by every test, and the fallback of the Claude commander
# that will give the same orders. Every few seconds it reads the flags, the tickets and where everybody is, and
# gives each bot of its team one SquadOrder. The plan, in this order:
#   1. a flag the team holds and the enemy threatens, while the squad is elsewhere, keeps one defender (DEFEND),
#      a bot on its way elsewhere too (the threat rule reaches standing orders); it stays until GUARD_SECONDS pass
#      with no enemy near the flag;
#   2. the rest go together for the flag that most improves the ticket bleed for the time it costs (TAKE_FLAG);
#      with the direct route contested, one of a wave that sets out goes down a side lane (FLANK);
#   3. waves: whoever is on its way keeps going until that flag changes owner; the others (back from the dead, or
#      done elsewhere) gather at the nearest flag the team holds (DEFEND) and set out together when they are as many
#      as the enemy at the objective, or GO_WITH of them are up, or all of them: a beaten squad does not go back in
#      one by one;
#   4. with every flag held, the squad guards the front flag.
# Orders are sticky: a living bot's order changes at most every STICKY_SECONDS, unless the flag it names changes
# owner (a bot that fell gets the order for its next life at once).
# Deterministic: it thinks on the match clock and draws its think interval from the seeded global RNG.
# What was measured while it was built (tests/suites/commander.gd, check B; 24 seeded matches a variant against a
# team without a commander): standing guard on two flags and waiting lost (0-25 % of matches won); the same squad
# pressing the enemy's last flag in waves from its front flag won 65-80 %.

const K := SquadOrder.Kind
## Seconds between two thinks: the lowest and the highest, drawn anew each time so the two teams drift apart. The
## map's own (MapDef.commander_think), always within THINK_LIMITS.
const THINK_LIMITS := Vector2(2.0, 4.0)
var think_seconds := THINK_LIMITS
const STICKY_SECONDS: float = 6.0
## An enemy this near a flag the team holds threatens it
const THREAT_RADIUS: float = 26.0
## Units this near a flag are at it
const NEAR_RADIUS: float = 16.0
## A threatened flag's defender stays on it until no enemy has been within THREAT_RADIUS of it for this long (no
## flip-flop between the flag and the attack)
const GUARD_SECONDS: float = 10.0
## An enemy this near the straight line to the objective contests the direct route
const ROUTE_WIDTH: float = 9.0
## The objective is kept unless another flag scores this many times better (no dithering between two flags)
const KEEP_OBJECTIVE: float = 1.3
## A wave sets out with this many up, whatever stands at the objective
const GO_WITH: int = 5
## What any flag is worth besides its bleed (a share of a side's tickets a second): a place to come back to life at
const ANY_FLAG_GAIN: float = 0.0003
## A defender or a flanker is detached only while more than this many bots would still go for the objective
const MIN_ATTACKERS: int = 3
## With the direct route contested this many attackers go down a side lane
const FLANKERS: int = 1
const CHANGE_LOG: int = 400

var team: int = 0
var command: SquadCommand = null
## Match time of the next think
var next_think: float = 0.0
var thinks: int = 0
## unit id -> its standing SquadOrder
var orders: Dictionary = {}
## unit id -> match time its order last changed
var changed_at: Dictionary = {}
## flag index -> match time an enemy was last within THREAT_RADIUS of it while the team held it
var threat_at: Dictionary = {}
## Match time of the plan being made (think sets it; a test may set it)
var clock: float = 0.0
## The flag index of the main effort (-1: none)
var objective: int = -1
## What it last decided, in a word: "attack", "flank", "regroup", "guard" (tests and the later radio lines read it)
var stance: String = ""
## Every order change: [match time, unit id, order as a dictionary, why it came before the sticky time was up:
## "flag" (the flag it named changed owner), "fell" (the bot was down: an order for its next life), or ""]
var changes: Array = []

func _init(squad_command: SquadCommand, for_team: int) -> void:
	command = squad_command
	team = for_team
	var asked := MapRegistry.active().commander_think
	think_seconds = Vector2(clampf(asked.x, THINK_LIMITS.x, THINK_LIMITS.y), clampf(maxf(asked.x, asked.y), THINK_LIMITS.x, THINK_LIMITS.y))

## Drops the standing orders: the next physics frame it plans afresh (the player gave the squad back)
func forget() -> void:
	orders.clear()
	changed_at.clear()
	threat_at.clear()
	next_think = 0.0

func think(now: float) -> void:
	thinks += 1
	var squad := command.squad(team)
	if squad.is_empty() or command.flags.is_empty():
		next_think = now + think_seconds.x # nobody to lead: look again later, and draw no random number for it
		return
	clock = now
	next_think = now + randf_range(think_seconds.x, think_seconds.y)
	var fell := {}
	for member: Array in squad:
		if (member[1] as BaseCharacter).health_component.is_dead and orders.has(member[0]):
			# a bot that fell is no longer on its way anywhere: its next life is planned afresh, at once
			orders.erase(member[0])
			changed_at.erase(member[0])
			fell[member[0]] = true
	var plan := _plan(squad)
	for member: Array in squad:
		var unit_id: int = member[0]
		var wanted: SquadOrder = plan.get(unit_id, null)
		var standing: SquadOrder = orders.get(unit_id, null)
		if SquadOrder.same(wanted, standing):
			continue
		# sticky: a fresh order stands for STICKY_SECONDS, unless the flag it names has changed owner since
		var since: float = now - (changed_at[unit_id] as float) if changed_at.has(unit_id) else INF
		var flipped: bool = standing != null and standing.flag >= 0 and command.flag_changed_at[standing.flag] > (changed_at.get(unit_id, 0.0) as float)
		if since < STICKY_SECONDS and not flipped:
			continue
		orders[unit_id] = wanted
		changed_at[unit_id] = now
		(member[2] as BotBrain).order = wanted
		changes.append([now, unit_id, wanted.to_dict() if wanted else {}, "flag" if since < STICKY_SECONDS else ("fell" if fell.has(unit_id) else "")])
		if changes.size() > CHANGE_LOG:
			changes.pop_front()

# ---- the plan -------------------------------------------------------------------------------

# unit id -> SquadOrder for every bot of the squad ([unit id, unit, brain] each)
func _plan(squad: Array) -> Dictionary:
	var plan := {}
	var flags := command.flags
	var mine := CapturePoint.owner_for_team(team)
	var foes: Array[Vector3] = []
	for other in command.units:
		if is_instance_valid(other) and other.team != team and not other.health_component.is_dead:
			foes.append(other.global_position)
	var held: Array[int] = []
	var open: Array[int] = []
	var foes_at: Array[int] = []
	var threat: Array[int] = []
	var enemy_held := 0
	for index in flags.size():
		var flag: CapturePoint = flags[index]
		var at := 0
		var near := 0
		for foe in foes:
			var dist := _flat(foe, flag.global_position)
			at += int(dist <= NEAR_RADIUS)
			near += int(dist <= THREAT_RADIUS)
		foes_at.append(at)
		threat.append(near)
		if flag.current_owner == mine:
			held.append(index)
		else:
			open.append(index)
			enemy_held += int(flag.current_owner != CapturePoint.OwnerTeam.NEUTRAL)
	var free := squad.duplicate()
	var own_base := command.base(team)
	var enemy_base := command.base(1 - team)
	var by_home: Array = range(flags.size())
	by_home.sort_custom(func(a: int, b: int) -> bool: return _flat((flags[a] as CapturePoint).global_position, own_base) < _flat((flags[b] as CapturePoint).global_position, own_base))
	var up: Array = free.filter(func(member: Array) -> bool: return not (member[1] as BaseCharacter).health_component.is_dead)
	var centre := own_base
	if not up.is_empty():
		centre = Vector3.ZERO
		for member: Array in up:
			centre += (member[1] as BaseCharacter).global_position / up.size()

	# Whoever is on the way to a flag the team does not hold keeps going until it is taken: nobody is marched out
	# and called back (an attack order stands until its flag changes owner).
	var marching: Array = []
	for member: Array in free.duplicate():
		var standing: SquadOrder = orders.get(member[0], null)
		if standing and standing.kind in [K.TAKE_FLAG, K.FLANK] and standing.flag in open and not (member[1] as BaseCharacter).health_component.is_dead:
			marching.append(member)
			plan[member[0]] = standing
			free.erase(member)

	# 1. one defender on a flag the team holds that the enemy threatens while the squad is elsewhere. The threat rule
	# reaches a bot on its way elsewhere too (feature botwire probe: 14 of 17 home flags lost undefended fell while every
	# living bot marched to B). The defender stays until GUARD_SECONDS pass with no enemy near: no flip-flop.
	var alive := func(member: Array) -> bool: return not (member[1] as BaseCharacter).health_component.is_dead
	for index in held:
		if threat[index] > 0:
			threat_at[index] = clock
		if clock - (threat_at.get(index, -INF) as float) >= GUARD_SECONDS:
			continue
		var on_it: Array = free.filter(func(member: Array) -> bool:
			var standing: SquadOrder = orders.get(member[0], null)
			return alive.call(member) and standing != null and standing.kind == K.DEFEND and standing.flag == index)
		var pool: Array = []
		if not on_it.is_empty():
			pool = on_it # the defender already there stays
		elif threat[index] > 0 and free.size() + marching.size() > MIN_ATTACKERS and _flat((flags[index] as CapturePoint).global_position, centre) > NEAR_RADIUS * 1.5:
			pool = (free + marching).filter(alive)
			if pool.is_empty():
				pool = free.duplicate() # nobody up: a bot that is down defends it in its next life
		if pool.is_empty():
			continue
		var pick: Array = _take_nearest(pool, index, K.DEFEND)
		free.erase(pick)
		marching.erase(pick)
		plan[pick[0]] = SquadOrder.make(K.DEFEND, index)

	# 4. every flag held: the squad guards the front flag (the one nearest the enemy's camp)
	if free.is_empty():
		return plan
	if open.is_empty():
		stance = "guard"
		objective = -1
		var front: int = by_home.back()
		for member: Array in free:
			plan[member[0]] = SquadOrder.make(K.DEFEND, front)
		return plan

	# 2. the objective: the open flag with the most bleed gained a second it costs; everybody goes together. The keep
	# margin does not shield the objective from an open flag nearer the camp: the way to the objective leads past it
	# (feature botwire probe: a team walked past its lost home flag, 1.19 times the score of B, to B for minutes).
	var keep := KEEP_OBJECTIVE
	if objective in open and open.any(func(index: int) -> bool: return by_home.find(index) < by_home.find(objective)):
		keep = 1.0
	var best := -1
	var best_score := -INF
	for index in open:
		var score := _score(index, held.size(), enemy_held, own_base) * (keep if index == objective else 1.0)
		if score > best_score:
			best_score = score
			best = index
	objective = best
	var goal: Vector3 = (flags[best] as CapturePoint).global_position

	# 3. Waves. The others (back from the dead, or just done elsewhere) gather at the flag the team holds nearest
	# the objective and go as the next wave when, with those already on their way there, they are as many as the
	# enemy at the objective, or GO_WITH of them are up, or all of them.
	var waiting: Array = free
	var ahead: int = marching.filter(func(member: Array) -> bool: return (plan[member[0]] as SquadOrder).flag == best).size()
	var ready := waiting.filter(func(member: Array) -> bool: return not (member[1] as BaseCharacter).health_component.is_dead).size()
	if not held.is_empty() and ahead + ready < foes_at[best] and ready < mini(waiting.size(), GO_WITH):
		stance = "regroup"
		var rally: int = held[0]
		for index in held:
			if _flat((flags[index] as CapturePoint).global_position, goal) < _flat((flags[rally] as CapturePoint).global_position, goal):
				rally = index
		for member: Array in waiting:
			plan[member[0]] = SquadOrder.make(K.DEFEND, rally)
		return plan

	# the direct route is contested (defenders at the flag, or an enemy on the way to it): FLANKERS of a wave
	# that sets out go down a side lane
	var contested := foes_at[best] >= 2
	for foe in foes:
		if _flat(foe, goal) > NEAR_RADIUS and _flat(foe, centre) > NEAR_RADIUS * 0.5 and _off_line(foe, centre, goal) <= ROUTE_WIDTH:
			contested = true
	var flankers: int = FLANKERS if contested and waiting.size() + ahead > MIN_ATTACKERS else 0
	stance = "flank" if flankers > 0 else "attack"
	waiting = RoleOrders.wave_order(waiting, flankers) # orders map to roles: Lookouts flank (scripts/roles/)
	for slot in waiting.size():
		plan[waiting[slot][0]] = SquadOrder.make(K.FLANK if slot >= waiting.size() - flankers else K.TAKE_FLAG, best)
	RoleOrders.followers(plan, waiting) # orders map to roles: a Cook follows a mate who takes the flag (scripts/roles/)
	return plan

# Takes out of `free` the bot best placed for flag `index`: the nearest one up, a bot that has that order already first
func _take_nearest(free: Array, index: int, kind: SquadOrder.Kind) -> Array:
	var post: Vector3 = (command.flags[index] as CapturePoint).global_position
	var best := 0
	var best_cost := INF
	for slot in free.size():
		var member: Array = free[slot]
		var body := member[1] as BaseCharacter
		var cost := _flat(body.global_position, post) + (40.0 if body.health_component.is_dead else 0.0)
		cost -= RoleOrders.fit_bonus(body, kind) # orders map to roles: a Sapper holds (scripts/roles/)
		var standing: SquadOrder = orders.get(member[0], null)
		if standing and standing.kind == kind and standing.flag == index:
			cost -= 15.0
		if cost < best_cost:
			best_cost = cost
			best = slot
	return free.pop_at(best)

# What taking open flag `index` is worth: the bleed it gains on the enemy and the bleed it stops on the team, each
# as a share of the tickets that side has left (a bleed weighs more on the side with fewer tickets), over the
# seconds it costs from the camp. A flag nearer the camp comes first: the way to a farther one leads past it.
func _score(index: int, held_count: int, enemy_held: int, from: Vector3) -> float:
	var flag: CapturePoint = command.flags[index]
	var enemy_owned := flag.current_owner != CapturePoint.OwnerTeam.NEUTRAL
	var ours := maxf(1.0, command.tickets(team))
	var theirs := maxf(1.0, command.tickets(1 - team))
	var gain := ANY_FLAG_GAIN + (_bleed(held_count + 1) - _bleed(held_count)) / theirs
	if enemy_owned:
		gain += (_bleed(enemy_held) - _bleed(enemy_held - 1)) / ours
	var seconds := _flat(from, flag.global_position) / BaseCharacter.RUN_SPEED + CapturePoint.CAPTURE_TIME_BASE * (2.0 if enemy_owned else 1.0)
	return gain / seconds

# Tickets a second the other side loses to a team that holds `flag_count` flags
static func _bleed(flag_count: int) -> float:
	var interval := GameManager.bleed_interval(flag_count)
	return 1.0 / interval if interval > 0.0 else 0.0

static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

# How far `point` is from the segment a-b, on the ground; INF when it is before a or past b
static func _off_line(point: Vector3, a: Vector3, b: Vector3) -> float:
	var ab := Vector2(b.x - a.x, b.z - a.z)
	var ap := Vector2(point.x - a.x, point.z - a.z)
	var along := ap.dot(ab) / maxf(0.01, ab.length_squared())
	if along < 0.0 or along > 1.0:
		return INF
	return (ap - ab * along).length()
