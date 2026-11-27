extends "res://tests/lib/test_case.gd"
# One whole bot match (the player's seat is a fifth blue bot), recorded to a file for the clip factory.
#   godot --headless --fixed-fps 60 --path . --script tools/clips/sim_record.gd -- seed=N out=/abs/rec.tfr [map=<id>] [max_minutes=14]
# Prints: RECORDED <path> seed=<n> map=<id> duration=<s> kills=<n> bytes=<n> bytes_per_min=<n> recorder_ms=<ms/frame>

func run() -> void:
	timeout_sec = 900.0
	var rng_seed: int = arg("seed", 1)
	var out: String = arg("out", "")
	var map: String = arg("map", "")
	if map != "":
		MapRegistry.select(StringName(map)) # Main adds the active map when it is instantiated
	var max_minutes: float = arg("max_minutes", 14.0)
	if out == "" or not out.is_absolute_path():
		check("out=<absolute path> is given", false, out)
		return
	paused = false
	seed(rng_seed)
	main_node = load(MAIN_SCENE).instantiate()
	if not ReplayWorld.use_map(main_node, map):
		check("map %s exists (%s)" % [map, ReplayWorld.map_scene_path(map)], false)
		main_node.free()
		return
	root.add_child(main_node)
	current_scene = main_node
	gm = main_node.get_node("GameManager")
	await frames(3)
	await replace_player_with_bot()
	var recorder := main_node.get_node("ReplayRecorder") as ReplayRecorder
	recorder.window = INF
	recorder.save_path = out
	recorder.recording.meta["seed"] = rng_seed
	recorder.recording.meta["scenario"] = "bots: all ten units are AI bots"
	var frame := 0
	while not gm.is_game_over and frame < int(max_minutes * 3600.0):
		await physics_frame
		frame += 1
	if not gm.is_game_over:
		recorder.save() # a stalemate still yields a recording
	var rec := recorder.recording
	var bytes := FileAccess.get_file_as_bytes(out).size()
	print("RECORDED %s seed=%d map=%s duration=%.1f kills=%d bytes=%d bytes_per_min=%.0f recorder_ms=%.4f" % [out, rng_seed, rec.meta.get("map", ""),
		rec.duration(), rec.events_of(ReplayRecording.Kind.KILL).size(), bytes, bytes / maxf(0.1, rec.duration() / 60.0), recorder.cost_ms_per_frame()])
	check("the match was recorded to %s" % out, bytes > 1000 and rec.duration() > 60.0, "%d bytes, %.0f s" % [bytes, rec.duration()])
