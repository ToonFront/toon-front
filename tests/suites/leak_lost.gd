extends "res://tests/lib/net_case.gd"
# A client whose server dies mid-match (lane websoak, 2026-11-27). An online browser tab that lost its server sat in
# the dead match for 29 minutes: "Connection lost" on screen, no way back but a reload, and its wasm heap grew 4.7 MB
# a minute (NetClient._predicted: one entry a physics tick, trimmed only at an ack). A local server and one real
# client (pilot=walk); the server is killed by its PID once the client plays.
#   0 the client notices: its HUD says "Connection lost" within 10 s of the last server packet
#   1 and goes back to the door by itself within 15 s of the kill (the lost_home branch ran; the process lives on
#     with a clean console)
#   2 while it waits it keeps at most 600 predictions (10 s at 60 Hz), not one a tick

const HOME_BAR_S := 15.0
const NOTICE_BAR_S := 10.0

func run() -> void:
	timeout_sec = 90.0
	net_setup("leak-lost")
	var port := free_port(Ports.at(9240), Ports.at(9243))
	if not check("a free port in 9240-9243", port > 0):
		return
	var server := start_server(port, ["stats_log=5"])
	var up := await wait_for(server, func(r: Dictionary) -> bool: return r.get("event") == "listening", 20.0)
	if not check("the server boots headless and listens on %d" % port, not up.is_empty()):
		stop_all()
		return
	var ann := start_client(port, ["name=Ann", "pilot=walk", "team=blue"], "ann")
	var playing := await wait_for(ann, func(r: Dictionary) -> bool: return r.get("event") == "stats" and r.get("snaps", 0) > 60 and r.get("acked", 0) > 60, 45.0)
	if not check("the client plays: snapshots in, its commands confirmed", not playing.is_empty(), str(last_stats(ann))):
		stop_all()
		return
	var kill_ms := Time.get_ticks_msec()
	stop(server)
	var lost_row := await wait_for(ann, func(r: Dictionary) -> bool: return r.get("event") == "stats" and r.get("lost", false) and r.get("hud_lost", false), NOTICE_BAR_S + 2.0)
	var notice_s := (Time.get_ticks_msec() - kill_ms) / 1000.0
	check("the server is killed: the client's HUD says \"Connection lost\" within %.0f s (%.1f s)" % [NOTICE_BAR_S, notice_s],
		not lost_row.is_empty() and notice_s <= NOTICE_BAR_S)
	var home := await wait_for(ann, func(r: Dictionary) -> bool: return r.get("event") == "lost_home", HOME_BAR_S + 5.0)
	var home_s := (Time.get_ticks_msec() - kill_ms) / 1000.0
	var waited: Array = events(ann, "stats").filter(func(r: Dictionary) -> bool: return r.get("lost", false))
	var most: int = waited.map(func(r: Dictionary) -> int: return int(r.get("predicted", -1))).max() if not waited.is_empty() else -1
	check("and goes back to the door by itself within %.0f s of the kill (%s)" % [HOME_BAR_S, "%.1f s" % home_s if not home.is_empty() else "never"],
		not home.is_empty() and home_s <= HOME_BAR_S, "lost rows %d, last %s" % [waited.size(), str(last_stats(ann))])
	await wall_wait(3.0)
	check("the client lives on at the door (the process runs 3 s after it went back)", alive(ann))
	check("while lost it keeps at most 600 predictions (most in a lost stats row: %d)" % most, most >= 0 and most <= 600 and waited.size() >= 2,
		"%d lost rows" % waited.size())
	stop_all()
	await wall_wait(0.5)
	check_logs_clean()
