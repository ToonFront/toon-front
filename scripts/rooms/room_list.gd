class_name RoomList
extends RefCounted
# The Rooms list, room links and private rooms (GAME_DESIGN 12, M7 step 4, feature rooms3). Pure and static: the room host
# calls it, the rooms_list suite feeds it tables. Ids 135-139 (feature rooms' block; 130-134 are taken).
#
#   door   -> host   LIST_ASK  [135][pool][party code]      a connection with no HELLO (like DOOR_PING); answered at once
#   host   -> door   LIST      [136][n] n x [code][map][mode][tier][humans b, r][bots b, r][ping u16][flags]
#   client -> host   MAKE      [137][map][mode][tier][flags: one side 1]   just before HELLO: a private room
#   host   -> client ROOM_CODE [138][code]                  the private room's code, before WELCOME
#   client -> host   ROOM_JOIN [139][code]                  just before HELLO: a room's link or a private room's code
#
# - Every room has a code (its link): 4 characters of FrontNet.CODE_LETTERS (no vowels, no 0, O, 1, I, L: no words, no
#   misreads), unique among the host's live rooms. The list shows the public rooms of the asker's input pool (D21: an empty room too)
#   with map, mode, humans, bots, tier, ping and "friend here" (the asker's party is in it), most humans first.
# - A private room: the host sets map, mode, tier and "All on one side"; the queue and the list never show it; its code
#   admits whatever the joiner's pool (the host's choice, like an invite). Size and rules come when the match server
#   has them (2026-11-23: a row that offers 3 v 3 and plays 5 v 5 lies to the player).
# - XP (section 12): a room from the public queue pays XP; a private room only with 4 or more humans (its rules are
#   always the default today).

const LIST_ASK: int = 135
const LIST: int = 136
const MAKE: int = 137
const ROOM_CODE: int = 138
const ROOM_JOIN: int = 139

const XP_HUMANS_MIN: int = 4
const LIST_MAX: int = 32

## The client's room code: the room it plays in (ROOM_CODE), "" before the host sent one. Its link to share.
static var code: String = ""

const ROW_FRIEND: int = 1
const ROW_XP: int = 2
const MAKE_ONE_SIDE: int = 1

## Section 12: who earns XP in this room
static func pays_xp(room: Dictionary) -> bool:
	if not room.get("private", false):
		return true
	return RoomQueue.humans_in(room) >= XP_HUMANS_MIN

## The rows the asker sees: the public rooms of its pool (or empty), most humans first, then the oldest
static func rows(rooms: Array, pool: int, party_code: String = "") -> Array:
	var out: Array = []
	for r: Dictionary in rooms:
		var room_pool := int(r.get("pool", RoomQueue.NONE))
		if r.get("private", false) or (room_pool != RoomQueue.NONE and room_pool != pool):
			continue
		var parties: Dictionary = r.get("parties", {})
		out.append({"code": str(r.get("code", "")), "map": str(r.get("map", "")), "mode": str(r.get("mode", "")),
			"tier": str(r.get("tier", "")), "humans": (r.get("humans", [0, 0]) as Array).duplicate(), "bots": (r.get("bots", [0, 0]) as Array).duplicate(),
			"ping_ms": float(r.get("ping_ms", 0.0)), "friend": party_code != "" and parties.has(party_code), "pays_xp": pays_xp(r),
			"id": int(r.get("id", 0))})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ha := RoomQueue.humans_in(a)
		var hb := RoomQueue.humans_in(b)
		return ha > hb if ha != hb else int(a.id) < int(b.id))
	return out.slice(0, LIST_MAX)

# ---- packets ---------------------------------------------------------------------------------

static func list_ask(pool: int, party_code: String) -> PackedByteArray:
	var buf := NetProtocol.writer()
	buf.put_u8(LIST_ASK)
	buf.put_u8(pool)
	NetProtocol.write_name(buf, party_code)
	return buf.data_array

## Read after the type byte: {pool, code}
static func read_list_ask(buf: StreamPeerBuffer) -> Dictionary:
	var pool := buf.get_u8() if buf.get_available_bytes() > 0 else InputPool.POINTER
	var code := FrontNet.clean_code(NetProtocol.read_name(buf)) if buf.get_available_bytes() > 0 else ""
	return {"pool": InputPool.TOUCH if pool == InputPool.TOUCH else InputPool.POINTER, "code": code}

static func list_packet(list: Array) -> PackedByteArray:
	var buf := NetProtocol.writer()
	buf.put_u8(LIST)
	buf.put_u8(mini(list.size(), LIST_MAX))
	for row: Dictionary in list.slice(0, LIST_MAX):
		for key: String in ["code", "map", "mode", "tier"]:
			NetProtocol.write_name(buf, str(row.get(key, "")))
		for key: String in ["humans", "bots"]:
			for side in 2:
				buf.put_u8(clampi(int(row[key][side]), 0, 255))
		buf.put_u16(clampi(int(row.get("ping_ms", 0.0)), 0, 65535))
		buf.put_u8((ROW_FRIEND if row.get("friend", false) else 0) | (ROW_XP if row.get("pays_xp", false) else 0))
	return buf.data_array

## Read after the type byte
static func read_list(buf: StreamPeerBuffer) -> Array:
	var out: Array = []
	for i in buf.get_u8():
		var row := {}
		for key: String in ["code", "map", "mode", "tier"]:
			row[key] = NetProtocol.read_name(buf)
		if buf.get_available_bytes() < 7:
			break
		row.humans = [buf.get_u8(), buf.get_u8()]
		row.bots = [buf.get_u8(), buf.get_u8()]
		row.ping_ms = float(buf.get_u16())
		var flags := buf.get_u8()
		row.friend = flags & ROW_FRIEND != 0
		row.pays_xp = flags & ROW_XP != 0
		out.append(row)
	return out

## A private room's settings: {map, mode, tier, one_side}; "" keeps the host's own
static func make_packet(settings: Dictionary) -> PackedByteArray:
	var buf := NetProtocol.writer()
	buf.put_u8(MAKE)
	for key: String in ["map", "mode", "tier"]:
		NetProtocol.write_name(buf, str(settings.get(key, "")))
	buf.put_u8(MAKE_ONE_SIDE if settings.get("one_side", false) else 0)
	return buf.data_array

## Read after the type byte. A map, mode or tier the game does not know is dropped (the host's own is kept).
static func read_make(buf: StreamPeerBuffer) -> Dictionary:
	var s := {}
	for key: String in ["map", "mode", "tier"]:
		s[key] = NetProtocol.read_name(buf)
	s.one_side = buf.get_u8() & MAKE_ONE_SIDE != 0 if buf.get_available_bytes() > 0 else false
	if s.map != "" and MapRegistry.get_def(StringName(s.map)) == null:
		s.map = ""
	if s.mode != "" and not MatchModes.known(StringName(s.mode)):
		s.mode = ""
	if s.tier != "" and RoomQueue.tier_index(s.tier) < 0:
		s.tier = ""
	return s

## A code for a new room: not one of `live` (the codes of the host's live rooms)
static func new_code(rng: RandomNumberGenerator, live: Dictionary) -> String:
	var code := FrontNet.make_code(rng)
	while live.has(code):
		code = FrontNet.make_code(rng)
	return code

static func coded(kind: int, code: String) -> PackedByteArray:
	var buf := NetProtocol.writer()
	buf.put_u8(kind)
	NetProtocol.write_name(buf, code)
	return buf.data_array

static func read_code(buf: StreamPeerBuffer) -> String:
	return FrontNet.clean_code(NetProtocol.read_name(buf)) if buf.get_available_bytes() > 0 else ""

# ---- the client (NetClient's one-line hooks) ---------------------------------------------------

## Just before HELLO, from the client's options (the page's ?make=1&map=&mode=&difficulty=&one_side=1, or ?room=CODE):
## MAKE for a private room, else ROOM_JOIN for a room's code, else the public queue: QUEUE when the door gave a tier
static func hello_packets(options: Dictionary) -> Array[PackedByteArray]:
	var out: Array[PackedByteArray] = []
	if str(options.get("make", "")) == "1":
		out.append(make_packet({"map": str(options.get("map", "")), "mode": str(options.get("mode", "")),
			"tier": str(options.get("difficulty", "")), "one_side": str(options.get("one_side", "")) == "1"}))
	elif FrontNet.clean_code(str(options.get("room", ""))) != "":
		out.append(coded(ROOM_JOIN, FrontNet.clean_code(str(options.get("room", "")))))
	elif str(options.get("friend", "")) == "1": # feature party: PLAY WITH A FRIEND queues as a party of 2 (a room with two seats on one side, one held)
		out.append(RoomQueue.queue_packet(2, str(options.get("tier", ""))))
	elif RoomQueue.tier_index(str(options.get("tier", ""))) >= 0: # feature rooms5: a new player queues at its rung (M7)
		out.append(RoomQueue.queue_packet(1, str(options.get("tier", ""))))
	return out

static func before_hello(client: Node) -> void:
	code = ""
	for bytes: PackedByteArray in hello_packets(client.options):
		client.transport.send(NetTransport.SERVER_PEER, bytes)
