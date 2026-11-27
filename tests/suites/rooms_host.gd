extends "res://tests/lib/net_case.gd"
# M7 step 2 (feature rooms, 2026-11-23): many rooms behind one public port. A light room host (scripts/rooms/room_host.gd)
# takes every connection, reads the joiner's first packets (GUEST_TAG, PARTY_JOIN, POOL, HELLO), picks a room or opens
# one (a child process: today's match server, unchanged, on a local port) and relays the frames both ways.
# Design note (2026-11-23 16:37): at most TF_MAX_ROOMS rooms (default 2); at the cap a joiner who fits no open room gets
# step 1's refusal; an empty room closes after a set time, so the server still sleeps when no one plays.
#
# Part 1: the host in this process, two child rooms side by side (3 Godot processes: design note 2 allows that for the
# rooms suites at -j 1). Part 2: the host as its own process through its entry script, TF_MAX_ROOMS=1 (3 again).
# The clients are raw packets, and the host is loaded by path, so the suite runs on a build without a host and fails
# there with a FAIL line for every check.

const HOST_PATH := "res://scripts/rooms/room_host.gd"
const ENTRY_PATH := "res://scripts/rooms/room_host_main.gd"

# the packets, as a client of any build writes and reads them
const DOOR_PING := 80 # scripts/front/front_net.gd
const DOOR_INFO := 81
const PARTY_JOIN := 82
const PARTY_INFO := 83
const REFUSED_POOL := 130 # feature rooms: a REFUSED reason; the third byte names the room's pool
const POOL := 131
const POINTER := 0
const TOUCH := 1

## Every room here is a 5 v 5 match: ten units
const UNITS := 10
## The empty-room time here (the default is 60 s): the suite waits seconds, not minutes
const IDLE_S := 4.0
## A child's boot (the engine, the match scene, the map) on a crowded machine
const BOOT_S := 45.0
## The brief: net_cost under 0.25 vCPU a room
const ROOM_VCPU := 0.25
## The relay's share of a room (chosen 2026-11-23): one local hop for about 400 packets a second a room (two humans:
## 2 x 60 commands and 2 x 20 snapshots, both ways) costs a few per cent of a core; 0.03 leaves the match 0.22
const HOST_VCPU_A_ROOM := 0.03
## The CPU window: long enough for 1 200 relayed commands, short enough for the suite's budget
const CPU_WINDOW_S := 20.0

## Every check of the suite, so a build without the host lists them all as FAIL
const LABELS := [
	"the host listens on the public port and has no room before anyone comes",
	"the first joiner opens a room: one child process, and the joiner is seated",
	"a touch joiner gets a touch room of its own (a second child) instead of a refusal",
	"a second pointer joiner goes to the pointer room, a second touch joiner to the touch room; no third child",
	"two rooms of 10 units side by side (INFO: 2 humans + 8 bots each); every client sees its own room only: its side, at most 10 units and 2 humans (rule 5 may cull enemies)",
	"a shot in the pointer room reaches its other client and never the touch room",
	"a shot in the touch room reaches its other client and never the pointer room",
	"an invite (a touch friend with the pointer host's party code) goes to the party's room and is seated",
	"an empty room closes after the idle time and its child process ends; the other room plays on",
	"with nobody left no room runs and no child process is alive (the server can sleep)",
	"the entry script starts a host process with TF_MAX_ROOMS=1",
	"a door ping with no room open warms one room and gets that room's DOOR_INFO",
	"the next joiner takes the warm room: seated with no second child",
	"cap 1: a touch joiner who fits no room gets REFUSED 130 naming the room's pool, is hung up on, and no second child starts",
	"NetGuard runs in the host on the real address: the 5th connection a minute gets REFUSED 40 and the room never sees it",
	"the relay's share of a room is small",
	"a room (its child and its share of the host) costs under 0.25 vCPU",
	"cap 1: the empty room closes and its child ends",
	"a door ping with a party code goes to that party's room, not to a busier one",
]

var Host = null # scripts/rooms/room_host.gd, or null on a build without it
var host: Node = null # part 1's host, in this process

## A room's [humans, humans + bots] from its last INFO: the room's own count knows every unit (rule 5 culls a client's)
static func seats_of(r: Variant) -> Array:
	var info = r.get("info")
	var hs: Array = info.get("humans", [0, 0]) if info is Dictionary else [0, 0]
	var bs: Array = info.get("bots", [0, 0]) if info is Dictionary else [0, 0]
	return [int(hs[0]) + int(hs[1]), int(hs[0]) + int(hs[1]) + int(bs[0]) + int(bs[1])]
var lo := 0 # this slot's ports: [lo, lo + 19]

## A client made of packets: it reads WELCOME, REFUSED, snapshots (units, humans, shots), PARTY_INFO and DOOR_INFO
class Raw:
	var t := NetTransport.new()
	var seat: int = -1
	var match_id: int = 0
	var refused: int = -1
	var refused_detail: int = -1
	var party_code: String = ""
	var door: Dictionary = {}
	var last_tick: int = -1
	var snaps: int = 0
	var units: int = 0
	var humans: int = 0
	var shots: int = 0 # EV_SHOT events seen (another unit fired)
	var hello_ms: float = -1.0
	var welcome_ms: float = -1.0
	var rtts: Array = []
	var firing: bool = false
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
					welcome_ms = now
				NetProtocol.REFUSED:
					refused = buf.get_u8()
					refused_detail = buf.get_u8() if buf.get_available_bytes() > 0 else -1
				NetProtocol.SNAP:
					var s := NetProtocol.read_snapshot(buf)
					snaps += 1
					last_tick = maxi(last_tick, s.tick)
					units = s.units.size()
					humans = s.units.filter(func(u: Dictionary) -> bool: return u.bits & NetProtocol.U_HUMAN != 0).size()
					shots += s.events.filter(func(e: Dictionary) -> bool: return e.type == NetProtocol.EV_SHOT).size()
				NetProtocol.PONG:
					rtts.append(now - float(buf.get_u32()))
				PARTY_INFO:
					party_code = NetProtocol.read_name(buf)
				DOOR_INFO:
					door = FrontNet.read_door_info(buf)
		if seat >= 0 and now - _last_ping_ms >= 500.0:
			_last_ping_ms = now
			send(NetProtocol.ping(int(now) & 0x7FFFFFFF))
		if seat >= 0 and now - _last_cmd_ms >= 16.0:
			_last_cmd_ms = now
			_seq += 1
			var cmd := NetCmd.new()
			cmd.seq = _seq
			cmd.buttons = (NetCmd.FIRE_HELD | NetCmd.FIRE_PRESSED) if firing else 0
			cmd.view_tick = maxi(last_tick, 0)
			send(NetProtocol.cmds([cmd], match_id))
		t.poll_out()

	func close() -> void:
		send(NetProtocol.bye())
		t.poll()
		t.close()

static func coded(kind: int, text: String) -> PackedByteArray:
	var buf := NetProtocol.writer()
	buf.put_u8(kind)
	NetProtocol.write_name(buf, text)
	return buf.data_array

func run() -> void:
	timeout_sec = 420.0
	net_setup("rooms-host")
	lo = 9700 + 20 * int(OS.get_environment("TF_SLOT").to_int()) # parallel lanes in other slots must not collide
	Host = load(HOST_PATH) if ResourceLoader.exists(HOST_PATH) else null
	if not check("scripts/rooms/room_host.gd is there (class RoomHost) and the entry script too", Host != null and ResourceLoader.exists(ENTRY_PATH)):
		for label: String in LABELS:
			check(label, false, "no RoomHost")
		return
	await _two_rooms()
	await _cap_one()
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

## A raw client that sends what a NetClient sends before HELLO (a party code if given, its pool), then HELLO
func join(port: int, pool: int, others: Array, code: String = "", seconds: float = BOOT_S) -> Raw:
	var r := Raw.new(port)
	await pump([r] + others, 5.0, r.connected)
	if code != "":
		r.send(coded(PARTY_JOIN, code))
	r.send(PackedByteArray([POOL, pool]))
	r.send(NetProtocol.hello("Raw", 255, 100))
	r.hello_ms = NetTransport.now_ms()
	await pump([r] + others, seconds, func() -> bool: return r.seat >= 0 or r.refused >= 0 or r.closed())
	return r

## A pid that runs (not gone, not a zombie waiting to be reaped)
func running(pid: int) -> bool:
	if pid <= 1:
		return false
	var f := FileAccess.open("/proc/%d/stat" % pid, FileAccess.READ)
	if f == null:
		return false
	var line := f.get_line()
	var rest := line.substr(line.rfind(")") + 2)
	return not rest.begins_with("Z") and not rest.begins_with("X")

## CPU seconds a process has used (user + system), or -1
func cpu_s(pid: int) -> float:
	var f := FileAccess.open("/proc/%d/stat" % pid, FileAccess.READ)
	if f == null:
		return -1.0
	var line := f.get_line()
	var fields := line.substr(line.rfind(")") + 2).split(" ")
	return (fields[11].to_float() + fields[12].to_float()) / 100.0 # USER_HZ is 100 on Linux

## Resident memory of a process in MB, or -1
func rss_mb(pid: int) -> float:
	var f := FileAccess.open("/proc/%d/status" % pid, FileAccess.READ)
	if f == null:
		return -1.0
	while not f.eof_reached():
		var line := f.get_line()
		if line.begins_with("VmRSS:"):
			return line.split(":")[1].strip_edges().split(" ")[0].to_float() / 1024.0
	return -1.0

func room_procs(prefix: String, opened: Array) -> void:
	for row: Dictionary in opened:
		var proc := {"pid": int(row.pid), "log": "%s-room%d.log" % [prefix, int(row.room)], "report": "%s-room%d.jsonl" % [prefix, int(row.room)], "name": "room%d (%s)" % [int(row.room), prefix.get_file()]}
		if not procs.any(func(p: Dictionary) -> bool: return p.pid == proc.pid):
			procs.append(proc)

# ---- part 1: two rooms in one host ---------------------------------------------------------------

func _two_rooms() -> void:
	var port := free_port_from(lo, lo + 1)
	if not check("a free port in %d-%d for the host in this process" % [lo, lo + 1], port > 0):
		return
	var prefix := work_dir.path_join("two")
	host = Host.new({"port": str(port), "room_ports": "%d-%d" % [lo + 4, lo + 11], "max_rooms": "2", "room_idle_s": str(IDLE_S),
		"connect_limit": "0", "map": "cove", "bots": "idle", "stats_log": "0", "quit_after": str(int(timeout_sec + 30)),
		"room_report": prefix, "room_log": prefix, "report": work_dir.path_join("host_two.jsonl")})
	root.add_child(host)
	await wall_wait(0.3)
	check(LABELS[0], host.listening and host.rooms.is_empty(), "listening %s rooms %d" % [host.listening, host.rooms.size()])

	var mo := await join(port, POINTER, [])
	room_procs(prefix, host.opened)
	check(LABELS[1], mo.seat >= 0 and host.spawned == 1 and host.rooms.size() == 1,
		"seat %d, children %d, rooms %d, %.0f ms from HELLO to WELCOME" % [mo.seat, host.spawned, host.rooms.size(), mo.welcome_ms - mo.hello_ms])
	metric("first_join_with_boot_ms", mo.welcome_ms - mo.hello_ms)

	var tia := await join(port, TOUCH, [mo])
	room_procs(prefix, host.opened)
	var pools: Array = host.rooms.map(func(r: Variant) -> int: return r.pool)
	var pids: Array = host.rooms.map(func(r: Variant) -> int: return r.pid)
	check(LABELS[2], tia.seat >= 0 and tia.refused < 0 and host.spawned == 2 and pools == [POINTER, TOUCH]
		and pids.size() == 2 and pids[0] != pids[1] and running(pids[0]) and running(pids[1]),
		"seat %d refused %d, children %d, pools %s, pids %s" % [tia.seat, tia.refused, host.spawned, str(pools), str(pids)])

	var mx := await join(port, POINTER, [mo, tia])
	var tom := await join(port, TOUCH, [mo, tia, mx])
	var four := [mo, tia, mx, tom]
	await pump(four, 2.0)
	var seated := four.all(func(r: Raw) -> bool: return r.seat >= 0)
	check(LABELS[3], seated and host.spawned == 2 and host.rooms.size() == 2
		and host.rooms.all(func(r: Variant) -> bool: return r.humans() == 2),
		"seats %s, children %d, humans a room %s" % [str(four.map(func(r: Raw) -> int: return r.seat)), host.spawned, str(host.rooms.map(func(r: Variant) -> int: return r.humans()))])
	var seen := four.map(func(r: Raw) -> String: return "%d units/%d humans" % [r.units, r.humans])
	var infos: Array = host.rooms.map(seats_of)
	var own_room := func(r: Raw) -> bool: return r.units >= UNITS / 2 and r.units <= UNITS and r.humans >= 1 and r.humans <= 2 and r.snaps > 10
	check(LABELS[4], infos == [[2, UNITS], [2, UNITS]] and four.all(own_room), "%s; INFO [humans, units] %s" % [str(seen), str(infos)])

	# a shot in the pointer room: bots are idle (bots=idle), so every EV_SHOT a client sees is a human's
	var before := four.map(func(r: Raw) -> int: return r.shots)
	mo.firing = true
	await pump(four, 2.0)
	mo.firing = false
	await pump(four, 0.5)
	var got := range(4).map(func(i: int) -> int: return four[i].shots - before[i])
	check(LABELS[5], got[2] > 0 and got[1] == 0 and got[3] == 0, "shots seen in 2.5 s: Max %d (Mo's room), Tia %d, Tom %d" % [got[2], got[1], got[3]])
	before = four.map(func(r: Raw) -> int: return r.shots)
	tia.firing = true
	await pump(four, 2.0)
	tia.firing = false
	await pump(four, 0.5)
	got = range(4).map(func(i: int) -> int: return four[i].shots - before[i])
	check(LABELS[6], got[3] > 0 and got[0] == 0 and got[2] == 0, "shots seen in 2.5 s: Tom %d (Tia's room), Mo %d, Max %d" % [got[3], got[0], got[2]])

	# an invite: Tess is on touch, Mo's party code brings her into the pointer room (the host's choice, D21)
	var tess := await join(port, TOUCH, four, mo.party_code)
	await pump(four + [tess], 1.5)
	# the humans a room holds, from the host (rule 5 culls an enemy human out of Mo's and Tia's own snapshots)
	var humans: Array = host.rooms.map(func(r: Variant) -> int: return r.humans())
	check(LABELS[7], mo.party_code != "" and tess.seat >= 0 and tess.refused < 0 and humans == [3, 2] and host.spawned == 2,
		"code '%s', seat %d refused %d, humans: Mo's room %d, Tia's room %d (host; their snapshots %d, %d), children %d" % [mo.party_code, tess.seat,
		tess.refused, (humans + [-1, -1])[0], (humans + [-1, -1])[1], mo.humans, tia.humans, host.spawned])

	# the door's wake ping with Tia's party code: Tia's room (2 humans), although Mo's room is busier now (3)
	var ping := Raw.new(port)
	await pump(four + [tess, ping], 5.0, ping.connected)
	ping.send(coded(DOOR_PING, tia.party_code))
	await pump(four + [tess, ping], 5.0, func() -> bool: return not ping.door.is_empty())
	check(LABELS[18], tia.party_code != "" and ping.door.get("found", false) and ping.door.get("humans", -1) == 2,
		"Tia's code '%s', door %s" % [tia.party_code, str(ping.door)])
	ping.close()
	await pump(four + [tess], 0.5)

	# the touch room empties: it closes after the idle time; the pointer room plays on
	var touch_pid: int = pids[1]
	tia.close()
	tom.close()
	var stay := [mo, mx, tess]
	var t0 := Time.get_ticks_msec()
	await pump(stay, IDLE_S + 6.0, func() -> bool: return not running(touch_pid) and host.rooms.size() == 1)
	var closed_s := (Time.get_ticks_msec() - t0) / 1000.0
	var snaps_before: int = mo.snaps
	await pump(stay, 1.0)
	check(LABELS[8], not running(touch_pid) and host.rooms.size() == 1 and closed_s >= IDLE_S - 0.5 and mo.snaps - snaps_before > 10 and running(pids[0]),
		"closed after %.1f s (idle time %.0f s), rooms %d, touch child running %s, Mo got %d snapshots in the next second" % [closed_s, IDLE_S, host.rooms.size(), running(touch_pid), mo.snaps - snaps_before])

	for r: Raw in stay:
		r.close()
	await pump([], IDLE_S + 6.0, func() -> bool: return host.rooms.is_empty() and not running(pids[0]))
	check(LABELS[9], host.rooms.is_empty() and not pids.any(func(p: int) -> bool: return running(p)) and host.joiners.is_empty(),
		"rooms %d, children running %s, joiners %d" % [host.rooms.size(), str(pids.map(func(p: int) -> bool: return running(p))), host.joiners.size()])
	host.close_all()
	host.queue_free()
	host = null
	await wall_wait(0.3)

# ---- part 2: the host process, TF_MAX_ROOMS=1 ----------------------------------------------------

func _cap_one() -> void:
	var port := free_port_from(lo + 2, lo + 3)
	if not check("a free port in %d-%d for the host process" % [lo + 2, lo + 3], port > 0):
		return
	var prefix := work_dir.path_join("cap1")
	var argv := ["env", "TF_MAX_ROOMS=1", OS.get_executable_path(), "--headless", "--path", ProjectSettings.globalize_path("res://"), "--script", ENTRY_PATH, "--",
		"port=%d" % port, "room_ports=%d-%d" % [lo + 12, lo + 19], "room_idle_s=%d" % int(IDLE_S), "connect_limit=4", "map=cove", "stats_log=0",
		"quit_after=%d" % int(timeout_sec + 30), "report=" + work_dir.path_join("host_cap1.jsonl"), "room_report=" + prefix, "room_log=" + prefix]
	var hp := spawn_program("host_cap1", argv)
	hp["report"] = work_dir.path_join("host_cap1.jsonl")
	var up := await wait_for(hp, func(r: Dictionary) -> bool: return r.get("event") == "listening", 60.0)
	check(LABELS[10], not up.is_empty() and int(up.get("max_rooms", 0)) == 1, str(up))
	if up.is_empty():
		return

	# the door's wake ping: no room is open, so the host opens one and hands it the ping
	var wake := Raw.new(port)
	await pump([wake], 5.0, wake.connected)
	wake.send(coded(DOOR_PING, ""))
	await pump([wake], BOOT_S, func() -> bool: return not wake.door.is_empty())
	var opened := events(hp, "room_open")
	room_procs(prefix, opened)
	check(LABELS[11], wake.door.get("map", "") == "cove" and wake.door.get("humans", -1) == 0 and opened.size() == 1,
		"door %s, rooms opened %d" % [str(wake.door), opened.size()])
	wake.close()

	var mo := await join(port, POINTER, [])
	opened = events(hp, "room_open")
	check(LABELS[12], mo.seat >= 0 and opened.size() == 1, "seat %d, rooms opened %d, %.0f ms from HELLO to WELCOME" % [mo.seat, opened.size(), mo.welcome_ms - mo.hello_ms])
	metric("warm_join_ms", mo.welcome_ms - mo.hello_ms)

	var tia := await join(port, TOUCH, [mo])
	var hung_up := await pump([mo, tia], 3.0, tia.closed)
	opened = events(hp, "room_open")
	var child_pids: Array = opened.map(func(r: Dictionary) -> int: return int(r.pid))
	check(LABELS[13], tia.refused == REFUSED_POOL and tia.refused_detail == POINTER and tia.seat < 0 and hung_up and opened.size() == 1
		and child_pids.filter(func(p: int) -> bool: return running(p)).size() == 1,
		"refused %d detail %d seat %d hung up %s, rooms opened %d, children running %d" % [tia.refused, tia.refused_detail, tia.seat, hung_up, opened.size(),
			child_pids.filter(func(p: int) -> bool: return running(p)).size()])

	# connections a minute from 127.0.0.1 so far: the ping, Mo, Tia. Max is the 4th (seated), Xan the 5th (refused busy)
	var mx := await join(port, POINTER, [mo])
	var xan := await join(port, POINTER, [mo, mx], "", 5.0)
	await pump([mo, mx, xan], 1.0)
	var child_rows := rows({"report": "%s-room%d.jsonl" % [prefix, int(opened[0].room)] if not opened.is_empty() else ""})
	# the host's status socket (ASK 133, feature rooms3) is a connection too, and says so: it is not a player's
	var status_peers := child_rows.filter(func(r: Dictionary) -> bool: return r.get("event") == "status_peer").map(func(r: Dictionary) -> int: return int(r.peer))
	var child_peers := child_rows.filter(func(r: Dictionary) -> bool: return r.get("event") == "peer_joined" and not status_peers.has(int(r.peer))).size()
	check(LABELS[14], mx.seat >= 0 and xan.refused == NetProtocol.REFUSED_BUSY and xan.seat < 0 and child_peers == 3,
		"Max seat %d, Xan refused %d, the room saw %d connections (want 3: the ping, Mo, Max)" % [mx.seat, xan.refused, child_peers])

	# what a room costs: the child (10 units, bots playing, two humans firing now and then) and the host's relay
	var host_pid: int = hp.pid
	var child_pid: int = child_pids[0] if not child_pids.is_empty() else -1
	var c0: Array[float] = [cpu_s(host_pid), cpu_s(child_pid)]
	var w0 := Time.get_ticks_msec()
	var phase := 0
	while Time.get_ticks_msec() - w0 < int(CPU_WINDOW_S * 1000.0):
		phase += 1
		mo.firing = phase % 2 == 0
		mx.firing = phase % 3 == 0
		await pump([mo, mx], 1.0)
	mo.firing = false
	mx.firing = false
	var wall := (Time.get_ticks_msec() - w0) / 1000.0
	var host_vcpu: float = (cpu_s(host_pid) - c0[0]) / wall
	var child_vcpu: float = (cpu_s(child_pid) - c0[1]) / wall
	metric("host_vcpu_one_room_two_humans", host_vcpu)
	metric("child_vcpu_room_10_units", child_vcpu)
	metric("host_rss_mb", rss_mb(host_pid))
	metric("child_rss_mb", rss_mb(child_pid))
	metric("relay_rtt_ms_median", mo.rtts[mo.rtts.size() / 2] if not mo.rtts.is_empty() else -1.0)
	var enough: bool = c0[0] >= 0.0 and c0[1] >= 0.0 and mo.seat >= 0 and mx.seat >= 0
	cpu_check("%s: %.4f vCPU for one room of two humans (budget %.2f)" % [LABELS[15], host_vcpu, HOST_VCPU_A_ROOM], host_vcpu, HOST_VCPU_A_ROOM, enough)
	cpu_check("%s: child %.3f + host %.3f = %.3f over %.0f s (host %.0f MB, child %.0f MB)" % [LABELS[16], child_vcpu, host_vcpu, child_vcpu + host_vcpu, wall,
		rss_mb(host_pid), rss_mb(child_pid)], child_vcpu + host_vcpu, ROOM_VCPU, enough)

	for r: Raw in [mo, mx, xan, tia]:
		if not r.closed():
			r.close()
	# both: the child gone and the host's row (the host writes the row, then kills; never stop the host in between)
	await pump([], IDLE_S + 6.0, func() -> bool: return not running(child_pid) and not events(hp, "room_closed").is_empty())
	var closed := events(hp, "room_closed")
	check(LABELS[17], not running(child_pid) and closed.size() == 1 and running(host_pid), "child running %s, rooms closed %d, host running %s" % [running(child_pid), closed.size(), running(host_pid)])
	stop(hp)
