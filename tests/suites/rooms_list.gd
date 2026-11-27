extends "res://tests/lib/test_case.gd"
# M7 step 4 (feature rooms3, 2026-11-23): the Rooms list, room codes and private rooms as pure rules (RoomList).
# Design note 3: MAKE carries map, mode, tier and "All on one side" only (no size, no rules); pays_xp = a public room,
# or a private room with 4 or more humans; a room code is 4 characters from an alphabet without vowels and without
# 0, O, 1, I, L, and 1000 codes from one host never clash among live rooms.
# The rule is loaded by path, so the suite runs on a build without it and fails there with a FAIL line for every check.
# No process, no port: the room host's end-to-end check is rooms_private.

const LIST_PATH := "res://scripts/rooms/room_list.gd"
const POINTER := 0
const TOUCH := 1
const CODES := 1000
## Letters a code must never hold: vowels (Y too) and the misreads 0, O, 1, I, L
const BANNED := "AEIOUY0O1IL"

const LABELS := [
	"pays_xp: a public room always; a private room with 4 or more humans only (3 no, 4 yes)",
	"rows: the asker's pool and empty rooms only; a private room never",
	"rows: friend here only when the asker's party code is in the room",
	"rows: most humans first, then the oldest; at most LIST_MAX rows",
	"rows: map, mode, tier, humans, bots, ping and the XP flag as the room has them",
	"LIST_ASK and LIST read back what was written",
	"MAKE carries map, mode, tier and one side only (no size, no rules) and reads them back",
	"MAKE drops a map, mode or tier the game does not know",
	"ROOM_CODE and ROOM_JOIN read back; a code outside the alphabet reads as none",
	"the code alphabet: no vowels, no 0, O, 1, I, L; 4 characters",
	"1000 codes from one host: no clash among live rooms, no character outside the alphabet",
	"a code already live is never handed out again (the clash path)",
	"the client before HELLO: make=1 sends MAKE with its map, mode, difficulty and one side; room=CODE sends ROOM_JOIN; else nothing",
	"MAKE keeps every mode the game plays (MatchModes.ORDER and FEATURED) on a map that plays it, the Quick maps too (feature roommode)",
]

var L = null

func run() -> void:
	L = load(LIST_PATH) if ResourceLoader.exists(LIST_PATH) else null
	if not check("scripts/rooms/room_list.gd is there (class RoomList)", L != null):
		for label: String in LABELS:
			check(label, false, "no RoomList")
		return
	_xp()
	_rows()
	_packets()
	_codes()
	_client()

# ---- helpers --------------------------------------------------------------------------------

func room(id: int, pool: int, humans: Array, extra: Dictionary = {}) -> Dictionary:
	var r: Dictionary = RoomQueue.fresh(id, String(MapRegistry.ids()[0]), "normal", pool)
	r.humans = humans.duplicate()
	r.bots = [5 - int(humans[0]), 5 - int(humans[1])]
	r.code = "B%03d" % id
	r.parties = {}
	r.merge(extra, true)
	return r

func ids_of(rows: Array) -> Array:
	var out: Array = []
	for r: Dictionary in rows:
		out.append(int(r.get("id", -1)))
	return out

func reader(bytes: PackedByteArray) -> StreamPeerBuffer:
	var buf := StreamPeerBuffer.new()
	buf.data_array = bytes
	buf.get_u8()
	return buf

# ---- checks ---------------------------------------------------------------------------------

func _xp() -> void:
	var pub: bool = L.pays_xp(room(1, POINTER, [0, 1])) and L.pays_xp(room(2, RoomQueue.NONE, [0, 0]))
	var priv3: bool = L.pays_xp(room(3, POINTER, [2, 1], {"private": true}))
	var priv4: bool = L.pays_xp(room(4, POINTER, [2, 2], {"private": true}))
	check(LABELS[0], pub and not priv3 and priv4, "public %s, private 3 humans %s, private 4 humans %s" % [pub, priv3, priv4])

func _rows() -> void:
	var rooms := [room(1, POINTER, [1, 0]), room(2, TOUCH, [2, 0]), room(3, RoomQueue.NONE, [0, 0]),
		room(4, POINTER, [3, 1], {"private": true}), room(5, POINTER, [2, 2], {"parties": {"KDRT": 0}})]
	var as_pointer: Array = ids_of(L.rows(rooms, POINTER))
	var as_touch: Array = ids_of(L.rows(rooms, TOUCH))
	var pools_ok := as_pointer.has(1) and as_pointer.has(3) and as_pointer.has(5) and not as_pointer.has(2) \
		and as_touch.has(2) and as_touch.has(3) and not as_touch.has(1) and not as_touch.has(5) \
		and not as_pointer.has(4) and not as_touch.has(4)
	check(LABELS[1], pools_ok, "pointer sees %s, touch sees %s" % [as_pointer, as_touch])

	var friend_rows: Array = L.rows(rooms, POINTER, "KDRT")
	var other_rows: Array = L.rows(rooms, POINTER, "BCDF")
	var none_rows: Array = L.rows(rooms, POINTER)
	var flags := []
	for rs: Array in [friend_rows, other_rows, none_rows]:
		var f := []
		for r: Dictionary in rs:
			if r.friend:
				f.append(int(r.id))
		flags.append(f)
	check(LABELS[2], flags[0] == [5] and flags[1].is_empty() and flags[2].is_empty(),
		"friend here with KDRT %s, with BCDF %s, with none %s" % flags)

	var many: Array = []
	for i in 40:
		many.append(room(10 + i, POINTER, [i % 4, (i * 7) % 3]))
	var order: Array = L.rows(many, POINTER)
	var sorted: bool = order.size() == L.LIST_MAX
	for i in range(1, order.size()):
		var ha := RoomQueue.humans_in(order[i - 1])
		var hb := RoomQueue.humans_in(order[i])
		if ha < hb or (ha == hb and int(order[i - 1].id) > int(order[i].id)):
			sorted = false
	check(LABELS[3], sorted, "%d rows of 40 (max %d), humans %s" % [order.size(), L.LIST_MAX,
		order.map(func(r: Dictionary) -> int: return RoomQueue.humans_in(r)).slice(0, 8)])

	var src := room(7, POINTER, [2, 1], {"map": String(MapRegistry.ids()[-1]), "mode": "ctf", "tier": "hard", "ping_ms": 42.0})
	var row: Dictionary = L.rows([src], POINTER)[0]
	var same: bool = row.map == src.map and row.mode == "ctf" and row.tier == "hard" and row.humans == [2, 1] \
		and row.bots == [3, 4] and is_equal_approx(row.ping_ms, 42.0) and row.pays_xp and row.code == src.code
	check(LABELS[4], same, str(row))

func _packets() -> void:
	var ask: Dictionary = L.read_list_ask(reader(L.list_ask(TOUCH, "KDRT")))
	var rooms := [room(1, POINTER, [3, 2], {"ping_ms": 77.0, "parties": {"KDRT": 1}}), room(2, POINTER, [1, 0], {"private": false})]
	var sent: Array = L.rows(rooms, POINTER, "KDRT")
	var back: Array = L.read_list(reader(L.list_packet(sent)))
	var same: bool = back.size() == sent.size()
	for i in mini(back.size(), sent.size()):
		for key: String in ["code", "map", "mode", "tier", "humans", "bots", "friend", "pays_xp"]:
			if str(back[i][key]) != str(sent[i][key]):
				same = false
		if not is_equal_approx(float(back[i].ping_ms), float(sent[i].ping_ms)):
			same = false
	check(LABELS[5], ask.pool == TOUCH and ask.code == "KDRT" and same, "ask %s; sent %s; back %s" % [ask, sent, back])

	var settings := {"map": String(MapRegistry.ids()[-1]), "mode": String(MatchModes.ids()[-1]), "tier": "hard",
		"one_side": true, "size": 3, "rules": "low_gravity"}
	var bytes: PackedByteArray = L.make_packet(settings)
	var made: Dictionary = L.read_make(reader(bytes))
	var keys := made.keys()
	keys.sort()
	var want_len: int = 1 + (1 + settings.map.to_utf8_buffer().size()) + (1 + settings.mode.to_utf8_buffer().size()) + (1 + 4) + 1
	var make_ok: bool = keys == ["map", "mode", "one_side", "tier"] and made.map == settings.map and made.mode == settings.mode \
		and made.tier == "hard" and made.one_side == true and bytes.size() == want_len
	check(LABELS[6], make_ok, "keys %s, %s, %d bytes (want %d)" % [keys, made, bytes.size(), want_len])

	var junk: Dictionary = L.read_make(reader(L.make_packet({"map": "atlantis", "mode": "chess", "tier": "godlike"})))
	check(LABELS[7], junk.map == "" and junk.mode == "" and junk.tier == "" and junk.one_side == false, str(junk))

	# every mode a room can play, each on the first map that plays it: what the host reads must be what was sent
	var modes: Array[StringName] = MatchModes.ids()
	modes.append_array(MatchModes.FEATURED)
	var lost: Array = []
	for mode: StringName in modes:
		var maps := MatchModes.maps_for(mode)
		var put := {"map": String(maps[0]) if not maps.is_empty() else "", "mode": String(mode), "tier": "hard"}
		var made_back: Dictionary = L.read_make(reader(L.make_packet(put)))
		if maps.is_empty() or made_back.map != put.map or made_back.mode != put.mode:
			lost.append("%s on %s read as %s on %s" % [put.mode, put.map, made_back.get("mode", ""), made_back.get("map", "")])
	check(LABELS[13], modes.size() > MatchModes.ids().size() and lost.is_empty(), "%d modes %s; lost %s" % [modes.size(), modes, lost])

	var code_back: String = L.read_code(reader(L.coded(L.ROOM_CODE, "KDRT")))
	var join_back: String = L.read_code(reader(L.coded(L.ROOM_JOIN, "kdrt")))
	var bad: String = L.read_code(reader(L.coded(L.ROOM_JOIN, "KADO")))
	var short: String = L.read_code(reader(L.coded(L.ROOM_JOIN, "KDR")))
	check(LABELS[8], code_back == "KDRT" and join_back == "KDRT" and bad == "" and short == "",
		"code %s, join %s, outside %s, short %s" % [code_back, join_back, bad, short])

func _codes() -> void:
	var alphabet: String = FrontNet.CODE_LETTERS
	var banned_in := ""
	for ch in BANNED:
		if alphabet.contains(ch):
			banned_in += ch
	check(LABELS[9], banned_in == "" and FrontNet.CODE_LENGTH == 4 and alphabet.length() >= 16,
		"alphabet %s (%d letters), banned in it: '%s', length %d" % [alphabet, alphabet.length(), banned_in, FrontNet.CODE_LENGTH])

	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var live := {}
	var outside := 0
	var clash := 0
	for i in CODES:
		var code: String = L.new_code(rng, live)
		if live.has(code):
			clash += 1
		for ch in code:
			if not alphabet.contains(ch):
				outside += 1
		if code.length() != 4:
			outside += 1
		live[code] = true
	check(LABELS[10], clash == 0 and outside == 0 and live.size() == CODES,
		"%d codes, %d distinct, %d clashes, %d bad characters" % [CODES, live.size(), clash, outside])

	# Force the clash: the first code the seed gives is already live, so new_code must draw again
	var probe := RandomNumberGenerator.new()
	probe.seed = 99
	var first := FrontNet.make_code(probe)
	probe.seed = 99
	var second: String = L.new_code(probe, {first: true})
	check(LABELS[11], second != first and FrontNet.clean_code(second) == second, "first %s, handed out %s" % [first, second])

func _client() -> void:
	var map := String(MapRegistry.ids()[-1])
	var made: Array = L.hello_packets({"make": "1", "map": map, "mode": "conquest", "difficulty": "hard", "one_side": "1", "room": "KDRT"})
	var make_back: Dictionary = L.read_make(reader(made[0])) if made.size() == 1 and made[0][0] == L.MAKE else {}
	var joined: Array = L.hello_packets({"room": "kdrt"})
	var join_back: String = L.read_code(reader(joined[0])) if joined.size() == 1 and joined[0][0] == L.ROOM_JOIN else ""
	var plain: Array = L.hello_packets({"room": "KA", "map": map})
	check(LABELS[12], make_back.get("map", "") == map and make_back.get("tier", "") == "hard" and make_back.get("one_side", false)
		and make_back.get("mode", "") == "conquest" and join_back == "KDRT" and plain.is_empty(),
		"make %s; room %s; neither: %d packets" % [make_back, join_back, plain.size()])
