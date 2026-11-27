class_name OrderGoal
extends RefCounted
# What a squad order means for one bot: BotBrain asks here when it chooses a goal (decide), while it walks
# (navigate) and while it stands guard (hold). Only the goal changes. Seeing an enemy, fighting, the retreat to
# bandage, cover and the stuck watchdog stay BotBrain's own, under every order.
# Two things a bot does only under an order, both while it stands (a squad stands together): it goes to the side of
# a mate close by who is in a fight (_support), and in a quiet moment it bandages itself when it is hurt.
# With no order (null or NONE) every function answers false and the bot does what it always did.

const K := SquadOrder.Kind
## FOLLOW: farther than this from the leader the bot walks to it; nearer than FOLLOW_STOP it stands
const FOLLOW_START: float = 5.0
const FOLLOW_STOP: float = 3.0
## FOLLOW: the leader has moved this far from where the route ends: plan again
const FOLLOW_REPLAN: float = 2.0
const FOLLOW_SLOT_RADIUS: float = 2.0
## On guard, a mate fighting within this distance gets help; the helper stands this far from it
const SUPPORT_RADIUS: float = 14.0
const SUPPORT_SPACING: float = 1.6
const SUPPORT_SLACK: float = 1.4
## On guard and not under threat, a bot at or under this health uses its bandage (it heals 40)
const PATCH_BELOW_HP: float = 60.0
## HOLD: a flag the team holds within this distance is the place to hold; else the bot holds where it stands
const HOLD_FLAG_RANGE: float = 25.0
## FLANK: within this distance of a side lane the bot is in it already and goes straight for the flag
const LANE_NEAR: float = 6.0
## A bot within this distance of a flag's pole stands guard where it is (inside the ring of zone spots)
const GUARD_RADIUS: float = BotBrain.ZONE_SPOT_RADIUS.y + 1.0

## Chooses the bot's goal from its order. False: no order (or one that cannot apply now), the bot chooses alone.
static func decide(brain: BotBrain) -> bool:
	var order := brain.order
	if order == null or order.kind == K.NONE:
		return false
	if order.kind != K.FOLLOW:
		# a mate close by is in a fight: that comes before the walk to a flag
		var aid := _support(brain)
		if aid == Aid.STAND:
			brain.current_state = BotBrain.State.HOLD_ZONE
		if aid != Aid.NONE:
			return true
	var flags := NetBoot.flags_in_order(brain.get_tree())
	var named: CapturePoint = flags[order.flag] if order.flag >= 0 and order.flag < flags.size() else null
	var mine := CapturePoint.owner_for_team(brain.bot_character.team)
	match order.kind:
		K.HOLD:
			var held := _nearest(brain, flags, mine, true)
			if held and _flat(brain.bot_character.global_position, held.global_position) <= HOLD_FLAG_RANGE:
				_guard(brain, held)
			else:
				_stand(brain)
		K.PUSH:
			var objective := _attack_target(brain, flags, mine)
			if objective == null:
				return false
			_guard(brain, objective, true)
		K.FLANK:
			var target := named if named else _attack_target(brain, flags, mine)
			if target == null:
				return false
			var here := brain.bot_character.global_position
			var lane_z := MapRegistry.active().flank_lane_z
			# the lane on the side the way lies on (never a detour to the far lane and back); with the way down the
			# middle of the map, the lane the bot's own dice name
			var lean := (here.z + target.global_position.z) * 0.5
			var side := signf(lean) if absf(lean) > LANE_NEAR * 0.5 else (1.0 if sin(brain._zone_angle) >= 0.0 else -1.0)
			if here.distance_to(target.global_position) <= BotBrain.FLANK_MIN_DISTANCE * 1.25 or absf(here.z - lane_z * side) < LANE_NEAR:
				_guard(brain, target, true)
			else:
				brain.go_to_flag(target, false, side)
		K.FOLLOW:
			var leader := _leader(brain)
			if leader == null:
				return false # the leader is down: fight on alone until it is back
			if _flat(brain.bot_character.global_position, leader.global_position) > FOLLOW_START:
				_plan_follow(brain, leader)
				brain.current_state = BotBrain.State.NAVIGATE
			else:
				_stand(brain)
		K.DEFEND:
			var post := named if named else _nearest(brain, flags, mine, true)
			if post == null:
				return false
			_guard(brain, post)
		K.TAKE_FLAG:
			if named == null:
				return false
			_guard(brain, named, true)
	return true

## Walking under an order. True: handled here (FOLLOW walks to a unit, not to a flag).
static func navigate(brain: BotBrain, delta: float) -> bool:
	if brain.target_flag != null or brain.order.kind == K.NONE:
		return false
	if brain.order.kind != K.FOLLOW:
		# a walk with no flag at its end (to a mate's side, _support): then stand again
		if brain._follow_route(1.0, delta):
			_stand(brain)
		return true
	var leader := _leader(brain)
	if leader == null:
		brain.current_state = BotBrain.State.DECIDE_GOAL
		return true
	var gap := _flat(brain.bot_character.global_position, leader.global_position)
	if gap <= FOLLOW_STOP:
		_stand(brain)
		return true
	if brain._route.is_empty() or _flat(brain._route.back(), leader.global_position) > FOLLOW_REPLAN + FOLLOW_SLOT_RADIUS:
		_plan_follow(brain, leader)
	# a leader that runs is followed at a run; close behind it the bot keeps its travel pace
	if brain._follow_route(1.0 if gap > FOLLOW_START else brain.difficulty.travel_speed_scale, delta):
		_stand(brain)
	return true

## Standing guard under an order. True: handled here (the bot stays for as long as the order stands).
static func hold(brain: BotBrain, delta: float) -> bool:
	var here := brain.bot_character.global_position
	var aid := _support(brain) if brain.order.kind != K.NONE and brain.order.kind != K.FOLLOW else Aid.NONE
	if aid == Aid.WALK:
		return true
	if aid == Aid.STAND:
		brain._scan(delta) # beside the mate, facing what it fights
		return true
	# a quiet moment on guard: a hurt bot patches itself up, so the squad that waited goes again at strength
	var body := brain.bot_character
	if brain.order.kind != K.NONE and body.health_component.current_hp <= PATCH_BELOW_HP and body.bandage_cooldown_timer <= 0.0 and brain._threat_timer <= 0.0:
		RoleBot.bandage(body) # feature kits: a Cook bandages through its E
	match brain.order.kind:
		K.FOLLOW:
			var leader := _leader(brain)
			if leader == null or _flat(here, leader.global_position) > FOLLOW_START:
				brain.current_state = BotBrain.State.DECIDE_GOAL
				return true
		K.HOLD, K.DEFEND:
			var post_known := is_instance_valid(brain.target_flag)
			if (post_known and _flat(here, brain.target_flag.global_position) > CapturePoint.CAPTURE_RADIUS) or (not post_known and brain.order.kind == K.DEFEND):
				brain.current_state = BotBrain.State.DECIDE_GOAL # a fight took it out of the zone: back to the post
				return true
		K.NONE:
			return false
		_:
			# PUSH, FLANK, TAKE_FLAG: hold until the flag is taken, as the bot always did; a bot that helped a
			# mate outside the zone goes back in
			if is_instance_valid(brain.target_flag) and _flat(here, brain.target_flag.global_position) <= CapturePoint.CAPTURE_RADIUS:
				return false
			brain.current_state = BotBrain.State.DECIDE_GOAL
			return true
	brain._scan(delta)
	return true

# ---- helpers ------------------------------------------------------------------------------

# A squad stands together: a bot on guard (or choosing its way) whose mate close by is fighting something it cannot
# see itself (a crest, a wall or the flag pole between) goes to that mate's side and stays there while the fight
# lasts. Without this, guards round a flag die one at a time. WALK: on its way (NAVIGATE is set). STAND: it is there.
enum Aid { NONE, WALK, STAND }
static func _support(brain: BotBrain) -> Aid:
	var me := brain.bot_character
	for node in brain.get_tree().get_nodes_in_group("characters"):
		var mate := node as BaseCharacter
		if mate == null or mate == me or mate.team != me.team or mate.health_component.is_dead:
			continue
		var gap := _flat(mate.global_position, me.global_position)
		if gap > SUPPORT_RADIUS:
			continue
		var mate_brain := mate.get_node_or_null("BotBrain") as BotBrain
		if mate_brain == null or mate_brain.current_state != BotBrain.State.COMBAT or not is_instance_valid(mate_brain.current_target):
			continue
		brain._note_threat(mate_brain.current_target.global_position)
		if gap <= SUPPORT_SPACING + SUPPORT_SLACK:
			return Aid.STAND
		var beside := mate.global_position + Vector3(cos(brain._zone_angle), 0.0, sin(brain._zone_angle)) * SUPPORT_SPACING
		brain._route = [brain._on_navmesh(beside)]
		brain.nav_agent.target_position = brain._route[0]
		brain.current_state = BotBrain.State.NAVIGATE
		return Aid.WALK
	return Aid.NONE

# To the bot's own spot in a flag's zone; a bot already standing by the pole stays where it is. `moves_on`: the
# order is over once the flag is taken (the bot's own guard clock runs), else the bot stays for good
static func _guard(brain: BotBrain, flag: CapturePoint, moves_on: bool = false) -> void:
	var near := _flat(brain.bot_character.global_position, flag.global_position) <= GUARD_RADIUS
	if near and absf(brain.bot_character.global_position.y - flag.global_position.y) < 1.5:
		brain.target_flag = flag
		brain._route.clear()
		if moves_on:
			brain._hold_timer = brain.difficulty.hold_seconds
		brain.current_state = BotBrain.State.HOLD_ZONE
	else:
		brain.go_to_flag(flag, false)

# Stand where you are, watching (HOLD_ZONE with no flag: OrderGoal.hold keeps it there)
static func _stand(brain: BotBrain) -> void:
	brain.target_flag = null
	brain._route.clear()
	brain.current_state = BotBrain.State.HOLD_ZONE

static func _plan_follow(brain: BotBrain, leader: BaseCharacter) -> void:
	brain.target_flag = null
	var slot := leader.global_position + Vector3(cos(brain._zone_angle), 0.0, sin(brain._zone_angle)) * FOLLOW_SLOT_RADIUS
	brain._route = [brain._on_navmesh(slot)]
	brain.nav_agent.target_position = brain._route[0]

# The unit a FOLLOW order names, or null when it is gone or down
static func _leader(brain: BotBrain) -> BaseCharacter:
	var command := brain.get_tree().get_first_node_in_group(SquadCommand.GROUP) as SquadCommand
	var leader := command.unit(brain.order.unit) if command else null
	if leader == null or leader == brain.bot_character or leader.health_component.is_dead:
		return null
	return leader

# The nearest flag the team holds (`held`) or does not hold, or null
static func _nearest(brain: BotBrain, flags: Array, mine: CapturePoint.OwnerTeam, held: bool) -> CapturePoint:
	var best: CapturePoint = null
	var best_dist := INF
	for flag: CapturePoint in flags:
		if (flag.current_owner == mine) != held:
			continue
		var dist := _flat(brain.bot_character.global_position, flag.global_position)
		if dist < best_dist:
			best_dist = dist
			best = flag
	return best

# What a PUSH goes for: the nearest flag not held; with every flag held, a contested one, else the nearest
static func _attack_target(brain: BotBrain, flags: Array, mine: CapturePoint.OwnerTeam) -> CapturePoint:
	var target := _nearest(brain, flags, mine, false)
	if target:
		return target
	for flag: CapturePoint in flags:
		if flag.is_contested:
			return flag
	return _nearest(brain, flags, mine, true)

static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()
