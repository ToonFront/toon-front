class_name FrontDoor
extends Control
# [0] the splash of GAME_DESIGN 11: the game's main scene. One PLAY button for the one public queue. Showing it sends a
# wake ping to the match server (a hosted server sleeps when idle and takes seconds to wake), so the server wakes
# while the player reads. The tap on PLAY is the player's first input: sound on, and fullscreen in a browser.
#
#   variant   new: the title and PLAY         known: "Welcome back" and PLAY (+ Home, once the integrator wires one)
#             invite (a party link): "Ann invited you - Lighthouse Point" and JOIN ANN
#   PLAY      a first visit: the beginner room (a local bot match; BeginnerRoom)
#             a friend's link, or a graduate: online. The server's WELCOME within 5 s (FALLBACK_SECONDS, from the
#             tap) seats the player on the server's map; no WELCOME, a refusal or no server: the offline match
#             (the beginner room while the player has not graduated). While the wake ping is still unanswered (a
#             hosted server asleep), "Waking the server..." and up to 20 s from the ping (WAKE_SECONDS) instead
#
# A match server (-- server) and a client named directly (connect= on the command line, ?server= in the page: NET.md)
# pass straight through to the match scene; door=1 keeps the door. FrontDoor.go_home() is the one way back in from
# a match (the integrator wires arc's Results and Home to it); FrontDoor.play() presses PLAY from anywhere.

signal routed(route: String)

const TITLE: String = "TOON FRONT"
const PLAY_TEXT: String = "PLAY"
const WAKE_KEEP_MS: float = 10000.0
## A connection closed sooner than this was refused (nothing listens); later, it timed out on a slow server
const QUICK_REFUSAL_MS: float = 1000.0
const WAKING_TEXT: String = "Waking the server..."

## "beginner" while the beginner room runs (the match scene reads it in FrontDoor.attach), else ""
static var room: String = ""
## How the player came into the current match (telemetry's match_start reads it; the integrator wires it):
##   play      PLAY into the public queue (no party link, or a link whose party was gone)
##   invite    a friend's link: seated in the friend's party, on the friend's side
##   party     a friend's link into a party room that plays "All on one side" (the humans against bots)
##   fallback  no WELCOME within 5 s, or a refusal: the offline match (the beginner room for a first visit)
##   beginner  a first visit: the beginner room (a local match by design)
##   offline   no server is set: the offline match
## "" before the first PLAY of a launch, and again after go_home()
static var joined_via: String = ""
## Home, when one exists (arc's HomeScreen at merge); a known player then sees a Home button
static var home_handler: Callable = Callable()
static var _autoplay: bool = false
## True from PLAY WITH A FRIEND until the match scene has said "party link copied" (FrontMatch reads and clears it)
static var founded: bool = false
## True while NetBoot.options["party"] is this door's own loan (the offline fallback keeps the party for "Play online")
static var _lent_party: bool = false
const FRIEND_TEXT: String = "PLAY WITH A FRIEND"
const FRIEND_COPIED: String = "Party link copied: paste it to a friend. They land on your side."
const WAITING_TEXT: String = "Your friend's side is full. You join it when a seat opens."
const OTHER_SIDE_TEXT: String = "JOIN THE OTHER SIDE"
const CALLSIGN_TEXT: String = "YOUR CALLSIGN"
const FOOTER_PX: float = 56.0 ## the footer's links (Credits, About) start 48 px above the bottom: the column ends above them
const ROWS_TOP_MIN: float = 8.0

## How the door changes scene (a test records it instead)
var scene_changer: Callable = Callable()
var variant: String = "new"
## beginner | online | offline, once PLAY is pressed
var route: String = ""
## The server's answer to the wake ping ({} until it comes)
var door_info: Dictionary = {}

var headline: Label = null
var status_label: Label = null
var play_button: Button = null
var home_button: Button = null
var friend_button: Button = null ## one press: makes the party's code, copies its link, and plays (feature party)
var other_side_button: Button = null ## shown while a friend waits for a seat on its party's full side
var _founder: bool = false
var _rows: VBoxContainer = null
var callsign_row: HBoxContainer = null ## the device's 3 generated callsigns; the first is worn until the player picks (feature party, D5)
var credits_button: LinkButton = null
var about_button: LinkButton = null

var _server: String = ""
var _party: String = ""
var _profile: FrontProfile = null
var _wake: NetTransport = null
var _wake_ms: float = 0.0
var _wake_sent: bool = false
var _wake_refused: bool = false
var _wake_first_ms: float = -1.0
var _client: NetClient = null
var _join_ms: float = 0.0
var _attempt_ms: float = 0.0
## No WELCOME by then: the offline match (5 s from the tap, or 20 s from the first wake ping while the server wakes)
var _deadline_ms: float = 0.0
var _credits: FrontCredits = null
var _preloading: Array[String] = []

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if not scene_changer.is_valid():
		scene_changer = _change_scene
	if FrontConfig.skips_door():
		visible = false
		scene_changer.call_deferred(FrontConfig.MAIN_SCENE)
		return
	get_tree().paused = false
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_server = FrontConfig.server_url()
	if _lent_party: # the last door lent its party to the offline match: not this visit's link
		_lent_party = false
		NetBoot.options.erase("party")
	_party = FrontConfig.party_code()
	_profile = FrontProfile.current()
	PlayerNames.callsign = _profile.callsign() # the name offline and the one HELLO asks for
	variant = "invite" if _party != "" else ("known" if _profile.matches > 0 or _profile.graduated else "new")
	_build()
	if _server != "":
		_start_wake()
	_preload.call_deferred()
	if _autoplay:
		_autoplay = false
		press_play.call_deferred()

## Where PLAY goes: "beginner" (the beginner room), "online" (the public queue or a friend's party), "offline"
static func route_for(profile: FrontProfile, server: String, party: String, phone: bool = false) -> String:
	if party != "" and server != "":
		return "online" # a friend's link skips the beginner room
	if phone and server != "":
		return "online" # a phone skips the local beginner room (FrontConfig.phone_plays_online); it is the fallback
	if profile.needs_beginner_room():
		return "beginner"
	return "online" if server != "" else "offline"

## The way back in from a match: the door, as a known player (leaves the server politely)
static func go_home(tree: SceneTree) -> void:
	_leave_server(tree)
	NetBoot.mode = NetBoot.Mode.OFFLINE
	room = ""
	joined_via = ""
	tree.paused = false
	tree.change_scene_to_file(FrontConfig.DOOR_SCENE)

## PLAY from anywhere (Home's Play, Results' Stay after graduating): through the door, which presses it at once
static func play(tree: SceneTree) -> void:
	_autoplay = true
	go_home(tree)

## Main._ready, every match scene: the beginner room, match counting, the party rows
static func attach(main: Node) -> void:
	var gm := main.get_node("GameManager") as GameManager
	if gm.net_role == GameManager.NetRole.SERVER:
		return
	var beginner := room == "beginner" and gm.net_role == GameManager.NetRole.OFFLINE
	if beginner:
		BeginnerRoom.install(main)
	FrontMatch.attach(main, beginner)
	StoryLayer.attach(main) # lane story: the opening fly-in, the controls card, the next map read early (scripts/story/)

static func _leave_server(tree: SceneTree) -> void:
	var client := tree.root.get_node_or_null("NetClient") as NetClient
	if client:
		client.leave()
		client.name = "NetClientGone" # the next scene must not find it while it waits to be freed
		client.queue_free()

# ---- the splash --------------------------------------------------------------------------------

func _build() -> void:
	var back := ColorRect.new()
	back.color = Color(0.05, 0.11, 0.17)
	back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(back)
	StoryTitle.attach(self) # lane story: the title is Commodore Puddifoot's bath (scripts/story/story_title.gd)
	var rows := VBoxContainer.new()
	rows.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	rows.custom_minimum_size = Vector2(560.0, 0.0)
	rows.position = Vector2(-280.0, -170.0)
	rows.add_theme_constant_override("separation", 18)
	add_child(rows)
	_rows = rows
	rows.minimum_size_changed.connect(_place_rows)
	resized.connect(_place_rows)
	var title := Label.new()
	title.text = TITLE
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 72)
	rows.add_child(title)
	headline = Label.new()
	headline.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	headline.add_theme_font_size_override("font_size", 26)
	rows.add_child(headline)
	play_button = Button.new()
	play_button.name = "PlayButton"
	play_button.custom_minimum_size = Vector2(560.0, 96.0)
	play_button.add_theme_font_size_override("font_size", 44)
	play_button.pressed.connect(press_play)
	rows.add_child(play_button)
	friend_button = Button.new()
	friend_button.name = "FriendButton"
	friend_button.text = FRIEND_TEXT
	friend_button.custom_minimum_size = Vector2(560.0, 56.0)
	friend_button.add_theme_font_size_override("font_size", 24)
	friend_button.visible = _server != "" and variant != "invite"
	friend_button.pressed.connect(press_friend)
	rows.add_child(friend_button)
	_build_callsigns(rows)
	home_button = Button.new()
	home_button.name = "HomeButton"
	home_button.text = "Home"
	home_button.custom_minimum_size = Vector2(560.0, 44.0)
	home_button.visible = variant == "known" and home_handler.is_valid()
	home_button.pressed.connect(func() -> void: home_handler.call(get_tree()))
	rows.add_child(home_button)
	RoomsScreen.attach(self, rows) # feature rooms5: the Rooms list, make a room, join by code (scripts/rooms/rooms_screen.gd)
	status_label = Label.new()
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_label.modulate = Color(1.0, 1.0, 1.0, 0.75)
	rows.add_child(status_label)
	other_side_button = Button.new()
	other_side_button.name = "OtherSideButton"
	other_side_button.text = OTHER_SIDE_TEXT
	other_side_button.custom_minimum_size = Vector2(560.0, 44.0)
	other_side_button.visible = false
	other_side_button.pressed.connect(func() -> void:
		other_side_button.disabled = true
		FrontNet.ask_any_side(_client))
	rows.add_child(other_side_button)
	var footer := HBoxContainer.new()
	footer.alignment = BoxContainer.ALIGNMENT_CENTER
	footer.add_theme_constant_override("separation", 28)
	footer.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	footer.position = Vector2(-150.0, -48.0)
	footer.custom_minimum_size = Vector2(300.0, 30.0)
	add_child(footer)
	credits_button = LinkButton.new()
	credits_button.text = "Credits"
	credits_button.pressed.connect(_show_credits)
	footer.add_child(credits_button)
	about_button = LinkButton.new()
	about_button.text = "About"
	about_button.pressed.connect(func() -> void: OS.shell_open(FrontConfig.page_url("about.html")))
	about_button.visible = FrontConfig.legal_links # gate L (front_config.gd)
	footer.add_child(about_button)
	_show_variant()
	_place_rows()
	play_button.grab_focus.call_deferred()

## The column starts 170 px above the middle, as before, and higher when it would reach the footer: PLAY WITH A FRIEND
## and the callsign row made it 145 px taller, and Rooms lay under Credits on a 720 px screen (feature party)
func _place_rows() -> void:
	if _rows == null:
		return
	var tall := _rows.get_combined_minimum_size().y
	_rows.position.y = clampf(size.y * 0.5 - 170.0, ROWS_TOP_MIN, maxf(ROWS_TOP_MIN, size.y - FOOTER_PX - tall))

## The callsign row: 3 names PlayerNames made for this device, one worn. No text field: a name is never typed.
func _build_callsigns(rows: VBoxContainer) -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	rows.add_child(box)
	var caption := Label.new()
	caption.text = CALLSIGN_TEXT
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	caption.add_theme_font_size_override("font_size", 13)
	caption.modulate = Color(1.0, 1.0, 1.0, 0.6)
	box.add_child(caption)
	callsign_row = HBoxContainer.new()
	callsign_row.name = "CallsignRow"
	callsign_row.add_theme_constant_override("separation", 8)
	box.add_child(callsign_row)
	var group := ButtonGroup.new()
	var names := _profile.callsign_options()
	for i in names.size():
		var button := Button.new()
		button.name = "Callsign%d" % i
		button.text = names[i]
		button.toggle_mode = true
		button.button_group = group
		button.button_pressed = names[i] == PlayerNames.callsign
		button.custom_minimum_size = Vector2(181.0, RoomsScreen.TOUCH_PX + 12.0) # as high as the Rooms button: a tap target on a phone
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.add_theme_font_size_override("font_size", 15)
		button.pressed.connect(_pick_callsign.bind(i))
		callsign_row.add_child(button)

func _pick_callsign(index: int) -> void:
	_profile.pick_callsign(index)
	PlayerNames.callsign = _profile.callsign()
	if variant == "known":
		_show_variant()

func _show_variant() -> void:
	match variant:
		"invite":
			var host := StreamerMode.name_or_empty(str(door_info.get("host", ""))) # streamer mode: no host name (S5)
			var found: bool = door_info.get("found", true)
			headline.text = ("%s invited you - %s" % [host, _map_name(door_info.get("map", ""))]) if host != "" else ("A friend invited you" if found else "Your friend is not in a match yet: start, and they land on your side")
			play_button.text = ("JOIN " + host.to_upper()) if host != "" else ("JOIN" if found else PLAY_TEXT)
		"known":
			var who := FrontConfig.player_name()
			headline.text = "Welcome back" + (", " + who if who != "Player" else "")
			play_button.text = PLAY_TEXT
		_:
			headline.text = "5 v 5 by the sea: take the flags, drain their tickets"
			play_button.text = PLAY_TEXT

func _map_name(map_id: String) -> String:
	var def := MapRegistry.get_def(StringName(map_id))
	return def.display_name if def else map_id

func _show_credits() -> void:
	if _credits == null:
		_credits = FrontCredits.new()
		add_child(_credits)
	_credits.visible = true

# The match scene and the maps it may load, read on worker threads while the player reads the splash (a web build
# without threads loads them when PLAY is pressed)
func _preload() -> void:
	if not OS.has_feature("threads"):
		return
	for path in [FrontConfig.MAIN_SCENE, MapRegistry.active().scene, MapRegistry.get_def(MapRegistry.ids()[0]).scene]:
		if ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			ResourceLoader.load_threaded_request(path)
			_preloading.append(path)

# ---- the wake ping -------------------------------------------------------------------------------

func _start_wake() -> void:
	_wake = NetTransport.new()
	_wake.use_webrtc = false
	_wake_ms = NetTransport.now_ms()
	if _wake_first_ms < 0.0:
		_wake_first_ms = _wake_ms
	_wake_sent = false
	if _wake.connect_to(_server) != OK:
		_wake_refused = true
		_wake = null

func _pump_wake() -> void:
	if _wake == null:
		return
	_wake.poll()
	match _wake.state():
		NetTransport.State.CONNECTED:
			if not _wake_sent:
				_wake_sent = true
				_wake.send(NetTransport.SERVER_PEER, FrontNet.door_ping(_party))
		NetTransport.State.CLOSED:
			# closed at once: nothing listens. Closed later: the handshake timed out on a server still waking, whom
			# this connection has woken anyway; PLAY tries it
			_wake_refused = door_info.is_empty() and NetTransport.now_ms() - _wake_ms < QUICK_REFUSAL_MS
			_close_wake()
			if route == "" and _waking():
				_start_wake() # gate L: again, so the woken server's answer still reaches the door
			return
	for packet in _wake.receive():
		var buf := NetProtocol.reader(packet[1])
		if buf.get_u8() == FrontNet.DOOR_INFO:
			door_info = FrontNet.read_door_info(buf)
			_on_door_info()
	if _wake:
		_wake.poll_out()
		if not door_info.is_empty() or NetTransport.now_ms() - _wake_ms > WAKE_KEEP_MS:
			_close_wake()

## The wake ping is out and neither answered nor refused, within WAKE_SECONDS of the first one: a server still waking
func _waking() -> bool:
	return _wake_first_ms >= 0.0 and door_info.is_empty() and not _wake_refused \
		and NetTransport.now_ms() - _wake_first_ms < FrontConfig.WAKE_SECONDS * 1000.0

func _close_wake() -> void:
	if _wake:
		_wake.close()
		_wake = null

func _on_door_info() -> void:
	if route == "":
		_show_variant()
	var humans: int = door_info.get("humans", 0)
	status_label.text = "%s  -  %s" % [_map_name(door_info.get("map", "")), "%d playing now" % humans if humans > 0 else "bots ready, join them"]
	if door_info.get("version", NetProtocol.VERSION) != NetProtocol.VERSION:
		_wake_refused = true # an older or newer server: this build cannot play on it

# ---- PLAY ----------------------------------------------------------------------------------------

## PLAY WITH A FRIEND: one press makes the party's code here (a link's code is a meeting point: the first to reach
## the server founds its party), copies the link inside the press, and plays. The link carries the code only.
func press_friend() -> void:
	if route != "" or _server == "":
		return
	_party = FrontServer.founder_code()
	_founder = true
	founded = FrontConfig.copy_invite(_party) != ""
	press_play()
	status_label.text = FRIEND_COPIED

func press_play() -> void:
	if route != "":
		return
	if OS.has_feature("web"):
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	route = route_for(_profile, _server, _party, FrontConfig.phone_plays_online())
	joined_via = route if route != "online" else "" # an online join is named once it is seated (_enter_match)
	if route == "online" and _wake_refused:
		route = _offline_route() # the server already said no (refused, or another version)
		joined_via = "fallback"
	routed.emit(route)
	play_button.disabled = true
	friend_button.disabled = true
	if route == "online":
		_join()
	else:
		_start_offline(route)

func _offline_route() -> String:
	return "beginner" if _profile.needs_beginner_room() else "offline"

func _join() -> void:
	var waking := _waking()
	_close_wake()
	_join_ms = NetTransport.now_ms()
	_deadline_ms = _join_ms + FrontConfig.FALLBACK_SECONDS * 1000.0
	if waking: # gate L: the server may be asleep; it gets until WAKE_SECONDS after the first ping (a refusal is not waking)
		_deadline_ms = maxf(_deadline_ms, _wake_first_ms + FrontConfig.WAKE_SECONDS * 1000.0)
	status_label.text = WAKING_TEXT if waking else "Finding a match..."
	_connect_client()

func _connect_client() -> void:
	var opts := NetBoot.options.duplicate()
	opts.erase("door")
	opts["connect"] = _server
	opts["name"] = FrontConfig.player_name()
	if _party != "":
		opts["party"] = _party
	if _founder:
		opts["friend"] = "1" # queues as a party of 2: a room with two seats on one side (RoomList.hello_packets)
	opts.merge(RoomQueue.door_options(_profile), true) # feature rooms5: a new player queues at the bottom rung (M7)
	_client = NetClient.new(opts)
	_attempt_ms = NetTransport.now_ms()
	get_tree().root.add_child(_client)

func _process(_delta: float) -> void:
	_pump_wake()
	if _client == null:
		return
	var now := NetTransport.now_ms()
	if _client.seat >= 0:
		_enter_match()
	elif FrontNet.party.get("waiting", false) and not _client.lost:
		status_label.text = WAITING_TEXT # the party's side is full of humans: no fallback, no other side unasked
		other_side_button.visible = true
	elif InputPool.door_holds(_client, status_label, now > _deadline_ms):
		pass # feature rooms: a refusal by pool keeps its reason up before the fallback (D21)
	elif now > _deadline_ms or (_client.lost and _refused_outright(_client, _attempt_ms)):
		_leave_server(get_tree())
		_client = null
		route = _offline_route()
		joined_via = "fallback"
		routed.emit(route)
		_start_offline(route)
	elif _client.lost:
		# the socket gave up (Godot's WebSocket handshake waits 3 s) while a hosted server may still be waking: again,
		# until the deadline
		_leave_server(get_tree())
		_client = null
		_connect_client()

## The server said no (REFUSED: full, another version), or the connection was refused at once (nothing listens)
static func _refused_outright(client: NetClient, since_ms: float) -> bool:
	return client.transport.state() != NetTransport.State.CLOSED or NetTransport.now_ms() - since_ms < QUICK_REFUSAL_MS

func _enter_match() -> void:
	NetBoot.mode = NetBoot.Mode.CLIENT
	NetBoot.options["connect"] = _server
	NetBoot.server_url = _server
	if _client.server_map != "":
		MapRegistry.select(StringName(_client.server_map))
	_client = null
	room = ""
	joined_via = "play"
	if _party != "" and not _founder and door_info.get("found", true): # the wake ping's answer found the friend's party
		joined_via = "party" if door_info.get("one_side", false) else "invite"
	scene_changer.call(FrontConfig.MAIN_SCENE)

## The Rooms screen seated this client in the room the player chose (feature rooms5): into that match
func take_client(seated: NetClient) -> void:
	_close_wake()
	route = "online"
	_client = seated

func _start_offline(which: String) -> void:
	_close_wake()
	NetBoot.mode = NetBoot.Mode.OFFLINE
	NetBoot.server_url = _server # the pause menu offers "Play online" when there is a server
	if _party != "" and not NetBoot.options.has("party"): # "Play online" from the offline match still joins the party
		NetBoot.options["party"] = _party
		_lent_party = true
	room = "beginner" if which == "beginner" else ""
	if which == "beginner":
		MapRegistry.select(MapRegistry.ids()[0])
	scene_changer.call(FrontConfig.MAIN_SCENE)

func _change_scene(path: String) -> void:
	get_tree().change_scene_to_file(MatchLoader.route(path)) # the web build: the loading screen while packs are missing

func _exit_tree() -> void:
	_close_wake()
	# a load still running on a worker thread when the game quits fails half-way (parse errors at exit): finish it
	for path in _preloading:
		if ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			ResourceLoader.load_threaded_get(path)
