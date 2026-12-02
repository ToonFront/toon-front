extends "res://tests/lib/net_case.gd"
# Phones play online by default (lane phonenet, 2026-11-26). Feature mobile measured a phone at 217 ms p95 / 6.6 fps
# offline (the phone runs every bot of the local match) against 127 ms / 10 fps online, so:
#   1. a phone (DeviceClass android or ios) with a server set skips the local beginner room: PLAY goes online
#      (FrontConfig.phone_plays_online, FrontDoor.route_for); with no option the server is the project setting
#   2. no WELCOME in time, or a refusal: the door's own fallback (5 s from the tap, 20 s from the wake ping while the
#      server wakes; a refusal at once) puts the phone in the offline match, and the pause menu offers "Play online"
#   3. offline=1 (?offline=1 in the page) forces offline on any device, over ?server= and the project setting;
#      ?server= alone still skips the door and joins that server
#   4. a desktop keeps the door's routes (the beginner room first, offline), and its pause menu offers "Play online"
#      at the door's server (unchanged; a guard, it passes on the base too)
# Device and options are injected (FrontConfig.device_override, NetBoot.options + NetBoot.parse); nothing leaves the
# machine: the door only ever sees a refused port on 127.0.0.1, never the public server.

const DOOR_SCENE := "res://scenes/front/front_door.tscn"
const FALLBACK_LIMIT_MS := 6000.0 # the door's 5 s, plus one second to be in the offline match
const UA_ANDROID := "Mozilla/5.0 (Linux; Android 14; SM-S906B) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"
const UA_IPHONE := "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
const UA_DESKTOP := "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
const UA_CHROMEBOOK := "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

var FC = null # scripts/front/front_config.gd
var FD = null # scripts/front/front_door.gd
var FP = null # scripts/front/front_profile.gd

func run() -> void:
	timeout_sec = 240.0
	net_setup("phonenet")
	FC = load("res://scripts/front/front_config.gd")
	FD = load("res://scripts/front/front_door.gd")
	FP = load("res://scripts/front/front_profile.gd")
	_gate_off()
	FC.phones_online = true
	_devices()
	_routes()
	_options()
	await _door("phone_refused", UA_ANDROID, false)
	await _door("phone_offline1", UA_IPHONE, true)
	await _door("desktop", UA_DESKTOP, false)
	FC.phones_online = false
	check_logs_clean()

## The design owner's ruling (2026-11-27): the deploy keeps phones on the local beginner room. The gate is off by default, and
## with it off an Android with a server set is not routed online.
func _gate_off() -> void:
	var has := FC.get("phones_online") != null
	var default_off: bool = has and FC.get("phones_online") == false
	var android: Variant = is_phone(UA_ANDROID) if has else null
	if FC.get("device_override") != null:
		FC.device_override = {}
	check("the phones-online gate exists and is OFF by default; an Android then does not play online (gate %s, android %s)" % [str(FC.get("phones_online")), str(android)],
		default_off and android == false, "gate %s android %s" % [str(FC.get("phones_online")), str(android)])

# ---- helpers ---------------------------------------------------------------------------------

## The number of arguments a script's method takes (-1: no such method), so the suite fails with words on a base
## without the change instead of stopping on a call error
static func arity(script: Script, method: String) -> int:
	for m in script.get_script_method_list():
		if m.name == method:
			return m.args.size()
	return -1

func web(ua: String) -> Dictionary:
	return {"web": true, "ua": ua, "memory_gb": 8.0, "cores": 8, "touch_points": 5 if ua.contains("Mobile") else 0}

func set_device(ua: String) -> bool:
	if FC.get("device_override") == null:
		return false
	FC.device_override = web(ua)
	return true

func is_phone(ua: String) -> Variant:
	if not set_device(ua) or arity(FC, "phone_plays_online") != 0:
		return null
	return FC.phone_plays_online()

func route(profile, server: String, phone: bool) -> String:
	if arity(FD, "route_for") >= 4:
		return FD.route_for(profile, server, "", phone)
	return str(FD.route_for(profile, server, "")) + (" (route_for takes no device)" if phone else "")

## A fresh profile in memory (never the player's file)
func profile(graduated: bool = false):
	FP.use_memory()
	var p = FP.current()
	p.matches = 3 if graduated else 0
	p.beginner_matches = 2 if graduated else 0
	p.graduated = graduated
	p.graduation_said = graduated
	return p

## NetBoot as a page with this query would leave it (the web branch's ?server= is already `connect` here)
func boot_options(opts: Dictionary) -> void:
	NetBoot.mode = NetBoot.Mode.OFFLINE
	NetBoot.server_url = ""
	NetBoot.options = opts.duplicate()
	NetBoot._parsed = false
	NetBoot.parse()

## FrontConfig.server_url() as a real page reads it (the project setting visible), without opening any connection
func page_server() -> String:
	OS.set_environment("TF_NO_PUBLIC_SERVER", "")
	var url: String = FC.server_url()
	OS.set_environment("TF_NO_PUBLIC_SERVER", "1")
	return url

func wait_for_match(seconds: float, from_ms: int) -> float:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		var scene := current_scene
		if scene is Main and is_instance_valid(scene):
			var manager := scene.get_node("GameManager") as GameManager
			if manager.net_role == GameManager.NetRole.OFFLINE and characters().any(func(c: Node) -> bool: return c is Player and c.is_inside_tree()):
				main_node = scene
				gm = manager
				return Time.get_ticks_msec() - from_ms
		OS.delay_msec(5)
		await process_frame
	return -1.0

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
	boot_options({})
	FC.server_override = ""
	FD.room = ""
	if FC.get("device_override") != null:
		FC.device_override = {}

# ---- 1: which devices are phones ---------------------------------------------------------------

func _devices() -> void:
	var got := [is_phone(UA_ANDROID), is_phone(UA_IPHONE), is_phone(UA_DESKTOP), is_phone(UA_CHROMEBOOK)]
	check("FrontConfig.phone_plays_online(): Android and iPhone yes, desktop and Chromebook no (DeviceClass.classify on the injected device): %s" % str(got),
		got == [true, true, false, false], str(got))
	if FC.get("device_override") != null:
		FC.device_override = {}

# ---- 1, 4: PLAY's route by device ----------------------------------------------------------------

func _routes() -> void:
	var url := "wss://example.invalid"
	var fresh = profile()
	var phone := [route(fresh, url, true), route(fresh, "", true), route(profile(true), url, true)]
	check("a phone: a first visit with a server goes online (no local beginner room); no server, the beginner room; a graduate online: %s" % str(phone),
		phone == ["online", "beginner", "online"], str(phone))
	fresh = profile()
	var desk := [route(fresh, url, false), route(profile(true), url, false), route(profile(true), "", false)]
	check("a desktop keeps the door's routes: first visit the beginner room, a graduate online, no server offline: %s" % str(desk),
		desk == ["beginner", "online", "offline"], str(desk))
	# no option at all: the door's server is the project setting, so a phone's first PLAY goes to the public server
	boot_options({})
	var setting := str(ProjectSettings.get_setting("toon_front/front/server_url", ""))
	var server := page_server()
	var first := route(profile(), server, true)
	check("a phone with no option: the door's server is the project setting (%s) and its first PLAY goes online (%s)" % [server, first],
		setting.begins_with("wss://") and server == setting and first == "online", first)

# ---- 3: offline=1 and ?server= -----------------------------------------------------------------

func _options() -> void:
	boot_options({"offline": "1", "connect": "wss://example.invalid"})
	var mode := NetBoot.mode
	var skips: bool = FC.skips_door()
	var server := page_server()
	check("?offline=1&server=wss://x: NetBoot stays offline (mode %d, connect %s), the door shows (skips %s) and has no server, not even the setting (\"%s\")"
		% [mode, str(NetBoot.options.get("connect", "-")), skips, server],
		mode == NetBoot.Mode.OFFLINE and not NetBoot.options.has("connect") and not skips and server == "", server)
	boot_options({"offline": "1"})
	server = page_server()
	check("?offline=1 alone: no server for the door, not even the project setting (\"%s\")" % server, server == "", server)
	boot_options({"connect": "wss://other.invalid"})
	check("?server=wss://other alone still wins over the default: a client of that server, past the door (%s)" % NetBoot.server_url,
		NetBoot.mode == NetBoot.Mode.CLIENT and NetBoot.server_url == "wss://other.invalid" and FC.skips_door(), NetBoot.server_url)
	boot_options({})

# ---- 2, 3, 4: the door end to end against a refused port -----------------------------------------

## kind phone_refused: a new phone, server off. phone_offline1: a new phone with offline=1. desktop: a new desktop.
func _door(kind: String, ua: String, offline: bool) -> void:
	profile()
	boot_options({"offline": "1"} if offline else {})
	var port := free_port(Ports.at(9280), Ports.at(9284))
	var url := "ws://127.0.0.1:%d" % port
	FC.server_override = url # what the project setting is on a page; nothing listens there
	if not set_device(ua):
		check("%s: FrontConfig.device_override exists (the test's device)" % kind, false)
	var routes: Array = []
	var door: Control = load(DOOR_SCENE).instantiate()
	door.routed.connect(func(r: String) -> void: routes.append(r))
	root.add_child(door)
	current_scene = door
	await frames(2)
	await wall_wait(0.3)
	var t0 := Time.get_ticks_msec()
	door.press_play()
	var ms := await wait_for_match(10.0, t0)
	var entry := main_node.get_node_or_null("PauseMenu/Root/Panel/Rows/NetButton") as Button if main_node else null
	var online_entry := entry != null and entry.text == "Play online"
	var joined := str(FD.get("joined_via"))
	var state := "routes %s, joined_via %s, %.0f ms, server_url \"%s\", net button %s" % [str(routes), joined, ms, NetBoot.server_url, entry.text if entry else "none"]
	metric("%s_ms" % kind, ms)
	match kind:
		"phone_refused":
			check("a new phone, server off: PLAY goes online, the refusal makes it the fallback (joined_via \"fallback\"), the offline match within %.0f ms, with \"Play online\" at the door's server (%s)" % [FALLBACK_LIMIT_MS, state],
				(routes == ["online", "beginner"] or routes == ["beginner"]) and joined == "fallback" and ms >= 0.0 and ms <= FALLBACK_LIMIT_MS and online_entry and NetBoot.server_url == url
				and root.get_node_or_null("NetClient") == null, state)
			# the fallback is the beginner room, so its matches count toward graduation (FrontMatch records beginner=true)
			check("a new phone's fallback is the beginner room (FrontDoor.room \"%s\"): it counts toward graduation, so the phone does not loop in it" % FD.room,
				FD.room == "beginner", FD.room)
		"phone_offline1":
			check("a new phone with ?offline=1: PLAY plays offline at once, no wake ping, no \"Play online\" (%s)" % state,
				routes == ["beginner"] and joined == "beginner" and ms >= 0.0 and not online_entry and NetBoot.server_url == "", state)
		"desktop":
			check("a new desktop: offline first (the beginner room), and the pause menu offers \"Play online\" at the door's server (%s)" % state,
				routes == ["beginner"] and joined == "beginner" and ms >= 0.0 and online_entry and NetBoot.server_url == url, state)
	await drop_scene()
