class_name KitAbilities
extends RefCounted
# Feature kits: each role's gadget (E) and big moment (Q). The design owner, 2026-11-25: "each role has three unique abilities,
# none shared". Button 1 stays the role tool (RoleTools). Every effect runs offline and on the server only, from the
# unit's physics frame: no wall clock, no RNG, no read of a visual node (the sim and replay rules). Nothing one-shots
# (the lowest health is 80) and nothing hurts a mate (a knock may move one; damage never).
#
#   Boarder  E Shoulder Barge  a 6 m dash in 0.35 s; the first foe hit takes 15, is knocked back 4 m and staggered 0.6 s (BargeShove)
#            Q Boarding Party  8 s: the Boarder and mates within 8 m capture 2x and move +15 %
#   Cook     E Field Bandage   40 HP over 3 s to the Cook and to the nearest hurt mate within 6 m (the old E); the
#                              Mess Kit perk adds the second-nearest within the same 6 m (share_bandage)
#            Q Pepper Pot      thrown along the crosshair (20 m at most): a 5 m cloud for 5 s, foes in it move -25 %
#                              and spray +50 %; no damage
#   Sapper   E Keg Mine        lobbed where the crosshair points, at most 10 m (KegLob), arms in 1.5 s, one a Sapper,
#                              30 s; a foe on foot within 2.5 m sets it off: 35 (no one-shot) and a launch (KegMine)
#            Q Blazing Barrel  a burning barrel rolled along the crosshair, 25 m down the lane: foes it touches burn
#                              (BaseCharacter.apply_burn_debuff) and are knocked aside
#   Corsair  E Stealth         (id `lookout`; lane deadeye) up to 6 s unseen beyond 6 m, 1.2x pace; a shot or a stab
#                              ends it (SlipAway). The knife is its own key (Knife). The Signal Bell is retired.
#            Q Blackout        (id `flare`) a smoke flare thrown at the crosshair (30 m): 2 s after the call 5 s of
#                              smoke, 10 m wide: foes inside cannot use tool, gadget or Q and are spotted (Flare)

# Shoulder Barge
const BARGE_DISTANCE: float = 6.0
const BARGE_SECONDS: float = 0.35
const BARGE_DAMAGE: float = 15.0
const BARGE_KNOCK: float = 4.0
## A foe this close (flat) to the barging body is hit
const BARGE_REACH: float = 1.1
# Boarding Party
const PARTY_SECONDS: float = 8.0
const PARTY_RADIUS: float = 15.0
const PARTY_CAPTURE: float = 1.5
const PARTY_PACE: float = 1.25
# Field Bandage
const BANDAGE_MATE_RADIUS: float = 6.0
# Pepper Pot
const PEPPER_RANGE: float = 20.0
const PEPPER_RADIUS: float = 5.0
const PEPPER_SECONDS: float = 8.0
const PEPPER_PACE: float = 0.75
const PEPPER_SPREAD: float = 1.5
# Keg Mine
const MINE_REACH: float = 2.5
const MINE_SECONDS: float = 30.0
const MINE_GROUP := &"kit_keg_mines"
# Blazing Barrel
const BARREL_RANGE: float = 25.0
const BARREL_SPEED: float = 10.0
const BARREL_REACH: float = 2.0
const BARREL_KNOCK: float = 3.0
# Signal Bell
const BELL_RADIUS: float = 6.0
const BELL_SECONDS: float = 40.0
# Flare
const FLARE_RANGE: float = 30.0
const FLARE_RADIUS: float = 10.0
const FLARE_SPOT_SECONDS: float = 5.0 # a foe inside stays spotted while the smoke stands (= FLARE_SECONDS; ability_cues reads it)
const FLARE_WINDUP: float = 2.0
const FLARE_SECONDS: float = 5.0
# toon knockback: a push is given over this long, with a hop
const KNOCK_SECONDS: float = 0.3
const KNOCK_HOP: float = 4.5

## A Shoulder Barge in flight (RoleState.barge): the body moves along `dir` until BARGE_DISTANCE or a hit
class Barge extends RefCounted:
	var dir: Vector3 = Vector3.ZERO
	var travelled: float = 0.0
	var hit: BaseCharacter = null

# ---- the buttons ---------------------------------------------------------------------------------------------

static func use_gadget(state: RoleState, origin: Vector3, direction: Vector3) -> bool:
	var unit := state.unit
	match state.role.gadget.id:
		&"shoulder_barge":
			var b := Barge.new()
			b.dir = flat(direction, unit)
			state.barge = b
			KitFx.mark(unit, &"dash", BARGE_SECONDS)
			return true
		&"field_bandage":
			if unit.bandage_cooldown_timer > 0.0:
				unit.bandage_cooldown_timer = 0.0 # the kit's cooldown is the one that counts
			unit.use_bandage()
			if unit.bandage_ticks_remaining <= 0:
				return false
			KitFx.mark(unit, &"heal", BaseCharacter.BANDAGE_TICKS * BaseCharacter.BANDAGE_TICK_INTERVAL)
			var mate := nearest_hurt_mate(unit, BANDAGE_MATE_RADIUS)
			if mate:
				KitFx.mark(mate, &"heal", BaseCharacter.BANDAGE_TICKS * BaseCharacter.BANDAGE_TICK_INTERVAL)
				mate.bandage_ticks_remaining = BaseCharacter.BANDAGE_TICKS
				mate.bandage_tick_timer = BaseCharacter.BANDAGE_TICK_INTERVAL
				KitCharge.heal(unit, 40.0)
			return true
		&"keg_mine":
			if not unit.is_on_floor():
				return false
			for node in unit.get_tree().get_nodes_in_group(MINE_GROUP):
				if node.get_meta(&"placed_by", null) == unit and not (node as KegMine).spent:
					node.get_parent().remove_child(node)
					node.queue_free()
			var keg := KegLob.throw(unit, origin, direction) # m2: where the crosshair points, at most 10 m, on an arc
			keg.walker_reach = MINE_REACH
			keg.life_left = MINE_SECONDS
			keg.set_meta(&"placed_by", unit)
			keg.add_to_group(MINE_GROUP)
			return true
		&"signal_bell":
			var at: Variant = RoleTools.ground(unit.get_world_3d(), unit.global_position, 1.0, 0.5)
			if at == null:
				return false
			RoleTools.replace_placed(state, SignalBell.GROUP)
			SignalBell.place(unit, at)
			return true
		&"slip_away": # lane deadeye: the Corsair's E, the Stealth (scripts/roles/kit/slip_away.gd)
			return SlipAway.start(state)
	return false

## What a team perk does to the gadget's cooldown (1.0: none). Field Dressing scales the bandage's cooldown on
## ability_bandage_used (scripts/perks/team_levels.gd); the Cook's kit cooldown follows it, so the perk still counts.
static func cooldown_scale(state: RoleState) -> float:
	if state.role.gadget.id == &"field_bandage":
		return state.unit.bandage_cooldown_timer / BaseCharacter.BANDAGE_COOLDOWN
	return UnitPerks.slot_scale(state.unit, PerkDef.SLOT_GADGET) # lane perkpick: the holder's own gadget-slot card (Quick Fuse)

## Why a press of E (`moment` false) or Q (`moment` true) that was ready did nothing: the short reason over its cell
static func why_not(state: RoleState, moment: bool) -> String:
	if Flare.locks(state.unit): # lane deadeye: a foe's Blackout stands here
		return Flare.COUNTER
	var ability: KitAbility = state.role.moment if moment else state.role.gadget
	match ability.id:
		&"field_bandage":
			return "Already bandaged"
		&"keg_mine":
			return "Set it on the ground"
		&"signal_bell":
			return "No ground for the bell"
	return "Not now"

static func use_moment(state: RoleState, origin: Vector3, direction: Vector3) -> bool:
	var unit := state.unit
	match state.role.moment.id:
		&"boarding_party", &"pepper_pot", &"blazing_barrel":
			return BigMoment.fire(state, origin, direction) # lane moments: the call, the wind-up, then the effect
		&"flare":
			if not CutlassRun.BLACKOUT_FOR_TESTS: return CutlassRun.start(state) # lane cutlass (M-28): the Q is the CUTLASS RUN; the Blackout is parked
			Flare.blackout(unit, landing(unit, origin, direction, FLARE_RANGE))
			return true
	return false

# ---- each physics frame of a unit (RoleState, after the unit's own move) --------------------------------------

static func step(state: RoleState, delta: float) -> void:
	var unit := state.unit
	state.alive_clock += delta
	state.gadget_cooldown = maxf(0.0, state.gadget_cooldown - delta)
	state.party_left = maxf(0.0, state.party_left - delta)
	state.pepper_left = maxf(0.0, state.pepper_left - delta)
	state.stagger_left = maxf(0.0, state.stagger_left - delta)
	unit.kit_no_fire = state.stagger_left > 0.0
	unit.kit_move_scale = (PARTY_PACE if state.party_left > 0.0 else 1.0) * (PEPPER_PACE if state.pepper_left > 0.0 and state.party_left <= 0.0 else 1.0) # lane moments: a party is not slowed
	state.cloak_left = maxf(0.0, state.cloak_left - delta)
	if state.cloak_left > 0.0: # lane deadeye: the Stealth's pace, and its effect kept up
		unit.kit_move_scale *= SlipAway.PACE
		SlipAway.step(state)
	Knife.step(state, delta) # lane deadeye: the knife's wait and a lunge in flight (scripts/roles/kit/knife.gd)
	CutlassRun.step(state, delta) # lane cutlass: the Q's run, its lunges in flight (scripts/roles/kit/cutlass_run.gd)
	unit.kit_spread_scale = PEPPER_SPREAD if state.pepper_left > 0.0 else 1.0
	if state.barge:
		_step_barge(state, delta)
	if state.knock_left > 0.0:
		var share := state.knock_left / KNOCK_SECONDS
		var speed := 2.0 / KNOCK_SECONDS * share # the push's linear fade integrates to the whole push
		var dt := minf(delta, state.knock_left)
		state.knock_left -= delta
		unit.move_and_collide(state.knock_push * speed * dt)

static func _step_barge(state: RoleState, delta: float) -> void:
	var unit := state.unit
	var b := state.barge as Barge
	var stride := minf(BARGE_DISTANCE / BARGE_SECONDS * delta, BARGE_DISTANCE - b.travelled)
	unit.velocity.x = 0.0
	unit.velocity.z = 0.0
	var col := unit.move_and_collide(b.dir * stride)
	b.travelled += stride
	for node in unit.get_tree().get_nodes_in_group("characters"):
		var foe := node as BaseCharacter
		if foe == null or foe == unit or foe.team == unit.team or foe.health_component.is_dead:
			continue
		var d := foe.global_position - unit.global_position
		if Vector2(d.x, d.z).length() <= BARGE_REACH and absf(d.y) < 1.6:
			b.hit = foe
			foe.health_component.take_damage(BARGE_DAMAGE, false, unit)
			BargeShove.hit(foe, b.dir) # b1 stagger, b2 out of a flag ring + the capture pause (else the 4 m knock)
			KitFx.mark(foe, &"barge", 1.0)
			state.barge = null
			return
	if b.travelled >= BARGE_DISTANCE - 0.001 or (col and absf(col.get_normal().y) < 0.7):
		state.barge = null

# ---- shared pieces -------------------------------------------------------------------------------------------

## Toon knockback: pushes a body `push` (metres, flat) over KNOCK_SECONDS, with a hop. Mates too; never damage.
static func knock(unit: BaseCharacter, push: Vector3) -> void:
	var s := Roles.state(unit)
	if s == null or unit.health_component.is_dead:
		return
	s.knock_push = Vector3(push.x, 0.0, push.z)
	s.knock_left = KNOCK_SECONDS
	s.pull = null
	unit.velocity.y = maxf(unit.velocity.y, KNOCK_HOP)

## Role wave, contract 2: `unit` cannot fire or use a tool (F, E, Q) for `seconds`; it still moves. The longer of two
## staggers wins. Shown on the body (KitFx "stagger": stars and a wobble). BaseCharacter.fire_weapon reads the unit's kit_no_fire flag, set here and in step().
static func stagger(unit: BaseCharacter, seconds: float) -> void:
	var s := Roles.state(unit)
	if s == null or unit.health_component.is_dead or seconds <= 0.0:
		return
	s.stagger_left = maxf(s.stagger_left, seconds)
	unit.kit_no_fire = true
	KitFx.mark(unit, &"stagger", seconds)

static func staggered(unit: BaseCharacter) -> bool:
	var s := Roles.state(unit)
	return s != null and s.stagger_left > 0.0

## A blast at `at` throws every body within `reach` away from it (kegs: own team too, no damage here)
static func blast_knock(tree: SceneTree, at: Vector3, reach: float, metres: float) -> void:
	for node in tree.get_nodes_in_group("characters"):
		var unit := node as BaseCharacter
		if unit == null or unit.health_component.is_dead:
			continue
		var d := unit.global_position - at
		var flat_d := Vector3(d.x, 0.0, d.z)
		if d.length() <= reach:
			var away := flat_d.normalized() if flat_d.length() > 0.05 else Vector3.FORWARD
			knock(unit, away * metres * (1.0 - 0.5 * d.length() / reach))

static func flat(direction: Vector3, unit: BaseCharacter) -> Vector3:
	var f := Vector3(direction.x, 0.0, direction.z)
	return f.normalized() if f.length() > 0.05 else -unit.global_basis.z

## Where a throw along the ray lands: the first world surface or foe within `reach`, else the ground under the ray's end
static func landing(unit: BaseCharacter, origin: Vector3, direction: Vector3, reach: float) -> Vector3:
	var space := unit.get_world_3d().direct_space_state
	var foe_layer: int = BaseCharacter.TEAM_LAYER[BaseCharacter.Team.RED if unit.team == BaseCharacter.Team.BLUE else BaseCharacter.Team.BLUE]
	var ray := PhysicsRayQueryParameters3D.create(origin, origin + direction * reach, 1 | foe_layer) # a foe in the crosshair stops the throw: it lands on him, not 20 m on
	ray.exclude = [unit.get_rid()]
	var hit := space.intersect_ray(ray)
	var at: Vector3 = hit.position if not hit.is_empty() else origin + direction * reach
	var down := space.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3(0.0, 0.5, 0.0), at - Vector3(0.0, 40.0, 0.0), 1))
	return down.position if not down.is_empty() else at

static func nearest_hurt_mate(unit: BaseCharacter, radius: float) -> BaseCharacter:
	var mates := hurt_mates(unit, radius)
	return mates[0] if not mates.is_empty() else null

## The living, hurt mates of `unit` within `radius`, nearest first (a tie keeps the group order: deterministic)
static func hurt_mates(unit: BaseCharacter, radius: float) -> Array[BaseCharacter]:
	var out: Array[BaseCharacter] = []
	var dist: Array[float] = []
	for node in unit.get_tree().get_nodes_in_group("characters"):
		var mate := node as BaseCharacter
		if mate == null or mate == unit or mate.team != unit.team or mate.health_component.is_dead:
			continue
		if mate.health_component.current_hp >= mate.health_component.max_hp:
			continue
		var d := mate.global_position.distance_to(unit.global_position)
		if d > radius:
			continue
		var at := dist.bsearch(d, false)
		dist.insert(at, d)
		out.insert(at, mate)
	return out

## The Mess Kit perk (2026-11-26): the Cook's bandage also heals the SECOND-nearest hurt mate within
## `radius` (the perk's radius is the kit's BANDAGE_MATE_RADIUS: one heal range in the game). The nearest mate is the
## kit's own (the field_bandage branch above). Called from TeamLevels on ability_bandage_used.
static func share_bandage(unit: BaseCharacter, radius: float) -> void:
	var mates := hurt_mates(unit, radius)
	if mates.size() < 2:
		return
	var mate := mates[1]
	mate.bandage_ticks_remaining = BaseCharacter.BANDAGE_TICKS
	mate.bandage_tick_timer = BaseCharacter.BANDAGE_TICK_INTERVAL
	KitFx.mark(mate, &"heal", BaseCharacter.BANDAGE_TICKS * BaseCharacter.BANDAGE_TICK_INTERVAL)

## The living foes of `team` within `radius` of `at`
static func foes_near(tree: SceneTree, team: int, at: Vector3, radius: float) -> Array[BaseCharacter]:
	var out: Array[BaseCharacter] = []
	for node in tree.get_nodes_in_group("characters"):
		var u := node as BaseCharacter
		if u and u.team != team and not u.health_component.is_dead and u.global_position.distance_to(at) <= radius:
			out.append(u)
	return out
