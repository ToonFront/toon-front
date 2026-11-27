class_name CharmNet
extends RefCounted
# The shout on the wire (feature charm, ids 160-169; GAME_DESIGN 4 "one ritual, one button").
# client -> server: SHOUT (one byte, no body). The server runs ShoutRules (one set a match, its own seed) and sends
# the shouter's crew, and only that crew, the events below through each client's reliable event list:
#   EV_SHOUT 161  id u16, shouter seat u8, answer u8 (0 opened a call, 1 answered one)
#   EV_CHANT 162  id u16, the three voices' seats u8 x3, where the call was opened (NetProtocol.put_pos)
# A shout the rules drop (the 3 s rate limit, or a bot with no call to answer) makes no event. Bot mates answer on
# their own, from server_tick. The client shows them through the Shouts node (scripts/charm/shouts.gd), which applies
# the player's own switch and mutes.

const SHOUT: int = 160
const EV_SHOUT: int = 161
const EV_CHANT: int = 162
const RULES_META := &"charm_shout_rules"
const SEED: int = 20261123

static func shout_packet() -> PackedByteArray:
	return PackedByteArray([SHOUT])

## Writes the body of a shout event (its type is written); false = not one of ours
static func put_event(buf: StreamPeerBuffer, e: Dictionary) -> bool:
	match int(e.type):
		EV_SHOUT:
			buf.put_u16(int(e.id) & 0xFFFF)
			buf.put_u8(int(e.shouter))
			buf.put_u8(1 if e.answer else 0)
		EV_CHANT:
			buf.put_u16(int(e.id) & 0xFFFF)
			var voices: Array = e.voices
			for i in ShoutRules.CHANT_VOICES:
				buf.put_u8(int(voices[i]) if i < voices.size() else 255)
			NetProtocol.put_pos(buf, e.at)
		_:
			return false
	return true

## Reads the body of a shout event into `e` (which holds its type); false = not one of ours
static func get_event(buf: StreamPeerBuffer, e: Dictionary) -> bool:
	match int(e.type):
		EV_SHOUT:
			e["id"] = buf.get_u16()
			e["shouter"] = buf.get_u8()
			e["answer"] = buf.get_u8() != 0
		EV_CHANT:
			e["id"] = buf.get_u16()
			var voices: Array = []
			for i in ShoutRules.CHANT_VOICES:
				voices.append(buf.get_u8())
			e["voices"] = voices
			e["at"] = NetProtocol.get_pos(buf)
		_:
			return false
	return true

## The server's rules for this match (new when a new match is bound)
static func rules_of(server: NetServer) -> ShoutRules:
	var rules := server.get_meta(RULES_META) as ShoutRules if server.has_meta(RULES_META) else null
	if rules == null or rules.match_id != server.match_id:
		rules = ShoutRules.new(SEED + server.match_id)
		rules.match_id = server.match_id
		server.set_meta(RULES_META, rules)
	return rules

## A seated, living player shouted
static func on_shout(server: NetServer, c: NetServer.Client) -> void:
	if c.seat < 0 or c.seat >= server.seats.size():
		return
	var unit: BaseCharacter = server.seats[c.seat]
	if not is_instance_valid(unit) or unit.health_component.is_dead:
		return
	var rules := rules_of(server)
	var now := _now(server)
	var team := int(unit.team)
	var r := rules.shout(c.seat, team, unit.global_position, now)
	if _send(server, r, c.seat, team) and r.kind == ShoutRules.Kind.OPEN:
		var bots: Array = []
		for i in server.seats.size():
			var bot: BaseCharacter = server.seats[i]
			if server._client_of(i) == null and is_instance_valid(bot) and not bot.health_component.is_dead:
				bots.append([i, int(bot.team), bot.global_position])
		rules.roll_bots(r, team, bots, now)

## Each tick (one line in NetServer._physics_process): the bot answers that came due
static func server_tick(server: NetServer) -> void:
	if not server.has_meta(RULES_META):
		return
	var rules := rules_of(server)
	if rules.pending_bots() == 0:
		return
	var now := _now(server)
	for due: Array in rules.due_bots(now):
		var seat := int(due[0])
		var bot: BaseCharacter = server.seats[seat] if seat < server.seats.size() else null
		if not is_instance_valid(bot) or bot.health_component.is_dead or server._client_of(seat) != null:
			continue # gone, beaten, or a player took the body since
		_send(server, rules.shout(seat, int(due[1]), bot.global_position, now, false), seat, int(due[1]))

## The client's side: a shout event from a snapshot (each one once)
static func on_event(client: NetClient, e: Dictionary) -> void:
	if client._seen(e.id):
		return
	var shouts := client.get_tree().get_first_node_in_group(Shouts.GROUP) as Shouts
	if shouts:
		shouts.show_event(e, client.units)

static func _now(server: NetServer) -> float:
	return float(server.tick) / NetServer.TICK_RATE

## The events of one shout to the shouter's crew; false = the rules dropped it
static func _send(server: NetServer, r: Dictionary, seat: int, team: int) -> bool:
	if r.kind == ShoutRules.Kind.DROPPED:
		return false
	var events: Array = []
	server._event_id += 1
	events.append({"type": EV_SHOUT, "id": server._event_id, "shouter": seat, "answer": r.kind == ShoutRules.Kind.ANSWER})
	if r.chant:
		server._event_id += 1
		events.append({"type": EV_CHANT, "id": server._event_id, "voices": (r.voices as Array).slice(0, ShoutRules.CHANT_VOICES), "at": r.at})
	var until := server.tick + NetServer.RELIABLE_SNAPS * NetServer.SNAP_EVERY
	for other: NetServer.Client in server.clients.values():
		if other.seat < 0 or other.seat >= server.seats.size() or not is_instance_valid(server.seats[other.seat]):
			continue
		if int(server.seats[other.seat].team) != team:
			continue
		for e: Dictionary in events:
			other.events.append([until, e])
	return true
