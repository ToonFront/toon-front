extends "res://tests/lib/net_case.gd"
# The front door and the first session (GAME_DESIGN 11 and 12, roadmap M3; feature front):
#   - the door is the main scene: a splash with one PLAY; showing it sends a wake ping to the match server
#   - online by default: PLAY joins the server; no WELCOME within 5 s (or no server at all) starts the offline match
#   - an invite link seats the friend in a bot seat on the inviter's team; a party link; the host's "All on one side"
#   - the beginner room for a first visit (Deckhand enemies, 3 tips) and its graduation (first win or match 2, said once)
#   - credits and the about page say AI agents built the game, made by AI-AG; FrontDoor.go_home() is the way back in
# The party checks talk to an in-process NetServer with raw packets (the format is frozen here on purpose), so they
# run against a server without the front door too and fail there with numbers. The online path end to end uses a
# real server process on Lighthouse Point. The first-match numbers (first kill, win share) are in front_sims.

const DOOR_SCENE := "res://scenes/front/front_door.tscn"
const PART_PATHS := {
	"door": "res://scripts/front/front_door.gd",
	"config": "res://scripts/front/front_config.gd",
	"profile": "res://scripts/front/front_profile.gd",
	"room": "res://scripts/front/beginner_room.gd",
	"server": "res://scripts/front/front_server.gd",
}
const FALLBACK_LIMIT_MS := 6000.0 # 5 s for a WELCOME, plus one second to be in the offline match

# the front door's packets, as a client of any build would write and read them (scripts/front/front_net.gd)
const DOOR_PING := 80
const DOOR_INFO := 81
const PARTY_JOIN := 82
const PARTY_INFO := 83
const PARTY_RULE := 84

var FD = null # scripts/front/front_door.gd
var FC = null # front_config.gd
var FP = null # front_profile.gd
var BR = null # beginner_room.gd
var FS = null # front_server.gd

## A client made of packets: the suite's own reading of the protocol
class Raw:
	var t := NetTransport.new()
	var seat: int = -1
	var refused: int = -1
	var party: Dictionary = {}
	var door: Dictionary = {}

	func _init(port: int) -> void:
		t.use_webrtc = false
		t.connect_to("ws://127.0.0.1:%d" % port)

	func send(bytes: PackedByteArray) -> void:
		t.send(NetTransport.SERVER_PEER, bytes)
		t.poll_out()

	func connected() -> bool:
		return t.state() == NetTransport.State.CONNECTED

	func pump() -> void:
		t.poll()
		for packet in t.receive():
			var buf := NetProtocol.reader(packet[1])
			match buf.get_u8():
				NetProtocol.WELCOME:
					seat = NetProtocol.read_welcome(buf).seat
				NetProtocol.REFUSED:
					refused = buf.get_u8()
				83: # PARTY_INFO: [code][bits][side][count][names]
					party = {"code": NetProtocol.read_name(buf)}
					var bits := buf.get_u8()
					party["host"] = bits & 1 != 0
					party["one_side"] = bits & 2 != 0
					party["not_found"] = bits & 4 != 0
					party["refused"] = bits & 8 != 0
					party["side"] = buf.get_u8()
					var names: Array = []
					for i in buf.get_u8():
						names.append(NetProtocol.read_name(buf))
					party["names"] = names
				81: # DOOR_INFO: [version][humans][map][found][host][members][rule][side]
					door = {"version": buf.get_u8(), "humans": buf.get_u8(), "map": NetProtocol.read_name(buf), "found": buf.get_u8() == 1,
						"host": NetProtocol.read_name(buf), "members": buf.get_u8(), "one_side": buf.get_u8() & 1 != 0, "side": buf.get_u8()}
		t.poll_out()

	func close() -> void:
		send(NetProtocol.bye())
		t.poll()
		t.close()

static func coded(kind: int, text: String) -> PackedByteArray:
	var buf := NetProtocol.writer()
	buf.put_u8(kind)
	NetProtocol.write_name(buf, text)
	return buf.data_array

func run() -> void:
	timeout_sec = 420.0
	net_setup("front")
	var have := _load_parts()
	check("the main scene is the front door (%s)" % DOOR_SCENE, ProjectSettings.get_setting("application/run/main_scene") == DOOR_SCENE and ResourceLoader.exists(DOOR_SCENE),
		str(ProjectSettings.get_setting("application/run/main_scene")))
	await _party_in_process()
	if not have:
		for label in ["the door shows one PLAY button (new, known and invite variants)", "PLAY routes: beginner room, public queue, offline",
				"server off (refused): PLAY starts the offline match within 5 s + 1", "server silent (a waking server): \"Waking the server...\", the offline match 20 s after the first wake ping",
				"first visit: PLAY opens the beginner room (Deckhand enemies, 3 tips)", "graduation after the first win or match 2, said once",
				"FrontDoor.go_home() brings the door back", "online end to end: PLAY seats the player on the server's map",
				"credits and the about page say AI agents built the game, made by AI-AG",
				"FrontDoor.joined_via names the join path: play, invite, party, fallback, beginner, offline"]:
			check(label, false, "scripts/front/ is not there")
		return
	await _door_variants()
	_routes()
	await _pass_through()
	await _fallback("refused")
	await _fallback("silent")
	await _beginner_room()
	await _graduation()
	await _online_end_to_end()
	await _credits_and_about()
	await _gate_l()
	check_logs_clean()

func _load_parts() -> bool:
	for key: String in PART_PATHS:
		if not ResourceLoader.exists(PART_PATHS[key]):
			return false
	FD = load(PART_PATHS.door)
	FC = load(PART_PATHS.config)
	FP = load(PART_PATHS.profile)
	BR = load(PART_PATHS.room)
	FS = load(PART_PATHS.server)
	return FD != null and FC != null and FP != null and BR != null and FS != null

# ---- helpers ---------------------------------------------------------------------------------

## The door's PLAY is over: seated on the server (the door hands over to the match), or sent to an offline match
func door_settled(door: Control) -> bool:
	return NetBoot.mode == NetBoot.Mode.CLIENT or door.route not in ["", "online"]

## FrontDoor.joined_via (how the player came into this match), or "<none>" when the door has no such field
func via() -> String:
	var v = FD.get("joined_via")
	return "<none>" if v == null else str(v)

func pump(raws: Array, seconds: float, done: Callable = Callable()) -> bool:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		for r: Raw in raws:
			r.pump()
		if done.is_valid() and done.call():
			return true
		await process_frame
	return false

## A fresh profile in memory (never the player's file): new, or with matches played
func profile(matches: int = 0, graduated: bool = false):
	FP.use_memory()
	var p = FP.current()
	p.matches = matches
	p.beginner_matches = mini(matches, 2)
	p.graduated = graduated
	p.graduation_said = graduated
	return p

func new_door(changer: Callable = Callable()) -> Control:
	var door: Control = load(DOOR_SCENE).instantiate()
	if changer.is_valid():
		door.scene_changer = changer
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
	var client := root.get_node_or_null("NetClient")
	if client:
		client.queue_free()
	await frames(3)
	NetBoot.mode = NetBoot.Mode.OFFLINE
	NetBoot.server_url = ""
	NetBoot.options.erase("connect")
	FC.server_override = ""
	FC.party_override = ""
	FD.room = ""

## Waits (wall time) until the current scene is a match in `role` with its player unit in it; returns the ms waited or -1
func wait_for_match(role: int, seconds: float, from_ms: int) -> float:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		var scene := current_scene
		if scene is Main and is_instance_valid(scene):
			var manager := scene.get_node("GameManager") as GameManager
			if manager.net_role == role and characters().any(func(c: Node) -> bool: return c is Player and c.is_inside_tree()):
				main_node = scene
				gm = manager
				return Time.get_ticks_msec() - from_ms
		OS.delay_msec(5)
		await process_frame
	return -1.0

## The newest command the server has answered in the snapshots that wait in `wire`'s down link (-1: none)
static func _acked_in(wire: NetTransport) -> int:
	var best := -1
	for item: Array in wire.down._queue:
		var buf := NetProtocol.reader(item[2])
		if buf.get_u8() == NetProtocol.SNAP:
			best = maxi(best, int(NetProtocol.read_snapshot(buf).ack))
	return best

func free_port_from(lo: int, hi: int) -> int:
	for p in range(lo, hi + 1):
		var probe := TCPServer.new()
		if probe.listen(p, "127.0.0.1") == OK:
			probe.stop()
			return p
	return -1

# ---- the party book, in process, with raw packets ---------------------------------------------

func _party_in_process() -> void:
	var port := free_port_from(Ports.at(9186), Ports.at(9189))
	if not check("a free port in 9186-9189 for the in-process server", port > 0):
		return
	paused = false
	seed(5)
	main_node = load(MAIN_SCENE).instantiate()
	(main_node.get_node("GameManager") as GameManager).net_role = GameManager.NetRole.SERVER
	root.add_child(main_node)
	current_scene = main_node # as boot() does: what the match launches hangs under it and leaves with it
	gm = main_node.get_node("GameManager")
	await frames(3)
	# what the match launches (a keg, a sound) hangs under the current scene, so it must leave with the match at unboot:
	# a keg left under the root flew on into the next segment and burst with a freed shooter (feature frontdoor, 2026-11-23)
	var bot: BaseCharacter = characters()[0] if not characters().is_empty() else null
	var keg: Node = null
	if bot:
		var spare := (load("res://scenes/weapons/pug_pistol.tscn") as PackedScene).instantiate() as WeaponBase # the bot's own gun stays as it is
		bot.add_child(spare)
		if Arms.equip(spare, RoleCombat.KEG_MORTAR):
			keg = ArmsKeg.launch(spare, Vector3.ZERO, Vector3(1, 0.3, 0).normalized(), bot).get("keg")
		spare.queue_free()
	check("a keg launched in the in-process match hangs under the match scene, so it leaves with the match",
		keg != null and main_node.is_ancestor_of(keg), "under %s" % keg.get_parent().name if keg else "no keg")
	if keg:
		keg.queue_free()
	var server := NetServer.new({"port": port, "stats_log": "0"})
	root.add_child(server)
	server.bind_match(main_node)
	await frames(3)
	var team := func(r: Raw) -> int: return int(server.seats[r.seat].team) if r.seat >= 0 and r.seat < server.seats.size() else -1
	var humans := func() -> Array: return server.clients.values().filter(func(c: NetServer.Client) -> bool: return c.seat >= 0)

	# Ann asks for red; Sam, a stranger with no link, goes to the side with fewer humans (blue)
	var ann := Raw.new(port)
	await pump([ann], 4.0, ann.connected)
	ann.send(NetProtocol.hello("Ann", 1, 100))
	await pump([ann], 4.0, func() -> bool: return ann.seat >= 0 and ann.party.has("code"))
	var code: String = ann.party.get("code", "")
	check("the inviter is seated (red, as asked) and gets her party code in PARTY_INFO (%s)" % code, team.call(ann) == 1 and code.length() == 4 and ann.party.get("host", false),
		"seat %d, party %s" % [ann.seat, str(ann.party)])
	var sam := Raw.new(port)
	await pump([sam], 4.0, sam.connected)
	sam.send(NetProtocol.hello("Sam", 255, 100))
	await pump([ann, sam], 4.0, func() -> bool: return sam.seat >= 0)
	check("a stranger with no link goes to the side with fewer humans (blue)", team.call(sam) == 0, "team %d" % team.call(sam))

	# Kim opens Ann's invite link: PARTY_JOIN with the code, then HELLO. The rule for strangers would put her on blue
	# (one human a side); the invite puts her on Ann's red, in a seat a bot held, and that bot stops in the same tick.
	var human_seats: Array = humans.call().map(func(c: NetServer.Client) -> int: return c.seat)
	var kim := Raw.new(port)
	await pump([kim], 4.0, kim.connected)
	kim.send(coded(PARTY_JOIN, code))
	kim.send(NetProtocol.hello("Kim", 255, 100))
	await pump([ann, sam, kim], 4.0, func() -> bool: return kim.seat >= 0 and kim.party.has("code") and ann.party.get("names", []).size() == 2)
	var body: BaseCharacter = server.seats[kim.seat] if kim.seat >= 0 else null
	var was_bot: bool = body != null and not human_seats.has(kim.seat) and (GameManager.BLUE_BOT_NAMES + GameManager.RED_BOT_NAMES).has(str(server._bot_names.get(body, "")))
	var brain_off: bool = body != null and not (body.get_node("BotBrain") as BotBrain).is_physics_processing()
	check("an invite lands the friend on the inviter's team (red, where the stranger rule says blue), in a bot seat (%s) whose AI stopped" % str(server._bot_names.get(body, "?")),
		team.call(kim) == team.call(ann) and team.call(ann) == 1 and was_bot and brain_off, "Kim team %d, Ann team %d, was a bot %s, brain off %s" % [team.call(kim), team.call(ann), was_bot, brain_off])
	# the server names every human (safety: a generated session name, never the typed one), so read the names it gave
	var given := func(r: Raw) -> String:
		var cs: Array = server.clients.values().filter(func(c: NetServer.Client) -> bool: return c.seat >= 0 and c.seat == r.seat)
		return (cs[0] as NetServer.Client).player_name if not cs.is_empty() else "?"
	var ann_name: String = given.call(ann)
	var kim_name: String = given.call(kim)
	check("both see the party: Ann hosts, the members are Ann and Kim (as the server named them: %s, %s)" % [ann_name, kim_name], kim.party.get("code", "") == code and not kim.party.get("host", true)
		and PlayerNames.is_generated(ann_name) and PlayerNames.is_generated(kim_name)
		and ann.party.get("names", []) == [ann_name, kim_name] and kim.party.get("names", []) == [ann_name, kim_name], "ann %s kim %s" % [str(ann.party), str(kim.party)])

	# the wake ping a door sends: the server answers with the room and the party behind the code
	var door := Raw.new(port)
	await pump([door], 4.0, door.connected)
	door.send(coded(DOOR_PING, code))
	await pump([ann, sam, kim, door], 3.0, func() -> bool: return not door.door.is_empty())
	check("a wake ping (DOOR_PING) is answered (DOOR_INFO): 3 humans, the map, the party found with host Ann and 2 members",
		door.door.get("humans", -1) == 3 and door.door.get("map", "") == String(MapRegistry.active().id) and door.door.get("found", false)
		and door.door.get("host", "") == ann_name and door.door.get("members", 0) == 2 and door.door.get("version", -1) == NetProtocol.VERSION, str(door.door))
	door.close()

	# a real NetClient with party= in its options (a party link's page address) joins the same way
	var lee := NetClient.new({"connect": "ws://127.0.0.1:%d" % port, "party": code.to_lower(), "name": "Lee", "transport": "ws"})
	root.add_child(lee)
	await pump([ann, sam, kim], 6.0, func() -> bool: return lee.seat >= 0)
	var lee_team := int(server.seats[lee.seat].team) if lee.seat >= 0 else -1
	check("NetClient with party=<code> (any case) sends PARTY_JOIN before HELLO: seated on Ann's side (red; blue had fewer humans)", lee_team == 1, "team %d" % lee_team)
	lee.leave()
	lee.queue_free()
	await pump([ann, sam, kim], 1.0)

	# "All on one side": refused while a stranger is in the room; a member who is not the host cannot set it
	ann.send(PackedByteArray([PARTY_RULE, 1]))
	await pump([ann, sam, kim], 2.0, func() -> bool: return ann.party.get("refused", false))
	check("the host's \"All on one side\" is refused while a player outside the party is in the room", ann.party.get("refused", false) and not ann.party.get("one_side", true), str(ann.party))
	sam.close()
	await pump([ann, kim], 1.0)
	kim.send(PackedByteArray([PARTY_RULE, 1]))
	await pump([ann, kim], 1.0)
	check("a member who is not the host cannot set it", not ann.party.get("one_side", false) and not kim.party.get("one_side", false))
	ann.send(PackedByteArray([PARTY_RULE, 1]))
	await pump([ann, kim], 2.0, func() -> bool: return ann.party.get("one_side", false) and kim.party.get("one_side", false))
	var mo := Raw.new(port)
	await pump([mo], 4.0, mo.connected)
	mo.send(NetProtocol.hello("Mo", 0, 100)) # asks for blue
	var pip := Raw.new(port)
	await pump([pip], 4.0, pip.connected)
	pip.send(NetProtocol.hello("Pip", 255, 100))
	await pump([ann, kim, mo, pip], 4.0, func() -> bool: return mo.seat >= 0 and pip.seat >= 0)
	var sides: Array = humans.call().map(func(c: NetServer.Client) -> int: return int(server.seats[c.seat].team))
	var blue_humans := sides.count(0)
	var red_humans := sides.count(1)
	check("\"All on one side\": every human on one team, the humans against bots (red %d humans, blue %d; Mo asked for blue)" % [red_humans, blue_humans],
		ann.party.get("one_side", false) and sides.size() == 4 and red_humans == 4 and blue_humans == 0, str(sides))
	for r: Raw in [ann, kim, mo, pip]:
		r.close()
	await frames(3)
	server.queue_free()
	Engine.max_fps = 0
	await unboot()

	# the door's own wake ping, against a server in this process (it is the door that sends it now)
	if FD == null:
		return
	paused = false
	main_node = load(MAIN_SCENE).instantiate()
	(main_node.get_node("GameManager") as GameManager).net_role = GameManager.NetRole.SERVER
	root.add_child(main_node)
	current_scene = main_node # as boot() does: what the match launches hangs under it and leaves with it
	gm = main_node.get_node("GameManager")
	await frames(3)
	server = NetServer.new({"port": port, "stats_log": "0"})
	root.add_child(server)
	server.bind_match(main_node)
	await frames(3)
	var host := Raw.new(port)
	await pump([host], 4.0, host.connected)
	host.send(NetProtocol.hello("Ann", 1, 100))
	await pump([host], 4.0, func() -> bool: return host.party.has("code"))
	profile(3, true)
	FC.server_override = "ws://127.0.0.1:%d" % port
	FC.party_override = str(host.party.get("code", ""))
	var shown_ms := Time.get_ticks_msec()
	var door_ui: Control = load(DOOR_SCENE).instantiate()
	door_ui.scene_changer = func(_path: String) -> void: pass
	root.add_child(door_ui) # not the current scene: the server's match is in the tree
	var answered := await pump([host], 3.0, func() -> bool: return not door_ui.door_info.is_empty())
	var waited := Time.get_ticks_msec() - shown_ms
	var front_server = server.get_node_or_null("FrontServer")
	check("showing the door sends the wake ping at once: the server counted it and the door has its answer in %d ms (limit 1500)" % waited,
		answered and waited <= 1500 and front_server != null and front_server.pings >= 1)
	var host_name := ""
	for c in server.clients.values():
		if (c as NetServer.Client).seat >= 0 and (c as NetServer.Client).seat == host.seat:
			host_name = (c as NetServer.Client).player_name
	check("invited: the door reads \"Ann invited you\" and its one button says JOIN ANN (Ann as the server named her: %s)" % host_name, door_ui.variant == "invite"
		and host_name != "" and str(door_ui.headline.text).contains(host_name + " invited you")
		and door_ui.play_button.text == "JOIN " + host_name.to_upper(), "%s / %s" % [door_ui.headline.text, door_ui.play_button.text])
	# the join path the integrator hands to telemetry: a friend's link is "invite"; into a party room that plays
	# "All on one side" it is "party"
	door_ui.press_play()
	var first := door_ui
	await pump([host], 6.0, func() -> bool: return door_settled(first))
	check("a friend's link: JOIN seats the friend, and FrontDoor.joined_via is \"invite\"", NetBoot.mode == NetBoot.Mode.CLIENT and via() == "invite", via())
	FD._leave_server(self)
	NetBoot.mode = NetBoot.Mode.OFFLINE
	door_ui.queue_free()
	await pump([host], 1.0)
	host.send(PackedByteArray([PARTY_RULE, 1]))
	await pump([host], 3.0, func() -> bool: return host.party.get("one_side", false))
	door_ui = load(DOOR_SCENE).instantiate()
	door_ui.scene_changer = func(_path: String) -> void: pass
	root.add_child(door_ui)
	await pump([host], 3.0, func() -> bool: return door_ui.door_info.get("one_side", false))
	door_ui.press_play()
	var second := door_ui
	await pump([host], 6.0, func() -> bool: return door_settled(second))
	check("a party link into Ann's \"All on one side\" room: FrontDoor.joined_via is \"party\"", NetBoot.mode == NetBoot.Mode.CLIENT and via() == "party",
		"%s (Ann's room one side: %s)" % [via(), host.party.get("one_side", false)])
	FD._leave_server(self)
	NetBoot.mode = NetBoot.Mode.OFFLINE
	door_ui.queue_free()
	host.close()
	await frames(3)
	server.queue_free()
	Engine.max_fps = 0
	FC.server_override = ""
	FC.party_override = ""
	await unboot()

# ---- the door ----------------------------------------------------------------------------------

func _door_variants() -> void:
	var record := func(_path: String) -> void: pass
	profile()
	var door := await new_door(record)
	var buttons: Array = door.find_children("*", "Button", true, false).filter(func(b: Button) -> bool: return b.is_visible_in_tree())
	var big: Array = buttons.filter(func(b: Button) -> bool: return b.size.y >= 60.0)
	check("a new player: the door shows the title and one big PLAY button, no Home (%d big of %d buttons)" % [big.size(), buttons.size()],
		door.variant == "new" and big.size() == 1 and big[0] == door.play_button and door.play_button.text == "PLAY" and not door.home_button.visible,
		str(buttons.map(func(b: Button) -> String: return b.text)))
	check("the door has its footer: Credits (About comes with gate L, see below)", door.credits_button.is_visible_in_tree())
	await drop_scene()
	profile(4, true)
	door = await new_door(record)
	check("a known player: \"Welcome back\" and the same one PLAY", door.variant == "known" and str(door.headline.text).begins_with("Welcome back") and door.play_button.text == "PLAY",
		door.headline.text)
	FD.home_handler = func(_tree: SceneTree) -> void: pass
	await drop_scene()
	door = await new_door(record)
	check("with a Home wired (arc's Home, by the integrator) a known player also gets Home", door.home_button.visible)
	FD.home_handler = Callable()
	await drop_scene()
	profile()
	FC.party_override = "BCDF"
	door = await new_door(record)
	check("a party link: the invite variant, its button says JOIN", door.variant == "invite" and str(door.play_button.text).begins_with("JOIN"), door.play_button.text)
	await drop_scene()

func _routes() -> void:
	var fresh = profile()
	var url := "wss://example.invalid"
	var r := [FD.route_for(fresh, "", ""), FD.route_for(fresh, url, ""), FD.route_for(fresh, url, "BCDF"), FD.route_for(fresh, "", "BCDF")]
	var grad = profile(3, true)
	r += [FD.route_for(grad, url, ""), FD.route_for(grad, "", "")]
	check("PLAY routes: a first visit to the beginner room (with or without a server); a friend's link skips it; then the public queue, or offline with no server",
		r == ["beginner", "beginner", "online", "beginner", "online", "offline"], str(r))

func _pass_through() -> void:
	var to: Array = []
	var record := func(path: String) -> void: to.append(path)
	NetBoot.mode = NetBoot.Mode.SERVER
	var door := await new_door(record)
	check("a server process (-- server) passes straight through to the match scene, showing nothing", to == [MAIN_SCENE] and not door.visible, str(to))
	await drop_scene()
	to.clear()
	NetBoot.mode = NetBoot.Mode.CLIENT
	NetBoot.options["connect"] = "ws://127.0.0.1:9"
	NetBoot.options.erase("door")
	door = await new_door(record)
	check("a client named on the command line (connect=, the net suites) passes straight through", to == [MAIN_SCENE], str(to))
	NetBoot.options["door"] = "1"
	check("door=1 in the address keeps the door even with a server named (the door's own test link)", not FC.skips_door())
	NetBoot.options.erase("door")
	NetBoot.options.erase("connect")
	await drop_scene()

# server off: nothing listens (refused) or something listens and never answers (a stuck wake): the offline match
func _fallback(kind: String) -> void:
	profile(3, true)
	var port := free_port_from(Ports.at(9190), Ports.at(9195))
	var hole: TCPServer = null
	if kind == "silent":
		hole = TCPServer.new()
		hole.listen(port, "127.0.0.1")
	FC.server_override = "ws://127.0.0.1:%d" % port
	var shown := Time.get_ticks_msec()
	var door := await new_door()
	# silent: the player reads for 3.5 s, past Godot's 3 s WebSocket handshake limit, so the wake ping's own socket
	# has given up before PLAY (a slow wake, not a refusal: the door pings again and PLAY gives the server its time)
	await wall_wait(3.5 if kind == "silent" else 0.3)
	var t0 := Time.get_ticks_msec()
	door.press_play()
	var line := str(door.status_label.text)
	var ms := await wait_for_match(GameManager.NetRole.OFFLINE, 26.0, t0)
	metric("fallback_%s_ms" % kind, ms)
	if kind == "silent":
		# gate L (2026-11-25): while the wake ping is unanswered the door waits until 20 s after it, not 5 s after the tap
		var from_ping := ms + t0 - shown if ms > 0.0 else -1.0
		metric("fallback_silent_from_ping_ms", from_ping)
		check("server silent (a waking server): PLAY says \"%s\" and starts the offline match %.0f ms after the first wake ping (20 s +-1.5 s, FrontConfig.WAKE_SECONDS)"
			% [line, from_ping], line == "Waking the server..." and absf(from_ping - 20000.0) <= 1500.0, "%.0f ms after the tap" % ms)
	else:
		check("server off (refused): PLAY starts the offline match in %.0f ms (limit %.0f)" % [ms, FALLBACK_LIMIT_MS], ms >= 0.0 and ms <= FALLBACK_LIMIT_MS)
	if ms > 0.0:
		var entry := main_node.get_node_or_null("PauseMenu/Root/Panel/Rows/NetButton") as Button
		check("%s: the client is gone, the match is offline, and the pause menu offers \"Play online\"" % kind, root.get_node_or_null("NetClient") == null
			and NetBoot.mode == NetBoot.Mode.OFFLINE and entry != null and entry.text == "Play online")
		check("%s: FrontDoor.joined_via is \"fallback\"" % kind, via() == "fallback", via())
	if hole:
		hole.stop()
	await drop_scene()

# ---- the beginner room -------------------------------------------------------------------------

func _beginner_room() -> void:
	profile()
	var door := await new_door()
	var t0 := Time.get_ticks_msec()
	door.press_play()
	var ms := await wait_for_match(GameManager.NetRole.OFFLINE, 10.0, t0)
	if not check("first visit, no server: PLAY opens the beginner room (an offline match) in %.0f ms" % ms, ms > 0.0 and FD.room == "beginner"):
		await drop_scene()
		return
	check("first visit: FrontDoor.joined_via is \"beginner\"", via() == "beginner", via())
	var enemy: BotDifficulty = BR.enemy_sheet()
	var mates: BotDifficulty = BR.mate_sheet()
	var reds := team_units(BaseCharacter.Team.RED).map(func(c: BaseCharacter) -> BotDifficulty: return brain_of(c).difficulty)
	var blues := team_units(BaseCharacter.Team.BLUE).filter(func(c: BaseCharacter) -> bool: return brain_of(c) != null).map(func(c: BaseCharacter) -> BotDifficulty: return brain_of(c).difficulty)
	check("the beginner room: you + 4 bot mates against 5 Deckhand bots (%s / %s)" % [enemy.display_name, mates.display_name],
		reds.size() == 5 and reds.all(func(d: BotDifficulty) -> bool: return d.display_name == enemy.display_name)
		and blues.size() == 4 and blues.all(func(d: BotDifficulty) -> bool: return d.display_name == mates.display_name) and player() != null)
	check("the beginner room plays the first map of the rotation (a Small ring map)", MapRegistry.active().id == MapRegistry.ids()[0], str(MapRegistry.active().id))
	var seen := {}
	var tips := main_node.find_child("BeginnerTips", true, false)
	for i in 26 * 2:
		await sim_seconds(0.5)
		if tips and tips.visible and str(tips.text) != "":
			seen[str(tips.text)] = true
	check("3 tips are shown in the first 25 s of the beginner room (%d seen)" % seen.size(), seen.size() == 3 and BR.TIPS.size() == 3, str(seen.keys()))
	await drop_scene()
	profile(3, true)
	door = await new_door()
	door.press_play()
	ms = await wait_for_match(GameManager.NetRole.OFFLINE, 10.0, Time.get_ticks_msec())
	check("a graduate with no server: an ordinary offline match, no beginner room and no tips", ms > 0.0 and FD.room == "" and main_node.find_child("BeginnerTips", true, false) == null
		and team_units(BaseCharacter.Team.RED).all(func(c: BaseCharacter) -> bool: return brain_of(c).difficulty.display_name != BR.enemy_sheet().display_name))
	check("a graduate with no server: FrontDoor.joined_via is \"offline\"", via() == "offline", via())
	await drop_scene()

func end_match(blue_wins: bool) -> void:
	if blue_wins:
		gm.red_tickets = 0
	else:
		gm.blue_tickets = 0
	gm.tickets_updated.emit(gm.blue_tickets, gm.red_tickets)
	gm.check_game_over()
	await frames(3)
	# lane fuse, rulings R1/R4: the count is sim and lands at once; the line is on the screen, shown at the reveal
	var now = FP.current()
	counted_at_once = [now.matches, now.beginner_matches, now.beginner_wins, now.graduated]
	await to_reveal_of_finale()

## The profile's [matches, beginner_matches, beginner_wins, graduated] 3 frames after the end (before the reveal)
var counted_at_once: Array = []

func graduation_line() -> String:
	var line := main_node.find_child("GraduationLine", true, false)
	return str(line.text) if line and line.is_visible_in_tree() else ""

func _graduation() -> void:
	var p = profile()
	var door := await new_door()
	door.press_play()
	await wait_for_match(GameManager.NetRole.OFFLINE, 10.0, Time.get_ticks_msec())
	await end_match(true)
	var said := graduation_line()
	check("the first win in the beginner room graduates: counted, and the line is said (\"%s\")" % said, p.beginner_matches == 1 and p.beginner_wins == 1 and p.graduated
		and counted_at_once == [p.matches, 1, 1, true] and p.graduation_said and said != "" and FD.room == "", "%d matches, %d wins" % [p.beginner_matches, p.beginner_wins])
	check("after graduating, PLAY goes to the public queue (or offline when there is no server)", FD.route_for(p, "wss://example.invalid", "") == "online")
	await drop_scene()
	p = profile()
	door = await new_door()
	door.press_play()
	await wait_for_match(GameManager.NetRole.OFFLINE, 10.0, Time.get_ticks_msec())
	await end_match(false)
	var first_loss := graduation_line()
	check("a lost first match: one more in the beginner room, nothing said", not p.graduated and first_loss == "" and FD.room == "beginner")
	paused = false
	reload_current_scene() # Play Again: the second beginner match
	await frames(3)
	await wait_for_match(GameManager.NetRole.OFFLINE, 10.0, Time.get_ticks_msec())
	check("Play Again in the beginner room is the beginner room again", FD.room == "beginner" and main_node.find_child("BeginnerTips", true, false) != null)
	await end_match(false)
	check("match 2 graduates even without a win, and says it", p.graduated and p.beginner_matches == 2 and counted_at_once == [p.matches, 2, p.beginner_wins, true] and graduation_line() != "")
	await drop_scene()
	door = await new_door()
	door.press_play()
	await wait_for_match(GameManager.NetRole.OFFLINE, 10.0, Time.get_ticks_msec())
	await end_match(true)
	check("said once: a graduate's next match says nothing", graduation_line() == "" and p.matches == 3, "matches %d" % p.matches)
	# the way back in: FrontDoor.go_home() from a match (the integrator wires arc's Results and Home to it)
	paused = true
	FD.go_home(self)
	await frames(3)
	var back := current_scene
	check("FrontDoor.go_home() from a finished match brings the door back: known player, tree running, no client",
		back != null and back.get_script() == FD and back.variant == "known" and not paused and root.get_node_or_null("NetClient") == null)
	await drop_scene()

# ---- online, end to end, with a real server process --------------------------------------------

func _online_end_to_end() -> void:
	var port := free_port(Ports.at(9185), Ports.at(9189))
	if not check("a free port in 9185-9189 for the server process", port > 0):
		return
	var server := start_server(port, ["map=lighthouse", "stats_log=0"])
	var up := await wait_for(server, func(r: Dictionary) -> bool: return r.get("event") == "listening", 90.0)
	if not check("the server process boots and listens on %d" % port, not up.is_empty()):
		return
	profile(3, true)
	MapRegistry.select(&"cove")
	FC.server_override = "ws://127.0.0.1:%d" % port
	var door := await new_door()
	var pinged := await wait_for(server, func(r: Dictionary) -> bool: return r.get("event") == "door_ping", 5.0)
	check("the door's wake ping reaches the server process (its report logs it)", not pinged.is_empty())
	await wall_wait(0.5)
	check("the door shows the server's answer: the map (%s)" % door.status_label.text, door.door_info.get("map", "") == "lighthouse" and str(door.status_label.text).contains("Lighthouse"))
	var t0 := Time.get_ticks_msec()
	door.press_play()
	var ms := await wait_for_match(GameManager.NetRole.CLIENT, 15.0, t0)
	var client := root.get_node_or_null("NetClient") as NetClient
	metric("online_play_to_seated_ms", ms)
	check("online: PLAY seats the player on the server in %.0f ms (limit 5000), on the server's map (lighthouse, from cove)" % ms,
		ms > 0.0 and ms <= 5000.0 and client != null and client.seat >= 0 and MapRegistry.active().id == &"lighthouse")
	var seated := await wait_for(server, func(r: Dictionary) -> bool: return r.get("event") == "seated", 5.0)
	check("the server seated one human from the door", not seated.is_empty())
	check("PLAY into the public queue: FrontDoor.joined_via is \"play\"", via() == "play", via())
	await sim_seconds(1.0)
	# go_home() in a slow frame (a loaded machine): snapshots wait in the socket and the prediction is off (the own unit
	# is lifted 3 m the server never saw). change_scene removes the match from the tree at once (Godot 4.3) but frees
	# it at the frame's end: the departing client must leave its units alone in between. Reading them logs
	# 'Condition "!is_inside_tree()"' engine errors, which showed only under load before (feature frontdoor, 2026-11-23).
	var own: Player = client.player if client else null
	var stats: Dictionary = client.stats if client else {}
	var wire: NetTransport = client.transport if client else NetTransport.new()
	var lifted := -1 # the first command the client sent from up there
	for attempt in 5: # again if a correction pulled it down first
		var high := own.global_position.y + 3.0 if own else 0.0
		if own:
			own.global_position += Vector3.UP * 3.0
		await frames(1)
		if own == null or own.global_position.y > high - 0.5:
			lifted = client._seq if client else -1
			break
	# the frame stalls until the server's answer to that command waits in the socket: under --fixed-fps the client runs
	# ahead of the real-time server, whose answers trail by about 20 commands (probe, 2026-11-23)
	var slow_from := Time.get_ticks_msec()
	while lifted > 0 and _acked_in(wire) < lifted and Time.get_ticks_msec() - slow_from < 5000:
		OS.delay_msec(20)
		wire.poll()
	var answered := _acked_in(wire)
	var corrections: int = stats.get("corrections", 0)
	var at := own.position if own else Vector3.ZERO
	FD.go_home(self)
	await process_frame # the departing client's last physics step has run; the old match is freed later in this frame
	var touched: int = stats.get("corrections", 0) - corrections
	var moved := own != null and is_instance_valid(own) and own.position != at
	check("go_home() in a slow frame (the server's answer to the lifted command waits: ack %d of %d; the prediction 3 m off): the departing client leaves the old match's units alone (%d corrections after leaving, moved: %s)"
		% [answered, lifted, touched, moved], own != null and lifted > 0 and answered >= lifted and touched == 0 and not moved)
	var left := await wait_for(server, func(r: Dictionary) -> bool: return r.get("event") == "left", 5.0)
	check("go_home() from an online match says goodbye: the server gives the seat back to its bot at once", not left.is_empty() and root.get_node_or_null("NetClient") == null)
	await drop_scene()
	MapRegistry.reset()
	stop(server)

# ---- credits and the about page ----------------------------------------------------------------

func _credits_and_about() -> void:
	profile()
	var door := await new_door(func(_p: String) -> void: pass)
	door.credits_button.pressed.emit()
	await frames(2)
	var panel := door.find_child("Credits", true, false)
	var text := ""
	if panel:
		for label in panel.find_children("*", "RichTextLabel", true, false) + panel.find_children("*", "Label", true, false):
			text += str(label.text) + "\n"
	check("the credits screen says AI agents built the game, made by AI-AG, and carries the Godot Engine licence",
		panel != null and panel.is_visible_in_tree() and text.contains("AI agents") and text.contains("AI-AG") and text.contains("Godot Engine")
		and text.contains("Permission is hereby granted"), text.left(200))
	await drop_scene()
	var src := OS.get_environment("TOON_FRONT_ROOT")
	if src == "":
		src = ProjectSettings.globalize_path("res://")
	var path := src.path_join("tools/web/about.html")
	if not FileAccess.file_exists(path):
		skip("the about page (tools/web/about.html)", "the source tree is not visible from this run (%s); run_all sets TOON_FRONT_ROOT on full runs" % src)
		return
	var html := FileAccess.get_file_as_string(path)
	var links := ["legal/privacy.html", "legal/terms.html", "legal/contact.html", "legal/report.html"]
	check("the about page says AI agents built the game, made by AI-AG, and links the four legal pages",
		html.contains("AI agents") and html.contains("AI-AG") and links.all(func(l: String) -> bool: return html.contains("href=\"%s\"" % l)), path)
	# gate L on the deploy path: the about page and the legal pages (add_footer.py copies tools/web/legal/) reach build_web
	# only with TF_GATE_L=1, and the build stops before it starts when that and FrontConfig.GATE_L disagree
	var build := FileAccess.get_file_as_string(src.path_join("tools/web_build.sh")).split("\n")
	var at := func(needle: String) -> int: # the first line that runs `needle` (comments do not count)
		for i in build.size():
			if build[i].contains(needle) and not build[i].strip_edges().begins_with("#"):
				return i
		return -1
	var opened := -1
	var closed := -1
	for i in build.size():
		if opened < 0 and build[i].contains("TF_GATE_L") and build[i].strip_edges().begins_with("if "):
			opened = i
		elif opened >= 0 and closed < 0 and build[i].strip_edges() == "fi":
			closed = i
	var steps := [at.call("cp tools/web/about.html"), at.call("tools/web/add_footer.py build_web")]
	check("gate L: tools/web_build.sh copies about.html and runs add_footer.py (which copies the legal pages) only when TF_GATE_L=1",
		opened >= 0 and steps.all(func(i: int) -> bool: return i > opened and i < closed), "if at %d, fi at %d, steps at %s" % [opened, closed, str(steps)])
	var agree: int = at.call("scripts/front/front_config.gd")
	check("gate L: tools/web_build.sh stops before it builds when TF_GATE_L and FrontConfig.GATE_L disagree",
		agree >= 0 and build[agree].contains("GATE_L") and agree < at.call("rm -rf build_web"), "check at %d, build starts at %d" % [agree, at.call("rm -rf build_web")])

# ---- gate L: the pages that name AI-AG went live with the design owner's legal-posture memo (GAME_DESIGN 0, M0.5) -----------

func _gate_l() -> void:
	var consts: Dictionary = (FC as GDScript).get_script_constant_map() if FC else {}
	# The design owner cleared gate L on 2026-11-25: the game links the about page and the legal pages (both states stay tested)
	check("gate L passed: FrontConfig.GATE_L is true, and the door and the credits read it", consts.get("GATE_L", null) == true
		and FC.get("legal_links") == true, "GATE_L %s, legal_links %s" % [str(consts.get("GATE_L", "missing")), str(FC.get("legal_links"))])
	for open: bool in [false, true]:
		FC.set("legal_links", open) # what the const sets; a test opens it to see the links come back
		profile()
		var door := await new_door(func(_p: String) -> void: pass)
		door.credits_button.pressed.emit()
		await frames(2)
		var panel := door.find_child("Credits", true, false)
		var shown: Array = (panel.find_children("*", "LinkButton", true, false) if panel else []).filter(func(b: Node) -> bool: return (b as Control).is_visible_in_tree())
		var about: bool = door.about_button != null and door.about_button.is_visible_in_tree()
		var detail := "About %s, credit links %s" % [about, str(shown.map(func(b: Node) -> String: return (b as LinkButton).text))]
		if open:
			check("gate L opened by a test: About on the door and the credits' five links (about, privacy, terms, contact, how to report) come back",
				about and shown.size() == 5, detail)
		else:
			check("gate L shut: the door shows no About and the credits link no page; the credits themselves stay",
				not about and shown.is_empty() and panel != null and panel.is_visible_in_tree(), detail)
		await drop_scene()
	FC.set("legal_links", consts.get("GATE_L", false))
