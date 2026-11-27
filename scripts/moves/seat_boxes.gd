class_name SeatBoxes
extends RefCounted
# Feature clips (2026-11-23): a seated cart rider is drawn sitting (the drive clip, scripts/clips/body_clips.gd), its head
# and chest lower than standing. Its head and chest boxes, aim_height, head_height and its eye (the camera pivot) drop
# by DROP_M through the crouch's own path: Crouch.apply adds drop_of to its drop, so the seat and a crouch add up and
# one place sets them all (2026-11-23: no second mechanism). Bots and the aim assist aim at the seated body.
#
# DROP_M 0.27: measured in Blender over 12 phases, idle against drive: the head bone 0.267 / 0.252 m lower, Spine2
# 0.290 / 0.273 m (marine / smuggler); 0.27 keeps the drawn head within 0.02 m of its box on both skins (D19 allows
# 0.15). The body capsule stays: the cart holds the rider on its seat, and feature rides owns that code (mule_cart.gd).
#
# Server-authoritative: the cart sets `ride` on the server, and a client's cart view sets it from the cart event of
# the snapshot (the rider's pose says the seat as well), so every end drops the same boxes. The lag compensation
# records drop_of per tick (scripts/net/net_lag_comp.gd): a rewound shot meets the boxes the rider had then.

const DROP_M: float = 0.27

## How far a seat lowers `unit` now (0 on foot)
static func drop_of(unit: BaseCharacter) -> float:
	return DROP_M if unit.ride != null else 0.0

## The ride changed (BaseCharacter's ride setter): the boxes, the aim heights and the eye follow
static func sync(unit: BaseCharacter) -> void:
	if unit.hit_boxes == null:
		return
	var m := Moves.of(unit)
	if m.crouch_stand.is_empty():
		Crouch.capture(unit, m) # the standing pose, once (a unit that never crouched: bots)
	if unit.ride != null: # a seat takes no crouch (2026-11-23): one held on boarding is let go at once, so
		m.crouch_ticks = 0 # the seat's drop and a crouch's never add up; Crouch.tick ignores a crouch on the seat
		m.crouch_rising = false
	Crouch.apply(unit, m)
