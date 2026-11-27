extends "res://tests/lib/net_case.gd"
# The Rooms screen (GAME_DESIGN 12 "Rooms stay together", "Private rooms"; 10 "Where choices live"; M7, feature rooms5).
# The front door opens it; it shows the Rooms list (map, mode, humans, bots, tier, ping, "friend here"; join a row),
# "Make a room" (map, mode, tier, "All on one side") and "Join by code" (4 letters of FrontNet.CODE_LETTERS).
# A fake room host in this process (a NetTransport on localhost) answers LIST_ASK with a LIST of its own rows, refuses
# a code no room has (REFUSED with reason 139, RoomList.ROOM_JOIN), refuses a MAKE as full, and welcomes a listed
# code. The screen is found by name, so the suite runs, and fails with numbers, on a tree without it.
#   0 the door shows a Rooms button (44 px or more) when a server is set, and it opens the screen
#   1 LIST_ASK carries the pool and the party; the screen lists the N rows of the fake LIST with their fields
#   2 every target on the screen is touch-sized (44 px or more both ways), on each of its three parts
#   3 text that is not a code shows why and sends nothing
#   4 a code no room has: ROOM_JOIN before HELLO, the refusal's reason shown, the door stays (no offline match)
#   5 make: MAKE carries the chosen map, mode, tier and "All on one side"; the full refusal shows its reason
#   6 a row's join sends ROOM_JOIN with that row's code before HELLO; the WELCOME takes the door into the match
#   7.. one per room mode (MatchModes.ids() and FEATURED; GAME_DESIGN 10, M8, M12): the screen offers the mode on a map
#      that plays it, and the MAKE the host reads (RoomList.read_make, as the room host does) keeps that map and mode
#      (feature roommode: siege went out on the wire and the host's reader dropped it)

const DOOR_SCENE := "res://scenes/front/front_door.tscn"
const SCREEN_NAME := "RoomsScreen"
const TOUCH_PX := 44.0
const ROWS := 5
const CODES := ["BCDF", "GHJK", "MNPQ", "RSTV", "WXZB"]
const FRIEND_ROW := 2
const PARTY := "KMNP"
const DEAD_CODE := "ZZZZ"

const LABELS := [
	"the door shows a Rooms button (44 px or more) when a server is set; it opens the Rooms screen",
	"the screen asks for the list (LIST_ASK with the player's pool and party) and lists the %d rooms of a fake LIST: map, mode, humans, bots, tier, ping, friend here" % ROWS,
	"every target on the Rooms screen is touch-sized (44 px or more both ways), on each of its three parts",
	"Join by code: text that is not a code (AB1E, BCD) shows why and sends nothing",
	"Join by code: a code no room has sends ROOM_JOIN before HELLO, the screen shows the refusal's reason, and the door stays (no offline match)",
	"Make a room: MAKE carries the chosen map, mode, tier and All on one side; the full refusal shows its reason",
	"a row's join sends ROOM_JOIN with that row's code before HELLO; the WELCOME takes the door into the match",
]

var fake := NetTransport.new()
var got: Dictionary = {} # peer -> Array of [kind, PackedByteArray] in arrival order
var asks: Array = [] # LIST_ASK as read
var joins: Dictionary = {} # peer -> code
var makes: Dictionary = {} # peer -> settings
var fake_rows: Array = []
var changed: Array = [] # the door's scene changes
var door: Control = null
var screen: Control = null

func run() -> void:
	timeout_sec = 100.0
	net_setup("rooms_screen")
	var lo := Ports.at(9200)
	var port := free_port(lo, lo + 9)
	if not check("a free port in %d-%d for the fake room host" % [lo, lo + 9], port > 0):
		return
	fake.use_webrtc = false
	fake.listen(port)
	_make_rows()
	FrontConfig.server_override = "ws://127.0.0.1:%d" % port
	FrontConfig.party_override = PARTY
	door = load(DOOR_SCENE).instantiate()
	door.scene_changer = func(path: String) -> void: changed.append(path)
	root.add_child(door)
	await frames(2)

	var button := door.find_child("RoomsButton", true, false) as Button
	if button == null:
		for label: String in LABELS + _mode_labels():
			check(label, false, "[no Rooms button on the door]")
		return
	var opened := false
	if button.visible:
		button.pressed.emit()
		await frames(3)
		screen = door.find_child(SCREEN_NAME, true, false) as Control
		opened = screen != null and screen.is_visible_in_tree()
	check(LABELS[0], button.visible and button.size.y >= TOUCH_PX and opened,
		"[visible %s, %.0f x %.0f px, screen %s]" % [button.visible, button.size.x, button.size.y, "open" if opened else "not open"])
	if not opened:
		for label: String in LABELS.slice(1) + _mode_labels():
			check(label, false, "[no Rooms screen]")
		return
	await _list()
	await _touch_sizes()
	await _not_codes()
	await _dead_code()
	await _make()
	await _make_each_mode()
	await _row_join()
	FrontDoor._leave_server(self)
	door.queue_free()
	FrontConfig.server_override = ""
	FrontConfig.party_override = ""
	fake.close()
	await frames(2)

func _make_rows() -> void:
	var maps := MapRegistry.ids()
	var tiers := ["easy", "normal", "hard"]
	for i in ROWS:
		var map: StringName = maps[i % maps.size()]
		fake_rows.append({"code": CODES[i], "map": str(map), "mode": str(MatchModes.modes_of(MapRegistry.get_def(map))[0]),
			"tier": tiers[i % tiers.size()], "humans": [i % 3, (i + 1) % 2], "bots": [5 - i % 3, 5 - (i + 1) % 2],
			"ping_ms": 20.0 + 15.0 * i, "friend": i == FRIEND_ROW, "pays_xp": true})

# ---- the fake room host ------------------------------------------------------------------------

func _pump() -> void:
	fake.poll()
	for p: Array in fake.receive():
		var peer: int = p[0]
		var bytes: PackedByteArray = p[1]
		if bytes.is_empty():
			continue
		if not got.has(peer):
			got[peer] = []
		var buf := NetProtocol.reader(bytes)
		var kind := buf.get_u8()
		got[peer].append([kind, bytes])
		match kind:
			RoomList.LIST_ASK:
				asks.append(RoomList.read_list_ask(buf))
				fake.send(peer, RoomList.list_packet(fake_rows))
			RoomList.ROOM_JOIN:
				joins[peer] = RoomList.read_code(buf)
			RoomList.MAKE:
				makes[peer] = RoomList.read_make(buf)
			NetProtocol.HELLO:
				if makes.has(peer):
					fake.send(peer, NetProtocol.refused(NetProtocol.REFUSED_FULL))
				elif joins.has(peer) and CODES.has(joins[peer]):
					fake.send(peer, NetProtocol.welcome(3, 1, 0, 60, 3, str(fake_rows[CODES.find(joins[peer])].map)))
				else:
					fake.send(peer, PackedByteArray([NetProtocol.REFUSED, RoomList.ROOM_JOIN]))
	fake.poll_out()

## Pumps the fake host until `cond` holds or `seconds` of wall time pass; returns whether it held
func _until(cond: Callable, seconds: float) -> bool:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		_pump()
		if cond.call():
			return true
		OS.delay_msec(10)
		await process_frame
	_pump()
	return cond.call()

func _kinds(peer: int) -> Array:
	return (got.get(peer, []) as Array).map(func(k: Array) -> int: return k[0])

func _peer_with(kind: int, since: Array) -> int:
	for peer: int in got:
		if not since.has(peer) and _kinds(peer).has(kind):
			return peer
	return -1

func _status() -> String:
	var label = screen.get("status_label")
	return (label as Label).text if label is Label else ""

func _tab(which: String) -> void:
	if screen.has_method("show_tab"):
		screen.call("show_tab", which)
	await frames(3)

# ---- the checks ----------------------------------------------------------------------------------

func _list() -> void:
	await _tab("list")
	var listed := await _until(func() -> bool: return (screen.get("row_buttons") as Array).size() >= ROWS if screen.get("row_buttons") is Array else false, 6.0)
	var buttons: Array = screen.get("row_buttons") if screen.get("row_buttons") is Array else []
	var bad: Array = []
	for i in mini(buttons.size(), ROWS):
		var text: String = (buttons[i] as Button).text
		var row: Dictionary = fake_rows[i]
		var humans: int = row.humans[0] + row.humans[1]
		var bots: int = row.bots[0] + row.bots[1]
		var want := [MapRegistry.get_def(StringName(row.map)).display_name, str(MatchModes.NAMES[StringName(row.mode)]),
			"%d human" % humans, "%d bot" % bots, str(row.tier).capitalize(), "%d ms" % int(row.ping_ms)]
		for w: String in want:
			if not text.contains(w):
				bad.append("row %d lacks '%s' in '%s'" % [i, w, text])
		if text.contains("friend here") != (i == FRIEND_ROW):
			bad.append("row %d friend '%s'" % [i, text])
	var ask: Dictionary = asks[0] if not asks.is_empty() else {}
	var pool_ok := not ask.is_empty() and int(ask.pool) == InputPool.local_pool() and str(ask.code) == PARTY
	check(LABELS[1], listed and buttons.size() == ROWS and bad.is_empty() and pool_ok,
		"[%d rows of %d, LIST_ASK %s, %s]" % [buttons.size(), ROWS, ask, "; ".join(bad.slice(0, 3)) if not bad.is_empty() else "fields ok"])

func _touch_sizes() -> void:
	var small: Array = []
	var seen := 0
	for which: String in ["list", "make", "code"]:
		await _tab(which)
		for c: Node in screen.find_children("*", "Control", true, false):
			var ctl := c as Control
			if not ctl.is_visible_in_tree() or not (ctl is BaseButton or ctl is LineEdit):
				continue
			seen += 1
			if ctl.size.x < TOUCH_PX or ctl.size.y < TOUCH_PX:
				small.append("%s/%s %.0fx%.0f" % [which, ctl.name, ctl.size.x, ctl.size.y])
	check(LABELS[2], seen >= 10 and small.is_empty(), "[%d targets over 3 parts, under 44 px: %s]" % [seen, small.slice(0, 4)])

func _not_codes() -> void:
	await _tab("code")
	var edit = screen.get("code_edit")
	if not edit is LineEdit or not screen.has_method("join_code"):
		check(LABELS[3], false, "[no code field or join_code()]")
		return
	var before := got.keys()
	var shown: Array = []
	for text: String in ["AB1E", "BCD"]:
		(edit as LineEdit).text = text
		screen.call("join_code")
		await frames(2)
		shown.append(_status())
	await _until(func() -> bool: return false, 1.0)
	var sent := _peer_with(NetProtocol.HELLO, before) >= 0 or _peer_with(RoomList.ROOM_JOIN, before) >= 0
	var said := shown.all(func(s: String) -> bool: return s.contains("4 letters"))
	check(LABELS[3], said and not sent, "[shown %s, sent %s]" % [shown, sent])

func _dead_code() -> void:
	await _tab("code")
	var before := got.keys()
	(screen.get("code_edit") as LineEdit).text = DEAD_CODE.to_lower()
	screen.call("join_code")
	var refused := await _until(func() -> bool: return _status().contains("No room has the code"), 7.0)
	var peer := _peer_with(NetProtocol.HELLO, before)
	var kinds := _kinds(peer)
	var order_ok := peer >= 0 and kinds.find(RoomList.ROOM_JOIN) >= 0 and kinds.find(RoomList.ROOM_JOIN) < kinds.find(NetProtocol.HELLO)
	await _until(func() -> bool: return false, 0.5)
	var stayed: bool = changed.is_empty() and str(door.get("route")) == "" and screen.is_visible_in_tree()
	check(LABELS[4], refused and order_ok and joins.get(peer, "") == DEAD_CODE and stayed,
		"[status '%s', packets %s, code '%s', door route '%s', scene changes %s]" % [_status(), kinds, joins.get(peer, ""), door.get("route"), changed])

func _make() -> void:
	await _tab("make")
	var map_pick = screen.get("map_pick")
	var mode_pick = screen.get("mode_pick")
	var tier_pick = screen.get("tier_pick")
	var one_side = screen.get("one_side_check")
	if not (map_pick is OptionButton and mode_pick is OptionButton and tier_pick is OptionButton and one_side is BaseButton and screen.has_method("make_room")):
		check(LABELS[5], false, "[no map, mode or tier pick, one-side box or make_room()]")
		return
	var maps := MapRegistry.ids()
	var map_i := 1 if maps.size() > 1 else 0
	(map_pick as OptionButton).select(map_i)
	(map_pick as OptionButton).item_selected.emit(map_i)
	await frames(2)
	var mode_i := (mode_pick as OptionButton).item_count - 1
	(mode_pick as OptionButton).select(mode_i)
	(mode_pick as OptionButton).item_selected.emit(mode_i)
	var tier_i := -1
	for i in (tier_pick as OptionButton).item_count:
		if str((tier_pick as OptionButton).get_item_metadata(i)) == "hard":
			tier_i = i
	(tier_pick as OptionButton).select(tier_i)
	(tier_pick as OptionButton).item_selected.emit(tier_i)
	(one_side as BaseButton).button_pressed = true
	var want := {"map": str(maps[map_i]), "mode": str((mode_pick as OptionButton).get_item_metadata(mode_i)), "tier": "hard", "one_side": true}
	var before := got.keys()
	screen.call("make_room")
	var full := await _until(func() -> bool: return _status().contains("full"), 7.0)
	var peer := _peer_with(RoomList.MAKE, before)
	var made: Dictionary = makes.get(peer, {})
	var same := not made.is_empty() and want.keys().all(func(k: String) -> bool: return made.get(k) == want[k])
	var kinds := _kinds(peer)
	check(LABELS[5], same and full and kinds.find(RoomList.MAKE) < kinds.find(NetProtocol.HELLO) and changed.is_empty(),
		"[want %s, MAKE %s, status '%s', packets %s]" % [want, made, _status(), kinds])

## Every mode a room offers: the rotation's and the Quick modes, then the Featured ones
static func _room_modes() -> Array[StringName]:
	var out: Array[StringName] = MatchModes.ids()
	out.append_array(MatchModes.FEATURED)
	return out

func _mode_labels() -> Array:
	return _room_modes().map(func(mode: StringName) -> String:
		return "Make a room in %s: the screen offers it on a map that plays it; the MAKE the host reads keeps that map and mode" % MatchModes.NAMES.get(mode, str(mode)))

## The mode name as it went out on the wire, before the host's reader judges it
func _wire_mode(peer: int) -> String:
	for k: Array in got.get(peer, []):
		if k[0] == RoomList.MAKE:
			var buf := NetProtocol.reader(k[1])
			buf.get_u8()
			NetProtocol.read_name(buf)
			return NetProtocol.read_name(buf)
	return ""

func _make_each_mode() -> void:
	var labels := _mode_labels()
	var map_pick = screen.get("map_pick")
	var mode_pick = screen.get("mode_pick")
	if not (map_pick is OptionButton and mode_pick is OptionButton and screen.has_method("make_room")):
		for label: String in labels:
			check(label, false, "[no map or mode pick, or no make_room()]")
		return
	var offered: Array = []
	for i in (map_pick as OptionButton).item_count:
		offered.append(str((map_pick as OptionButton).get_item_metadata(i)))
	var modes := _room_modes()
	for m in modes.size():
		var mode: StringName = modes[m]
		var map_i := -1
		for i in offered.size():
			if map_i < 0 and MatchModes.plays(MapRegistry.get_def(StringName(offered[i])), mode):
				map_i = i
		if map_i < 0:
			check(labels[m], false, "[no map on the screen plays %s: it offers %s; the maps that play it: %s]" % [mode, offered, MatchModes.maps_for(mode)])
			continue
		(map_pick as OptionButton).select(map_i)
		(map_pick as OptionButton).item_selected.emit(map_i)
		await frames(2)
		var listed: Array = []
		var mode_i := -1
		for i in (mode_pick as OptionButton).item_count:
			listed.append(str((mode_pick as OptionButton).get_item_metadata(i)))
			if listed[-1] == str(mode):
				mode_i = i
		if mode_i < 0:
			check(labels[m], false, "[map %s: the screen lists the modes %s, not %s]" % [offered[map_i], listed, mode])
			continue
		(mode_pick as OptionButton).select(mode_i)
		(mode_pick as OptionButton).item_selected.emit(mode_i)
		var before := got.keys()
		screen.call("make_room")
		var full := await _until(func() -> bool: return _status().contains("full"), 7.0)
		var peer := _peer_with(RoomList.MAKE, before)
		var made: Dictionary = makes.get(peer, {})
		check(labels[m], peer >= 0 and made.get("map") == offered[map_i] and made.get("mode") == str(mode) and full and changed.is_empty(),
			"[map %s (modes listed %s), on the wire '%s', the host read %s, status '%s']" % [offered[map_i], listed, _wire_mode(peer), made, _status()])

func _row_join() -> void:
	await _tab("list")
	if screen.has_method("refresh"):
		screen.call("refresh")
	await _until(func() -> bool: return (screen.get("row_buttons") as Array).size() >= ROWS, 6.0)
	var buttons: Array = screen.get("row_buttons")
	if buttons.size() <= 1:
		check(LABELS[6], false, "[%d row buttons]" % buttons.size())
		return
	var before := got.keys()
	(buttons[1] as Button).pressed.emit()
	var entered := await _until(func() -> bool: return changed.has(FrontConfig.MAIN_SCENE), 7.0)
	var peer := _peer_with(NetProtocol.HELLO, before)
	var kinds := _kinds(peer)
	var order_ok := peer >= 0 and kinds.find(RoomList.ROOM_JOIN) >= 0 and kinds.find(RoomList.ROOM_JOIN) < kinds.find(NetProtocol.HELLO)
	check(LABELS[6], entered and order_ok and joins.get(peer, "") == CODES[1] and str(door.get("route")) == "online",
		"[code '%s' (want %s), packets %s, scene changes %s, door route '%s']" % [joins.get(peer, ""), CODES[1], kinds, changed, door.get("route")])
