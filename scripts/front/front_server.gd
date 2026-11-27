class_name FrontServer
extends Node
# The match server's party book and the door's wake ping (GAME_DESIGN 11-12; packets in front_net.gd). A child of
# NetServer, made the first time NetServer asks for it (FrontServer.of); NetServer calls it from two lines:
#   - a packet type NetServer does not know          -> handle()
#   - the team a joiner is about to be seated on     -> team_for()
# Everything else it does in its own tick: who is in which party, and PARTY_INFO to each member when that changes.
#
#   - Every seated human is in a party: its own (it is the host) or the one its link named (PARTY_JOIN before HELLO).
#   - A party sits together: a member is seated on the side its party already plays (in a bot seat; the bot stops
#     in the same tick, NetServer._seat). The first member follows the queue's rule (the side with fewer humans).
#   - "All on one side" (PARTY_RULE) is the room's rule, set by a party host when every human in the room is in that
#     party (a stranger is never moved to a match against bots he did not ask for). While it is on, every human,
#     a newcomer too, is seated on the humans' side and the bots play the other.

class Party extends RefCounted:
	var code: String = ""
	var members: Array[int] = [] ## peers, the host first

var parties: Dictionary = {} # code -> Party
var one_side: bool = false
## The party whose host set "All on one side" ("" = none)
var rule_code: String = ""
## Door pings answered (the tests read it)
var pings: int = 0

var _server: NetServer = null
var _party_of: Dictionary = {} # peer -> code
var _asked: Dictionary = {} # peer -> the code its PARTY_JOIN named
var _not_found: Dictionary = {} # peer -> true: its code was unknown or the party full
var _refused: Dictionary = {} # peer -> true: its last rule was refused
var _sent: Dictionary = {} # peer -> the last PARTY_INFO bytes it got
var _waiting: Dictionary = {} # peer -> side: a friend whose party's side is full of humans (feature party); not seated
var _any_side: Dictionary = {} # peer -> true: it asked for a seat on either side (PARTY_RULE, RULE_ANY_SIDE)
var _rng := RandomNumberGenerator.new() # its own generator: the match's seeded one is never drawn from here

## The server's party book (made on first use)
## A party code a door founds (feature party, PLAY WITH A FRIEND): its own clock-seeded generator, never the match's
## seeded one. A seed must not repeat it, or a stranger could guess a friend's party.
static func founder_code() -> String:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	return FrontNet.make_code(rng)
static func of(server: NetServer) -> FrontServer:
	var book := server.get_node_or_null("FrontServer") as FrontServer
	if book == null:
		book = FrontServer.new()
		book.name = "FrontServer"
		book._server = server
		book._rng.randomize()
		book.one_side = str(server.options.get("one_side", "")) == "1" # a private room's option (M7 step 4, feature rooms3)
		server.add_child(book)
	return book

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS # the game-over screen pauses the tree; parties still change

# ---- NetServer's two hooks --------------------------------------------------------------------

func handle(c: NetServer.Client, kind: int, buf: StreamPeerBuffer) -> void:
	match kind:
		FrontNet.DOOR_PING:
			var code := FrontNet.clean_code(NetProtocol.read_name(buf))
			pings += 1
			_server._report({"event": "door_ping", "party": code})
			_server.transport.send(c.peer, FrontNet.door_info(_door_info(code)))
		FrontNet.PARTY_JOIN:
			var code := FrontNet.clean_code(NetProtocol.read_name(buf))
			if code != "":
				_asked[c.peer] = code
		FrontNet.PARTY_RULE:
			var rule := buf.get_u8()
			if rule & FrontNet.RULE_ANY_SIDE != 0:
				if _waiting.has(c.peer):
					_any_side[c.peer] = true # seated on the next tick, on the side that has a seat
			else:
				_set_rule(c, rule & FrontNet.RULE_ONE_SIDE != 0)

## The side a joiner takes: the humans' side under "All on one side", else its party's side, else `team`
func team_for(c: NetServer.Client, team: int) -> int:
	if one_side:
		var side := _side(parties.get(rule_code)) if rule_code != "" else 0 # the room option: every human plays blue
		if side >= 0:
			return side
	var code: String = _party_of.get(c.peer, _asked.get(c.peer, ""))
	var party: Party = parties.get(code)
	if party and (party.members.has(c.peer) or party.members.size() < FrontNet.PARTY_MAX):
		var side := _side(party, c.peer)
		if side >= 0:
			return side
	return team

## NetServer._seat's second hook (feature party): true when this joiner's party plays `team` and no bot is left there.
## The friend is then not seated: it waits (PARTY_INFO says so) and takes the first seat that opens on that side.
## It never lands on the other side unless it asks (RULE_ANY_SIDE).
func holds(c: NetServer.Client, team: int) -> bool:
	if one_side or _any_side.has(c.peer):
		return false
	var party: Party = parties.get(_party_of.get(c.peer, _asked.get(c.peer, "")))
	if party == null or party.members.has(c.peer) or party.members.size() >= FrontNet.PARTY_MAX or _side(party, c.peer) != team or _bot_seat(team):
		return false
	if not _waiting.has(c.peer):
		_server._report({"event": "party_wait", "peer": c.peer, "party": party.code, "side": team})
	_waiting[c.peer] = team
	return true

## True while a seat of `team` has no human in it
func _bot_seat(team: int) -> bool:
	var taken := {}
	for other: NetServer.Client in _server.clients.values():
		if other.seat >= 0:
			taken[other.seat] = true
	for i in _server.seats.size():
		if not taken.has(i) and is_instance_valid(_server.seats[i]) and int(_server.seats[i].team) == team:
			return true
	return false

# ---- the book --------------------------------------------------------------------------------

func _physics_process(_delta: float) -> void:
	if _server == null:
		return
	var changed := false
	for peer: int in _party_of.keys():
		if not _server.clients.has(peer):
			changed = true
			_leave(peer)
	for peer: int in _asked.keys():
		if not _server.clients.has(peer):
			_asked.erase(peer)
	for peer: int in _waiting.keys(): # feature party: a seat opened on the party's side, or the friend asked for either side
		var waiter: NetServer.Client = _server.clients.get(peer)
		if waiter == null or waiter.seat >= 0:
			_waiting.erase(peer)
			_any_side.erase(peer)
			_sent.erase(peer)
		elif _any_side.has(peer) or _bot_seat(int(_waiting[peer])) or not parties.has(_asked.get(peer, "")):
			_waiting.erase(peer)
			_server._seat(waiter) # holds() asks again: it waits on if the seat went to someone else this tick
			if waiter.seat >= 0:
				_any_side.erase(peer)
	for c: NetServer.Client in _server.clients.values():
		if c.seat >= 0 and not _party_of.has(c.peer):
			changed = true
			_join(c)
	if changed or true:
		_send_infos()
	_send_waiting()

func _join(c: NetServer.Client) -> void:
	var code: String = _asked.get(c.peer, "")
	_asked.erase(c.peer)
	var party: Party = parties.get(code)
	if party == null and code != "":
		# feature party: a link's code is a meeting point. Whoever comes first founds its party (the host who tapped for a
		# link, or a friend who beat the host into the room after a fallback); the others land on that side.
		party = Party.new()
		party.code = code
		parties[code] = party
	elif party == null or party.members.size() >= FrontNet.PARTY_MAX:
		if code != "":
			_not_found[c.peer] = true # the party is full: on your own
		party = Party.new()
		party.code = _new_code()
		parties[party.code] = party
	party.members.append(c.peer)
	_party_of[c.peer] = party.code

func _leave(peer: int) -> void:
	var code: String = _party_of[peer]
	_party_of.erase(peer)
	for book: Dictionary in [_not_found, _refused, _sent]:
		book.erase(peer)
	var party: Party = parties.get(code)
	if party == null:
		return
	party.members.erase(peer) # the next member is the host now
	if party.members.is_empty():
		parties.erase(code)
		if code == rule_code:
			one_side = false
			rule_code = ""

func _set_rule(c: NetServer.Client, on: bool) -> void:
	var party: Party = parties.get(_party_of.get(c.peer, ""))
	if party == null or party.members[0] != c.peer:
		return # only a host
	_refused.erase(c.peer)
	if not on:
		if rule_code == party.code:
			one_side = false
			rule_code = ""
		return
	for other: NetServer.Client in _server.clients.values():
		if other.seat >= 0 and not party.members.has(other.peer):
			_refused[c.peer] = true
			_server._report({"event": "one_side_refused", "party": party.code})
			return
	one_side = true
	rule_code = party.code
	_server._report({"event": "one_side", "party": party.code, "side": _side(party)})

## The team a party's seated members play (the earliest member first), -1 when none is seated
func _side(party: Party, except_peer: int = -1) -> int:
	if party == null:
		return -1
	for peer in party.members:
		var c: NetServer.Client = _server.clients.get(peer)
		if peer != except_peer and c and c.seat >= 0 and c.seat < _server.seats.size() and is_instance_valid(_server.seats[c.seat]):
			return int(_server.seats[c.seat].team)
	return -1

func _send_infos() -> void:
	for party: Party in parties.values():
		var names: Array = party.members.map(func(peer: int) -> String: return (_server.clients[peer] as NetServer.Client).player_name if _server.clients.has(peer) else "")
		var side := _side(party)
		for peer in party.members:
			var bits := 0
			bits |= FrontNet.INFO_HOST if peer == party.members[0] else 0
			bits |= FrontNet.INFO_ONE_SIDE if one_side else 0
			bits |= FrontNet.INFO_NOT_FOUND if _not_found.has(peer) else 0
			bits |= FrontNet.INFO_RULE_REFUSED if _refused.has(peer) else 0
			var bytes := FrontNet.party_info(party.code, bits, side if side >= 0 else FrontNet.NO_SIDE, names)
			if _sent.get(peer, PackedByteArray()) != bytes:
				_sent[peer] = bytes
				_server.transport.send(peer, bytes)

## A friend who waits: its party's code, side and names, with INFO_WAITING (it is in no party until it is seated)
func _send_waiting() -> void:
	for peer: int in _waiting:
		var party: Party = parties.get(_asked.get(peer, ""))
		if party == null:
			continue
		var names: Array = party.members.map(func(p: int) -> String: return (_server.clients[p] as NetServer.Client).player_name if _server.clients.has(p) else "")
		var bytes := FrontNet.party_info(party.code, FrontNet.INFO_WAITING, int(_waiting[peer]), names)
		if _sent.get(peer, PackedByteArray()) != bytes:
			_sent[peer] = bytes
			_server.transport.send(peer, bytes)

func _door_info(code: String) -> Dictionary:
	var humans := _server.clients.values().filter(func(c: NetServer.Client) -> bool: return c.seat >= 0).size()
	var info := {"humans": humans, "map": String(MapRegistry.active().id), "one_side": one_side}
	var party: Party = parties.get(code)
	if party:
		var host: NetServer.Client = _server.clients.get(party.members[0])
		info.merge({"found": true, "host": host.player_name if host else "", "members": party.members.size(), "side": maxi(_side(party), 0) if _side(party) >= 0 else FrontNet.NO_SIDE})
	return info

func _new_code() -> String:
	var code := FrontNet.make_code(_rng)
	while parties.has(code):
		code = FrontNet.make_code(_rng)
	return code
