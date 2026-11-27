class_name RoomsScreen
extends Control
# The Rooms screen (GAME_DESIGN 12 "Rooms stay together" and "Private rooms", 10 "Where choices live"; M7, feature rooms5).
# The front door's "Rooms" button opens it over the splash. Three parts:
#   list   the Rooms list: the public rooms of the player's input pool (LIST_ASK 135 -> LIST 136, RoomList), a row a
#          room: map, mode, humans, bots, tier, ping and "friend here"; a tap on a row joins that room by its code
#   make   "Make a room": map, mode (the modes the map plays), tier and "All on one side" -> a private room (MAKE 137)
#   code   "Join by code": 4 letters of FrontNet.CODE_LETTERS -> ROOM_JOIN 139
# A join is a NetClient with the room's options (room=CODE, or make=1 with map=, mode=, difficulty=, one_side=; the
# client sends them before HELLO, RoomList.before_hello). Seated: the door takes the client into the match
# (FrontDoor.take_client). Refused: the reason stays on this screen and the door stays (no offline fallback: the player
# chose this room). Every target is 44 px or more both ways (the touch lane's rule).

signal closed

const SCENE: String = "res://scenes/rooms/rooms_screen.tscn"
const TOUCH_PX: float = 44.0
const ROW_PX: float = 64.0
## No LIST, WELCOME or refusal this long after the ask: the server did not answer
const ANSWER_MS: float = 5000.0
const PARTS: Array[String] = ["list", "make", "code"]
const PART_NAMES := {"list": "Rooms", "make": "Make a room", "code": "Join by code"}

## The last LIST's rows (RoomList.read_list)
var rows: Array = []
## A button a row, in the list's order
var row_buttons: Array[Button] = []
var status_label: Label = null
var tab_buttons: Dictionary = {} # part -> Button
var parts: Dictionary = {} # part -> Control
var list_box: VBoxContainer = null
var refresh_button: Button = null
var map_pick: OptionButton = null
var mode_pick: OptionButton = null
var tier_pick: OptionButton = null
var one_side_check: CheckButton = null
var make_button: Button = null
var code_edit: LineEdit = null
var code_button: Button = null
var back_button: Button = null
## The front door (FrontDoor.take_client), or null: then a seated client stays at the root
var door: Node = null
var server: String = ""
var party: String = ""
## The client of the join in progress (null when none)
var client: NetClient = null

var _ask: NetTransport = null
var _ask_ms: float = 0.0
var _ask_sent: bool = false
var _join_ms: float = 0.0
var _join_what: String = ""

## The door's hook: a Rooms button under PLAY (shown when a server is set); a press opens the screen over the door
static func attach(to_door: Control, column: Container) -> Button:
	var button := Button.new()
	button.name = "RoomsButton"
	button.text = "Rooms"
	button.custom_minimum_size = Vector2(560.0, TOUCH_PX + 12.0)
	button.add_theme_font_size_override("font_size", 26)
	button.visible = FrontConfig.server_url() != ""
	button.pressed.connect(func() -> void: open_on(to_door))
	column.add_child(button)
	return button

static func open_on(to_door: Control) -> RoomsScreen:
	var screen := to_door.get_node_or_null("RoomsScreen") as RoomsScreen
	if screen == null:
		screen = (load(SCENE) as PackedScene).instantiate() as RoomsScreen
		screen.door = to_door
		to_door.add_child(screen)
	screen.open()
	return screen

func _ready() -> void:
	name = "RoomsScreen"
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	server = FrontConfig.server_url()
	party = FrontConfig.party_code()
	_build()

func open(part: String = "list") -> void:
	visible = true
	show_tab(part)
	refresh()

func close() -> void:
	_close_ask()
	visible = false
	closed.emit()

func show_tab(part: String) -> void:
	for p: String in PARTS:
		parts[p].visible = p == part
		tab_buttons[p].button_pressed = p == part

# ---- the layout ----------------------------------------------------------------------------------

func _build() -> void:
	var back := ColorRect.new()
	back.color = Color(0.05, 0.11, 0.17)
	back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(back)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	margin.add_child(column)
	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 8)
	column.add_child(tabs)
	var group := ButtonGroup.new()
	for p: String in PARTS:
		var tab := _button(PART_NAMES[p], tabs)
		tab.name = "Tab_" + p
		tab.toggle_mode = true
		tab.button_group = group
		tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tab.pressed.connect(show_tab.bind(p))
		tab_buttons[p] = tab
	back_button = _button("Back", tabs)
	back_button.name = "BackButton"
	back_button.pressed.connect(close)
	status_label = Label.new()
	status_label.name = "Status"
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.custom_minimum_size = Vector2(0.0, 30.0)
	column.add_child(status_label)
	var streamer := CheckButton.new() # S5: the one setting (StreamerMode)
	streamer.name = "StreamerSwitch"
	streamer.text = StreamerMode.SWITCH_TEXT
	streamer.custom_minimum_size = Vector2(TOUCH_PX, TOUCH_PX)
	streamer.add_theme_font_size_override("font_size", 20)
	streamer.button_pressed = StreamerMode.is_on()
	streamer.toggled.connect(_set_streamer)
	column.add_child(streamer)
	_build_list(column)
	_build_make(column)
	_build_code(column)

func _button(text: String, parent: Control) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(maxf(TOUCH_PX, 120.0), TOUCH_PX + 8.0)
	b.add_theme_font_size_override("font_size", 22)
	parent.add_child(b)
	return b

func _part(p: String, parent: Control) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.name = "Part_" + p
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 10)
	parent.add_child(box)
	parts[p] = box
	return box

func _build_list(parent: Control) -> void:
	var box := _part("list", parent)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	list_box = VBoxContainer.new()
	list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_box.add_theme_constant_override("separation", 8)
	scroll.add_child(list_box)
	refresh_button = _button("Refresh", box)
	refresh_button.name = "RefreshButton"
	refresh_button.pressed.connect(refresh)

func _build_make(parent: Control) -> void:
	var box := _part("make", parent)
	map_pick = _pick("Map", box)
	for id: StringName in MapRegistry.all_ids(): # the rotation, then the Quick maps: TDM and KOTH are room modes (M12)
		map_pick.add_item(MapRegistry.get_def(id).display_name)
		map_pick.set_item_metadata(map_pick.item_count - 1, str(id))
	map_pick.item_selected.connect(func(_i: int) -> void: _fill_modes())
	mode_pick = _pick("Mode", box)
	tier_pick = _pick("Tier", box)
	for tier: String in RoomQueue.tiers():
		if tier == InputPool.TOUCH_ROOM_TIER:
			continue # the touch pool's tier, not a skill (D21)
		tier_pick.add_item(tier.capitalize())
		tier_pick.set_item_metadata(tier_pick.item_count - 1, tier)
		if tier == GameSettings.difficulty:
			tier_pick.select(tier_pick.item_count - 1)
	one_side_check = CheckButton.new()
	one_side_check.name = "OneSide"
	one_side_check.text = "All on one side (every human on one team)"
	one_side_check.custom_minimum_size = Vector2(TOUCH_PX, TOUCH_PX + 8.0)
	one_side_check.add_theme_font_size_override("font_size", 22)
	box.add_child(one_side_check)
	make_button = _button("Make the room", box)
	make_button.name = "MakeButton"
	make_button.pressed.connect(make_room)
	_fill_modes()

func _pick(label: String, parent: Control) -> OptionButton:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var name_label := Label.new()
	name_label.text = label
	name_label.custom_minimum_size = Vector2(90.0, 0.0)
	name_label.add_theme_font_size_override("font_size", 22)
	row.add_child(name_label)
	var pick := OptionButton.new()
	pick.name = label + "Pick"
	pick.custom_minimum_size = Vector2(TOUCH_PX, TOUCH_PX + 8.0)
	pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pick.add_theme_font_size_override("font_size", 22)
	row.add_child(pick)
	return pick

## The modes the chosen map plays
func _fill_modes() -> void:
	mode_pick.clear()
	var def: MapDef = MapRegistry.get_def(StringName(str(map_pick.get_item_metadata(map_pick.selected)))) if map_pick.selected >= 0 else null
	if def == null:
		return
	for mode: StringName in MatchModes.modes_of(def):
		mode_pick.add_item(str(MatchModes.NAMES.get(mode, str(mode))))
		mode_pick.set_item_metadata(mode_pick.item_count - 1, str(mode))

func _build_code(parent: Control) -> void:
	var box := _part("code", parent)
	var hint := Label.new()
	hint.text = "A room's code is 4 letters"
	hint.add_theme_font_size_override("font_size", 22)
	box.add_child(hint)
	code_edit = LineEdit.new()
	code_edit.name = "CodeEdit"
	code_edit.max_length = FrontNet.CODE_LENGTH
	code_edit.placeholder_text = "BCDF"
	code_edit.custom_minimum_size = Vector2(240.0, TOUCH_PX + 16.0)
	code_edit.add_theme_font_size_override("font_size", 32)
	code_edit.secret = StreamerMode.is_on() # streamer mode: a typed code shows as dots
	code_edit.text_submitted.connect(func(_t: String) -> void: join_code())
	box.add_child(code_edit)
	code_button = _button("Join", box)
	code_button.name = "CodeButton"
	code_button.pressed.connect(join_code)

## The streamer switch: the setting, and the code field's dots at once
func _set_streamer(value: bool) -> void:
	StreamerMode.set_on(value)
	if code_edit:
		code_edit.secret = value

# ---- the list ------------------------------------------------------------------------------------

## Asks the server for the list again (a connection of its own, no HELLO: the host answers at once)
func refresh() -> void:
	_close_ask()
	if server == "":
		_say("No server is set: the Rooms list needs one")
		return
	_ask = NetTransport.new()
	_ask.use_webrtc = false
	_ask_ms = NetTransport.now_ms()
	_ask_sent = false
	if _ask.connect_to(server) != OK:
		_close_ask()
		_say("The server did not answer")
		return
	_say("Looking for rooms...")

func _pump_ask(now: float) -> void:
	if _ask == null:
		return
	_ask.poll()
	if _ask.state() == NetTransport.State.CONNECTED and not _ask_sent:
		_ask_sent = true
		_ask.send(NetTransport.SERVER_PEER, RoomList.list_ask(InputPool.of_options(NetBoot.options), party))
	for packet: Array in _ask.receive():
		var buf := NetProtocol.reader(packet[1])
		if buf.get_u8() == RoomList.LIST:
			show_rows(RoomList.read_list(buf))
			_close_ask()
			return
	if _ask.state() == NetTransport.State.CLOSED or now - _ask_ms > ANSWER_MS:
		_close_ask()
		_say("The server did not answer")
		return
	_ask.poll_out()

func _close_ask() -> void:
	if _ask:
		_ask.close()
		_ask = null

## Fills the list from a LIST's rows
func show_rows(list: Array) -> void:
	rows = list
	for b: Button in row_buttons:
		b.queue_free()
	row_buttons.clear()
	for i in list.size():
		var b := Button.new()
		b.name = "Row%d" % i
		b.text = row_text(list[i])
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.custom_minimum_size = Vector2(TOUCH_PX, ROW_PX)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 22)
		b.pressed.connect(join_row.bind(i))
		list_box.add_child(b)
		row_buttons.append(b)
	_say("%d rooms" % list.size() if not list.is_empty() else "No rooms right now: PLAY opens one, or make your own")

## A row as the player reads it: map, mode, humans, bots, tier, ping, friend here
static func row_text(row: Dictionary) -> String:
	var def := MapRegistry.get_def(StringName(str(row.get("map", ""))))
	var humans: int = int(row.humans[0]) + int(row.humans[1])
	var bots: int = int(row.bots[0]) + int(row.bots[1])
	var parts_out: PackedStringArray = [def.display_name if def else str(row.get("map", "")),
		str(MatchModes.NAMES.get(StringName(str(row.get("mode", ""))), str(row.get("mode", "")))),
		"%d human%s, %d bot%s" % [humans, "" if humans == 1 else "s", bots, "" if bots == 1 else "s"],
		str(row.get("tier", "")).capitalize(), "%d ms" % int(row.get("ping_ms", 0.0))]
	if row.get("friend", false):
		parts_out.append("friend here")
	return "  -  ".join(parts_out)

# ---- joins ---------------------------------------------------------------------------------------

func join_row(i: int) -> void:
	if i >= 0 and i < rows.size():
		_join({"room": str(rows[i].code)}, "row")

## Join by code: the field's text, checked here first (only a code goes to the server)
func join_code() -> void:
	var code := FrontNet.clean_code(code_edit.text)
	if code == "":
		var letters: PackedStringArray = []
		for ch in FrontNet.CODE_LETTERS:
			letters.append(ch)
		_say("A code is 4 letters from %s" % " ".join(letters))
		return
	_join({"room": code}, "code")

## Make a room: a private room with the chosen map, mode, tier and "All on one side"
func make_room() -> void:
	_join({"make": "1", "map": _meta(map_pick), "mode": _meta(mode_pick), "difficulty": _meta(tier_pick),
		"one_side": "1" if one_side_check.button_pressed else "0"}, "make")

static func _meta(pick: OptionButton) -> String:
	return str(pick.get_item_metadata(pick.selected)) if pick.selected >= 0 else ""

func _join(extra: Dictionary, what: String) -> void:
	if client != null or server == "":
		return
	var opts := NetBoot.options.duplicate()
	for key: String in ["door", "room", "make", "map", "mode", "difficulty", "one_side"]:
		opts.erase(key)
	opts.merge(extra, true)
	opts["connect"] = server
	opts["name"] = FrontConfig.player_name()
	if party != "" and what == "row":
		opts["party"] = party # a friend's room keeps the party's side
	client = NetClient.new(opts)
	_join_ms = NetTransport.now_ms()
	_join_what = what
	get_tree().root.add_child(client)
	_say("Joining..." if what != "make" else "Making your room...")

func _pump_join(now: float) -> void:
	if client == null:
		return
	if client.seat >= 0:
		var seated := client
		client = null
		if door and door.has_method("take_client"):
			door.call("take_client", seated)
		visible = false
		return
	if client.lost or now - _join_ms > ANSWER_MS:
		var reason := client.refusal if client.lost else -1
		_drop_client()
		_say(refusal_text(reason, _join_what))

func _drop_client() -> void:
	if client:
		client.leave()
		client.name = "NetClientGone" # the door must not find it while it waits to be freed
		client.queue_free()
		client = null

## Why a join failed, in the player's words
static func refusal_text(reason: int, what: String = "code") -> String:
	match reason:
		RoomList.ROOM_JOIN:
			return "No room has the code you typed: it may have ended. Check the 4 letters with your friend"
		NetProtocol.REFUSED_FULL:
			return "Every room is full right now: try again in a minute" if what == "make" else "That room is full: pick another"
		InputPool.REFUSED_POOL:
			return "That room plays with the other kind of controls"
		NetProtocol.REFUSED_VERSION:
			return "That server runs another version of the game: reload the page"
		-1:
			return "The server did not answer"
	return Moderation.refusal_text(reason, NetProtocol.SCOPE_NOW)

func _say(text: String) -> void:
	if status_label:
		status_label.text = text

func _process(_delta: float) -> void:
	if not visible and client == null:
		return
	var now := NetTransport.now_ms()
	_pump_ask(now)
	_pump_join(now)

func _exit_tree() -> void:
	_close_ask()
	_drop_client()
