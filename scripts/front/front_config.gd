class_name FrontConfig
extends RefCounted
# Where the front door gets its settings: the public queue's server, a party code from a link, the player's name,
# and the links it hands out. Read through NetBoot's options (the command line, or the web page's address).
#
#   the public queue's server   project setting toon_front/front/server_url: the Railway server (NET.md "Hosted"), so
#                               the public page and the installed PWA play online by default (gate L, 2026-11-25).
#                               `server_url=` on the command line, or `?door=1&server=` in a page address, names
#                               another one for a test. Tests never read it: TF_NO_PUBLIC_SERVER (public_server())
#   a party link                `?party=<CODE>` (the page) or `party=<CODE>` (the command line)
#   straight to the match       `-- server` (a match server) and a client named directly (`connect=` on the command
#                               line, `?server=` in the page: NET.md's links) skip the door; `door=1` keeps it

const DOOR_SCENE: String = "res://scenes/front/front_door.tscn"
const MAIN_SCENE: String = "res://scenes/main.tscn"
const SERVER_SETTING: String = "toon_front/front/server_url"
## The published site (links made outside a browser point here)
const SITE: String = "https://toonfront.ai-ag.dk/"
## Gate L (GAME_DESIGN 0, M0.5): the about page and the legal pages name AI-AG. The design owner cleared the legal-posture memo
## on 2026-11-25 (research/2026-11-23/legal_posture_memo.md), so the game links them and tools/web_build.sh publishes
## them (it builds only when TF_GATE_L=1 agrees with this line).
const GATE_L := true
## What the door and the credits read: GATE_L, unless a test opens it
static var legal_links: bool = GATE_L
## No WELCOME this long after PLAY: the offline match (GAME_DESIGN 11, fallbacks)
const FALLBACK_SECONDS: float = 5.0
## While the door's wake ping is still unanswered at PLAY (a hosted server asleep: Railway wakes it on the first
## connection), the wait runs to this long after the first ping instead (gate L, 2026-11-25). A refusal still falls back at once.
const WAKE_SECONDS: float = 20.0

## Tests set these in place of the address and the setting
static var server_override: String = ""
static var party_override: String = ""
## The link this session last put on the clipboard ("" = none yet): the pause menu's row and the tests read it
static var copied: String = ""
## Set (to anything) in a test run: the project setting reads as "" there, so no test, nor a process a test starts, can
## reach the public server (tests/run_all.sh exports it; tests/lib/test_case.gd sets it for a suite run on its own)
const NO_PUBLIC_ENV: String = "TF_NO_PUBLIC_SERVER"

## The public queue's server from the project setting, "" in a test run
static func public_server() -> String:
	if OS.get_environment(NO_PUBLIC_ENV) != "":
		return ""
	return str(ProjectSettings.get_setting(SERVER_SETTING, "")).strip_edges()

## The match server the door joins, or "" (then PLAY plays offline)
static func server_url() -> String:
	if offline_forced():
		return ""
	if server_override != "":
		return server_override
	if NetBoot.options.has("connect"): # ?door=1&server=ws... (the page) or connect= with door=1
		return str(NetBoot.options["connect"])
	if NetBoot.options.has("server_url"):
		return str(NetBoot.options["server_url"])
	return public_server()

## `offline=1` on the command line or `?offline=1` in the page: no server on any device, not even the public one (lane
## phonenet, 2026-11-26; NetBoot.parse drops a named server too)
static func offline_forced() -> bool:
	NetBoot.parse()
	return str(NetBoot.options.get("offline", "")) == "1"

## Tests set this in place of what the device says (DeviceClass.read_device's dictionary; empty = ask the device)
static var device_override: Dictionary = {}

## A phone (DeviceClass android or ios) plays online from its first PLAY, before the beginner room (lane phonenet,
## 2026-11-26): offline, the phone runs every bot itself (feature mobile measured 217 ms p95 / 6.6 fps offline against
## 127 ms / 10 fps online). A new player still queues at the bottom tier (RoomQueue.door_options).
## Gate (2026-11-27): the deploy keeps today's live phone behaviour, so "phones online on first PLAY" is OFF
## until he says otherwise. The suite phone_online turns it on for its own checks and back off at the end.
static var phones_online := false

static func phone_plays_online() -> bool:
	if not phones_online:
		return false
	var kind := DeviceClass.classify(device_override if not device_override.is_empty() else DeviceClass.read_device())
	return kind == DeviceClass.Kind.ANDROID or kind == DeviceClass.Kind.IOS

## The party a link names ("" for none)
static func party_code() -> String:
	if party_override != "":
		return FrontNet.clean_code(party_override)
	NetBoot.parse()
	return FrontNet.clean_code(str(NetBoot.options.get("party", "")))

## True when this process is not a player at the door: a match server, or a client whose seat is named directly
static func skips_door() -> bool:
	NetBoot.parse()
	if NetBoot.mode == NetBoot.Mode.SERVER:
		return true
	return NetBoot.mode == NetBoot.Mode.CLIENT and str(NetBoot.options.get("door", "")) != "1"

## The name HELLO carries: the callsign the player picked at the door (feature party, D5), or a test's `name=` option.
## The match server keeps it only when PlayerNames can make it, and gives a generated one otherwise.
static func player_name() -> String:
	NetBoot.parse()
	if NetBoot.options.has("name"):
		return str(NetBoot.options["name"])
	return PlayerNames.callsign if PlayerNames.is_generated(PlayerNames.callsign) else "Player"

## The page's own address without its query ("https://toonfront.ai-ag.dk/"), or the site outside a browser
static func page_base() -> String:
	if OS.has_feature("web"):
		var here = JavaScriptBridge.eval("window.location.origin + window.location.pathname", true)
		if typeof(here) == TYPE_STRING and str(here).begins_with("http"):
			var base := str(here)
			return base.substr(0, base.rfind("/") + 1)
	return SITE

## A page next to the game's (about.html, legal/privacy.html)
static func page_url(path: String) -> String:
	return page_base() + path

## Puts the party's link on the clipboard (inside the press that asked for it: a browser copies only then)
static func copy_invite(code: String) -> String:
	copied = invite_link(code) if FrontNet.clean_code(code) != "" else ""
	if copied != "":
		DisplayServer.clipboard_set(copied)
	return copied

## The link a friend opens to land in this party. A test server's address rides along (with door=1, so the friend
## still sees who invited them); the public queue's server is the page's own setting and needs no mention.
static func invite_link(code: String) -> String:
	var link := page_base() + "?party=" + code
	var server := server_url()
	if server != "" and server != public_server():
		link += "&door=1&server=" + server.uri_encode()
	return link
