extends "res://tests/lib/net_case.gd"
# The server leak soak (feature leaks, 2026-11-25): a tool, not a registered suite (it runs about 30 minutes).
# The room host as the deploy runs it (tools/server/Dockerfile: room_host_main.gd, transport=ws), its room child (the
# match server, which outlives every match through reload_current_scene), bots in every seat, matches back to back
# on the rotation. A real client (a NetClient process) joins through the host and leaves politely `joins` times, so
# the per-peer join and leave paths run on both processes.
# Every SAMPLE_S wall seconds: VmRSS of the host from /proc. The room's series come from its own report file, read once
# at the end (a stats row a second: Godot's objects, nodes, resources, static memory, its VmRSS, the match id and clock).
# Reading the room's last row live gave -1 rows after ~270 s in the first soaks (agent 5, 2026-11-26).
# Bars, as tests/suites/leak_soak.gd has them:
#   1. in each full match the room's counters and RSS do not trend: the slope of the last 60 % is under 1 %/min;
#   2. match starts (main's ruling 4, 2026-11-25): the floor of each counter 20-40 s into a match, from match 2 on (match
#      1 is the warm-up), against the first start from match 2 on that played the same map (objects depend on the map):
#      objects within 5 %, static memory under 1 MB a match, RSS, nodes and resources within 2 %;
#   3. the host's RSS after the last leave equals it after the first leave within 2 %.
#   args: minutes=30  joins=6  client_s=100  rotate=1 (0: every match on the first map)  min_matches=3
#         replay=<room-room1.jsonl>: only the room bars, on an earlier run's report
# Run: cd <lane> && timeout 2700 godot --headless --path . --script tools/leak/server_soak.gd -- minutes=30

const ENTRY := "res://scripts/rooms/room_host_main.gd"
const SAMPLE_S := 10.0
const SLOPE_PCT_MIN := 1.0
const SAME_PCT := 2.0
const OBJECTS_START_PCT := 5.0 # the leak_soak door bar (same-map spread ~1.9 %)
const STATIC_MB_MATCH := 1.0
const KEYS := ["rss_mb", "objects", "nodes", "resources", "static_mb"]

var host_rows: Array = [] # {t, rss_mb, connected}
var room_rows: Array = [] # {match_id, match_s, rss_mb, objects, nodes, resources, static_mb, humans}: the room's stats rows
var room_maps: Dictionary = {} # match_id -> map
var leaves: Array = [] # host RSS samples taken 15 s after each client left

func run() -> void:
	var minutes: float = float(arg("minutes", 30))
	var joins: int = int(arg("joins", 6))
	var client_s: int = int(arg("client_s", 100))
	timeout_sec = minutes * 60.0 + 240.0
	if str(arg("replay", "")) != "": # the bars on an earlier run's room report, no processes (the joins are taken as given)
		_read_room(str(arg("replay", "")))
		_report(joins, "")
		return
	net_setup("leak-server")
	var lo := 9700 + 20 * int(OS.get_environment("TF_SLOT").to_int())
	var port := free_port(lo, lo + 1)
	if not check("a free port for the host in %d-%d" % [lo, lo + 1], port > 0):
		return
	var prefix := work_dir.path_join("room")
	var hp := spawn_program("host", ["env", "TF_MAX_ROOMS=1", OS.get_executable_path(), "--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--script", ENTRY, "--", "port=%d" % port, "bind=127.0.0.1", "transport=ws", "room_ports=%d-%d" % [lo + 10, lo + 17],
		"room_idle_s=%d" % int(minutes * 60 + 600), "stats_log=10", "rotate=%s" % str(arg("rotate", 1)), "quit_after=%d" % int(timeout_sec + 30),
		"report=" + work_dir.path_join("host.jsonl"), "room_report=" + prefix, "room_log=" + prefix])
	hp["report"] = work_dir.path_join("host.jsonl")
	var up := await wait_for(hp, func(r: Dictionary) -> bool: return r.get("event") == "listening", 90.0)
	if not check("the room host listens on %d" % port, not up.is_empty()):
		return
	var start_ms := Time.get_ticks_msec()
	var end_ms := start_ms + int(minutes * 60000.0)
	var gap_ms := (end_ms - start_ms) / maxi(1, joins)
	var joined := 0
	var client: Dictionary = {}
	var client_until := 0
	var room_pid := 0
	var room_proc := {} # not procs.back(): each client joins procs after the room (the first soak read client rows as the room's)
	var next_sample := 0
	while Time.get_ticks_msec() < end_ms:
		var now := Time.get_ticks_msec()
		if client.is_empty() and joined < joins and now >= start_ms + joined * gap_ms + 5000:
			joined += 1
			client = start_client(port, ["name=Leak%d" % joined, "pool=pointer", "quit_after=%d" % client_s], "client%d" % joined)
			client_until = now + (client_s + 30) * 1000
		if not client.is_empty() and (not alive(client) or now > client_until):
			stop(client)
			print("LEAK client %d left at %.0f s; seated %s" % [joined, (now - start_ms) / 1000.0, _seated(client)])
			client = {}
			await wall_wait(15.0)
			leaves.append({"t": (Time.get_ticks_msec() - start_ms) / 1000.0, "rss_mb": rss_mb(hp.pid)})
		if room_pid == 0:
			var opened := events(hp, "room_open")
			if not opened.is_empty():
				room_pid = int(opened[0].pid)
				room_proc = {"pid": room_pid, "log": "%s-room%d.log" % [prefix, int(opened[0].room)], "report": "%s-room%d.jsonl" % [prefix, int(opened[0].room)], "name": "room"}
				procs.append(room_proc)
		if now >= next_sample:
			next_sample = now + int(SAMPLE_S * 1000.0)
			var t := (now - start_ms) / 1000.0
			host_rows.append({"t": t, "rss_mb": rss_mb(hp.pid), "connected": not client.is_empty()})
		await wall_wait(1.0)
	if not room_proc.is_empty():
		_read_room(room_proc.report)
	_report(joined, prefix)
	stop_all()

func rss_mb(pid: int) -> float:
	var f := FileAccess.open("/proc/%d/status" % pid, FileAccess.READ)
	while f != null and not f.eof_reached():
		var row := f.get_line()
		if row.begins_with("VmRSS:"):
			return row.split(" ", false)[1].to_float() / 1024.0
	return -1.0

func _seated(c: Dictionary) -> String:
	var seat := -1
	for row: Dictionary in events(c, "stats"):
		seat = maxi(seat, int(row.get("seat", -1)))
	return "seat %d" % seat

## The room's stats rows (in a match: match_id >= 1, clock >= 0) and the map of each match, from its report file
func _read_room(path: String) -> void:
	var f := FileAccess.open(path, FileAccess.READ)
	while f != null and not f.eof_reached():
		var row = JSON.parse_string(f.get_line())
		if not (row is Dictionary):
			continue
		if row.get("event") == "match":
			room_maps[int(row.get("match_id", -1))] = str(row.get("map", "?"))
		elif row.get("event") == "stats" and int(row.get("match_id", -1)) >= 1 and float(row.get("match_s", -1.0)) >= 0.0 and row.has("objects"):
			room_rows.append({"match_id": int(row.match_id), "match_s": float(row.match_s), "rss_mb": float(row.get("mem_mb", -1.0)),
				"objects": float(row.objects), "nodes": float(row.nodes), "resources": float(row.resources), "static_mb": float(row.static_mb),
				"humans": int(row.get("humans", 0))})

func _report(joined: int, _prefix: String) -> void:
	var ids: Array = []
	for r in room_rows:
		if not ids.has(r.match_id):
			ids.append(r.match_id)
	print("LEAK host rss: %s" % " ".join(host_rows.map(func(r: Dictionary) -> String: return ("C" if r.connected else "") + "%.0f" % r.rss_mb)))
	print("LEAK room: %d stats rows, matches %s" % [room_rows.size(), ", ".join(ids.map(func(id: int) -> String: return "%d %s (%.0f s)" % [id, room_maps.get(id, "?"), _rows(id).back().match_s]))])
	for key: String in KEYS: # a row a minute of each match, then the start floor
		for id in ids:
			var rows := _rows(id).filter(func(r: Dictionary) -> bool: return int(r.match_s) % 60 == 0)
			print("LEAK room %s M%d: %s" % [key, id, " ".join(rows.map(func(r: Dictionary) -> String: return "%.1f" % r[key] if key in ["rss_mb", "static_mb"] else "%d" % int(r[key])))])
	check("the soak saw %d joins and leaves of a real client, and at least %d matches on the room (%d)" % [joined, int(arg("min_matches", 3)), ids.size()], joined >= 5 and ids.size() >= int(arg("min_matches", 3)))
	# a full match: neither the first (it began before sampling) nor the last (still running) one
	var full := ids.slice(1, ids.size() - 1)
	for key: String in KEYS:
		var worst := -INF
		for id in full:
			var rows := _rows(id)
			if rows.size() < 60:
				continue
			var t1: float = rows.back().match_s
			var tail := rows.filter(func(r: Dictionary) -> bool: return r.match_s >= 0.4 * t1)
			var sl: float = preload("res://tests/suites/leak_soak.gd").slope_pct_min(tail.map(func(r: Dictionary) -> float: return r.match_s), tail.map(func(r: Dictionary) -> float: return r[key]))
			metric("room_slope_%s_m%d_pct_min" % [key, id], sl)
			worst = maxf(worst, sl)
		check("room: in a match, %s does not trend up: slope of the last 60 %% under %.0f %%/min (%d full matches)" % [key, SLOPE_PCT_MIN, full.size()], worst < SLOPE_PCT_MIN and full.size() >= 1, "worst %+.2f %%/min" % worst)
	# match starts from match 2 on, each against the first start from match 2 on that played the same map
	var starts := ids.slice(1).filter(func(id: int) -> bool: return _early(id, "objects") > 0.0)
	for key: String in KEYS:
		print("LEAK room start %s (floor 20-40 s): %s" % [key, " ".join(ids.map(func(id: int) -> String: return "M%d %s:%.1f" % [id, room_maps.get(id, "?"), _early(id, key)]))])
		var pairs := 0
		var worst := -INF
		var worst_txt := "-"
		for id in starts:
			var base: int = starts.filter(func(b: int) -> bool: return room_maps.get(b, "?") == room_maps.get(id, "?"))[0]
			if base == id:
				continue
			pairs += 1
			var a := _early(base, key)
			var b := _early(id, key)
			var v := (b - a) / float(id - base) if key == "static_mb" else (b - a) / maxf(absf(a), 1.0) * 100.0
			metric("room_start_%s_m%d" % [key, id], v)
			if v > worst:
				worst = v
				worst_txt = "M%d %.1f -> M%d %.1f" % [base, a, id, b]
		var bar := STATIC_MB_MATCH if key == "static_mb" else (OBJECTS_START_PCT if key == "objects" else SAME_PCT)
		var unit := "MB a match" if key == "static_mb" else "%"
		check("room: %s at the start of a match from match 2 on, against the same map's first start: under %.0f %s (%d pairs)" % [key, bar, unit, pairs],
			pairs >= 1 and worst < bar, "worst %+.2f %s, %s" % [worst, unit, worst_txt])
	if leaves.size() >= 2:
		var pct: float = (leaves.back().rss_mb - leaves[0].rss_mb) / leaves[0].rss_mb * 100.0
		metric("host_rss_between_leaves_pct", pct)
		check("host: RSS after the last leave equals it after the first within %.0f %% (%d leaves)" % [SAME_PCT, leaves.size()], pct < SAME_PCT, "%.1f -> %.1f MB (%+.2f %%)" % [leaves[0].rss_mb, leaves.back().rss_mb, pct])

func _rows(id: int) -> Array:
	return room_rows.filter(func(r: Dictionary) -> bool: return r.match_id == id)

## The floor of a key 20-40 s into a match (the door's analogue on a server: after the reload, before the fight)
func _early(id: int, key: String) -> float:
	var rows := _rows(id).filter(func(r: Dictionary) -> bool: return r.match_s >= 20.0 and r.match_s <= 40.0)
	if rows.is_empty():
		return -1.0
	return rows.map(func(r: Dictionary) -> float: return r[key]).min()
