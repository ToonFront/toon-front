class_name WagonNet
extends RefCounted
# The comeback wagon on the wire (D22; feature escort, block 150-159): one small packet, EscortNet's pattern. The wagon is
# a cart to CartNet (EV_CART carries its pose, speed and first three seats, the format unchanged); this packet adds
# what a cart does not have, every Comeback.NET_EVERY physics frames while it lives:
#   [151 u8][match u8][cart id u8][team u8][the 4th seat's unit id u8, 255 empty][armour, tenths u16]
# A client that holds a plain puppet cart of that id (EV_CART came first) gets a wagon in its place, same id and pose.

const PACKET: int = 151
const NO_SEAT: int = 255

static func encode(w: ComebackWagon, match_id: int, seat3_id: int) -> PackedByteArray:
	var buf := StreamPeerBuffer.new()
	buf.put_u8(PACKET)
	buf.put_u8(match_id & 0xFF)
	buf.put_u8(w.cart_id & 0xFF)
	buf.put_u8(w.team)
	buf.put_u8(seat3_id if seat3_id >= 0 and seat3_id < NO_SEAT else NO_SEAT)
	buf.put_u16(clampi(roundi(w.armour * 10.0), 0, 65535))
	return buf.data_array

## After the type byte
static func decode(buf: StreamPeerBuffer) -> Dictionary:
	if buf.get_available_bytes() < 6:
		return {}
	return {"match_id": buf.get_u8(), "id": buf.get_u8(), "team": buf.get_u8(), "seat3": buf.get_u8(), "armour": buf.get_u16() / 10.0}

## The server: the wagon's state to every seated client
static func broadcast(w: ComebackWagon) -> void:
	var server := w.get_tree().root.get_node_or_null("NetServer") as NetServer
	if server == null or server.clients.is_empty():
		return
	var rider = w.seats[3]
	var bytes := encode(w, server.match_id, server.seats.find(rider) if rider != null else -1)
	for c: NetServer.Client in server.clients.values():
		if c.seat >= 0:
			server.transport.send(c.peer, bytes)

## A client: a packet for the match it is in
static func receive(main: Node, buf: StreamPeerBuffer, match_id: int) -> void:
	var d := decode(buf)
	var depot := CartDepot.of()
	var client := main.get_tree().root.get_node_or_null("NetClient") if is_instance_valid(main) else null
	if depot == null or d.is_empty() or int(d.match_id) != match_id & 0xFF:
		return
	apply(depot, d, client.get("units") if client else {})

## The wagon of the packet into the client's depot: a plain puppet of that id is swapped for a wagon in its pose
static func apply(depot: CartDepot, d: Dictionary, units: Dictionary) -> void:
	var cart := depot.cart_by_id(int(d.id))
	var w := cart as ComebackWagon
	if w == null:
		w = ComebackWagon.create(int(d.team), depot.role != CartDepot.ROLE_SERVER) as ComebackWagon
		w.cart_id = int(d.id)
		w.puppet = true
		var at := Vector3.ZERO
		var yaw := 0.0
		if cart:
			at = cart.global_position
			yaw = cart.rotation.y
			for i in MuleCart.SEAT_COUNT:
				var unit = cart.seats[i]
				if unit != null and is_instance_valid(unit):
					w.seats[i] = unit
					unit.ride = w
			depot.carts.erase(cart)
			# out of the world at once: a queued free keeps its body for the frame, and the wagon spawned inside it is
			# pushed out of it (1.2 m in tests/suites/wagon.gd, part net)
			if cart.get_parent():
				cart.get_parent().remove_child(cart)
			cart.queue_free()
		depot.adopt(w)
		if cart:
			w.reset_at(at, yaw)
	w.armour = float(d.armour)
	var id := int(d.seat3)
	var unit: BaseCharacter = units.get(id) if id != NO_SEAT else null
	var was = w.seats[3]
	if was != null and was != unit and is_instance_valid(was) and was.ride == w:
		was.ride = null
	w.seats[3] = unit
	if unit:
		unit.ride = w
