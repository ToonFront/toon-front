extends "res://tests/lib/test_case.gd"
# Merge wave 1 (2026-11-25): the three leaks feature leaks found in lanes slapstick, ownview2 and party, fixed after their
# merge (feature leaks' HANDOFF, "Ready fixes for other lanes"). Each check drives the real code path well past one match
# and asserts the container stays bounded or the objects are freed. Each one failed on integrate 89c2a69 (the merged
# wave, before the fixes) and prints what it drove, so a PASS shows its subject ran.
#   kill_gags: KillGags._rims kept one team-rim copy per source material id, and the own unit's materials are per-match
#     copies (OwnView), so one more entry every match
#   own_view: an own-view outline copy (the prop's, the gun's) and its source held each other in their metas
#   room_parties: RoomHost.Room.parties kept every party code it ever saw for the room's whole life; a code expires
#     only when no member of its party is seated in the room and it was not seen for 30 min (2026-11-26)

const ROOM_HOST := preload("res://scripts/rooms/room_host.gd")

## A room's local socket that hands over a fixed list of packets and is otherwise closed
class FakeUp extends NetTransport:
	var packets: Array = []
	func poll() -> void:
		pass
	func receive() -> Array:
		var out := packets
		packets = []
		return out

func run() -> void:
	timeout_sec = 120.0
	_kill_gags()
	_room_parties()
	await boot(3)
	await _own_view()

func _kill_gags() -> void:
	var before := KillGags._rims.size()
	var drove := 0
	for i in 50:
		var mat := ShaderMaterial.new()
		mat.shader = ToonKit.TOON_SHADER
		if KillGags.rimmed(mat, i % 2) != mat:
			drove += 1
	var last := ShaderMaterial.new()
	last.shader = ToonKit.TOON_SHADER
	KillGags.rimmed(last, 0) # one more miss after the 50 sources are gone
	var grown := KillGags._rims.size() - before
	check("kill_gags: 50 freed source materials leave _rims bounded", drove == 50 and grown <= 2,
		"rimmed copies made %d of 50; _rims grew by %d (bar <= 2; base: 51)" % [drove, grown])

func _room_parties() -> void:
	var host: Node = ROOM_HOST.new()
	var room = ROOM_HOST.Room.new()
	room.ready = true
	var now := 0.0
	for i in 500: # abandoned parties: nobody of them is seated in the room
		_party_info(host, room, 100 + i, _code(i), now)
		now += 31.0 * 60.0 * 1000.0 # a fake clock: each party 31 minutes after the last
	var size: int = room.parties.size()
	var last_seen: bool = room.parties.has(_code(499))
	check("room_parties: 500 abandoned codes 31 min apart leave Room.parties small", size <= 2 and last_seen,
		"%d codes kept after 500 (bar <= 2; base: 500); the newest is kept: %s" % [size, last_seen])
	# main's ruling (2026-11-26): a party with a member seated in the room never expires
	room = ROOM_HOST.Room.new()
	room.ready = true
	room.members[1] = true # the party's member is seated and stays
	_party_info(host, room, 1, _code(1), 0.0)
	room.members[2] = true
	_party_info(host, room, 2, _code(2), 0.0) # a second party, seated until it leaves
	room.members.erase(2) # it leaves; its code was last seen at 0
	room.members[3] = true
	_party_info(host, room, 3, _code(3), 40.0 * 60.0 * 1000.0) # 40 min on: another party's info prunes
	var seated_kept: bool = room.parties.has(_code(1))
	var left_dropped: bool = not room.parties.has(_code(2))
	host.free()
	check("room_parties: a room up 40 min keeps the code of a party with a seated member", seated_kept,
		"codes now %s (want %s kept)" % [room.parties.keys(), _code(1)])
	check("room_parties: the code of a party that left 31+ min ago is dropped", left_dropped,
		"codes now %s (want %s gone)" % [room.parties.keys(), _code(2)])

## One PARTY_INFO from the room to joiner `peer`, through the host's real relay path (RoomHost._pump_up)
func _party_info(host: Node, room, peer: int, code: String, now: float) -> void:
	var j = ROOM_HOST.Joiner.new()
	j.peer = peer
	j.room = room
	j.live = true
	var up := FakeUp.new()
	up.packets = [[NetTransport.SERVER_PEER, FrontNet.party_info(code, FrontNet.INFO_HOST, 0, ["a"])]]
	j.up = up
	host._pump_up(j, now)

## A valid, distinct party code for i (FrontNet.clean_code accepts it)
func _code(i: int) -> String:
	var letters := FrontNet.CODE_LETTERS
	var out := ""
	var n := i
	for k in FrontNet.CODE_LENGTH:
		out += letters[n % letters.length()]
		n /= letters.length()
	return out

func _own_view() -> void:
	await sim_seconds(1.5) # OwnView adopts the own meshes' materials twice a second
	var refs := _outline_refs()
	if not check("own_view: the own gun or prop carries an outline copy", refs.size() >= 2, "%d copies" % (refs.size() / 2)):
		return
	await unboot()
	await frames(10)
	var alive := refs.filter(func(r: WeakRef) -> bool: return r.get_ref() != null).size()
	check("own_view: outline copies and their sources are freed with the unit", alive == 0,
		"%d of %d still alive after unboot (base: all)" % [alive, refs.size()])

# Weak refs only: a local that holds a material would keep it alive past unboot
func _outline_refs() -> Array:
	var refs: Array = []
	for node in player().find_children("*", "MeshInstance3D", true, false):
		var copy := (node as MeshInstance3D).material_overlay
		if copy and copy.has_meta(&"own_src"):
			var held: Variant = copy.get_meta(&"own_src")
			refs.append(weakref(copy))
			refs.append(weakref(held.get_ref() if held is WeakRef else held))
	return refs
