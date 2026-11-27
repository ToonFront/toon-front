extends "res://tests/suites/rooms_party.gd"
# The M7 row's soak (GAME_DESIGN 21; feature rooms5 step E, 2026-11-23): 8 clients through the room host, in this process
# with at most 2 rooms (children: today's match server). It reuses rooms_party's raw clients and helpers.
#   "Parties placed together": three parties of 2 queue (QUEUE 132 then the friend's PARTY_JOIN); each sits on one side
#   of one room.
#   "A new player never in a veteran room", as this lane reads the design (written down in NET.md "Rooms"):
#   - a veteran room is a room at the top rung of the tier ladder (Captain, hard: "top 20 % of hidden skill"; a room's
#     tier comes from the skill of the party that opened it, section 12);
#   - a new player queues at the bottom rung (Deckhand, easy: "the beginner room; bottom 30 % of hidden skill"): the
#     door sends QUEUE [1][easy] while the profile has fewer than RoomQueue.NEW_MATCHES finished matches;
#   - the two ends of the ladder never share a room through the queue, at the room cap too. A friend's link still
#     wins (section 11: "a friend's link skips the beginner room").
# The arrivals: Vic+Val (a veteran party, hard) open room 1; Vin (hard) joins it; Nia (new, easy) arrives while room 1
# has the most humans and seats (the rank alone would seat her there); Pam+Pat (normal) follow the most humans; Ned+Nel
# (a new party, easy) last. Then all 8 stay for SOAK_S seconds. 3 Godot processes: run it alone, `--only rooms_soak -j 1`.

const QUEUE_PATH := "res://scripts/rooms/room_queue.gd"
const LIST_PATH := "res://scripts/rooms/room_list.gd"
const DOOR_PATH := "res://scripts/front/front_door.gd"
const SOAK_S := 30.0
const DOOR_SCENE := "res://scenes/front/front_door.tscn"
const CAP_DOOR_LIMIT_MS := 6000.0 # the door's 5 s fallback + 1 (rooms_pool's DOOR_LIMIT_MS)
const NOTICE_MIN_MS := 3000.0 # the reason stays up this long before the match starts (rooms_pool's door)

const SOAK := [
	"eight clients seated: three parties of 2 (veterans, a normal pair, new players) and two solos",
	"parties placed together: each party of 2 sits on one side of one room",
	"a new player never in a veteran room: the 3 new players sit in rooms whose tier is not the top rung (the room's own match row)",
	"the queue still fills where it may (B14): the normal pair joins the veterans' room (most humans), the new pair the new player's room; 2 rooms",
	"held for 30 s: all 8 still seated, snapshots moving (own side always in them, rule 5), each room's INFO 10 seats with 5 and 3 humans",
	"at the room cap the ends of the ladder still never share a room: a new party is refused rather than seated with veterans, and the reverse",
	"a new player's door queues at the bottom rung: under NEW_MATCHES matches QUEUE [1][easy] before HELLO; a code or MAKE wins; a veteran's door sends none",
	"at the cap a new player's door is refused (only a veteran room runs): the reason stays up 3 s or more, then the door's offline bot match",
]

var Q = null

func run() -> void:
	timeout_sec = 300.0
	net_setup("rooms-soak")
	Host = load(HOST_PATH) if ResourceLoader.exists(HOST_PATH) else null
	Q = load(QUEUE_PATH)
	_cap()
	_door()
	if not check("scripts/rooms/room_host.gd is there (class RoomHost)", Host != null):
		for i in [0, 1, 2, 3, 4, 7]:
			check(SOAK[i], false, "no RoomHost")
		return
	await _soak()
	await _cap_door()
	stop_all()
	await wall_wait(0.5)
	check_logs_clean()

static func _has(script: Script, method: String) -> bool:
	return script.get_script_method_list().any(func(m: Dictionary) -> bool: return m.name == method)

func rung(i: int) -> String:
	return str(Q.tiers()[i])

func queue_bytes(size: int, tier: String) -> PackedByteArray:
	return PackedByteArray([QUEUE, size, (Q.tiers() as Array).find(tier)])

# ---- the rule at the cap (place() with tables) ----------------------------------------------

func _cap() -> void:
	var low := rung(0)
	var top := rung(Q.tiers().size() - 1)
	var mid := rung(1)
	var room := func(id: int, tier: String, humans: Array) -> Dictionary:
		var r: Dictionary = Q.fresh(id, "cove", tier, POINTER)
		r.humans = humans
		r.bots = [5 - int(humans[0]), 5 - int(humans[1])]
		r.ready = true
		return r
	var vets: Dictionary = room.call(1, top, [3, 3])
	var news: Dictionary = room.call(2, low, [1, 1])
	var party := func(tier: String) -> Dictionary: return {"size": 1, "pool": POINTER, "tier": tier}
	var got := {
		"new at the cap, only veterans": Q.place(party.call(low), [vets], false),
		"veteran at the cap, only new": Q.place(party.call(top), [news], false),
		"normal at the cap, only veterans": Q.place(party.call(mid), [vets], false),
		"new, a veteran room with more humans": Q.place(party.call(low), [vets, room.call(3, mid, [1, 0])], true),
		"new, only veterans, may open": Q.place(party.call(low), [vets], true),
	}
	var rooms_of := {}
	for k: String in got:
		rooms_of[k] = int(got[k].room)
	check(SOAK[5], rooms_of == {"new at the cap, only veterans": Q.NONE, "veteran at the cap, only new": Q.NONE,
		"normal at the cap, only veterans": 1, "new, a veteran room with more humans": 3, "new, only veterans, may open": Q.OPEN_NEW},
		"rooms %s (NONE %d, OPEN_NEW %d)" % [str(rooms_of), Q.NONE, Q.OPEN_NEW])

# ---- the door: a new player's client queues at the bottom rung ------------------------------

func _door() -> void:
	if not _has(Q, "door_options") or not Q.get_script_constant_map().has("NEW_MATCHES"):
		check(SOAK[6], false, "[no RoomQueue.door_options / NEW_MATCHES]")
		return
	var L = load(LIST_PATH)
	var fresh := FrontProfile.new()
	var vet := FrontProfile.new()
	vet.matches = int(Q.NEW_MATCHES)
	var almost := FrontProfile.new()
	almost.matches = int(Q.NEW_MATCHES) - 1
	var new_opts: Dictionary = Q.door_options(fresh)
	var sent: Array = L.hello_packets(new_opts)
	var sent_almost: Array = L.hello_packets(Q.door_options(almost))
	var sent_vet: Array = L.hello_packets(Q.door_options(vet))
	var with_code: Array = L.hello_packets(new_opts.merged({"room": "KDRT"}))
	var with_make: Array = L.hello_packets(new_opts.merged({"make": "1"}))
	var want := queue_bytes(1, rung(0))
	var door_src := FileAccess.get_file_as_string(DOOR_PATH)
	check(SOAK[6], int(Q.NEW_MATCHES) > 0 and sent.size() == 1 and sent[0] == want and sent_almost.size() == 1 and sent_almost[0] == want and sent_vet.is_empty()
		and with_code.size() == 1 and int(with_code[0][0]) == int(L.ROOM_JOIN) and with_make.size() == 1 and int(with_make[0][0]) == int(L.MAKE)
		and door_src.contains("RoomQueue.door_options(_profile)"),
		"NEW_MATCHES %d; new %s (want %s), %d matches %s, veteran %s, with a code %s, with MAKE %s; the door calls it: %s" % [int(Q.NEW_MATCHES),
		str(sent), str(want), int(Q.NEW_MATCHES) - 1, str(sent_almost), str(sent_vet), str(with_code), str(with_make),
		door_src.contains("RoomQueue.door_options(_profile)")])

# ---- the soak through the room host ---------------------------------------------------------

## The tier a room plays, from its own match row ("difficulty")
func tier_of(room_id: int) -> String:
	for proc: Dictionary in procs:
		if proc.name == "room%d" % room_id:
			var row: Dictionary = await wait_for(proc, func(r: Dictionary) -> bool: return r.get("event") == "match", 10.0)
			return str(row.get("difficulty", "?"))
	return "?"

func _party_of(others: Array, size: int, tier: String, port: int, prefix: String) -> Array:
	var a := await join_noted(port, others, queue_bytes(size, tier))
	await pump(others + [a], 5.0, func() -> bool: return str(a.party.get("code", "")) != "")
	room_procs(prefix)
	var b := await join_noted(port, others + [a], PackedByteArray(), str(a.party.get("code", "")))
	await pump(others + [a, b], 3.0, func() -> bool: return str(b.party.get("code", "")) != "")
	room_procs(prefix)
	return [a, b]

func _soak() -> void:
	var lo := Ports.at(9262)
	var port := free_port_from(lo, lo + 1)
	if not check("a free port in %d-%d for the host in this process" % [lo, lo + 1], port > 0):
		return
	var prefix := work_dir.path_join("soak")
	host = Host.new({"port": str(port), "room_ports": "%d-%d" % [lo + 4, lo + 11], "max_rooms": "2", "room_idle_s": "60",
		"connect_limit": "0", "map": "cove", "bots": "idle", "stats_log": "0", "quit_after": str(int(timeout_sec + 30)),
		"room_report": prefix, "room_log": prefix, "report": work_dir.path_join("host_soak.jsonl")})
	root.add_child(host)
	await wall_wait(0.3)
	var low := rung(0)
	var top := rung(Q.tiers().size() - 1)
	var all: Array = []
	var vets := await _party_of(all, 2, top, port, prefix)
	all += vets
	var vin := await join_noted(port, all, queue_bytes(1, top))
	all.append(vin)
	await pump(all, 1.5) # the host's view (INFO once a second)
	var nia := await join_noted(port, all, queue_bytes(1, low))
	all.append(nia)
	room_procs(prefix)
	await pump(all, 1.5)
	var pair := await _party_of(all, 2, rung(1), port, prefix)
	all += pair
	await pump(all, 1.5)
	var news := await _party_of(all, 2, low, port, prefix)
	all += news
	await pump(all, 1.5)
	room_procs(prefix)

	var names := ["Vic", "Val", "Vin", "Nia", "Pam", "Pat", "Ned", "Nel"]
	var at := {}
	for i in all.size():
		at[names[i]] = where(all[i])
	check(SOAK[0], all.size() == 8 and all.all(func(r: Raw) -> bool: return r.seat >= 0),
		"seats %s" % str(all.map(func(r: Raw) -> int: return r.seat)))
	var split := []
	for p: Array in [["Vic", "Val"], ["Pam", "Pat"], ["Ned", "Nel"]]:
		var a: Array = at[p[0]]
		var b: Array = at[p[1]]
		if a[0] < 0 or a != b:
			split.append("%s %s / %s %s" % [p[0], str(a), p[1], str(b)])
	check(SOAK[1], split.is_empty(), "split: %s; where (room, team): %s" % [str(split), str(at)])
	var tiers := {}
	for who: String in names:
		var room_id: int = at[who][0]
		if not tiers.has(room_id):
			tiers[room_id] = await tier_of(room_id)
	var bad := []
	for who: String in ["Nia", "Ned", "Nel"]:
		if at[who][0] < 0 or str(tiers.get(at[who][0], "?")) == top:
			bad.append("%s in room %d (%s)" % [who, at[who][0], str(tiers.get(at[who][0], "?"))])
	check(SOAK[2], bad.is_empty(), "%s; room tiers %s (top rung %s)" % [str(bad), str(tiers), top])
	var vet_room: int = at["Vic"][0]
	check(SOAK[3], at["Vin"][0] == vet_room and at["Pam"][0] == vet_room and at["Ned"][0] == at["Nia"][0] and at["Nia"][0] != vet_room
		and host.spawned == 2, "rooms %s; children %d" % [str(at), host.spawned])

	# the soak: everyone stays; snapshots keep coming; each room keeps its 10 units
	var ticks := all.map(func(r: Raw) -> int: return r.last_tick)
	await pump(all, SOAK_S)
	var moved := []
	for i in all.size():
		moved.append(all[i].last_tick - ticks[i])
	var infos := {} # room id -> [humans, seats] (rooms_party.seats_of)
	for room in host.rooms:
		infos[room.id] = seats_of(room.id)
	# a client's snapshot holds its own side (5) and the enemies it may know (rule 5 culls the rest)
	check(SOAK[4], all.all(func(r: Raw) -> bool: return r.seat >= 0 and not r.closed() and r.units >= 5 and r.units <= 10) and moved.all(func(m: int) -> bool: return m >= int(SOAK_S * 10.0))
		and infos.get(vet_room, []) == [5, 10] and infos.get(at["Nia"][0], []) == [3, 10],
		"ticks moved %s (want >= %d each), snapshot rows %s, closed %s; INFO [humans, seats] %s" % [str(moved), int(SOAK_S * 10.0),
		str(all.map(func(r: Raw) -> int: return r.units)), str(all.map(func(r: Raw) -> bool: return r.closed())), str(infos)])
	for r: Raw in all:
		r.close()
	await wall_wait(0.3)

# ---- the cap at the door: a new player is refused, reads why, then plays the bots offline ---------------------
# A second host with room for one room only; a veteran (the top rung) opens it. A new player's real front door (a
# graduated profile under NEW_MATCHES, on a mouse) presses PLAY: the queue may not seat it with the veteran and may not
# open a room, so the host refuses it (REFUSED_FULL: no room of the other pool runs) and the door's fallback starts.

func _cap_door() -> void:
	if host != null and is_instance_valid(host):
		host.close_all() # the soak's host and its 2 rooms end here
		host.queue_free()
		host = null
	await wall_wait(0.5)
	var lo := Ports.at(9160) # 9160-9163: no other suite claims them (9262-9279 hold the soak and safety)
	var port := free_port_from(lo, lo + 1)
	if not check("a free port in %d-%d for the cap's host" % [lo, lo + 1], port > 0):
		check(SOAK[7], false, "no port")
		return
	var prefix := work_dir.path_join("cap")
	host = Host.new({"port": str(port), "room_ports": "%d-%d" % [lo + 2, lo + 3], "max_rooms": "1", "room_idle_s": "60",
		"connect_limit": "0", "map": "cove", "bots": "idle", "stats_log": "0", "quit_after": str(int(timeout_sec + 30)),
		"room_report": prefix, "room_log": prefix, "report": work_dir.path_join("host_cap.jsonl")})
	root.add_child(host)
	await wall_wait(0.3)
	var vet := await join_noted(port, [], queue_bytes(1, rung(Q.tiers().size() - 1)))
	room_procs(prefix)
	await pump([vet], 1.5) # the host's view (INFO once a second)
	FrontProfile.use_memory()
	var p := FrontProfile.current()
	p.matches = int(Q.NEW_MATCHES) - 2
	p.beginner_matches = 2
	p.graduated = true
	p.graduation_said = true
	FrontConfig.server_override = "ws://127.0.0.1:%d" % port
	NetBoot.options["pool"] = "pointer"
	var FD = load(DOOR_PATH)
	var changed: Array = []
	var door: Control = load(DOOR_SCENE).instantiate()
	door.set("scene_changer", func(path: String) -> void: changed.append(path))
	root.add_child(door)
	await pump([vet], 0.5)
	var t0 := Time.get_ticks_msec()
	door.press_play()
	var want := Moderation.refusal_text(NetProtocol.REFUSED_FULL)
	var shown_at := -1.0
	while Time.get_ticks_msec() - t0 < CAP_DOOR_LIMIT_MS + 1000.0 and changed.is_empty():
		vet.pump()
		if shown_at < 0.0 and str(door.status_label.text) == want:
			shown_at = Time.get_ticks_msec() - t0
		await process_frame
	var ms := float(Time.get_ticks_msec() - t0)
	metric("cap_door_fallback_ms", ms)
	metric("cap_door_reason_shown_ms", shown_at)
	check(SOAK[7], vet.seat >= 0 and host.rooms.size() == 1 and host.refused_full == 1 and host.refused_pool == 0 and shown_at >= 0.0
		and ms - shown_at >= NOTICE_MIN_MS and changed.size() == 1 and str(door.route) in ["offline", "beginner"]
		and str(FD.joined_via) == "fallback" and NetBoot.mode == NetBoot.Mode.OFFLINE and ms <= CAP_DOOR_LIMIT_MS,
		"veteran seat %d; rooms %d; refused full %d, pool %d; \"%s\" shown at %.0f ms, up %.0f ms (want >= %.0f); scene changes %d; route %s via %s; %.0f ms (limit %.0f)" % [
		vet.seat, host.rooms.size(), host.refused_full, host.refused_pool, want, shown_at, ms - shown_at if shown_at >= 0.0 else 0.0,
		NOTICE_MIN_MS, changed.size(), str(door.route), str(FD.joined_via), ms, CAP_DOOR_LIMIT_MS])
	door.queue_free()
	var client := root.get_node_or_null("NetClient")
	if client:
		client.queue_free()
	NetBoot.options.erase("pool")
	NetBoot.mode = NetBoot.Mode.OFFLINE
	NetBoot.server_url = ""
	FrontConfig.server_override = ""
	FD.room = ""
	vet.close()
	await wall_wait(0.3)
