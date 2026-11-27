class_name FrontNet
extends RefCounted
# The front door's packets (network ids 80-89; NetProtocol owns 1-9). New messages, no new fields in HELLO: a server
# of an older build ignores them (its packet switch has no arm for them) and a client of an older build never sends
# them, so either side may be older and the match still plays.
#
#   client -> server   DOOR_PING   [80][party code]                   the wake ping: the door sends it when it shows
#   server -> client   DOOR_INFO   [81][version][humans][map id][party found][host name][members][rule bits][side]
#   client -> server   PARTY_JOIN  [82][party code]                   sent just before HELLO: seat me with this party
#   server -> client   PARTY_INFO  [83][code][bits][side][count][names...]   after every seat, and when the party changes
#   client -> server   PARTY_RULE  [84][rule bits]                    the host only: 1 = "All on one side"
#   85-89: free
#
# Text fields use NetProtocol.write_name (a length byte and UTF-8). A party code is 4 letters from CODE_LETTERS.

const DOOR_PING: int = 80
const DOOR_INFO: int = 81
const PARTY_JOIN: int = 82
const PARTY_INFO: int = 83
const PARTY_RULE: int = 84

## A party is 1-4 players (GAME_DESIGN 12)
const PARTY_MAX: int = 4
## Consonants only: no code spells a word, and no digit can make a number with a meaning (the names blocklist)
const CODE_LETTERS: String = "BCDFGHJKMNPQRSTVWXZ"
const CODE_LENGTH: int = 4

const RULE_ONE_SIDE: int = 1
const RULE_ANY_SIDE: int = 2 # feature party: from a friend who waits for its party's full side: "seat me on either side"
const INFO_HOST: int = 1 # PARTY_INFO bits: you are the host
const INFO_ONE_SIDE: int = 2 # the room plays "All on one side"
const INFO_NOT_FOUND: int = 4 # the code you asked for was not found or the party was full: you play on your own
const INFO_RULE_REFUSED: int = 8 # your rule was refused: a player outside your party is in the room
const INFO_WAITING: int = 16 # feature party: your party's side is full of humans: you wait for a seat there (not seated yet)
const NO_SIDE: int = 255

## The latest PARTY_INFO this client got ({} before the first): {code, host, one_side, not_found, refused, side, names}
static var party: Dictionary = {}

## "bcdf" -> "BCDF"; anything that is not a code -> ""
static func clean_code(text: String) -> String:
	var code := text.strip_edges().to_upper()
	if code.length() != CODE_LENGTH:
		return ""
	for ch in code:
		if not CODE_LETTERS.contains(ch):
			return ""
	return code

static func make_code(rng: RandomNumberGenerator) -> String:
	var code := ""
	for i in CODE_LENGTH:
		code += CODE_LETTERS[rng.randi_range(0, CODE_LETTERS.length() - 1)]
	return code

# ---- packets ---------------------------------------------------------------------------------

static func door_ping(code: String) -> PackedByteArray:
	var buf := NetProtocol.writer()
	buf.put_u8(DOOR_PING)
	NetProtocol.write_name(buf, code)
	return buf.data_array

## info = {humans, map, found, host, members, one_side, side}
static func door_info(info: Dictionary) -> PackedByteArray:
	var buf := NetProtocol.writer()
	buf.put_u8(DOOR_INFO)
	buf.put_u8(NetProtocol.VERSION)
	buf.put_u8(clampi(info.get("humans", 0), 0, 255))
	NetProtocol.write_name(buf, str(info.get("map", "")))
	buf.put_u8(1 if info.get("found", false) else 0)
	NetProtocol.write_name(buf, str(info.get("host", "")))
	buf.put_u8(clampi(info.get("members", 0), 0, 255))
	buf.put_u8(RULE_ONE_SIDE if info.get("one_side", false) else 0)
	buf.put_u8(info.get("side", NO_SIDE))
	return buf.data_array

## Read after the type byte
static func read_door_info(buf: StreamPeerBuffer) -> Dictionary:
	var info := {"version": buf.get_u8(), "humans": buf.get_u8(), "map": NetProtocol.read_name(buf)}
	info["found"] = buf.get_u8() == 1
	info["host"] = NetProtocol.read_name(buf)
	info["members"] = buf.get_u8()
	info["one_side"] = buf.get_u8() & RULE_ONE_SIDE != 0
	info["side"] = buf.get_u8()
	return info

static func party_join(code: String) -> PackedByteArray:
	var buf := NetProtocol.writer()
	buf.put_u8(PARTY_JOIN)
	NetProtocol.write_name(buf, code)
	return buf.data_array

## names: the members' names, the host first
static func party_info(code: String, bits: int, side: int, names: Array) -> PackedByteArray:
	var buf := NetProtocol.writer()
	buf.put_u8(PARTY_INFO)
	NetProtocol.write_name(buf, code)
	buf.put_u8(bits)
	buf.put_u8(side)
	buf.put_u8(names.size())
	for n in names:
		NetProtocol.write_name(buf, str(n))
	return buf.data_array

static func read_party_info(buf: StreamPeerBuffer) -> Dictionary:
	var info := {"code": NetProtocol.read_name(buf)}
	var bits := buf.get_u8()
	info["host"] = bits & INFO_HOST != 0
	info["one_side"] = bits & INFO_ONE_SIDE != 0
	info["not_found"] = bits & INFO_NOT_FOUND != 0
	info["refused"] = bits & INFO_RULE_REFUSED != 0
	info["waiting"] = bits & INFO_WAITING != 0
	info["side"] = buf.get_u8()
	var names: Array = []
	for i in buf.get_u8():
		names.append(NetProtocol.read_name(buf))
	info["names"] = names
	return info

static func party_rule(one_side: bool) -> PackedByteArray:
	return PackedByteArray([PARTY_RULE, RULE_ONE_SIDE if one_side else 0])

# ---- the client's two hooks (scripts/net/net_client.gd) ---------------------------------------

## Just before HELLO: a client that came by a party link asks for that party's side
static func before_hello(client: NetClient) -> void:
	party = {}
	var code := clean_code(str(client.options.get("party", "")))
	if code != "":
		client.transport.send(NetTransport.SERVER_PEER, party_join(code))

## A packet type NetClient does not know: the front door's
static func on_client_packet(_client: NetClient, kind: int, buf: StreamPeerBuffer) -> void:
	if kind == PARTY_INFO:
		party = read_party_info(buf)

## A friend who waits for a seat on its party's full side asks for a seat on either side (the door's button)
static func ask_any_side(client: NetClient) -> void:
	if client:
		client.transport.send(NetTransport.SERVER_PEER, PackedByteArray([PARTY_RULE, RULE_ANY_SIDE]))

## The host asks for "All on one side" (or turns it off) through the running client
static func ask_one_side(tree: SceneTree, one_side: bool) -> bool:
	var client := tree.root.get_node_or_null("NetClient") as NetClient
	if client == null or client.seat < 0:
		return false
	client.transport.send(NetTransport.SERVER_PEER, party_rule(one_side))
	return true
