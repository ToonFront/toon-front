class_name RoomRejoin
extends RefCounted
# Rejoin (GAME_DESIGN 10 "Fallbacks": a player who dropped in the last 2 minutes gets the same room back; M7, lane
# rooms5). Pure helpers the room host calls through one-line hooks; no new packet.
#   - Who: the session tag (GUEST_TAG 22, feature safety): 8 random bytes a client makes once a play session and keeps in
#     memory only. The same tag is the same player; nobody else can know it. A page reload is a new session (safety's
#     rule: nothing stored on the device), so a reload joins the queue like anyone.
#   - A drop: a seated human's connection ends without BYE (a polite leave, Home or Quit, sends BYE and holds nothing;
#     a connection the room ended - a refusal, a removal - holds nothing either).
#   - The host learns the player's side from what the room sends it (WELCOME's seat, then the ROSTER row of that seat).
#   - On a drop the room keeps one seat on that side for SECONDS (a hold, like a party's: the queue counts it as taken,
#     and the room does not close as idle while a hold lives). The tag's next HELLO within that time goes to that room,
#     its team wish set to that side (NetServer._seat honours it); after it, the hold is gone and the queue decides.

const SECONDS: float = 120.0
const WHY: String = "rejoin"
## A polite leave keeps its socket open this long after the BYE, or until the server hangs up (NetClient.leave)
const LEAVE_LINGER_MS: int = 250

## After a BYE: polls `t` until the server hangs up or LEAVE_LINGER_MS pass, then the caller closes it. Godot's WebSocket
## server reads a peer's packets only while its socket is open, so a BYE that reaches it in one read with the close
## frame is lost, and the leave counts as a drop (probe 2026-11-23: put, poll, close lost the BYE 9 times of 9; polling
## until the server read it kept it 9 of 9). The wait also lets a simulated line (netsim) release the BYE.
static func linger(t: NetTransport, ms: int = LEAVE_LINGER_MS) -> void:
	var until := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < until and t.state() == NetTransport.State.CONNECTED:
		t.poll()
		t.receive() # what still arrives is not read any more
		OS.delay_msec(2)

## The tag as a key ("" for none: an older client sends no tag)
static func key(tag: PackedByteArray) -> String:
	return tag.hex_encode() if tag.size() == 8 else ""

## A packet the room sends this joiner: its seat (WELCOME), then its side (the ROSTER row of that seat)
static func on_room_packet(j: Object, bytes: PackedByteArray) -> void:
	if bytes.is_empty():
		return
	match bytes[0]:
		NetProtocol.WELCOME:
			var buf := NetProtocol.reader(bytes)
			buf.get_u8()
			j.set("seat", int(NetProtocol.read_welcome(buf).seat))
		NetProtocol.ROSTER:
			var buf := NetProtocol.reader(bytes)
			buf.get_u8()
			for row: Dictionary in NetProtocol.read_roster(buf).rows:
				if int(row.id) == int(j.get("seat")):
					j.set("side", int(row.team))

## The joiner's connection ended: a drop of a seated human holds its seat for SECONDS. Returns the hold or {}.
static func on_left(j: Object, room: Object, now: float) -> Dictionary:
	if room == null or str(j.get("tag")) == "" or not j.get("human") or j.get("bye") or not int(j.get("side")) in [0, 1]:
		return {}
	var hold := {"peer": -1, "code": "", "side": int(j.get("side")), "seats": 1, "until_ms": now + SECONDS * 1000.0, "tag": str(j.get("tag"))}
	(room.get("holds") as Array).append(hold)
	return hold

## A returning tag: [the room that holds its seat, the side], the hold taken; [null, -1] when none
static func take(rooms: Array, tag: String, now: float) -> Array:
	if tag == "":
		return [null, -1]
	for room: Object in rooms:
		var holds: Array = room.get("holds")
		for h: Dictionary in holds:
			if str(h.get("tag", "")) == tag and now < float(h.until_ms):
				holds.erase(h)
				return [room, int(h.side)]
	return [null, -1]

## True while the room keeps a dropped player's seat (it does not close as idle)
static func holds_seat(room: Object, now: float) -> bool:
	return (room.get("holds") as Array).any(func(h: Dictionary) -> bool: return str(h.get("tag", "")) != "" and now < float(h.until_ms))

## The held packets with HELLO's team wish set to `side` (HELLO = [1][version][name: length + UTF-8][wish][interp])
static func with_side(held: Array[PackedByteArray], side: int) -> void:
	for i in held.size():
		var bytes := held[i]
		if bytes.size() >= 3 and bytes[0] == NetProtocol.HELLO:
			var at := 3 + int(bytes[2])
			if at < bytes.size():
				bytes[at] = side
				held[i] = bytes
