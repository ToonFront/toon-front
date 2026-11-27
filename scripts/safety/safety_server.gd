class_name SafetyServer
extends Node
# The match server's safety tools (GAME_DESIGN 13.1), a child of NetServer:
#   - names: every player gets a generated name (PlayerNames) at HELLO; the text a client sends is dropped. A test run
#     (report=<path>) keeps it in that report file only, to tell its test clients apart: never in the console, a
#     unit's name, the roster or any packet.
#   - reports: one structured console line per accepted report (Railway keeps the console):
#         [net server] report {"match_id":3,"reporter_seat":2,"target_seat":7,"reason":"cheating","tick":12345}
#     At most REPORTS_PER_MINUTE a reporter, one per target and reason a match; the reporter gets a REPORT_ACK.
#   - removals: remove(seat, reason, scope) sends REFUSED with the reason and scope (the client shows them in plain
#     words, scripts/safety/moderation.gd), gives the body back to its bot and closes the socket a moment later. A
#     scope of a match or the room keeps a ban on the client's session tag (8 random bytes, memory only). No address,
#     no name and nothing else about the player is kept. Each removal is a console line too (the statement of reasons).
#   - the operator's hand: admin=<file> on the server's command line; each new line of that file is an order,
#         kick <seat> <cheating|griefing|other> [now|match|room]
#     (read once a second; nothing is ever automatic: machines may rank, people decide).

const REPORTS_PER_MINUTE: int = 3
const CLOSE_AFTER_TICKS: int = 30 # the socket closes this much after REFUSED, so the reason reaches the client first
const ADMIN_POLL_MS: float = 1000.0
const CAUSES := {"cheating": NetProtocol.REFUSED_CHEATING, "griefing": NetProtocol.REFUSED_GRIEFING, "other": NetProtocol.REFUSED_REMOVED}
const SCOPES := {"now": NetProtocol.SCOPE_NOW, "match": NetProtocol.SCOPE_MATCH, "room": NetProtocol.SCOPE_ROOM}

var server: NetServer = null
var rng := RandomNumberGenerator.new() # its own: the server's match keeps the global generator's sequence
var admin_path: String = ""
## peer -> the client's own text (a test run's report file only)
var labels: Dictionary = {}
## peer -> its session tag (hex)
var tags: Dictionary = {}
## session tag (hex) -> {reason, scope, match_id}: the only thing a ban keeps
var bans: Dictionary = {}
var _report_times: Dictionary = {} # reporter key -> [ms of each report in the last minute]
var _reported: Dictionary = {} # "reporter|match|target|reason" -> true
var _closing: Dictionary = {} # peer -> the tick its socket closes at
var _admin_offset: int = 0
var _admin_next_ms: float = 0.0

static func attach(net: NetServer) -> SafetyServer:
	var safety := SafetyServer.new()
	safety.name = "Safety"
	safety.server = net
	safety.rng.randomize()
	safety.admin_path = str(net.options.get("admin", ""))
	net.transport.peer_left.connect(safety._forget)
	net.add_child(safety)
	return safety

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS

# ---- names -------------------------------------------------------------------------------------

## The name the server gives a client at HELLO. `label` is the client's own text: kept only when it is a callsign
## PlayerNames can make (feature party, D5: the player picked 1 of 3 generated names) and nobody in the room wears it;
## any other text is dropped (kept only for a test run's report file). A client keeps its name for as long as it
## stays connected, match after match.
func name_for(c: NetServer.Client, label: String) -> String:
	if label != "" and server.report_path != "":
		labels[c.peer] = label
	if PlayerNames.is_generated(c.player_name):
		return c.player_name
	var taken: Array = server.clients.values().map(func(other: NetServer.Client) -> String: return other.player_name)
	if PlayerNames.is_generated(label) and not taken.has(label):
		return label
	return PlayerNames.make(rng, taken)

## A test run's report rows name a test client by its own text ("name") next to the name it was given
func label_row(row: Dictionary) -> void:
	if row.get("event") == "seated" and labels.has(row.get("peer")):
		row["given_name"] = row.get("name", "")
		row["name"] = labels[row.peer]
	elif row.get("event") == "stats" and row.get("peers") is Dictionary:
		for key: String in row.peers:
			if labels.has(int(key)):
				row.peers[key]["given_name"] = row.peers[key].get("name", "")
				row.peers[key]["name"] = labels[int(key)]

# ---- reports -----------------------------------------------------------------------------------

func on_report(c: NetServer.Client, report: Dictionary) -> void:
	var target: int = report.target
	var reason: int = report.reason
	var status := NetProtocol.ACK_RECEIVED
	var key := _reporter_key(c)
	var now := NetTransport.now_ms()
	var times: Array = _report_times.get(key, []).filter(func(ms: float) -> bool: return now - ms < 60000.0)
	var once := "%s|%d|%d|%d" % [key, server.match_id, target, reason]
	if c.seat < 0 or target == c.seat or not Moderation.REASON_KEYS.has(reason) or _client_at(target) == null:
		status = NetProtocol.ACK_INVALID
	elif times.size() >= REPORTS_PER_MINUTE:
		status = NetProtocol.ACK_LIMITED
	elif _reported.has(once):
		status = NetProtocol.ACK_ALREADY
	else:
		times.append(now)
		_reported[once] = true
		_log("report", {"match_id": server.match_id, "reporter_seat": c.seat, "target_seat": target, "reason": Moderation.REASON_KEYS[reason], "tick": server.tick})
	_report_times[key] = times
	server.transport.send(c.peer, NetProtocol.report_ack(target, status))

# ---- removals and bans -----------------------------------------------------------------------------

## Removes the player in `seat` with a reason (NetProtocol.REFUSED_*) for a scope (NetProtocol.SCOPE_*). False when
## no player sits there.
func remove(seat: int, reason: int, scope: int) -> bool:
	var c := _client_at(seat)
	if c == null:
		return false
	var tag: String = tags.get(c.peer, "")
	if scope != NetProtocol.SCOPE_NOW and tag != "":
		bans[tag] = {"reason": reason, "scope": scope, "match_id": server.match_id}
	_log("removed", {"match_id": server.match_id, "seat": seat, "reason": _cause_key(reason), "scope": SCOPES.find_key(scope),
		"held": scope == NetProtocol.SCOPE_NOW or tag != "", "tick": server.tick})
	_send_off(c, reason, scope)
	return true

## At HELLO (or when the tag comes after it): a banned session is refused with the ban's reason. True when refused.
func refuse_if_banned(c: NetServer.Client) -> bool:
	var tag: String = tags.get(c.peer, "")
	if tag == "" or not bans.has(tag):
		return false
	var ban: Dictionary = bans[tag]
	if ban.scope == NetProtocol.SCOPE_MATCH and ban.match_id != server.match_id:
		bans.erase(tag) # that match is over: the ban with it
		return false
	_log("refused", {"match_id": server.match_id, "reason": _cause_key(ban.reason), "scope": SCOPES.find_key(ban.scope), "tick": server.tick})
	_send_off(c, ban.reason, ban.scope)
	return true

func on_guest_tag(c: NetServer.Client, tag: PackedByteArray) -> void:
	if tag.size() != 8:
		return
	tags[c.peer] = tag.hex_encode()
	if c.seat >= 0:
		refuse_if_banned(c) # the tag came after HELLO (a jittery test line): the ban still holds

func _send_off(c: NetServer.Client, reason: int, scope: int) -> void:
	server.transport.send(c.peer, NetProtocol.removed(reason, scope))
	server._drop(c.peer) # the body goes back to its bot now; the client's packets are ignored from here
	_closing[c.peer] = server.tick + CLOSE_AFTER_TICKS

# ---- every tick --------------------------------------------------------------------------------

func _physics_process(_delta: float) -> void:
	for peer: int in _closing.keys():
		if server.tick >= _closing[peer]:
			_closing.erase(peer)
			server.transport.kick(peer)
	if admin_path != "" and NetTransport.now_ms() >= _admin_next_ms:
		_admin_next_ms = NetTransport.now_ms() + ADMIN_POLL_MS
		_read_admin()

# New whole lines of the admin file since the last read
func _read_admin() -> void:
	var f := FileAccess.open(admin_path, FileAccess.READ)
	if f == null:
		return
	if f.get_length() < _admin_offset:
		_admin_offset = 0 # the file was emptied: read it from the start
	f.seek(_admin_offset)
	var text := f.get_buffer(f.get_length() - _admin_offset).get_string_from_utf8()
	var done := text.rfind("\n")
	if done < 0:
		return
	_admin_offset += text.substr(0, done + 1).to_utf8_buffer().size()
	for line in text.substr(0, done).split("\n", false):
		admin(line.strip_edges())

## One operator order: kick <seat> <cheating|griefing|other> [now|match|room]
func admin(line: String) -> bool:
	var words := line.split(" ", false)
	if words.size() >= 3 and words[0] == "kick" and words[1].is_valid_int() and CAUSES.has(words[2]) and (words.size() < 4 or SCOPES.has(words[3])):
		if remove(words[1].to_int(), CAUSES[words[2]], SCOPES[words[3]] if words.size() >= 4 else NetProtocol.SCOPE_NOW):
			return true
		_log("admin", {"ignored": "no player in seat %s" % words[1]})
		return false
	if line != "":
		_log("admin", {"ignored": "not understood (kick <seat> <cheating|griefing|other> [now|match|room])"})
	return false

# ---- helpers -----------------------------------------------------------------------------------

func _client_at(seat: int) -> NetServer.Client:
	for c: NetServer.Client in server.clients.values():
		if c.seat == seat and seat >= 0:
			return c
	return null

func _reporter_key(c: NetServer.Client) -> String:
	return tags.get(c.peer, "peer%d" % c.peer)

func _cause_key(reason: int) -> String:
	var key = CAUSES.find_key(reason)
	return str(key) if key != null else str(reason)

func _forget(peer: int) -> void:
	labels.erase(peer)
	tags.erase(peer)
	_closing.erase(peer)

## One console line: "[net server] <kind> <json>"
func _log(kind: String, fields: Dictionary) -> void:
	print_rich("[net server] %s %s" % [kind, JSON.stringify(fields, "", false)]) # keys in the order given
	server._report({"event": "safety_" + kind, "fields": fields})
