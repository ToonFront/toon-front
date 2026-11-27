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
# Lane websoak (2026-11-27): one tab plays match after match in both modes.
#   via=door   offline: results -> FrontDoor.go_home -> the door for DOOR_S -> PLAY (a measuring point at every door)
#   via=stay   offline: results -> the Stay button (the player's tap: the next match loads with no door)
#   via=mix    offline: Stay after an odd match, the door after an even one (the default: both paths in one run)
#   online: the page carries stay=1 (ArcResults taps Stay at each results step); the server starts the next match and
#   the client reloads its scene. A client that sits in results for STALL_S goes to the door and presses PLAY again.
#   map=<id>   every offline match on this map (the frame-time bar compares the same map); without it the maps rotate.
#   plant=js,gl,audio,nodes,slow  a planted leak of each kind, PLANT_* a second, to prove the soak's bars can FAIL.
# Every SAMPLE_S it prints one line the soak tool (tools/leak/web_soak.mjs) reads:
#   [leaksoak] t=<s> phase=<door|match|results> n=<match> objects=.. nodes=.. orphans=.. resources=.. static_mb=..

const SAMPLE_S := 5.0
const DOOR_S := 10.0
const RESULTS_S := 8.0
const STALL_S := 40.0
## Online: a client whose HUD says "Connection lost" for LOST_S, or whose match runs MATCH_OVER_S past the cap with no
## results, does what a player does: back to the door and PLAY again. (Arm phone online, 2026-11-27: the server timed
## the throttled client out 17 s into match 1 and the page sat in the dead match for the other 29 minutes.)
const LOST_S := 10.0
const MATCH_OVER_S := 90.0
## The planted leaks, a second: JS array slots, WebGL textures + buffers, AudioBuffers of 1 s mono, orphan nodes, and
## the busy-wait added to every frame per minute of soak (ms)
const PLANT_JS_SLOTS := 50000
const PLANT_GL := 2
const PLANT_NODES := 20
const PLANT_SLOW_MS_MIN := 6.0

var on := false
var online := false
var _lost_t := 0.0
var cap_s := 150.0
var via := "mix"
var map_id := ""
var plant: PackedStringArray = []
var phase := "door"
var n := 0
var _t := 0.0
var _phase_t := 0.0
var _sample_t := 0.0
var _plant_t := 0.0
var _plant_nodes: Array[Node] = []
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
	online = (opts.has("server") and str(opts["server"]).begins_with("ws")) or opts.has("connect")
	cap_s = float(opts.get("cap_s", cap_s))
	via = str(opts.get("via", via))
	map_id = str(opts.get("map", ""))
	plant = str(opts.get("plant", "")).split(",", false)
	if str(opts.get("soak_audio", "")) == "stream":
		get_tree().node_added.connect(_as_stream)
	FrontProfile.current().graduated = true # a known player: PLAY goes straight to the match
	FrontProfile.current().matches = 5
	print("[leaksoak] on online=%s cap_s=%.0f via=%s map=%s plant=%s audio=%s server=%s" % [online, cap_s, via, map_id, ",".join(plant),
		opts.get("soak_audio", "sample"), NetBoot.mode == NetBoot.Mode.SERVER])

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
		_server_step(gm) # the server's matches end there and its room rotates; the client's steps would send it to the door
	else:
		var client := get_tree().root.get_node_or_null("NetClient")
		_lost_t = _lost_t + delta if client != null and client.get("lost") == true else 0.0
		_client_step(scene, gm)
		if not plant.is_empty():
			_plant(delta)
	if _sample_t >= SAMPLE_S:
		_sample_t = 0.0
		print("[leaksoak] t=%.1f phase=%s n=%d objects=%d nodes=%d orphans=%d resources=%d static_mb=%.2f" % [_t, phase, n,
			Performance.get_monitor(Performance.OBJECT_COUNT), Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
			Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT), Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT),
			Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0])

## A page or a native client: the door, the match, the results, and on to the next match
func _client_step(scene: Node, gm: Node) -> void:
	var at_door := scene != null and scene.has_method("press_play")
	if at_door and phase != "door":
		_gm = null
		_go("door")
	elif gm != null and gm != _gm: # a fresh match scene: PLAY from the door, Stay offline, or the server's next match
		_gm = gm
		n += 1
		_go("match")
	if phase == "door":
		if at_door and _phase_t >= DOOR_S and str(scene.get("route")) == "":
			if not online:
				_select_map()
			scene.press_play()
	elif phase == "match" and gm != null:
		if not online and not gm.is_game_over and _phase_t >= cap_s:
			gm.end_match(gm.blue_tickets >= gm.red_tickets)
		if gm.is_game_over:
			_go("results")
		elif online and (_lost_t >= LOST_S or _phase_t >= cap_s + MATCH_OVER_S):
			print("[leaksoak] rescue kind=%s n=%d: back to the door" % ["lost" if _lost_t >= LOST_S else "stalled_match", n])
			_lost_t = 0.0
			_phase_t = -1000.0
			FrontDoor.go_home(get_tree())
	elif phase == "results":
		if online: # stay=1 taps Stay; the server's next match reloads the scene. A client left behind rejoins by the door
			if _phase_t >= STALL_S:
				print("[leaksoak] stalled in results: back to the door")
				print("[leaksoak] rescue kind=stalled_results n=%d: back to the door" % n)
				_phase_t = -1000.0
				FrontDoor.go_home(get_tree())
		elif _phase_t >= RESULTS_S:
			var stay := (scene.find_child("PlayAgainButton", true, false) if scene else null) as Button
			_phase_t = -1000.0 # the scene change is deferred: one tap
			if stay and (via == "stay" or (via == "mix" and n % 2 == 1)):
				stay.pressed.emit() # the player's Stay: MapRegistry.rotate() and reload_current_scene()
				if map_id != "":
					_select_map()
			else:
				FrontDoor.go_home(get_tree())

func _select_map() -> void:
	MapRegistry.select(StringName(map_id) if map_id != "" else MapRegistry.ids()[n % MapRegistry.ids().size()])

## The planted leaks (plant=...): each grows without end, so every bar of the soak has a subject that must FAIL
func _plant(delta: float) -> void:
	if plant.has("slow"): # frame time: a busy-wait that grows with the soak's minutes
		var until := Time.get_ticks_usec() + int(_t / 60.0 * PLANT_SLOW_MS_MIN * 1000.0)
		while Time.get_ticks_usec() < until:
			pass
	_plant_t += delta
	if _plant_t < 1.0:
		return
	_plant_t = 0.0
	if plant.has("nodes"):
		for i in PLANT_NODES:
			_plant_nodes.append(Node.new())
	if not OS.has_feature("web"):
		return
	if plant.has("js"):
		JavaScriptBridge.eval("(window.__plant_js = window.__plant_js || []).push(new Array(%d).fill(Math.random()))" % PLANT_JS_SLOTS, true)
	if plant.has("gl"):
		JavaScriptBridge.eval("(() => { const g = document.querySelector('canvas').getContext('webgl2'); const k = window.__plant_gl = window.__plant_gl || []; for (let i = 0; i < %d; i++) k.push(g.createTexture(), g.createBuffer()); })()" % PLANT_GL, true)
	if plant.has("audio"):
		JavaScriptBridge.eval("(() => { const c = window.__plant_ctx = window.__plant_ctx || new OfflineAudioContext(1, 1, 44100); (window.__plant_audio = window.__plant_audio || []).push(c.createBuffer(1, 44100, 44100)); })()", true)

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
	print("[leaksoak] phase=%s n=%d t=%.1f map=%s" % [p, n, _t, MapRegistry.active().id])
