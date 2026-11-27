class_name SiegeShop
extends RefCounted
# The salvage shop of a Harbour Siege (GAME_DESIGN 9.3): open in every break and at the vote, one pot for the whole
# crew (HarbourSiegeMode.salvage_earned less what the crew spent), and the free respec. Server or offline only: a
# client sends its buy (SiegeNet.BUY) and the server runs it here.
#
# Five crew-wide upgrades (feature siege's choice; the design names the shop, not its stock). None touches a weapon's
# numbers, so none can break the D20 rule that no weapon kills from full health in one hit: they add health, pace,
# revives and pay, never damage.
#   plating   Iron plating      +10 most health a level (on top of the role's D20 health)        60, 120
#   legs      Sea legs          +5 % pace a level (BaseCharacter.move_scale over the role's pace)  50, 100
#   chest     Medic's chest     +1 revive a round a level (and one at once)                         80, 160
#   surgeon   Ship's surgeon    a revived mate comes back with 75 % health, not 50 %                60
#   hook      Salvage hook      an enemy down pays 50 % more salvage                                 70
# The levels are the crew's, so a seat taken later (HarbourSiegeMode.adopt) gets them too.
#
# The free respec: in a break or at the vote, a crew member's next role (RoleState.next_role: the deploy row offline,
# RoleNet.PICK online) is put on at once, for nothing. In a wave it waits for the next break.

const ITEMS: Array[Dictionary] = [
	{"id": &"plating", "name": "Iron plating", "costs": [60, 120], "what": "+10 health"},
	{"id": &"legs", "name": "Sea legs", "costs": [50, 100], "what": "+5 % pace"},
	{"id": &"chest", "name": "Medic's chest", "costs": [80, 160], "what": "+1 revive a round"},
	{"id": &"surgeon", "name": "Ship's surgeon", "costs": [60], "what": "revive at 75 % health"},
	{"id": &"hook", "name": "Salvage hook", "costs": [70], "what": "+50 % salvage a kill"},
]
const PLATING_HP := 10.0
const LEGS_PACE := 0.05
const SURGEON_HP := 0.75
const HOOK_PAY := 1.5

static func index_of(id: StringName) -> int:
	for i in ITEMS.size():
		if ITEMS[i].id == id:
			return i
	return -1

static func level(m: HarbourSiegeMode, id: StringName) -> int:
	return int(m.shop_levels.get(id, 0)) if m else 0

## The crew's pot: salvage earned less salvage spent
static func pot(m: HarbourSiegeMode) -> int:
	return m.salvage_earned - m.salvage_spent

## The next level's price (-1: bought out or no such item)
static func cost(m: HarbourSiegeMode, id: StringName) -> int:
	var i := index_of(id)
	if i < 0:
		return -1
	var costs: Array = ITEMS[i].costs
	var lv := level(m, id)
	return int(costs[lv]) if lv < costs.size() else -1

static func is_open(m: HarbourSiegeMode) -> bool:
	return m != null and m.run != null and m.run.phase in [SiegeRun.Phase.BREAK, SiegeRun.Phase.VOTE]

static func can_buy(m: HarbourSiegeMode, id: StringName) -> bool:
	var price := cost(m, id)
	return is_open(m) and price >= 0 and pot(m) >= price

## Buys the next level of `id` from the crew's pot (true when it was bought)
static func buy(m: HarbourSiegeMode, id: StringName) -> bool:
	if not can_buy(m, id):
		return false
	m.salvage_spent += cost(m, id)
	m.shop_levels[id] = level(m, id) + 1
	if id == &"chest" and m.crew_lives:
		m.crew_lives.revives_left += 1
	for unit in m.crew:
		if is_instance_valid(unit):
			fit(m, unit)
	return true

## Puts the crew's upgrades on `unit`'s body: the role's D20 health and pace (RoleCombat), plus the shop's
static func fit(m: HarbourSiegeMode, unit: BaseCharacter) -> void:
	var role := Roles.of(unit)
	var row := RoleCombat.of(role.id) if role else {}
	var top := float(row.get("health", 100.0)) + PLATING_HP * level(m, &"plating")
	var pace := float(row.get("move", 1.0)) * (1.0 + LEGS_PACE * level(m, &"legs"))
	if unit.health_component and not is_equal_approx(unit.health_component.max_hp, top):
		RoleBody.fit_health(unit.health_component, top)
	unit.move_scale = pace

## The revives a new round brings (SiegeCrew.new_round)
static func revives(m: HarbourSiegeMode) -> int:
	return SiegeCrew.REVIVES + level(m, &"chest")

## The share of health a revived mate comes back with (SiegeCrew._revive)
static func revive_hp(m: HarbourSiegeMode) -> float:
	return SURGEON_HP if level(m, &"surgeon") > 0 else SiegeCrew.REVIVE_HP

## What an enemy down pays (HarbourSiegeMode._on_unit_killed)
static func kill_pay(m: HarbourSiegeMode, base: int) -> int:
	return roundi(base * HOOK_PAY) if level(m, &"hook") > 0 else base

## The free respec: in a break or at the vote, every crew member's next role goes on now (a frame of the mode)
static func respec(m: HarbourSiegeMode) -> void:
	if not is_open(m):
		return
	for unit in m.crew:
		var state := Roles.state(unit) if is_instance_valid(unit) else null
		if state and state.next_role and state.next_role != state.role and not unit.health_component.is_dead:
			state.set_role(state.next_role)
			fit(m, unit)
