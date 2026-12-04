class_name PerkNet
extends Node
# Team levels online (NET.md's protocol, the perks lane's id block 60-69). The match server keeps the one TeamLevels
# that counts; each client keeps a copy (TeamLevels.mirror) for the crew bar, the pick cards and its own unit's reload.
#   EV_TEAM_LEVELS (60, a snapshot event): both crews' XP, levels and offer time left, then per seat (NetServer.seats
#     order, the snapshot's unit id) its two choices and its open offer's general card. A state, not a change: sent
#     when it changes and once a second, in RELIABLE_SNAPS snapshots each time, so a lost snapshot or a client that
#     joins late costs nothing, and a replay holds every unit's perks.
#   PERK_PICK (61, client -> server): the tap on card 0 or 1. The server takes it for the sender's OWN seat's unit
#     when that unit has an open offer (lane perkpick: each player picks for itself); no tap, the timeout picks.
# A unit's pick waits for a human when a seated client plays it.

const EV_TEAM_LEVELS: int = 60
const PERK_PICK: int = 61
const NONE: int = 255
## A seat's choice byte for "the card of my own role" (UnitPerks.ROLE)
const ROLE_BYTE: int = 254
## Seats a state event carries at most (the match's units)
const MAX_SEATS: int = 32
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
		levels.human_on_unit = func(unit: BaseCharacter) -> bool: return seated(server, unit)
		var sender := PerkNet.new()
		sender.name = "PerkNet"
		sender._levels = levels
		sender._server = server
		levels.add_child(sender)
	elif client and levels.mirror:
		levels.send_pick = func(card: int) -> void: client.transport.send(NetTransport.SERVER_PEER, pick_packet(card))

## True when a client sits on `unit` (a human plays it)
static func seated(server: NetServer, unit: BaseCharacter) -> bool:
	for c: NetServer.Client in server.clients.values():
		if c.seat >= 0 and c.seat < server.seats.size() and server.seats[c.seat] == unit:
			return true
	return false

# ---- the server's sender -----------------------------------------------------------------------

func _physics_process(_delta: float) -> void:
	if _server == null or not is_instance_valid(_server) or not is_instance_valid(_levels):
		return
	var e := state_event(_levels, _server.seats)
	var t: int = _server.tick
	var same := e.duplicate()
	same.erase("left") # the clock alone runs down every tick: it rides along, it does not trigger a send
	if same != _last_sent or t - _last_tick >= STATE_EVERY_TICKS:
		_last_sent = same
		_last_tick = t
		_server._shared_events.append([t + NetServer.RELIABLE_SNAPS * NetServer.SNAP_EVERY, e])

## The byte of one choice: a general card's table index, ROLE_BYTE, or NONE
static func choice_byte(choice: Variant) -> int:
	if choice == null:
		return NONE
	if choice == UnitPerks.ROLE:
		return ROLE_BYTE
	var perk := PerkTable.by_id(choice)
	return PerkTable.index_of(perk) if perk else NONE

## The choice of a byte (the inverse of choice_byte): a card id, UnitPerks.ROLE, or null
static func byte_choice(b: int) -> Variant:
	if b == ROLE_BYTE:
		return UnitPerks.ROLE
	if b < PerkTable.table().perks.size():
		return PerkTable.table().perks[b].id
	return null

## The state event of a TeamLevels, as the server sends it; `seats` = the units in seat order
static func state_event(levels: TeamLevels, seats: Array) -> Dictionary:
	var e := {"type": EV_TEAM_LEVELS, "xp": [], "level": [], "left": [], "seats": []}
	for team in 2:
		e.xp.append(snappedf(levels.total_xp(team), 0.1))
		e.level.append(levels.level[team])
		e.left.append(snappedf(maxf(0.0, levels.offer_deadline[team] - levels._match.match_time), 0.1) if levels.team_open(team) else 0.0)
	for unit in seats.slice(0, MAX_SEATS):
		var by_tier := UnitPerks.choices(unit) if is_instance_valid(unit) else {}
		var open: PerkDef = levels.unit_offer.get(unit, null)
		e.seats.append([choice_byte(by_tier.get(2)), choice_byte(by_tier.get(3)), PerkTable.index_of(open) if open else NONE])
	return e

# ---- bytes (NetProtocol hands over the events it does not know) --------------------------------

## Writes the body of a perks event after its type byte; false = not one of ours
static func put_event(buf: StreamPeerBuffer, e: Dictionary) -> bool:
	if e.type != EV_TEAM_LEVELS:
		return false
	for team in 2:
		buf.put_u16(clampi(roundi(float(e.xp[team]) * 10.0), 0, 0xFFFF))
		buf.put_u8(int(e.level[team]))
		buf.put_u8(clampi(roundi(float(e.left[team]) * 10.0), 0, 255))
	var seats: Array = e.seats.slice(0, MAX_SEATS)
	buf.put_u8(seats.size())
	for row: Array in seats:
		for b in row:
			buf.put_u8(int(b))
	return true

## Reads the body of a perks event into `e` (which holds its type); false = not one of ours
static func get_event(buf: StreamPeerBuffer, e: Dictionary) -> bool:
	if e.type != EV_TEAM_LEVELS:
		return false
	for key in ["xp", "level", "left", "seats"]:
		e[key] = []
	for team in 2:
		e.xp.append(buf.get_u16() / 10.0)
		e.level.append(clampi(buf.get_u8(), 1, TeamLevels.MAX_LEVEL))
		e.left.append(buf.get_u8() / 10.0)
	var n := mini(buf.get_u8(), MAX_SEATS)
	for i in n:
		e.seats.append([buf.get_u8(), buf.get_u8(), buf.get_u8()])
	return true

static func pick_packet(card: int) -> PackedByteArray:
	var buf := NetProtocol.writer()
	buf.put_u8(PERK_PICK)
	buf.put_u8(clampi(card, 0, 255))
	return buf.data_array

## The server got a PERK_PICK from a seated client: its own unit's pick, when that unit has an open offer
static func on_pick(server: NetServer, seat: int, buf: StreamPeerBuffer) -> bool:
	if seat < 0 or seat >= server.seats.size() or buf.get_available_bytes() < 1 or server._main == null:
		return false
	var levels := server._main.get_node_or_null("TeamLevels") as TeamLevels
	if levels == null or not is_instance_valid(server.seats[seat]):
		return false
	return levels.pick_card(server.seats[seat], buf.get_u8())

## A client got the state: its copy takes it
static func on_state(client: NetClient, e: Dictionary) -> void:
	var levels := client.main.get_node_or_null("TeamLevels") as TeamLevels if client.main else null
	if levels and levels.mirror:
		levels.apply_state(e, client.units)
