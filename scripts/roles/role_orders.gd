class_name RoleOrders
extends RefCounted
# Orders map to roles (GAME_DESIGN 5): "Boarders push, Sappers hold, Lookouts flank, Cooks follow". The scripted
# commander keeps its plan (how many defend, how many flank, which flag is the objective); this chooses WHO gets
# which order, from each role's RoleDef.order_kinds. ScriptedCommander calls it from three lines:
#   - the one bot it leaves to defend a threatened flag: a Sapper when one is free (worth FIT_BONUS metres of walk);
#   - the flankers of a wave that sets out: Lookouts first;
#   - a Cook in that wave follows the nearest mate who takes the flag (FOLLOW), so the pot arrives with the crew;
#     the Boarders and the rest take it.

## Metres of walking a fitting role is worth when the commander picks the defender of a flag
const FIT_BONUS: float = 25.0
const K := SquadOrder.Kind

static func fits(unit: Node, kind: int) -> bool:
	var role := Roles.of(unit)
	return role != null and kind in role.order_kinds

## How much nearer a unit counts for an order its role fits (ScriptedCommander._take_nearest)
static func fit_bonus(unit: Node, kind: int) -> float:
	return FIT_BONUS if fits(unit, kind) else 0.0

## A wave in the order its slots are given: the commander gives FLANK to the last `flankers` slots, so the units whose
## role fits FLANK go last. Members are [unit id, unit, brain]; the order among the rest is kept.
static func wave_order(waiting: Array, flankers: int) -> Array:
	if flankers <= 0:
		return waiting
	var flank: Array = waiting.filter(func(member: Array) -> bool: return fits(member[1], K.FLANK))
	var rest: Array = waiting.filter(func(member: Array) -> bool: return not fits(member[1], K.FLANK))
	return rest + flank

## In a wave that takes a flag, a unit whose role fits FOLLOW (the Cook) follows the nearest living mate of the
## wave who takes it (a Boarder first). With nobody to follow it takes the flag itself.
static func followers(plan: Dictionary, waiting: Array) -> void:
	for member: Array in waiting:
		var order: SquadOrder = plan.get(member[0], null)
		if order == null or order.kind != K.TAKE_FLAG or not fits(member[1], K.FOLLOW):
			continue
		var body := member[1] as BaseCharacter
		var best: Array = []
		var best_cost := INF
		for other: Array in waiting:
			var lead := other[1] as BaseCharacter
			var lead_order: SquadOrder = plan.get(other[0], null)
			if other == member or lead.health_component.is_dead or lead_order == null or lead_order.kind != K.TAKE_FLAG or lead_order.flag != order.flag or fits(lead, K.FOLLOW):
				continue
			var cost := body.global_position.distance_to(lead.global_position) - (10.0 if fits(lead, K.TAKE_FLAG) else 0.0)
			if cost < best_cost:
				best_cost = cost
				best = other
		if not best.is_empty():
			plan[member[0]] = SquadOrder.make(K.FOLLOW, -1, best[0])
