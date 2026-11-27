extends "res://tests/lib/net_case.gd"
# M7 step 4 (feature rooms3, 2026-11-23): room codes, private rooms and the Rooms list end to end through the room host.
# The host runs in this process with at most 2 rooms (children: today's match server, a match of `match_seconds`).
#   1. Pam (pointer) joins the queue: room 1, and its code (ROOM_CODE 138) comes before its WELCOME.
#   2. Max sends MAKE 137 (a map, a mode, tier hard, "All on one side"): room 2, private, with the settings it asked.
#   3. Tia (touch) follows Max's code (ROOM_JOIN 139): a private room admits every pool; Tia plays on Max's side.
#   4. Pat (pointer) joins the queue: room 1, though room 2 has more humans (the queue never places into a private room).
#   5. LIST_ASK 135 (no HELLO): LIST 136 shows room 1 only, with "friend here" for Pam's party; a touch asker sees none;
#      an unknown code is refused (reason 139).
#   6. Rooms stay together: each room plays its next match with the same people; the private room keeps its map.
# Clients are raw packets and the host is loaded by path, so the suite runs on the base build too. 3 Godot processes
# (this one and two rooms): run it alone, `--only rooms_private -j 1` ("slow" in rooms.list, like rooms_party).

const HOST_PATH := "res://scripts/rooms/room_host.gd"

const PARTY_INFO := 83 # scripts/front/front_net.gd
const POOL := 131 # scripts/net/input_pool.gd
const POINTER := 0
const TOUCH := 1
const LIST_ASK := 135 # scripts/rooms/room_list.gd
const LIST := 136
const MAKE := 137
const ROOM_CODE := 138
const ROOM_JOIN := 139
const BOOT_S := 45.0
const MATCH_S := 45
## Letters a code must never hold (design note 3)
const BANNED := "AEIOUY0O1IL"

const LABELS := [
	"a queue joiner gets its room's code (ROOM_CODE) before its WELCOME, 4 letters of the code alphabet",
	"MAKE opens a private room with the map, mode and tier it asked, and sends a code of its own",
	"a touch joiner by the private room's code is admitted (any pool) and plays on the maker's side (All on one side)",
	"the queue never places into the private room: a solo joiner goes to the public room with fewer humans",
	"LIST_ASK: the public room of the asker's pool only, its humans, map, tier and XP, and friend here for its party",
	"LIST_ASK from touch shows no pointer room; ROOM_JOIN with a code no room has is refused (reason 139)",
	"rooms stay together: each room plays its next match with the same people, seated again; no new child",
	"the private room's next match keeps its map and its one side; the public room rotates",
]

var Host = null
var host: Node = null

## A client made of packets: ROOM_CODE (and whether it came before WELCOME), WELCOME, REFUSED, LIST, PARTY_INFO
class Raw:
	var t := NetTransport.new()
	var name: String = ""
	var seat: int = -1
	var match_id: int = 0
	var welcomes: int = 0
	var refused: int = -1
	var code: String = ""
	var code_first: bool = false
	var list: Array = []
	var listed: bool = false
	var party: Dictionary = {}
	var last_tick: int = -1
	var _seq: int = 0
	var _last_cmd_ms: float = 0.0
	var _last_ping_ms: float = 0.0

	func _init(port: int, who: String) -> void:
		name = who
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
				ROOM_CODE:
					code = NetProtocol.read_name(buf)
					code_first = welcomes == 0
				NetProtocol.WELCOME:
					var w := NetProtocol.read_welcome(buf)
					seat = w.seat
					match_id = w.match_id
					welcomes += 1
				NetProtocol.REFUSED:
					refused = buf.get_u8()
				NetProtocol.SNAP:
					last_tick = maxi(last_tick, NetProtocol.read_snapshot(buf).tick)
				LIST:
					list = _read_list(buf)
					listed = true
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

	## LIST (room_list.gd): [n] n x [code][map][mode][tier][humans b, r][bots b, r][ping u16][flags: friend 1, xp 2]
	static func _read_list(buf: StreamPeerBuffer) -> Array:
		var out: Array = []
		for i in buf.get_u8():
			var row := {}
			for key: String in ["code", "map", "mode", "tier"]:
				row[key] = NetProtocol.read_name(buf)
			if buf.get_available_bytes() < 7:
				break
			row.humans = [buf.get_u8(), buf.get_u8()]
			row.bots = [buf.get_u8(), buf.get_u8()]
			row.ping_ms = buf.get_u16()
			var flags := buf.get_u8()
			row.friend = flags & 1 != 0
			row.xp = flags & 2 != 0
			out.append(row)
		return out

	func close() -> void:
		send(NetProtocol.bye())
		t.poll()
		t.close()

func run() -> void:
	timeout_sec = 330.0
	net_setup("rooms-private")
	Host = load(HOST_PATH) if ResourceLoader.exists(HOST_PATH) else null
	if not check("scripts/rooms/room_host.gd is there (class RoomHost)", Host != null):
		for label: String in LABELS:
			check(label, false, "no RoomHost")
		return
	await _private()
	stop_all()
	await wall_wait(0.5)
	check_logs_clean()

func finish() -> void:
	if host != null and is_instance_valid(host):
		host.close_all() # its children end with it
	super.finish()

# ---- helpers --------------------------------------------------------------------------------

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

static func make_packet(map: String, mode: String, tier: String, one_side: bool) -> PackedByteArray:
	var buf := NetProtocol.writer()
	buf.put_u8(MAKE)
	for text: String in [map, mode, tier]:
		NetProtocol.write_name(buf, text)
	buf.put_u8(1 if one_side else 0)
	return buf.data_array

## A raw client: `first` (MAKE or ROOM_JOIN, if any), POOL, HELLO; waits for its seat
func join(port: int, who: String, pool: int, others: Array, first: PackedByteArray = PackedByteArray()) -> Raw:
	var r := Raw.new(port, who)
	await pump([r] + others, 5.0, r.connected)
	if not first.is_empty():
		r.send(first)
	r.send(PackedByteArray([POOL, pool]))
	r.send(NetProtocol.hello(who, 255, 100))
	await pump([r] + others, BOOT_S, func() -> bool: return r.seat >= 0 or r.refused >= 0 or r.closed())
	return r

func room_procs(prefix: String) -> void:
	for row: Dictionary in host.opened:
		var proc := {"pid": int(row.pid), "log": "%s-room%d.log" % [prefix, int(row.room)], "report": "%s-room%d.jsonl" % [prefix, int(row.room)], "name": "room%d" % int(row.room)}
		if not procs.any(func(p: Dictionary) -> bool: return p.pid == proc.pid):
			procs.append(proc)

func proc_of(room_id: int) -> Dictionary:
	for proc: Dictionary in procs:
		if proc.name == "room%d" % room_id:
			return proc
	return {}

## The room a raw client is relayed into (the host's members), -1 when none
func room_of(r: Raw) -> int:
	for room in host.rooms:
		for peer: int in room.members:
			if room.members[peer] and _peer_name.get(peer, "") == r.name:
				return room.id
	return -1

## The team a raw client sits on in its room's latest seating (the room's "seated" rows, by name), -1 when none
func team_of(r: Raw) -> int:
	var team := -1
	for row: Dictionary in events(proc_of(room_of(r)), "seated"):
		if str(row.get("name", "")).begins_with(r.name):
			team = int(row.team)
	return team

var _peer_name: Dictionary = {} # host peer -> the raw client's name, noted as each joins
func note(r: Raw, before: Array) -> void:
	for room in host.rooms:
		for peer: int in room.members:
			if not before.has(peer):
				_peer_name[peer] = r.name

func peers() -> Array:
	var out: Array = []
	for room in host.rooms:
		out.append_array(room.members.keys())
	return out

func joined(port: int, who: String, pool: int, others: Array, first: PackedByteArray = PackedByteArray()) -> Raw:
	var before := peers()
	var r := await join(port, who, pool, others, first)
	note(r, before)
	return r

func clean(code: String) -> bool:
	if code.length() != 4:
		return false
	for ch in code:
		if BANNED.contains(ch) or not FrontNet.CODE_LETTERS.contains(ch):
			return false
	return true

# ---- the rooms ------------------------------------------------------------------------------

func _private() -> void:
	var lo := Ports.at(9250)
	var port := free_port_from(lo, lo + 1)
	if not check("a free port in %d-%d for the host in this process" % [lo, lo + 1], port > 0):
		return
	var prefix := work_dir.path_join("private")
	host = Host.new({"port": str(port), "room_ports": "%d-%d" % [lo + 4, lo + 11], "max_rooms": "2", "room_idle_s": "60",
		"connect_limit": "0", "map": "cove", "bots": "idle", "stats_log": "0", "quit_after": str(int(timeout_sec + 30)),
		"match_seconds": str(MATCH_S), "room_report": prefix, "room_log": prefix, "report": work_dir.path_join("host_private.jsonl")})
	root.add_child(host)
	await wall_wait(0.3)

	# 1. Pam joins the queue
	var pam := await joined(port, "Pam", POINTER, [])
	await pump([pam], 5.0, func() -> bool: return str(pam.party.get("code", "")) != "")
	room_procs(prefix)
	var room_one := room_of(pam)
	check(LABELS[0], pam.seat >= 0 and room_one > 0 and pam.code_first and clean(pam.code),
		"seat %d, room %d, code '%s', before WELCOME %s" % [pam.seat, room_one, pam.code, pam.code_first])

	# 2. Max makes a private room: another map, that map's last mode, tier hard, all on one side
	var want_map := String(MapRegistry.next_id(&"cove"))
	var modes := MatchModes.modes_of(MapRegistry.get_def(StringName(want_map)))
	var want_mode := String(modes[-1])
	var maker := await joined(port, "Max", POINTER, [pam], make_packet(want_map, want_mode, "hard", true))
	room_procs(prefix)
	var room_two := room_of(maker)
	var match_row: Dictionary = {}
	if room_two > 0:
		match_row = await wait_for(proc_of(room_two), func(row: Dictionary) -> bool: return row.get("event") == "match", 10.0)
	var private_flag := false
	for room in host.rooms:
		if room.id == room_two:
			private_flag = room.get("private") == true
	check(LABELS[1], maker.seat >= 0 and room_two > 0 and room_two != room_one and private_flag and clean(maker.code) and maker.code != pam.code
		and str(match_row.get("map", "")) == want_map and str(match_row.get("mode", "")) == want_mode and str(match_row.get("difficulty", "")) == "hard",
		"seat %d, room %d (private %s), code '%s' (room 1 '%s'), match row %s (want %s, %s, hard)" % [maker.seat, room_two, private_flag, maker.code,
		pam.code, str(match_row), want_map, want_mode])

	# 3. Tia (touch) follows Max's code
	var tia := await joined(port, "Tia", TOUCH, [pam, maker], coded(ROOM_JOIN, maker.code))
	await pump([pam, maker, tia], 1.5)
	var tia_team := team_of(tia)
	var max_team := team_of(maker)
	check(LABELS[2], tia.seat >= 0 and tia.refused < 0 and room_of(tia) == room_two and tia_team == max_team and tia_team >= 0 and tia.code == maker.code,
		"seat %d, refused %d, room %d (private room %d), team %d (Max %d), code '%s'" % [tia.seat, tia.refused, room_of(tia), room_two, tia_team,
		max_team, tia.code])

	# 4. Pat joins the queue: the private room has 2 humans, the public one 1
	await pump([pam, maker, tia], 1.2) # the host's view of both rooms catches up (INFO once a second)
	var pat := await joined(port, "Pat", POINTER, [pam, maker, tia])
	check(LABELS[3], pat.seat >= 0 and room_of(pat) == room_one and pat.code == pam.code and host.spawned == 2,
		"Pat in room %d (public %d, private %d), code '%s', children %d" % [room_of(pat), room_one, room_two, pat.code, host.spawned])

	# 5. the Rooms list
	var all := [pam, maker, tia, pat]
	await pump(all, 1.2)
	var asker := Raw.new(port, "Ask")
	await pump(all + [asker], 5.0, asker.connected)
	asker.send(coded(LIST_ASK, "").slice(0, 1) + PackedByteArray([POINTER]) + coded(0, str(pam.party.get("code", ""))).slice(1))
	await pump(all + [asker], 5.0, func() -> bool: return asker.listed)
	var rows := asker.list
	var row: Dictionary = rows[0] if rows.size() == 1 else {}
	var humans: Array = row.get("humans", [0, 0])
	check(LABELS[4], rows.size() == 1 and str(row.get("code", "")) == pam.code and int(humans[0]) + int(humans[1]) == 2 and row.get("friend", false)
		and row.get("xp", false) and str(row.get("map", "")) == "cove" and str(row.get("tier", "")) == "normal",
		"%d rows: %s (want room 1 '%s', 2 humans, friend, xp, cove, normal)" % [rows.size(), str(rows), pam.code])
	var touch_asker := Raw.new(port, "Ask2")
	await pump(all + [touch_asker], 5.0, touch_asker.connected)
	touch_asker.send(PackedByteArray([LIST_ASK, TOUCH, 0]))
	await pump(all + [touch_asker], 5.0, func() -> bool: return touch_asker.listed)
	var lost := await join(port, "Lost", POINTER, all, coded(ROOM_JOIN, "ZZZZ" if pam.code != "ZZZZ" and maker.code != "ZZZZ" else "ZZZX"))
	check(LABELS[5], touch_asker.listed and touch_asker.list.is_empty() and lost.refused == ROOM_JOIN and lost.seat < 0,
		"touch rows %s (listed %s); unknown code: refused %d, seat %d" % [str(touch_asker.list), touch_asker.listed, lost.refused, lost.seat])
	for r: Raw in [asker, touch_asker, lost]:
		r.close()

	# 6. the next match: everyone seated again in the same room, no new child
	var first_match := {}
	for r: Raw in all:
		first_match[r] = r.match_id
	var rooms_before := {}
	for r: Raw in all:
		rooms_before[r] = room_of(r)
	var again := await pump(all, MATCH_S + 75.0, func() -> bool:
		return all.all(func(r: Raw) -> bool: return r.match_id != first_match[r] and r.seat >= 0))
	await pump(all, 2.0)
	var same_rooms := all.all(func(r: Raw) -> bool: return room_of(r) == rooms_before[r])
	check(LABELS[6], again and same_rooms and host.spawned == 2 and host.rooms.size() == 2,
		"all seated in a new match %s; same rooms %s (%s); children %d, rooms %d" % [again, same_rooms,
		str(all.map(func(r: Raw) -> String: return "%s %d->%d" % [r.name, first_match[r], r.match_id])), host.spawned, host.rooms.size()])

	var two_matches: Array = events(proc_of(room_two), "match")
	var one_matches: Array = events(proc_of(room_one), "match")
	var two_map := str(two_matches[-1].get("map", "")) if two_matches.size() >= 2 else ""
	var one_map := str(one_matches[-1].get("map", "")) if one_matches.size() >= 2 else ""
	var tia_again := team_of(tia)
	check(LABELS[7], two_map == want_map and one_map != "cove" and one_map != "" and tia_again == team_of(maker) and tia_again >= 0,
		"private room's matches %d, last map %s (want %s); public room's matches %d, last map %s (not cove); Tia team %d, Max %d" % [
		two_matches.size(), two_map, want_map, one_matches.size(), one_map, tia_again, team_of(maker)])
	for r: Raw in all:
		r.close()
	await wall_wait(0.3)
