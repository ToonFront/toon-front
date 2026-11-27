extends "res://tests/suites/rooms_party.gd"
# Feature party (showpiece pillar 7, rubric E1): the path a player takes to play with a friend, walked through the real
# screens and counted in taps. A tap is one press of a visible, enabled button, or one key press.
#   host    from the door, and from inside an online match: the presses to a copied party link (limit 1 each)
#   friend  the link, then the presses to a seat on the host's side (limit 1)
#   side    a bot gives up its seat; with the party's side full of humans the friend waits (never the other side
#           unasked), takes the seat that opens, or asks for the other side
#   back    the server is away, so the friend plays offline; back online it still lands on the host's side
# One room host runs in this process (as rooms_party), with one room child: the deploy's shape. The player whose
# taps are counted is the real door and match scene of this process; everyone else is raw packets, so the suite
# runs on the base build and fails there with numbers. 2 Godot processes.

const DOOR_SCENE := "res://scenes/front/front_door.tscn"
const PARTY_RULE := 84 # scripts/front/front_net.gd
const RULE_ANY_SIDE := 2 # feature party: "seat me on either side" from a friend who waits
const INFO_WAITING := 16 # feature party: PARTY_INFO bit, "your party's side is full: you wait"
const TAP_LIMIT := 1
const WAIT_S := 4.0 # how long a waiting friend must stay unseated before the check reads it

var taps: int = 0
var said: PackedStringArray = []
var live: Array = [] # raw clients that must keep talking
var port: int = 0
var prefix: String = ""
var first_proc: int = 0 # the room children of the host that runs now start here in `procs`
var FC: Script = load("res://scripts/front/front_config.gd")

func run() -> void:
	timeout_sec = 420.0
	net_setup("party-path")
	Host = load(HOST_PATH)
	port = free_port_from(Ports.at(9260), Ports.at(9260) + 1)
	if not check("a free port for the room host in this process", port > 0):
		return
	prefix = work_dir.path_join("pp")
	_start_host()
	await _host_path()
	await _full_side()
	await _friend_path()
	await _back_online()
	MapRegistry.reset() # the offline and online matches of this process leave the map's data behind (a leak line at quit)
	stop_all()
	await wall_wait(0.5)
	check_logs_clean()

func _start_host() -> void:
	host = Host.new({"port": str(port), "room_ports": "%d-%d" % [Ports.at(9260) + 4, Ports.at(9260) + 7], "max_rooms": "1",
		"room_idle_s": "60", "connect_limit": "0", "map": "cove", "bots": "idle", "stats_log": "0", "quit_after": str(int(timeout_sec + 30)),
		"room_report": prefix, "room_log": prefix, "report": work_dir.path_join("host_pp.jsonl")})
	root.add_child(host)

# ---- helpers --------------------------------------------------------------------------------

## One press of a button the player can see and press
func tap(node: Node, what: String) -> bool:
	var button := node as BaseButton
	if button == null or not button.is_visible_in_tree() or button.disabled:
		said.append("%s: not on screen" % what)
		return false
	taps += 1
	said.append(what)
	button.pressed.emit()
	return true

## Pumps the raw clients (a waiting one pings, so the server keeps it) until `done` or `seconds` of wall time
func until(seconds: float, done: Callable = Callable()) -> bool:
	var end := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < end:
		for r: Raw in live:
			r.pump()
			if r.seat < 0 and r.connected() and Time.get_ticks_msec() - int(r.get_meta("ping_ms", 0)) > 500:
				r.set_meta("ping_ms", Time.get_ticks_msec())
				r.send(NetProtocol.ping(Time.get_ticks_msec() & 0x7FFFFFFF))
		if done.is_valid() and done.call():
			return true
		OS.delay_msec(4)
		await process_frame
	return false

## A raw joiner: (PARTY_JOIN), POOL, HELLO with a team wish; returns once it is seated, refused or `seconds` are over
func raw_join(code: String, team_wish: int = 255, seconds: float = BOOT_S) -> Raw:
	var r := Raw.new(port)
	live.append(r)
	await until(8.0, r.connected)
	if code != "":
		r.send(coded(PARTY_JOIN, code))
	r.send(PackedByteArray([POOL, POINTER]))
	r.send(NetProtocol.hello("Raw", team_wish, 100))
	await until(seconds, func() -> bool: return r.seat >= 0 or r.refused >= 0 or r.closed())
	return r

## The team of a raw client's seat, from the room's own "seated" rows (the newest row of that seat); -1: not seated
func team_of(r: Raw) -> int:
	if r.seat < 0:
		return -1
	room_procs(prefix)
	var team := -1
	for proc: Dictionary in procs.slice(first_proc):
		for row: Dictionary in events(proc, "seated"):
			if int(row.seat) == r.seat:
				team = int(row.team)
	return team

## The bot whose seat the newest "seated" row of `seat` took ("" = none)
func bot_left(seat: int) -> String:
	room_procs(prefix)
	var bot := ""
	for proc: Dictionary in procs.slice(first_proc):
		for row: Dictionary in events(proc, "seated"):
			if int(row.seat) == seat:
				bot = str(row.get("bot", ""))
	return bot

func room_counts() -> Array:
	return seats_of(host.rooms[0].id) if not host.rooms.is_empty() else []

func own_client() -> NetClient:
	return root.get_node_or_null("NetClient") as NetClient

func own_team() -> int:
	var client := own_client()
	return int(client.player.team) if client and client.seat >= 0 and client.player and is_instance_valid(client.player) else -1

func fresh_profile(matches: int) -> void:
	FrontProfile.use_memory()
	var p := FrontProfile.current()
	p.matches = matches
	p.beginner_matches = mini(matches, 2)
	p.graduated = matches > 0
	p.graduation_said = matches > 0

func new_door() -> Control:
	var door: Control = load(DOOR_SCENE).instantiate()
	root.add_child(door)
	current_scene = door
	await frames(2)
	return door

func drop_scene() -> void:
	paused = false
	var scene := current_scene
	if scene and is_instance_valid(scene):
		scene.queue_free()
	current_scene = null
	main_node = null
	gm = null
	var client := own_client()
	if client:
		client.leave()
		client.name = "NetClientGone"
		client.queue_free()
	await until(0.3)
	NetBoot.mode = NetBoot.Mode.OFFLINE
	NetBoot.server_url = ""
	for key: String in ["connect", "party", "friend"]:
		NetBoot.options.erase(key)
	FrontConfig.server_override = ""
	FrontConfig.party_override = ""
	FrontDoor.room = ""

## Waits until this process plays a match in `role` with its own unit in it
func in_match(role: int, seconds: float) -> bool:
	return await until(seconds, func() -> bool:
		var scene := current_scene
		if scene is Main and is_instance_valid(scene):
			var manager := scene.get_node("GameManager") as GameManager
			if manager.net_role == role and characters().any(func(c: Node) -> bool: return c is Player and c.is_inside_tree()):
				main_node = scene
				gm = manager
				return role != GameManager.NetRole.CLIENT or own_team() >= 0
		return false)

## The link this build last put on the clipboard (FrontConfig.copied; the base keeps none: the pause menu's link row)
func copied_link() -> String:
	var copied = FC.get("copied")
	if copied != null:
		return str(copied)
	var row := main_node.get_node_or_null("PauseMenu/Root/Panel/Rows/InviteLink") as Label if main_node else null
	var button := main_node.get_node_or_null("PauseMenu/Root/Panel/Rows/InviteButton") as Button if main_node else null
	return row.text if row and button and button.text.contains("copied") else ""

static func link_code(link: String) -> String:
	for part in link.get_slice("?", 1).split("&", false):
		if part.begins_with("party="):
			return FrontNet.clean_code(part.trim_prefix("party="))
	return ""

## The link's query keys, sorted
static func link_keys(link: String) -> Array:
	var keys: Array = []
	for part in link.get_slice("?", 1).split("&", false):
		keys.append(part.get_slice("=", 0))
	keys.sort()
	return keys

func pause_menu() -> PauseMenu:
	return main_node.get_node_or_null("PauseMenu") as PauseMenu if main_node else null

func press_pause() -> void:
	taps += 1
	said.append("pause key")
	pause_menu().toggle()

func press_key(key: Key, what: String) -> void:
	taps += 1
	said.append(what)
	for down in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = key
		event.keycode = key
		event.pressed = down
		Input.parse_input_event(event)
		await frames(2)

# ---- the host: the presses to a copied link --------------------------------------------------

var host_code: String = ""
var bob: Raw = null

func _host_path() -> void:
	fresh_profile(3)
	FrontConfig.server_override = "ws://127.0.0.1:%d" % port
	var door := await new_door()
	await until(BOOT_S, func() -> bool: return not door.door_info.is_empty()) # the wake ping opened the room: it is warm
	taps = 0
	said.clear()
	var friend_button := door.find_child("FriendButton", true, false)
	var link := ""
	if friend_button and tap(friend_button, "PLAY WITH A FRIEND"):
		await frames(2)
		link = copied_link()
	else: # the base: PLAY, then the pause menu's row
		tap(door.play_button, "PLAY")
		if await in_match(GameManager.NetRole.CLIENT, 20.0):
			await until(3.0, func() -> bool: return str(FrontNet.party.get("code", "")) != "")
			press_pause()
			await frames(2)
			tap(main_node.get_node_or_null("PauseMenu/Root/Panel/Rows/InviteButton"), "Copy invite link")
			await frames(2)
			link = copied_link()
			pause_menu().close()
	var door_taps := taps
	metric("host_taps_from_door", door_taps)
	check("host, from the door: %d press(es) to a copied party link (limit %d) [%s]" % [door_taps, TAP_LIMIT, ", ".join(said)],
		link_code(link) != "" and door_taps <= TAP_LIMIT, "link '%s'" % link)
	var seated := await in_match(GameManager.NetRole.CLIENT, 20.0)
	await until(5.0, func() -> bool: return str(FrontNet.party.get("code", "")) != "")
	host_code = str(FrontNet.party.get("code", ""))
	check("the host is seated online, the host of the party its link names (%s), and the link carries the code only: keys %s"
		% [host_code, str(link_keys(link))], seated and host_code != "" and link_code(link) == host_code and FrontNet.party.get("host", false)
		and link_keys(link) in [["party"], ["door", "party", "server"]] and link.count(host_code) == 1, "link '%s', party %s" % [link, str(FrontNet.party)])
	if not seated:
		return

	# from inside the match: the invite key (none on the base: the pause key, then the row)
	if FC.get("copied") != null:
		FC.set("copied", "")
	else: # the base: its pause row still says "copied" from the door walk
		(main_node.get_node("PauseMenu/Root/Panel/Rows/InviteButton") as Button).text = "Copy invite link"
	taps = 0
	said.clear()
	await press_key(KEY_L, "invite key L")
	if link_code(copied_link()) == "":
		taps = 0
		said.clear()
		press_pause()
		await frames(2)
		tap(main_node.get_node_or_null("PauseMenu/Root/Panel/Rows/InviteButton"), "Copy invite link")
		await frames(2)
	var match_link := copied_link()
	if pause_menu() and pause_menu().is_open:
		pause_menu().close()
	metric("host_taps_in_match", taps)
	check("host, inside an online match: %d press(es) to a copied party link (limit %d) [%s]" % [taps, TAP_LIMIT, ", ".join(said)],
		link_code(match_link) == host_code and host_code != "" and taps <= TAP_LIMIT, "link '%s'" % match_link)

	# a friend follows the link's code (raw packets): the host's side, in a bot's seat
	await until(4.0, func() -> bool: return room_counts().size() == 2 and room_counts()[0] == 1) # the room's INFO counts the host
	var before := room_counts()
	bob = await raw_join(host_code)
	await until(4.0, func() -> bool: return room_counts().size() == 2 and room_counts()[0] == 2 and bob.party.get("code", "") == host_code)
	var counts := room_counts()
	check("a friend with the link's code sits on the host's side (host team %d, friend team %d), in one party (%s); a bot gave up its seat ('%s'): the room holds %s [humans, units], before %s"
		% [own_team(), team_of(bob), bob.party.get("code", ""), bot_left(bob.seat), str(counts), str(before)],
		own_team() >= 0 and team_of(bob) == own_team() and bob.party.get("code", "") == host_code and bot_left(bob.seat) != ""
		and counts.size() == 2 and before.size() == 2 and counts[0] == before[0] + 1 and counts[1] == before[1])

# ---- the party's side is full of humans ------------------------------------------------------

func _full_side() -> void:
	var side := own_team()
	if not check("the full-side walk has a seated host and a friend to start from", side >= 0 and bob != null and bob.seat >= 0):
		for label: String in ["full side: the friend waits", "the seat that opens", "the other side only when asked"]:
			check(label, false, "no party to fill a side around")
		return
	var strangers: Array = []
	for i in 3:
		strangers.append(await raw_join("", side))
	var full := strangers.all(func(r: Raw) -> bool: return team_of(r) == side)
	# 1. the fifth and last seat of the side is taken: the next friend with the code
	var cy := await raw_join(host_code, 255, WAIT_S)
	await until(WAIT_S if cy.seat < 0 else 0.5)
	check("the party's side is full (5 humans, 3 of them strangers: %s): a friend with the code is seated on NEITHER side for %.0f s (seat %d, team %d, still connected %s), and its PARTY_INFO says it waits for that side (waiting %s)"
		% [full, WAIT_S, cy.seat, team_of(cy), cy.connected(), cy.party.get("waiting", "<no such field>")],
		full and cy.seat < 0 and cy.refused < 0 and cy.connected() and cy.party.get("waiting", false) == true and int(cy.party.get("side", -1)) == side,
		"party %s refused %d" % [str(cy.party), cy.refused])
	# 2. a stranger leaves that side: the waiting friend takes the seat
	var gone: Raw = strangers.pop_back()
	gone.close()
	live.erase(gone)
	var was_waiting := cy.seat < 0
	await until(8.0 if was_waiting else 0.5, func() -> bool: return cy.seat >= 0)
	await until(1.0)
	check("a seat opens on the party's side (a stranger left): the friend who waited takes it, on the party's side (waited %s, seat %d, team %d, side %d)"
		% [was_waiting, cy.seat, team_of(cy), side], was_waiting and cy.seat >= 0 and team_of(cy) == side and cy.party.get("code", "") == host_code)
	# 3. the side is full again: the next friend waits, asks for the other side, and gets it
	var dee := await raw_join(host_code, 255, WAIT_S)
	var dee_waited := dee.seat < 0 and dee.connected()
	dee.send(PackedByteArray([PARTY_RULE, RULE_ANY_SIDE]))
	await until(8.0 if dee_waited else 0.5, func() -> bool: return dee.seat >= 0)
	await until(1.0)
	check("the side is full again: the next friend waits (%s) and lands on the other side only after it asks (PARTY_RULE any side): seat %d, team %d (the party plays %d), still in the party (%s)"
		% [dee_waited, dee.seat, team_of(dee), side, dee.party.get("code", "")],
		dee_waited and dee.seat >= 0 and team_of(dee) == 1 - side and dee.party.get("code", "") == host_code)
	for r: Raw in strangers + [cy, dee, bob]:
		r.close()
		live.erase(r)
	bob = null
	await drop_scene()
	await until(1.0)

# ---- the friend: the link, then one press ----------------------------------------------------

func _friend_path() -> void:
	# the host is raw packets now; it founds the party of the code its link carries (the base gives its own code)
	var wanted := "BCDF"
	var ann := await raw_join(wanted)
	await until(5.0, func() -> bool: return str(ann.party.get("code", "")) != "")
	var code := str(ann.party.get("code", ""))
	check("a host founds the party of the code its link carries, before any friend came (asked %s, got %s, not_found %s)"
		% [wanted, code, ann.party.get("not_found", false)], ann.seat >= 0 and code == wanted and not ann.party.get("not_found", false))
	fresh_profile(0) # a friend who never played: the link skips the beginner room
	FrontConfig.server_override = "ws://127.0.0.1:%d" % port
	FrontConfig.party_override = code
	var door := await new_door()
	await until(8.0, func() -> bool: return door.door_info.get("found", false) == true and str(door.headline.text).contains("invited"))
	var headline := str(door.headline.text)
	taps = 0
	said.clear()
	tap(door.play_button, str(door.play_button.text))
	var seated := await in_match(GameManager.NetRole.CLIENT, 20.0)
	await until(4.0, func() -> bool: return str(FrontNet.party.get("code", "")) == code)
	metric("friend_taps_after_link", taps)
	check("friend: the link, then %d press(es) (limit %d) [%s] to a seat on the host's side (host team %d, friend team %d), in the host's party (%s); the door said '%s'"
		% [taps, TAP_LIMIT, ", ".join(said), team_of(ann), own_team(), FrontNet.party.get("code", ""), headline],
		seated and taps <= TAP_LIMIT and own_team() == team_of(ann) and own_team() >= 0 and FrontNet.party.get("code", "") == code
		and FrontDoor.joined_via == "invite" and headline.contains("invited"))
	await drop_scene()
	ann.close()
	live.erase(ann)
	await until(1.0)

# ---- the server is away: offline first, then back online -------------------------------------

func _back_online() -> void:
	host.close_all()
	host.queue_free()
	host = null
	await until(1.5)
	var code := "GHJK"
	fresh_profile(3)
	FrontConfig.server_override = "ws://127.0.0.1:%d" % port
	FrontConfig.party_override = code
	var door := await new_door()
	taps = 0
	said.clear()
	tap(door.play_button, str(door.play_button.text))
	var offline := await in_match(GameManager.NetRole.OFFLINE, 12.0)
	check("the server is away: the friend's press starts the offline match (the fallback)", offline and FrontDoor.joined_via == "fallback", "joined_via '%s'" % FrontDoor.joined_via)
	# the server wakes; the host comes online with the link it copied before
	first_proc = procs.size()
	prefix = work_dir.path_join("pb")
	_start_host()
	await until(0.5)
	var ann := await raw_join(code)
	await until(5.0, func() -> bool: return str(ann.party.get("code", "")) != "")
	taps = 0
	said.clear()
	if offline:
		press_pause()
		await frames(2)
		var online: Node = null
		for child in main_node.get_node("PauseMenu/Root/Panel/Rows").get_children():
			if child is Button and str((child as Button).text) == "Play online":
				online = child
		tap(online, "Play online")
	var seated := offline and await in_match(GameManager.NetRole.CLIENT, 25.0)
	await until(4.0, func() -> bool: return str(FrontNet.party.get("code", "")) == code)
	metric("friend_taps_back_online", taps)
	check("back online from the offline match (%d presses [%s]): the friend lands on the host's side (host team %d, friend team %d) in the party of its link (%s; the host's %s)"
		% [taps, ", ".join(said), team_of(ann), own_team(), FrontNet.party.get("code", ""), ann.party.get("code", "")],
		seated and own_team() >= 0 and own_team() == team_of(ann) and FrontNet.party.get("code", "") == code and ann.party.get("code", "") == code)
	await drop_scene()
	ann.close()
	live.erase(ann)
