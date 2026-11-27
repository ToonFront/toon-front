extends "res://tests/lib/net_case.gd"
# The safety basics of M0.5 (GAME_DESIGN 13.1; scripts/safety/):
#   names    every name the generator can make, read one by one: through its own filter and a second check here
#            (hate and sexual numbers, bad runs of letters across the two words, pairs that read badly, no brand or
#            person); the offline player's name is generated too, and making one leaves the seeded match alone.
#   screen   in this process: mute hides a name (scoreboard, kill feed, killcam) and the quick-chat hook; the
#            scoreboard's right-click and the killcam's Report button; offline a report sends nothing and says why.
#   wire     a real server, a real client that asks for a free-text name, and raw clients in this process: the
#            text never reaches another client or the server's console; a report is one well-formed console line
#            and the rate limit holds; a removal shows its reason on the client; bans hold per match and per room.
#   web      the footer pages (final since gate L: no draft mark or TODO, the memo's text changes 1-13, no compliance claim,
#            AI-AG named as D13 says) and the footer's links resolve in a built shell.
# Written to load on a tree without scripts/safety/: there each missing rule is a FAIL line, not a crash.

const NAMES := "res://scripts/safety/player_names.gd"
const MODERATION := "res://scripts/safety/moderation.gd"
## What a child might type after name= in the join link: it must never reach another screen
const LABEL := "xXRealKidName2014Xx"
const PORTS := Vector2i(9270, 9279)
## A second opinion on the names, kept apart from the generator's own lists: a change there cannot silence it
const BAD_LETTERS := ["anal", "anus", "arse", "ass", "bitch", "bum", "boob", "butt", "chink", "cock", "coon", "crap", "cum",
	"cunt", "dick", "dildo", "drug", "dyke", "fag", "fuck", "gook", "hitler", "hoe", "homo", "horny", "jizz", "kike", "kill",
	"kkk", "lsd", "milf", "nazi", "nig", "nude", "orgy", "paki", "penis", "piss", "poo", "porn", "puss", "rape", "retard",
	"sex", "shit", "slut", "spic", "suck", "tit", "tranny", "turd", "twat", "vagina", "wank", "weed", "whore", "xxx"]
const BAD_NUMBERS := ["13", "14", "18", "23", "28", "33", "43", "69", "83", "88", "109", "311", "420", "666", "1312", "1488", "2316"]
## Pairs that read as sexual or as a taunt when joined: the generator must never make them
const BAD_PAIRS := [["Tiny", "Noodle"], ["Wiggly", "Noodle"], ["Wobbly", "Noodle"], ["Bouncy", "Dumpling"], ["Tiny", "Shrimp"],
	["Spotty", "Dumpling"], ["Wobbly", "Pudding"], ["Hasty", "Pudding"]]
## Brands, people, characters and games a word of the lists must not be
const NOT_A_WORD := ["Amazon", "Apple", "Barbie", "Biden", "Bluey", "Coke", "Disney", "Doritos", "Dove", "Elsa", "Fanta", "Ferrari",
	"Fortnite", "Garfield", "Google", "Haribo", "Hitler", "Jaguar", "Jeep", "Kermit", "Kinder", "Kraken", "Lego", "Luigi", "Lynx",
	"Mario", "Marlin", "Mars", "Minecraft", "Monster", "Mouse", "Musk", "Newt", "Nike", "Oreo", "Penguin", "Peppa", "Pepsi",
	"Pikachu", "Puma", "Roblox", "Seal", "Shell", "Shrek", "Skittles", "Snoopy", "Sonic", "Sprite", "Stalin", "Swift", "Taylor",
	"Tesla", "Toad", "Trump", "Twix"]

var N: GDScript = null # PlayerNames, when this tree has it
var M: GDScript = null # Moderation
var P: Dictionary = {} # NetProtocol's constants
var NP: GDScript = null # NetProtocol itself, for the functions this tree may not have

func run() -> void:
	timeout_sec = 330.0
	N = load(NAMES) if ResourceLoader.exists(NAMES) else null
	M = load(MODERATION) if ResourceLoader.exists(MODERATION) else null
	NP = load("res://scripts/net/net_protocol.gd") as GDScript
	P = NP.get_script_constant_map()
	var only: String = arg("only", "") # names, screen, wire or web: one part alone (by hand)
	if only in ["", "names"]:
		_names()
		await _offline_name()
	if only in ["", "names", "screen"]:
		_protocol_and_texts()
	if only in ["", "screen"]:
		await _screen()
	if only in ["", "wire"]:
		await _wire()
	if only in ["", "web"]:
		_web()

# ---- names ---------------------------------------------------------------------------------------

func _names() -> void:
	if not check("names: the generator exists (scripts/safety/player_names.gd)", N != null):
		return
	var all: PackedStringArray = N.all_names()
	var makeable := 0
	var wrong: Array = []
	var pair_hits: Array = []
	var t0 := Time.get_ticks_msec()
	for name in all:
		if not N.is_clean(name):
			continue
		makeable += 1
		var why := _second_opinion(name)
		if why != "" and wrong.size() < 12:
			wrong.append("%s (%s)" % [name, why])
		elif why != "":
			wrong.append("...")
		for pair: Array in BAD_PAIRS:
			if name.begins_with("%s %s " % [pair[0], pair[1]]):
				pair_hits.append(name)
	metric("names_possible", all.size())
	metric("names_makeable", makeable)
	metric("names_read_ms", Time.get_ticks_msec() - t0)
	check("names: all %d names the generator can make were read; %d pass its filter, and every one of them passes a second check (ASCII, at most 24 characters, no bad run of letters even across the two words, no hate or sexual number)" % [all.size(), makeable],
		all.size() == N.ADJECTIVES.size() * N.NOUNS.size() * 90 + 901 and makeable > 0 and wrong.is_empty(), str(wrong.slice(0, 12)))
	check("names: no pair that reads as sexual or as a taunt when joined can be made (%d pairs listed)" % BAD_PAIRS.size(), pair_hits.is_empty(), str(pair_hits.slice(0, 6)))
	var words: Array = N.ADJECTIVES + N.NOUNS
	var named: Array = words.filter(func(w: String) -> bool: return NOT_A_WORD.any(func(b: String) -> bool: return b.to_lower() == w.to_lower()))
	check("names: no word of the lists is a brand, a person, a character or a game (%d words)" % words.size(), named.is_empty(), str(named))
	var lost := 1.0 - float(makeable) / maxf(1.0, all.size())
	metric("names_filtered_share", lost)
	check("names: the filter keeps the lists healthy (it drops %.1f %% of the possible names, under 20 %%)" % (lost * 100.0), lost < 0.2)
	var planted := {"Happy Otter 88": false, "Happy Otter 69": false, "Happy Otter 14": false, "Trooper 420": false, "Trooper 666": false,
		"Trooper 1312": false, "Happy Otter 1488": false, "Happy Otter 14 88": false, "Cosy Nazi 42": false, "Bold Assassin 42": false,
		"Tiny Noodle 42": false, "Hаppy Otter 42": false, "Happy Otter 42 and a long tail": false, "Happy Otter 42": true}
	var misread: Array = planted.keys().filter(func(k: String) -> bool: return N.is_clean(k) != planted[k])
	check("names: the filter itself: 88, 69, 14, 420, 666, 1312, 1488 (also as 14 and 88 side by side), a hate word, a word inside a word, a listed pair, a look-alike letter and a long name are refused; a plain name passes",
		misread.is_empty(), str(misread))
	var rng := RandomNumberGenerator.new()
	rng.seed = 2026
	var odd: Array = []
	for i in 20000:
		var made: String = N.make(rng)
		if not N.is_generated(made) and odd.size() < 5:
			odd.append(made)
	check("names: 20,000 draws all have the form \"Adjective Noun NN\" and pass the filter", odd.is_empty(), str(odd))
	var room: Array = []
	for i in 10:
		room.append(N.make(rng, room))
	check("names: ten players in one room get ten different names", room.size() == 10 and room.all(func(n: String) -> bool: return room.count(n) == 1), str(room))
	check("names: a bot's name is never taken for a generated one, and a generated name carries no tag", not N.is_generated("Dawson") and not N.is_generated("Pat")
		and not str(N.make(rng)).contains("[") and not str(N.make(rng)).to_upper().contains("BOT"))

func _second_opinion(name: String) -> String:
	if name.length() > 24:
		return "longer than 24"
	var letters := ""
	var digits := ""
	for ch in name:
		var code := ch.unicode_at(0)
		if code >= 48 and code <= 57:
			digits += ch
		elif (code >= 65 and code <= 90) or (code >= 97 and code <= 122):
			letters += ch.to_lower()
		elif ch != " ":
			return "not plain ASCII"
	for bad in BAD_LETTERS:
		if letters.contains(bad):
			return "letters " + bad
	for bad in BAD_NUMBERS:
		if digits.contains(bad):
			return "number " + bad
	return ""

func _offline_name() -> void:
	await boot(5)
	var p := player()
	var first := p.character_name if p else ""
	check("offline: the player's name is a generated one too, not \"Player\" (%s)" % first, N != null and p != null and N.is_generated(first))
	await unboot()
	await boot(6)
	check("offline: the name stays the same for the whole session (a new match keeps it)", player() != null and player().character_name == first)
	await unboot()
	seed(77)
	var before := randi()
	seed(77)
	if N:
		N.make(RandomNumberGenerator.new())
	check("offline: making a name leaves the seeded match's random numbers alone", randi() == before)

# ---- the packets and the words a player reads --------------------------------------------------------

func _protocol_and_texts() -> void:
	var ids := ["REPORT", "REPORT_ACK", "GUEST_TAG", "REPORT_CHEATING", "REPORT_NAME", "REPORT_GRIEFING", "REPORT_OTHER",
		"REFUSED_REMOVED", "REFUSED_CHEATING", "REFUSED_GRIEFING"]
	var outside: Array = ids.filter(func(k: String) -> bool: return not P.has(k) or int(P[k]) < 20 or int(P[k]) > 29)
	check("protocol: the safety packets and reasons exist and sit in the reserved ids 20-29; the protocol version is 3 (release 2026-11-25)",
		outside.is_empty() and P.get("VERSION") == 3, str(outside))
	if not outside.is_empty():
		return
	var rep: Dictionary = NP.call("read_report", _after_type(NP.call("report", 7, P.REPORT_GRIEFING)))
	var ack: Dictionary = NP.call("read_report_ack", _after_type(NP.call("report_ack", 7, P.ACK_LIMITED)))
	var tag := PackedByteArray([1, 2, 3, 4, 5, 6, 7, 8])
	var back: PackedByteArray = NP.call("read_guest_tag", _after_type(NP.call("guest_tag", tag)))
	var off: PackedByteArray = NP.call("removed", P.REFUSED_CHEATING, P.SCOPE_MATCH)
	check("protocol: a report is 3 bytes (type, seat, reason) and carries no text; the answer, the session tag and a removal read back",
		NP.call("report", 7, P.REPORT_GRIEFING).size() == 3 and rep.target == 7 and rep.reason == P.REPORT_GRIEFING and ack.status == P.ACK_LIMITED
		and back == tag and off == PackedByteArray([P.REFUSED, P.REFUSED_CHEATING, P.SCOPE_MATCH]))
	if not check("texts: the moderation words exist (scripts/safety/moderation.gd)", M != null):
		return
	var cases := [[P.REFUSED_CHEATING, P.SCOPE_MATCH, "cheating", "next match starts"], [P.REFUSED_GRIEFING, P.SCOPE_ROOM, "spoiling", "cannot come back"],
		[P.REFUSED_REMOVED, P.SCOPE_NOW, "removed", "join again"]]
	var bad: Array = []
	for c: Array in cases:
		var text: String = M.refusal_text(c[0], c[1])
		if not (text.contains(c[2]) and text.contains(c[3]) and text.contains("How to report")):
			bad.append(text)
	check("texts: a removal says why, for how long, and how to appeal, in plain words", bad.is_empty(), str(bad))
	check("texts: the old refusals read as before (full, versions), and an unknown reason too",
		M.refusal_text(P.REFUSED_FULL) == "The server is full" and M.refusal_text(P.REFUSED_VERSION) == "This game and the server are different versions"
		and M.refusal_text(250) == "This game and the server are different versions")
	check("texts: four report reasons, the design's categories (cheating, name, griefing, other), and no free text",
		M.REPORT_REASONS.size() == 4 and M.REASON_KEYS.values() == ["cheating", "name", "griefing", "other"])

func _after_type(bytes: PackedByteArray) -> StreamPeerBuffer:
	var buf := NetProtocol.reader(bytes)
	buf.get_u8()
	return buf

# ---- on this screen: mute, the menu, the killcam, offline -----------------------------------------------

func _screen() -> void:
	await boot(11)
	await freeze_ai() # nobody falls by chance: the one death here is the one the test makes
	var menu := main_node.get_node_or_null("SafetyMenu")
	var hud := main_node.get_node("HUD") as HUD
	if not check("screen: the match carries the safety menu", menu != null and M != null):
		await unboot()
		return
	# the scoreboard's way in: hold Tab, right-click
	Input.action_press("scoreboard")
	await frames(3)
	check("screen: with the scoreboard open a hint says how to report", menu.hint.visible and menu.hint.text.contains("report"))
	var right := InputEventMouseButton.new()
	right.button_index = MOUSE_BUTTON_RIGHT
	right.pressed = true
	right.position = Vector2(640, 360)
	root.push_input(right)
	await frames(2)
	Input.action_release("scoreboard")
	await frames(2)
	check("screen: a right-click on the scoreboard opens the players list; offline it lists nobody and says why",
		menu.panel.visible and menu.rows.get_child_count() == 0 and menu.note.text == M.OFFLINE_NOTE, menu.note.text)
	menu.close()
	# a stand-in for an online player: a red bot wearing a roster row
	var reds := team_units(BaseCharacter.Team.RED)
	var other: BaseCharacter = reds[0]
	var other_name := "Brave Otter 42"
	other.set_meta(&"roster", {"id": 7, "team": 1, "human": true, "name": other_name})
	other.character_name = other_name
	check("screen: the list holds each other human player and never a bot or yourself", menu.players() == [other])
	check("screen: offline a report sends nothing and says so", not menu.report(other, P.get("REPORT_CHEATING", 20)) and menu.note.text == M.OFFLINE_NOTE)
	menu.close()
	menu.toggle_mute(other)
	await frames(1)
	var names: Array = hud.scoreboard.rows(BaseCharacter.Team.RED).map(func(r: Dictionary) -> String: return r["name"])
	hud.kill_feed.add_kill(reds[1], other, false)
	check("screen: mute hides the name on this screen: the scoreboard and a new kill feed row read \"Muted player\"",
		names.has(M.MUTED_NAME) and not names.has(other_name) and hud.kill_feed.entries[0]["killer"] == M.MUTED_NAME, str(names))
	check("screen: the quick-chat hook hides a muted player's messages and lets the others' through",
		not M.allows_message(other_name) and not M.allows_from(other) and M.allows_message("Jolly Heron 31") and M.hidden_messages >= 2)
	menu.toggle_mute(other)
	check("screen: unmute brings the name and the messages back", other.character_name == other_name and M.allows_message(other_name))
	# the killcam's way in: a human knocks the player out
	var killcam := main_node.get_node("Killcam") as Killcam
	await sim_seconds(5.0) # the replay ring needs the seconds before the kill
	player().health_component.take_damage(1000.0, false, other)
	for i in 120:
		await physics_frame
		await process_frame
		if killcam.active and menu.killcam_bar.visible:
			break
	await frames(2) # the buttons are laid out
	if check("screen: in the killcam a human killer gets \"Report\" and \"Mute\" buttons", killcam.active and menu.killcam_bar.visible
		and menu.killcam_report.text == "Report " + other_name, menu.killcam_report.text):
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = true
		click.position = menu.killcam_report.get_global_rect().get_center()
		root.push_input(click)
		var release := click.duplicate()
		release.pressed = false
		root.push_input(release)
		await frames(2)
		check("screen: a click on Report opens the reasons and does not skip the killcam", killcam.active and menu.panel.visible and menu.title.text.contains(other_name)
			and menu.rows.get_child_count() == 5, menu.title.text)
		var away := click.duplicate()
		away.position = Vector2(20, 20)
		root.push_input(away)
		await frames(2)
		check("screen: a click anywhere else still skips the killcam", not killcam.active)
	menu.close()
	await unboot()

# ---- on the wire: a real server and client, raw clients in this process -------------------------------------

## A bare client: it says HELLO (and the session tag first when one is given), pings, keeps every packet it gets
class Raw extends RefCounted:
	var t := NetTransport.new()
	var packets: Array = []
	var seat: int = -1
	var refused: PackedByteArray = PackedByteArray()
	var roster: Array = []
	var acks: Array = []
	var _pinged: float = 0.0

	func open(port: int, label: String, tag: PackedByteArray, tag_type: int) -> void:
		t.use_webrtc = false
		t.connect_to("ws://127.0.0.1:%d" % port)
		var until := Time.get_ticks_msec() + 8000
		while t.state() != NetTransport.State.CONNECTED and Time.get_ticks_msec() < until:
			t.poll()
			OS.delay_msec(5)
		if not tag.is_empty():
			var bytes := PackedByteArray([tag_type])
			bytes.append_array(tag)
			t.send(NetTransport.SERVER_PEER, bytes)
		t.send(NetTransport.SERVER_PEER, NetProtocol.hello(label))

	func pump(ack_type: int) -> void:
		t.poll()
		for packet in t.receive():
			var bytes: PackedByteArray = packet[1]
			packets.append(bytes)
			var buf := NetProtocol.reader(bytes)
			var kind := buf.get_u8()
			if kind == NetProtocol.WELCOME:
				seat = NetProtocol.read_welcome(buf).seat
			elif kind == NetProtocol.ROSTER:
				roster = NetProtocol.read_roster(buf).rows
			elif kind == NetProtocol.REFUSED:
				refused = bytes
			elif kind == ack_type:
				acks.append(bytes[2] if bytes.size() > 2 else -1)
		if NetTransport.now_ms() - _pinged > 400.0 and t.state() == NetTransport.State.CONNECTED:
			_pinged = NetTransport.now_ms()
			t.send(NetTransport.SERVER_PEER, NetProtocol.ping(int(_pinged) & 0x7FFFFFFF))
		t.poll_out()

	func close() -> void:
		t.close()

var _raws: Array = []

func _raw(port: int, label: String, tag: PackedByteArray = PackedByteArray()) -> Raw:
	var r := Raw.new()
	r.open(port, label, tag, int(P.get("GUEST_TAG", 22)))
	_raws.append(r)
	return r

## Pumps every raw client for `seconds`, or until `done` holds
func _pump(seconds: float, done: Callable = Callable()) -> void:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		for r: Raw in _raws:
			r.pump(int(P.get("REPORT_ACK", 21)))
		if done.is_valid() and done.call():
			return
		await wall_wait(0.03)

func _wire() -> void:
	net_setup("safety")
	var port := free_port(Ports.at(PORTS.x), Ports.at(PORTS.y))
	if not check("wire: a free port in %d-%d" % [PORTS.x, PORTS.y], port > 0):
		return
	var admin := work_dir.path_join("admin.txt")
	FileAccess.open(admin, FileAccess.WRITE).close()
	var server := start_server(port, ["admin=" + admin, "match_seconds=70", "bots=idle", "immortal=1", "rotate=0"])
	var up := await wait_for(server, func(r: Dictionary) -> bool: return r.get("event") == "listening", 60.0)
	if not check("wire: the server listens", not up.is_empty()):
		return
	var kid := start_client(port, ["name=" + LABEL, "team=blue"], "kid")
	var seated := await wait_for(server, func(r: Dictionary) -> bool: return r.get("event") == "seated" and r.get("name") == LABEL, 60.0)
	if not check("wire: the client that asked for a free-text name is seated", not seated.is_empty()):
		return
	var kid_seat: int = seated.seat
	var watcher := _raw(port, "Watcher", PackedByteArray([9, 9, 9, 9, 9, 9, 9, 9]))
	await _pump(20.0, func() -> bool: return watcher.seat >= 0 and watcher.roster.any(func(row: Dictionary) -> bool: return row.id == kid_seat and row.human))
	await _pump(2.5) # a periodic roster too
	var label_bytes := LABEL.to_utf8_buffer()
	var leaks := watcher.packets.filter(func(b: PackedByteArray) -> bool: return _contains(b, label_bytes))
	var kid_row: Dictionary = {}
	for row: Dictionary in watcher.roster:
		if row.id == kid_seat:
			kid_row = row
	check("wire: the free text never reaches another client: none of the %d packets the other player got holds it" % watcher.packets.size(),
		watcher.packets.size() > 5 and leaks.is_empty(), "%d packets carry it" % leaks.size())
	check("wire: the other player sees a generated name in that seat (%s)" % kid_row.get("name", "?"), N != null and N.is_generated(str(kid_row.get("name", ""))))
	var humans: Array = watcher.roster.filter(func(row: Dictionary) -> bool: return row.human)
	check("wire: every human in the roster has a generated name; the bots keep theirs", humans.size() == 2 and N != null
		and humans.all(func(row: Dictionary) -> bool: return N.is_generated(row.name)) and watcher.roster.filter(func(row: Dictionary) -> bool: return not row.human).all(func(row: Dictionary) -> bool: return not N.is_generated(row.name)))
	# reports: the watcher reports the kid
	var reasons := [int(P.get("REPORT_CHEATING", 20)), int(P.get("REPORT_CHEATING", 20)), int(P.get("REPORT_NAME", 21)), int(P.get("REPORT_GRIEFING", 22)),
		int(P.get("REPORT_OTHER", 23))]
	for reason in reasons:
		watcher.t.send(NetTransport.SERVER_PEER, PackedByteArray([int(P.get("REPORT", 20)), kid_seat, reason]))
	var bot_seat: int = range(10).filter(func(i: int) -> bool: return i != kid_seat and i != watcher.seat)[0]
	watcher.t.send(NetTransport.SERVER_PEER, PackedByteArray([int(P.get("REPORT", 20)), bot_seat, reasons[0]]))
	watcher.t.send(NetTransport.SERVER_PEER, PackedByteArray([int(P.get("REPORT", 20)), watcher.seat, reasons[0]]))
	await _pump(6.0, func() -> bool: return watcher.acks.size() >= 7)
	await wall_wait(0.5)
	var lines := _console(server, "report ")
	var parsed: Array = lines.map(func(l: String) -> Variant: return JSON.parse_string(l.substr(l.find("{"))))
	var keys_ok: bool = parsed.all(func(d: Variant) -> bool: return d is Dictionary and d.keys() == ["match_id", "reporter_seat", "target_seat", "reason", "tick"])
	check("wire: the reports give exactly three console lines (the rest are refused): one per accepted report", lines.size() == 3, str(lines))
	check("wire: each line is well formed: match id, reporter seat, target seat, reason, tick, and nothing else (no name, no address)",
		lines.size() == 3 and keys_ok and parsed.all(func(d: Dictionary) -> bool: return int(d.reporter_seat) == watcher.seat and int(d.target_seat) == kid_seat and int(d.match_id) >= 1 and int(d.tick) > 0)
		and parsed.map(func(d: Dictionary) -> String: return d.reason) == ["cheating", "name", "griefing"], str(parsed))
	var want_acks := [P.get("ACK_RECEIVED", 0), P.get("ACK_ALREADY", 2), P.get("ACK_RECEIVED", 0), P.get("ACK_RECEIVED", 0), P.get("ACK_LIMITED", 1),
		P.get("ACK_INVALID", 3), P.get("ACK_INVALID", 3)]
	check("wire: the rate limit holds: a repeat is refused, the fourth report in a minute is refused, a bot or oneself cannot be reported (the answers %s)" % str(watcher.acks),
		watcher.acks == want_acks, "want %s" % str(want_acks))
	# a removal with its reason
	_admin(admin, "kick %d cheating match" % kid_seat)
	await _pump(15.0, func() -> bool: return not events(kid, "refused").is_empty())
	var refused: Dictionary = events(kid, "refused").back() if not events(kid, "refused").is_empty() else {}
	check("wire: the removed client shows the reason on its screen (%s)" % str(refused.get("shown", "")),
		str(refused.get("shown", "")).contains("cheating") and str(refused.get("shown", "")).contains("next match") and refused.get("shown") == refused.get("text"))
	var removed := _console(server, "removed ")
	check("wire: the removal is one console line with its reason and scope (a statement of reasons)", removed.size() == 1 and removed[0].contains("\"reason\":\"cheating\"")
		and removed[0].contains("\"scope\":\"match\""), str(removed))
	await _pump(3.0, func() -> bool: return watcher.roster.any(func(row: Dictionary) -> bool: return row.id == kid_seat and not row.human))
	check("wire: the removed player's body goes back to its bot", watcher.roster.any(func(row: Dictionary) -> bool: return row.id == kid_seat and not row.human))
	# bans: per room and per match, on the session tag
	var tag_room := PackedByteArray([1, 1, 1, 1, 1, 1, 1, 1])
	var tag_match := PackedByteArray([2, 2, 2, 2, 2, 2, 2, 2])
	var a := _raw(port, "A", tag_room)
	var b := _raw(port, "B", tag_match)
	await _pump(10.0, func() -> bool: return a.seat >= 0 and b.seat >= 0)
	_admin(admin, "kick %d griefing room" % a.seat)
	_admin(admin, "kick %d other match" % b.seat)
	_admin(admin, "kick 99 cheating")
	_admin(admin, "please remove everyone")
	await _pump(6.0, func() -> bool: return not a.refused.is_empty() and not b.refused.is_empty())
	check("wire: a room ban and a match ban reach their players with reason and scope",
		a.refused == PackedByteArray([3, P.get("REFUSED_GRIEFING", 22), P.get("SCOPE_ROOM", 2)]) and b.refused == PackedByteArray([3, P.get("REFUSED_REMOVED", 20), P.get("SCOPE_MATCH", 1)]),
		"%s %s" % [a.refused, b.refused])
	check("wire: an order for an empty seat, and one the server does not understand, change nothing and say so", _console(server, "admin ").size() == 2)
	var a2 := _raw(port, "A again", tag_room)
	var b2 := _raw(port, "B again", tag_match)
	var fresh := _raw(port, "Someone new", PackedByteArray([3, 3, 3, 3, 3, 3, 3, 3]))
	await _pump(10.0, func() -> bool: return not a2.refused.is_empty() and not b2.refused.is_empty() and fresh.seat >= 0)
	check("wire: back in the same match, both banned sessions are refused with their reason; a new session gets in",
		a2.refused.size() == 3 and a2.seat < 0 and b2.refused.size() == 3 and b2.refused[2] == P.get("SCOPE_MATCH", 1) and b2.seat < 0 and fresh.seat >= 0)
	await _pump(100.0, func() -> bool: return events(server, "match").any(func(r: Dictionary) -> bool: return int(r.get("match_id", 0)) >= 2))
	var next: Dictionary = events(server, "match").back() if not events(server, "match").is_empty() else {}
	await _pump(1.0)
	var a3 := _raw(port, "A later", tag_room)
	var b3 := _raw(port, "B later", tag_match)
	await _pump(10.0, func() -> bool: return not a3.refused.is_empty() and b3.seat >= 0)
	check("wire: in the next match the match ban is over and the room ban holds", not next.is_empty() and a3.refused.size() == 3 and a3.seat < 0 and b3.seat >= 0,
		"match %s, room-banned refused %s, match-banned seat %d" % [next.get("match_id", "?"), a3.refused, b3.seat])
	var log_text := FileAccess.get_file_as_string(server.log)
	check("wire: the free text is nowhere in the server's console, and no client address is in any safety line", not log_text.contains(LABEL)
		and _console(server, "").filter(func(l: String) -> bool: return l.contains("127.0.0.1") and not l.contains("listening")).is_empty())
	for r: Raw in _raws:
		r.close()
	check_logs_clean()

func _admin(path: String, line: String) -> void:
	var f := FileAccess.open(path, FileAccess.READ_WRITE)
	f.seek_end()
	f.store_string(line + "\n")
	f.close()

## The server's console lines "[net server] <kind>...", colour codes taken off
func _console(proc: Dictionary, kind: String) -> Array:
	var out: Array = []
	var escape := RegEx.create_from_string("\u001b\\[[0-9;]*m")
	for line in FileAccess.get_file_as_string(proc.log).split("\n"):
		var plain := escape.sub(line, "", true)
		var at := plain.find("[net server] " + kind)
		if at >= 0:
			out.append(plain.substr(at))
	return out

func _contains(hay: PackedByteArray, needle: PackedByteArray) -> bool:
	for i in hay.size() - needle.size() + 1:
		if hay[i] == needle[0] and hay.slice(i, i + needle.size()) == needle:
			return true
	return false

## Every capitalised word the footer pages may use: a new one (a person's or a company's name, say) fails the check
## until someone has read it and added it here. The organisations named are AI-AG (who runs the game), its hosts
## Vercel and Railway, the statistics service PostHog and the Danish authority Datatilsynet. Gate L (2026-11-25) took
## "DRAFT", "TODO" and the lawyer's questions off the pages: those words are off the list, so they cannot come back.
const PAGE_WORDS := ["A", "AI-AG", "After", "Art", "Back", "Before", "CVR", "Choose", "Clauses", "Clear", "Cloud",
	"Code", "Contact", "Contractual", "Danish", "Datatilsynet", "Deleted", "Discard", "Do", "Dockerfile", "E-mail",
	"EU", "English", "Europe", "For", "Frankfurt", "Front", "GDPR", "Gone", "How", "IP", "If", "In", "It", "Made-up",
	"Mute", "No", "Nobody", "Not", "November", "One", "Online", "Only", "Pick", "Play", "Plucky", "PostHog", "Privacy",
	"Puffin", "Railway", "Removal", "Removals", "Replays", "Report", "Reports", "Say", "Sent", "Something", "Standard",
	"Statistics", "Tab", "Tell", "Terms", "That", "The", "There", "This", "To", "Toon", "Turn", "US", "Unmute", "Until",
	"Use", "Vercel", "Watch", "We", "What", "When", "Where", "Who", "Why", "Write", "Yes", "You", "Your"]

# ---- the web page's footer ---------------------------------------------------------------------------

func _web() -> void:
	var web := ProjectSettings.globalize_path("res://tools/web")
	var pages := {"privacy": "Privacy", "terms": "Terms", "contact": "Contact", "report": "How to report"}
	var faults: Array = []
	for slug: String in pages:
		var text := FileAccess.get_file_as_string(web.path_join("legal/%s.html" % slug))
		if text == "":
			faults.append(slug + ": missing")
			continue
		var body := text.substr(text.find("<main>"))
		if not body.strip_edges().begins_with("<main>\n<h1>Toon Front - %s</h1>" % pages[slug]):
			faults.append(slug + ": the page does not open with its title (a draft mark or a note above it?)")
		if not text.contains("<title>Toon Front - %s</title>" % pages[slug]) or text.contains("Skirmish"):
			faults.append(slug + ": not titled \"Toon Front\" alone")
		for mark in ["DRAFT", "draft", "TODO", "to confirm", "lawyer", "legal review", "class=\"questions\""]:
			if text.contains(mark):
				faults.append("%s: still says \"%s\"" % [slug, mark])
		var claim := RegEx.create_from_string("(?i)\\b(complies|compliant|in compliance|in accordance with|conforms to|meets the requirements)\\b")
		if claim.search(text):
			faults.append(slug + ": claims compliance")
	check("web: gate L passed: the four footer pages are final (no draft mark, TODO or lawyer's questions), titled Toon Front, and claim no compliance",
		faults.is_empty(), str(faults))
	_operator_named(web, pages.keys())
	_inventory(web)
	_gate_l_text(web)
	# the built shell: Godot's own web page (from the export template when it is installed) through the build's footer step
	var build := OS.get_environment("TMPDIR") if OS.get_environment("TMPDIR") != "" else "/tmp"
	build = build.path_join("toonfront-footer-%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(build)
	var shell := _template_shell()
	var f := FileAccess.open(build.path_join("index.html"), FileAccess.WRITE)
	f.store_string(shell if shell != "" else "<!DOCTYPE html>\n<html><head><title>Toon Front</title></head><body><canvas id=\"canvas\"></canvas></body></html>\n")
	f.close()
	var out: Array = []
	var code := OS.execute("python3", [web.path_join("add_footer.py"), build], out, true)
	var page := FileAccess.get_file_as_string(build.path_join("index.html"))
	var footer := page.substr(page.find("<footer id=\"tf-footer\">"))
	footer = footer.substr(0, footer.find("</footer>"))
	var hrefs: Array = []
	for m in RegEx.create_from_string("href=\"([^\"]+)\"").search_all(footer):
		hrefs.append(m.get_string(1))
	var dead: Array = hrefs.filter(func(h: String) -> bool: return not FileAccess.file_exists(build.path_join(h)))
	check("web: in a built shell (%s) the footer sits before </body> and its four links (privacy, terms, contact, how to report) resolve" % ("Godot's web template" if shell != "" else "a stand-in page"),
		code == 0 and hrefs.size() == 4 and dead.is_empty() and page.find("tf-footer") < page.rfind("</body>") and footer.contains("How to report"), "exit %d, %s, dead %s" % [code, str(out).left(200), str(dead)])
	var build_script := FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://tools/web_build.sh"))
	if build_script == "":
		skip("web: tools/web_build.sh runs the footer step", "the test copy holds no tools/web_build.sh")
	else:
		check("web: tools/web_build.sh runs the footer step (a broken link fails the build)", build_script.contains("tools/web/add_footer.py build_web"))
	for name in ["index.html", "legal/privacy.html", "legal/terms.html", "legal/contact.html", "legal/report.html"]:
		DirAccess.remove_absolute(build.path_join(name))
	DirAccess.remove_absolute(build.path_join("legal"))
	DirAccess.remove_absolute(build)

## Decision D13: AI-AG runs the game. Privacy, terms and contact name it as AI-AG's own privacy page does (name, CVR,
## e-mail; no phone, no street address), and nothing on the pages names anyone else.
func _operator_named(web: String, slugs: Array) -> void:
	var faults: Array = []
	var seen := {}
	for slug: String in slugs:
		var text := FileAccess.get_file_as_string(web.path_join("legal/%s.html" % slug))
		if slug in ["privacy", "terms", "contact"] and not (text.contains("<strong>AI-AG</strong>") and text.contains("CVR: 39251639")
				and text.contains("mailto:martin@ai-ag.dk")):
			faults.append(slug + ": does not name AI-AG, CVR 39251639 and martin@ai-ag.dk")
		for m in RegEx.create_from_string("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+").search_all(text):
			if m.get_string() != "martin@ai-ag.dk":
				faults.append(slug + ": another e-mail " + m.get_string())
		for m in RegEx.create_from_string("CVR\\D{0,3}(\\d+)").search_all(text):
			if m.get_string(1) != "39251639":
				faults.append(slug + ": another CVR " + m.get_string(1))
		if RegEx.create_from_string("\\+\\d{2}|\\b\\d{2} \\d{2} \\d{2} \\d{2}\\b|(?i:telefon|phone:|tel:)|\\bDK-?\\d{4}\\b|(?i:\\b\\w*(vej|gade|allé|plads)\\b|\\b(street|road|avenue)\\b)").search(text):
			faults.append(slug + ": a phone number or a street address")
		if RegEx.create_from_string("(?i)(agenterne|\\bApS\\b|\\bA/S\\b|\\bInc\\b|\\bLtd\\b|\\bLLC\\b|\\bGmbH\\b)").search(text):
			faults.append(slug + ": another company name or a company form")
		if RegEx.create_from_string("(?i)\\b(made for|aimed at|a game for) (children|kids)\\b|children's game|kids' game").search(text):
			faults.append(slug + ": says the game is for children")
		var plain := RegEx.create_from_string("<[^>]+>").sub(RegEx.create_from_string("(?s)<style>.*?</style>").sub(text, "", true), " ", true)
		for m in RegEx.create_from_string("\\b[A-Z][A-Za-z0-9-]*").search_all(plain):
			if not PAGE_WORDS.has(m.get_string()):
				seen[m.get_string()] = true
	for slug: String in ["privacy", "terms"]:
		var text := FileAccess.get_file_as_string(web.path_join("legal/%s.html" % slug))
		if not text.contains("aged 13 and older") or not text.contains("general audience"):
			faults.append(slug + ": no 13+ general-audience line")
	var privacy := FileAccess.get_file_as_string(web.path_join("legal/privacy.html"))
	if not (privacy.contains("Play statistics are only for players aged 16 or older. If you are younger, press No.")):
		faults.append("privacy: the 16-or-older rule for statistics (D-L1) is not said plainly")
	check("web: privacy, terms and contact name AI-AG, CVR 39251639 and martin@ai-ag.dk; no other e-mail, CVR, phone, address, company or person; 13+ for a general audience, statistics 16+ only",
		faults.is_empty() and seen.is_empty(), "%s; capitalised words not on the list: %s" % [str(faults), str(seen.keys())])

## The privacy page's data inventory: a row for each place data goes, each citing the code it was read from
func _inventory(web: String) -> void:
	var privacy := FileAccess.get_file_as_string(web.path_join("legal/privacy.html"))
	var table := privacy.substr(privacy.find("<table>"), privacy.find("</table>") - privacy.find("<table>"))
	var rows := table.split("<tr>", false).slice(2) # after the text before it and the header row
	var uncited: Array = []
	for row in rows:
		var cited := false
		for m in RegEx.create_from_string("<code>([^<]+)</code>").search_all(row):
			var path := m.get_string(1)
			if path.begins_with("scripts/") or path.begins_with("tools/") or path.ends_with(".godot"):
				cited = true
				if not FileAccess.file_exists(ProjectSettings.globalize_path("res://" + path)) and not path.begins_with("tools/"):
					uncited.append(path + " does not exist")
		if not cited:
			uncited.append(row.left(60))
	var topics := ["Railway", "PostHog", "Vercel", "Reports", "Replays", "IP address", "How long"]
	var missing: Array = topics.filter(func(t: String) -> bool: return not table.contains(t))
	check("web: the privacy page's data inventory has %d rows, each citing the code it comes from, and covers the Railway server log and IP addresses, PostHog statistics, the Vercel host, reports and replays, with how long" % rows.size(),
		rows.size() >= 8 and uncited.is_empty() and missing.is_empty(), "uncited %s, missing %s" % [str(uncited), str(missing)])

## Gate L (2026-11-25): the legal-posture memo's text changes 1-13 (research/2026-11-23/legal_posture_memo.md, section
## 7), as the design owner answered them: statistics stay off this release (the PostHog lines say "when switched on"), and Vercel's
## free plan has no data processing agreement (the page says so; only Railway's agreement is claimed)
func _gate_l_text(web: String) -> void:
	var privacy := FileAccess.get_file_as_string(web.path_join("legal/privacy.html"))
	var flat := RegEx.create_from_string("\\s+").sub(privacy, " ", true)
	var want := {
		"1 IP held in memory": "The match server holds it in memory only, to limit how often one address can connect. It never writes it to its log, and it is gone when the server restarts.",
		"2 id renewed": "The random id stays on your device until you press No. The game replaces it with a new one every 7 days.",
		"3a first matches row": "<code>scripts/front/front_profile.gd</code>",
		"3b counters row": "<code>scripts/stats/device_counters.gd</code>",
		"4 PostHog EU, no IP": "PostHog EU Cloud in Frankfurt, with \"Discard client IP data\" on, so the statistics hold no IP address.",
		"5 retention when on": "When statistics are switched on, PostHog deletes statistics older than 6 months.",
		"6 Vercel logs": "Vercel's logs: 1 hour",
		"8 legal basis": "Why we may use it: to run the game and keep it fair and safe (legitimate interests, GDPR Art. 6(1)(f)). Play statistics only with your Yes (consent, Art. 6(1)(a)). You may object to the first and withdraw the second at any time.",
		"9 statistics 16+": "Play statistics are only for players aged 16 or older. If you are younger, press No. The game works the same.",
		"10 browser storage": "No cookies. The game keeps your settings in your browser's storage (see below).",
		"11 Railway agreement": "Railway processes data for AI-AG under a data processing agreement.",
		"11 Vercel has none": "Vercel hosts the page files, on its free plan. That plan has no data processing agreement with AI-AG.",
		"11 US players": "For US players: we collect only network identifiers, such as an IP address and a random id, to run the game, keep it secure and measure whether it works. We never use them to contact you, to profile you or for adverts.",
		"statistics off now": "Play statistics are switched off in this version of the game",
	}
	var missing: Array = want.keys().filter(func(k: String) -> bool: return not flat.contains(want[k]))
	var wrong: Array = []
	if flat.count("Railway's logs: at most 90 days") != 4:
		wrong.append("7: %d of 4 Railway cells say \"Railway's logs: at most 90 days\"" % flat.count("Railway's logs: at most 90 days"))
	if flat.contains("does not read or keep it"):
		wrong.append("1: still says the server does not read the IP address")
	# no sentence puts Vercel under a data processing agreement (2026-11-25: Hobby plan, gap accepted)
	for sentence in RegEx.create_from_string("[^.]*Vercel[^.]*\\.").search_all(flat):
		var line := sentence.get_string()
		if line.contains("data processing agreement") and not line.contains("no data processing agreement"):
			wrong.append("11: a sentence names Vercel and an agreement: " + line.strip_edges())
	var question := ConsentPanel.QUESTION + " " + ConsentPanel.DETAIL
	if not (question.contains("16 or older") and question.contains("Under 16: press No")):
		wrong.append("13: the consent question does not name the 16+ rule: " + question)
	check("web: gate L text changes 1-13 are on the pages (statistics off and 6 months when on; Railway's agreement, none with Vercel; 16+ in the consent question)",
		missing.is_empty() and wrong.is_empty(), "missing %s; %s" % [str(missing), str(wrong)])

## Godot 4.3's own web page, from the installed export template, "" where there is none
func _template_shell() -> String:
	var zip_path := OS.get_environment("HOME").path_join(".local/share/godot/export_templates/4.3.stable/web_nothreads_release.zip")
	if not FileAccess.file_exists(zip_path):
		return ""
	var zip := ZIPReader.new()
	if zip.open(zip_path) != OK:
		return ""
	var html := zip.read_file("godot.html").get_string_from_utf8()
	zip.close()
	return html
