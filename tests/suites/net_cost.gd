extends "res://tests/lib/net_case.gd"
# What a whole match costs the server, measured over a whole match: the lean headless server plays one match of
# bots as fast as the CPU allows (--fixed-fps 60, no frame cap), and its CPU seconds over the match's seconds are
# the vCPU a match holds in real time. (A real-time window of a minute or two swings 0.12-0.34 vCPU with the
# match's phase: bots running to the flags cost little, the first big fight a lot.) Clients add the snapshot work,
# measured in real time by net_session.

const TARGET_VCPU: float = 0.25
const HUMANS: int = 8
## Eight humans against ten bots: the same ten bodies, plus 480 commands and 160 personal snapshots a second
## (measured 1.8-2.2 times). Above this a human costs far more than a bot and the server's packet path has got slow.
const HUMANS_OVER_BOTS: float = 2.6

func run() -> void:
	timeout_sec = 330.0
	net_setup("cost")
	var port := free_port(Ports.at(9085), Ports.at(9089))
	if not check("a free port in 9085-9089", port > 0):
		return
	# quit_after counts the game's own seconds, which run about ten times faster than the wall here: 1500 of them is
	# longer than any match and a few wall minutes at most
	if arg("humans_only", 0) == 1: # by hand: only the eight-human part
		await _eight_humans(port, -1.0)
		stop_all()
		return
	var server := spawn("server_fast", ["server", "port=%d" % port, "map=cove", "max_fps=0", "quit_after=1500"], ["--fixed-fps", "60"])
	var done := await wait_for(server, func(r: Dictionary) -> bool: return r.get("event") == "stats" and r.get("over", false), 240.0)
	if not check("the server played a whole match (%.0f s of match)" % done.get("match_s", 0.0), not done.is_empty() and done.get("match_s", 0.0) > 240.0):
		stop_all()
		return
	var per_match: float = done.match_cpu_s / done.match_s
	metric("server_vcpu_per_match", per_match)
	metric("server_cpu_ms_per_tick_over_match", per_match * 1000.0 / 60.0)
	metric("match_seconds", done.match_s)
	cpu_check("a whole match of 10 units costs the server under %.2f vCPU in real time: %.3f (%.1f CPU s over a %.0f s match, %.2f ms a tick)" % [
		TARGET_VCPU, per_match, done.match_cpu_s, done.match_s, per_match * 1000.0 / 60.0], per_match, TARGET_VCPU)
	# memory: a leak shows over a whole match (sounds played under the lean match's disabled nodes grew 75 MB a minute)
	var mem: Array = events(server, "stats").filter(func(r: Dictionary) -> bool: return r.get("match_s", 0.0) >= 30.0 and r.has("mem_mb"))
	if check("the server reports its memory (%d samples)" % mem.size(), mem.size() >= 2):
		var grew: float = mem.back().mem_mb - mem.front().mem_mb
		metric("server_mem_growth_mb_over_match", grew)
		check("the server's memory stays flat over the match: %+.0f MB from %.0f s to %.0f s of match (%.0f MB)" % [grew, mem.front().match_s, mem.back().match_s, mem.back().mem_mb],
			grew < 40.0)
	stop(server)
	await _eight_humans(port, per_match)
	stop_all()
	await wall_wait(0.5)
	check_logs_clean()

# The exit test's head count (PRD 8, phase 2): eight humans and two bots, in real time. Each human costs the server
# its commands (60 a second, run with the client's own step), its own snapshot section and, when it fires, a rewind.
# `bots_only`: what the bots-only match just cost (the two are measured a minute apart, under the same machine load,
# so their ratio does not depend on how crowded the machine is).
func _eight_humans(port: int, bots_only: float) -> void:
	# `-- transport=ws` measures the same on the WebSocket alone (where WebRTC is installed the clients take it)
	var wire := "transport=" + str(arg("transport", "auto"))
	var server := start_server(port, [], "server_8_humans")
	var up := await wait_for(server, func(r: Dictionary) -> bool: return r.get("event") == "listening", 60.0)
	if not check("a real-time server for %d humans listens" % HUMANS, not up.is_empty()):
		return
	for i in HUMANS:
		start_client(port, ["name=Human%d" % (i + 1), "team=%s" % ("blue" if i % 2 == 0 else "red"), "pilot=walk", "pilot_seed=%d" % (i + 1), wire], "human_%d" % (i + 1))
	var full := await wait_for(server, func(r: Dictionary) -> bool: return r.get("event") == "stats" and r.get("humans") == HUMANS, 90.0)
	if not check("%d humans are seated beside 2 bots (%d brains run)" % [HUMANS, full.get("brains_on", -1)], not full.is_empty() and full.get("brains_on", -1) == 10 - HUMANS):
		return
	await wall_wait(20.0)
	var busy := events(server, "stats").filter(func(r: Dictionary) -> bool: return r.get("humans", 0) == HUMANS and r.get("vcpu", -1.0) >= 0.0)
	var vcpu: Array = busy.map(func(r: Dictionary) -> float: return r.vcpu)
	var channels := {}
	for p: Dictionary in last_stats(server).get("peers", {}).values():
		channels[p.get("channel", "?")] = channels.get(p.get("channel", "?"), 0) + 1
	print("INFO  the %d humans' game packets: %s" % [HUMANS, str(channels)])
	var parts := {}
	for r: Dictionary in busy:
		for part: String in r.get("own_ms_per_tick", {}):
			parts[part] = parts.get(part, 0.0) + r.own_ms_per_tick[part] / busy.size()
	print("INFO  the netcode's own share of a tick (wall ms): %s; the whole physics frame %.2f ms" % [str(parts), mean(busy.map(func(r: Dictionary) -> float: return r.tick_ms_mean))])
	for part: String in parts:
		metric("server_own_ms_per_tick_8_humans_" + part, parts[part])
	metric("server_vcpu_8_humans", mean(vcpu))
	metric("server_cpu_ms_per_tick_8_humans", mean(vcpu) * 1000.0 / 60.0)
	cpu_check("with %d humans the server stays under %.2f vCPU: %.3f over %d s (%.2f ms of CPU a tick)" % [HUMANS, TARGET_VCPU, mean(vcpu), vcpu.size(), mean(vcpu) * 1000.0 / 60.0],
		mean(vcpu), TARGET_VCPU, vcpu.size() >= 12)
	# the M7 row, "net_cost under 0.25 vCPU a room with culling" (feature rooms5): the cost above is a room with rule 5 on -
	# the server left enemies out of the humans' snapshots while it was measured, none wrongly (NetCull's audit, the
	# stats row's peers[].cull = [left out, wrongly]). Judged alone at the integration end, not under load.
	var culls: Array = last_stats(server).get("peers", {}).values().map(func(p: Dictionary) -> Array: return p.get("cull", [0, 0]))
	var left_out: int = culls.reduce(func(a: int, c: Array) -> int: return a + int(c[0]), 0)
	var wrongly: int = culls.reduce(func(a: int, c: Array) -> int: return a + int(c[1]), 0)
	metric("server_cull_rows_left_out_8_humans", left_out)
	check("the cost above is a room with culling (rule 5): %d enemy rows left out of the %d humans' snapshots, %d wrongly" % [left_out, HUMANS, wrongly],
		culls.size() == HUMANS and left_out > 0 and wrongly == 0)
	if bots_only > 0.0:
		metric("server_cost_8_humans_over_bots_only", mean(vcpu) / bots_only)
		check("%d humans cost the server under %.1f times a bots-only match (%.2f times: %.3f against %.3f vCPU, same machine load)" % [HUMANS, HUMANS_OVER_BOTS, mean(vcpu) / bots_only, mean(vcpu), bots_only],
			vcpu.size() >= 12 and mean(vcpu) / bots_only < HUMANS_OVER_BOTS)
	var last := last_stats(server)
	check("every one of them is still being answered (commands confirmed for all %d)" % HUMANS,
		last.get("peers", {}).size() == HUMANS and last.get("peers", {}).values().all(func(p: Dictionary) -> bool: return p.get("last_seq", 0) > 600))
