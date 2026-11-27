extends "res://tests/lib/test_case.gd"
# Feature party: PARTY_INFO and PARTY_RULE each got one new bit (INFO_WAITING 16, RULE_ANY_SIDE 2). No length changed and
# PROTOCOL_VERSION did not move, so an old client must read a new server's message as before, and a new server must
# treat an old client's message as before. The old reader and the old rule are written out here, as the base had them.
#   PARTY_INFO  every old bit pattern (0-15) parses to the same fields with waiting false; with the new bit set the
#               old reader still reads the same fields (it never looks at bit 16)
#   PARTY_RULE  [84, 1] and [84, 0] from a seated host turn "All on one side" on and off, as before; nobody waits
#               the new bit from a client that does not wait changes nothing
# The rule runs on a NetServer in this process (a made-up peer, the server's own decoder, as net_cheat).

const PORTS := Vector2i(9240, 9249)
const OLD_BITS := {"host": 1, "one_side": 2, "not_found": 4, "refused": 8}

var FN = load("res://scripts/front/front_net.gd")
var server: NetServer = null

## The reader the base's client has (scripts/front/front_net.gd at 4d31702)
func _old_read(bytes: PackedByteArray) -> Dictionary:
	var buf := NetProtocol.reader(bytes)
	buf.get_u8()
	var info := {"code": NetProtocol.read_name(buf)}
	var bits := buf.get_u8()
	for key: String in OLD_BITS:
		info[key] = bits & int(OLD_BITS[key]) != 0
	info["side"] = buf.get_u8()
	var names: Array = []
	for i in buf.get_u8():
		names.append(NetProtocol.read_name(buf))
	info["names"] = names
	info["left"] = buf.get_available_bytes()
	return info

func _new_read(bytes: PackedByteArray) -> Dictionary:
	var buf := NetProtocol.reader(bytes)
	buf.get_u8()
	var info: Dictionary = FN.read_party_info(buf)
	info["left"] = buf.get_available_bytes()
	return info

func run() -> void:
	timeout_sec = 200.0
	var waiting_bit: int = int(FN.get_script_constant_map().get("INFO_WAITING", 0))
	var any_side_bit: int = int(FN.get_script_constant_map().get("RULE_ANY_SIDE", 0))
	check("the two new bits are free ones: INFO_WAITING %d is no old PARTY_INFO bit, RULE_ANY_SIDE %d is not RULE_ONE_SIDE" % [waiting_bit, any_side_bit],
		waiting_bit == 16 and any_side_bit == 2 and FN.RULE_ONE_SIDE == 1)
	var names := ["Plucky Puffin 42", "Brave Otter 21"]
	var wrong: Array = []
	var read := 0
	for bits in 16:
		for side: int in [0, 1, 255]:
			# an old server's message (the new bit clear), read by the new client
			var old_msg: PackedByteArray = FN.party_info("BCDF", bits, side, names)
			var got := _new_read(old_msg)
			var want := _old_read(old_msg)
			var same: bool = got.get("waiting", true) == false and got.left == 0
			for key: String in want:
				same = same and got.get(key) == want[key]
			# a new server's message (the new bit set), read by the old client
			var new_msg: PackedByteArray = FN.party_info("BCDF", bits | waiting_bit, side, names)
			var old_view := _old_read(new_msg)
			var new_view := _new_read(new_msg)
			same = same and new_msg.size() == old_msg.size() and old_view == want and new_view.get("waiting", false) == true
			read += 2
			if not same and wrong.size() < 4:
				wrong.append([bits, side, got, want])
	check("PARTY_INFO: %d messages (every old bit pattern, 3 sides, the new bit clear and set): the same length, the old fields the same for the old and the new reader, waiting false with the bit clear" % read,
		wrong.is_empty() and read == 96, str(wrong))
	await _rule()

func _rule() -> void:
	var port := -1
	for candidate in range(Ports.at(PORTS.x), Ports.at(PORTS.y) + 1):
		var probe := TCPServer.new()
		if probe.listen(candidate, "127.0.0.1") == OK:
			probe.stop()
			port = candidate
			break
	if not check("a free port in %d-%d for the in-process server" % [PORTS.x, PORTS.y], port > 0):
		return
	paused = false
	seed(5)
	main_node = load(MAIN_SCENE).instantiate()
	(main_node.get_node("GameManager") as GameManager).net_role = GameManager.NetRole.SERVER
	root.add_child(main_node)
	gm = main_node.get_node("GameManager")
	await frames(3)
	server = NetServer.new({"port": port, "max_fps": 0, "bots": "idle", "immortal": "1", "stats_log": 0})
	root.add_child(server)
	server.bind_match(main_node)
	await frames(3)
	var book := FrontServer.of(server)
	var c := NetServer.Client.new()
	c.peer = 8801
	c.last_heard_ms = NetTransport.now_ms()
	server.clients[c.peer] = c
	server._handle(c.peer, NetProtocol.hello("Player", 0))
	await frames(4)
	var party_code := str(book.get("_party_of").get(c.peer, ""))
	if not check("PARTY_RULE: a lone player is seated and hosts its own party (seat %d, party %s)" % [c.seat, party_code], c.seat >= 0 and party_code != ""):
		return
	var before: bool = book.one_side
	server._handle(c.peer, PackedByteArray([FrontNet.PARTY_RULE, 1])) # the old client's "on"
	await frames(3)
	var on: bool = book.one_side
	c.last_heard_ms = NetTransport.now_ms()
	server._handle(c.peer, PackedByteArray([FrontNet.PARTY_RULE, 2])) # the new bit, from a client that does not wait
	await frames(3)
	var after_new: bool = book.one_side
	var waits: int = (book.get("_waiting") as Dictionary).size() if book.get("_waiting") is Dictionary else -1
	var asked: int = (book.get("_any_side") as Dictionary).size() if book.get("_any_side") is Dictionary else -1
	server._handle(c.peer, PackedByteArray([FrontNet.PARTY_RULE, 0])) # the old client's "off"
	await frames(3)
	var off: bool = book.one_side
	check("PARTY_RULE: the old messages work as before: off at the start (%s), [84, 1] turns \"All on one side\" on (%s), [84, 0] turns it off (%s); the host keeps its seat (%d)" % [before, on, off, c.seat],
		not before and on and not off and c.seat >= 0)
	check("PARTY_RULE: the new bit from a client that does not wait changes nothing (one side still %s, %d waiting, %d asked)" % [after_new, waits, asked],
		after_new == on and waits == 0 and asked == 0)
	server._drop(c.peer)
	server.queue_free()
	Engine.max_fps = 0
	await frames(3)
	await unboot()
