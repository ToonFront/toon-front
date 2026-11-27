extends "res://tests/lib/test_case.gd"
# Streamer mode (GAME_DESIGN 21, S5 and the M7 row; feature rooms5): one setting; on, no room code and no other player's
# name is on screen: the Rooms screen, the front door's invite, the pause menu's party link, the scoreboard, the kill
# feed, the killcam and the safety list. The check reads every text node in the tree (Label, Button, RichTextLabel,
# LineEdit unless secret, Label3D), visible or not, plus the two panels that draw their text (the scoreboard's rows and
# the kill feed's rows). Each "on" check has its "off" twin: the same surface with the setting off shows the name or
# the code, so a pass is never a check that could not see them. No network: the roster goes through NetClient's own
# roster step (the line every online name passes), on units of an offline match.
#   0 one setting: off by default; on is saved in the settings file and read back
#   1 Rooms screen: a Streamer mode switch (44 px or more); on, a typed code shows as dots and no label holds a code
#   2 front door, a friend's link: on, the headline and the JOIN button hold no host name
#   3 pause menu: on, the party link holds no party code
#   4 match, off: the scoreboard and the kill feed show the other players' names (the check can see them)
#   5 match, on: no text in the tree, scoreboard row or kill feed row holds another player's name, the killcam's
#     included; your own name stays; the safety menu still knows each true name (a report goes by it)

const SCRIPT := "res://scripts/rooms/streamer_mode.gd"
const DOOR_SCENE := "res://scenes/front/front_door.tscn"
const SCREEN_NAME := "RoomsScreen"
const SWITCH_NAME := "StreamerSwitch"
const TOUCH_PX := 44.0
const PARTY := "KMNP"
const ROOM_CODES := ["BCDF", "GHJK"]
const TYPED := "WXZB"
const HOST := "Ann Quokka 12"
const OWN := "Merry Puffin 17"
const OTHERS := ["Brave Otter 42", "Jolly Heron 31", "Sly Gannet 25"] # a red human, a blue human, a red bot

const LABELS := [
	"streamer mode is one setting: off by default; on is saved in the settings file and read back",
	"Rooms screen: a Streamer mode switch (44 px or more); with it on a typed code shows as dots and no label holds a room code",
	"front door, a friend's link: with it on the headline and the JOIN button hold no host name (off: they do)",
	"pause menu: with it on the party link holds no party code (off: it does)",
	"match, off: the scoreboard and the kill feed show the other players' names (the check can see them)",
	"match, on: no text in the tree, scoreboard row or kill feed row holds another player's name, the killcam's included; your own name stays; the true names stay for reports",
]

var SM: GDScript = null

func run() -> void:
	timeout_sec = 150.0
	SM = load(SCRIPT) if ResourceLoader.exists(SCRIPT) else null
	if SM == null:
		for label: String in LABELS:
			check(label, false, "[no %s]" % SCRIPT)
		return
	_setting()
	await _door()
	await _match()
	SM.set("on", false)
	GameSettings.config_path = ""

# ---- what is on screen -----------------------------------------------------------------------------

## Every text a node and its children hold: what a player can read, visible or not (stricter than on screen)
static func texts_of(node: Node, out: PackedStringArray = PackedStringArray()) -> PackedStringArray:
	if node is LineEdit:
		var edit := node as LineEdit
		out.append("*".repeat(edit.text.length()) if edit.secret else edit.text)
	elif node is RichTextLabel:
		out.append((node as RichTextLabel).get_parsed_text())
	elif node is Label or node is Button or node is Label3D or node is TextEdit:
		out.append(str(node.get("text")))
	for child in node.get_children():
		texts_of(child, out)
	return out

## The words in `texts` from `words` (any case: the door writes JOIN ANN)
static func found(texts: PackedStringArray, words: Array) -> Array:
	var hay := "\n".join(texts).to_lower()
	return words.filter(func(w: String) -> bool: return hay.contains(w.to_lower()))

# ---- 0: the setting --------------------------------------------------------------------------------

func _setting() -> void:
	var path := OS.get_environment("TMPDIR").path_join("rooms_streamer_%d.cfg" % OS.get_process_id())
	if OS.get_environment("TMPDIR") == "":
		path = "user://rooms_streamer_test.cfg"
	DirAccess.remove_absolute(path)
	var default_off: bool = not SM.call("is_on")
	GameSettings.config_path = path
	SM.call("set_on", true)
	SM.set("on", false)
	SM.set("_loaded", false) # a fresh start reads the file
	var read_back: bool = SM.call("is_on")
	var config := ConfigFile.new()
	var saved := config.load(path) == OK and config.has_section(str(SM.get("SECTION")))
	SM.call("set_on", false)
	GameSettings.config_path = ""
	DirAccess.remove_absolute(path)
	check(LABELS[0], default_off and read_back and saved, "[off by default %s, read back %s, in the file %s]" % [default_off, read_back, saved])

# ---- 1-3: the door, the Rooms screen ------------------------------------------------------------

func _door() -> void:
	FrontConfig.server_override = "ws://127.0.0.1:%d" % Ports.at(9165) # no host listens: the door's own wait is all (9290 sat in the next job's block: its net_rtc)
	FrontConfig.party_override = PARTY
	var door: Control = load(DOOR_SCENE).instantiate()
	door.set("scene_changer", func(_path: String) -> void: pass)
	root.add_child(door)
	await frames(2)
	# 2: a friend's link names its host
	door.set("door_info", {"host": HOST, "found": true, "map": "cove"})
	SM.set("on", false)
	door.call("_show_variant")
	var off := found(texts_of(door), [HOST])
	SM.set("on", true)
	door.call("_show_variant")
	var on := found(texts_of(door), [HOST])
	check(LABELS[2], off.size() == 1 and on.is_empty(), "[off %s, on %s, variant %s]" % [off, on, door.get("variant")])
	# 1: the Rooms screen
	SM.set("on", false)
	var button := door.find_child("RoomsButton", true, false) as Button
	var screen: Control = null
	if button:
		button.pressed.emit()
		await frames(3)
		screen = door.find_child(SCREEN_NAME, true, false) as Control
	var switch := screen.find_child(SWITCH_NAME, true, false) as BaseButton if screen else null
	if switch == null:
		check(LABELS[1], false, "[screen %s, no %s]" % [screen != null, SWITCH_NAME])
	else:
		var rows: Array = []
		for code: String in ROOM_CODES:
			rows.append({"code": code, "map": "cove", "mode": "conquest", "tier": "normal", "humans": [2, 1], "bots": [3, 4],
				"ping_ms": 40.0, "friend": false})
		screen.call("show_rows", rows)
		var edit := screen.get("code_edit") as LineEdit
		edit.text = TYPED
		await frames(2)
		var seen_off := found(texts_of(screen), [TYPED])
		switch.button_pressed = true # the player's tap: the toggled signal sets the one setting
		await frames(3)
		var seen_on := found(texts_of(screen), [TYPED] + ROOM_CODES)
		var size := switch.size
		check(LABELS[1], seen_off == [TYPED] and seen_on.is_empty() and SM.call("is_on") and size.x >= TOUCH_PX and size.y >= TOUCH_PX,
			"[off shows %s, on shows %s, setting %s, switch %.0f x %.0f px]" % [seen_off, seen_on, SM.call("is_on"), size.x, size.y])
	FrontDoor._leave_server(self)
	door.queue_free()
	FrontConfig.server_override = ""
	FrontConfig.party_override = ""
	SM.set("on", false)
	await frames(3)

# ---- 3-5: a match ------------------------------------------------------------------------------

func _match() -> void:
	await boot(7)
	await freeze_ai() # nobody falls by chance: the one death here is the one the test makes
	var hud := main_node.get_node("HUD") as HUD
	var menu := main_node.get_node_or_null("SafetyMenu")
	# 3: the pause menu's party link (an online row; added here by hand, as FrontMatch does on a client)
	var front := main_node.get_node_or_null("FrontMatch")
	var was_party: Dictionary = FrontNet.party
	if front == null:
		check(LABELS[3], false, "[no FrontMatch in the match]")
	else:
		if front.get("_copy") == null:
			front.call("_add_party_rows")
		FrontNet.party = {"code": PARTY, "host": true}
		SM.set("on", false)
		await frames(2)
		var off := found(texts_of(main_node), [PARTY])
		SM.set("on", true)
		await frames(2)
		var on := found(texts_of(main_node), [PARTY])
		check(LABELS[3], off == [PARTY] and on.is_empty(), "[off %s, on %s]" % [off, on])
	FrontNet.party = was_party
	# the roster: what NetClient does with each row the server sends
	var own := player()
	var reds := team_units(BaseCharacter.Team.RED)
	var blues := team_units(BaseCharacter.Team.BLUE).filter(func(u: BaseCharacter) -> bool: return u != own)
	var units := [own, reds[0], blues[0], reds[1]]
	var humans := [true, true, true, false]
	var names := [OWN] + OTHERS
	var client := NetClient.new()
	client.gm = gm
	client.seat = 0
	for i in units.size():
		client.units[i] = units[i]
		client._roster[i] = {"team": int(units[i].team), "human": humans[i], "name": names[i]}
	# 4: off
	SM.set("on", false)
	client._build_roster()
	hud.kill_feed.entries.clear()
	hud.kill_feed.add_kill(blues[0], reds[0], false)
	var off := found(_drawn(hud), OTHERS)
	check(LABELS[4], off.size() == OTHERS.size() and own.character_name == OWN, "[the scoreboard and the kill feed show %s; own %s]" % [off, own.character_name])
	# 5: on (the switch lives on the Rooms screen, before a match; the feed's old rows are from before it)
	SM.set("on", true)
	client._build_roster()
	hud.kill_feed.entries.clear()
	hud.kill_feed.add_kill(blues[0], reds[0], false)
	if menu:
		menu.call("open_list")
		await frames(2)
	var on_open := found(texts_of(root) + _drawn(hud), OTHERS)
	if menu:
		menu.call("close")
	var killcam := main_node.get_node_or_null("Killcam") as Killcam
	await sim_seconds(5.0) # the replay ring needs the seconds before the kill
	own.health_component.take_damage(1000.0, false, reds[0])
	for i in 120:
		await physics_frame
		await process_frame
		if killcam and killcam.active:
			break
	await frames(2)
	var on_dead := found(texts_of(root) + _drawn(hud), OTHERS)
	var true_names := Moderation.true_name(reds[0]) == OTHERS[0] and Moderation.true_name(blues[0]) == OTHERS[1]
	var own_rows: Array = hud.scoreboard.rows(own.team).filter(func(r: Dictionary) -> bool: return r.get("is_player", false))
	var own_ok: bool = own.character_name == OWN and own_rows.size() == 1 and own_rows[0]["name"] == OWN
	check(LABELS[5], on_open.is_empty() and on_dead.is_empty() and own_ok and true_names and killcam != null and killcam.active,
		"[shown with the list open %s, in the killcam %s; own %s; true names %s; killcam %s; red human reads \"%s\"]" % [on_open, on_dead,
		own.character_name, true_names, killcam != null and killcam.active, reds[0].character_name])
	client.free()
	SM.set("on", false)
	await unboot()

## The texts the scoreboard and the kill feed draw (no Label: they draw_string)
func _drawn(hud: HUD) -> PackedStringArray:
	var out := PackedStringArray()
	for team: BaseCharacter.Team in [BaseCharacter.Team.BLUE, BaseCharacter.Team.RED]:
		for row: Dictionary in hud.scoreboard.rows(team):
			out.append(str(row["name"]))
	for entry: Dictionary in hud.kill_feed.entries:
		out.append(str(entry.get("killer", "")))
		out.append(str(entry.get("victim", "")))
	return out
