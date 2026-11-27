class_name RoomInfo
extends Node
# What a room says about itself to the room host (M7 step 3, feature rooms3). A child of NetServer, made the first time
# NetServer asks for it (RoomInfo.of); NetServer calls it from one line: an ASK (133) -> on_ask(), which answers INFO
# (134, RoomQueue.info_packet): the map, the mode, the bots' tier, humans and bots a side, the seconds left (the
# tickets' bleed projection), the blowout and "All on one side" flags, and whether the match is over.
# The room host asks once a second over its own status socket (a connection with no HELLO: never seated, no pool).
# Between two matches (no GameManager) it answers its last answer again, marked over.

var _server: NetServer = null
var _last: Dictionary = {}
var _askers: Dictionary = {} # peer -> true: the host's status sockets so far

## The server's status answer (made on first use)
static func of(server: NetServer) -> RoomInfo:
	var book := server.get_node_or_null("RoomInfo") as RoomInfo
	if book == null:
		book = RoomInfo.new()
		book.name = "RoomInfo"
		book._server = server
		server.add_child(book)
	return book

func on_ask(c: NetServer.Client) -> void:
	if not _askers.has(c.peer): # a report row, so a count of the room's players can leave the host's socket out
		for gone: int in _askers.keys().filter(func(p: int) -> bool: return not _server.clients.has(p)):
			_askers.erase(gone) # feature leaks: one key per reconnect of the host's socket, for the room's life
		_askers[c.peer] = true
		_server._report({"event": "status_peer", "peer": c.peer})
	_server.transport.send(c.peer, RoomQueue.info_packet(now()))

## The room as the queue sees it (without id, pool and ping: the host keeps those)
func now() -> Dictionary:
	var gm: GameManager = _server._gm
	if gm == null or not is_instance_valid(gm):
		var held := _last.duplicate(true) if not _last.is_empty() else RoomQueue.fresh(0, String(MapRegistry.active().id), GameSettings.difficulty)
		held.over = true
		return held
	var units := [0, 0]
	for unit: BaseCharacter in _server.seats:
		if is_instance_valid(unit) and int(unit.team) in [0, 1]:
			units[int(unit.team)] += 1
	var humans := [0, 0]
	for other: NetServer.Client in _server.clients.values():
		if other.seat >= 0 and other.seat < _server.seats.size() and is_instance_valid(_server.seats[other.seat]):
			humans[int(_server.seats[other.seat].team)] += 1
	var start := gm.starting_tickets
	_last = {"map": String(MapRegistry.active().id), "mode": String(MatchModes.active_id()), "tier": GameSettings.difficulty,
		"humans": humans, "bots": [maxi(0, units[0] - humans[0]), maxi(0, units[1] - humans[1])],
		"left_s": RoomQueue.left_s(gm.match_time, gm.blue_tickets, gm.red_tickets, start, gm.is_game_over),
		"blowout": RoomQueue.blowout(gm.blue_tickets, gm.red_tickets, start), "one_side": FrontServer.of(_server).one_side,
		"over": gm.is_game_over}
	return _last
