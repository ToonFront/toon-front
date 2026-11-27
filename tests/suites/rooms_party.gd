extends "res://tests/lib/net_case.gd"
# M7 step 3 (feature rooms3, 2026-11-23), design note (b): one end-to-end check through the room host, a party of 2 lands
# on one side of one room. The host runs in this process with at most 2 rooms (children: today's match server).
#   1. Eight solo joiners fill room 1, four a side: one bot seat is left on each side.
#   2. A party of 2 queues (QUEUE 132: size 2, tier hard). No side of room 1 seats both, so the queue opens room 2 on
#      the next map at the party's tier (section 12: "no fit: open a room on the next map, with the party's tier").
#   3. Its friend follows with the party code (PARTY_JOIN): the party sits on one side of room 2, in bot seats.
#   4. A solo joiner after them fills the old room first (B14: most humans first).
# The host reads each room's state over its status socket (ASK 133 -> INFO 134). Clients are raw packets and the host
# is loaded by path, so the suite runs on the base build too. 3 Godot processes (this one and two rooms): run it alone,
# `--only rooms_party -j 1` ("slow" in rooms.list, like rooms_host).

const HOST_PATH := "res://scripts/rooms/room_host.gd"

const PARTY_JOIN := 82 # scripts/front/front_net.gd
const PARTY_INFO := 83
const POOL := 131 # scripts/net/input_pool.gd
const POINTER := 0
const QUEUE := 132 # scripts/rooms/room_queue.gd: [132][party size][tier index]
const BOOT_S := 45.0
const FILL := 8

const LABELS := [
	"eight solo joiners fill one room, four a side (one child)",
	"a party of 2 that one side of that room cannot seat gets a new room, on the next map and at the party's tier",
	"its friend follows the party code into the same room: the party of 2 sits on one side of one room",
	"the party took bot seats: its room still holds 10 units, 2 of them human (INFO); each friend's snapshot holds its side, both humans (rule 5 may cull enemies)",
	"a solo joiner after them fills the old room first (B14): 9 humans there, 2 in the new one",
	"the host reads each room's state (INFO 134): humans and bots a side, map and tier",
]

var Host = null
var host: Node = null

## A client made of packets: WELCOME (seat), REFUSED, snapshots (units, humans), PARTY_INFO (code, side)
class Raw:
	var t := NetTransport.new()
	var seat: int = -1
	var match_id: int = 0
	var refused: int = -1
	var party: Dictionary = {}
	var last_tick: int = -1
	var units: int = 0
	var humans: int = 0
	var _seq: int = 0
	var _last_cmd_ms: float = 0.0
	var _last_ping_ms: float = 0.0

	func _init(port: int) -> void:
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
				NetProtocol.REFUSED:
					refused = buf.get_u8()
				NetProtocol.SNAP:
					var s := NetProtocol.read_snapshot(buf)
					last_tick = maxi(last_tick, s.tick)
					units = s.units.size()
					humans = s.units.filter(func(u: Dictionary) -> bool: return u.bits & NetProtocol.U_HUMAN != 0).size()
				PARTY_INFO:
					party = FrontNet.read_party_info(buf)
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

	func close() -> void:
		send(NetProtocol.bye())
		t.poll()
		t.close()

func run() -> void:
	timeout_sec = 300.0
	net_setup("rooms-party")
	Host = load(HOST_PATH) if ResourceLoader.exists(HOST_PATH) else null
	if not check("scripts/rooms/room_host.gd is there (class RoomHost)", Host != null):
		for label: String in LABELS:
			check(label, false, "no RoomHost")
		return
	await _party()
	stop_all()
	await wall_wait(0.5)
	check_logs_clean()

func finish() -> void:
	if host != null and is_instance_valid(host):
		host.close_all() # its children end with it
	super.finish()

# ---- helpers --------------------------------------------------------------------------------

## The wire index of "hard", read from the queue's tier ladder (the QUEUE packet's tier byte is a LADDER index)
static func tier_hard() -> int:
	var queue_path := "res://scripts/rooms/room_queue.gd"
	return (load(queue_path).tiers() as Array).find("hard") if ResourceLoader.exists(queue_path) else 2

func free_port_from(a: int, b: int) -> int:
	for p in range(a, b + 1):
		var probe := TCPServer.new()
		if probe.listen(p, "127.0.0.1") == OK:
			probe.stop()
			return p
	return -1

func pump(raws: Array, seconds: float, done: Callable = Callable()) -> bool:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		for r: Raw in raws:
			r.pump()
		if done.is_valid() and done.call():
			return true
		await process_frame
	return false

static func coded(kind: int, text: String) -> PackedByteArray:
	var buf := NetProtocol.writer()
	buf.put_u8(kind)
	NetProtocol.write_name(buf, text)
	return buf.data_array

## A raw client: (QUEUE), (PARTY_JOIN), POOL, HELLO, as a NetClient sends them; waits for its seat
func join(port: int, others: Array, queue: PackedByteArray = PackedByteArray(), code: String = "") -> Raw:
	var r := Raw.new(port)
	await pump([r] + others, 5.0, r.connected)
	if not queue.is_empty():
		r.send(queue)
	if code != "":
		r.send(coded(PARTY_JOIN, code))
	r.send(PackedByteArray([POOL, POINTER]))
	r.send(NetProtocol.hello("Raw", 255, 100))
	await pump([r] + others, BOOT_S, func() -> bool: return r.seat >= 0 or r.refused >= 0 or r.closed())
	return r

func room_procs(prefix: String) -> void:
	for row: Dictionary in host.opened:
		var proc := {"pid": int(row.pid), "log": "%s-room%d.log" % [prefix, int(row.room)], "report": "%s-room%d.jsonl" % [prefix, int(row.room)], "name": "room%d" % int(row.room)}
		if not procs.any(func(p: Dictionary) -> bool: return p.pid == proc.pid):
			procs.append(proc)

## The room (its id) and team a raw client sits in, from the rooms' own reports ("seated" rows): [room, team] or [-1, -1]
func where(r: Raw) -> Array:
	for proc: Dictionary in procs:
		for row: Dictionary in events(proc, "seated"):
			if int(row.seat) == r.seat and int(proc.name.trim_prefix("room")) == _room_of(r):
				return [int(proc.name.trim_prefix("room")), int(row.team)]
	return [-1, -1]

## Which room a raw client was relayed into: the room whose humans include it (a seat is only unique inside a room)
var _rooms_of: Dictionary = {} # Raw -> room id, noted as each joins
func _room_of(r: Raw) -> int:
	return int(_rooms_of.get(r, -1))

## The room ids the host has relayed humans into, before and after a join: the new member's room
func _members() -> Dictionary:
	var out := {}
	for room in host.rooms:
		for peer: int in room.members:
			if room.members[peer]:
				out[peer] = room.id
	return out

func join_noted(port: int, others: Array, queue: PackedByteArray = PackedByteArray(), code: String = "") -> Raw:
	var before := _members()
	var r := await join(port, others, queue, code)
	for peer: int in _members():
		if not before.has(peer):
			_rooms_of[r] = _members()[peer]
	return r

## A room's [humans, humans + bots] from its last INFO (rule 5 leaves culled enemies out of a client's snapshot, so the
## room's own count is the one that knows all its units)
func seats_of(room_id: int) -> Array:
	for room in host.rooms:
		var info = room.get("info")
		if room.id == room_id and info is Dictionary and not info.is_empty():
			var hs: Array = info.get("humans", [0, 0])
			var bs: Array = info.get("bots", [0, 0])
			return [int(hs[0]) + int(hs[1]), int(hs[0]) + int(hs[1]) + int(bs[0]) + int(bs[1])]
	return []

func humans_of(room_id: int) -> int:
	for room in host.rooms:
		if room.id == room_id:
			return room.humans()
	return -1

# ---- the party ------------------------------------------------------------------------------

func _party() -> void:
	var lo := Ports.at(9230)
	var port := free_port_from(lo, lo + 1)
	if not check("a free port in %d-%d for the host in this process" % [lo, lo + 1], port > 0):
		return
	var prefix := work_dir.path_join("party")
	host = Host.new({"port": str(port), "room_ports": "%d-%d" % [lo + 4, lo + 11], "max_rooms": "2", "room_idle_s": "60",
		"connect_limit": "0", "map": "cove", "bots": "idle", "stats_log": "0", "quit_after": str(int(timeout_sec + 30)),
		"room_report": prefix, "room_log": prefix, "report": work_dir.path_join("host_party.jsonl")})
	root.add_child(host)
	await wall_wait(0.3)

	# 1. eight solo joiners: one room, four a side
	var all: Array = []
	for i in FILL:
		all.append(await join_noted(port, all))
	room_procs(prefix)
	await pump(all, 1.5) # the host's view of room 1 catches up (INFO once a second)
	var teams := all.map(func(r: Raw) -> int: return where(r)[1])
	var first_room: int = _room_of(all[0])
	check(LABELS[0], all.all(func(r: Raw) -> bool: return r.seat >= 0) and host.spawned == 1 and teams.count(0) == 4 and teams.count(1) == 4,
		"seats %s, teams %s, children %d" % [str(all.map(func(r: Raw) -> int: return r.seat)), str(teams), host.spawned])

	# 2. a party of 2 (tier hard) queues: room 1 has one bot seat a side
	var ann := await join_noted(port, all, PackedByteArray([QUEUE, 2, tier_hard()]))
	await pump(all + [ann], 5.0, func() -> bool: return str(ann.party.get("code", "")) != "")
	room_procs(prefix)
	var ann_room := _room_of(ann)
	var want_map := String(MapRegistry.next_id(&"cove"))
	var match_row: Dictionary = {}
	for proc: Dictionary in procs:
		if proc.name == "room%d" % ann_room:
			match_row = await wait_for(proc, func(row: Dictionary) -> bool: return row.get("event") == "match", 10.0)
	check(LABELS[1], ann.seat >= 0 and ann_room != first_room and host.spawned == 2 and str(match_row.get("map", "")) == want_map
		and str(match_row.get("difficulty", "")) == "hard",
		"seat %d, room %d (room 1 is %d), children %d, the room's match row %s (want %s, hard)" % [ann.seat, ann_room, first_room, host.spawned,
		str(match_row), want_map])

	# 3. the friend follows the party code
	var bob := await join_noted(port, all + [ann], PackedByteArray(), str(ann.party.get("code", "")))
	await pump(all + [ann, bob], 5.0, func() -> bool: return str(bob.party.get("code", "")) != "" and ann.humans >= 2)
	var a_at := where(ann)
	var b_at := where(bob)
	check(LABELS[2], bob.seat >= 0 and a_at[0] == b_at[0] and a_at[0] > 0 and a_at[1] == b_at[1] and a_at[1] >= 0
		and str(bob.party.get("code", "")) == str(ann.party.get("code", "-")),
		"Ann room %d team %d, Bob room %d team %d; codes %s / %s" % [a_at[0], a_at[1], b_at[0], b_at[1], ann.party.get("code", ""), bob.party.get("code", "")])
	await pump(all + [ann, bob], 1.5) # the host's INFO (once a second) counts the friend
	var two_seats := seats_of(ann_room)
	check(LABELS[3], two_seats == [2, 10] and ann.units >= 5 and ann.humans == 2 and bob.units >= 5 and bob.humans == 2,
		"room %d [humans, seats] %s; Ann's snapshot %d rows, %d human; Bob %d, %d" % [ann_room, str(two_seats), ann.units, ann.humans, bob.units, bob.humans])

	# 4. a solo joiner: the old room first
	var cy := await join_noted(port, all + [ann, bob])
	await pump(all + [ann, bob, cy], 1.5)
	check(LABELS[4], cy.seat >= 0 and _room_of(cy) == first_room and humans_of(first_room) == 9 and humans_of(ann_room) == 2 and host.spawned == 2,
		"Cy in room %d; humans: room %d %d, room %d %d; children %d" % [_room_of(cy), first_room, humans_of(first_room), ann_room, humans_of(ann_room), host.spawned])

	# the host's own view (INFO): room 1 at 9 humans (5 + 4), room 2 the party on one side
	var infos := {}
	for room in host.rooms:
		var info = room.get("info")
		infos[room.id] = info if info is Dictionary else {}
	var one: Dictionary = infos.get(first_room, {})
	var two: Dictionary = infos.get(ann_room, {})
	var one_h: Array = one.get("humans", [])
	var two_h: Array = two.get("humans", [])
	check(LABELS[5], one_h.size() == 2 and one_h[0] + one_h[1] == 9 and one.get("bots", []).reduce(func(a: int, b: int) -> int: return a + b, 0) == 1
		and str(one.get("map", "")) == "cove" and two_h.size() == 2 and two_h.has(2) and two_h.has(0) and str(two.get("map", "")) == want_map
		and str(two.get("tier", "")) == "hard", "room %d %s; room %d %s" % [first_room, str(one), ann_room, str(two)])
	for r: Raw in all + [ann, bob, cy]:
		r.close()
	await wall_wait(0.3)
