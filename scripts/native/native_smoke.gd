extends SceneTree
# Smoke of an exported desktop build (lane native, 2026-12-03): the exported binary loads the front door, then plays
# the offline match for a few seconds, and quits with the number of failed checks (0 = fine).
#   ./ToonFront.x86_64 --headless --fixed-fps 60 --script res://scripts/native/native_smoke.gd -- seconds=8
#   TF_SMOKE_PLANT=door|match  plants a fault: the check must print FAIL and the exit code must not be 0.
# It lives in scripts/ (not tests/) because the export filter drops tests/*. It reads nothing from the player's
# settings and never reaches the public server (TF_NO_PUBLIC_SERVER).

const DOOR_SCENE := "res://scenes/front/front_door.tscn"
const MAIN_SCENE := "res://scenes/main.tscn"

var fails := 0
var seconds := 8.0

func _initialize() -> void:
	OS.set_environment("TF_NO_PUBLIC_SERVER", "1")
	GameSettings.config_path = "" # memory only
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("seconds="):
			seconds = float(arg.get_slice("=", 1))
	_main()

func _check(label: String, ok: bool, detail: String = "") -> void:
	print(("PASS  " if ok else "FAIL  ") + label + ("  " + detail if detail != "" else ""))
	if not ok:
		fails += 1

func _main() -> void:
	await process_frame
	var plant := OS.get_environment("TF_SMOKE_PLANT")
	var info := Engine.get_version_info()
	print("INFO  godot %s  template=%s  os=%s  method=%s  renderer=%s" % [info.string, OS.has_feature("template"),
		OS.get_name(), ProjectSettings.get_setting("rendering/renderer/rendering_method"), RenderingServer.get_video_adapter_name()])
	# 1. the door
	var door_path := DOOR_SCENE if plant != "door" else "res://scenes/front/no_such_door.tscn"
	var door_res := load(door_path) as PackedScene
	_check("door scene loads from the pack", door_res != null, door_path)
	if door_res:
		var door := door_res.instantiate()
		root.add_child(door)
		for i in 10:
			await physics_frame
		_check("door runs 10 frames", is_instance_valid(door) and door.is_inside_tree(), "children=%d" % door.get_child_count())
		door.queue_free()
		await physics_frame
	# 2. the offline match
	seed(1)
	var main_res := load(MAIN_SCENE) as PackedScene
	_check("match scene loads from the pack", main_res != null, MAIN_SCENE)
	if main_res:
		var m := main_res.instantiate()
		root.add_child(m)
		current_scene = m
		var gm := m.get_node_or_null("GameManager") as GameManager
		_check("match has a GameManager", gm != null)
		var n_frames := roundi(seconds * 60.0)
		for i in n_frames:
			await physics_frame
		var chars := get_nodes_in_group("characters").size()
		_check("match has 10 characters after %.0f s" % seconds, chars == 10 if plant != "match" else chars == 99, "characters=%d" % chars)
		if gm:
			print("INFO  tickets blue=%d red=%d" % [gm.blue_tickets, gm.red_tickets])
	print("RESULT native_smoke fail=%d" % fails)
	quit(mini(fails, 250))
