extends SceneTree
# Screenshots of lane story's screens (needs a window: run it inside a headless mutter, as tools/snapshot.gd says):
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1400x820 --wayland-display tf-story -- \
#     sh -c 'env -u WAYLAND_DISPLAY godot --display-driver x11 --resolution 1280x720 --path . \
#       --script tools/snapshot_story.gd -- out=/abs/dir tag=16x9'
#   the phone held upright: --virtual-monitor 900x1700, --resolution 720x1560, tag=phone touch=1
#
# <tag>_title.png        the front door of a new player: the bath, the Commodore's portrait and his greeting
# <tag>_fly_<n>.png      the opening fly-in at FLY_AT seconds into the match (the place card, the controls card, the
#                        commander's opening line on the radio card)
# <tag>_play.png         half a second after the fly-in: the player's own view, the cards gone
# <tag>_respawn.png      the controls card on the player's own respawn countdown
# The profile is in memory only; nothing is sent anywhere. Then: python3 tools/story_sheet.py <dir>

const DOOR_SCENE := "res://scenes/front/front_door.tscn"
const MAIN_SCENE := "res://scenes/main.tscn"
const FLY_AT := [0.15, 1.3, 2.6, 3.6]

var _out := ""
var _tag := ""

func _initialize() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.split("=", true, 1)
		if kv.size() == 2:
			args[kv[0]] = kv[1]
	GameSettings.config_path = "" # a probe never reads or writes the player's settings
	_out = args.get("out", "user://")
	_tag = args.get("tag", "16x9")
	TouchControls.force_on = args.get("touch", "0") == "1"
	OS.set_environment("TF_NO_PUBLIC_SERVER", "1")
	DirAccess.make_dir_recursive_absolute(_out)
	_run()

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _save(name: String) -> void:
	await RenderingServer.frame_post_draw
	var path := "%s/%s_%s.png" % [_out, _tag, name]
	root.get_texture().get_image().save_png(path)
	print("SHOT ", path, " ", root.size)

func _run() -> void:
	await process_frame
	FrontProfile.use_memory()
	NetBoot.mode = NetBoot.Mode.OFFLINE
	var door: Control = load(DOOR_SCENE).instantiate()
	door.set("scene_changer", func(_path: String) -> void: pass)
	root.add_child(door)
	var title := door.get_node_or_null("StoryTitle")
	while title and (str(title.get("greeting")) == "" or float(title.get("clock")) < 1.6):
		await process_frame
	await _save("title")
	door.queue_free()
	await _frames(3)
	# the first match: the beginner room, with the fly-in
	FrontDoor.room = "beginner"
	FrontDoor.joined_via = "beginner"
	NetBoot.options["flyin"] = "1"
	MapRegistry.select(MapRegistry.ids()[0])
	seed(7)
	var main: Node = load(MAIN_SCENE).instantiate()
	root.add_child(main)
	current_scene = main
	var gm := main.get_node("GameManager") as GameManager
	var layer := main.get_node_or_null("StoryLayer")
	for i in FLY_AT.size():
		while gm.match_time < FLY_AT[i]:
			await process_frame
		await _save("fly_%d" % i)
	while layer and layer.call("flying"):
		await process_frame
	var ended := gm.match_time
	print("FLY ended at %.2f s, skipped=%s" % [ended, str(layer.get("fly_skipped")) if layer else "-"])
	while gm.match_time < ended + 0.5:
		await process_frame
	await _save("play")
	var player: Player = null
	for unit: BaseCharacter in gm.scores:
		if unit is Player:
			player = unit
	player.health_component.take_damage(1000.0, false)
	var died := gm.match_time
	while gm.match_time < died + 1.2:
		await process_frame
	await _save("respawn")
	gm.end_match(true)
	await _frames(45) # the results with Stay; the Play of the Match takes the screen 1.5 s after the end
	await _save("results")
	quit()
