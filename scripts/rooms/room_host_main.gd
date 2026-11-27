extends SceneTree
# The room host's entry (M7 step 2; the host is scripts/rooms/room_host.gd). No match scene: the process only relays.
#   godot --headless --path . --script res://scripts/rooms/room_host_main.gd -- port=8080 bind=0.0.0.0 transport=ws
# Options are the server's (NET.md "Options"); the host keeps port, bind, connect_limit, report and its own
# (max_rooms= or env TF_MAX_ROOMS, room_idle_s=, room_ports=a-b, room_boot_s=, room_report= and room_log= for tests)
# and hands every other one to each room's server (map=, difficulty=, rotate=, stats_log=, lean=, admin=, ...).
# The loop: no frame cap; it sleeps 2 ms a frame while anyone is connected (a relayed packet waits at most that) and
# 20 ms while nobody is (RoomHost.own_loop).

var host: RoomHost = null

func _initialize() -> void:
	var opts := {}
	for arg in OS.get_cmdline_user_args():
		var kv := arg.split("=", true, 1)
		opts[kv[0]] = kv[1] if kv.size() == 2 else "1"
	Engine.max_fps = 0
	OS.low_processor_usage_mode_sleep_usec = 20000
	# the host is nobody's play session (as the match server): the statistics autoload posts nothing and, at about
	# 500 frames a second while relaying, does not run at all
	var telemetry := root.get_node_or_null("Telemetry")
	if telemetry:
		telemetry.set("sender", func(_url: String, _body: String) -> void: pass)
		telemetry.process_mode = Node.PROCESS_MODE_DISABLED
	host = RoomHost.new(opts)
	host.own_loop = true
	root.add_child.call_deferred(host)
	if opts.has("quit_after"): # a test's host ends itself (and its rooms) even if the test that started it is gone
		create_timer(float(opts["quit_after"]), true).timeout.connect(_quit)

func _process(_delta: float) -> bool:
	if host != null and host.is_inside_tree() and not host.listening:
		print_rich("[rooms] the host cannot listen: quitting")
		quit(3)
		return true
	return false

func _quit() -> void:
	host.close_all()
	quit()
