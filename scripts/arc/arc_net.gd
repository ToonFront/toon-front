class_name ArcNet
extends RefCounted
# The match arc on the wire: the server tells every seated client the final stand, the overtime (side, zone, time
# left), the reprieves and how the match ended, in one small packet (NetProtocol.ARC, the arc's block 30-39). It goes
# out on every change and once a second (a client that joins late, or missed one, is right within a second); the
# client counts the overtime down between two packets.
#
#   [ARC u8][match u8][final stand side+1 u8][overtime side+1 u8][overtime flag index u8, 255 none]
#   [overtime left, centiseconds u16][bits u8: 1 blue reprieved, 2 red reprieved, 4 a draw][end reason u8:
#   MatchArc.END_REASONS]

static func encode(arc: MatchArc, match_id: int) -> PackedByteArray:
	var buf := NetProtocol.writer()
	buf.put_u8(NetProtocol.ARC)
	buf.put_u8(match_id & 0xFF)
	buf.put_u8(arc.final_stand_team + 1)
	buf.put_u8(arc.overtime_team + 1)
	var flag := arc.flag_index(arc.overtime_flag)
	buf.put_u8(flag if flag >= 0 else 255)
	buf.put_u16(clampi(roundi(arc.overtime_left * 100.0), 0, 65535))
	buf.put_u8((1 if arc.reprieve_at[0] >= 0.0 else 0) | (2 if arc.reprieve_at[1] >= 0.0 else 0) | (4 if arc.draw else 0))
	buf.put_u8(maxi(0, MatchArc.END_REASONS.find(arc.end_reason)))
	return buf.data_array

## Read after the type byte: {match_id, final_stand_team, overtime_team, overtime_flag, overtime_left, reprieved,
## draw, end_reason}; {} when the packet is short
static func decode(buf: StreamPeerBuffer) -> Dictionary:
	if buf.get_available_bytes() < 8:
		return {}
	var s := {"match_id": buf.get_u8(), "final_stand_team": buf.get_u8() - 1, "overtime_team": buf.get_u8() - 1}
	var flag := buf.get_u8()
	s["overtime_flag"] = -1 if flag == 255 else flag
	s["overtime_left"] = buf.get_u16() / 100.0
	var bits := buf.get_u8()
	s["reprieved"] = [bits & 1 != 0, bits & 2 != 0]
	s["draw"] = bits & 4 != 0
	var reason := buf.get_u8()
	s["end_reason"] = MatchArc.END_REASONS[reason] if reason < MatchArc.END_REASONS.size() else ""
	return s

## The server: the arc's state to every seated client
static func broadcast(arc: MatchArc) -> void:
	var server := arc.get_tree().root.get_node_or_null("NetServer") as NetServer
	if server == null or server.clients.is_empty():
		return
	var bytes := encode(arc, server.match_id)
	for c: NetServer.Client in server.clients.values():
		if c.seat >= 0:
			server.transport.send(c.peer, bytes)

## A client: a packet for the match it is in goes to that match's arc
static func receive(main: Node, buf: StreamPeerBuffer, match_id: int) -> void:
	var arc := main.get_node_or_null("MatchArc") as MatchArc if is_instance_valid(main) else null
	var state := decode(buf)
	if arc and not state.is_empty() and state.match_id == match_id & 0xFF:
		arc.apply_remote(state)
