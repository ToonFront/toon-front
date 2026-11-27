class_name EscortNet
extends RefCounted
# Escort on the wire (feature escort, block 150-159): the server tells every seated client the round, the cart and the
# clock in one small packet, every EscortMode.NET_EVERY physics frames and once more at the end. A client puts its own
# cart on the route from it (EscortMode.apply_state); it runs no rules. ArcNet's pattern (scripts/arc/arc_net.gd).
#
#   [150 u8][match u8][round u8][phase u8][attackers u8][passed u8][pushers u8][winner + 2 u8]
#   [bits u8: 1 Blue delivered, 2 Red delivered, 4 contested, 8 overtime][s, cm u16][clock, ds u16][phase time, ds u16]
#   [Blue's best, cm u16][Red's best, cm u16][Blue's time, ds u16][Red's time, ds u16]

const PACKET: int = 150

static func encode(m: EscortMode, match_id: int) -> PackedByteArray:
	var buf := NetProtocol.writer()
	buf.put_u8(PACKET)
	buf.put_u8(match_id & 0xFF)
	buf.put_u8(m.round_index)
	buf.put_u8(m.phase)
	buf.put_u8(m.attackers)
	buf.put_u8(m.passed)
	buf.put_u8(clampi(m.pushers, 0, 255))
	buf.put_u8(m.winner + 2)
	var r: Array = m.results
	buf.put_u8((1 if bool(r[0]["done"]) else 0) | (2 if bool(r[1]["done"]) else 0) | (4 if m.contested else 0) | (8 if m.in_overtime else 0))
	buf.put_u16(_cm(m.s))
	buf.put_u16(_ds(m.clock))
	buf.put_u16(_ds(m.phase_time))
	buf.put_u16(_cm(float(r[0]["best"])))
	buf.put_u16(_cm(float(r[1]["best"])))
	buf.put_u16(_ds(float(r[0]["time"])))
	buf.put_u16(_ds(float(r[1]["time"])))
	return buf.data_array

## Read after the type byte; {} when the packet is short
static func decode(buf: StreamPeerBuffer) -> Dictionary:
	if buf.get_available_bytes() < 22:
		return {}
	var d := {"match_id": buf.get_u8(), "round_index": buf.get_u8(), "phase": buf.get_u8(), "attackers": buf.get_u8(), "passed": buf.get_u8(),
		"pushers": buf.get_u8(), "winner": buf.get_u8() - 2}
	var bits := buf.get_u8()
	d["contested"] = bits & 4 != 0
	d["overtime"] = bits & 8 != 0
	d["s"] = buf.get_u16() / 100.0
	d["clock"] = buf.get_u16() / 10.0
	d["phase_time"] = buf.get_u16() / 10.0
	var best := [buf.get_u16() / 100.0, buf.get_u16() / 100.0]
	var time := [buf.get_u16() / 10.0, buf.get_u16() / 10.0]
	d["results"] = [{"done": bits & 1 != 0, "time": time[0], "best": best[0]}, {"done": bits & 2 != 0, "time": time[1], "best": best[1]}]
	return d

static func _cm(metres: float) -> int:
	return clampi(roundi(metres * 100.0), 0, 65535)

static func _ds(seconds: float) -> int:
	return clampi(roundi(seconds * 10.0), 0, 65535)

## The server: the state to every seated client
static func broadcast(m: EscortMode) -> void:
	var server := m.get_tree().root.get_node_or_null("NetServer") as NetServer
	if server == null or server.clients.is_empty():
		return
	var bytes := encode(m, server.match_id)
	for c: NetServer.Client in server.clients.values():
		if c.seat >= 0:
			server.transport.send(c.peer, bytes)

## A client: a packet for the match it is in goes to that match's escort mode
static func receive(main: Node, buf: StreamPeerBuffer, match_id: int) -> void:
	var game := main.get_node_or_null("GameManager") as GameManager if is_instance_valid(main) else null
	var mode := game.mode as EscortMode if game else null
	var d := decode(buf)
	if mode and not d.is_empty() and int(d.match_id) == match_id & 0xFF:
		mode.apply_state(d)
