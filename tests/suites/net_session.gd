extends "res://tests/lib/net_case.gd"
# A real server and real clients on localhost with no added delay: join, play, leave, rejoin; a joiner takes a bot's
# body and the bot gets it back (both when the connection drops and when the client says goodbye); the own
# unit's prediction agrees with the server; and what the server costs (CPU, ms per tick) and what a client
# sends and receives, with 8 bots playing the real match beside the two humans.

func run() -> void:
	timeout_sec = 170.0
	net_setup("session")
	var port := free_port(Ports.at(9080), Ports.at(9084))
	if not check("a free port in 9080-9084", port > 0):
		return
	var server := start_server(port, ["stats_log=5"])
	var up := await wait_for(server, func(r: Dictionary) -> bool: return r.get("event") == "listening", 60.0)
	if not check("the server boots headless and listens on %d" % port, not up.is_empty()):
		return
	# a second server, on the other map, whose matches last 26 s: its client is killed once (death, killcam, respawn;
	# immortal=1 keeps the bots from killing her a second time), then the next match starts on the next map of the
	# rotation and the client follows it
	var port2 := free_port(port + 1, Ports.at(9084))
	# It listens where bind= says (127.0.0.2 here: another address of this machine; 0.0.0.0 would be the whole LAN)
	var short := start_server(port2, ["match_seconds=26", "map=lighthouse", "test_kill=3", "immortal=1", "bind=127.0.0.2"], "server_short_match") if port2 > 0 else {}
	var ann := start_client(port, ["name=Ann", "pilot=walk", "team=blue"], "ann")
	var bob := start_client(port, ["name=Bob", "pilot=walk", "team=red", "pilot_seed=2", "quit_after=40"], "bob")
	var ann_seat := await wait_for(server, func(r: Dictionary) -> bool: return r.get("event") == "seated" and r.get("name") == "Ann", 60.0)
	var bob_seat := await wait_for(server, func(r: Dictionary) -> bool: return r.get("event") == "seated" and r.get("name") == "Bob", 30.0)
	check("Ann joins mid-match and takes over a blue bot (%s)" % ann_seat.get("bot", "?"), ann_seat.get("team", -1) == 0 and str(ann_seat.get("bot", "")) != "")
	check("Bob joins and takes over a red bot (%s)" % bob_seat.get("bot", "?"), bob_seat.get("team", -1) == 1 and str(bob_seat.get("bot", "")) != "")
	var both := await wait_for(server, func(r: Dictionary) -> bool: return r.get("event") == "stats" and r.get("humans") == 2, 10.0)
	check("with two humans seated, 8 bot brains run: the two bodies' AI is off", both.get("brains_on", -1) == 8, str(both.get("brains_on")))

	check("the main server (no bind option) listens on 127.0.0.1 only: 127.0.0.2:%d refuses" % port, accepts("127.0.0.1", port) and not accepts("127.0.0.2", port))
	if port2 > 0:
		await wait_for(short, func(r: Dictionary) -> bool: return r.get("event") == "listening", 30.0)
		check("the server started with bind=127.0.0.2 listens there and not on 127.0.0.1", accepts("127.0.0.2", port2) and not accepts("127.0.0.1", port2))
	var cleo := start_client(port2, ["name=Cleo", "pilot=walk", "map=cove", "stay=1"], "cleo", "127.0.0.2") if port2 > 0 else {} # she taps Stay
	await wall_wait(14.0) # play
	var a := last_stats(ann)
	check("Ann's client gets 20 snapshots a second (%.1f)" % (a.get("snaps", 0) / maxf(1.0, a.get("since_join_s", 1.0))), a.get("snaps", 0) / maxf(1.0, a.get("since_join_s", 1.0)) > 17.0)
	check("Ann sees all 10 units", a.get("units", 0) == 10)
	check("Ann's HUD shows the ping and her frame rate (%s)" % a.get("hud_ping", "-"), str(a.get("hud_ping", "")).begins_with("Ping ")
		and str(a.get("hud_ping", "")).contains(" ms") and str(a.get("hud_ping", "")).ends_with(" fps"))
	# the console names Ann by the name the server gave her ("Ann" is only her test label: scripts/safety/)
	var ann_name := str(ann_seat.get("given_name", "Ann"))
	var said := Array(FileAccess.get_file_as_string(server.log).split("\n")).filter(func(l: String) -> bool: return l.contains("[net server] stats ") and l.contains("| %s: ping " % ann_name))
	var ann_line := str(said.back()) if not said.is_empty() else ""
	check("the server's console has a stats line with Ann's ping and fps as her client measured them (%s)" % ann_line.get_slice("| %s: " % ann_name, 1).get_slice(" |", 0),
		RegEx.create_from_string("\\| %s: ping \\d+ ms, \\d+ fps \\(low \\d+\\), silent \\d+ ms, lost \\d+" % ann_name).search(ann_line) != null
		and ann_line.contains("tick p95 ") and ann_line.contains(" MB"), ann_line)
	metric("pred_err_p95_m_0ms", a.get("pred_err_p95", 9.0))
	metric("pred_err_p99_m_0ms", a.get("pred_err_p99", 9.0))
	metric("pred_err_max_m_0ms", a.get("pred_err_max", 9.0))
	metric("rtt_ms_0ms", a.get("rtt_ms", -1.0))
	check("at 0 ms the client's own position and the server's agree within 2 cm (p99 %.4f m over %d snapshots)" % [a.get("pred_err_p99", 9.0), a.get("pred_err_n", 0)],
		a.get("pred_err_n", 0) > 200 and a.get("pred_err_p99", 9.0) < 0.02)
	check("Ann moved (her own walk loop, %d commands sent)" % a.get("seq", 0), a.get("seq", 0) > 600)
	var bob_now := last_stats(bob)
	check("Bob's prediction agrees too (p99 %.4f m)" % bob_now.get("pred_err_p99", 9.0), bob_now.get("pred_err_n", 0) > 200 and bob_now.get("pred_err_p99", 9.0) < 0.02)

	# the connection drops (the process is killed): the seat goes back to its bot
	var ann_rate := _rates(ann)
	stop(ann)
	var dropped := await wait_for(server, func(r: Dictionary) -> bool: return r.get("event") == "left" and r.get("seat") == ann_seat.get("seat"), 10.0)
	check("Ann's connection drops: her body goes back to its bot %s" % ann_seat.get("bot", "?"), dropped.get("bot", "") == ann_seat.get("bot", "-"))
	var after_drop := await wait_for(server, func(r: Dictionary) -> bool: return r.get("event") == "stats" and r.get("humans") == 1 and r.ms > dropped.get("ms", 0), 5.0)
	check("and that bot's brain runs again (9 brains)", after_drop.get("brains_on", -1) == 9, str(after_drop.get("brains_on")))

	# rejoin
	var ann2 := start_client(port, ["name=Ann", "pilot=walk", "team=blue", "pilot_seed=3"], "ann_again")
	var again := await wait_for(server, func(r: Dictionary) -> bool: return r.get("event") == "seated" and r.get("name") == "Ann" and r.get("peer") != ann_seat.get("peer"), 60.0)
	check("Ann rejoins and takes over a blue bot again (%s)" % again.get("bot", "?"), again.get("team", -1) == 0)
	# 6 s of play on the client's own clock from its first confirmed command: the time before it (a cold process start,
	# a map load and the seat's body placed, 3 to 16 s on a busy runner) is the machine's, not the rejoin's. A rejoin
	# that never plays still fails (nothing confirmed within 30 s).
	var first := await wait_for(ann2, func(r: Dictionary) -> bool: return r.get("event") == "stats" and r.get("acked", 0) > 0, 30.0)
	var a2 := await wait_for(ann2, func(r: Dictionary) -> bool: return r.get("event") == "stats" and first.has("ms") and r.ms >= first.ms + 6000, 30.0) if first.has("ms") else {}
	check("the rejoined client plays: snapshots in, its commands confirmed (6 s from its first confirmed command: %d snapshots, %d confirmed)" % [a2.get("snaps", 0), a2.get("acked", 0)],
		a2.get("snaps", 0) > 60 and a2.get("acked", 0) > 200)

	# a polite goodbye: Bob's client leaves on its own timer and says BYE
	var bob_left := await wait_for(server, func(r: Dictionary) -> bool: return r.get("event") == "left" and r.get("seat") == bob_seat.get("seat"), 30.0)
	check("Bob says goodbye: his body goes back to its bot %s" % bob_seat.get("bot", "?"), bob_left.get("bot", "") == bob_seat.get("bot", "-"))

	# the next match: the short server ended its first at 26 s and starts the next 10 s later; Cleo tapped Stay and follows
	if short.is_empty():
		check("a second free port for the short-match server", false)
	else:
		_map_and_killcam(short, cleo)
		var next_map := String(MapRegistry.next_id(&"lighthouse"))  # the rotation, not a name: a new map moves it
		var second := await wait_for(short, func(r: Dictionary) -> bool: return r.get("event") == "match" and r.get("match_id") == 2, 30.0)
		check("after a match ends the server starts the next one by itself, on the next map of the rotation (%s)" % second.get("map", "?"),
			not second.is_empty() and second.get("map") == next_map)
		check("a server match carries no killcam, finish replay or replay ring (nobody watches it)", second.get("viewer_nodes", ["?"]) == [], str(second.get("viewer_nodes")))
		var follows := await wait_for(cleo, func(r: Dictionary) -> bool: return r.get("event") == "welcome" and r.get("match_id") == 2, 10.0)
		check("the client is seated in the next match without reconnecting", not follows.is_empty())
		await wall_wait(4.0)
		var c := last_stats(cleo)
		check("and plays on in it: match 2 on %s, 10 units, its commands confirmed" % next_map, c.get("match_id") == 2 and c.get("map") == next_map and c.get("units") == 10 and c.get("acked", 0) > 100 and not c.get("lost", true),
			"match %s map %s units %s acked %s" % [c.get("match_id"), c.get("map"), c.get("units"), c.get("acked")])

	# cost: the server with two humans and eight bots playing the real match
	var busy := events(server, "stats").filter(func(r: Dictionary) -> bool: return r.get("humans", 0) >= 1 and r.get("vcpu", -1.0) >= 0.0)
	var vcpu: Array = busy.map(func(r: Dictionary) -> float: return r.vcpu)
	var cpu_ms: Array = busy.map(func(r: Dictionary) -> float: return r.cpu_ms_per_tick)
	var wall_ms: Array = busy.map(func(r: Dictionary) -> float: return r.tick_ms_mean)
	metric("server_vcpu_mean", mean(vcpu))
	metric("server_cpu_ms_per_tick", mean(cpu_ms))
	metric("server_physics_frame_wall_ms", mean(wall_ms))
	cpu_check("the server uses under 0.25 vCPU for the match (mean %.3f over %d s, 8 bots + humans; %.2f ms of CPU a tick, 4.2 is a quarter of a core)" % [mean(vcpu), vcpu.size(), mean(cpu_ms)],
		mean(vcpu), 0.25, vcpu.size() >= 10)
	metric("down_bytes_per_s_0ms", ann_rate.down)
	metric("up_bytes_per_s_0ms", ann_rate.up)
	metric("down_bytes_per_s_0ms_framed", ann_rate.down_framed)
	metric("up_bytes_per_s_0ms_framed", ann_rate.up_framed)
	check("a client receives under 20 kB/s of game data (%.0f B/s; %.0f with the framing of the wire it took)" % [ann_rate.down, ann_rate.down_framed], ann_rate.down > 1000.0 and ann_rate.down < 20000.0)
	check("a client sends under 4 kB/s of game data (%.0f B/s; %.0f with the framing of the wire it took)" % [ann_rate.up, ann_rate.up_framed], ann_rate.up > 500.0 and ann_rate.up < 4000.0)
	# the server goes away: the client says so on its HUD
	stop(server)
	var gone := await wait_for(ann2, func(r: Dictionary) -> bool: return r.get("event") == "stats" and r.get("lost", false) and r.get("hud_lost", false), 8.0)
	check("the server stops: the client's HUD shows \"Connection lost\" within 4 s", not gone.is_empty())
	stop_all()
	await wall_wait(0.5)
	check_logs_clean()

# Cleo's first match, on the server's map: she started on the Cove (her own command line says so), the server plays
# Lighthouse Point. Three seconds in an enemy kills her: the killcam plays over the hidden live match and is over
# before she is back.
func _map_and_killcam(short: Dictionary, cleo: Dictionary) -> void:
	var first: Dictionary = {}
	for r: Dictionary in events(short, "match"):
		if r.get("match_id") == 1:
			first = r
	check("the short server plays its first match on Lighthouse Point (map=lighthouse)", first.get("map") == "lighthouse", str(first.get("map")))
	var welcome: Dictionary = {}
	for r: Dictionary in events(cleo, "welcome"):
		if r.get("match_id") == 1:
			welcome = r
	check("WELCOME names the map; the client had loaded %s and loads the server's instead" % welcome.get("was_on", "?"),
		welcome.get("map") == "lighthouse" and welcome.get("was_on") == "cove")
	var in_first := events(cleo, "stats").filter(func(r: Dictionary) -> bool: return r.get("match_id") == 1 and r.get("seat", -1) >= 0)
	if not check("Cleo played the first match (%d reports)" % in_first.size(), in_first.size() >= 8):
		return
	var end: Dictionary = in_first.back()
	check("on the server's map: Lighthouse Point, all 10 units", end.get("map") == "lighthouse" and end.get("units") == 10, "%s, %s units" % [end.get("map"), end.get("units")])
	metric("pred_err_p99_m_lighthouse", end.get("pred_err_p99", 9.0))
	check("prediction agrees with the server on that map too: the same ground under both (p99 %.4f m over %d snapshots)" % [end.get("pred_err_p99", 9.0), end.get("pred_err_n", 0)],
		end.get("pred_err_n", 0) > 100 and end.get("pred_err_p99", 9.0) < 0.02)
	check("the server's test kill reached the client: one death, then one respawn", end.get("own_deaths") == 1 and end.get("own_respawns") == 1 and end.get("own_alive", false),
		"deaths %s respawns %s alive %s" % [end.get("own_deaths"), end.get("own_respawns"), end.get("own_alive")])
	check("the killcam played once and was over before the respawn", end.get("killcams_started") == 1 and end.get("killcams_ended") == 1 and not end.get("killcam_active", true),
		"started %s ended %s" % [end.get("killcams_started"), end.get("killcams_ended")])
	var during := in_first.filter(func(r: Dictionary) -> bool: return r.get("killcam_active", false))
	check("it ran for seconds, not a frame (%d one-second reports saw it)" % during.size(), during.size() >= 2)
	check("while it ran no live unit was drawn behind it (the snapshots kept coming, the puppets stayed hidden)", end.get("killcam_live_drawn_max", 99) == 0, str(end.get("killcam_live_drawn_max")))
	# feature rooms5, net_cheat rule 5: the server leaves out an enemy the client can neither see nor hear, and the client
	# hides it. So the client knows the whole live match again: each unit drawn, or hidden because the snapshot left it out
	check("afterwards the live match is drawn again: all 10 units, drawn or hidden by rule 5", int(end.get("units_drawn", -1)) + int(end.get("units_culled", -1)) == 10,
		"%s drawn + %s hidden by rule 5" % [end.get("units_drawn"), end.get("units_culled")])
	var audit := _cull_audit(short, "Cleo", 1)
	check("every unit rule 5 hid is an enemy out of sight and beyond hearing (client: %s of %s hidden are teammates; server: %s of %s left out were a teammate, a body, within %.0f m or in a clear line from the eye)"
			% [end.get("culled_teammates"), end.get("units_culled"), audit[1], audit[0], NetCull.HEAR_M],
		end.get("culled_teammates", -1) == 0 and audit[0] >= 0 and audit[1] == 0)

## The server's rule 5 audit of player `who` in match `match_id`: [unit rows left out, left out wrongly] ([-1, -1] when absent)
func _cull_audit(server: Dictionary, who: String, match_id: int) -> Array:
	var out := [-1, -1]
	for r: Dictionary in events(server, "stats"):
		if r.get("match_id") != match_id:
			continue
		for p: Dictionary in r.get("peers", {}).values():
			if p.get("name") == who and p.has("cull"):
				out = [int(p.cull[0]), int(p.cull[1])]
	return out

## Bytes a second one client sent and received, from the first to the last of its seated reports
func _rates(proc: Dictionary) -> Dictionary:
	var seated := events(proc, "stats").filter(func(r: Dictionary) -> bool: return r.get("seat", -1) >= 0 and r.get("bytes", {}).has("recv_payload"))
	if seated.size() < 3:
		return {"down": -1.0, "up": -1.0, "down_framed": -1.0, "up_framed": -1.0}
	var first: Dictionary = seated[1]
	var last: Dictionary = seated.back()
	var dt: float = (last.ms - first.ms) / 1000.0
	return {"down": (last.bytes.recv_payload - first.bytes.recv_payload) / dt, "up": (last.bytes.sent_payload - first.bytes.sent_payload) / dt,
		"down_framed": (last.bytes.recv_bytes - first.bytes.recv_bytes) / dt, "up_framed": (last.bytes.sent_bytes - first.bytes.sent_bytes) / dt}
