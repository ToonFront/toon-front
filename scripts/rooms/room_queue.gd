class_name RoomQueue
extends RefCounted
# The one public queue (GAME_DESIGN 12, M7 step 3, feature rooms3). PLAY sends a party of 1-4 to the live conquest rooms;
# place() picks the room as one pure function (the room host calls it on HELLO, the rooms_queue suite feeds it tables
# and 100 seeded arrivals). In order:
#   1. Pools first (D21): only a room of the party's input pool, or an empty room (it takes the party's pool).
#   2. Keep (section 12): ping under 120 ms; seats for the whole party on one side (bot seats); 2 min or more left; not
#      a blowout; not private. And the M7 row's "a new player never in a veteran room" (feature rooms5): the two ends of
#      LADDER never share a room (veteran_gap), at the cap too.
#   3. Rank: most humans first (B14), then tier fit, then ping (then a room that has booted, then the oldest).
#   4. No fit: open a room on the next map, with the party's tier (a touch room plays InputPool.TOUCH_ROOM_TIER).
#   5. At the room cap (no room may open): a room of the pool with seats for the party, past the time and blowout rules
#      ("late"); else one with any bot seat (the party may split); else none (the host refuses, step 1).
# The party takes bot seats and those bots leave the same tick (B13): seat() is that step on the queue's view, and the
# match server does it in NetServer._seat (the bot's brain stops in the call that seats the human).
#
# A room, as the queue sees it (a Dictionary; fresh() makes one, read_info() reads one from the room):
#   id, pool (-1 = empty), map, mode, tier (a rung of LADDER, or the touch pool's tier), humans [blue, red],
#   bots [blue, red], left_s, blowout, one_side ("All on one side": only the humans' side takes joiners), over,
#   ping_ms (the party's ping to that room's server), private, ready (the room took a connection)
# A party: size (1-4), pool, tier ("" = the server's default).
#
#   client -> host     QUEUE [132][party size][LADDER index, 255 = none]   just before HELLO: who queues
#   host   -> room     ASK   [133]                                       the room host's status socket, once a second
#   room   -> host     INFO  [134][map][mode][tier][humans b, r][bots b, r][left_s u16][flags]   the answer
# Network ids: feature rooms' block 130-139 (130, 131 are InputPool's). A server of an older build ignores all three.

const NONE: int = -1
## place(): open a new room
const OPEN_NEW: int = -2

const QUEUE: int = 132
const ASK: int = 133
const INFO: int = 134

## Section 12's keep rules
const PING_MAX_MS: float = 120.0
const LEFT_MIN_S: float = 120.0
## A blowout: the sides' tickets differ by this share of the start (chosen 2026-11-23: 50 of the Cove's 165; the side
## behind would have to out-score the side ahead by a third of a match's tickets in what is left)
const BLOWOUT_GAP: float = 0.30
## A conquest match's length when its tickets cannot tell yet (the middle of the 7-9 min target, GAME_DESIGN 10)
const NOMINAL_S: float = 480.0
## Seconds into a match before the tickets' bleed rate is a projection
const PROJECT_AFTER_S: float = 30.0
## A 5 v 5 room
const SIDE_SEATS: int = 5
const PARTY_MAX: int = 4

const INFO_BLOWOUT: int = 1
const INFO_ONE_SIDE: int = 2
const INFO_OVER: int = 4

# ---- the rule ---------------------------------------------------------------------------------

## The tier ladder, easiest first: the tiers a party may wish for, the tier-fit scale and the QUEUE packet's tier index.
## Each is a key of GameSettings.DIFFICULTY_PATHS. The touch pool's tier (InputPool.TOUCH_ROOM_TIER) is a pool's tier,
## not a rung: party_tier() maps the touch pool to it, and it is off the ladder (2026-11-23: feature touch put
## "touch" between normal and hard in DIFFICULTY_PATHS, so a fit read by its index there skewed normal->hard to 2).
const LADDER: Array[String] = ["easy", "normal", "hard"]

## "A new player never in a veteran room" (the M7 row; feature rooms5, written down in NET.md "Rooms"): a new player
## queues at the bottom rung (Deckhand: "the beginner room; bottom 30 % of hidden skill") until this many finished
## matches; a veteran room plays the top rung (Captain: "top 20 %"). ESTIMATE: the beginner room takes 1-2 matches and
## a hidden skill (not built) would need about 3 online matches to place a player; tune in the public test.
const NEW_MATCHES: int = 5

static func tiers() -> Array:
	return LADDER.duplicate()

## A tier's rung on the ladder, -1 off it
static func tier_index(tier: String) -> int:
	return LADDER.find(tier)

## Tier-fit distance, 0 best: rungs apart on the ladder; no wish fits any room; a tier off the ladder fits only itself
static func tier_fit(want: String, have: String) -> int:
	if want == "" or want == have:
		return 0
	var a := tier_index(want)
	var b := tier_index(have)
	return absi(a - b) if a >= 0 and b >= 0 else LADDER.size()

## The tier a party's room plays: a touch party's room plays the touch tier (D21)
static func party_tier(party: Dictionary) -> String:
	if int(party.get("pool", InputPool.POINTER)) == InputPool.TOUCH:
		return InputPool.TOUCH_ROOM_TIER
	return str(party.get("tier", ""))

## A room that just opened: every seat a bot, a whole match left
static func fresh(id: int, map: String, tier: String, pool: int = NONE) -> Dictionary:
	return {"id": id, "pool": pool, "map": map, "mode": "", "tier": tier, "humans": [0, 0], "bots": [SIDE_SEATS, SIDE_SEATS],
		"left_s": NOMINAL_S, "blowout": false, "one_side": false, "over": false, "ping_ms": 0.0, "private": false, "ready": false}

## The side that has bot seats for the whole party (the one with fewer humans when both have, as NetServer._seat
## chooses), or -1. Under "All on one side" only the humans' side takes joiners.
static func side_for(size: int, room: Dictionary) -> int:
	var humans: Array = room.get("humans", [0, 0])
	var bots: Array = room.get("bots", [0, 0])
	var sides := [0, 1]
	if room.get("one_side", false):
		sides = [0 if int(humans[0]) >= int(humans[1]) else 1]
	var best := -1
	for s: int in sides:
		if int(bots[s]) >= size and (best < 0 or int(humans[s]) < int(humans[best])):
			best = s
	return best

## The two ends of the ladder (a new player and a veteran room, or the reverse) never share a room
static func veteran_gap(party: Dictionary, room: Dictionary) -> bool:
	var ends := [LADDER[0], LADDER[-1]]
	var want := party_tier(party)
	var have := str(room.get("tier", ""))
	return want != have and want in ends and have in ends

## The door's client options: a new player's client queues at the bottom rung (RoomList.hello_packets sends QUEUE)
static func door_options(profile: FrontProfile) -> Dictionary:
	return {"tier": LADDER[0]} if profile != null and profile.matches < NEW_MATCHES else {}

## Why a party cannot have this room ("" = it fits)
static func why_not(party: Dictionary, room: Dictionary) -> String:
	var pool := int(room.get("pool", NONE))
	if pool != NONE and pool != int(party.get("pool", InputPool.POINTER)):
		return "pool"
	if room.get("private", false):
		return "private"
	if veteran_gap(party, room):
		return "veteran"
	if float(room.get("ping_ms", 0.0)) >= PING_MAX_MS:
		return "ping"
	if side_for(int(party.get("size", 1)), room) < 0:
		return "seats"
	if float(room.get("left_s", 0.0)) < LEFT_MIN_S:
		return "time"
	if room.get("blowout", false):
		return "blowout"
	return ""

static func humans_in(room: Dictionary) -> int:
	var humans: Array = room.get("humans", [0, 0])
	return int(humans[0]) + int(humans[1])

## Rank key, smaller first: most humans, tier fit, ping, booted, oldest
static func _key(party: Dictionary, room: Dictionary) -> Array:
	var fit := tier_fit(party_tier(party), str(room.get("tier", "")))
	return [-humans_in(room), fit, float(room.get("ping_ms", 0.0)), 0 if room.get("ready", true) else 1, int(room.get("id", 0))]

static func _before(a: Array, b: Array) -> bool:
	for i in a.size():
		if a[i] != b[i]:
			return a[i] < b[i]
	return false

## The queue: a party and the open rooms -> {room: an id, OPEN_NEW or NONE; side; map; tier; why}
static func place(party: Dictionary, rooms: Array, can_open: bool = true) -> Dictionary:
	var size := clampi(int(party.get("size", 1)), 1, PARTY_MAX)
	party = party.merged({"size": size}, true)
	var best: Dictionary = {}
	for r: Dictionary in rooms:
		if why_not(party, r) == "" and (best.is_empty() or _before(_key(party, r), _key(party, best))):
			best = r
	if not best.is_empty():
		return {"room": int(best.id), "side": side_for(size, best), "map": str(best.get("map", "")), "tier": str(best.get("tier", "")), "why": "queue"}
	if can_open:
		return {"room": OPEN_NEW, "side": side_for(size, fresh(0, "", "")), "map": next_map(rooms), "tier": party_tier(party), "why": "new"}
	# at the cap: past the time and blowout rules, then a split party, then nobody
	for why: String in ["late", "split"]:
		for r: Dictionary in rooms:
			if why_not(party, r) in ["pool", "private", "veteran"] or (side_for(size, r) < 0 if why == "late" else _bot_seats(r) == 0):
				continue
			if best.is_empty() or _before(_key(party, r), _key(party, best)):
				best = r
		if not best.is_empty():
			var side := side_for(size, best) if why == "late" else _most_bots(best)
			return {"room": int(best.id), "side": side, "map": str(best.get("map", "")), "tier": str(best.get("tier", "")), "why": why}
	return {"room": NONE, "side": -1, "map": "", "tier": "", "why": "none"}

static func _bot_seats(room: Dictionary) -> int:
	var bots: Array = room.get("bots", [0, 0])
	return int(bots[0]) + int(bots[1])

static func _most_bots(room: Dictionary) -> int:
	var bots: Array = room.get("bots", [0, 0])
	return 0 if int(bots[0]) >= int(bots[1]) else 1

## B13 on the queue's view: `size` humans take bot seats on `side`, and as many bots leave, in one step
static func seat(room: Dictionary, side: int, size: int) -> Dictionary:
	var after := room.duplicate(true)
	if side < 0 or side > 1:
		return after
	var took := mini(size, int(after.bots[side]))
	after.bots[side] = int(after.bots[side]) - took
	after.humans[side] = int(after.humans[side]) + took
	return after

## The map a new room opens on: the one after the newest room's map in the rotation ("" = the server's own first map)
static func next_map(rooms: Array) -> String:
	var newest: Dictionary = {}
	for r: Dictionary in rooms:
		if str(r.get("map", "")) != "" and (newest.is_empty() or int(r.id) > int(newest.id)):
			newest = r
	if newest.is_empty():
		return ""
	return String(MapRegistry.next_id(StringName(str(newest.map))))

# ---- what a room says about itself ------------------------------------------------------------

## Seconds left in a conquest match: the side with fewer tickets at the bleed rate so far, or the nominal length while
## the rate cannot tell. A finished match: the next one starts in seconds, a whole match.
static func left_s(match_time: float, blue: int, red: int, start: int, over: bool) -> float:
	if over:
		return NOMINAL_S
	var low := mini(blue, red)
	var lost := start - low
	if match_time < PROJECT_AFTER_S or lost <= 0:
		return maxf(0.0, NOMINAL_S - match_time)
	return low * match_time / lost

static func blowout(blue: int, red: int, start: int) -> bool:
	return start > 0 and absi(blue - red) >= BLOWOUT_GAP * start

# ---- packets ---------------------------------------------------------------------------------

static func queue_packet(size: int, tier: String) -> PackedByteArray:
	var t := tier_index(tier)
	return PackedByteArray([QUEUE, clampi(size, 1, PARTY_MAX), t if t >= 0 else 255])

## Read after the type byte: {size, tier}
static func read_queue(buf: StreamPeerBuffer) -> Dictionary:
	var size := clampi(buf.get_u8(), 1, PARTY_MAX) if buf.get_available_bytes() > 0 else 1
	var t := buf.get_u8() if buf.get_available_bytes() > 0 else 255
	return {"size": size, "tier": str(tiers()[t]) if t < tiers().size() else ""}

static func ask_packet() -> PackedByteArray:
	return PackedByteArray([ASK])

static func info_packet(room: Dictionary) -> PackedByteArray:
	var buf := NetProtocol.writer()
	buf.put_u8(INFO)
	for key: String in ["map", "mode", "tier"]:
		NetProtocol.write_name(buf, str(room.get(key, "")))
	for key: String in ["humans", "bots"]:
		for side in 2:
			buf.put_u8(clampi(int(room[key][side]), 0, 255))
	buf.put_u16(clampi(int(room.get("left_s", 0.0)), 0, 65535))
	var flags := (INFO_BLOWOUT if room.get("blowout", false) else 0) | (INFO_ONE_SIDE if room.get("one_side", false) else 0)
	buf.put_u8(flags | (INFO_OVER if room.get("over", false) else 0))
	return buf.data_array

## Read after the type byte
static func read_info(buf: StreamPeerBuffer) -> Dictionary:
	var room := {}
	for key: String in ["map", "mode", "tier"]:
		room[key] = NetProtocol.read_name(buf)
	if buf.get_available_bytes() < 7:
		return {}
	room.humans = [buf.get_u8(), buf.get_u8()]
	room.bots = [buf.get_u8(), buf.get_u8()]
	room.left_s = float(buf.get_u16())
	var flags := buf.get_u8()
	room.blowout = flags & INFO_BLOWOUT != 0
	room.one_side = flags & INFO_ONE_SIDE != 0
	room.over = flags & INFO_OVER != 0
	return room
