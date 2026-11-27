class_name RoomHost
extends Node
# Many rooms behind one public port (M7 step 2, feature rooms; main approved the design 2026-11-23 16:37). The room host
# is a light process with no match scene (entry: scripts/rooms/room_host_main.gd). It takes every connection, reads
# the joiner's first packets, picks a room or opens one, and relays the frames both ways. A room is a child process:
# today's match server, unchanged, on a local port:
#   godot --headless --path <game> -- server port=<local> bind=127.0.0.1 transport=ws connect_limit=0 <the host's options>
# A child isolates its match by construction (every static, group and tree pause is its own; a crash ends one room).
#
#   - A joiner sends GUEST_TAG, (QUEUE 132), PARTY_JOIN (a party link), POOL (131) and HELLO. The host holds them until
#     HELLO, chooses the room, opens one local WebSocket to it, replays them in order (QUEUE stays here) and relays.
#   - The room (M7 step 3, feature rooms3): the room that holds the party code (an invite plays whatever its pool, D21);
#     else the one public queue, RoomQueue.place (pools first; section 12's keep rules; most humans, tier fit, ping),
#     which may open a room on the next map at the party's tier while fewer than `max_rooms` run; else the refusal of
#     step 1 (REFUSED 130 with the other pool) and the door's offline fallback, or REFUSED_FULL.
#   - The queue's view of a room: the room's own INFO (134), asked once a second over a status socket (ASK 133, a
#     connection with no HELLO), aged by the time since, plus the humans routed in that INFO does not count yet, plus
#     the seats a queued party holds for its friends (HOLD_SECONDS). A client that sends no QUEUE is a party of 1 at
#     the host's tier. Ping 0 for every room: all of them run on this machine.
#   - A DOOR_PING (the door's wake connection, no HELLO) goes to the party's room, else the busiest room; with no room
#     open it opens one, so the room is warm by the time PLAY is pressed (a child boots in a few seconds).
#   - The cap: `max_rooms=` or the env var TF_MAX_ROOMS (default 2). Railway bills memory, about 0.5 GB a room.
#   - An empty room (nobody relayed into it) closes after `room_idle_s=` (default 60 s): with nobody playing no child
#     runs, and the host alone sends nothing, so the service still sleeps.
#   - Every child sees its joiners from 127.0.0.1, so each runs with connect_limit=0 and the host runs NetGuard's
#     per-address limit (rule 8) on the real address. The safety's other rules hold on the guest tag, not the address.
#   - WebSocket only (hosted play already is): the host declines a WebRTC offer, and the relay to the child is local.
# The host mirrors each room's pool (the pool of its first human; none while no human is in it) and its party codes
# (read from the PARTY_INFO packets the child sends); the child keeps deciding (RoomPool, FrontServer).
# Step 4 (feature rooms3, RoomList): every room has a code, its link (ROOM_CODE 138 to each human it routes, before WELCOME).
#   - LIST_ASK 135 (a connection with no HELLO) is answered at once with LIST 136: the public rooms of the asker's pool.
#   - MAKE 137 before HELLO opens a private room (child options private=1, map=, mode=, difficulty=, one_side=1;
#     rotate=0 when the maker chose the map): the queue and the list never show it, and its code admits every pool.
#   - ROOM_JOIN 139 before HELLO: the room with that code (a public room keeps its pool rule in the child); no live room
#     with that code: REFUSED with reason 139.
#   - Rooms stay together after a match: the child plays the next match with the same connections (NetServer).

const NONE: int = -1
## A room's seats: a 5 v 5 match
const ROOM_SEATS: int = 10
const DEFAULT_MAX_ROOMS: int = 2
const IDLE_SECONDS: float = 60.0
## A room that has not taken a connection this long after it started, while someone waits for it, is closed
const BOOT_SECONDS: float = 30.0
## A connection that names no room (no HELLO, no DOOR_PING) in this time is hung up on
const ROUTE_SECONDS: float = 10.0
## Packets held for a joiner before its room takes it (a client sends four)
const HOLD_MAX: int = 16
## A queued party of N keeps N-1 seats on its side this long for the friends who follow its code
const HOLD_SECONDS: float = 30.0
## A party code no PARTY_INFO named for this long, with no member seated, leaves Room.parties (feature leaks; main 11-26)
const PARTY_KEEP_MS: float = 30.0 * 60.0 * 1000.0
## The host asks each room for its INFO this often, and at once after a joiner it routed there is seated
const ASK_MS: float = 1000.0
## ... and polls the status sockets this often (not every frame: the relay's loop stays as light as it was)
const ASK_POLL_MS: float = 50.0
## The reason first, the hang-up half a second later (a close in the same write loses the reason)
const HANG_UP_MS: float = 500.0
## A room still booting refuses the connection: try again this much later
const RETRY_MS: float = 150.0
## The host's loop sleeps this long a frame while anyone is connected: a relayed packet waits at most 2 ms (a server
## tick is 16.7 ms). 1 ms cost 0.049 vCPU for one room of two humans on a crowded machine (2026-11-23); 2 ms halves it.
const BUSY_SLEEP_USEC: int = 2000
## ... and this long while nobody is (nothing to relay; a new connection waits at most 20 ms)
const IDLE_SLEEP_USEC: int = 20000
## Options the host keeps for itself; every other option goes on to each room's server
const HOST_ONLY := ["server", "port", "bind", "transport", "connect_limit", "report", "max_rooms", "room_idle_s", "room_ports",
	"room_report", "room_log", "room_boot_s"]

## One room: a child match server on a local port
class Room extends RefCounted:
	var id: int = 0
	var port: int = 0
	var pid: int = 0
	var pool: int = NONE
	var ready: bool = false ## the child took a connection
	var opened_ms: float = 0.0
	var empty_ms: float = 0.0 ## since when nobody is relayed into it (-1 while someone is)
	var members: Dictionary = {} ## peer -> true for a human (it sent HELLO), false for a wake ping
	var parties: Dictionary = {} ## party code -> when last seen (ms), from the PARTY_INFO packets the child sends
	var party_of: Dictionary = {} ## peer -> its party's code (a party with a member in `members` never expires)
	var map: String = "" ## the map it opened on ("" = the room server's own first map)
	var tier: String = "" ## the bots' tier it opened with
	var info: Dictionary = {} ## its last INFO (RoomQueue.read_info), {} before the first
	var info_ms: float = -1.0
	var ask: NetTransport = null ## the status socket
	var ask_retry_ms: float = 0.0
	var asked_ms: float = -1.0
	var asks: Array[float] = [] ## when each unanswered ASK went out (an INFO answers the oldest)
	var pending: Dictionary = {} ## peer -> {side, welcome_ms}: routed humans its INFO does not count yet
	var holds: Array = [] ## {peer, code, side, seats, until_ms}: seats a queued party keeps for its friends
	var code: String = "" ## its link (RoomList.new_code): unique among the live rooms
	var private: bool = false ## made by MAKE: never in the queue or the list

	func humans() -> int:
		return members.values().count(true)

## One connection on the public port
class Joiner extends RefCounted:
	var peer: int = 0
	var since_ms: float = 0.0
	var held: Array[PackedByteArray] = []
	var pool: int = InputPool.POINTER ## a client that sends no POOL (an older build) is a pointer
	var size: int = 1 ## its party's size and tier, from QUEUE ("" = the host's tier)
	var tier: String = ""
	var code: String = ""
	var make: Dictionary = {} ## MAKE's settings (step 4): a private room
	var join: String = "" ## ROOM_JOIN's room code (step 4)
	var tag: String = "" ## feature rooms5: its session tag (RoomRejoin.key), its seat and side in the room, a polite leave
	var seat: int = -1
	var side: int = -1
	var bye: bool = false
	var human: bool = false
	var room: Room = null
	var up: NetTransport = null ## the local WebSocket to the room
	var live: bool = false ## `up` opened, the held packets went through
	var retry_ms: float = -1.0

var options: Dictionary = {}
var port: int = 8080
var max_rooms: int = DEFAULT_MAX_ROOMS
var listening: bool = false
var transport := NetTransport.new()
var guard: NetGuard = null
var rooms: Array[Room] = []
var joiners: Dictionary = {} ## peer -> Joiner
## Children started, and every room opened (the tests read both)
var spawned: int = 0
var opened: Array = [] ## {room, port, pid}
var refused_pool: int = 0
var refused_full: int = 0
var refused_busy: int = 0
## Set by the entry: adapt the main loop's sleep to the load (1 ms while relaying, 20 ms idle)
var own_loop: bool = false

var _idle_ms: float = IDLE_SECONDS * 1000.0
var _boot_ms: float = BOOT_SECONDS * 1000.0
var _ports := Vector2i(0, 0)
var _next_room: int = 1
var _busy_out: Array[int] = [] # peers refused by rule 8, answered after the poll that announced them
var _gone: Array[int] = [] # feature rooms5: peers whose socket closed, forgotten after that poll's packets (a BYE first)
var _kick_at: Dictionary = {} # peer -> when to hang up
var _reap: Array[int] = [] # killed children not reaped yet
var _tick_ms: float = 0.0
var _ask_poll_ms: float = 0.0
var _stats_ms: float = 0.0
var _stats_every_ms: float = 10000.0
var _report_file: FileAccess = null
var _code_rng := RandomNumberGenerator.new() # room codes; never the match's seeded generator

func _init(opts: Dictionary = {}) -> void:
	options = opts
	name = "RoomHost"
	port = int(opts.get("port", 8080))
	var env_cap := OS.get_environment("TF_MAX_ROOMS")
	max_rooms = maxi(1, int(opts.get("max_rooms", env_cap if env_cap != "" else str(DEFAULT_MAX_ROOMS))))
	_idle_ms = float(opts.get("room_idle_s", IDLE_SECONDS)) * 1000.0
	_boot_ms = float(opts.get("room_boot_s", BOOT_SECONDS)) * 1000.0
	var span := str(opts.get("room_ports", "%d-%d" % [port + 1, port + 40])).split("-")
	_ports = Vector2i(span[0].to_int(), span[span.size() - 1].to_int())
	_stats_every_ms = float(opts.get("stats_log", 10)) * 1000.0
	guard = NetGuard.new(opts) # rule 8 on the real address (connect_limit=, default 30 a minute)
	transport.use_webrtc = false # the relay is WebSocket only: decline an offer
	transport.flush_on_send = false # one write a frame (_process ends with poll_out)
	_code_rng.randomize()

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var report_path := str(options.get("report", ""))
	if report_path != "":
		_report_file = FileAccess.open(report_path, FileAccess.WRITE)
	var bind_address := str(options.get("bind", "127.0.0.1"))
	var err := transport.listen(port, bind_address)
	if err != OK:
		_say("cannot listen on %s:%d (error %d)" % [bind_address, port, err])
		_report({"event": "listen_failed", "port": port, "error": err})
		return
	listening = true
	transport.peer_joined.connect(_on_joined)
	transport.peer_left.connect(_on_left)
	_say("room host on %s:%d, at most %d rooms, an empty room closes after %.0f s" % [bind_address, port, max_rooms, _idle_ms / 1000.0])
	_report({"event": "listening", "port": port, "max_rooms": max_rooms, "idle_s": _idle_ms / 1000.0})

func _exit_tree() -> void:
	close_all()

## True while anyone is connected
func busy() -> bool:
	return not joiners.is_empty()

## Ends every room (their children) and the public port
func close_all() -> void:
	for room: Room in rooms.duplicate():
		_close(room, "quit")
	for pid: int in _reap:
		OS.is_process_running(pid)
	_reap.clear()
	if listening:
		transport.close()
		listening = false

# ---- the loop ----------------------------------------------------------------------------------

func _process(_delta: float) -> void:
	if not listening:
		return
	var now := NetTransport.now_ms()
	transport.poll()
	for peer: int in _busy_out:
		transport.send(peer, NetProtocol.refused(NetProtocol.REFUSED_BUSY))
		_kick_at[peer] = now + HANG_UP_MS
	_busy_out.clear()
	for packet: Array in transport.receive():
		_from_joiner(packet[0], packet[1], now)
	for peer: int in _gone: # feature rooms5: the socket's poll announces a close before it hands over a BYE sent just before
		_forget(peer)
	_gone.clear()
	for j: Joiner in joiners.values():
		_pump_up(j, now)
	transport.poll_out()
	if now - _ask_poll_ms >= ASK_POLL_MS:
		_ask_poll_ms = now
		for room: Room in rooms:
			_ask(room, now)
	for peer: int in _kick_at.keys():
		if now >= _kick_at[peer]:
			_kick_at.erase(peer)
			transport.kick(peer)
			_forget(peer)
	if now - _tick_ms >= 250.0:
		_tick_ms = now
		_rooms_tick(now)
	if _stats_every_ms > 0.0 and busy() and now - _stats_ms >= _stats_every_ms:
		_stats_ms = now
		_stats()
	if own_loop:
		OS.low_processor_usage_mode_sleep_usec = BUSY_SLEEP_USEC if busy() else IDLE_SLEEP_USEC

# ---- joiners -----------------------------------------------------------------------------------

func _on_joined(peer: int) -> void:
	if not guard.admit_connection(transport.address_of(peer), NetTransport.now_ms()): # rule 8: too many connects a minute
		refused_busy += 1
		_busy_out.append(peer) # not inside the socket's poll that announced the peer
		_report({"event": "refused", "peer": peer, "reason": "busy"})
		return
	var j := Joiner.new()
	j.peer = peer
	j.since_ms = NetTransport.now_ms()
	joiners[peer] = j

func _on_left(peer: int) -> void:
	_gone.append(peer)

func _forget(peer: int) -> void:
	var j: Joiner = joiners.get(peer)
	if j == null:
		return
	joiners.erase(peer)
	if j.up:
		j.up.close()
	if j.room:
		j.room.members.erase(peer)
		j.room.pending.erase(peer)
		j.room.holds = j.room.holds.filter(func(h: Dictionary) -> bool: return h.peer != peer)
		RoomRejoin.on_left(j, j.room, NetTransport.now_ms()) # feature rooms5: a drop keeps the seat 2 minutes
		_room_changed(j.room)

func _from_joiner(peer: int, bytes: PackedByteArray, now: float) -> void:
	var j: Joiner = joiners.get(peer)
	if j == null or bytes.is_empty() or _kick_at.has(peer):
		return
	if j.live:
		j.bye = j.bye or bytes[0] == NetProtocol.BYE # feature rooms5: a polite leave is not a drop
		j.up.send(NetTransport.SERVER_PEER, bytes)
		return
	j.held.append(bytes)
	if j.held.size() > HOLD_MAX:
		_kick_at[peer] = now
		return
	var buf := NetProtocol.reader(bytes)
	match buf.get_u8():
		FrontNet.PARTY_JOIN:
			j.code = FrontNet.clean_code(NetProtocol.read_name(buf))
		RoomQueue.QUEUE: # the host's own: not replayed to the room
			j.held.pop_back()
			var q := RoomQueue.read_queue(buf)
			j.size = q.size
			j.tier = q.tier
		InputPool.POOL:
			j.pool = InputPool.read_pool(buf)
		NetProtocol.GUEST_TAG: # feature rooms5: the session tag names a returning player (RoomRejoin)
			j.tag = RoomRejoin.key(NetProtocol.read_guest_tag(buf))
		RoomList.MAKE: # the host's own, like QUEUE
			j.held.pop_back()
			j.make = RoomList.read_make(buf)
		RoomList.ROOM_JOIN:
			j.held.pop_back()
			j.join = RoomList.read_code(buf)
		RoomList.LIST_ASK: # answered at once; the same connection may still join (ROOM_JOIN, HELLO)
			j.held.pop_back()
			var ask := RoomList.read_list_ask(buf)
			transport.send(peer, RoomList.list_packet(RoomList.rows(rooms.map(func(r: Room) -> Dictionary: return view(r, now)), ask.pool, ask.code)))
			j.since_ms = now
		NetProtocol.HELLO:
			j.human = true
			if j.room:
				j.room.members[peer] = true
			else:
				_route(j, now)
		FrontNet.DOOR_PING:
			if j.room == null:
				_route_ping(j, FrontNet.clean_code(NetProtocol.read_name(buf)), now)

## HELLO: a private room (MAKE), the room of a code (ROOM_JOIN), the party's room (D21), else the queue's room, else a refusal
func _route(j: Joiner, now: float) -> void:
	var why := "party"
	var side := -1
	var room := _party_room(j.code)
	var back := RoomRejoin.take(rooms, j.tag, now) if j.make.is_empty() and j.join == "" else [null, -1] # feature rooms5
	if not j.make.is_empty():
		why = "make"
		room = _open(now, str(j.make.map), str(j.make.tier), j.make) if rooms.size() < max_rooms else null
		if room == null:
			_refuse_with(j, NetProtocol.refused(NetProtocol.REFUSED_FULL), "full", now)
			return
	elif j.join != "":
		why = "code"
		room = _code_room(j.join)
		if room == null:
			_refuse_with(j, PackedByteArray([NetProtocol.REFUSED, RoomList.ROOM_JOIN]), "code", now)
			return
	elif back[0] != null: # feature rooms5: dropped in the last 2 minutes: the same room, the same side
		why = RoomRejoin.WHY
		room = back[0]
		side = back[1]
		RoomRejoin.with_side(j.held, side)
	elif room:
		side = _take_hold(room, j.code)
	else:
		var party := {"size": j.size, "pool": j.pool, "tier": j.tier if j.tier != "" else _host_tier()}
		var pick := RoomQueue.place(party, rooms.map(func(r: Room) -> Dictionary: return view(r, now)), rooms.size() < max_rooms)
		why = pick.why
		side = pick.side
		if pick.room == RoomQueue.OPEN_NEW: # a touch room's tier is the room server's (RoomPool): never pass one
			room = _open(now, pick.map, pick.tier if j.pool != InputPool.TOUCH else "")
		elif pick.room != RoomQueue.NONE:
			for r: Room in rooms:
				if r.id == pick.room:
					room = r
	if room == null:
		_refuse(j, now)
		return
	if side < 0:
		side = maxi(0, RoomQueue.side_for(1, view(room, now)))
	if j.code != "":
		_note_party(room, j.code, j.peer, now) # feature party: a link's code is a meeting point: the next one with it comes to this room
	transport.send(j.peer, RoomList.coded(RoomList.ROOM_CODE, room.code)) # the room's link, before its WELCOME
	_enter(j, room, why, now)
	room.pending[j.peer] = {"side": side, "welcome_ms": -1.0}
	if j.size > 1 and why != "party":
		room.holds.append({"peer": j.peer, "code": "", "side": side, "seats": j.size - 1, "until_ms": now + HOLD_SECONDS * 1000.0})
	_report({"event": "queued", "peer": j.peer, "room": room.id, "side": side, "size": j.size, "tier": j.tier, "why": why})

func _host_tier() -> String:
	return str(options.get("difficulty", "normal"))

## A friend came by the party code: one of the seats its party holds, and that seat's side (-1: none held)
func _take_hold(room: Room, code: String) -> int:
	for h: Dictionary in room.holds:
		if code != "" and h.code == code:
			h.seats -= 1
			if h.seats <= 0:
				room.holds.erase(h)
			return int(h.side)
	return -1

## A room as the queue sees it: its INFO (or a fresh room's) aged by the time since, plus the humans it does not count
## yet and the seats parties hold. Ping 0: every room runs on this machine (one region).
func view(r: Room, now: float) -> Dictionary:
	var v: Dictionary = r.info.duplicate(true) if not r.info.is_empty() else RoomQueue.fresh(r.id, r.map, r.tier)
	v.id = r.id
	v.pool = r.pool
	v.ready = r.ready
	v.ping_ms = 0.0
	v.private = r.private
	v.code = r.code
	v.parties = r.parties
	if str(v.get("map", "")) == "":
		v.map = r.map
	if not r.info.is_empty() and not v.over:
		v.left_s = maxf(0.0, float(v.left_s) - (now - r.info_ms) / 1000.0)
	for peer: int in r.pending:
		v = RoomQueue.seat(v, int(r.pending[peer].side), 1)
	for h: Dictionary in r.holds:
		v = RoomQueue.seat(v, int(h.side), int(h.seats))
	return v

## A wake ping: the party's room, else the busiest, else a new (warm) room
func _route_ping(j: Joiner, code: String, now: float) -> void:
	var room := _party_room(code)
	if room == null:
		for r: Room in rooms:
			if room == null or r.humans() > room.humans():
				room = r
	if room == null and rooms.size() < max_rooms:
		room = _open(now)
	if room == null:
		_kick_at[j.peer] = now
		return
	_enter(j, room, "ping", now)

func _code_room(code: String) -> Room:
	for r: Room in rooms:
		if r.code == code:
			return r
	return null

func _party_room(code: String) -> Room:
	if code == "":
		return null
	for r: Room in rooms:
		if r.parties.has(code):
			return r
	return null

func _enter(j: Joiner, room: Room, why: String, now: float) -> void:
	j.room = room
	room.members[j.peer] = j.human
	room.empty_ms = -1.0
	if j.human and room.pool == NONE:
		room.pool = j.pool
		_report({"event": "room_pool", "room": room.id, "pool": InputPool.NAMES[room.pool]})
	_report({"event": "routed", "peer": j.peer, "room": room.id, "pool": InputPool.NAMES[j.pool], "why": why, "human": j.human})
	_connect_up(j)
	_pump_up(j, now)

func _refuse_with(j: Joiner, bytes: PackedByteArray, reason: String, now: float) -> void:
	refused_full += 1
	transport.send(j.peer, bytes)
	transport.poll_out()
	_report({"event": "refused", "peer": j.peer, "reason": reason, "pool": InputPool.NAMES[j.pool]})
	_kick_at[j.peer] = now + HANG_UP_MS

## No room fits and the cap is reached: step 1's refusal when a room plays the other pool, else "full"
func _refuse(j: Joiner, now: float) -> void:
	var other := _other_pool(j.pool)
	if rooms.any(func(r: Room) -> bool: return r.pool == other):
		refused_pool += 1
		transport.send(j.peer, InputPool.refusal(other))
		_report({"event": "refused", "peer": j.peer, "reason": "pool", "pool": InputPool.NAMES[j.pool], "room_pool": InputPool.NAMES[other]})
	else:
		refused_full += 1
		transport.send(j.peer, NetProtocol.refused(NetProtocol.REFUSED_FULL))
		_report({"event": "refused", "peer": j.peer, "reason": "full", "pool": InputPool.NAMES[j.pool]})
	transport.poll_out()
	_kick_at[j.peer] = now + HANG_UP_MS

static func _other_pool(pool: int) -> int:
	return InputPool.POINTER if pool == InputPool.TOUCH else InputPool.TOUCH

func _connect_up(j: Joiner) -> void:
	j.up = NetTransport.new()
	j.up.use_webrtc = false
	j.up.flush_on_send = false
	j.retry_ms = -1.0
	j.up.connect_to("ws://127.0.0.1:%d" % j.room.port)

## A party code seen in a room for `peer`, stamped. A code goes only when no member of its party is seated in the room
## and it was not seen for PARTY_KEEP_MS (feature leaks, 2026-11-25: a room kept every code it ever saw for its whole life;
## 2026-11-26: a party with a seated member never expires). Readers use has() only.
static func _note_party(room: Room, code: String, peer: int, now: float) -> void:
	var held := {}
	for p: int in room.party_of.keys():
		if room.members.has(p):
			held[room.party_of[p]] = true
		else:
			room.party_of.erase(p)
	for c: String in room.parties.keys():
		if not held.has(c) and now - float(room.parties[c]) > PARTY_KEEP_MS:
			room.parties.erase(c)
	room.parties[code] = now
	room.party_of[peer] = code

## The joiner's local socket: what the room sends goes on to the joiner
func _pump_up(j: Joiner, now: float) -> void:
	if j.up == null:
		if j.room and j.retry_ms >= 0.0 and now >= j.retry_ms:
			_connect_up(j)
		return
	j.up.poll()
	for packet: Array in j.up.receive():
		var bytes: PackedByteArray = packet[1]
		RoomRejoin.on_room_packet(j, bytes) # feature rooms5: the joiner's seat and side
		if not bytes.is_empty() and bytes[0] == FrontNet.PARTY_INFO:
			var party := FrontNet.read_party_info(NetProtocol.reader(bytes.slice(1)))
			var code := FrontNet.clean_code(str(party.code))
			if code != "":
				_note_party(j.room, code, j.peer, now)
				for h: Dictionary in j.room.holds:
					if h.peer == j.peer and party.host:
						h.code = code # the friends follow this code
		elif not bytes.is_empty() and bytes[0] == NetProtocol.WELCOME and j.room.pending.has(j.peer) and j.room.pending[j.peer].welcome_ms < 0.0:
			j.room.pending[j.peer].welcome_ms = now # seated: the INFO of the next ASK counts it, and that ASK goes now
			j.room.asked_ms = -ASK_MS
		transport.send(j.peer, bytes)
	match j.up.state():
		NetTransport.State.CONNECTED:
			if not j.live:
				j.live = true
				if not j.room.ready:
					j.room.ready = true
					_report({"event": "room_ready", "room": j.room.id, "boot_ms": now - j.room.opened_ms})
				for bytes: PackedByteArray in j.held:
					j.up.send(NetTransport.SERVER_PEER, bytes)
				j.held.clear()
			j.up.poll_out()
		NetTransport.State.CLOSED:
			if not j.live and not j.room.ready:
				j.up = null # the room is still booting: knock again
				j.retry_ms = now + RETRY_MS
			elif not _kick_at.has(j.peer):
				j.bye = true # feature rooms5: the room ended it (a refusal, a removal): not a drop
				_kick_at[j.peer] = now + HANG_UP_MS # the room ended this connection (a refusal, a kick): its last words first

## A room's status socket: ASK once a second, read its INFO (an INFO answers the oldest ASK; the humans seated
## before that ASK went out are in it, so they leave `pending`)
func _ask(room: Room, now: float) -> void:
	if room.ask == null:
		if now >= room.ask_retry_ms:
			room.ask = NetTransport.new()
			room.ask.use_webrtc = false
			room.ask.flush_on_send = false
			room.asks.clear()
			room.ask.connect_to("ws://127.0.0.1:%d" % room.port)
		return
	room.ask.poll()
	for packet: Array in room.ask.receive():
		var bytes: PackedByteArray = packet[1]
		if bytes.is_empty() or bytes[0] != RoomQueue.INFO:
			continue
		var got := RoomQueue.read_info(NetProtocol.reader(bytes.slice(1)))
		var asked: float = room.asks.pop_front() if not room.asks.is_empty() else -1.0
		if got.is_empty():
			continue
		room.info = got
		room.info_ms = now
		for peer: int in room.pending.keys():
			var welcome: float = room.pending[peer].welcome_ms
			if welcome >= 0.0 and welcome <= asked: # the WELCOME came first (in one frame the relay runs before the ASK)
				room.pending.erase(peer)
	match room.ask.state():
		NetTransport.State.CONNECTED:
			if now - room.asked_ms >= ASK_MS:
				room.asked_ms = now
				room.asks.append(now)
				room.ask.send(NetTransport.SERVER_PEER, RoomQueue.ask_packet())
			room.ask.poll_out()
		NetTransport.State.CLOSED: # still booting, or the room ended the socket: knock again
			room.ask = null
			room.ask_retry_ms = now + 250.0

# ---- rooms -------------------------------------------------------------------------------------

## A new room; `map` and `tier` replace the host's own `map=` and `difficulty=` ("" keeps them; MapRegistry reads the
## first `map=`, so a room server never gets two). `make` (MAKE's settings) makes it private.
func _open(now: float, map: String = "", tier: String = "", make: Dictionary = {}) -> Room:
	var room_port := _free_port()
	if room_port < 0:
		_say("no free local port in %d-%d for a room" % [_ports.x, _ports.y])
		return null
	var room := Room.new()
	room.id = _next_room
	room.port = room_port
	room.opened_ms = now
	room.empty_ms = now
	room.map = map if map != "" else str(options.get("map", ""))
	room.tier = tier if tier != "" else _host_tier()
	room.private = not make.is_empty()
	var live := {}
	for r: Room in rooms:
		live[r.code] = true
	room.code = RoomList.new_code(_code_rng, live)
	var own := {} # the room's own options, in place of the host's
	if map != "":
		own.map = map
	if tier != "":
		own.difficulty = tier
	if room.private:
		own.private = "1"
		if str(make.get("mode", "")) != "":
			own.mode = str(make.mode)
		if make.get("one_side", false):
			own.one_side = "1"
		if map != "":
			own.rotate = "0" # the maker chose the map: the next match plays it again
	var args: Array[String] = ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--", "server", "port=%d" % room_port,
		"bind=127.0.0.1", "transport=ws", "connect_limit=0"]
	for key: String in options:
		if not HOST_ONLY.has(key) and not own.has(key):
			args.append("%s=%s" % [key, options[key]])
	for key: String in own:
		args.append("%s=%s" % [key, own[key]])
	var prefix := str(options.get("room_report", ""))
	if prefix != "":
		args.append("report=%s-room%d.jsonl" % [prefix, room.id])
	var log_prefix := str(options.get("room_log", ""))
	if log_prefix != "": # the child's console to its own file (tests); else it shares the host's (Railway's log)
		var sh_args: Array[String] = ["-c", "log=\"$1\"; shift; exec \"$@\" > \"$log\" 2>&1 < /dev/null", "sh", "%s-room%d.log" % [log_prefix, room.id], OS.get_executable_path()]
		sh_args.append_array(args)
		room.pid = OS.create_process("/bin/sh", PackedStringArray(sh_args))
	else:
		room.pid = OS.create_process(OS.get_executable_path(), PackedStringArray(args))
	if room.pid <= 0:
		_say("cannot start a room on port %d" % room_port)
		return null
	_next_room += 1
	spawned += 1
	rooms.append(room)
	opened.append({"room": room.id, "port": room_port, "pid": room.pid})
	_say("room %d opened on port %d (pid %d); %d of %d rooms" % [room.id, room_port, room.pid, rooms.size(), max_rooms])
	_report({"event": "room_open", "room": room.id, "port": room_port, "pid": room.pid, "rooms": rooms.size(), "code": room.code, "private": room.private})
	return room

func _free_port() -> int:
	for p in range(_ports.x, _ports.y + 1):
		if rooms.any(func(r: Room) -> bool: return r.port == p):
			continue
		var probe := TCPServer.new()
		if probe.listen(p, "127.0.0.1") == OK:
			probe.stop()
			return p
	return -1

## Who is in a room changed: an empty room has no pool, and its idle clock starts
func _room_changed(room: Room) -> void:
	if room.humans() == 0 and room.pool != NONE:
		room.pool = NONE
		_report({"event": "room_pool", "room": room.id, "pool": "none"})
	if room.members.is_empty() and room.empty_ms < 0.0:
		room.empty_ms = NetTransport.now_ms()

func _rooms_tick(now: float) -> void:
	for room: Room in rooms.duplicate():
		if not OS.is_process_running(room.pid):
			_close(room, "ended")
		elif not room.ready and not room.members.is_empty() and now - room.opened_ms > _boot_ms:
			_close(room, "boot")
		elif room.members.is_empty() and room.empty_ms >= 0.0 and now - room.empty_ms > _idle_ms and not RoomRejoin.holds_seat(room, now):
			_close(room, "idle")
	for j: Joiner in joiners.values():
		if j.room == null and not _kick_at.has(j.peer) and now - j.since_ms > ROUTE_SECONDS * 1000.0:
			_kick_at[j.peer] = now # it named no room
	_reap = _reap.filter(func(pid: int) -> bool: return OS.is_process_running(pid)) # a killed child is reaped here
	for room: Room in rooms:
		room.holds = room.holds.filter(func(h: Dictionary) -> bool: return now < float(h.until_ms))

func _close(room: Room, why: String) -> void:
	rooms.erase(room)
	if room.ask:
		room.ask.close()
		room.ask = null
	# the row first: OS.kill waits for the child to exit, so whoever sees the child gone must already find the row
	_say("room %d closed (%s); %d rooms" % [room.id, why, rooms.size()])
	_report({"event": "room_closed", "room": room.id, "pid": room.pid, "why": why, "rooms": rooms.size()})
	if OS.is_process_running(room.pid):
		OS.kill(room.pid)
		_reap.append(room.pid)
	var now := NetTransport.now_ms()
	for peer: int in room.members:
		if not _kick_at.has(peer):
			_kick_at[peer] = now

# ---- the log -----------------------------------------------------------------------------------

func _stats() -> void:
	var parts: Array[String] = []
	for r: Room in rooms:
		parts.append("%d %s %d/%d" % [r.id, InputPool.NAMES[r.pool] if r.pool != NONE else "empty", r.humans(), ROOM_SEATS])
	_say("rooms [%s], %d connected, refused: pool %d, full %d, busy %d" % [", ".join(parts), joiners.size(), refused_pool, refused_full, refused_busy])
	_report({"event": "stats", "rooms": rooms.size(), "joiners": joiners.size(), "refused_pool": refused_pool, "refused_full": refused_full, "refused_busy": refused_busy})

func _say(text: String) -> void:
	print_rich("[rooms] " + text)

func _report(row: Dictionary) -> void:
	if _report_file == null:
		return
	row["ms"] = Time.get_ticks_msec()
	_report_file.store_line(JSON.stringify(row))
	_report_file.flush()
