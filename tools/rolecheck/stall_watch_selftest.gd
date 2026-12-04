extends SceneTree
# Lane moments, agent 11: proves stall_watch.gd fires. The main thread spins in one frame; the watch must print
# "WD STALL ... mark=spin" and a "WD THREAD ... MAIN ... state=R" line, then kill the process (rc 137).
#   TF_WD_STALL_S=3 godot --headless --path . --script tools/rolecheck/stall_watch_selftest.gd
const StallWatch := preload("res://tools/rolecheck/stall_watch.gd")

func _initialize() -> void:
	var wd := StallWatch.new()
	wd.start()
	await physics_frame
	StallWatch.mark = "spin"
	var n := 0
	while true: # the planted hang
		n += 1
