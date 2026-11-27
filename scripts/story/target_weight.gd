class_name TargetWeight
# Lane story ("newcomer grace", main's ruling 2026-11-27): one unit that enemy bots rank behind their other targets.
#
# BotBrain.pick_target reads `of(target)`. It is 1.0 for every unit but `unit`, so wherever nobody sets a weight the
# choice is the old one, number for number. Only the beginner room sets one (scripts/front/beginner_room.gd, an
# offline bot match): the human player, until the player's first kill or BeginnerRoom.GRACE_SECONDS of match time.
# A bot still shoots that unit when it is the only enemy it notices, or when the unit has hurt it (its alert source).
#
# Why: a first-timer leads the formation, every bot shoots the nearest enemy, and the novice proxy died before its
# first kill in 19 of 30 first matches (first kill within 45 s in 20 of 30; rubric B7 wants 80 %).

## Each 1.0 of missing weight counts as this many metres farther away: more than any role's reach, so a weight of
## 0.6 or less puts the unit behind every other enemy in range
const BEHIND_M: float = 100.0

static var unit: BaseCharacter = null
static var weight: float = 1.0

static func of(target: BaseCharacter) -> float:
	return weight if target == unit else 1.0

static func set_for(target: BaseCharacter, w: float) -> void:
	unit = target
	weight = w

static func clear() -> void:
	unit = null
	weight = 1.0
