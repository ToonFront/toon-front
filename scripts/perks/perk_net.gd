class_name PerkNet
extends Node
# Team levels online (NET.md's protocol, the perks lane's id block 60-69). The match server keeps the one TeamLevels
# that counts; each client keeps a copy (TeamLevels.mirror) for the crew bar, the pick cards and its own unit's reload.
#   EV_TEAM_LEVELS (60, a snapshot event): both crews' XP, levels, picks and open offers with their time left. A state,
#     not a change: sent when it changes and once a second, in RELIABLE_SNAPS snapshots each time, so a lost snapshot
#     or a client that joins late costs nothing.
#   PERK_PICK (61, client -> server): the tap on card 0 or 1. The server takes it for the sender's seat's crew when
#     that crew has an open offer; the first tap wins, and with no tap the timeout picks as offline.
# A team's pick waits for a human when a seated client plays on it.

const EV_TEAM_LEVELS: int = 60
const PERK_PICK: int = 61
const NONE: int = 255
## The state goes out at least this often (server ticks)
const STATE_EVERY_TICKS: int = 60

var _levels: TeamLevels = null
var _server: NetServer = null
var _last_sent: Dictionary = {}
var _last_tick: int = -1000000

## The ids this file owns (the protocol's other users must stay out of 60-69)
static func ids() -> Array[int]:
	return [EV_TEAM_LEVELS, PERK_PICK]

## Wires the match's TeamLevels to the net node of this process (called deferred by TeamLevels.attach)
static func bind(main: Node, levels: TeamLevels) -> void:
	if not is_instance_valid(levels):
		return
	var tree := main.get_tree()
	var server := tree.root.get_node_or_null("NetServer") as NetServer
	var client := tree.root.get_node_or_null("NetClient") as NetClient
	if server and levels._match.net_role == GameManager.NetRole.SERVER:
		levels.human_on_team = func(team: int) -> bool: return humans_on(server, team) > 0
		var sender := PerkNet.new()
		sender.name = "PerkNet"
		sender._levels = levels
		sender._server = server
		levels.add_child(sender)
	elif client and levels.mirror:
		levels.send_pick = func(card: int) -> void: client.transport.send(NetTransport.SERVER_PEER, pick_packet(card))

static func humans_on(server: NetServer, team: int) -> int:
	var n := 0
	for c: NetServer.Client in server.clients.values():
		if c.seat >= 0 and c.seat < server.seats.size() and is_instance_valid(server.seats[c.seat]) and server.seats[c.seat].team == team:
			n += 1
	return n

# ---- the server's sender -----------------------------------------------------------------------

func _physics_process(_delta: float) -> void:
	if _server == null or not is_instance_valid(_server) or not is_instance_valid(_levels):
		return
	var e := state_event(_levels)
	var t: int = _server.tick
	var same := e.duplicate()
	same.erase("left") # the clock alone runs down every tick: it rides along, it does not trigger a send
	if same != _last_sent or t - _last_tick >= STATE_EVERY_TICKS:
		_last_sent = same
		_last_tick = t
		_server._shared_events.append([t + NetServer.RELIABLE_SNAPS * NetServer.SNAP_EVERY, e])

## The state event of a TeamLevels, as the server sends it
static func state_event(levels: TeamLevels) -> Dictionary:
	var e := {"type": EV_TEAM_LEVELS, "xp": [], "level": [], "picks": [], "offer": [], "left": []}
	for team in 2:
		e.xp.append(snappedf(levels.total_xp(team), 0.1))
		e.level.append(levels.level[team])
		e.picks.append(levels.picks[team].map(func(p: PerkDef) -> int: return PerkTable.index_of(p)))
		e.offer.append(levels.offer[team].map(func(p: PerkDef) -> int: return PerkTable.index_of(p)))
		e.left.append(snappedf(maxf(0.0, levels.offer_deadline[team] - levels._match.match_time), 0.1) if not levels.offer[team].is_empty() else 0.0)
	return e

# ---- bytes (NetProtocol hands over the events it does not know) --------------------------------

## Writes the body of a perks event after its type byte; false = not one of ours
static func put_event(buf: StreamPeerBuffer, e: Dictionary) -> bool:
	if e.type != EV_TEAM_LEVELS:
		return false
	for team in 2:
		buf.put_u16(clampi(roundi(float(e.xp[team]) * 10.0), 0, 0xFFFF))
		buf.put_u8(int(e.level[team]))
		for list: Array in [e.picks[team], e.offer[team]]:
			for i in 2:
				buf.put_u8(int(list[i]) if i < list.size() else NONE)
		buf.put_u8(clampi(roundi(float(e.left[team]) * 10.0), 0, 255))
	return true

## Reads the body of a perks event into `e` (which holds its type); false = not one of ours
static func get_event(buf: StreamPeerBuffer, e: Dictionary) -> bool:
	if e.type != EV_TEAM_LEVELS:
		return false
	for key in ["xp", "level", "picks", "offer", "left"]:
		e[key] = []
	var count := PerkTable.table().perks.size()
	for team in 2:
		e.xp.append(buf.get_u16() / 10.0)
		e.level.append(clampi(buf.get_u8(), 1, TeamLevels.MAX_LEVEL))
		for key in ["picks", "offer"]:
			var list: Array = []
			for i in 2:
				var idx := buf.get_u8()
				if idx < count:
					list.append(idx)
			e[key].append(list)
		e.left.append(buf.get_u8() / 10.0)
	return true

static func pick_packet(card: int) -> PackedByteArray:
	var buf := NetProtocol.writer()
	buf.put_u8(PERK_PICK)
	buf.put_u8(clampi(card, 0, 255))
	return buf.data_array

## The server got a PERK_PICK from a seated client: that crew's pick, when it has an open offer
static func on_pick(server: NetServer, seat: int, buf: StreamPeerBuffer) -> bool:
	if seat < 0 or seat >= server.seats.size() or buf.get_available_bytes() < 1 or server._main == null:
		return false
	var levels := server._main.get_node_or_null("TeamLevels") as TeamLevels
	if levels == null or not is_instance_valid(server.seats[seat]):
		return false
	return levels.pick_card(server.seats[seat].team, buf.get_u8())

## A client got the state: its copy takes it
static func on_state(client: NetClient, e: Dictionary) -> void:
	var levels := client.main.get_node_or_null("TeamLevels") as TeamLevels if client.main else null
	if levels and levels.mirror:
		levels.apply_state(e)
