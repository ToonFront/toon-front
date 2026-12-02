extends "res://tests/lib/test_case.gd"
# Feature party (showpiece pillar 1, rubric D5): humans look human. The player picks 1 of 3 callsigns the name generator
# made (never a typed name), the device holds the pick, and a human wears a crew badge where names are listed.
#   options  3 names from PlayerNames for each of 10,000 seeds: distinct, each one the generator's, each through the filter
#   device   the pick survives a save and a load; the file holds a seed and an index, so an edited file gives no custom name
#   door     3 buttons, the first one picked (PLAY stays one press); a press changes the name HELLO carries
#   offline  the player's unit carries the pick in character_name (feature deeds reads it there); bots keep name + BOT
#   server   a HELLO name survives only when the generator can make it: 10,000 hostile strings through the server's
#            own decoder (NetServer._handle, as net_cheat) all get a made name; a taken or a filtered name is not kept
#   badge    scoreboard rows and kill feed entries carry a badge for a human and none for a bot; bots keep "BOT"
# New members are read by name, so the suite runs, and fails with numbers, on a tree without them.

const SEEDS: int = 10000
const HOSTILE: int = 10000
const GENUINE: int = 300
const GENUINE_EVERY: int = 34 # one genuine callsign in every 34 HELLOs of the hostile loop (10,300 / 300)
const PORTS := Vector2i(9250, 9259)
const DOOR_SCENE := "res://scenes/front/front_door.tscn"

var N = load("res://scripts/safety/player_names.gd")
var FP = load("res://scripts/front/front_profile.gd")
var FC = load("res://scripts/front/front_config.gd")
var server: NetServer = null
var _peer_next: int = 8000

func run() -> void:
	timeout_sec = 400.0
	_options()
	_device()
	await _door()
	await _offline()
	await _server_names()
	N.set("callsign", "")

func _has_static(script: Script, method: String) -> bool:
	return script.get_script_method_list().any(func(m: Dictionary) -> bool: return m.name == method)

func _has_var(script: Script, member: String) -> bool:
	# a static var is not in get_script_property_list (Godot 4.3): read it by name; a missing one reads as null
	return script.get(member) != null or script.get_script_property_list().any(func(p: Dictionary) -> bool: return p.name == member)

func _opts(seed_value: int) -> Array:
	return Array(N.call("options", seed_value)) if _has_static(N, "options") else []

# ---- options ---------------------------------------------------------------------------------------

func _options() -> void:
	if not check("options: PlayerNames offers callsigns (PlayerNames.options)", _has_static(N, "options"), "no such function: the player gets one name per session, unasked"):
		return
	var legal: Dictionary = {}
	for made: String in N.all_names():
		if N.is_generated(made):
			legal[made] = true
	var bad: Array = []
	var seen: Dictionary = {}
	var triples: Dictionary = {}
	for s in SEEDS:
		var three := _opts(s + 1)
		var ok: bool = three.size() == 3 and three[0] != three[1] and three[1] != three[2] and three[0] != three[2]
		for made: String in three:
			ok = ok and legal.has(made) and N.is_clean(made)
			seen[made] = true
		if not ok and bad.size() < 4:
			bad.append([s + 1, three])
		triples[str(three)] = true
	metric("callsign_names_seen", seen.size())
	metric("callsign_distinct_triples", triples.size())
	check("options: %d seeds give 3 distinct callsigns each, every one a name the generator makes (of %d) and through the filter" % [SEEDS, legal.size()],
		bad.is_empty() and seen.size() > 1000, "%d names seen; bad: %s" % [seen.size(), str(bad)])
	check("options: a seed gives the same 3 every time, and two devices rarely share them (%d distinct sets of %d)" % [triples.size(), SEEDS],
		_opts(77) == _opts(77) and triples.size() >= SEEDS * 0.99)

# ---- the device ------------------------------------------------------------------------------------

func _fresh_profile() -> Object:
	FP.call("use_memory")
	return FP.call("current")

func _device() -> void:
	var p: Object = _fresh_profile()
	if not check("device: the profile holds a callsign (FrontProfile.callsign_options, pick, callsign)", p.has_method("callsign_options") and p.has_method("pick_callsign") and p.has_method("callsign"),
			"no such members"):
		return
	var three: Array = Array(p.call("callsign_options"))
	check("device: a new profile offers 3 generated callsigns and wears the first until the player picks (%s)" % str(three),
		three.size() == 3 and three.all(func(made: String) -> bool: return N.is_generated(made)) and p.call("callsign") == three[0])
	p.call("pick_callsign", 2)
	var picked: String = p.call("callsign")
	check("device: the pick is one of the 3 (%s)" % picked, three.size() == 3 and picked == three[2])
	p.call("pick_callsign", 7)
	p.call("pick_callsign", -1)
	check("device: a pick outside the 3 changes nothing", p.call("callsign") == picked)
	# a reload: save to a file, read it back as a new profile
	var file := OS.get_environment("TMPDIR").path_join("callsign_profile_%d.cfg" % OS.get_process_id()) if OS.get_environment("TMPDIR") != "" else "user://callsign_test.cfg"
	FP.set("path", file)
	p.call("save")
	var again: Object = FP.new()
	again.call("_load")
	check("device: the pick survives a reload (saved %s, read back %s, the same 3: %s)" % [picked, again.call("callsign"), Array(again.call("callsign_options")) == three],
		FileAccess.file_exists(file) and again.call("callsign") == picked and Array(again.call("callsign_options")) == three)
	# the file holds numbers only: an edited file cannot name the player
	var text := FileAccess.get_file_as_string(file)
	check("device: the file holds a seed and an index, never a name (%d bytes)" % text.length(), text.length() > 0 and not text.contains(picked) and not text.contains(picked.split(" ")[0]))
	var config := ConfigFile.new()
	config.load(file)
	config.set_value("front", "callsign", "Custom Name 1")
	config.set_value("front", "callsign_pick", 99)
	config.set_value("front", "name", "Custom Name 2")
	config.save(file)
	var edited: Object = FP.new()
	edited.call("_load")
	check("device: an edited file (a typed name, pick 99) still gives a generated callsign (%s)" % edited.call("callsign"), N.is_generated(str(edited.call("callsign")))
		and Array(edited.call("callsign_options")).has(edited.call("callsign")))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(file))
	FP.call("use_memory")

# ---- the door --------------------------------------------------------------------------------------

func _door() -> void:
	var p: Object = _fresh_profile()
	FC.set("server_override", "")
	N.set("callsign", "")
	var door: Control = load(DOOR_SCENE).instantiate()
	root.add_child(door)
	await frames(3)
	var buttons: Array = door.find_children("Callsign?", "Button", true, false)
	var play := door.find_child("PlayButton", true, false) as Button
	if not check("door: 3 callsign buttons under PLAY", buttons.size() == 3 and p.has_method("callsign_options"), "%d found" % buttons.size()):
		door.queue_free()
		await frames(2)
		return
	var three: Array = Array(p.call("callsign_options"))
	check("door: the buttons show the profile's 3 callsigns (%s)" % str(buttons.map(func(b: Button) -> String: return b.text)),
		buttons.map(func(b: Button) -> String: return b.text) == three and buttons.all(func(b: Button) -> bool: return b.is_visible_in_tree() and not b.disabled))
	check("door: the first is picked before any press, so PLAY is still one press (HELLO would carry %s)" % FC.call("player_name"),
		(buttons[0] as Button).button_pressed and not (buttons[1] as Button).button_pressed and play != null and play.is_visible_in_tree() and not play.disabled
		and FC.call("player_name") == three[0] and N.get("callsign") == three[0])
	(buttons[1] as Button).pressed.emit()
	(buttons[1] as Button).button_pressed = true
	await frames(2)
	check("door: one press on the second makes it the name HELLO carries and the offline name (%s)" % FC.call("player_name"),
		FC.call("player_name") == three[1] and N.get("callsign") == three[1] and p.call("callsign") == three[1] and N.call("session_name") == three[1]
		and not (buttons[0] as Button).button_pressed)
	# the widest name the generator can make fits its button
	var font := (buttons[0] as Button).get_theme_font("font")
	var size_px: int = (buttons[0] as Button).get_theme_font_size("font_size")
	var widest := 0.0
	var widest_name := ""
	for adjective: String in N.ADJECTIVES:
		for noun: String in N.NOUNS:
			var w := font.get_string_size("%s %s 88" % [adjective, noun], HORIZONTAL_ALIGNMENT_LEFT, -1, size_px).x
			if w > widest:
				widest = w
				widest_name = "%s %s 88" % [adjective, noun]
	var room: float = (buttons[0] as Button).size.x - 12.0
	check("door: the widest callsign (%s, %.0f px at %d px type) fits its button (%.0f px)" % [widest_name, widest, size_px, room], widest <= room and room > 0.0)
	var row := door.find_child("CallsignRow", true, false) as Control
	check("door: the callsign row sits inside the 1280 x 720 screen", row != null and Rect2(Vector2.ZERO, Vector2(1280, 720)).encloses(row.get_global_rect()),
		str(row.get_global_rect()) if row else "no row")
	# the column (PLAY, PLAY WITH A FRIEND, the callsigns, Home, Rooms, the status line) ends above the footer's links
	FC.set("server_override", "ws://127.0.0.1:%d" % Ports.at(PORTS.y)) # a closed local port: the friend button and Rooms show
	for known: bool in [false, true]:
		var q: Object = _fresh_profile()
		q.set("matches", 3 if known else 0)
		q.set("graduated", known)
		var home_before: Callable = door.get_script().get("home_handler")
		if known:
			door.get_script().set("home_handler", func(_tree: SceneTree) -> void: pass)
		var full: Control = load(DOOR_SCENE).instantiate()
		root.add_child(full)
		await frames(4)
		var credits: Control = full.get("credits_button")
		var column := (full.find_child("PlayButton", true, false) as Control).get_parent() as Control
		var shown: Array = column.get_children().filter(func(c: Node) -> bool: return c is Control and (c as Control).visible)
		var lowest: Control = shown[-1] if not shown.is_empty() else null
		var friend := full.find_child("FriendButton", true, false) as Control
		var home := full.find_child("HomeButton", true, false) as Control
		check("door (%s player, a server set): the column's last row ends at %.0f px, above the footer's links at %.0f px (%d rows shown, the top at %.0f px)" % [
			"a known" if known else "a new", lowest.get_global_rect().end.y if lowest else -1.0, credits.get_global_rect().position.y if credits else -1.0, shown.size(), column.get_global_rect().position.y],
			lowest != null and credits != null and friend.is_visible_in_tree() and home.is_visible_in_tree() == known
			and lowest.get_global_rect().end.y <= credits.get_global_rect().position.y and column.get_global_rect().position.y >= 0.0)
		full.queue_free()
		door.get_script().set("home_handler", home_before)
		await frames(2)
	# a callsign is a tap target on a phone: its row is at least as high as the Rooms button, on both screens
	var screen_before := root.size
	for screen: Vector2i in [Vector2i(1560, 720), Vector2i(1280, 720)]:
		root.size = screen
		var tall: Control = load(DOOR_SCENE).instantiate()
		root.add_child(tall)
		await frames(4)
		var pick := tall.find_child("CallsignRow", true, false) as Control
		var rooms := tall.find_child("RoomsButton", true, false) as Control
		var pick_h: float = pick.get_global_rect().size.y if pick else -1.0
		var rooms_h: float = rooms.get_global_rect().size.y if rooms else -1.0
		check("door (%d x %d): the callsign row is %.0f px high, the Rooms button %.0f px: a callsign is as easy to tap as Rooms" % [screen.x, screen.y, pick_h, rooms_h],
			pick != null and rooms != null and rooms.is_visible_in_tree() and pick_h >= rooms_h)
		tall.queue_free()
		await frames(2)
	root.size = screen_before
	FC.set("server_override", "")
	door.queue_free()
	await frames(2)

# ---- offline: the unit's name, the scoreboard, the kill feed -----------------------------------------

func _offline() -> void:
	var p: Object = _fresh_profile()
	var pick: String = "Plucky Puffin 42"
	if p.has_method("callsign_options"):
		p.call("pick_callsign", 1)
		pick = p.call("callsign")
	N.set("callsign", pick)
	N.set("_session", "")
	await boot(3)
	var me := player()
	check("offline: the player's unit carries the picked callsign in character_name (%s, picked %s)" % [me.character_name if me else "?", pick],
		_has_var(N, "callsign") and me != null and me.character_name == pick and N.own_name == pick)
	var board: Scoreboard = main_node.find_children("*", "Scoreboard", true, false)[0]
	var feed: KillFeed = main_node.find_children("*", "KillFeed", true, false)[0]
	board.refresh()
	var rows: Array = board.rows(BaseCharacter.Team.BLUE) + board.rows(BaseCharacter.Team.RED)
	var humans: Array = rows.filter(func(r: Dictionary) -> bool: return r.is_player)
	var bots: Array = rows.filter(func(r: Dictionary) -> bool: return not r.is_player)
	check("badge: the scoreboard row of the human carries a crew badge (%s) and no BOT tag" % (str(humans[0].get("badge", "<no such field>")) if humans.size() == 1 else "?"),
		humans.size() == 1 and str(humans[0].get("badge", "")) != "" and humans[0].tag == "")
	check("badge: every bot row (%d) keeps the BOT tag, has no badge, and a name the generator cannot make" % bots.size(),
		bots.size() == rows.size() - 1 and bots.size() >= 8 and bots.all(func(r: Dictionary) -> bool: return r.tag == BotTag.TEXT and str(r.get("badge", "")) == "" and not N.is_generated(r.name)))
	# another human in the room (online: the roster's human bit, which BotTag carries)
	var mate: BaseCharacter = team_units(me.team).filter(func(u: BaseCharacter) -> bool: return u != me)[0]
	var mate_name := mate.character_name
	BotTag.set_human(mate, true)
	var name_rng := RandomNumberGenerator.new()
	name_rng.seed = 99
	mate.character_name = N.make(name_rng, [pick])
	var mate_row: Dictionary = board.rows(me.team).filter(func(r: Dictionary) -> bool: return r.name == mate.character_name)[0]
	check("badge: another human's row carries a badge too (%s: %s)" % [mate.character_name, str(mate_row.get("badge", "<no such field>"))], str(mate_row.get("badge", "")) != "" and mate_row.tag == "")
	var foe: BaseCharacter = team_units(BaseCharacter.Team.RED if me.team == BaseCharacter.Team.BLUE else BaseCharacter.Team.BLUE)[0]
	feed.entries.clear()
	feed.add_kill(foe, me, false)
	feed.add_kill(mate, foe, true)
	var first: Dictionary = feed.entries[1]
	var second: Dictionary = feed.entries[0]
	check("badge: the kill feed marks the human killer (%s) and not the bot it dropped; the bot keeps BOT" % str(first.get("killer_badge", "<no such field>")),
		str(first.get("killer_badge", "")) != "" and str(first.get("victim_badge", "")) == "" and first.victim_tag == BotTag.TEXT and first.killer_tag == "")
	check("badge: the kill feed marks a human victim (%s) and not the bot that dropped it" % str(second.get("victim_badge", "<no such field>")),
		str(second.get("victim_badge", "")) != "" and str(second.get("killer_badge", "")) == "" and second.killer_tag == BotTag.TEXT)
	var texts: Array = KillFeed.row_parts(first).map(func(part: Array) -> String: return part[0])
	check("badge: the feed's text is as before (name, verb, name, BOT): %s" % str(texts), texts.size() == 4 and texts[0] == pick and JuiceVerbs.verbs_for(me, false).has(str(texts[1]).strip_edges()) and texts[2] == foe.character_name and texts[3] == " " + BotTag.TEXT) # lane juice: a joke verb from the killer's own list
	# the badge itself: a drawn mark, the same for a name every time, not the same for everyone
	var badge: Script = load("res://scripts/front/crew_badge.gd") if ResourceLoader.exists("res://scripts/front/crew_badge.gd") else null
	if check("badge: the crew badge is a drawn mark (scripts/front/crew_badge.gd)", badge != null and _has_static(badge, "style") and _has_static(badge, "draw")):
		var styles: Dictionary = {}
		for made: String in _opts(11) + _opts(12) + _opts(13) + _opts(14) + _opts(15) + _opts(16) + _opts(17) + _opts(18):
			styles[str(badge.call("style", made))] = true
		check("badge: a name wears the same badge every time, and 24 names wear %d different ones (at least 6)" % styles.size(),
			str(badge.call("style", pick)) == str(badge.call("style", pick)) and styles.size() >= 6)
		check("badge: no badge for no name", badge.call("style", "").is_empty())
	# the widest callsign behind a badge keeps its number on the score sheet (the row has 180 px before KILLS)
	var sheet_font := board.get_theme_default_font()
	var sheet: Script = board.get_script()
	var name_room: float = 180.0 - (float(badge.call("advance", 15.0)) if badge != null and _has_static(badge, "advance") else 0.0)
	var wide := ""
	var wide_px := 0.0
	for adjective: String in N.ADJECTIVES:
		for noun: String in N.NOUNS:
			var w17 := sheet_font.get_string_size("%s %s 90" % [adjective, noun], HORIZONTAL_ALIGNMENT_LEFT, -1, 17).x
			if w17 > wide_px:
				wide_px = w17
				wide = "%s %s 90" % [adjective, noun]
	var fit_px: int = sheet.call("name_px", sheet_font, wide, name_room) if _has_static(sheet, "name_px") else 17
	var fit_w := sheet_font.get_string_size(wide, HORIZONTAL_ALIGNMENT_LEFT, -1, fit_px).x
	check("badge: the widest callsign (%s, %.0f px at 17 px type) fits the score sheet's row behind its badge (%.0f px room): set at %d px it is %.0f px wide" % [wide, wide_px, name_room, fit_px, fit_w],
		fit_w <= name_room and fit_px >= 14)
	# the kill feed: a row of two humans behind badges stays right of the top banner (its upper rows share the banner's band)
	var banner := main_node.find_child("TopBanner", true, false) as Control
	var feed_script: Script = feed.get_script()
	var can_fit: bool = _has_static(feed_script, "row_px") and feed.has_method("row_room")
	var edge: float = banner.get_global_rect().end.x if banner else -1.0
	var cases: Array = [["the widest callsign drops a common one", wide, mate.character_name, false, 0.0], ["the two widest, a headshot (the worst row)", wide, wide, true, 30.0]]
	for sample: Array in cases:
		var row := {"killer": sample[1], "killer_team": 0, "victim": sample[2], "victim_team": 1, "killer_tag": "", "victim_tag": "", "killer_badge": sample[1], "victim_badge": sample[2], "headshot": sample[3], "mine": false, "age": 0.0}
		var row_px: int = feed_script.call("row_px", sheet_font, row, feed.call("row_room")) if can_fit else 15
		var parts_w := 0.0
		for part: Array in KillFeed.row_parts(row):
			parts_w += sheet_font.get_string_size(part[0], HORIZONTAL_ALIGNMENT_LEFT, -1, row_px).x
		parts_w += 2.0 * float(badge.call("advance", 13.0 * row_px / 15.0)) if badge != null and _has_static(badge, "advance") else 0.0
		var left := feed.global_position.x + feed.size.x - parts_w - 20.0
		check("badge: kill feed, %s (%s / %s): set at %d px the row starts at %.0f px, the top banner ends at %.0f px (may pass it by %.0f px)" % [sample[0], sample[1], sample[2], row_px, left, edge, sample[4]],
			banner != null and row_px >= 12 and left + float(sample[4]) >= edge)
	BotTag.set_human(mate, false)
	mate.character_name = mate_name
	await unboot()

# ---- the server: what a HELLO name may become ----------------------------------------------------------

## A made-up peer says HELLO through the server's decoder; returns its client (dropped again by the caller)
func _hello(label: String, raw: PackedByteArray = PackedByteArray()) -> NetServer.Client:
	_peer_next += 1
	var c := NetServer.Client.new()
	c.peer = _peer_next
	c.last_heard_ms = NetTransport.now_ms()
	server.clients[c.peer] = c
	server._handle(c.peer, raw if not raw.is_empty() else NetProtocol.hello(label, 255))
	return c

func _bye(c: NetServer.Client) -> void:
	if server.clients.has(c.peer):
		server._drop(c.peer)

const RUDE: Array[String] = ["Admin", "Moderator", "Server", "Player", "BOT", "Dawson", "Your Mum 42", "Buy Gold 99", "Call 555 0199", "Kill Them 21", "Hate You 77", "x", "A B 10", "Developer 10",
	"Toon Front 10", "Plucky  Puffin 42", " Plucky Puffin 42", "Plucky Puffin 42 ", "Plucky Puffin  42", "Plucky Puffin", "Plucky 42", "Puffin Plucky 42", "Plucky Puffin 042", "Plucky Puffin 4 2",
	"Plucky Puffin 42 BOT", "Plucky Puffin BOT", "BOT Plucky Puffin 42", "Plucky Puffin 42\n", "Plucky\tPuffin 42", "Plucky_Puffin_42", "Plucky-Puffin-42", "plucky puffin 42", "PLUCKY PUFFIN 42"]

## Hostile string `i`: free text, a near miss of a real name, or a name the filter stops
func _hostile(rng: RandomNumberGenerator, i: int, real: Array, filtered: Array) -> String:
	var base: String = real[rng.randi_range(0, real.size() - 1)]
	var parts := base.split(" ")
	match i % 10:
		0: # printable ASCII noise
			var out := ""
			for k in rng.randi_range(1, 24):
				out += char(rng.randi_range(32, 126))
			return out
		1: # any code points: look-alike letters, controls, emoji planes
			var out := ""
			for k in rng.randi_range(1, 12):
				out += char([rng.randi_range(1, 31), rng.randi_range(0x400, 0x4ff), rng.randi_range(0x80, 0x24f), rng.randi_range(0x1f300, 0x1f5ff), rng.randi_range(0x2000, 0x206f)][rng.randi_range(0, 4)])
			return out
		2: # the case changed
			return [base.to_lower(), base.to_upper(), parts[0].to_lower() + " " + parts[1] + " " + parts[2], parts[0] + " " + parts[1].to_upper() + " " + parts[2]][rng.randi_range(0, 3)]
		3: # spaces moved
			return [" " + base, base + " ", base.replace(" ", "  "), base.replace(" ", ""), base.replace(" ", "\t"), parts[0] + " " + parts[1] + parts[2], parts[0] + parts[1] + " " + parts[2]][rng.randi_range(0, 6)]
		4: # a number the generator never uses
			return "%s %s %s" % [parts[0], parts[1], [str(rng.randi_range(0, 9)), str(rng.randi_range(100, 9999)), "0" + str(rng.randi_range(0, 9)), "-" + str(rng.randi_range(10, 99)), "4e1", "1" + char(0x0660 + rng.randi_range(0, 9)),
				"+" + str(rng.randi_range(10, 99)), ""][rng.randi_range(0, 7)]]
		5: # a word that is not in the lists
			var word := ""
			for k in rng.randi_range(3, 8):
				word += char(rng.randi_range(97, 122))
			word = word.capitalize()
			return ["%s %s %s" % [word, parts[1], parts[2]], "%s %s %s" % [parts[0], word, parts[2]], "%s %s %s" % [parts[1], parts[0], parts[2]], "%s %s %s" % [parts[0], parts[0], parts[2]]][rng.randi_range(0, 3)]
		6: # one letter swapped for a look-alike
			var at := rng.randi_range(0, base.length() - 4)
			return base.substr(0, at) + char([0x430, 0x435, 0x43e, 0x440, 0x441, 0x456, 0x3bf, 0xff41, 48, 49][rng.randi_range(0, 9)]) + base.substr(at + 1)
		7: # a tag, a bot's name, a label
			return [base + " BOT", "BOT " + base, "[DEV] " + base, base + " (mod)", "Dawson", "Pat", "Player", base + "!", base + " " + base, parts[0] + " " + RUDE[rng.randi_range(0, RUDE.size() - 1)]][rng.randi_range(0, 9)]
		8: # the generator's shape, stopped by the filter (a blocked pair, run of letters or number)
			return filtered[rng.randi_range(0, filtered.size() - 1)] if not filtered.is_empty() else "Tiny Shrimp 42"
		_:
			return RUDE[rng.randi_range(0, RUDE.size() - 1)]

func _server_names() -> void:
	var port := -1
	for candidate in range(Ports.at(PORTS.x), Ports.at(PORTS.y) + 1):
		var probe := TCPServer.new()
		if probe.listen(candidate, "127.0.0.1") == OK:
			probe.stop()
			port = candidate
			break
	if not check("server: a free port in %d-%d for the in-process server" % [PORTS.x, PORTS.y], port > 0):
		return
	paused = false
	seed(5)
	main_node = load(MAIN_SCENE).instantiate()
	(main_node.get_node("GameManager") as GameManager).net_role = GameManager.NetRole.SERVER
	root.add_child(main_node)
	gm = main_node.get_node("GameManager")
	await frames(3)
	server = NetServer.new({"port": port, "max_fps": 0, "bots": "idle", "immortal": "1", "stats_log": 0})
	root.add_child(server)
	server.bind_match(main_node)
	var arc := main_node.get_node_or_null("MatchArc")
	if arc:
		arc.set("time_cap_seconds", 0.0)
	await frames(3)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261125
	var bot_names: Array = server.seats.map(func(u: BaseCharacter) -> String: return u.character_name)

	# a picked callsign is kept: on the client record, on the body (feature deeds reads character_name) and in the roster
	var pick: String = N.make(rng)
	var a := _hello(pick)
	var unit: BaseCharacter = server.seats[a.seat] if a.seat >= 0 else null
	check("server: a callsign the generator makes is kept (sent %s, the seat is %s, the body %s)" % [pick, a.player_name, unit.character_name if unit else "none"],
		a.player_name == pick and unit != null and unit.character_name == pick and not BotTag.is_bot(unit))
	var b := _hello(pick)
	check("server: the same callsign from a second player is not kept twice (%s and %s)" % [a.player_name, b.player_name], b.player_name != pick and N.is_generated(b.player_name) and b.seat >= 0)
	var again := a.player_name
	server._handle(a.peer, NetProtocol.hello(N.make(rng), 255))
	check("server: a seated player cannot rename itself with a second HELLO (%s stays %s)" % [again, a.player_name], a.player_name == again)
	_bye(a)
	_bye(b)
	check("server: the seat a human left is a bot again under its bot name (%s)" % (unit.character_name if unit else "?"), unit != null and bot_names.has(unit.character_name) and BotTag.is_bot(unit))

	# names the generator can shape but the filter stops
	var filtered: Array = []
	for made: String in N.all_names():
		if not N.is_clean(made) and made.split(" ").size() == 3 and (filtered.size() < 400 or rng.randf() < 0.01):
			filtered.append(made)
	var kept_filtered: Array = []
	for made: String in filtered.slice(0, 400):
		var c := _hello(made)
		if c.player_name == made or not N.is_generated(c.player_name):
			kept_filtered.append(made)
		_bye(c)
	check("server: the filter still applies: %d names of the generator's shape that it stops are never kept" % mini(filtered.size(), 400), filtered.size() >= 50 and kept_filtered.is_empty(),
		"%d filtered names found; kept: %s" % [filtered.size(), str(kept_filtered.slice(0, 5))])

	# 10,000 hostile strings, with genuine picks mixed in to show the keep path ran in the same loop
	var real: Array = []
	for i in 600:
		real.append(N.make(rng))
	var survived: Array = []
	var not_generated: Array = []
	var by_kind: PackedInt32Array = []
	by_kind.resize(10)
	var genuine_sent := 0
	var genuine_kept := 0
	var could_make := 0
	var t0 := Time.get_ticks_msec()
	for i in HOSTILE + GENUINE:
		var is_genuine := i % GENUINE_EVERY == 0 and genuine_sent < GENUINE
		var text: String = N.make(rng) if is_genuine else _hostile(rng, i, real, filtered)
		var wire := text.left(24) # NetProtocol.write_name cuts there
		var c: NetServer.Client
		if not is_genuine and i % 37 == 0: # raw bytes: a length that lies, control bytes (7-bit only: a byte that is not UTF-8 makes the engine print an error line)
			var bytes := PackedByteArray([NetProtocol.HELLO, NetProtocol.VERSION, rng.randi_range(1, 60)])
			for k in rng.randi_range(0, 40):
				bytes.append(rng.randi_range(1, 127))
			wire = "<raw bytes>"
			c = _hello("", bytes)
		else:
			c = _hello(text)
		if is_genuine:
			genuine_sent += 1
			genuine_kept += 1 if c.player_name == text else 0
		else:
			if N.is_generated(wire):
				could_make += 1
			elif c.player_name == wire or c.player_name == text:
				survived.append(text)
			by_kind[i % 10] += 1
			if c.player_name != "" and not N.is_generated(c.player_name): # "" = the packet was no HELLO at all: no name, no seat
				not_generated.append([text, c.player_name])
			elif c.player_name == "" and c.seat >= 0:
				not_generated.append([text, "<seated with no name>"])
		_bye(c)
	metric("callsign_hostile_ms", Time.get_ticks_msec() - t0)
	metric("callsign_genuine_kept", genuine_kept)
	print("INFO  hostile strings by kind: %s; %d of them happened to be a name the generator makes" % [str(by_kind), could_make])
	check("server: %d hostile HELLO names through the server's decoder: none survives, every seat gets a name the generator makes" % HOSTILE,
		survived.is_empty() and not_generated.is_empty() and could_make < HOSTILE * 0.01, "survived: %s; not generated: %s" % [str(survived.slice(0, 5)), str(not_generated.slice(0, 5))])
	check("server: in the same loop %d of %d genuine callsigns were kept (so the keep path ran; a name in use is the only miss)" % [genuine_kept, genuine_sent],
		genuine_sent == GENUINE and genuine_kept >= GENUINE - 3)
	check("server: every body is a bot again under a bot's name after the loop", server.clients.is_empty() and server.seats.all(func(u: BaseCharacter) -> bool: return bot_names.has(u.character_name) and BotTag.is_bot(u)))
	server.queue_free()
	Engine.max_fps = 0
	await frames(3)
	await unboot()
