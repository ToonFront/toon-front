class_name RoleBody
extends RefCounted
# D20 (GAME_DESIGN 5, "A job and a home range"): puts a role's body on a unit at spawn and respawn. The numbers are
# RoleCombat's (scripts/roles/role_combat.gd, the one table); this file only applies them:
#   health   HealthComponent.max_hp; a unit at full health stays full, a hurt one keeps its damage
#   pace     BaseCharacter.move_scale (step_movement scales the wish velocity: walk and sprint, player, bots, online)
#   weapons  the main weapon in slot 0, the sidearm in slot 1. A weapon file that does not exist yet (feature arms
#            builds them) leaves the gun in that slot as it is.
# RoleState.set_role calls apply(), so the server, the offline match and the client (on the role event) agree.

const SLOTS: Array[String] = ["primary", "sidearm"]
## Which weapon file a slot wears now (the stats are duplicated per weapon, so their own path is lost)
const META_WORN := &"role_weapon"
## A suite that measures the base body (100 HP, 6.5 m/s, the SMG) sets this (test_case.gd base_bodies()); never in play.
## It also turns off the bots' home range (RoleBot), so a mirrored duel of two roles stays mirrored.
## A child process of a net suite gets it from its command line: `-- base_bodies=1`.
static var neutral := OS.get_cmdline_user_args().has("base_bodies=1")

static func apply(unit: BaseCharacter, id: StringName) -> void:
	var row := RoleCombat.of(id)
	if row.is_empty() or unit == null or neutral:
		return
	unit.move_scale = float(row.move)
	if unit.health_component:
		fit_health(unit.health_component, float(row.health))
	arm(unit, row)

## Sets the most health; a unit at full health (a new life) is full again, a hurt one keeps its damage
static func fit_health(health: HealthComponent, top: float) -> void:
	var full := health.current_hp >= health.max_hp - 0.001
	health.max_hp = top
	if health.is_dead:
		return
	health.current_hp = top if full else minf(health.current_hp, top)
	health.health_changed.emit(health.current_hp, top)

## Puts each slot's weapon of `row` ({"primary": id, "sidearm": id}) in the unit's weapon of that slot, loaded
static func arm(unit: BaseCharacter, row: Dictionary) -> void:
	for slot in mini(SLOTS.size(), unit.weapons.size()):
		var id: StringName = row.get(SLOTS[slot], &"")
		var stats := RoleCombat.weapon_or_null(id) as WeaponStats
		var path := RoleCombat.weapon_path(id)
		var weapon: WeaponBase = unit.weapons[slot]
		if stats == null or _wears(weapon, stats):
			continue
		weapon.stats = stats.duplicate() as WeaponStats
		weapon.set_meta(META_WORN, path)
		weapon.reset_state()
		HeroArms.dress(weapon, id) # the unit's skin's own model of that weapon (scripts/arms/hero_arms.gd)
		if weapon == unit.current_weapon:
			unit.weapon_switched.emit(weapon.weapon_name)

static func _wears(weapon: WeaponBase, stats: WeaponStats) -> bool:
	if weapon.has_meta(META_WORN):
		return weapon.get_meta(META_WORN) == stats.resource_path
	return weapon.stats != null and weapon.stats.display_name == stats.display_name
