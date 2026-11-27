extends "res://tests/lib/net_case.gd"
# Gate L, item D and E (feature gatel, 2026-11-25): the public page plays online by default, so a player's first PLAY may
# meet a hosted server that is asleep (Railway sleeps an empty service and wakes it on the first connection).
#   - the project setting names the Railway server over wss (the page is https), and the PWA's start address carries
#     no server: the setting decides, not the address
#   - a cold start: a slow TCP proxy in front of an in-process match server holds every connection until N seconds
#     after its first one (the door's wake ping), then pipes it through. N = 8 and 15: PLAY at 1 s still seats the
#     player, and the door says "Waking the server..." meanwhile. N = 30: the offline match 20 s after the first ping
#     (FrontConfig.WAKE_SECONDS), not 5 s after the tap. N = 8 with no PLAY: the door's re-ping gets its answer.
#   - a refused server (nothing listens) still falls back at once
# No check reaches the live server: every door here has FrontConfig.server_override set to a local port.

const DOOR_SCENE := "res://scenes/front/front_door.tscn"
const RAILWAY := "wss://server-production-ec17977e.up.railway.app"
const WAKE_TEXT := "Waking the server..."
const WAKE_S := 20.0 # the door's longest wait from its first wake ping (design: 5 s from the tap, 20 s while waking)

var FD = null
var FC = null
var FP = null

## A sleeping hosted server's front: accepts at once, answers nothing until `hold` seconds after its first connection,
## then pipes every connection still open to the real server. A connection the client gave up on is dropped.
class SlowWake extends Node:
	var listener := TCPServer.new()
	var target := 0
	var hold_ms := 0.0
	var first_ms := -1.0
	var accepted := 0
	var piped := 0
	var conns: Array = [] # [client, upstream or null, bytes read while held]

	func start(port: int, to_port: int, seconds: float) -> bool:
		target = to_port
		hold_ms = seconds * 1000.0
		return listener.listen(port, "127.0.0.1") == OK

	func _process(_delta: float) -> void:
		var now := float(Time.get_ticks_msec())
		while listener.is_connection_available():
			var c := listener.take_connection()
			if first_ms < 0.0:
				first_ms = now
			accepted += 1
			conns.append([c, null, PackedByteArray()])
		var awake := first_ms >= 0.0 and now - first_ms >= hold_ms
		for pair: Array in conns.duplicate():
			var c: StreamPeerTCP = pair[0]
			c.poll()
			if c.get_status() != StreamPeerTCP.STATUS_CONNECTED:
				if pair[1]:
					(pair[1] as StreamPeerTCP).disconnect_from_host()
				conns.erase(pair)
				continue
			if not awake:
				pair[2].append_array(_take(c)) # read while held, so a client that gives up is seen to leave
				continue
			if pair[1] == null:
				var up := StreamPeerTCP.new()
				up.connect_to_host("127.0.0.1", target)
				pair[1] = up
			var up: StreamPeerTCP = pair[1]
			up.poll()
			match up.get_status():
				StreamPeerTCP.STATUS_CONNECTING:
					continue
				StreamPeerTCP.STATUS_CONNECTED:
					pass
				_:
					c.disconnect_from_host()
					conns.erase(pair)
					continue
			if not (pair[2] as PackedByteArray).is_empty():
				piped += 1
				up.put_data(pair[2])
				pair[2] = PackedByteArray()
			var down := _take(up)
			if not down.is_empty():
				c.put_data(down)
			var upward := _take(c)
			if not upward.is_empty():
				up.put_data(upward)

	static func _take(peer: StreamPeerTCP) -> PackedByteArray:
		var n := peer.get_available_bytes()
		if n <= 0:
			return PackedByteArray()
		var got: Array = peer.get_partial_data(n)
		return got[1] if got[0] == OK else PackedByteArray()

	func stop() -> void:
		for pair: Array in conns:
			(pair[0] as StreamPeerTCP).disconnect_from_host()
			if pair[1]:
				(pair[1] as StreamPeerTCP).disconnect_from_host()
		conns.clear()
		listener.stop()

func run() -> void:
	timeout_sec = 300.0
	net_setup("wake")
	FD = load("res://scripts/front/front_door.gd")
	FC = load("res://scripts/front/front_config.gd")
	FP = load("res://scripts/front/front_profile.gd")
	_setting_and_pwa()
	var port := free_port(Ports.at(9264), Ports.at(9267))
	if not check("a free port in 9264-9267 for the in-process match server", port > 0):
		return
	await _boot_server(port)
	await _cold_start(port, 8.0, true)
	await _cold_start(port, 15.0, true)
	await _cold_start(port, 30.0, true)
	await _cold_start(port, 8.0, false)
	await _refused()
	await _stop_server()
	check_logs_clean()

# ---- D and E: the setting, not the address --------------------------------------------------------------------------

func _setting_and_pwa() -> void:
	var setting := str(ProjectSettings.get_setting("toon_front/front/server_url", ""))
	check("the project setting toon_front/front/server_url names the Railway server over wss (the page is https): %s" % setting,
		setting == RAILWAY, setting)
	var net_md := FileAccess.get_file_as_string("res://NET.md")
	check("NET.md \"Hosted\" names the same server and says the public page plays online", net_md.contains(RAILWAY.trim_prefix("wss://"))
		and net_md.contains("plays online by default"))
	var play_md := FileAccess.get_file_as_string("res://PLAY.md")
	check("PLAY.md no longer says the public server is empty", not play_md.contains("empty until gate R and gate L"))
	# a test run: the setting reads as "" (TF_NO_PUBLIC_SERVER, set by tests/lib/test_case.gd and tests/run_all.sh)
	FC.server_override = ""
	var guarded: String = FC.server_url()
	check("a test run never sees the public server: FrontConfig.server_url() is \"\" while TF_NO_PUBLIC_SERVER is set (%s)" % guarded,
		OS.get_environment("TF_NO_PUBLIC_SERVER") != "" and guarded == "", guarded)
	# the installed PWA opens ./index.html with no query: what it plays on is the setting. No network here: no door is made.
	var presets := FileAccess.get_file_as_string("res://export_presets.cfg")
	var pwa_on := presets.contains("progressive_web_app/enabled=true")
	var bad: Array = []
	for line: String in presets.split("\n"):
		if line.contains("start_url") or ((line.begins_with("html/") or line.begins_with("progressive_web_app/")) and (line.contains("?server") or line.contains("connect=") or line.contains("server_url=") or line.contains("door="))):
			bad.append(line.left(80))
	OS.set_environment("TF_NO_PUBLIC_SERVER", "")
	NetBoot.options.clear() # the PWA's address: ./index.html, no query
	var as_pwa: String = FC.server_url()
	OS.set_environment("TF_NO_PUBLIC_SERVER", "1")
	check("the PWA (start_url ./index.html, Godot's default: the preset sets none and no query key) plays on the setting: %s" % as_pwa,
		pwa_on and bad.is_empty() and as_pwa == setting and as_pwa.begins_with("wss://"), "pwa %s, preset lines %s" % [pwa_on, str(bad)])

# ---- the in-process match server ------------------------------------------------------------------------------------

var server: NetServer = null

func _boot_server(port: int) -> void:
	paused = false
	seed(7)
	main_node = load(MAIN_SCENE).instantiate()
	(main_node.get_node("GameManager") as GameManager).net_role = GameManager.NetRole.SERVER
	root.add_child(main_node)
	current_scene = main_node
	gm = main_node.get_node("GameManager")
	await frames(3)
	server = NetServer.new({"port": port, "stats_log": "0"})
	root.add_child(server)
	server.bind_match(main_node)
	await frames(3)

func _stop_server() -> void:
	if server:
		server.queue_free()
		server = null
	await frames(3)
	Engine.max_fps = 0
	await unboot()

func _graduate() -> void:
	FP.use_memory()
	var p = FP.current()
	p.matches = 3
	p.beginner_matches = 2
	p.graduated = true
	p.graduation_said = true

func _drop_door(door: Control) -> void:
	FD._leave_server(self)
	if is_instance_valid(door):
		door.queue_free()
	await frames(3)
	NetBoot.mode = NetBoot.Mode.OFFLINE
	NetBoot.server_url = ""
	NetBoot.options.erase("connect")
	FC.server_override = ""
	FD.room = ""
	FD.joined_via = ""

# A cold start: the server wakes `wake_s` after the door's first wake ping. With PLAY: tapped 1 s after the door shows.
func _cold_start(port: int, wake_s: float, tap: bool) -> void:
	var front := free_port(Ports.at(9268), Ports.at(9271))
	var proxy := SlowWake.new()
	if not check("a free port in 9268-9271 for the slow-wake proxy (%.0f s)" % wake_s, front > 0 and proxy.start(front, port, wake_s)):
		proxy.free()
		return
	root.add_child(proxy)
	_graduate()
	FC.server_override = "ws://127.0.0.1:%d" % front
	var scenes: Array = []
	var door: Control = load(DOOR_SCENE).instantiate()
	door.scene_changer = func(path: String) -> void: scenes.append(path)
	var shown := Time.get_ticks_msec()
	root.add_child(door) # not the current scene: the server's match is in the tree
	var saw_waking := false
	var tapped := false
	var info_ms := -1.0
	var limit := shown + int((wake_s + 6.0 if wake_s < WAKE_S else WAKE_S + 6.0) * 1000.0)
	while Time.get_ticks_msec() < limit:
		var t := Time.get_ticks_msec() - shown
		if tap and not tapped and t >= 1000:
			tapped = true
			door.press_play()
		if door.status_label and str(door.status_label.text) == WAKE_TEXT:
			saw_waking = true
		if not tap and info_ms < 0.0 and not door.door_info.is_empty():
			info_ms = t
			break
		if tap and (NetBoot.mode == NetBoot.Mode.CLIENT or door.route not in ["", "online"]):
			break
		OS.delay_msec(5)
		await process_frame
	var ms := float(Time.get_ticks_msec() - shown)
	var first := proxy.first_ms - shown if proxy.first_ms >= 0.0 else -1.0
	var detail := "route %s, joined_via %s, mode %s, after %.0f ms; proxy first connection at %.0f ms, %d accepted, %d piped" % [door.route,
		FD.joined_via, NetBoot.Mode.keys()[NetBoot.mode], ms, first, proxy.accepted, proxy.piped]
	print("  wake %.0f s, %s: %s" % [wake_s, "PLAY at 1 s" if tap else "no PLAY", detail])
	if not tap:
		metric("wake_%d_door_info_ms" % int(wake_s), info_ms)
		check("server asleep %.0f s, no PLAY: the door pings again after its first ping times out, and the server's answer comes at %.0f ms (window %.0f-%.0f)"
			% [wake_s, info_ms, wake_s * 1000.0, (wake_s + 4.0) * 1000.0], info_ms >= wake_s * 1000.0 - 200.0 and info_ms <= (wake_s + 4.0) * 1000.0, detail)
	elif wake_s < WAKE_S:
		metric("wake_%d_seated_ms" % int(wake_s), ms)
		check("server asleep %.0f s, PLAY at 1 s: the player is seated online at %.0f ms (window %.0f-%.0f), not sent offline at 6 s"
			% [wake_s, ms, wake_s * 1000.0, (wake_s + 4.0) * 1000.0], NetBoot.mode == NetBoot.Mode.CLIENT and door.route == "online"
			and FD.joined_via == "play" and ms >= wake_s * 1000.0 - 200.0 and ms <= (wake_s + 4.0) * 1000.0, detail)
		check("server asleep %.0f s: the door says \"%s\" while it waits" % [wake_s, WAKE_TEXT], saw_waking, "status %s" % door.status_label.text)
	else:
		metric("wake_%d_fallback_ms" % int(wake_s), ms)
		check("server asleep %.0f s, PLAY at 1 s: the offline match starts %.0f ms after the first wake ping (%.0f s, +-1.5 s), not 5 s after the tap"
			% [wake_s, ms - first, WAKE_S], door.route == "offline" and FD.joined_via == "fallback" and absf(ms - first - WAKE_S * 1000.0) <= 1500.0, detail)
		check("server asleep %.0f s: the door says \"%s\" until it gives up" % [wake_s, WAKE_TEXT], saw_waking, "status %s" % door.status_label.text)
	await _drop_door(door)
	proxy.stop()
	proxy.queue_free()
	await wall_wait(0.5) # the server drops the piped sockets the door left

# Nothing listens: the wake ping is refused at once, so PLAY plays offline at once (no 20 s wait for a server that is not there)
func _refused() -> void:
	var front := free_port(Ports.at(9268), Ports.at(9271))
	_graduate()
	FC.server_override = "ws://127.0.0.1:%d" % front
	var door: Control = load(DOOR_SCENE).instantiate()
	door.scene_changer = func(_path: String) -> void: pass
	root.add_child(door)
	await wall_wait(1.0)
	var t0 := Time.get_ticks_msec()
	door.press_play()
	while Time.get_ticks_msec() - t0 < 8000 and door.route in ["", "online"]:
		OS.delay_msec(5)
		await process_frame
	var ms := float(Time.get_ticks_msec() - t0)
	metric("refused_fallback_ms", ms)
	check("server refused (nothing listens), PLAY at 1 s: the offline match at once, in %.0f ms (limit 1500), never \"%s\"" % [ms, WAKE_TEXT],
		door.route == "offline" and ms <= 1500.0 and str(door.status_label.text) != WAKE_TEXT, "route %s, status %s" % [door.route, door.status_label.text])
	await _drop_door(door)
