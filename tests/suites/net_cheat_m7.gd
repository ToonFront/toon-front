extends "res://tests/lib/test_case.gd"
# net_cheat rules 5, 6, 7 and 10 (GAME_DESIGN 13.2, the M7 row; feature rooms5). A second suite beside feature fairness's
# net_cheat (rules 1-4, 8, 9), as main approved on 2026-11-23. A NetServer in this process is bound to a server-role
# match (bots idle until rule 7, every unit immortal). A client is a peer id the test makes up: its packets go through
# NetServer._handle, and what the server would send it is read from NetCull.last (the shared part of its last
# snapshot, the part culling shapes). The new code is loaded by path, so this suite runs, and fails with a line for
# every label, on a tree without it.
#   5 an enemy behind a wall and beyond hearing is absent; the exceptions keep it; the client hides a culled unit
#   6 a decoy behind cover for 2 s, to a flagged client only: a wallhack turns to it, an honest client does not
#   7 per player statistics rank a review queue; a perfect-aim client ranks first among 40+ bot rows; nobody is removed
#  10 a flagged match's recording is kept for review, then deleted on schedule; the review tool replays it
# "Behind a wall" is the test's own oracle: every ray from five eye points (the eye, both shoulders, 2.5 m, 4.2 m) to
# three points of the enemy (0.3, 0.9, 1.6 m) and from the third-person camera behind the viewer hits the map.

const CULL_PATH := "res://scripts/cheat/net_cull.gd"
const REVIEW_PATH := "res://scripts/cheat/review_queue.gd"
const STORE_PATH := "res://scripts/cheat/review_store.gd"
const PORTS := Vector2i(9230, 9239)
const LABELS := [
	"rule 5: an enemy behind a wall and beyond hearing is absent from a client's snapshot; the same enemy in the open is there",
	"rule 5, the exceptions: an enemy within hearing (24 m), one that fired in the last 1 s and one spotted for the viewer's team stay, so do teammates; sight lingers 0.5 s",
	"rule 5, the client: a unit the snapshot leaves out is hidden, not drawn at its last pose; it shows again when it is back",
	"rule 6: a flagged client gets a decoy behind cover, 12-20 m away and out of its sight, for 2 s; an unflagged client never does",
	"rule 6: a scripted wallhack client turns to the decoy and an honest flagged client does not; the decoy is in the flagged client's packets only (the server's unit stays put, no other client gets it)",
	"rule 7: a perfect-aim client ranks first in the review queue among 36 or more bot rows; nobody is removed (statistics never ban)",
	"rule 10: a flagged match's recording is kept for review with the flagged players and the reason; a match with no flag keeps none",
	"rule 10: a kept recording is deleted on schedule (after ReviewStore.KEEP_DAYS); the review tool replays it to its end",
]
const EYES := [Vector3(0.0, 1.4, 0.0), Vector3(0.65, 1.45, 0.0), Vector3(-0.65, 1.45, 0.0), Vector3(0.0, 2.5, 0.0), Vector3(0.0, 4.2, 0.0)]
const BODY := [0.3, 0.9, 1.6]
## Rule 7: windows of match time, each closed as one match of rows (5 x 9 bots = 45 bot rows; the bar is 36, main R-M1 2026-12-03: GitHub 41, laptop 39)
const WINDOWS: int = 5
const WINDOW_S: float = 20.0

var server: NetServer = null
var Cull = null
var Review = null
var Store = null
var cull: Node = null
var review: Node = null
var review_dir: String = ""
var _peer_next: int = 8000
var _seq: Dictionary = {}
var _given: Dictionary = {} # the name a test client asked for -> its Client (the server gives each a generated name)

func run() -> void:
	timeout_sec = 420.0
	Cull = load(CULL_PATH) if ResourceLoader.exists(CULL_PATH) else null
	Review = load(REVIEW_PATH) if ResourceLoader.exists(REVIEW_PATH) else null
	Store = load(STORE_PATH) if ResourceLoader.exists(STORE_PATH) else null
	if Cull == null or Review == null or Store == null:
		var missing := CULL_PATH if Cull == null else (REVIEW_PATH if Review == null else STORE_PATH)
		for label: String in LABELS:
			check(label, false, "[no %s]" % missing)
		return
	base_bodies()
	var port := -1
	for candidate in range(Ports.at(PORTS.x), Ports.at(PORTS.y) + 1):
		var probe := TCPServer.new()
		if probe.listen(candidate, "127.0.0.1") == OK:
			probe.stop()
			port = candidate
			break
	if not check("a free port in %d-%d for the in-process server" % [PORTS.x, PORTS.y], port > 0):
		return
	var tmp := OS.get_environment("TMPDIR")
	review_dir = (tmp if tmp != "" else OS.get_user_data_dir()).path_join("review_m7_%d" % OS.get_process_id())
	paused = false
	seed(7)
	main_node = load(MAIN_SCENE).instantiate()
	(main_node.get_node("GameManager") as GameManager).net_role = GameManager.NetRole.SERVER
	root.add_child(main_node)
	gm = main_node.get_node("GameManager")
	await frames(3)
	server = NetServer.new({"port": port, "max_fps": 0, "bots": "idle", "immortal": "1", "stats_log": 0, "review_dir": review_dir})
	root.add_child(server)
	server.bind_match(main_node)
	var arc := main_node.get_node_or_null("MatchArc")
	if arc:
		arc.set("time_cap_seconds", 0.0)
	await frames(3)
	cull = Cull.of(server)
	review = Review.of(server)
	if not check("the server has its NetCull and ReviewQueue nodes", cull != null and review != null):
		return
	# rule 10's control: a match with no flag keeps nothing
	var none_path: String = review.close_match()
	var none_listed: Array = Store.listed(review_dir)
	await _rule_5()
	await _rule_5_client()
	await _rule_6()
	await _rule_10(none_path, none_listed)
	await _rule_7()
	server.queue_free()
	Engine.max_fps = 0
	await frames(3)
	await unboot()

# ---- helpers ---------------------------------------------------------------------------------------

func _ray_clear(a: Vector3, b: Vector3) -> bool:
	return root.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(a, b, 1)).is_empty()

func _ground_at(p: Vector3, from_h: float = 3.0) -> Vector3:
	var r := root.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(p + Vector3(0.0, from_h, 0.0), p - Vector3(0.0, 8.0, 0.0), 1))
	return Vector3(p.x, (r.position as Vector3).y + 0.05, p.z) if not r.is_empty() else Vector3.INF

## The oracle: no eye point of a viewer at `p` facing `q` (nor its camera, 3 m behind) sees any point of a body at `q`
func _hidden(p: Vector3, q: Vector3) -> bool:
	var flat := Vector3(q.x - p.x, 0.0, q.z - p.z).normalized()
	var right := flat.cross(Vector3.UP)
	var eyes: Array = []
	for e: Vector3 in EYES:
		eyes.append(p + right * e.x + Vector3(0.0, e.y, 0.0))
	for side: float in [0.65, -0.65]:
		eyes.append(p - flat * 3.0 + right * side + Vector3(0.0, 1.45, 0.0))
	for e: Vector3 in eyes:
		for h: float in BODY:
			if _ray_clear(e, q + Vector3(0.0, h, 0.0)):
				return false
	return true

func _open(p: Vector3, q: Vector3) -> bool:
	return _ray_clear(p + Vector3(0.0, 1.4, 0.0), q + Vector3(0.0, 0.9, 0.0)) and _ray_clear(p + Vector3(0.0, 1.4, 0.0), q + Vector3(0.0, 1.6, 0.0))

func _spots() -> Array:
	var out: Array = []
	for f in NetBoot.flags_in_order(root.get_tree()):
		var at: Vector3 = (f as Node3D).global_position
		for off: Vector3 in [Vector3.ZERO, Vector3(9, 0, 0), Vector3(-9, 0, 0), Vector3(0, 0, 9), Vector3(0, 0, -9), Vector3(18, 0, 0), Vector3(-18, 0, 0), Vector3(0, 0, 18), Vector3(0, 0, -18)]:
			var g := _ground_at(at + off, 30.0)
			if g != Vector3.INF:
				out.append(g)
	return out

## A viewer spot with an enemy spot `dist` m away of each kind asked: {p, hidden, open} (open only when `need_open`)
func _find(dist: float, need_open: bool) -> Dictionary:
	for p: Vector3 in _spots():
		var hid := Vector3.INF
		var opn := Vector3.INF
		for k in 24:
			var a := TAU * k / 24.0
			var q := _ground_at(p + Vector3(sin(a), 0.0, cos(a)) * dist)
			if q == Vector3.INF or absf(q.y - p.y) > 3.0:
				continue
			if hid == Vector3.INF and _hidden(p, q):
				hid = q
			elif opn == Vector3.INF and _open(p, q):
				opn = q
		if hid != Vector3.INF and (opn != Vector3.INF or not need_open):
			return {"p": p, "hidden": hid, "open": opn}
	return {}

func _join(player_name: String, team: int) -> NetServer.Client:
	_peer_next += 1
	var peer := _peer_next
	server._on_peer_joined(peer)
	server._handle(peer, NetProtocol.hello(player_name, team))
	var c: NetServer.Client = server.clients.get(peer)
	if c == null or c.seat < 0:
		return null
	_seq[peer] = 0
	_given[player_name] = c
	return c

func _unit(c: NetServer.Client) -> BaseCharacter:
	return server.seats[c.seat]

func _put(unit: BaseCharacter, at: Vector3, face: Vector3 = Vector3.INF) -> void:
	unit.global_position = at
	unit.velocity = Vector3.ZERO
	if face != Vector3.INF:
		var d := face - at
		unit.rotation.y = atan2(-d.x, -d.z)

func _bot_of(team: int, skip: Array = []) -> int:
	for i in server.seats.size():
		var u: BaseCharacter = server.seats[i]
		if is_instance_valid(u) and int(u.team) == team and server._client_of(i) == null and not skip.has(i):
			return i
	return -1

func _cmd(c: NetServer.Client, yaw: float, pitch: float = 0.0, buttons: int = 0) -> NetCmd:
	_seq[c.peer] += 1
	var cmd := NetCmd.new()
	cmd.seq = _seq[c.peer]
	cmd.yaw = yaw
	cmd.aim_yaw = yaw
	cmd.pitch = pitch
	cmd.aim_pitch = pitch
	cmd.buttons = buttons
	cmd.view_tick = server.tick - server.tick % NetServer.SNAP_EVERY
	return cmd

func _send(c: NetServer.Client, cmd: NetCmd) -> void:
	server._handle(c.peer, NetProtocol.cmds([cmd], server.match_id))

## The units of the shared part the server last made for this client
func _units_sent(c: NetServer.Client) -> Array:
	var blob: PackedByteArray = cull.last.get(c.peer, PackedByteArray())
	if blob.is_empty():
		return []
	var buf := NetProtocol.reader(NetProtocol.snapshot(0, 0, 0, 0, blob, {}, []))
	buf.get_u8()
	return NetProtocol.read_snapshot(buf).units

func _sent_ids(c: NetServer.Client) -> Array:
	return _units_sent(c).map(func(u: Dictionary) -> int: return int(u.id))

func _bearing(from: Vector3, to: Vector3) -> float:
	return atan2(-(to.x - from.x), -(to.z - from.z))

# ---- rule 5 -----------------------------------------------------------------------------------------

func _rule_5() -> void:
	var far := _find(30.0, true)
	var near := _find(18.0, false)
	var v := _join("Viewer", 0)
	var e_seat := _bot_of(1)
	var b_seat := _bot_of(0)
	if far.is_empty() or near.is_empty() or v == null or e_seat < 0 or b_seat < 0:
		check(LABELS[0], false, "[no spots: far %s near %s, viewer %s, enemy %d, mate %d]" % [far.is_empty(), near.is_empty(), v != null, e_seat, b_seat])
		check(LABELS[1], false, "[no spots]")
		return
	var vu := _unit(v)
	var e: BaseCharacter = server.seats[e_seat]
	var mate: BaseCharacter = server.seats[b_seat]
	_put(mate, far.p + Vector3(40.0, 0.0, 40.0))
	_put(vu, far.p, far.hidden)
	_put(e, far.open)
	await frames(8)
	var open_sent := _sent_ids(v).has(e_seat)
	_put(e, far.hidden)
	await frames(6)
	var linger_sent := _sent_ids(v).has(e_seat)
	await frames(45)
	var hidden_sent := _sent_ids(v).has(e_seat)
	check(LABELS[0], open_sent and not hidden_sent,
		"[open 30 m: sent %s; behind a wall 30 m: sent %s; viewer %s enemy %s]" % [open_sent, hidden_sent, far.p, far.hidden])
	# the exceptions, one at a time from the hidden spot
	server._on_shot(e.global_position + Vector3(0, 1.4, 0), e.global_position + Vector3(0, 1.4, 5), Vector3.UP, 0, false, e_seat)
	await frames(4)
	var fired_sent := _sent_ids(v).has(e_seat)
	await frames(80)
	var fired_later := _sent_ids(v).has(e_seat)
	var board := SpotBoard.of(root.get_tree())
	board.spot(e, int(e.team), 3.0)
	await frames(6)
	var own_spot_sent := _sent_ids(v).has(e_seat)
	board.spot(e, int(vu.team), 3.0)
	await frames(6)
	var spotted_sent := _sent_ids(v).has(e_seat)
	await frames(240)
	_put(mate, far.hidden + Vector3(1.0, 0.0, 0.0))
	await frames(6)
	var mate_sent := _sent_ids(v).has(b_seat)
	_put(vu, near.p, near.hidden)
	_put(e, near.hidden)
	await frames(8)
	var heard_sent := _sent_ids(v).has(e_seat)
	check(LABELS[1], linger_sent and fired_sent and not fired_later and not own_spot_sent and spotted_sent and mate_sent and heard_sent,
		"[linger 0.1 s %s; fired 0.07 s %s, 1.4 s %s; spotted by its own team %s, by the viewer's %s; teammate %s; behind a wall at 18 m %s]"
		% [linger_sent, fired_sent, fired_later, own_spot_sent, spotted_sent, mate_sent, heard_sent])
	server._drop(v.peer)
	await frames(3)

func _rule_5_client() -> void:
	var client := NetClient.new({})
	var a := lone_character(BaseCharacter.Team.RED, Vector3(0, 0, -5))
	var b := lone_character(BaseCharacter.Team.RED, Vector3(3, 0, -5))
	client.units = {1: a, 2: b}
	client.seat = 0
	var row := func(id: int, at: Vector3) -> Dictionary:
		return {"id": id, "bits": NetProtocol.U_ALIVE, "weapon": 0, "pos": at, "yaw": 0.0, "pitch": 0.0, "hp": 100, "pose": NetProtocol.POSE_STAND}
	var rows := func(units: Array) -> Dictionary:
		var shared := NetProtocol.snapshot_shared({"blue": 100, "red": 100, "over": false, "draw": false, "winner_blue": false, "flags": [], "units": units, "events": [], "scores": []})
		var buf := NetProtocol.reader(NetProtocol.snapshot(0, 0, 0, 0, shared, {}, []))
		buf.get_u8()
		var out := {}
		for u: Dictionary in NetProtocol.read_snapshot(buf).units:
			out[int(u.id)] = u
		return out
	var at_tick := func(t: float) -> void:
		client._clock_offset = t - NetTransport.now_ms() * client.tick_rate / 1000.0 + client.interp_ms * client.tick_rate / 1000.0
	client._snaps = [{"tick": 100, "units": rows.call([row.call(1, Vector3(10, 0, 10)), row.call(2, Vector3(12, 0, 10))])},
		{"tick": 103, "units": rows.call([row.call(1, Vector3(10, 0, 11)), row.call(2, Vector3(12, 0, 11))])}]
	at_tick.call(103.0)
	client._draw_others()
	var both := a.visible and b.visible
	client._snaps.append({"tick": 106, "units": rows.call([row.call(2, Vector3(12, 0, 12))])})
	at_tick.call(106.0)
	client._draw_others()
	var culled_hidden := not a.visible and b.visible
	var a_pos := a.global_position
	client._snaps.append({"tick": 109, "units": rows.call([row.call(1, Vector3(20, 0, 20)), row.call(2, Vector3(12, 0, 13))])})
	at_tick.call(109.0)
	client._draw_others()
	var back := a.visible and a.global_position.distance_to(Vector3(20, 0, 20)) < 0.5
	check(LABELS[2], both and culled_hidden and back,
		"[both drawn %s; left out: hidden %s (at %s); back: shown at its new place %s]" % [both, culled_hidden, a_pos, back])
	client.free()
	a.queue_free()
	b.queue_free()

# ---- rule 6 -----------------------------------------------------------------------------------------

## Every enemy of `team` stands at `at` (a row 1 m apart): out of the viewer's sight, so nothing real is sent
func _park_enemies(team: int, at: Vector3) -> void:
	var n := 0
	for i in server.seats.size():
		var u: BaseCharacter = server.seats[i]
		if is_instance_valid(u) and int(u.team) != team and server._client_of(i) == null:
			_put(u, at + Vector3(float(n), 0.0, 0.0))
			n += 1

## A flagged client at `p` facing `face` plays for `seconds`: the wallhack aims at the nearest enemy in what it was
## sent; the honest one only at an enemy its own eyes see (here: none). Returns {shown, decoy positions, real}.
func _play_flagged(c: NetServer.Client, wallhack: bool, p: Vector3, face: Vector3, seconds: float) -> Dictionary:
	var vu := _unit(c)
	_put(vu, p, face)
	var out := {"decoys": [], "real_moved": false, "others_got": false}
	if not cull.decoy_now(c.seat):
		return out
	var d: Dictionary = cull.decoys.get(c.seat, {})
	var real_at: Vector3 = (server.seats[int(d.get("id", 0))] as BaseCharacter).global_position
	for f in roundi(seconds * 60.0):
		var yaw := vu.rotation.y
		var pitch := 0.0
		var best := INF
		for u: Dictionary in _units_sent(c):
			var other: BaseCharacter = server.seats[int(u.id)]
			if int(other.team) == int(vu.team):
				continue
			var at: Vector3 = u.pos
			if not out.decoys.has(at) and at.distance_to(other.global_position) > 0.5:
				out.decoys.append(at)
			var see := _open(vu.global_position, at)
			if (wallhack or see) and vu.global_position.distance_to(at) < best:
				best = vu.global_position.distance_to(at)
				yaw = _bearing(vu.global_position, at)
				pitch = asin(clampf((at + Vector3(0, 1.2, 0) - vu.global_position - Vector3(0, 1.4, 0)).normalized().y, -1.0, 1.0))
		_send(c, _cmd(c, yaw, pitch))
		if (server.seats[int(d.get("id", 0))] as BaseCharacter).global_position.distance_to(real_at) > 0.5:
			out.real_moved = true
		await physics_frame
	return out

func _rule_6() -> void:
	var spot := _find(30.0, false)
	var wh := _join("Wallhack", 0)
	var honest := _join("Honest", 0)
	var plain := _join("Plain", 0)
	if spot.is_empty() or wh == null or honest == null or plain == null:
		check(LABELS[3], false, "[no spot %s or no seat]" % spot.is_empty())
		check(LABELS[4], false, "[no spot or no seat]")
		return
	_park_enemies(0, spot.hidden)
	for c: NetServer.Client in [honest, plain]:
		_put(_unit(c), spot.p + Vector3(0.0, 0.0, 0.5 if c == honest else -0.5), spot.hidden)
	review.flag(wh.seat, "test: wallhack")
	review.flag(honest.seat, "test: honest")
	await frames(6)
	var plain_decoy: bool = cull.decoy_now(plain.seat)
	var t0 := server.tick
	var hacked := await _play_flagged(wh, true, spot.p, spot.hidden, 2.5)
	var dur: float = float(server.tick - t0) / NetServer.TICK_RATE
	var plain_got := false
	for u: Dictionary in _units_sent(plain):
		if int((server.seats[int(u.id)] as BaseCharacter).team) != 0:
			plain_got = true
	var calm := await _play_flagged(honest, false, spot.p, spot.hidden, 2.5)
	var placed := false
	var where := ""
	for at: Vector3 in hacked.decoys:
		var dist := at.distance_to(spot.p)
		placed = dist >= 12.0 and dist <= 20.0 and _hidden(spot.p, at)
		where += "%.1f m hidden %s; " % [dist, _hidden(spot.p, at)]
	var wh_turns: int = cull.turns.get(wh.seat, 0)
	var honest_turns: int = cull.turns.get(honest.seat, 0)
	var shown: int = cull.shown.get(wh.seat, 0) + cull.shown.get(honest.seat, 0)
	var gone: bool = not cull.decoys.has(wh.seat)
	check(LABELS[3], hacked.decoys.size() == 1 and placed and gone and shown == 2 and not plain_decoy and not plain_got,
		"[decoys seen by the wallhack %d (%s); gone after %.1f s %s; shown %d; unflagged: a decoy %s, any enemy sent %s]" % [hacked.decoys.size(), where, dur, gone, shown, plain_decoy, plain_got])
	check(LABELS[4], wh_turns == 1 and honest_turns == 0 and calm.decoys.size() == 1 and not hacked.real_moved and not calm.real_moved and not plain_got,
		"[turns: wallhack %d, honest %d (it was sent %d decoys); the borrowed unit moved on the server %s/%s]" % [wh_turns, honest_turns, calm.decoys.size(), hacked.real_moved, calm.real_moved])
	_put(_unit(wh), spot.p + Vector3(0.0, 0.0, 1.0), spot.hidden)

# ---- rule 10 ----------------------------------------------------------------------------------------

func _rule_10(none_path: String, none_listed: Array) -> void:
	# the flags of rule 6 started the match's recording; the flagged wallhack walks for 3 s so the replay has a path
	var wh: NetServer.Client = _given.get("Wallhack")
	var honest: NetServer.Client = _given.get("Honest")
	if wh == null or honest == null or not server.clients.has(wh.peer):
		check(LABELS[6], false, "[no wallhack client]")
		check(LABELS[7], false, "[no wallhack client]")
		return
	var start := _unit(wh).global_position
	for f in 180:
		_put(_unit(wh), start + Vector3(f * 0.05, 0.0, 0.0))
		_send(wh, _cmd(wh, 0.0))
		await physics_frame
	var path: String = review.close_match()
	var listed: Array = Store.listed(review_dir)
	var meta: Dictionary = listed[0].meta if listed.size() == 1 else {}
	var seats: Array = meta.get("seats", [])
	var whys: Array = seats.map(func(s: Dictionary) -> String: return str(s.get("why", "")))
	var names: Array = seats.map(func(s: Dictionary) -> String: return str(s.get("name", "")))
	var keep_s: float = float(meta.get("keep_until_unix", 0.0)) - float(meta.get("saved_unix", 0.0))
	check(LABELS[6], none_path == "" and none_listed.is_empty() and path != "" and FileAccess.file_exists(path) and listed.size() == 1
		and names.has(wh.player_name) and names.has(honest.player_name) and whys.has("test: wallhack") and is_equal_approx(keep_s, Store.KEEP_DAYS * 86400.0),
		"[no flag: path '%s', listed %d; flagged: path '%s', listed %d, names %s, reasons %s, kept %.0f s]" % [none_path, none_listed.size(), path, listed.size(), names, whys, keep_s])
	var played: Dictionary = Store.replay(path, root) if path != "" else {}
	var wh_id: int = -1
	for s: Dictionary in seats:
		if str(s.get("name", "")) == wh.player_name:
			wh_id = int(s.get("rec_id", -1))
	var moved: float = float((played.get("moved", {}) as Dictionary).get(wh_id, 0.0))
	var now := Time.get_unix_time_from_system()
	var early: int = Store.sweep(review_dir, now + (Store.KEEP_DAYS - 1) * 86400.0)
	var kept_early := FileAccess.file_exists(path)
	var late: int = Store.sweep(review_dir, now + (Store.KEEP_DAYS + 1) * 86400.0)
	check(LABELS[7], played.get("ok", false) and played.get("end", false) and float(played.get("duration", 0.0)) >= 2.5 and moved >= 5.0
		and early == 0 and kept_early and late == 1 and not FileAccess.file_exists(path) and Store.listed(review_dir).is_empty(),
		"[replay ok %s, to the end %s, %.1f s, the wallhack moved %.1f m; sweep a day early: deleted %d, kept %s; a day late: deleted %d, left %d]"
		% [played.get("ok", false), played.get("end", false), float(played.get("duration", 0.0)), moved, early, kept_early, late, Store.listed(review_dir).size()])

# ---- rule 7 -----------------------------------------------------------------------------------------

## The nearest enemy the perfect client's eye sees (its head), or -1
func _target(vu: BaseCharacter) -> int:
	var best := -1
	var best_d := INF
	for i in server.seats.size():
		var u: BaseCharacter = server.seats[i]
		if not is_instance_valid(u) or int(u.team) == int(vu.team) or u.health_component.is_dead:
			continue
		var d := vu.global_position.distance_to(u.global_position)
		if d < best_d and d < 40.0 and _ray_clear(vu.global_position + Vector3(0, 1.4, 0), u.global_position + Vector3(0, 1.6, 0)):
			best = i
			best_d = d
	return best

## A spot 10-14 m from an enemy with a clear line to its head
func _beside_enemy(vu: BaseCharacter) -> Vector3:
	for i in server.seats.size():
		var u: BaseCharacter = server.seats[i]
		if not is_instance_valid(u) or int(u.team) == int(vu.team):
			continue
		for k in 12:
			var a := TAU * k / 12.0
			var q := _ground_at(u.global_position + Vector3(sin(a), 0.0, cos(a)) * 12.0)
			if q != Vector3.INF and _ray_clear(q + Vector3(0, 1.4, 0), u.global_position + Vector3(0, 1.6, 0)):
				return q
	return Vector3.INF

func _rule_7() -> void:
	for c: NetServer.Client in server.clients.values().duplicate():
		server._drop(c.peer)
	await frames(3)
	review.close_match()
	var ace := _join("Ace", 0)
	if ace == null:
		check(LABELS[5], false, "[no seat for the perfect-aim client]")
		return
	for unit in server.seats:
		var brain := (unit as Node).get_node_or_null("BotBrain") as BotBrain
		if brain:
			brain.set_physics_process(true)
	var au := _unit(ace)
	var blind := 0
	for w in WINDOWS:
		for f in roundi(WINDOW_S * 60.0):
			var t := _target(au)
			if t >= 0:
				blind = 0
				var head: Vector3 = (server.seats[t] as BaseCharacter).global_position + Vector3(0, 1.6, 0)
				var eye := au.global_position + Vector3(0, 1.4, 0)
				var d := (head - eye).normalized()
				var cmd := _cmd(ace, atan2(-d.x, -d.z), asin(clampf(d.y, -1.0, 1.0)), NetCmd.FIRE_HELD | NetCmd.FIRE_PRESSED)
				cmd.origin_offset = eye - au.global_position
				_send(ace, cmd)
			else:
				blind += 1
				if blind > 60:
					var q := _beside_enemy(au)
					if q != Vector3.INF:
						_put(au, q)
					blind = 0
				_send(ace, _cmd(ace, au.rotation.y))
			await physics_frame
		review.close_match()
	var ranked: Array = review.ranked()
	var bot_rows := ranked.filter(func(r: Dictionary) -> bool: return not r.human).size()
	var ace_ranks: Array = []
	for i in ranked.size():
		if ranked[i].human and str(ranked[i].name) == ace.player_name:
			ace_ranks.append(i + 1)
	var top: Dictionary = ranked[0] if not ranked.is_empty() else {}
	var src := FileAccess.get_file_as_string(REVIEW_PATH) + FileAccess.get_file_as_string(CULL_PATH) + FileAccess.get_file_as_string(STORE_PATH)
	var no_ban := not (src.contains("kick(") or src.contains("_drop(") or src.contains("refused(") or src.contains(".ban("))
	var seated := server.clients.has(ace.peer) and ace.seat >= 0
	check(LABELS[5], bot_rows >= 36 and not top.is_empty() and top.human and str(top.name) == ace.player_name and no_ban and seated,
		"[rows: %d bots, Ace's (%s) ranks %s; top %s (score %.1f, %d/%d hits, %d heads); the best bot %s; no ban call %s, still seated %s]"
		% [bot_rows, ace.player_name, ace_ranks, top.get("name", "-"), float(top.get("score", 0.0)), int(top.get("hits", 0)), int(top.get("shots", 0)), int(top.get("heads", 0)),
			str(ranked.filter(func(r: Dictionary) -> bool: return not r.human).slice(0, 1)), no_ban, seated])
