extends Node
# The web soak's driver (feature leaks, 2026-11-25). Never in a shipped build: tools/leak/web_soak_build.sh copies it into
# a staged copy of the project as the autoload LeakSoak, and only that soak build carries it. It does nothing unless the
# page URL (web) or the command line (a native server) has soak=1.
# Offline (a page with no server): the loop of tests/suites/leak_soak.gd. The door; PLAY after DOOR_S; the match runs
# until its tickets end or cap_s (default 150 s), then GameManager.end_match; the results for RESULTS_S; FrontDoor.go_home;
# the next map. Online (a page with server=ws://...): PLAY once at the door; the server's driver ends each match at
# cap_s and the room rotates; the client stays. A native server with soak=1 ends its matches at cap_s.
# soak_audio=stream: every AudioStreamPlayer plays as a stream, not a Web Audio sample, so Godot 4.3's web sample leak
# (feature mobile's, known) is out of the run; the default leaves the game as players have it.
# Every SAMPLE_S it prints one line the soak tool (tools/leak/web_soak.mjs) reads:
#   [leaksoak] t=<s> phase=<door|match|results> n=<match> objects=.. nodes=.. orphans=.. resources=.. static_mb=..

const SAMPLE_S := 5.0
const DOOR_S := 6.0
const RESULTS_S := 8.0
const DOOR_SCENE := "res://scenes/front/front_door.tscn"

var on := false
var online := false
var cap_s := 150.0
var phase := "door"
var n := 0
var _t := 0.0
var _phase_t := 0.0
var _sample_t := 0.0
var _gm: Node = null

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var opts := {}
	for arg in OS.get_cmdline_user_args():
		var kv := arg.split("=", true, 1)
		opts[kv[0]] = kv[1] if kv.size() == 2 else "1"
	if OS.has_feature("web"):
		for part in str(JavaScriptBridge.eval("window.location.search", true)).trim_prefix("?").split("&", false):
			var kv := part.split("=", true, 1)
			if kv.size() == 2:
				opts[kv[0].uri_decode()] = kv[1].uri_decode()
	on = str(opts.get("soak", "0")) == "1"
	if not on:
		return
	online = opts.has("server") and str(opts["server"]).begins_with("ws")
	cap_s = float(opts.get("cap_s", cap_s))
	if str(opts.get("soak_audio", "")) == "stream":
		get_tree().node_added.connect(_as_stream)
	FrontProfile.current().graduated = true # a known player: PLAY goes straight to the match
	FrontProfile.current().matches = 5
	print("[leaksoak] on online=%s cap_s=%.0f audio=%s server=%s" % [online, cap_s, opts.get("soak_audio", "sample"), NetBoot.mode == NetBoot.Mode.SERVER])

func _as_stream(node: Node) -> void:
	if node is AudioStreamPlayer or node is AudioStreamPlayer2D or node is AudioStreamPlayer3D:
		node.playback_type = AudioServer.PLAYBACK_TYPE_STREAM

func _process(delta: float) -> void:
	if not on:
		return
	_t += delta
	_phase_t += delta
	_sample_t += delta
	var scene := get_tree().current_scene
	var gm: Node = scene.get_node_or_null("GameManager") if scene else null
	if NetBoot.mode == NetBoot.Mode.SERVER:
		_server_step(gm)
	elif gm == null and phase != "door" and (phase == "results" or online):
		_go("door")
	elif gm != null and gm != _gm:
		_gm = gm
		n += 1
		_go("match")
	if NetBoot.mode == NetBoot.Mode.SERVER:
		pass # the server's matches end in _server_step and its room rotates; the client's steps below would send it to the door
	elif phase == "door" and not online or (online and n == 0 and phase == "door"):
		if _phase_t >= DOOR_S and scene and scene.has_method("press_play") and str(scene.get("route")) == "":
			MapRegistry.select(MapRegistry.ids()[n % MapRegistry.ids().size()])
			scene.press_play()
	elif phase == "match" and gm != null and not online:
		if not gm.is_game_over and _phase_t >= cap_s:
			gm.end_match(gm.blue_tickets >= gm.red_tickets)
		if gm.is_game_over:
			_go("results")
	elif phase == "results" and _phase_t >= RESULTS_S:
		FrontDoor.go_home(get_tree())
		_gm = null
		_go("door")
	if _sample_t >= SAMPLE_S:
		_sample_t = 0.0
		print("[leaksoak] t=%.1f phase=%s n=%d objects=%d nodes=%d orphans=%d resources=%d static_mb=%.2f" % [_t, phase, n,
			Performance.get_monitor(Performance.OBJECT_COUNT), Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
			Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT), Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT),
			Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0])

func _server_step(gm: Node) -> void:
	if gm != _gm:
		_gm = gm
		if gm:
			n += 1
			_go("match")
	elif gm and not gm.is_game_over and _phase_t >= cap_s:
		gm.end_match(gm.blue_tickets >= gm.red_tickets)
		_go("results")

func _go(p: String) -> void:
	phase = p
	_phase_t = 0.0
	print("[leaksoak] phase=%s n=%d t=%.1f" % [p, n, _t])
