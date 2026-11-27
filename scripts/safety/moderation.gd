class_name Moderation
extends RefCounted
# The player's side of the safety tools, in plain words (GAME_DESIGN 13.1): what can be reported, what a removal
# says, the session tag that lets a ban hold, and the per-player mute. Static, per session: it outlives a match (the
# scene reloads, the connection stays) and is never saved to disk (mute is game state, not a setting).
#
#   report: a player and a reason from REPORT_REASONS, never free text. Online it goes to the match server, which writes
#           one line to its log (scripts/safety/safety_server.gd) and answers with an ACK_* status. Offline: a note.
#   removal: the server ends a connection with REFUSED, a reason (NetProtocol.REFUSED_*) and a scope; refusal_text()
#           is what the player reads, with how to appeal.
#   mute: hides a player's name on this screen (shown_name) and, once quick chat exists, their messages and pings
#         (allows_message / allows_from: the hook the quick-chat code must call before it shows anything).

## The reasons a player can pick, in menu order: [protocol id, button text]
const REPORT_REASONS: Array = [[NetProtocol.REPORT_CHEATING, "Cheating"], [NetProtocol.REPORT_NAME, "Their name"],
	[NetProtocol.REPORT_GRIEFING, "Spoiling the game on purpose"], [NetProtocol.REPORT_OTHER, "Something else"]]
## What the server's log line calls each reason
const REASON_KEYS := {NetProtocol.REPORT_CHEATING: "cheating", NetProtocol.REPORT_NAME: "name",
	NetProtocol.REPORT_GRIEFING: "griefing", NetProtocol.REPORT_OTHER: "other"}
const ACK_TEXTS := {NetProtocol.ACK_RECEIVED: "Thank you. Your report was sent.",
	NetProtocol.ACK_LIMITED: "You have sent a lot of reports. Please wait a minute and try again.",
	NetProtocol.ACK_ALREADY: "You already reported this player for that in this match.",
	NetProtocol.ACK_INVALID: "That player is not in the game any more, so the report was not sent."}
const OFFLINE_NOTE := "You are playing offline against bots: there is nobody here to report or mute. When you play online, reports go to the match server."
const MUTED_NAME := "Muted player"
const APPEAL := "If you think this is a mistake, read \"How to report\" at the bottom of the game's page."

## Names muted on this screen (the server's generated names: unique in a room) -> true
static var muted: Dictionary = {}
## Quick-chat messages and pings hidden by a mute so far (the hook counts them)
static var hidden_messages: int = 0
## Called with (target_seat, status) when the server answers a report (the menu shows the answer)
static var ack_listener: Callable = Callable()
static var _tag: PackedByteArray = PackedByteArray()

# ---- removal -------------------------------------------------------------------------------

## The words a refused or removed player reads: what happened, for how long, and how to appeal
static func refusal_text(reason: int, scope: int = NetProtocol.SCOPE_NOW) -> String:
	match reason:
		NetProtocol.REFUSED_FULL:
			return "The server is full"
		NetProtocol.REFUSED_VERSION:
			return "This game and the server are different versions"
		NetProtocol.REFUSED_BUSY:
			return "Too many joins from here: try again in a minute"
		NetProtocol.REFUSED_REMOVED, NetProtocol.REFUSED_CHEATING, NetProtocol.REFUSED_GRIEFING:
			var what: String = {NetProtocol.REFUSED_REMOVED: "You were removed from this game by the person who runs it.",
				NetProtocol.REFUSED_CHEATING: "You were removed from this game for cheating.",
				NetProtocol.REFUSED_GRIEFING: "You were removed from this game for spoiling it for others on purpose."}[reason]
			var how_long: String = {NetProtocol.SCOPE_NOW: "You can join again.",
				NetProtocol.SCOPE_MATCH: "You can join again when the next match starts.",
				NetProtocol.SCOPE_ROOM: "You cannot come back to this game room."}.get(scope, "You can join again.")
			return "%s %s %s" % [what, how_long, APPEAL]
		InputPool.REFUSED_POOL: # feature rooms: the scope byte names the room's pool (D21)
			return InputPool.refusal_text(scope)
	return "This game and the server are different versions" # an unknown reason: a newer server

## The lost panel holds a sentence or three: wrap them and keep the panel centred (NetHud shows one line by default)
static func fit_notice(hud: NetHud) -> void:
	if hud == null or hud.lost_label.text.length() < 40:
		return
	hud.lost_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hud.lost_label.custom_minimum_size = Vector2(440.0, 0.0)
	hud.lost_label.add_theme_font_size_override("font_size", 19)
	hud.lost_panel.position = Vector2(-240.0, -130.0)

# ---- the session tag --------------------------------------------------------------------------

## 8 random bytes made once per play session and kept in memory only: the server's way to hold a ban for a match or a
## room without an address, an account or anything stored on the device. A reload of the page is a new session.
static func guest_tag() -> PackedByteArray:
	if _tag.is_empty():
		_tag = Crypto.new().generate_random_bytes(8)
	return _tag

# ---- reports -----------------------------------------------------------------------------------

## Sends a report to the server; false (and nothing sent) offline or with no seat
static func send_report(client: NetClient, target_seat: int, reason: int) -> bool:
	if client == null or not is_instance_valid(client) or client.seat < 0 or not REASON_KEYS.has(reason):
		return false
	client.transport.send(NetTransport.SERVER_PEER, NetProtocol.report(target_seat, reason))
	return true

## The server's answer to a report (NetClient hands it here)
static func on_ack(ack: Dictionary) -> void:
	if ack_listener.is_valid():
		ack_listener.call(int(ack.target), int(ack.status))

# ---- mute --------------------------------------------------------------------------------------

static func mute(player_name: String) -> void:
	if player_name != "" and player_name != PlayerNames.own_name:
		muted[player_name] = true

static func unmute(player_name: String) -> void:
	muted.erase(player_name)

static func is_muted(player_name: String) -> bool:
	return muted.has(player_name)

## The name to draw for a player on this screen
static func shown_name(player_name: String) -> String:
	return MUTED_NAME if muted.has(player_name) else StreamerMode.shown(player_name) # feature rooms5: streamer mode (S5)

## THE QUICK-CHAT HOOK: call before showing a message or a ping from `sender_name`; false = hide it
static func allows_message(sender_name: String) -> bool:
	if muted.has(sender_name):
		hidden_messages += 1
		return false
	return true

## The same for a unit of the match (its true name is in the roster meta NetClient sets)
static func allows_from(unit: Node) -> bool:
	return allows_message(true_name(unit))

## A unit's name as the server gave it (a muted unit's character_name reads MUTED_NAME)
static func true_name(unit: Node) -> String:
	if unit == null or not is_instance_valid(unit):
		return ""
	var row = unit.get_meta(&"roster", {})
	return str(row.get("name", unit.get("character_name"))) if row is Dictionary else str(unit.get("character_name"))
