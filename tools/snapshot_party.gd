extends SceneTree
# Screenshots of feature party's screens (needs a window: run it inside a headless mutter, as tools/snapshot.gd says):
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1400x820 --wayland-display tf-party -- \
#     sh -c 'env -u WAYLAND_DISPLAY godot --display-driver x11 --resolution 1280x720 --path . \
#       --script tools/snapshot_party.gd -- out=/abs/dir tag=16x9'
#   the phone screen (19.5:9): --virtual-monitor 1680x820, --resolution 1560x720, tag=phone touch=1
# The monitor is larger than the window: on a monitor of the same size mutter cuts 37 px off the window.
#
# <tag>_door_new.png     the door of a new player: PLAY, PLAY WITH A FRIEND, the 3 callsigns (the first one worn)
# <tag>_door_pick.png    a known player after one press on the second callsign (the headline wears it)
# <tag>_scoreboard.png   the score sheet: the player and 3 other humans wear a crew badge, bots keep BOT
# <tag>_killfeed.png     the kill feed: human and bot names mixed, the player's rows highlighted
# The door's server is a closed local port (nothing is sent anywhere); the profile is in memory only.

const DOOR_SCENE := "res://scenes/front/front_door.tscn"
const MAIN_SCENE := "res://scenes/main.tscn"

var _out := ""
var _tag := ""
var _rects := {} ## "<shot>_<node>" -> [x, y, w, h] in the shot, for the sheet's crops (<tag>_rects.json)
var _settle := "9" ## seconds of match before the score sheet is shot (settle=<s>)

func _initialize() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.split("=", true, 1)
		if kv.size() == 2:
			args[kv[0]] = kv[1]
	GameSettings.config_path = "" # a probe never reads or writes the player's settings
	_out = args.get("out", "user://")
	_tag = args.get("tag", "16x9")
	_settle = args.get("settle", _settle)
	TouchControls.force_on = args.get("touch", "0") == "1"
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

func _closed_port() -> int:
	var probe := TCPServer.new()
	for port in range(29900, 29990):
		if probe.listen(port, "127.0.0.1") == OK:
			probe.stop()
			return port
	return 29999

## The widest name the generator can make at the score sheet's type size (the worst case for a row)
func _widest_name(font: Font, px: int) -> String:
	var best := ""
	var width := 0.0
	for adjective: String in PlayerNames.ADJECTIVES:
		for noun: String in PlayerNames.NOUNS:
			var made := "%s %s 90" % [adjective, noun]
			var w := font.get_string_size(made, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
			if w > width and PlayerNames.is_generated(made):
				width = w
				best = made
	return best

func _door(known: bool, pick: int, shot: String) -> void:
	FrontProfile.use_memory()
	var profile := FrontProfile.current()
	profile.callsign_seed = 20261125
	if known:
		profile.matches = 3
		profile.graduated = true
	PlayerNames.callsign = ""
	FrontConfig.server_override = "ws://127.0.0.1:%d" % _closed_port()
	var door: Control = load(DOOR_SCENE).instantiate()
	root.add_child(door)
	await _frames(6)
	if pick >= 0:
		var button := door.find_child("Callsign%d" % pick, true, false) as Button
		button.button_pressed = true
		button.pressed.emit()
	await _frames(20)
	for name in ["PlayButton", "FriendButton", "CallsignRow", "Callsign0", "Callsign2"]:
		var node := door.find_child(name, true, false) as Control
		print("RECT %s %s %s visible=%s" % [_tag, name, str(node.get_global_rect()) if node else "none", str(node.is_visible_in_tree()) if node else "-"])
		if node:
			var r := node.get_global_rect()
			_rects["%s_%s" % [shot, name]] = [r.position.x, r.position.y, r.size.x, r.size.y]
	await _save(shot)
	door.queue_free()
	FrontConfig.server_override = ""
	await _frames(3)

func _match() -> void:
	FrontProfile.use_memory()
	var profile := FrontProfile.current()
	profile.callsign_seed = 20261125
	profile.pick_callsign(1)
	PlayerNames.callsign = profile.callsign()
	paused = false
	seed(3)
	var main: Node = load(MAIN_SCENE).instantiate()
	root.add_child(main)
	current_scene = main
	await _frames(3)
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	var me: Player = null
	for c in get_nodes_in_group("characters"):
		if c is Player:
			me = c
	me.force_mouse_focus = true
	await create_timer(float(_settle)).timeout # the announcer's opening line leaves the screen
	var board: Scoreboard = main.find_children("*", "Scoreboard", true, false)[0]
	var feed: KillFeed = main.find_children("*", "KillFeed", true, false)[0]
	var mates: Array = get_nodes_in_group("characters").filter(func(c: BaseCharacter) -> bool: return c.team == me.team and c != me)
	var foes: Array = get_nodes_in_group("characters").filter(func(c: BaseCharacter) -> bool: return c.team != me.team)
	# three more humans, as an online room shows them: the widest name, and two the generator made
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var taken: Array = [me.character_name]
	var humans: Array = [mates[0], foes[0], foes[1]]
	for i in humans.size():
		var unit: BaseCharacter = humans[i]
		BotTag.set_human(unit, true)
		unit.character_name = _widest_name(board.get_theme_default_font(), 17) if i == 0 else PlayerNames.make(rng, taken)
		taken.append(unit.character_name)
		print("HUMAN %s badge=%s" % [unit.character_name, str(CrewBadge.style(unit.character_name))])
	print("HUMAN %s badge=%s (the player)" % [me.character_name, str(CrewBadge.style(me.character_name))])
	var gm: GameManager = main.get_node("GameManager")
	for unit: BaseCharacter in gm.scores:
		var score: GameManager.Score = gm.scores[unit]
		score.kills = rng.randi_range(0, 9)
		score.deaths = rng.randi_range(0, 6)
	feed.entries.clear()
	feed.add_kill(foes[2], me, false)
	feed.add_kill(mates[1], foes[0], true)
	feed.add_kill(me, foes[3], false)
	feed.add_kill(foes[1], mates[0], false)
	feed.add_kill(foes[4], mates[2], true)
	await _frames(4)
	await _save("killfeed")
	for entry in feed.entries:
		entry["age"] = 0.0
	Input.action_press("scoreboard")
	await _frames(8)
	board.refresh()
	await _frames(3)
	var panel := Rect2(board.global_position + (board.size - Scoreboard.PANEL_SIZE) * 0.5, Scoreboard.PANEL_SIZE)
	_rects["scoreboard_panel"] = [panel.position.x, panel.position.y, panel.size.x, panel.size.y]
	_rects["killfeed_feed"] = [feed.global_position.x + feed.size.x - 430.0, feed.global_position.y - 4.0, 434.0, KillFeed.ROW_HEIGHT * 5.0 + 8.0]
	await _save("scoreboard")
	Input.action_release("scoreboard")
	await _frames(3)

func _run() -> void:
	await process_frame
	await _door(false, -1, "door_new")
	await _door(true, 1, "door_pick")
	await _match()
	var file := FileAccess.open("%s/%s_rects.json" % [_out, _tag], FileAccess.WRITE)
	file.store_string(JSON.stringify(_rects))
	file.close()
	quit()
