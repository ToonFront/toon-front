class_name BargeShove
extends RefCounted
# Shoulder Barge, what a hit does to the foe (role wave, the design owner's picks b1 and b2). KitAbilities._step_barge calls hit().
#   b1  the foe is staggered 0.6 s (KitAbilities.stagger: he cannot shoot or use F, E, Q; he still moves)
#   b2  a foe standing in a flag ring is shoved OUT of it (the knock runs on to 0.6 m past the ring's edge) and his
#       side's capture of that flag stops for 2 s (CapturePoint.team_pause)
# The shove goes along the barge when that leaves the ring within MAX_PUSH; else it turns 45 or 90 degrees (left
# first: the same barge gives the same shove). A chord at 90 degrees is never longer than the ring's radius + MARGIN.

const STAGGER_SECONDS: float = 0.6
const PAUSE_SECONDS: float = 2.0
const MARGIN: float = 0.6
const MAX_PUSH: float = 8.5
const TURNS: Array[float] = [0.0, 45.0, -45.0, 90.0, -90.0]

static func hit(foe: BaseCharacter, dir: Vector3) -> void:
	KitAbilities.stagger(foe, STAGGER_SECONDS)
	var push := dir * KitAbilities.BARGE_KNOCK
	var flag := ring_of(foe)
	if flag != null:
		push = out_of(flag.global_position, foe.global_position, dir)
		var side: int = CapturePoint.owner_for_team(foe.team)
		flag.team_pause[side] = maxf(flag.team_pause[side], PAUSE_SECONDS)
	KitAbilities.knock(foe, push)

## The flag whose ring `unit` stands in (the zone's own list), or null
static func ring_of(unit: BaseCharacter) -> CapturePoint:
	for node in unit.get_tree().get_nodes_in_group("capture_points"):
		var flag := node as CapturePoint
		if flag != null and flag.occupants_of(CapturePoint.owner_for_team(unit.team)).has(unit):
			return flag
	return null

## The flat push that carries a body at `at` to MARGIN outside the ring round `centre`, never shorter than the barge's own knock
static func out_of(centre: Vector3, at: Vector3, dir: Vector3) -> Vector3:
	var q := Vector2(at.x - centre.x, at.z - centre.z)
	var reach := CapturePoint.CAPTURE_RADIUS + MARGIN
	var d0 := Vector2(dir.x, dir.z).normalized()
	for turn in TURNS:
		var d := d0.rotated(deg_to_rad(turn))
		var along := q.dot(d)
		var t := -along + sqrt(maxf(0.0, along * along - q.length_squared() + reach * reach))
		if t <= MAX_PUSH:
			return Vector3(d.x, 0.0, d.y) * maxf(t, KitAbilities.BARGE_KNOCK)
	return dir * KitAbilities.BARGE_KNOCK
