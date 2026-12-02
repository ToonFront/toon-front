extends Node
# The share clip check's driver (lane shareclip, 2026-11-27). Never in a shipped build: tools/web/shareclip_build.sh
# copies it into a staged copy of the project as the autoload ShareClipDrive, and only that test build carries it. It
# does nothing unless the page URL has clipdrive=1.
# The door; PLAY after DOOR_S (as a known player: no beginner room); the match runs cap_s seconds (default 45), then
# GameManager.end_match; then nothing: the results autoplay the Play of the Match (ArcResults) and the share clip
# records it. map=<id> plays that map.
# Each step prints a "[clipdrive]" line the check (tools/web/shareclip_check.mjs) reads.

const DOOR_S := 4.0

var on := false
var cap_s := 45.0
var map_id := ""
var phase := ""
var _t := 0.0
var _gm: Node = null
var _loader: Object = null # the loading screen's MatchLoader: its phases go to the console (main's ruling 20)
var _first_frame := false

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var opts := {}
	if OS.has_feature("web"):
		for part in str(JavaScriptBridge.eval("window.location.search", true)).trim_prefix("?").split("&", false):
			var kv := part.split("=", true, 1)
			if kv.size() == 2:
				opts[kv[0].uri_decode()] = kv[1].uri_decode()
	for arg in OS.get_cmdline_user_args():
		var kv := arg.split("=", true, 1)
		opts[kv[0]] = kv[1] if kv.size() == 2 else "1"
	on = str(opts.get("clipdrive", "0")) == "1"
	if not on:
		return
	cap_s = float(opts.get("cap_s", cap_s))
	map_id = str(opts.get("map", ""))
	FrontProfile.current().graduated = true # a known player: PLAY goes straight to the match
	FrontProfile.current().matches = 5
	print("[clipdrive] on cap_s=%.0f map=%s" % [cap_s, map_id])

func _process(delta: float) -> void:
	if not on:
		return
	_t += delta
	var scene := get_tree().current_scene
	var gm: Node = scene.get_node_or_null("GameManager") if scene else null
	var ld: Object = scene.get("loader") if scene and "loader" in scene else null
	if ld != null and ld != _loader and ld.has_signal("progressed"):
		_loader = ld
		print("[clipdrive] loader on ms=%d" % Time.get_ticks_msec())
		ld.connect("progressed", _on_packs)
		ld.connect("finished", _on_mounted)
	if scene != null and scene.has_method("press_play"):
		if phase != "door":
			phase = "door"
			_t = 0.0
			print("[clipdrive] door")
		elif _t >= DOOR_S and str(scene.get("route")) == "":
			if map_id != "":
				MapRegistry.select(StringName(map_id))
			scene.press_play()
			print("[clipdrive] play ms=%d" % Time.get_ticks_msec())
	elif gm != null and gm != _gm:
		_gm = gm
		phase = "match"
		_t = 0.0
		print("[clipdrive] match map=%s ms=%d" % [MapRegistry.active().id, Time.get_ticks_msec()])
		if not _first_frame:
			RenderingServer.frame_post_draw.connect(_on_first_frame, CONNECT_ONE_SHOT)
	elif phase == "match" and gm != null:
		if not gm.is_game_over and _t >= cap_s:
			print("[clipdrive] end_match t=%.1f" % _t)
			gm.end_match(gm.blue_tickets >= gm.red_tickets)
		if gm.is_game_over:
			phase = "results"
			_t = 0.0
			print("[clipdrive] results")

## PLAY -> match phases (main's ruling 20): a pack fetched and mounted, all mounted, the match's first drawn frame
func _on_packs(done: int, total: int) -> void:
	print("[clipdrive] packs %d/%d B ms=%d" % [done, total, Time.get_ticks_msec()])

func _on_mounted() -> void:
	print("[clipdrive] packs mounted ms=%d" % Time.get_ticks_msec())

func _on_first_frame() -> void:
	_first_frame = true
	print("[clipdrive] match first frame ms=%d" % Time.get_ticks_msec())
