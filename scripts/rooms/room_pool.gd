class_name RoomPool
extends Node
# The room's input pool on the match server (D21; packets, words and tiers in scripts/net/input_pool.gd). A child of
# NetServer, made the first time NetServer asks for it (RoomPool.of); NetServer calls it from two lines:
#   - a POOL packet (131), sent just before HELLO      -> on_pool()
#   - a HELLO, before the joiner is seated             -> admit(): false = refused with the reason and dropped
#
#   - The room takes the pool of its first human and keeps it while any human it admitted is still connected; an
#     empty room takes the next human's pool. A client that sends no POOL (an older build) is a pointer.
#   - A public joiner from the other pool is refused (REFUSED 130, the room's pool in the third byte), dropped at once
#     (never seated, not even by the next match) and hung up on half a second later (a close in the same write
#     loses the reason).
#   - A joiner whose PARTY_JOIN names a party in this room (an invite or party link) is admitted whatever its pool:
#     the host chose to play with them. A code that names no party here admits nobody past the pool.
#   - A touch room's bots play InputPool.TOUCH_ROOM_TIER; an empty or pointer room's the server's `difficulty=`.
#     Applied in this node's tick whenever the wanted tier or the match changes (bind_match sets the option's).
# Today one server process holds one room; many rooms a process is the next step of M7.

const NONE: int = -1
const HANG_UP_SECONDS: float = 0.5

## The room's pool: InputPool.POINTER, InputPool.TOUCH, or NONE while no admitted human is connected
var pool: int = NONE
## Joiners refused by pool (the tests and the report read it)
var refused: int = 0

var _server: NetServer = null
var _pool_of: Dictionary = {} # peer -> the pool its POOL packet named
var _in: Dictionary = {} # peer -> true: admitted (every human in the room was)
var _tier_key: String = "" # "<match id>:<tier>" applied last

## The server's pool book (made on first use)
static func of(server: NetServer) -> RoomPool:
	var book := server.get_node_or_null("RoomPool") as RoomPool
	if book == null:
		book = RoomPool.new()
		book.name = "RoomPool"
		book._server = server
		server.add_child(book)
	return book

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS # the game-over screen pauses the tree; people still come and go

# ---- NetServer's two hooks --------------------------------------------------------------------

func on_pool(c: NetServer.Client, buf: StreamPeerBuffer) -> void:
	_pool_of[c.peer] = InputPool.read_pool(buf)

## A HELLO: true when this joiner may take a seat; false after it was refused (and dropped)
func admit(c: NetServer.Client) -> bool:
	if _in.has(c.peer):
		return true
	_prune()
	var own: int = _pool_of.get(c.peer, InputPool.POINTER)
	if pool == NONE:
		pool = own
		_server._report({"event": "room_pool", "pool": InputPool.NAMES[pool]})
	elif own != pool and not _invited(c) and not private_room():
		_refuse(c, own)
		return false
	_in[c.peer] = true
	_apply_tier()
	return true

# ---- the book --------------------------------------------------------------------------------

func _physics_process(_delta: float) -> void:
	if _server == null:
		return
	_prune()
	_apply_tier()

## A private room (M7 step 4, the room host's MAKE): its code admits every pool, and its bots play the tier its host set
func private_room() -> bool:
	return str(_server.options.get("private", "")) == "1"

## Forget who left; the room with nobody left in it has no pool
func _prune() -> void:
	for peer: int in _pool_of.keys():
		if not _server.clients.has(peer):
			_pool_of.erase(peer)
	for peer: int in _in.keys():
		if not _server.clients.has(peer):
			_in.erase(peer)
	if _in.is_empty() and pool != NONE:
		pool = NONE
		_server._report({"event": "room_pool", "pool": "none"})

## The front door's book (scripts/front/front_server.gd) holds the code a joiner's PARTY_JOIN named; it admits past
## the pool when that party is in this room and has a seat left. Read by name: the book is feature front's
func _invited(c: NetServer.Client) -> bool:
	var book := _server.get_node_or_null("FrontServer")
	if book == null:
		return false
	var asked: Variant = book.get("_asked")
	var parties: Variant = book.get("parties")
	if not (asked is Dictionary and parties is Dictionary):
		return false
	var party: Variant = parties.get(asked.get(c.peer, ""))
	return party != null and party.members.size() < FrontNet.PARTY_MAX

func _refuse(c: NetServer.Client, own: int) -> void:
	refused += 1
	_server._report({"event": "refused_pool", "peer": c.peer, "pool": InputPool.NAMES[own], "room_pool": InputPool.NAMES[pool]})
	_server.transport.send(c.peer, InputPool.refusal(pool))
	_server.transport.poll_out()
	_server._drop(c.peer) # out of the client list: its packets are ignored, and the next match does not seat it
	get_tree().create_timer(HANG_UP_SECONDS, true).timeout.connect(_server.transport.kick.bind(c.peer))

## The tier the room's bots play: the touch tier in a touch room, else the server's option
func _apply_tier() -> void:
	var gm: GameManager = _server._gm
	if gm == null or not is_instance_valid(gm):
		return
	var tier: String = InputPool.TOUCH_ROOM_TIER if pool == InputPool.TOUCH and not private_room() else str(_server.options.get("difficulty", "normal"))
	var key := "%d:%s" % [_server.match_id, tier]
	if key == _tier_key:
		return
	_tier_key = key
	GameSettings.set_difficulty(tier)
	gm.apply_enemy_difficulty()
	_server._report({"event": "room_tier", "tier": GameSettings.difficulty, "match_id": _server.match_id})
