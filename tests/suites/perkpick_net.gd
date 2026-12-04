extends "res://tests/suites/perkpick.gd"
# Lane perkpick, the network half (2026-12-03: "own pick per player"). The match server keeps each unit's
# perks; a client sends its own pick only (PERK_PICK, one card byte, taken for the SENDER's seat); a late joiner and
# a replay get the per-unit state from the state event's bytes.
#   1. two humans on one team, through PerkNet.on_pick: each pick lands on its sender's own unit
#   2. a late joiner: a fresh client copy takes the state event and holds every seat's picks and open offer
#   3. a replay: the event bytes of a recorded snapshot carry every unit; a copy that starts from the later frame
#      alone holds all picks, a scrub back to the earlier frame shows them gone
# Written to run on the old build (8cfa1ab) too: there a pick decides for the whole crew and the state event has no
# seats, so every check fails for that reason and not on a missing method.

var PN: Script = null
var copies := 0

func run() -> void:
	timeout_sec = 240.0
	TL = load(TL_PATH)
	PT = load(PT_PATH)
	UP = load(UP_PATH) if ResourceLoader.exists(UP_PATH) else null
	PN = load("res://scripts/perks/perk_net.gd")
	await _on_pick()
	await _late_joiner_and_replay()

## A NetServer that was never started, with `humans` seated (their clients) and every unit of the match in seat order
func fake_server(humans: Array) -> NetServer:
	var server := NetServer.new({"port": 0})
	for u in team_units(BLUE) + team_units(RED):
		server.seats.append(u)
	server._main = main_node
	for i in humans.size():
		var c := NetServer.Client.new()
		c.peer = 100 + i
		c.seat = server.seats.find(humans[i])
		server.clients[c.peer] = c
	return server

## What PerkNet.bind does for the server's TeamLevels: a unit waits for a tap when a client sits on it
func seat_humans(tl: Node, server: NetServer) -> void:
	if has_static(PN, "seated"):
		tl.human_on_unit = func(u: BaseCharacter) -> bool: return PN.seated(server, u)
	else:
		tl.human_on_team = func(t: int) -> bool: return PN.humans_on(server, t) > 0

func pick_bytes(card: int) -> StreamPeerBuffer:
	var buf := NetProtocol.reader(PN.pick_packet(card))
	buf.get_u8() # the id byte: NetServer reads it before it hands the rest to PerkNet
	return buf

## The state event the server would send (the base build's takes the levels only)
func state_of(tl: Node, server: NetServer) -> Dictionary:
	var arity := 0
	for m: Dictionary in PN.get_script_method_list():
		if m.name == "state_event":
			arity = (m.args as Array).size()
	return PN.state_event(tl, server.seats) if arity == 2 else PN.state_event(tl)

func ids_of(cards: Array) -> Array:
	return cards.map(func(p: PerkDef) -> StringName: return p.id)

# ---- 1. two humans on one team -----------------------------------------------------------------

func _on_pick() -> void:
	var tl := await staged_match(31)
	var blue := team_units(BLUE)
	var h1: BaseCharacter = blue[1] # a Boarder
	var h2: BaseCharacter = blue[2] # a Lookout
	var bot: BaseCharacter = blue[3] # a Cook, no client on it
	var server := fake_server([h1, h2])
	seat_humans(tl, server)
	tl.earned[BLUE] = 100.0
	await frames(1)
	var o1: Array = offer_seen(tl, h1).duplicate()
	var o2: Array = offer_seen(tl, h2).duplicate()
	var s1 := server.seats.find(h1)
	var s2 := server.seats.find(h2)
	var took1: bool = PN.on_pick(server, s1, pick_bytes(0)) # seat 1 taps its card 1 (general)
	await frames(1)
	var h2_waiting: bool = holds(tl, h2).is_empty() and not offer_seen(tl, h2).is_empty()
	var took2: bool = PN.on_pick(server, s2, pick_bytes(1)) # seat 2 taps its card 2 (its own role's)
	await frames(1)
	var again: bool = PN.on_pick(server, s2, pick_bytes(0)) # a second tap, no offer open any more
	await frames(1)
	var h1_held := holds(tl, h1)
	var h2_held := holds(tl, h2)
	check("two humans on one team: a tap from seat 1 picks for the Boarder alone, the Lookout still waits with its own offer",
		took1 and o1.size() == 2 and o2.size() == 2 and h1_held == [o1[0]] and h2_waiting,
		"took %s, Boarder holds %s of %s, Lookout waiting %s" % [str(took1), ids(h1_held), ids(o1), str(h2_waiting)])
	check("and the tap from seat 2 picks the Lookout's own role card (card 2); it never changes the Boarder's pick; a repeated tap does nothing",
		took2 and not again and h2_held == [o2[1]] and holds(tl, h1) == [o1[0]] and o1[0] != o2[1],
		"Lookout holds %s of %s, Boarder %s, repeat tap %s" % [ids(h2_held), ids(o2), ids(holds(tl, h1)), str(again)])
	var bot_cards := holds(tl, bot)
	check("a bot on the same team picked its own card without a tap and the humans' taps left it as it was (%s)" % ids(bot_cards),
		bot_cards.size() == 1, ids(bot_cards))
	server.free()
	await unboot()

# ---- 2. a late joiner, 3. a replay -------------------------------------------------------------

## A client's copy of TeamLevels: what a joiner (or the replay player) builds, on units that hold nothing yet
func fresh_copy(units: Array) -> Node:
	var copy: Node = TL.new()
	copies += 1
	copy.name = "TeamLevelsCopy%d" % copies
	copy.mirror = true
	copy._match = gm
	main_node.add_child(copy)
	for u: BaseCharacter in units:
		if UP:
			UP.set_choices(u, {})
	return copy

func seat_map(server: NetServer) -> Dictionary:
	var out := {}
	for i in server.seats.size():
		out[i] = server.seats[i]
	return out

## One snapshot's worth of the state: through the event bytes a replay stores, and back
func through_bytes(e: Dictionary) -> Dictionary:
	var buf := NetProtocol.writer()
	NetProtocol._put_events(buf, [e])
	var back: Array = NetProtocol._get_events(NetProtocol.reader(buf.data_array))
	return back[0] if back.size() == 1 else {}

func _late_joiner_and_replay() -> void:
	var tl := await staged_match(32)
	var blue := team_units(BLUE)
	var h1: BaseCharacter = blue[1]
	var h2: BaseCharacter = blue[2]
	var server := fake_server([h1, h2])
	seat_humans(tl, server)
	tl.earned[BLUE] = 100.0
	await frames(1)
	var offer_h2: Array = offer_seen(tl, h2).duplicate()
	var early := through_bytes(state_of(tl, server)) # frame A: h1 and h2 have an offer open, the bots hold their picks
	PN.on_pick(server, server.seats.find(h1), pick_bytes(0))
	await frames(1)
	var later := through_bytes(state_of(tl, server)) # frame B: h1 has picked, h2's offer is still open
	PN.on_pick(server, server.seats.find(h2), pick_bytes(1))
	await frames(1)
	var final := through_bytes(state_of(tl, server)) # frame C: both have picked
	var want := {} # every unit's choices on the server
	for u: BaseCharacter in server.seats:
		want[u] = UP.choices(u).duplicate() if UP else {}
	var units := Array(server.seats)
	var applies: bool = final.has("seats")
	# late joiner: a fresh copy that never saw frames A or B takes C alone
	var late := fresh_copy(units)
	var got := {}
	if applies:
		late.apply_state(final, seat_map(server))
		for u: BaseCharacter in units:
			got[u] = UP.choices(u).duplicate()
	var same := applies and units.all(func(u: BaseCharacter) -> bool: return got.get(u) == want[u])
	check("a late joiner: a fresh copy that takes the state once holds every unit's picks, the two humans' and the bots' alike (%d seats)" % units.size(),
		same and want[h1] != want[h2] and not want[h1].is_empty() and not want[h2].is_empty() and want[h1] != {},
		"event has seats: %s; Boarder want %s got %s; Lookout want %s got %s" % [str(applies), str(want[h1]), str(got.get(h1)), str(want[h2]), str(got.get(h2))])
	# the replay: frame B alone (h1 picked, h2 open), then a scrub to frame A, then forward to C
	for u: BaseCharacter in units:
		if UP:
			UP.set_choices(u, {})
	var replay := fresh_copy(units)
	var seen := {}
	if early.has("seats") and later.has("seats"):
		replay.apply_state(later, seat_map(server))
		seen.b_h1 = UP.choices(h1).duplicate()
		seen.b_h2 = UP.choices(h2).duplicate()
		seen.b_open = replay.offer_of(h2).size()
		replay.apply_state(early, seat_map(server))
		seen.a_h1 = UP.choices(h1).duplicate()
		seen.a_open = replay.offer_of(h1).size()
		replay.apply_state(final, seat_map(server))
		seen.c_h2 = UP.choices(h2).duplicate()
	check("a replay: starting at frame B alone shows the Boarder's pick and the Lookout's open offer; a scrub back to frame A shows no pick and an open offer; forward to frame C shows the Lookout's role card",
		seen.size() == 6 and seen.b_h1 == want[h1] and seen.b_h2.is_empty() and seen.b_open == 2 and seen.a_h1.is_empty() and seen.a_open == 2 and seen.c_h2 == want[h2],
		"%s (offer of h2 was %s)" % [str(seen), ids(offer_h2)])
	# the bytes: one event carries a row per unit; the base build's carries the crews' picks only
	var rows: Array = final.get("seats", [])
	check("the state event's bytes carry one row per unit (%d seats): its two picks and its open offer" % units.size(),
		rows.size() == units.size() and rows.all(func(r: Array) -> bool: return r.size() == 3),
		"rows %d, keys %s" % [rows.size(), str(final.keys())])
	server.free()
	await unboot()
