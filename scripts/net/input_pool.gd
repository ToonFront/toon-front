class_name InputPool
extends RefCounted
# D21 (2026-11-23): "touch only plays against touch for now". A touch-assist duel sim (feature touch) had touch
# win at most 0.15 against a mouse, so a room plays in one input pool: the pool of its first human (RoomPool, on the
# server). A public joiner from the other pool is refused with a reason and plays the bots offline; an invite or a
# party link is admitted whatever its pool (the host's choice). An empty room takes the next human's pool.
#
#   client -> server   POOL      [131][pool]           just before HELLO (after PARTY_JOIN): my input pool
#   server -> client   REFUSED   [3][130][room pool]   a public joiner from the other pool. The third byte, a removal's
#                                                      scope for the safety reasons, names the room's pool here
#
# Network ids: feature rooms' block 130-139 (130 a REFUSED reason, 131 a message). A server of an older build ignores
# POOL (its packet switch has no arm for it) and plays as before; a client of an older build sends none and is a
# pointer. Nothing here names a scene-heavy class: NetClient, Moderation and the door call in, never the reverse.

const POINTER: int = 0
const TOUCH: int = 1
const NAMES: Array[String] = ["pointer", "touch"]

const REFUSED_POOL: int = 130
const POOL: int = 131

## The bot tier of a touch room (a key of GameSettings.DIFFICULTY_PATHS). Set from feature touch-7's duel data (touch.tres sits between Normal and Hard).
## A pointer room plays the server's own `difficulty=` option.
const TOUCH_ROOM_TIER: String = "touch" # feature touch-7: data/bots/touch.tres, both duel distances 35-50 % (D21)

## The refusal stays on the door at least this long before the offline match starts: 16 words at about 4 a second,
## a 10-15-year-old's silent reading pace (the door's own 5 s fallback is the usual, longer, bound)
const NOTICE_READ_MS: float = 4000.0

# ---- which pool this client is in --------------------------------------------------------------

## This device's pool: a phone or tablet (an Android or iOS browser, a native mobile build) plays on touch; a desktop
## or a Chromebook (a trackpad or a mouse, even with a touch screen) plays with a pointer
static func local_pool() -> int:
	return pool_for_device(DeviceClass.read_device())

## Pure: what DeviceClass.read_device() says -> a pool (the unit test feeds it user agents)
static func pool_for_device(info: Dictionary) -> int:
	var kind := DeviceClass.classify(info)
	return TOUCH if kind == DeviceClass.Kind.ANDROID or kind == DeviceClass.Kind.IOS else POINTER

## The `pool=` option (touch | pointer | mouse) wins over the device: tests, and a player who plays a phone with a mouse
static func of_options(options: Dictionary) -> int:
	match str(options.get("pool", "")).to_lower():
		"touch":
			return TOUCH
		"pointer", "mouse":
			return POINTER
	return local_pool()

# ---- packets ---------------------------------------------------------------------------------

static func pool_packet(pool: int) -> PackedByteArray:
	return PackedByteArray([POOL, clampi(pool, POINTER, TOUCH)])

## Read after the type byte; an unknown value is a pointer
static func read_pool(buf: StreamPeerBuffer) -> int:
	var pool := buf.get_u8() if buf.get_available_bytes() > 0 else POINTER
	return pool if pool == TOUCH else POINTER

static func refusal(room_pool: int) -> PackedByteArray:
	return PackedByteArray([NetProtocol.REFUSED, REFUSED_POOL, clampi(room_pool, POINTER, TOUCH)])

## What a refused joiner reads (its own pool is the other one)
static func refusal_text(room_pool: int) -> String:
	if room_pool == TOUCH:
		return "This room is playing on touch screens. You are on a mouse, so you play the bots now."
	return "This room is playing with a mouse. You are on touch, so you play the bots now."

# ---- the client's two hooks ------------------------------------------------------------------

## NetClient, just before HELLO: my pool (client: a NetClient; duck-typed, see the header)
static func before_hello(client: Node) -> void:
	client.transport.send(NetTransport.SERVER_PEER, pool_packet(of_options(client.options)))

## The front door, while PLAY waits for a seat: true while a refusal by pool (or a full server: feature rooms5, the queue's
## cap) keeps the reason on `label`. It holds
## until the door's own fallback time is over (`timed_out`) and the reason has been up NOTICE_READ_MS; then the door's
## fallback starts the offline match.
static func door_holds(client: Node, label: Label, timed_out: bool) -> bool:
	var reason = client.get("refusal")
	if reason != REFUSED_POOL and reason != NetProtocol.REFUSED_FULL:
		return false
	var now := NetTransport.now_ms()
	if not client.has_meta("pool_notice_ms"):
		client.set_meta("pool_notice_ms", now)
		label.text = refusal_text(TOUCH - of_options(client.options)) if reason == REFUSED_POOL else Moderation.refusal_text(reason) # the room plays the other pool
	return not timed_out or now - float(client.get_meta("pool_notice_ms")) < NOTICE_READ_MS
