extends "res://tests/lib/test_case.gd"
# M7 step 3 (feature rooms3, 2026-11-23): the one public queue (GAME_DESIGN 12) as one pure function,
# RoomQueue.place(party, rooms, can_open) -> a room, "open new" or none. Design note: tested with tables and with 100
# seeded arrivals for B13 (the party takes bot seats, those bots leave the same tick) and B14 (most humans first, then
# tier fit, then ping; no new room while one fits). Pools (D21) come before every other rule.
# The rule is loaded by path, so the suite runs on a build without it and fails there with a FAIL line for every check.
# No process, no port: the room host's end-to-end check is rooms_party.

const QUEUE_PATH := "res://scripts/rooms/room_queue.gd"
const POINTER := 0
const TOUCH := 1
## The sim: seeds x arrivals. Every rule must hold for every arrival (a deterministic rule: no false-fail rate)
const SEEDS := [1, 2, 3, 4, 5]
const ARRIVALS := 100

const LABELS := [
	"pools first: a touch party never takes a pointer room, even the only room with seats; a new room opens",
	"an empty room takes a party of either pool",
	"keep: a room at 120 ms of ping or more is passed over",
	"keep: a room with under 2 min left is passed over",
	"keep: a blowout is passed over",
	"keep: seats for the whole party on one side (a party of 3 skips a room with 2 bot seats a side)",
	"keep: a private room is never placed from the queue",
	"rank: most humans first (B14)",
	"rank: then tier fit",
	"rank: then ping",
	"side: the side with fewer humans when both sides have the seats; under All on one side, the humans' side only",
	"no fit: open a room on the next map with the party's tier (a touch party's room: the touch tier)",
	"no room open: open one on the server's first map",
	"at the cap: a room past the time rule rather than a refusal; no room of the pool: none",
	"time left: the nominal length early, the tickets' bleed rate later, a whole match after the end",
	"blowout: a gap of 30 % of the start tickets or more",
	"QUEUE and INFO packets read back what was written",
	"B14 over 500 arrivals: a new room opens only when no room fits",
	"B14 over 500 arrivals: the chosen room fits and has the most humans of the rooms that fit",
	"over 500 arrivals: after humans, the best tier fit, then the lowest ping",
	"pools over 500 arrivals: every placed room plays the party's pool or was empty",
	"B13 over 500 arrivals: the party sits on one side, its seats were bot seats, those bots leave in the same step",
	"over 500 arrivals: a new room opens on the next map with the party's tier",
	"the sim is not empty: every keep rule turned a room away, and parties were both placed and given new rooms",
	"tier ladder: easy, normal, hard (the touch pool's tier is off it); fit normal->hard equals easy->normal; the wire's tier byte is the ladder index",
]

var Q = null

func run() -> void:
	Q = load(QUEUE_PATH) if ResourceLoader.exists(QUEUE_PATH) else null
	if not check("scripts/rooms/room_queue.gd is there (class RoomQueue)", Q != null):
		for label: String in LABELS:
			check(label, false, "no RoomQueue")
		return
	_tables()
	_sim()

# ---- helpers --------------------------------------------------------------------------------

## A room: humans and bots a side, the rest from `extra`
func room(id: int, pool: int, humans: Array, extra: Dictionary = {}) -> Dictionary:
	var r: Dictionary = Q.fresh(id, String(MapRegistry.ids()[0]), "normal", pool)
	r.humans = humans.duplicate()
	r.bots = [5 - int(humans[0]), 5 - int(humans[1])]
	r.ready = true
	r.ping_ms = 40.0
	r.left_s = 300.0
	r.merge(extra, true)
	return r

func party(size: int, pool: int = POINTER, tier: String = "normal") -> Dictionary:
	return {"size": size, "pool": pool, "tier": tier}

func picked(p: Dictionary, rooms: Array, can_open: bool = true) -> int:
	return int(Q.place(p, rooms, can_open).room)

# ---- tables ---------------------------------------------------------------------------------

func _tables() -> void:
	var new_room: int = Q.OPEN_NEW
	check(LABELS[0], picked(party(1, TOUCH), [room(1, POINTER, [1, 1])]) == new_room
		and picked(party(1, POINTER), [room(1, TOUCH, [1, 0]), room(2, POINTER, [0, 1])]) == 2,
		"touch party, one pointer room: %s" % str(Q.place(party(1, TOUCH), [room(1, POINTER, [1, 1])])))
	check(LABELS[1], picked(party(1, TOUCH), [room(1, Q.NONE, [0, 0])]) == 1 and picked(party(2, POINTER), [room(1, Q.NONE, [0, 0])]) == 1)
	var far := room(1, POINTER, [3, 3], {"ping_ms": 120.0})
	check(LABELS[2], picked(party(1), [far, room(2, POINTER, [1, 0], {"ping_ms": 119.0})]) == 2 and picked(party(1), [far]) == new_room)
	var late := room(1, POINTER, [3, 3], {"left_s": 119.0})
	check(LABELS[3], picked(party(1), [late, room(2, POINTER, [1, 0], {"left_s": 120.0})]) == 2 and picked(party(1), [late]) == new_room)
	var blow := room(1, POINTER, [3, 3], {"blowout": true})
	check(LABELS[4], picked(party(1), [blow, room(2, POINTER, [1, 0])]) == 2 and picked(party(1), [blow]) == new_room)
	var two_a_side := room(1, POINTER, [3, 3])
	var three := room(2, POINTER, [2, 1])
	var p3: Dictionary = Q.place(party(3), [two_a_side, three])
	check(LABELS[5], int(p3.room) == 2 and int(p3.side) == 1 and picked(party(2), [two_a_side, three]) == 1 and picked(party(3), [two_a_side]) == new_room,
		"party of 3: %s" % str(p3))
	check(LABELS[6], picked(party(1), [room(1, POINTER, [4, 4], {"private": true}), room(2, POINTER, [0, 1])]) == 2
		and picked(party(1), [room(1, POINTER, [2, 2], {"private": true})]) == new_room
		and picked(party(1), [room(1, POINTER, [2, 2], {"private": true})], false) == Q.NONE)
	check(LABELS[7], picked(party(1), [room(1, POINTER, [1, 1]), room(2, POINTER, [3, 3]), room(3, Q.NONE, [0, 0])]) == 2
		and picked(party(1), [room(1, POINTER, [4, 4]), room(2, POINTER, [1, 0], {"tier": "hard", "ping_ms": 5.0})]) == 1)
	var tiers: Array = Q.tiers()
	check(LABELS[8], picked(party(1, POINTER, tiers[0]), [room(1, POINTER, [2, 2], {"tier": tiers[2]}), room(2, POINTER, [2, 2], {"tier": tiers[1]})]) == 2
		and picked(party(1, POINTER, tiers[2]), [room(1, POINTER, [2, 2], {"tier": tiers[0]}), room(2, POINTER, [2, 2], {"tier": tiers[2], "ping_ms": 110.0})]) == 2,
		"tiers %s" % str(tiers))
	check(LABELS[9], picked(party(1), [room(1, POINTER, [2, 2], {"ping_ms": 80.0}), room(2, POINTER, [2, 2], {"ping_ms": 30.0})]) == 2
		and picked(party(1), [room(1, POINTER, [2, 2], {"ping_ms": 30.0}), room(2, POINTER, [2, 2], {"ping_ms": 30.0})]) == 1)
	var sides: Array = [Q.place(party(1), [room(1, POINTER, [2, 1])]).side, Q.place(party(1), [room(1, POINTER, [1, 1])]).side,
		Q.place(party(2), [room(1, POINTER, [3, 2], {"one_side": true})]).side, Q.place(party(1), [room(1, POINTER, [1, 2], {"one_side": true})]).side,
		Q.place(party(1), [room(1, POINTER, [0, 4], {"one_side": true})]).side]
	check(LABELS[10], sides == [1, 0, 0, 1, 1], "sides %s (want [1, 0, 0, 1, 1])" % str(sides))
	var maps: Array = MapRegistry.ids()
	var cove := room(1, POINTER, [4, 4], {"map": String(maps[0])})
	var later := room(4, TOUCH, [2, 2], {"map": String(maps[1 % maps.size()])})
	var opened: Dictionary = Q.place(party(2, POINTER, "hard"), [cove, later])
	var touch_new: Dictionary = Q.place(party(1, TOUCH, "easy"), [cove])
	check(LABELS[11], int(opened.room) == new_room and str(opened.map) == String(MapRegistry.next_id(maps[1 % maps.size()])) and str(opened.tier) == "hard"
		and int(touch_new.room) == new_room and str(touch_new.tier) == InputPool.TOUCH_ROOM_TIER and str(touch_new.map) == String(MapRegistry.next_id(maps[0])),
		"%s; touch %s" % [str(opened), str(touch_new)])
	var first: Dictionary = Q.place(party(1), [])
	check(LABELS[12], int(first.room) == new_room and str(first.map) == "" and int(first.side) == 0, str(first))
	var at_cap: Dictionary = Q.place(party(2), [late, room(2, TOUCH, [0, 0])], false)
	var split: Dictionary = Q.place(party(3), [room(1, POINTER, [3, 3])], false)
	check(LABELS[13], int(at_cap.room) == 1 and str(at_cap.why) == "late" and int(split.room) == 1 and str(split.why) == "split"
		and picked(party(1, TOUCH), [room(1, POINTER, [1, 1])], false) == Q.NONE and picked(party(1), [room(1, POINTER, [5, 5])], false) == Q.NONE,
		"late %s, split %s" % [str(at_cap), str(split)])
	var left := [Q.left_s(10.0, 165, 165, 165, false), Q.left_s(200.0, 140, 115, 165, false), Q.left_s(300.0, 0, 50, 165, true), Q.left_s(600.0, 165, 165, 165, false)]
	check(LABELS[14], is_equal_approx(left[0], 470.0) and is_equal_approx(left[1], 115.0 * 200.0 / 50.0) and is_equal_approx(left[2], Q.NOMINAL_S) and left[3] == 0.0,
		str(left))
	check(LABELS[15], Q.blowout(150, 100, 165) and Q.blowout(100, 150, 165) and not Q.blowout(150, 101, 165) and not Q.blowout(10, 10, 165))
	var qb := NetProtocol.reader(Q.queue_packet(3, "hard"))
	var qk := qb.get_u8()
	var q: Dictionary = Q.read_queue(qb)
	var none_b := NetProtocol.reader(Q.queue_packet(9, "nope"))
	none_b.get_u8()
	var q2: Dictionary = Q.read_queue(none_b)
	var sent := room(7, POINTER, [3, 1], {"map": "cove", "mode": "conquest", "tier": "hard", "left_s": 321.0, "blowout": true, "one_side": false, "over": true})
	var ib := NetProtocol.reader(Q.info_packet(sent))
	var ik := ib.get_u8()
	var got: Dictionary = Q.read_info(ib)
	check(LABELS[16], qk == Q.QUEUE and q == {"size": 3, "tier": "hard"} and q2 == {"size": 4, "tier": ""} and ik == Q.INFO and got.map == "cove"
		and got.mode == "conquest" and got.tier == "hard" and got.humans == [3, 1] and got.bots == [2, 4] and got.left_s == 321.0 and got.blowout
		and not got.one_side and got.over, "%s %s %s" % [str(q), str(q2), str(got)])
	_ladder()

## Design note (2026-11-23 23:01): "touch" is a pool's tier, not a rung on the easiest-first ladder
func _ladder() -> void:
	var ladder: Array = Q.tiers()
	var e := room(1, POINTER, [2, 2], {"tier": "easy", "ping_ms": 10.0})
	var n := room(2, POINTER, [2, 2], {"tier": "normal", "ping_ms": 50.0})
	var h := room(3, POINTER, [2, 2], {"tier": "hard", "ping_ms": 10.0})
	var n_far := room(4, POINTER, [2, 2], {"tier": "normal", "ping_ms": 50.0})
	var e_near := room(5, POINTER, [2, 2], {"tier": "easy", "ping_ms": 10.0})
	# a normal party: hard and easy are one rung away each, so the lower ping wins; easy and hard parties take normal
	var picks := [picked(party(1, POINTER, "normal"), [h, n_far.merged({"tier": "easy", "ping_ms": 50.0}, true)]),
		picked(party(1, POINTER, "normal"), [e_near, n_far.merged({"tier": "hard", "ping_ms": 50.0}, true)]),
		picked(party(1, POINTER, "easy"), [h, n]), picked(party(1, POINTER, "hard"), [e, n])]
	var wire: int = Q.queue_packet(1, "hard")[2]
	var touch_wire: int = Q.queue_packet(1, InputPool.TOUCH_ROOM_TIER)[2]
	check(LABELS[24], ladder.size() == 3 and ladder.has("easy") and ladder.has("normal") and ladder.has("hard")
		and ladder.find("easy") < ladder.find("normal") and ladder.find("normal") < ladder.find("hard")
		and not ladder.has(InputPool.TOUCH_ROOM_TIER) and picks == [3, 5, 2, 2] and wire == ladder.find("hard") and touch_wire == 255,
		"ladder %s, picks %s (want [3, 5, 2, 2]), hard on the wire %d, touch %d" % [str(ladder), str(picks), wire, touch_wire])

# ---- 100 seeded arrivals --------------------------------------------------------------------

## Section 12's keep rules, written here from the text (not from RoomQueue): the test's oracle
func fits(p: Dictionary, r: Dictionary) -> bool:
	return reason(p, r) == ""

func reason(p: Dictionary, r: Dictionary) -> String:
	if int(r.pool) != -1 and int(r.pool) != int(p.pool):
		return "pool"
	if r.private:
		return "private"
	var ends := [Q.tiers()[0], Q.tiers()[-1]] # the M7 row: a new player (bottom rung) never in a veteran room (top rung)
	var want: String = InputPool.TOUCH_ROOM_TIER if int(p.pool) == TOUCH else str(p.tier)
	if want != str(r.tier) and want in ends and str(r.tier) in ends:
		return "veteran"
	if float(r.ping_ms) >= 120.0:
		return "ping"
	var ok_side := false
	for s in 2:
		var humans_side := s == (0 if r.humans[0] >= r.humans[1] else 1)
		if int(r.bots[s]) >= int(p.size) and (not r.one_side or humans_side):
			ok_side = true
	if not ok_side:
		return "seats"
	if float(r.left_s) < 120.0:
		return "time"
	if r.blowout:
		return "blowout"
	return ""

## Rungs apart on the tier ladder (read from the list); a touch party wants the touch tier, which is off the ladder and
## fits only itself; a party with no wish fits every room
func tier_gap(p: Dictionary, r: Dictionary) -> int:
	var want: String = InputPool.TOUCH_ROOM_TIER if int(p.pool) == TOUCH else str(p.tier)
	var have := str(r.tier)
	if want == "" or want == have:
		return 0
	var ladder: Array = Q.tiers()
	return absi(ladder.find(have) - ladder.find(want)) if ladder.has(want) and ladder.has(have) else ladder.size()

func total(r: Dictionary) -> int:
	return int(r.humans[0]) + int(r.humans[1])

## A match moves on: tickets bleed, a match ends and the next starts (on the next map), humans leave, a room empty
## for 60 s closes (the room host's idle close)
func age(rng: RandomNumberGenerator, rooms: Array, dt: float) -> Array:
	for r: Dictionary in rooms:
		r.match_time = float(r.match_time) + dt
		var loss := dt / 480.0 * 165.0 # about a whole start's worth in 8 min
		if not r.has("lop"): # half the matches are lopsided: one side holds the flags and barely bleeds (a blowout early)
			r.lop = [1.0, 1.0, 0.2, 5.0][rng.randi_range(0, 3)]
		r.blue = maxi(0, int(r.blue) - int(round(loss * rng.randf_range(0.4, 1.6) * minf(1.0, float(r.lop)))))
		r.red = maxi(0, int(r.red) - int(round(loss * rng.randf_range(0.4, 1.6) * minf(1.0, 1.0 / float(r.lop)))))
		if mini(int(r.blue), int(r.red)) == 0:
			r.match_time = 0.0
			r.blue = 165
			r.red = 165
			r.erase("lop")
			r.map = String(MapRegistry.next_id(StringName(str(r.map))))
		r.left_s = Q.left_s(float(r.match_time), int(r.blue), int(r.red), 165, false)
		r.blowout = Q.blowout(int(r.blue), int(r.red), 165)
		for s in 2:
			for i in int(r.humans[s]):
				if rng.randf() < 0.06:
					r.humans[s] = int(r.humans[s]) - 1
					r.bots[s] = int(r.bots[s]) + 1
		if total(r) == 0:
			r.pool = -1
			r.one_side = false
			r.empty_s = float(r.get("empty_s", 0.0)) + dt
		else:
			r.empty_s = 0.0
	return rooms.filter(func(r: Dictionary) -> bool: return float(r.empty_s) <= 60.0)

func _sim() -> void:
	var bad := {"b14_open": [], "b14_rank": [], "tier_ping": [], "pool": [], "b13": [], "new_room": []}
	var turned := {"pool": 0, "private": 0, "veteran": 0, "ping": 0, "seats": 0, "time": 0, "blowout": 0}
	var placed := 0
	var opened := 0
	var sizes := [0, 0, 0, 0]
	for seed_no: int in SEEDS:
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_no
		var rooms: Array = []
		var next_id := 1
		# a private room and a far one from the start: the keep rules have something to turn away
		for extra: Dictionary in [{"private": true}, {"ping_ms": 150.0}]:
			var r := room(next_id, POINTER, [1, 1], extra)
			r.merge({"match_time": 0.0, "blue": 165, "red": 165}, true)
			rooms.append(r)
			next_id += 1
		for n in ARRIVALS:
			rooms = age(rng, rooms, rng.randf_range(3.0, 30.0))
			var roll := rng.randf()
			var size := 1 if roll < 0.55 else (2 if roll < 0.80 else (3 if roll < 0.92 else 4))
			sizes[size - 1] += 1
			var p := party(size, TOUCH if rng.randf() < 0.25 else POINTER, str(Q.tiers()[rng.randi_range(0, Q.tiers().size() - 1)]))
			for r: Dictionary in rooms:
				var why := reason(p, r)
				if why != "":
					turned[why] += 1
			var fitting := rooms.filter(func(r: Dictionary) -> bool: return fits(p, r))
			var pick: Dictionary = Q.place(p, rooms, true)
			var tag := "seed %d arrival %d party %s" % [seed_no, n, str(p)]
			var was_new: bool = int(pick.room) == Q.OPEN_NEW
			if was_new:
				opened += 1
				if not fitting.is_empty():
					bad.b14_open.append("%s: opened while room %d fits" % [tag, int(fitting[0].id)])
				var newest: Dictionary = {}
				for r: Dictionary in rooms:
					if newest.is_empty() or int(r.id) > int(newest.id):
						newest = r
				var want_map := String(MapRegistry.next_id(StringName(str(newest.map)))) if not newest.is_empty() else ""
				var want_tier := InputPool.TOUCH_ROOM_TIER if int(p.pool) == TOUCH else str(p.tier)
				if str(pick.map) != want_map or str(pick.tier) != want_tier:
					bad.new_room.append("%s: new room on %s at %s (want %s at %s)" % [tag, pick.map, pick.tier, want_map, want_tier])
				var fresh: Dictionary = Q.fresh(next_id, str(pick.map) if str(pick.map) != "" else String(MapRegistry.ids()[0]), str(pick.tier), -1)
				fresh.merge({"match_time": 0.0, "blue": 165, "red": 165, "ready": true, "ping_ms": rng.randf_range(15.0, 160.0)}, true)
				rooms.append(fresh)
				next_id += 1
				pick.room = fresh.id
			else:
				placed += 1
			var chosen: Dictionary = {}
			for r: Dictionary in rooms:
				if int(r.id) == int(pick.room):
					chosen = r
			if chosen.is_empty():
				bad.b14_rank.append("%s: no room %s" % [tag, str(pick)])
				continue
			if not was_new:
				if not fits(p, chosen):
					bad.b14_rank.append("%s: room %d does not fit (%s)" % [tag, int(chosen.id), reason(p, chosen)])
				else:
					var most: int = fitting.map(total).max()
					if total(chosen) != most:
						bad.b14_rank.append("%s: room %d has %d humans, room fits with %d" % [tag, int(chosen.id), total(chosen), most])
					var top := fitting.filter(func(r: Dictionary) -> bool: return total(r) == most)
					var best_gap: int = top.map(func(r: Dictionary) -> int: return tier_gap(p, r)).min()
					var top2 := top.filter(func(r: Dictionary) -> bool: return tier_gap(p, r) == best_gap)
					var best_ping: float = top2.map(func(r: Dictionary) -> float: return float(r.ping_ms)).min()
					if tier_gap(p, chosen) != best_gap or float(chosen.ping_ms) != best_ping:
						bad.tier_ping.append("%s: room %d tier gap %d ping %.0f, best %d %.0f" % [tag, int(chosen.id), tier_gap(p, chosen), float(chosen.ping_ms), best_gap, best_ping])
			if int(chosen.pool) != -1 and int(chosen.pool) != int(p.pool):
				bad.pool.append("%s: room %d plays pool %d" % [tag, int(chosen.id), int(chosen.pool)])
			# B13: the party's seats were bot seats on one side, and those bots leave in the same step
			var side := int(pick.side)
			var before: Dictionary = chosen.duplicate(true)
			var after: Dictionary = Q.seat(chosen, side, size)
			var ok: bool = side in [0, 1] and int(before.bots[side]) >= size and int(after.bots[side]) == int(before.bots[side]) - size \
				and int(after.humans[side]) == int(before.humans[side]) + size and after.bots[1 - side] == before.bots[1 - side] \
				and after.humans[1 - side] == before.humans[1 - side] and int(after.humans[0]) + int(after.bots[0]) == 5 and int(after.humans[1]) + int(after.bots[1]) == 5
			if not ok:
				bad.b13.append("%s: side %d, before %s/%s, after %s/%s" % [tag, side, str(before.humans), str(before.bots), str(after.humans), str(after.bots)])
			chosen.humans = after.humans
			chosen.bots = after.bots
			if int(chosen.pool) == -1:
				chosen.pool = int(p.pool)
	var n := SEEDS.size() * ARRIVALS
	metric("rooms_queue_placed", placed)
	metric("rooms_queue_opened", opened)
	print("sim: %d arrivals (party sizes 1-4: %s), placed %d, new rooms %d; rooms turned away by %s" % [n, str(sizes), placed, opened, str(turned)])
	check(LABELS[17], bad.b14_open.is_empty(), "%d: %s" % [bad.b14_open.size(), str(bad.b14_open.slice(0, 3))])
	check(LABELS[18], bad.b14_rank.is_empty(), "%d: %s" % [bad.b14_rank.size(), str(bad.b14_rank.slice(0, 3))])
	check(LABELS[19], bad.tier_ping.is_empty(), "%d: %s" % [bad.tier_ping.size(), str(bad.tier_ping.slice(0, 3))])
	check(LABELS[20], bad.pool.is_empty(), "%d: %s" % [bad.pool.size(), str(bad.pool.slice(0, 3))])
	check(LABELS[21], bad.b13.is_empty(), "%d: %s" % [bad.b13.size(), str(bad.b13.slice(0, 3))])
	check(LABELS[22], bad.new_room.is_empty() and opened > 0, "%d: %s" % [bad.new_room.size(), str(bad.new_room.slice(0, 3))])
	check(LABELS[23], turned.values().all(func(v: int) -> bool: return v > 0) and placed > n / 2 and opened >= SEEDS.size(),
		"turned away %s, placed %d, opened %d of %d" % [str(turned), placed, opened, n])
