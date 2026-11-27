extends "res://tests/lib/net_case.gd"
# Rejoin (GAME_DESIGN 10 "Fallbacks": a player who dropped in the last 2 minutes gets the same room back; M7, lane
# rooms5). A room host in this process (scripts/rooms/room_host.gd) and its room children; raw clients made of packets
# (GUEST_TAG, POOL, HELLO, then pings and empty commands), as rooms_party has them. A drop is a socket closed without
# BYE; the player is the same when its session tag (GUEST_TAG, 8 bytes kept in memory for the play session) is.
#   0 Bob (blue) and Ann (red) share a room; Ann drops; Cy joins on red while she is away (the child would seat a
#     plain joiner on blue now): Ann returns 4 s after her drop -> the same room, red, routed "rejoin"
#   1 while Ann is away the host keeps her seat: the room's view counts one more human on red than are connected
#   2 a polite leave (BYE) holds nothing: the real client Dee (a NetClient process) sits, leaves by quit_after, and no
#     new seat is held
#   3 the room stays open while a dropped player's seat is held, even with nobody in it (room_idle_s=3)
#   4 Ann drops again and returns after 2 minutes (123 s): the hold is gone and the queue places her (a new room)

const HOST_PATH := "res://scripts/rooms/room_host.gd"
const POOL := 131
const POINTER := 0
const BOOT_S := 20.0
const REJOIN_S := 120.0
const IDLE_S := 3.0
## Label 2's real client leaves (NetClient._quit: leave(), then quit) this long after it starts: time to boot and sit
const DEE_QUIT_S := 25

const LABELS := [
	"a player who dropped returns within 2 minutes (4 s): the same room and the same side, routed as a rejoin, though a plain joiner would get the other side now",
	"while the dropped player is away the host keeps the seat: the room's view counts one more human on that side than are connected",
	"a polite leave (BYE) is not a drop: it holds no seat",
	"a room whose only humans left stays open while a dropped player's seat is held (room_idle_s=3 s, checked 10 s later)",
	"after 2 minutes (returns 123 s after the drop) the seat is gone: the queue places the player, in a new room",
]

var Host = null
var host: Node = null
var report_path: String = ""

## A client made of packets: WELCOME (seat), ROSTER (its side), REFUSED
class Raw:
	var t := NetTransport.new()
	var tag := PackedByteArray()
	var seat: int = -1
	var team: int = -1
	var match_id: int = 0
	var refused: int = -1
	var last_tick: int = -1
	var _seq: int = 0
	var _last_cmd_ms: float = 0.0
	var _last_ping_ms: float = 0.0

	func _init(port: int, session_tag: PackedByteArray) -> void:
		tag = session_tag
		t.use_webrtc = false
		t.connect_to("ws://127.0.0.1:%d" % port)

	func send(bytes: PackedByteArray) -> void:
		t.send(NetTransport.SERVER_PEER, bytes)
		t.poll_out()

	func connected() -> bool:
		return t.state() == NetTransport.State.CONNECTED

	func closed() -> bool:
		return t.state() == NetTransport.State.CLOSED

	func pump() -> void:
		t.poll()
		var now := NetTransport.now_ms()
		for packet in t.receive():
			var buf := NetProtocol.reader(packet[1])
			match buf.get_u8():
				NetProtocol.WELCOME:
					var w := NetProtocol.read_welcome(buf)
					seat = w.seat
					match_id = w.match_id
				NetProtocol.ROSTER:
					for row: Dictionary in NetProtocol.read_roster(buf).rows:
						if int(row.id) == seat:
							team = int(row.team)
				NetProtocol.REFUSED:
					refused = buf.get_u8()
				NetProtocol.SNAP:
					last_tick = maxi(last_tick, NetProtocol.read_snapshot(buf).tick)
		if seat >= 0 and now - _last_ping_ms >= 500.0:
			_last_ping_ms = now
			send(NetProtocol.ping(int(now) & 0x7FFFFFFF))
		if seat >= 0 and now - _last_cmd_ms >= 50.0:
			_last_cmd_ms = now
			_seq += 1
			var cmd := NetCmd.new()
			cmd.seq = _seq
			cmd.view_tick = maxi(last_tick, 0)
			send(NetProtocol.cmds([cmd], match_id))
		t.poll_out()

	## A drop: the socket closes, no BYE
	func drop() -> void:
		t.close()

	## A leave with BYE. In this process the BYE can be lost: the host shares the thread, so it reads the BYE in one
	## read with the close frame (labels 3 and 4 do not depend on it; label 2 uses a real client process)
	func leave() -> void:
		send(NetProtocol.bye())
		t.poll()
		t.close()

func run() -> void:
	timeout_sec = 290.0
	net_setup("rooms-rejoin")
	Host = load(HOST_PATH) if ResourceLoader.exists(HOST_PATH) else null
	if not check("scripts/rooms/room_host.gd is there (class RoomHost)", Host != null):
		return
	var lo := Ports.at(9210)
	var port := free_port(lo, lo + 1)
	if not check("a free port in %d-%d for the host in this process" % [lo, lo + 1], port > 0):
		return
	var prefix := work_dir.path_join("rejoin")
	report_path = work_dir.path_join("host_rejoin.jsonl")
	host = Host.new({"port": str(port), "room_ports": "%d-%d" % [lo + 4, lo + 11], "max_rooms": "2", "room_idle_s": str(IDLE_S),
		"connect_limit": "0", "map": "cove", "bots": "idle", "stats_log": "0", "quit_after": str(int(timeout_sec + 30)),
		"room_report": prefix, "room_log": prefix, "report": report_path})
	root.add_child(host)
	await wall_wait(0.3)
	await _rejoin(port)
	stop_all()
	await wall_wait(0.5)

func finish() -> void:
	if host != null and is_instance_valid(host):
		host.close_all() # its children end with it
	super.finish()

# ---- helpers --------------------------------------------------------------------------------

func pump(raws: Array, seconds: float, done: Callable = Callable()) -> bool:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		for r: Raw in raws:
			r.pump()
		if done.is_valid() and done.call():
			return true
		OS.delay_msec(5)
		await process_frame
	return false

static func make_tag(n: int) -> PackedByteArray:
	var out := PackedByteArray()
	for i in 8:
		out.append((n * 37 + i * 11) & 0xFF)
	return out

## GUEST_TAG, POOL, HELLO as a NetClient sends them; waits for the seat and the side
func join(port: int, tag: PackedByteArray, others: Array, who: String) -> Raw:
	var r := Raw.new(port, tag)
	await pump([r] + others, 5.0, r.connected)
	r.send(NetProtocol.guest_tag(tag))
	r.send(PackedByteArray([POOL, POINTER]))
	r.send(NetProtocol.hello(who, 255, 100))
	await pump([r] + others, BOOT_S, func() -> bool: return (r.seat >= 0 and r.team >= 0) or r.refused >= 0 or r.closed())
	return r

## The host's routing of the last joiner it seated: {room, side, why} from its report ({} before)
func last_route() -> Dictionary:
	var all := rows({"report": report_path}).filter(func(row: Dictionary) -> bool: return row.get("event") == "queued")
	return all.back() if not all.is_empty() else {}

## Seats held for dropped players, in all rooms
func _holds() -> int:
	var n := 0
	for r in host.rooms:
		n += r.holds.size()
	return n

func room_of(id: int):
	for r in host.rooms:
		if r.id == id:
			return r
	return null

## Humans on each side the host's view counts for room `id`, minus the connected humans the test knows of
func view_humans(id: int) -> Array:
	var r = room_of(id)
	if r == null:
		return [-1, -1]
	var v: Dictionary = host.view(r, NetTransport.now_ms())
	return v.get("humans", [0, 0])

# ---- the checks -------------------------------------------------------------------------------

func _rejoin(port: int) -> void:
	var ann_tag := make_tag(1)
	var bob := await join(port, make_tag(2), [], "Bob")
	var ann := await join(port, ann_tag, [bob], "Ann")
	var room1: int = int(last_route().get("room", -1))
	if not check("Bob and Ann are seated in one room, on two sides", bob.team >= 0 and ann.team >= 0 and bob.team != ann.team,
			"[Bob seat %d team %d, Ann seat %d team %d, room %d]" % [bob.seat, bob.team, ann.seat, ann.team, room1]):
		for label: String in LABELS:
			check(label, false, "[no room to rejoin]")
		return
	var ann_side := ann.team
	ann.drop()
	var dropped_ms := Time.get_ticks_msec()
	await pump([bob], 1.0)
	var cy := await join(port, make_tag(3), [bob], "Cy")
	await pump([bob, cy], 0.5)
	var held_view := view_humans(room1)
	# label 1: connected humans are Bob and Cy; the view counts Ann's held seat too
	var connected := [0, 0]
	for r: Raw in [bob, cy]:
		if r.team in [0, 1]:
			connected[r.team] += 1
	var plain_side := 0 if connected[0] <= connected[1] else 1 # NetServer._seat for a joiner with no wish
	var wait_ms := 4000 - (Time.get_ticks_msec() - dropped_ms)
	if wait_ms > 0:
		await pump([bob, cy], wait_ms / 1000.0)
	var back := await join(port, ann_tag, [bob, cy], "Ann")
	var route := last_route()
	check(LABELS[0], int(route.get("room", -2)) == room1 and back.team == ann_side and str(route.get("why", "")) == "rejoin" and plain_side != ann_side,
		"[room %s (was %d), team %d (was %d; a plain joiner %d), why '%s', seat %d]" % [route.get("room", "-"), room1, back.team, ann_side, plain_side, route.get("why", ""), back.seat])
	check(LABELS[1], held_view[ann_side] == connected[ann_side] + 1 and held_view[1 - ann_side] == connected[1 - ann_side],
		"[view humans %s, connected %s, held side %d]" % [held_view, connected, ann_side])

	# 2: a polite leave, by the real client: a NetClient process (its leave() is what Home, Quit and the Rooms screen
	# run). It joins, sits, and leaves politely after DEE_QUIT_S (quit_after). A BYE the host reads in one read with
	# the close frame is lost, and the leave would hold a seat like a drop.
	var holds_before := _holds()
	var dee := start_client(port, ["name=Dee", "pool=pointer", "quit_after=%d" % DEE_QUIT_S], "dee")
	var dee_until := Time.get_ticks_msec() + (DEE_QUIT_S + 20) * 1000
	while Time.get_ticks_msec() < dee_until and alive(dee):
		await pump([bob, cy, back], 0.5)
	await pump([bob, cy, back], 1.0)
	var dee_seat := -1
	for row: Dictionary in events(dee, "stats"):
		dee_seat = maxi(dee_seat, int(row.get("seat", -1)))
	var dee_holds := _holds() - holds_before
	check(LABELS[2], dee_seat >= 0 and not alive(dee) and dee_holds == 0,
		"[the real client Dee: seat %d, ended %s; holds %d before, %d new after its leave]" % [dee_seat, not alive(dee), holds_before, dee_holds])

	# 3: Ann drops again; Bob and Cy leave: nobody is in the room, but Ann's seat is held
	back.drop()
	dropped_ms = Time.get_ticks_msec()
	bob.leave()
	cy.leave()
	await wall_wait(10.0)
	var still := room_of(room1) != null
	check(LABELS[3], still, "[room %d %s 10 s after its last human left (idle limit %.0f s)]" % [room1, "open" if still else "closed", IDLE_S])

	# 4: after 2 minutes
	var left_ms := int((REJOIN_S + 3.0) * 1000.0) - (Time.get_ticks_msec() - dropped_ms)
	if left_ms > 0:
		await wall_wait(left_ms / 1000.0)
	var late := await join(port, ann_tag, [], "Ann")
	var late_route := last_route()
	check(LABELS[4], late.seat >= 0 and str(late_route.get("why", "")) != "rejoin" and int(late_route.get("room", room1)) != room1,
		"[%.0f s after the drop: room %s (was %d), why '%s', seat %d]" % [(Time.get_ticks_msec() - dropped_ms) / 1000.0, late_route.get("room", "-"), room1, late_route.get("why", ""), late.seat])
	late.leave()
	await wall_wait(0.3)
