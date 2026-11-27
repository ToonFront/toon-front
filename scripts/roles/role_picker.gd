class_name RolePicker
extends RefCounted
# Bots fill the missing roles (GAME_DESIGN 5: with bots in the empty seats there is no role queue). A bot picks when it
# enters the match and again at every respawn (the deploy screen comes at every respawn):
#   1. a role no mate holds, the first in Roles.ORDER;
#   2. with every role held: the role it has;
#   3. a bot with no role yet: the role the fewest mates hold (the first in Roles.ORDER on a tie).
# So a side of five holds all four roles and one twice, and when the player changes role a bot that doubled up moves
# into the gap at its next respawn. Deterministic: no dice, the same match gives the same roles.

## The role `unit` should hold for its next life. `units`: everybody in the match (mates are read from it).
static func pick(unit: BaseCharacter, units: Array) -> RoleDef:
	var mates := units.filter(func(other: Node) -> bool: return is_instance_valid(other) and other != unit and (other as BaseCharacter).team == unit.team)
	var held := Roles.census(mates)
	for id in Roles.ORDER:
		if held[id] == 0:
			return Roles.def(id)
	var mine := Roles.of(unit)
	if mine:
		return mine
	var fewest: StringName = Roles.ORDER[0]
	for id in Roles.ORDER:
		if held[id] < held[fewest]:
			fewest = id
	return Roles.def(fewest)
