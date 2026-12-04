class_name RoleBot
extends RefCounted
# How a bot uses its role's tool. BotBrain calls tick() once a physics frame (one line); the brain's own states
# (navigate, fight, hold, cover) stay its own, this only reads them and presses button 1 at a good moment:
#   Lookout  an enemy it sees, in spyglass range and not yet spotted by its team: spot it (it sees them first)
#   Cook     mates in reach of a pot are hurt: a hurt human mate first (bot contract B7), else enough missing health
#   Sapper   guarding a flag, or in a fight at range: a wall toward the enemy (it digs in)
#   Boarder  on its way to a flag, when the grapnel gets it over a wall or up a ledge that much nearer
# No dice: the same match gives the same uses.
# D20 (GAME_DESIGN 5, "A job and a home range"): a bot also fights from inside its role's home range (RoleCombat
# "home"). BotBrain asks reach() how far it takes a fight and calls keep_range() each fight frame (one line each).

const S := BotBrain.State
## A bot looks at its tool this often (not every frame: the checks cast rays)
const THINK_SECONDS: float = 0.25
## Cook: a human mate below this health, inside the ring, gets a pot at once (B7: the nearest human first)
const HUMAN_HURT_HP: float = 75.0
## Cook: else a pot when the mates inside the ring (the Cook too) miss this much health together
const CREW_MISSING_HP: float = 60.0
## Sapper: a fight nearer than this is no time to build
const SAPPER_MIN_RANGE: float = 8.0
## Boarder: a grapnel is worth it when it lands at least this much nearer the flag (flat metres)
const BOARDER_GAIN: float = 3.0
const BOARDER_FLAG_RANGE: float = 40.0
## Lookout: an enemy nearer than this is a fight, not a spot
const LOOKOUT_MIN_RANGE: float = 10.0
## A bot steers for the middle of its home band: this share of the band's width stays off each edge
const BAND_MARGIN: float = 0.2
## Out of its band a bot moves along the line to the target with this weight (the strafe keeps its own, 0.6 normal)
const BAND_PUSH: float = 0.8
## Beyond the band's far edge times this, a bot holds fire and only closes in: its main weapon is not for that range
## (only the Boarder meets it: the others take no fight that far, reach() is at least their far edge)
const FIRE_REACH: float = 1.25
## Feature kits (BRIEF step 4): the gadget (E) and the big moment (Q)
## Boarder: barge a foe it fights within this (the barge's own reach)
const BARGE_AT: float = KitAbilities.BARGE_DISTANCE
## Cook: bandage when it, or a mate within the bandage reach, is below this share of health
const BANDAGE_BELOW: float = 0.7
## Sapper and Lookout: a mine or a bell on the flag it holds, or on the way in within this of its target flag
const APPROACH_RANGE: float = 14.0
## Big moment: when full and this many foes are within MOMENT_AREA, or on a contested flag
const MOMENT_FOES: int = 2
const MOMENT_AREA: float = 15.0

static func tick(brain: BotBrain, delta: float) -> void:
	var unit := brain.bot_character
	var state := Roles.state(unit)
	RifleCharge.step(unit, brain.current_state == S.COMBAT and BotArms.aiming(brain), delta) # lane deadeye: a bot's Long Rifle obeys the same charge
	if not unit.health_component.is_dead: CutlassBot.face_run(brain, delta) # lane cutlass: a bot that hears an enemy CUTLASS RUN faces the call
	if state == null or state.role == null or unit.health_component.is_dead or state.pull != null:
		return
	state.kit_think -= delta
	if state.kit_think <= 0.0 and state.role.gadget != null:
		state.kit_think = THINK_SECONDS
		_kit(brain, state)
	state.bot_think -= delta
	if state.bot_think > 0.0 or state.tool_cooldown > 0.0:
		return
	state.bot_think = THINK_SECONDS
	match state.role.id:
		&"lookout":
			_lookout(brain, state)
		&"cook":
			_cook(state)
		&"sapper":
			_sapper(brain, state)
		&"boarder":
			_boarder(brain, state)

## How far a bot takes a fight: its sheet's engagement range, or its role's far edge when that is farther (a Lookout
## fights out to 50 m). The brain picks and drops targets by this.
static func reach(brain: BotBrain) -> float:
	var home := _home(brain.bot_character)
	return maxf(brain.difficulty.engagement_range, home.y)

## Each fight frame, after the brain's own strafe: beyond the band's inner part close in (a Boarder rushes), inside it
## back off (a Lookout gives ground), in it only strafe. Past FIRE_REACH of the far edge, hold fire.
static func keep_range(brain: BotBrain, dist: float, toward: Vector3) -> void:
	if DeadeyeBot.hunt(brain, dist, toward): # lane deadeye: a Corsair's knife half (a stab, or the cloaked run in)
		return
	var home := _home(brain.bot_character)
	if home.y <= 0.0:
		return
	var margin := (home.y - home.x) * BAND_MARGIN
	var move := toward.cross(Vector3.UP) * brain.strafe_direction * brain.difficulty.combat_speed_scale
	if dist > home.y - margin:
		move += toward * BAND_PUSH
	elif dist < home.x + margin:
		move -= toward * BAND_PUSH
	brain._wish_velocity = BotBounds.keep_in(brain.bot_character.global_position, move * BaseCharacter.RUN_SPEED)
	if dist > home.y * FIRE_REACH: # the sidearm too: a bot runs in to fight at home (D20 gate 6, feature botwire)
		brain.burst_pause_timer = maxf(brain.burst_pause_timer, 0.1)

## The unit's role's home band (min, max metres); zero when it has no role or a suite pins the base body
static func _home(unit: BaseCharacter) -> Vector2:
	var state := Roles.state(unit)
	if state == null or state.role == null or RoleBody.neutral:
		return Vector2.ZERO
	return RoleCombat.of(state.role.id).get("home", Vector2.ZERO)

static func _lookout(brain: BotBrain, state: RoleState) -> void:
	var unit := state.unit
	var eye := RoleTools.eye(unit)
	var board := unit.get_tree().get_first_node_in_group(SpotBoard.GROUP) as SpotBoard
	var facing := -unit.global_basis.z
	var half_cone := cos(deg_to_rad(brain.difficulty.view_cone_deg) * 0.5)
	# Main's ruling D-4, one sim rule: within Spyglass.RANGE the bot's F marks through cover like a human's (this is
	# what shows a human the foes his bot mates found); beyond it the mark needs sight, as the tool does. A foe behind
	# cover goes first: that mark tells the team something nobody sees (the brief's "new information" bar). A foe in
	# plain sight is marked only when he is the bot's own target in a fight (the 1.15x on the foe he snipes).
	var seen: BaseCharacter = null
	var hidden: BaseCharacter = null
	for node in unit.get_tree().get_nodes_in_group("characters"):
		var other := node as BaseCharacter
		if other == null or other.team == unit.team or other.health_component.is_dead:
			continue
		if board and board.is_spotted(other, unit.team):
			continue
		var to := other.global_position - unit.global_position
		var flat := Vector3(to.x, 0.0, to.z)
		if flat.length() < LOOKOUT_MIN_RANGE or flat.length() > Spyglass.SIGHT_RANGE or facing.dot(flat.normalized()) < half_cone:
			continue
		if brain.has_line_of_sight(other):
			if other == brain.current_target and brain.current_state == S.COMBAT and not RoleBody.neutral: # the base body (a suite) has no 1.15x snipe
				seen = other # the foe he snipes: the mark's 1.15x
		elif flat.length() <= Spyglass.RANGE:
			hidden = other
			break
	var pick := hidden if hidden else seen
	if pick:
		var chest := pick.global_position + Vector3(0.0, 1.1, 0.0)
		state.use_tool(eye, (chest - eye).normalized())

static func _cook(state: RoleState) -> void:
	var unit := state.unit
	if not unit.is_on_floor():
		return
	var missing := 0.0
	for node in unit.get_tree().get_nodes_in_group("characters"):
		var mate := node as BaseCharacter
		if mate == null or mate.team != unit.team or mate.health_component.is_dead:
			continue
		var d := mate.global_position - unit.global_position
		if Vector2(d.x, d.z).length() > StewPot.RADIUS * 0.8 or absf(d.y) > StewPot.REACH_Y:
			continue
		var hp := mate.health_component.current_hp
		if mate.is_player_controlled() and hp < HUMAN_HURT_HP:
			state.use_tool(unit.global_position, -unit.global_basis.z)
			return
		missing += mate.health_component.max_hp - hp
	if missing >= CREW_MISSING_HP:
		state.use_tool(unit.global_position, -unit.global_basis.z)

static func _sapper(brain: BotBrain, state: RoleState) -> void:
	var unit := state.unit
	if not unit.is_on_floor():
		return
	var toward := Vector3.ZERO
	if brain.current_state == S.COMBAT and is_instance_valid(brain.current_target):
		toward = brain.current_target.global_position - unit.global_position
		if Vector2(toward.x, toward.z).length() < SAPPER_MIN_RANGE:
			return
	elif brain.current_state == S.HOLD_ZONE:
		toward = unit.global_position - brain.home_position # the enemy comes from the far side of the map
	else:
		return
	toward.y = 0.0
	if toward.length() > 0.1 and SapperSpot.fair(brain, toward): # never across its own path, never a pocket
		state.use_tool(RoleTools.eye(unit), toward.normalized())

static func _boarder(brain: BotBrain, state: RoleState) -> void:
	var unit := state.unit
	if brain.current_state != S.NAVIGATE or not is_instance_valid(brain.target_flag) or not unit.is_on_floor():
		return
	var goal := brain.target_flag.global_position
	if brain._route.is_empty() or Vector2(brain._route.back().x - goal.x, brain._route.back().z - goal.z).length() > BotBrain.ZONE_SPOT_RADIUS.y + BOARDER_GAIN: return # T-12: its walk ends elsewhere (an order's spot, cover): no hook toward the flag, back over a wall it walked round
	var to := goal - unit.global_position
	var flat := Vector3(to.x, 0.0, to.z)
	if flat.length() > BOARDER_FLAG_RANGE or flat.length() < BOARDER_GAIN * 2.0:
		return
	var eye := RoleTools.eye(unit)
	var dir := flat.normalized()
	var path := Grapnel.plan(unit, eye, dir, true) # a bot lands only where it can walk on (g1: no roof for a bot)
	if path.is_empty():
		return
	var land: Vector3 = path.back()
	var left := Vector2(goal.x - land.x, goal.z - land.z).length()
	if left <= Grapnel.BOT_FLAG_RANGE and left <= flat.length() - BOARDER_GAIN: # g3: only onto ground at the flag it goes for
		state.use_tool(eye, dir)

## E and Q (no dice: the same match gives the same uses). A Boarder barges the foe it fights within 6 m; a Cook
## bandages when it or a mate is hurt; a Sapper mines and a Lookout bells the flag it holds or its approach. Q when
## full and 2+ foes are in the area or the bot stands on a contested flag, aimed at the foes (else at the flag).
static func _kit(brain: BotBrain, state: RoleState) -> void:
	var unit := state.unit
	if state.barge != null:
		return
	var eye := RoleTools.eye(unit)
	if state.moment_ready() and not DeadeyeBot.owns_moment(brain, state): # lane deadeye: the Blackout has its own rule
		var aim: Variant = MomentBot.aim(brain, state, THINK_SECONDS) # lane moments: a bot keeps its Q for a trigger
		if aim != null and state.use_moment(eye, ((aim as Vector3) - eye).normalized()):
			return
	if state.gadget_cooldown > 0.0:
		return
	match state.role.gadget.id:
		&"shoulder_barge":
			var t := brain.current_target
			if brain.current_state == S.COMBAT and is_instance_valid(t) and not t.health_component.is_dead:
				var to := t.global_position - unit.global_position
				if Vector2(to.x, to.z).length() <= BARGE_AT and absf(to.y) < 1.0 and brain.has_line_of_sight(t):
					state.use_gadget(eye, to.normalized())
		&"field_bandage":
			var hc := unit.health_component
			if hc.current_hp < brain.difficulty.retreat_below_hp and brain.current_state != S.RETREAT_BANDAGE:
				return # badly hurt: BotBrain breaks off this frame and bandages on the way (RoleBot.bandage)
			var mate := KitAbilities.nearest_hurt_mate(unit, KitAbilities.BANDAGE_MATE_RADIUS)
			if hc.current_hp < hc.max_hp * BANDAGE_BELOW or (mate and mate.health_component.current_hp < mate.health_component.max_hp * BANDAGE_BELOW):
				state.use_gadget(eye, -unit.global_basis.z)
		&"slip_away": # lane deadeye: a foe is close: slip away (scripts/roles/deadeye_bot.gd)
			if DeadeyeBot.wants_cloak(brain):
				state.use_gadget(eye, -unit.global_basis.z)
		&"keg_mine", &"signal_bell":
			if unit.is_on_floor() and (brain.current_state == S.HOLD_ZONE or _near_flag(brain, APPROACH_RANGE)) and (state.role.gadget.id != &"keg_mine" or KegLob.bot_ready(brain)):
				state.use_gadget(eye, KegLob.bot_dir(brain, eye) if state.role.gadget.id == &"keg_mine" else -unit.global_basis.z) # T-2: the ring's edge, the foes' side

## The foes of `foes` this bot knows of: seen in its view cone, heard, spotted for its team or shooting it (BotBrain's
## own rule). A big moment never aims at a foe the bot cannot know of (bot_contract B2: no eyes in the back; a Lookout
## bot's Flare at foes behind it spotted them, and the bot then turned and shot).
static func _known_foes(brain: BotBrain, foes: Array[BaseCharacter]) -> Array[BaseCharacter]:
	var me := brain.bot_character.global_position
	var out: Array[BaseCharacter] = []
	out.assign(foes.filter(func(f: BaseCharacter) -> bool: return brain._notices(f, f.global_position - me, f.global_position.distance_to(me))))
	return out

## The bot stands inside its target flag's ring
static func _on_flag(brain: BotBrain) -> bool:
	return brain.current_state == S.HOLD_ZONE and is_instance_valid(brain.target_flag)

static func _near_flag(brain: BotBrain, metres: float) -> bool:
	if not is_instance_valid(brain.target_flag):
		return false
	var to := brain.target_flag.global_position - brain.bot_character.global_position
	return Vector2(to.x, to.z).length() <= metres

## Where a big moment points: the middle of the foes near, else the flag (chest height); null: nowhere
static func _aim_at(foes: Array[BaseCharacter], brain: BotBrain) -> Variant:
	if not foes.is_empty():
		var mid := Vector3.ZERO
		for f in foes:
			mid += f.global_position
		return mid / foes.size() + Vector3(0.0, 1.1, 0.0)
	if is_instance_valid(brain.target_flag):
		return brain.target_flag.global_position + Vector3(0.0, 1.1, 0.0)
	return null

## A bot's own bandage (BotBrain's retreat, OrderGoal's patch-up on guard). A Cook's goes through its kit (E): the kit's
## cooldown, gadget_used and the hurt mate within 6 m. A direct use_bandage() skipped all three, and the kit then let
## the Cook bandage again at once. Any other unit keeps use_bandage() (which refuses a kit role without the bandage).
static func bandage(unit: BaseCharacter) -> void:
	var state := Roles.state(unit)
	if state and state.role and state.role.gadget and state.role.gadget.id == &"field_bandage":
		state.use_gadget(RoleTools.eye(unit), -unit.global_basis.z)
		return
	unit.use_bandage()
