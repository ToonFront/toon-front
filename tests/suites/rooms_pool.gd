extends "res://tests/lib/net_case.gd"
# D21 input pools (2026-11-23: "touch only plays against touch for now"; feature rooms, step 1 of M7).
# A room plays in one input pool, the pool of its first human. A public joiner from the other pool is refused with a
# reason, and the client says why and goes to the door's offline fallback; an invite or party link is admitted
# whatever its pool; an empty room takes the next human's pool; a touch room's bots run at the touch room's tier.
#
# A real NetServer in this process (its own WebSocket on localhost), clients made of raw packets (the format is frozen
# here on purpose, so the suite runs on a build without pools and fails there with numbers), one real NetClient and
# one real front door. The new classes are loaded by path for the same reason.

const POOL_PATH := "res://scripts/net/input_pool.gd"
const DOOR_SCENE := "res://scenes/front/front_door.tscn"

# the packets, as a client of any build writes and reads them
const PARTY_JOIN := 82 # scripts/front/front_net.gd
const PARTY_INFO := 83
const REFUSED_POOL := 130 # feature rooms (130-139): a REFUSED reason; the third byte names the room's pool
const POOL := 131 # client -> server, just before HELLO: [131][pool]
const POINTER := 0
const TOUCH := 1
## The server plays this tier; a touch room's bots must leave it for the touch tier (a tier other than the default)
const SERVER_TIER := "hard"
## The brief's words, for a touch player refused by a room that plays with a mouse
const TOUCH_REFUSED_TEXT := "This room is playing with a mouse. You are on touch, so you play the bots now."
## The door's fallback starts 5 s after PLAY (FrontConfig.FALLBACK_SECONDS); one more second to get there
const DOOR_LIMIT_MS := 6000.0

var IPool = null # scripts/net/input_pool.gd, or null on a build without it
var server: NetServer = null

## A client made of packets
class Raw:
	var t := NetTransport.new()
	var seat: int = -1
	var refused: int = -1
	var refused_detail: int = -1
	var party: Dictionary = {}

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
		for packet in t.receive():
			var buf := NetProtocol.reader(packet[1])
			match buf.get_u8():
				NetProtocol.WELCOME:
					seat = NetProtocol.read_welcome(buf).seat
				NetProtocol.REFUSED:
					refused = buf.get_u8()
					refused_detail = buf.get_u8() if buf.get_available_bytes() > 0 else -1
				PARTY_INFO:
					party = {"code": NetProtocol.read_name(buf)}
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
	timeout_sec = 300.0
	net_setup("rooms")
	IPool = load(POOL_PATH) if ResourceLoader.exists(POOL_PATH) else null
	check("scripts/net/input_pool.gd is there (class InputPool: POINTER 0, TOUCH 1)", IPool != null and IPool.POINTER == POINTER and IPool.TOUCH == TOUCH)
	_unit()
	await _pools()

# ---- the pure parts ---------------------------------------------------------------------------

func _unit() -> void:
	if IPool == null:
		for label in ["the device decides the pool: a phone or tablet browser is touch, a desktop or Chromebook a pointer",
				"a pool= option wins over the device (touch, pointer, mouse)", "the refusal names both pools, in the brief's words"]:
			check(label, false, "no InputPool")
		return
	var ua := {
		"iphone": {"web": true, "ua": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)", "touch_points": 5},
		"ipados": {"web": true, "ua": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", "touch_points": 5},
		"android": {"web": true, "ua": "Mozilla/5.0 (Linux; Android 14; Pixel 8) Mobile", "touch_points": 5},
		"native_mobile": {"web": false, "mobile": true},
		"windows": {"web": true, "ua": "Mozilla/5.0 (Windows NT 10.0; Win64; x64)", "memory_gb": 8.0, "cores": 8},
		"mac": {"web": true, "ua": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", "touch_points": 0},
		"chromebook": {"web": true, "ua": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0)", "touch_points": 10},
		"native_desktop": {"web": false, "mobile": false},
	}
	var want := {"iphone": TOUCH, "ipados": TOUCH, "android": TOUCH, "native_mobile": TOUCH,
		"windows": POINTER, "mac": POINTER, "chromebook": POINTER, "native_desktop": POINTER}
	var got := {}
	for key: String in ua:
		got[key] = IPool.pool_for_device(ua[key])
	check("the device decides the pool: a phone or tablet browser is touch, a desktop or Chromebook a pointer", got == want, str(got))
	var opts := [IPool.of_options({"pool": "touch"}), IPool.of_options({"pool": "pointer"}), IPool.of_options({"pool": "mouse"}), IPool.of_options({})]
	check("a pool= option wins over the device (touch, pointer, mouse); none = this device (headless: a pointer)",
		opts == [TOUCH, POINTER, POINTER, IPool.local_pool()] and IPool.local_pool() == POINTER, str(opts))
	var touch_out: String = IPool.refusal_text(POINTER)
	var mouse_out: String = IPool.refusal_text(TOUCH)
	check("the refusal names both pools, in the brief's words", touch_out == TOUCH_REFUSED_TEXT and mouse_out.contains("touch") and mouse_out.contains("mouse")
		and mouse_out.ends_with("so you play the bots now."), "%s | %s" % [touch_out, mouse_out])

# ---- the room, end to end ---------------------------------------------------------------------

func free_port_from(lo: int, hi: int) -> int:
	for p in range(lo, hi + 1):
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

## A raw client that sends its pool (or none: an older build), a party code if given, then HELLO
func join(port: int, pool: int, code: String = "", others: Array = []) -> Raw:
	var r := Raw.new(port)
	await pump([r] + others, 4.0, r.connected)
	if code != "":
		r.send(coded(PARTY_JOIN, code))
	if pool >= 0:
		r.send(PackedByteArray([POOL, pool]))
	r.send(NetProtocol.hello("Raw", 255, 100))
	await pump([r] + others, 4.0, func() -> bool: return r.seat >= 0 or r.refused >= 0)
	return r

## The tier every bot's brain plays at ("mixed: ..." when they differ)
func bot_tier() -> String:
	var tiers := {}
	for unit: BaseCharacter in server.seats:
		var brain := unit.get_node_or_null("BotBrain") as BotBrain
		if brain and brain.difficulty and BotTag.is_bot(unit):
			tiers[GameSettings.DIFFICULTY_PATHS.find_key(brain.difficulty.resource_path)] = true
	return str(tiers.keys()[0]) if tiers.size() == 1 else "mixed: %s" % str(tiers.keys())

func humans() -> int:
	return server.clients.values().filter(func(c: NetServer.Client) -> bool: return c.seat >= 0).size()

func _pools() -> void:
	var lo := 9400 + 10 * int(OS.get_environment("TF_SLOT").to_int()) # parallel lanes in other slots must not collide
	var port := free_port_from(lo, lo + 9)
	if not check("a free port in %d-%d for the in-process server" % [lo, lo + 9], port > 0):
		return
	paused = false
	seed(7)
	main_node = load(MAIN_SCENE).instantiate()
	(main_node.get_node("GameManager") as GameManager).net_role = GameManager.NetRole.SERVER
	root.add_child(main_node)
	gm = main_node.get_node("GameManager")
	await frames(3)
	server = NetServer.new({"port": port, "stats_log": "0", "difficulty": SERVER_TIER, "report": work_dir.path_join("server.jsonl")})
	root.add_child(server)
	server.bind_match(main_node)
	await frames(3)
	var touch_tier: String = IPool.TOUCH_ROOM_TIER if IPool else "normal"
	check("the touch room's tier (%s) is a tier the game has, and not the server's tier here (%s)" % [touch_tier, SERVER_TIER],
		GameSettings.DIFFICULTY_PATHS.has(touch_tier) and touch_tier != SERVER_TIER)

	# Mo, on a mouse, is the room's first human: the room plays with a mouse, its bots at the server's tier
	var mo := await join(port, POINTER)
	await pump([mo], 0.5)
	check("the first human (a pointer) is seated; the pointer room's bots keep the server's tier (%s)" % SERVER_TIER,
		mo.seat >= 0 and bot_tier() == SERVER_TIER, "seat %d, bots %s" % [mo.seat, bot_tier()])

	# Tia, on touch, comes in from the public queue: refused, with the room's pool in the reason, and never seated
	var tia := await join(port, TOUCH, "", [mo])
	var tia_closed := await pump([mo, tia], 3.0, tia.closed)
	check("refusal: a public touch joiner in a pointer room gets REFUSED %d naming the room's pool (%d), is never seated, and is hung up on" % [REFUSED_POOL, POINTER],
		tia.refused == REFUSED_POOL and tia.refused_detail == POINTER and tia.seat < 0 and tia_closed and humans() == 1,
		"refused %d detail %d seat %d closed %s humans %d" % [tia.refused, tia.refused_detail, tia.seat, tia_closed, humans()])

	# a real NetClient with pool=touch: it says why, in the brief's words
	var report := work_dir.path_join("client_touch.jsonl")
	var nc := NetClient.new({"connect": "ws://127.0.0.1:%d" % port, "name": "Nia", "transport": "ws", "pool": "touch", "report": report})
	root.add_child(nc)
	await pump([mo], 5.0, func() -> bool: return nc.lost or nc.seat >= 0)
	var said := ""
	for row in rows({"report": report}):
		if row.get("event") == "refused":
			said = str(row.get("text", ""))
	check("a real NetClient (pool=touch) is refused and says why: \"%s\"" % TOUCH_REFUSED_TEXT, nc.lost and nc.seat < 0 and said == TOUCH_REFUSED_TEXT,
		"lost %s seat %d said \"%s\"" % [nc.lost, nc.seat, said])
	nc.queue_free()
	await pump([mo], 0.5)

	await _door(port, mo)

	# Ivy, on touch, opens Mo's invite link: admitted whatever her pool, on Mo's side
	await pump([mo], 3.0, func() -> bool: return mo.party.has("code"))
	var code: String = mo.party.get("code", "")
	var ivy := await join(port, TOUCH, code, [mo])
	await pump([mo, ivy], 0.5)
	var team := func(r: Raw) -> int: return int(server.seats[r.seat].team) if r.seat >= 0 and r.seat < server.seats.size() else -1
	check("invite: a touch friend with Mo's party code (%s) is admitted to the pointer room on Mo's side, where a touch stranger was refused" % code,
		code.length() == 4 and ivy.seat >= 0 and ivy.refused < 0 and team.call(ivy) == team.call(mo) and tia.refused == REFUSED_POOL,
		"seat %d refused %d team %d (Mo %d); the stranger refused %d" % [ivy.seat, ivy.refused, team.call(ivy), team.call(mo), tia.refused])

	# everyone leaves: the empty room takes the next human's pool (touch), and its bots go to the touch tier
	mo.close()
	ivy.close()
	await pump([], 3.0, func() -> bool: return server.clients.is_empty())
	var tom := await join(port, TOUCH)
	await pump([tom], 0.5)
	var tier_now := bot_tier()
	var max_ := await join(port, POINTER, "", [tom])
	await pump([tom, max_], 0.5)
	check("re-pool: the emptied room takes the next human's pool (touch): Tom is seated, a public pointer joiner is refused naming touch (%d)" % TOUCH,
		tom.seat >= 0 and max_.refused == REFUSED_POOL and max_.refused_detail == TOUCH and max_.seat < 0,
		"Tom seat %d; Max refused %d detail %d seat %d" % [tom.seat, max_.refused, max_.refused_detail, max_.seat])
	check("tier: a touch room's bots run at the touch room's tier (%s; the server plays %s)" % [touch_tier, SERVER_TIER], tier_now == touch_tier, "bots at %s" % tier_now)
	tom.close()
	await pump([], 2.0, func() -> bool: return server.clients.is_empty())
	await pump([], 0.3)
	check("an empty room goes back to the server's tier (%s)" % SERVER_TIER, bot_tier() == SERVER_TIER, "bots at %s" % bot_tier())

	server.queue_free()
	main_node.queue_free()
	main_node = null
	gm = null
	await frames(3)

## A touch player's front door against the pointer room: it shows the reason, then the offline fallback
func _door(port: int, mo: Raw) -> void:
	var FC = load("res://scripts/front/front_config.gd")
	var FP = load("res://scripts/front/front_profile.gd")
	var FD = load("res://scripts/front/front_door.gd")
	FP.use_memory()
	var p = FP.current()
	p.matches = 3
	p.beginner_matches = 2
	p.graduated = true
	p.graduation_said = true
	FC.server_override = "ws://127.0.0.1:%d" % port
	NetBoot.options["pool"] = "touch"
	var changed: Array = []
	var door: Control = load(DOOR_SCENE).instantiate()
	door.scene_changer = func(path: String) -> void: changed.append(path)
	root.add_child(door)
	await pump([mo], 0.3)
	var t0 := Time.get_ticks_msec()
	door.press_play()
	var shown := ""
	var shown_at := -1.0
	while Time.get_ticks_msec() - t0 < DOOR_LIMIT_MS + 1000.0 and changed.is_empty():
		mo.pump()
		var text: String = door.status_label.text
		if text == TOUCH_REFUSED_TEXT and shown_at < 0.0:
			shown = text
			shown_at = Time.get_ticks_msec() - t0
		await process_frame
	var ms := float(Time.get_ticks_msec() - t0)
	metric("pool_door_fallback_ms", ms)
	metric("pool_door_reason_shown_ms", shown_at)
	check("door: a touch player's PLAY on the pointer room shows the reason, then the offline fallback (joined_via fallback) in %.0f ms (limit %.0f)" % [ms, DOOR_LIMIT_MS],
		shown == TOUCH_REFUSED_TEXT and changed.size() == 1 and door.route in ["offline", "beginner"] and str(FD.joined_via) == "fallback"
			and NetBoot.mode == NetBoot.Mode.OFFLINE and ms <= DOOR_LIMIT_MS,
		"shown \"%s\" at %.0f ms; scene changes %d; route %s via %s" % [shown, shown_at, changed.size(), door.route, FD.joined_via])
	check("door: the reason stays up at least 3 s before the match starts", shown_at >= 0.0 and ms - shown_at >= 3000.0, "%.0f ms" % (ms - shown_at))
	door.queue_free()
	var client := root.get_node_or_null("NetClient")
	if client:
		client.queue_free()
	NetBoot.options.erase("pool")
	NetBoot.mode = NetBoot.Mode.OFFLINE
	NetBoot.server_url = ""
	FC.server_override = ""
	FD.room = ""
	await pump([mo], 0.5)
