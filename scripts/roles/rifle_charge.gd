class_name RifleCharge
extends RefCounted
# Lane deadeye (role wave; the design owner's R1-R4 of 2026-12-02, main's ruling R-3): the Long Rifle's charge. While its holder
# aims down the sight (the command's ADS bit, a bot's sight up) the charge fills in FULL_S seconds of match time. It
# starts only when the bolt cycle is over (ruling R-4: the 1.2 s is the price of the KO, so a full shot every
# 1.1 + 1.2 = 2.3 s at best). A round takes the charge it leaves with:
#   body  55 (the quick shot, the weapon sheet's torso) to BODY_FULL at full charge, linear between
#   head  a STEP (ruling R-5): the sheet's 75 below full charge; at FULL charge a KO on every role: the ONE
#         exception to the one-shot rule (GAME_DESIGN 7.1, RoleCombat.MIN_HEALTH). "Full ring = KO."
# The charge drops to 0 on a shot, on leaving the sight, while staggered, with another weapon in the hand and at a KO.
# A reload holds it where it is (ruling D-5).
# The price: from GLINT_FROM the scope glints (KitFx kind `glint`, drawn by RifleGlint; EV_FX carries it to clients).
# The charge is a rule, so it steps where the sim steps, once a tick: Player (offline), NetSim.step (server and the
# client's prediction), RoleBot.tick (bots). It lives in a meta on the unit: no node, nothing to free.
# Names no scene-heavy class (WeaponBase reaches this file through its one-line damage hook).

## Seconds of aim from an empty charge to a full one
const FULL_S: float = 1.2
## The scope glints from this share of the charge
const GLINT_FROM: float = 0.5
## A torso round at full charge (R-3: under RoleCombat.MIN_HEALTH, so no body shot kills from full health)
const BODY_FULL: float = 75.0
## The unit meta that holds the charge, 0..1, and the one that holds the tick of the last round it saw
const META := &"rifle_charge"
const SHOT_META := &"rifle_charge_shot"
## Arms.ID_META: the weapon node's meta that names the weapon it holds (suite deadeye checks the two stay equal)
const ARMS_ID_META := &"arms_id"
## RoleBody.META_WORN (its name only: the load cycle rule of this file)
const WORN_META := &"role_weapon"
## The glint's effect kind and how long one mark holds (renewed every tick while the scope glints)
## The float slack of a summed charge at the two steps a rule hangs on (the glint, the KO)
const SNAP: float = 0.0005
const FX := &"glint"
const FX_SECONDS: float = 0.3

## The charge of `unit`, 0..1 (0 for a unit with none, and for a dead one)
static func of(unit: Node) -> float:
	if unit == null or not unit.has_meta(META):
		return 0.0
	var hc: Node = unit.get(&"health_component")
	return 0.0 if hc and hc.get(&"is_dead") == true else float(unit.get_meta(META))

## Whether the scope of `unit` glints now
static func glinting(unit: Node) -> bool:
	return of(unit) >= GLINT_FROM

## Whether `weapon` is a Long Rifle
static func is_rifle(weapon: Node) -> bool:
	if weapon == null:
		return false
	if weapon.has_meta(ARMS_ID_META):
		return weapon.get_meta(ARMS_ID_META) == RoleCombat.LONG_RIFLE
	# a rifle a role GIVES (RoleBody.arm) is named by the stats file it wears, not by Arms.equip's meta (agent 9: a real
	# Corsair never charged before this line). RoleBody.META_WORN's name, as HeroArms.weapon_id reads it.
	return weapon.has_meta(WORN_META) and StringName(String(weapon.get_meta(WORN_META)).get_file().get_basename()) == RoleCombat.LONG_RIFLE

## Main's ruling R-2: lane tools keeps `stagger_left` on RoleState; read here without naming it until the merge
static func staggered(unit: Node) -> bool:
	var state := unit.get_node_or_null(^"RoleState")
	var left: Variant = state.get(&"stagger_left") if state else null
	return left != null and float(left) > 0.0

## One sim tick of `unit`: `aiming` is the ADS bit of its command (a bot: its sight is up)
static func step(unit: BaseCharacter, aiming: bool, delta: float) -> void:
	var weapon := unit.current_weapon
	if not is_rifle(weapon):
		if unit.has_meta(META):
			unit.set_meta(META, 0.0)
		return
	var charge := float(unit.get_meta(META, 0.0))
	var last_shot := weapon.sim_tick - weapon.ticks_since_shot()
	if last_shot != int(unit.get_meta(SHOT_META, last_shot)) or not aiming or unit.health_component.is_dead or staggered(unit):
		charge = 0.0
	elif weapon.fire_cooldown > 0.0001:
		charge = 0.0 # R-4: the bolt cycles first (can_fire's own threshold)
	elif weapon.is_reloading:
		pass # main's ruling D-5: a reload gains no charge (sight up or not) and does not drop one already held
	else:
		charge = charge + delta / FULL_S
		charge = 1.0 if charge >= 1.0 - SNAP else (GLINT_FROM if absf(charge - GLINT_FROM) < SNAP else charge) # 72 float steps of 1/72 do not sum to 1
	unit.set_meta(SHOT_META, last_shot)
	unit.set_meta(META, charge)
	if charge >= GLINT_FROM:
		KitFx.mark(unit, FX, FX_SECONDS)

## WeaponBase.fire_round's hook: the damage of a round of `weapon` by `attacker` that struck `hit_box`, where `base`
## is the sheet's damage (falloff in). Any other weapon, and a rifle with no charge, keeps `base`.
static func damage(weapon: WeaponBase, attacker: Node, hit_box: HitBox, head: bool, base: float) -> float:
	if base <= 0.0 or not is_rifle(weapon):
		return base
	var charge := of(attacker)
	if charge <= 0.0:
		return base
	if head:
		# the one exception to the one-shot rule: a KO whatever the health of the role (or a perk) is
		if charge >= 1.0 and hit_box.health_component:
			return maxf(base, hit_box.health_component.max_hp)
		return base # R-5: a step, not a ramp
	return base * lerpf(weapon.stats.damage_torso, BODY_FULL, charge) / maxf(0.001, weapon.stats.damage_torso)

## The sheet of the charged shot at `charge` (0..1) for a target of `max_hp`: [body, head]. The suite and the bots'
## weapon pick read the rule here, not from a copy.
static func sheet(stats: WeaponStats, charge: float, max_hp: float) -> Vector2:
	var c := clampf(charge, 0.0, 1.0)
	return Vector2(lerpf(stats.damage_torso, BODY_FULL, c), maxf(stats.damage_head, max_hp) if c >= 1.0 else stats.damage_head)
