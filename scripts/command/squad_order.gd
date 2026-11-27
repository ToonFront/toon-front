class_name SquadOrder
extends RefCounted
# One order to one unit (PRD 3.4, "Claude commander"). The order set is the contract: the scripted commander, the
# player's order wheel and, later, the Claude commander all give exactly these. It is data only: a kind, a flag
# index and a unit id, no node references. Flags count in NetBoot.flags_in_order (by point id: A, B, C = 0, 1, 2);
# a unit id is the unit's place in the match's spawn order (SquadCommand.units, the server's seat number).
#
#   NONE       the bot decides alone (the behaviour without a commander)
#   HOLD       stay: at the nearest flag the team holds when one is near, else where you stand
#   PUSH       attack the nearest flag the team does not hold, by the direct route
#   FLANK      go to `flag` (-1: the nearest not held) down a side lane
#   FOLLOW     stay near unit `unit`
#   DEFEND     guard `flag`, a flag the team holds
#   TAKE_FLAG  go to `flag` and capture it

enum Kind { NONE, HOLD, PUSH, FLANK, FOLLOW, DEFEND, TAKE_FLAG }

const NAMES: Array[String] = ["none", "hold", "push", "flank", "follow", "defend", "take_flag"]

var kind: Kind = Kind.NONE
var flag: int = -1
var unit: int = -1

static func make(order_kind: Kind, flag_index: int = -1, unit_id: int = -1) -> SquadOrder:
	var order := SquadOrder.new()
	order.kind = order_kind
	order.flag = flag_index
	order.unit = unit_id
	return order

## Two orders that ask for the same thing (null counts as NONE)
static func same(a: SquadOrder, b: SquadOrder) -> bool:
	var a_kind := a.kind if a else Kind.NONE
	var b_kind := b.kind if b else Kind.NONE
	if a_kind != b_kind:
		return false
	return a_kind == Kind.NONE or (a.flag == b.flag and a.unit == b.unit)

func to_dict() -> Dictionary:
	return {"kind": NAMES[kind], "flag": flag, "unit": unit}

## The order a dictionary names; anything it does not understand is NONE
static func from_dict(data: Dictionary) -> SquadOrder:
	var at := NAMES.find(str(data.get("kind", "none")))
	return make(maxi(at, 0) as Kind, int(data.get("flag", -1)), int(data.get("unit", -1)))

## Three bytes: kind, flag + 1, unit + 1 (0 = none)
func to_bytes() -> PackedByteArray:
	return PackedByteArray([kind, flag + 1, unit + 1])

static func from_bytes(bytes: PackedByteArray) -> SquadOrder:
	if bytes.size() < 3 or bytes[0] >= NAMES.size():
		return make(Kind.NONE)
	return make(bytes[0] as Kind, bytes[1] - 1, bytes[2] - 1)

## The order in a few words, for the HUD: "Defend A", "Follow me", "Push"
func label(flag_names: Array, unit_name: String = "") -> String:
	var flag_name: String = str(flag_names[flag]) if flag >= 0 and flag < flag_names.size() else ""
	match kind:
		Kind.HOLD:
			return "Hold"
		Kind.PUSH:
			return "Push"
		Kind.FLANK:
			return ("Flank " + flag_name).strip_edges()
		Kind.FOLLOW:
			return ("Follow " + unit_name).strip_edges()
		Kind.DEFEND:
			return ("Defend " + flag_name).strip_edges()
		Kind.TAKE_FLAG:
			return ("Take " + flag_name).strip_edges()
	return "Auto"
