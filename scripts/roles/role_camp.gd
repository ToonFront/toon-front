class_name RoleCamp
extends RefCounted
# Conquest's role change in the own spawn camp (play-test 1, item 3; the genre's class change in the spawn room). Up
# and within MapDef.camp_radius of the own base, a pick is held at once: full health, back on a free spot of the camp,
# the tool and gadget cooldowns kept, the moment's charge 0 (RoleState.set_role), each magazine's SHARE carried (a
# change never loads a gun), burn and pepper gone, the view's yaw kept, no ticket and no death. One change each WAIT_S.
# The server decides (RoleNet.on_pick), offline the match itself (RoleRow.pick); a net client only asks. Anywhere else,
# and in every other mode, a pick stays the next life's. Bots never call this.

const WAIT_S: float = 3.0
## A client counts this much longer: its next pick is not at the server before the server's own wait is over
const NET_SLACK_S: float = 0.3
## No living body nearer than this to the spot a changed unit is put on
const FREE_M: float = 1.0

static func match_of(unit: BaseCharacter) -> GameManager:
	return unit.get_parent() as GameManager if unit else null

static func in_camp(unit: BaseCharacter) -> bool:
	var gm := match_of(unit)
	if gm == null:
		return false
	var off := unit.global_position - gm.base_position(unit.team)
	return Vector2(off.x, off.z).length() <= MapRegistry.active().camp_radius

## A running conquest, the unit up in its own camp (the wait aside: the hint shows it)
static func here(unit: BaseCharacter) -> bool:
	var gm := match_of(unit)
	return gm != null and gm.mode != null and gm.mode.id() == MatchModes.CONQUEST and not gm.is_game_over \
		and not unit.health_component.is_dead and unit.ride == null and Roles.state(unit) != null and in_camp(unit)

static func allowed(unit: BaseCharacter) -> bool:
	return here(unit) and Roles.state(unit).respec_wait <= 0.0

## The server's or the offline match's: holds `role` now. The caller asked allowed().
static func take(unit: BaseCharacter, role: RoleDef) -> void:
	var state := Roles.state(unit)
	state.respec_wait = WAIT_S
	state.announce = true
	var carried := shares(unit)
	state.set_role(role)
	load_shares(unit, carried)
	unit.health_component.reset()
	unit.velocity = Vector3.ZERO
	unit.burn_ticks_remaining = 0
	unit.burn_tick_timer = 0.0
	unit.burn_attacker = null
	state.pull = null
	state.barge = null
	state.knock_left = 0.0
	state.party_left = 0.0
	state.pepper_left = 0.0
	state.cloak_left = 0.0
	state.stab_left = 0.0
	state.lunge_push = Vector3.ZERO
	unit.global_position = _spot(unit)

## What part of each magazine is in it
static func shares(unit: BaseCharacter) -> Array[float]:
	var out: Array[float] = []
	for weapon: WeaponBase in unit.weapons:
		out.append(float(weapon.current_ammo) / maxi(1, weapon.stats.magazine_size))
	return out

## Loads each magazine to its share, rounded down: never more than it held
static func load_shares(unit: BaseCharacter, carried: Array[float]) -> void:
	for i in mini(carried.size(), unit.weapons.size()):
		var weapon: WeaponBase = unit.weapons[i]
		weapon.current_ammo = mini(weapon.stats.magazine_size, floori(carried[i] * weapon.stats.magazine_size + 0.001))
		weapon.ammo_changed.emit(weapon.current_ammo, weapon.stats.magazine_size)

## The first free place of the match's start formation; where the unit stands (in the camp) when all are taken
static func _spot(unit: BaseCharacter) -> Vector3:
	var gm := match_of(unit)
	for slot: Vector2 in [GameManager.LEADER_SLOT] + GameManager.SQUAD_SLOTS:
		var at := gm._formation_slot(unit.team, slot)
		var free := true
		for node in unit.get_tree().get_nodes_in_group("characters"):
			var other := node as BaseCharacter
			if other and other != unit and not other.health_component.is_dead and other.global_position.distance_to(at) < FREE_M:
				free = false
		if free and Vector2(slot.x, slot.y).length() <= MapRegistry.active().camp_radius:
			return at
	return unit.global_position
