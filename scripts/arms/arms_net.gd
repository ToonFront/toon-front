class_name ArmsNet
extends RefCounted
# Feature arms on the wire (ids 120-129, NET.md). EV_KEG (120) is cosmetic like EV_SHOT: the server's keg does the damage
# (snapshots carry the health, EV_KILL the kill); the event lets the other clients draw its arc. The shooter's own
# client predicts the arc itself (ArmsKeg on a NetClient weapon is cosmetic), so EV_KEG skips the shooter, as EV_SHOT does.
# Payload: shooter u8, burst point (NetProtocol.put_pos), flight in hundredths of a second u8.

## Server: a unit's kegs join the shot events of the next snapshot (`shots` is NetServer._shots, cleared in place)
static func wire_server(weapon: WeaponBase, shots: Array, unit_id: int) -> void:
	weapon.keg_launched.connect(func(at: Vector3, flight_s: float) -> void:
		shots.append({"type": NetProtocol.EV_KEG, "shooter": unit_id, "to": at, "flight": flight_s}))

static func put_keg(buf: StreamPeerBuffer, e: Dictionary) -> void:
	buf.put_u8(e.shooter)
	NetProtocol.put_pos(buf, e.to)
	buf.put_u8(clampi(roundi(e.flight * 100.0), 1, 255))

static func get_keg(buf: StreamPeerBuffer, e: Dictionary) -> void:
	e["shooter"] = buf.get_u8()
	e["to"] = NetProtocol.get_pos(buf)
	e["flight"] = buf.get_u8() / 100.0

## Client: another unit's keg leaves its muzzle with a flash and flies to the server's burst point
static func draw_keg(shooter: BaseCharacter, e: Dictionary) -> void:
	if shooter == null or not is_instance_valid(shooter) or shooter.current_weapon == null or not shooter.is_inside_tree():
		return
	var w := shooter.current_weapon
	w.shot_fired.emit(false)
	ArmsSound.shot(w)
	var tree := shooter.get_tree()
	ArmsKeg.show_arc(tree.current_scene if tree.current_scene else tree.root, w.muzzle_point.global_position if w.muzzle_point else w.global_position, e.to, e.flight)
