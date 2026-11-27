class_name NetServer
extends Node
# The match server: the same game, headless, deciding everything (positions, hits, damage, ammo, cooldowns,
# flags, tickets). Bots fill every seat; a joining client takes over a bot's body mid-match (its AI switches off)
# and the bot gets it back when the client leaves. Commands run the moment they arrive (NetSim.step, the client's
# own prediction code), at most a tick's worth of credit each, so a client cannot run faster than the clock.
# 20 snapshots a second. It lives under the tree root and outlives a match: the next match rebinds it.
#
#   each physics tick: first (priority -1000) receive and run the new commands and the humans' timers; then the
#   bots, the flags and the match take their turn as in the offline game; last (the EndOfTick child, priority
#   +1000) the tick is closed in the same frame: history for lag compensation, the snapshot every 3rd tick, the
#   report. (Closing it at the start of the next frame instead cost every snapshot 16.7 ms of age.)

const TICK_RATE: int = 60
const SNAP_EVERY: int = 3
const CREDIT_MAX: float = 8.0 # commands a seat may run in one burst after a stall (anti speed-hack)
const TIMEOUT_MS: float = 5000.0
const RELIABLE_SNAPS: int = 3 # a kill or a hit confirmation rides in this many snapshots in a row
const ROSTER_EVERY_TICKS: int = 120
const SCORES_EVERY_SNAPS: int = 20
const NEXT_MATCH_SECONDS: float = 10.0
## What a server match never needs: nobody watches it (a full recording asked with record=<path> stays)
const VIEWER_ONLY_NODES: Array[String] = ["Killcam", "MatchReplay", "ReplayRecorder"]
const REPORT_EVERY_TICKS: int = 60
## One line a player-filled window to the console (Railway keeps it): stats_log=<seconds>, 0 for none
const STATS_LOG_SECONDS: int = 10

class Client extends RefCounted:
	var peer: int = 0
	var seat: int = -1
	var player_name: String = ""
	var team_wish: int = 255
	var interp_ms: float = 100.0
	var last_seq: int = 0
	var credit: float = 2.0
	var last_heard_ms: float = 0.0
	var pending: Dictionary = {} # seq -> NetCmd not yet run
	var sim := NetSim.Seat.new()
	var events: Array = [] # [until_tick, event]
	var shots: int = 0
	var hits: int = 0
	var gaps: int = 0 # commands that never arrived
	var seated_tick: int = 0
	var test_killed: bool = false
	# for the console's stats line, since the last one
	var rtt_ms: int = -1 # the client's own ping (it measures it; the server only answers)
	var fps: int = -1
	var fps_low: int = -1
	var silence_ms: float = 0.0 # the longest wait for its next packet: a frozen tab or a Wi-Fi gap shows here
	var gaps_logged: int = 0

var transport := NetTransport.new()
var lag := NetLagComp.new(TICK_RATE)
## The checks on what clients send (scripts/net/net_guard.gd): input shape, the ray's start, the view, connects, idleness
var guard: NetGuard = null
var port: int = 9080
var tick: int = 0
var match_id: int = 0
static var lean := false # _lean ran: viewer-only tweens would pile up under its disabled nodes (feature leaks)
## The units by seat number (the order the match spawned them)
var seats: Array[BaseCharacter] = []
var clients: Dictionary = {} # peer -> Client
var options: Dictionary = {}
var report_path: String = ""
## Names, reports, removals and bans (scripts/safety/safety_server.gd)
var safety: SafetyServer = null

var _main: Node = null
var _gm: GameManager = null
var _bot_names: Dictionary = {} # unit -> its bot name, to give back
var _shared_events: Array = [] # [until_tick, event]: kills
var _shots: Array = [] # shot events since the last snapshot
var _event_id: int = 0
var _roster_version: int = 0
var _snap_count: int = 0
var _over_seconds: float = -1.0
var _report_file: FileAccess = null
var _tick_ms: Array = [] # the physics frame's cost, one sample a tick
var _last_tick_us: int = 0
var _tick_gap_max: float = 0.0 # the longest wall time between two ticks this second (a stalled process shows here)
var _cpu_mark: Array = [] # [wall_us, cpu_ticks]
var _cpu_at_bind: float = 0.0 # CPU seconds used when this match began
var _quitting: bool = false
var _stats_log_ticks: int = STATS_LOG_SECONDS * TICK_RATE
var _window := {"tick_p95": 0.0, "tick_gap": 0.0, "vcpu": 0.0, "vcpu_n": 0} # the seconds since the last stats line
## Where the server's own share of a tick goes, in microseconds since the last report: packets in, the humans'
## commands, the history for lag compensation, the snapshots, packets out (the report divides by the ticks)
var _spent := {"net_in": 0, "commands": 0, "history": 0, "snapshots": 0, "net_out": 0}

func _init(opts: Dictionary = {}) -> void:
	options = opts
	name = "NetServer"
	port = int(opts.get("port", 9080))
	lag.enabled = str(opts.get("lagcomp", "1")) != "0"
	report_path = str(opts.get("report", ""))
	guard = NetGuard.new(opts)
	_stats_log_ticks = int(opts.get("stats_log", STATS_LOG_SECONDS)) * TICK_RATE
	transport.up.configure(str(opts.get("netsim_up", "")))
	transport.down.configure(str(opts.get("netsim_down", "")))
	transport.use_webrtc = str(opts.get("transport", "auto")) != "ws" # transport=ws: decline WebRTC offers
	transport.ice_servers = NetTransport.ice_from_options(opts)
	transport.rtc_timeout_ms = float(opts.get("rtc_timeout_ms", NetTransport.RTC_OPEN_TIMEOUT_MS))
	# every tick ends with one poll_out (end_of_tick): a write to the sockets per packet sent would poll every
	# client's socket again for each of them
	transport.flush_on_send = false

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS # the game-over screen pauses the tree; the server keeps talking
	process_physics_priority = -1000
	# headless has no vsync: without a cap the idle loop spins a whole core. max_fps=0 (with --fixed-fps 60) runs the
	# match as fast as the CPU allows: what a whole match costs, measured in minutes (tests/suites/net_cost.gd)
	Engine.max_fps = int(options.get("max_fps", TICK_RATE))
	# a server is nobody's play session: the statistics service (autoload Telemetry) posts nothing from here
	var telemetry := get_node_or_null("/root/Telemetry")
	if telemetry:
		telemetry.set("sender", func(_url: String, _body: String) -> void: pass)
	var closer := _EndOfTick.new()
	closer.name = "EndOfTick"
	closer.server = self
	add_child(closer)
	safety = SafetyServer.attach(self)
	if report_path != "":
		_report_file = FileAccess.open(report_path, FileAccess.WRITE)
	# 127.0.0.1 unless told otherwise: bind=0.0.0.0 opens the server to the local network (phones on the Wi-Fi)
	var bind_address := str(options.get("bind", "127.0.0.1"))
	var err := transport.listen(port, bind_address)
	if err != OK:
		_say("cannot listen on %s:%d (error %d)" % [bind_address, port, err])
		_report({"event": "listen_failed", "port": port, "error": err})
		get_tree().quit(3)
		return
	transport.peer_joined.connect(_on_peer_joined)
	transport.peer_left.connect(_on_peer_left)
	if options.has("quit_after"): # a test's server ends itself even if the test that started it is gone
		get_tree().create_timer(float(options["quit_after"]), true).timeout.connect(get_tree().quit)
	_say("listening on ws://%s:%d (lag compensation %s, up to %d ms of lag; WebRTC %s)" % [bind_address, port, "on" if lag.enabled else "off", lag.max_lag_ms,
		"offered" if transport.use_webrtc and NetTransport.webrtc_available() else "off"])
	_report({"event": "listening", "port": port, "lagcomp": lag.enabled, "webrtc": transport.use_webrtc and NetTransport.webrtc_available()})

## A new match scene is up: take its units as the seats, put every connected client back in one
func bind_match(main: Node) -> void:
	_main = main
	_gm = main.get_node("GameManager") as GameManager
	match_id += 1
	_over_seconds = -1.0
	seats.clear()
	_bot_names.clear()
	_shared_events.clear()
	_shots.clear()
	lag = _fresh_lag()
	for unit: BaseCharacter in _gm.scores:
		var unit_id := seats.size()
		seats.append(unit)
		_bot_names[unit] = unit.character_name
		for weapon in unit.weapons:
			weapon.shot_resolved.connect(_on_shot.bind(unit_id))
			ArmsNet.wire_server(weapon, _shots, unit_id) # feature arms: EV_KEG
	_gm.unit_killed.connect(_on_unit_killed)
	_gm.match_ended.connect(func(_winner_is_blue: bool) -> void: _over_seconds = 0.0)
	# the enemy bots follow the server's option, not the settings file of whoever runs it (default normal, like the
	# friendly squad: with humans on both sides the two teams' bots are the same)
	GameSettings.set_difficulty(str(options.get("difficulty", "normal")))
	_gm.apply_enemy_difficulty()
	_apply_test_options()
	if str(options.get("lean", "1")) != "0":
		_lean(main)
	NetCull.attach(self) # feature rooms5: net_cheat rules 5, 6 (scripts/cheat/)
	ReviewQueue.attach(self) # feature rooms5: net_cheat rules 7, 10
	for c: Client in clients.values():
		c.seat = -1 # the old match's seat numbers mean nothing here
	for c: Client in clients.values():
		if c.player_name != "":
			_seat(c)
	_cpu_at_bind = _cpu_seconds()
	_say("match %d on %s" % [match_id, MapRegistry.active().id])
	_report({"event": "match", "match_id": match_id, "units": seats.size(), "map": String(MapRegistry.active().id), "mode": String(MatchModes.active_id()),
		"difficulty": GameSettings.difficulty, "viewer_nodes": VIEWER_ONLY_NODES.filter(func(n: String) -> bool: return main.has_node(n) and not main.get_node(n).is_queued_for_deletion())})

func _fresh_lag() -> NetLagComp:
	var fresh := NetLagComp.new(TICK_RATE)
	fresh.enabled = lag.enabled
	fresh.max_lag_ms = float(options.get("lag_ms", NetLagComp.MAX_LAG_MS))
	return fresh

# ---- tick --------------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	var now_us := Time.get_ticks_usec()
	if _last_tick_us > 0:
		_tick_gap_max = maxf(_tick_gap_max, (now_us - _last_tick_us) / 1000.0)
	_last_tick_us = now_us
	tick += 1
	transport.poll()
	for packet in transport.receive():
		_handle(packet[0], packet[1])
	var t1 := Time.get_ticks_usec()
	_spent.net_in += t1 - now_us
	if _gm == null or not is_instance_valid(_gm):
		return
	CharmNet.server_tick(self) # feature charm: bot mates answer a shout (scripts/charm/charm_net.gd)
	for c: Client in clients.values():
		if c.seat < 0:
			continue
		var unit := seats[c.seat]
		unit.process_abilities_and_buffs(delta) # Player does this each tick; the commands carry only the verbs
		c.credit = minf(CREDIT_MAX, c.credit + 1.0)
		_run_commands(c, unit, delta)
	_spent.commands += Time.get_ticks_usec() - t1

func _run_commands(c: Client, unit: BaseCharacter, delta: float) -> void:
	if c.pending.is_empty():
		return
	if _gm.is_game_over:
		c.pending.clear() # the match is over: nothing moves, and nothing is acknowledged as run
		return
	var order := c.pending.keys()
	order.sort()
	for seq: int in order:
		if c.credit < 1.0:
			break
		var cmd: NetCmd = c.pending[seq]
		c.pending.erase(seq)
		if seq <= c.last_seq:
			continue
		c.gaps += seq - c.last_seq - 1
		c.last_seq = seq
		c.credit -= 1.0
		# the server's checks (rules 1, 3/R2, 4, 9): a command that fails them is dropped, one out of shape is held in shape
		if not guard.admit(c.peer, unit, cmd, tick, NetGuard.last_snapshot_tick(tick)):
			continue
		lag.view = [cmd.view_tick, cmd.view_gap, cmd.view_alpha] if cmd.has(NetCmd.FIRE_HELD) else []
		lag.interp_ms = c.interp_ms
		var shot := NetSim.step(unit, cmd, c.sim, delta, true)
		lag.view = []
		unit.set_meta(UnitState.META_PITCH, cmd.pitch) # where the player looks, for the others' puppets
		if not shot.is_empty():
			c.shots += 1
			var target := shot.get("target") as BaseCharacter
			if target and target.team != unit.team:
				c.hits += 1
				_event_id += 1
				c.events.append([tick + RELIABLE_SNAPS * SNAP_EVERY, {"type": NetProtocol.EV_HIT, "id": _event_id, "seq": seq,
					"target": seats.find(target), "headshot": shot.get("is_headshot", false), "killed": target.health_component.is_dead,
					"damage": shot.get("damage", 0.0), "pos": shot.get("position", target.global_position)}])

# The tick is over: every body has moved (move_and_slide is immediate), the bots have fired
func end_of_tick() -> void:
	_tick_ms.append(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0)
	if _gm != null and is_instance_valid(_gm):
		var t0 := Time.get_ticks_usec()
		lag.record(tick, seats)
		var t1 := Time.get_ticks_usec()
		_spent.history += t1 - t0
		if tick % SNAP_EVERY == 0:
			_send_snapshots()
			_spent.snapshots += Time.get_ticks_usec() - t1
		# test switch: the match ends after this many seconds (the next one starts NEXT_MATCH_SECONDS later)
		if options.has("match_seconds") and not _gm.is_game_over and _gm.match_time >= float(options["match_seconds"]):
			_gm.red_tickets = 0
			_gm.tickets_updated.emit(_gm.blue_tickets, _gm.red_tickets)
			_gm.end_match(true) # at once: no overtime for a test's clock
		if options.has("test_kill"):
			_kill_for_test(float(options["test_kill"]))
		if _over_seconds >= 0.0:
			_over_seconds += 1.0 / TICK_RATE
			if _over_seconds >= NEXT_MATCH_SECONDS:
				_next_match()
	for c: Client in clients.values():
		if NetTransport.now_ms() - c.last_heard_ms > TIMEOUT_MS:
			_say("peer %d timed out" % c.peer)
			transport.kick(c.peer)
			_drop(c.peer)
	var t2 := Time.get_ticks_usec()
	transport.poll_out()
	_spent.net_out += Time.get_ticks_usec() - t2
	if tick % REPORT_EVERY_TICKS == 0:
		_report_stats()
	if _stats_log_ticks > 0 and tick % _stats_log_ticks == 0:
		_log_stats()

func _next_match() -> void:
	# like Play Again offline: the next match is on the next map of the rotation (rotate=0 stays on this one)
	if str(options.get("rotate", "1")) != "0":
		MapRegistry.rotate()
	_say("next match")
	_gm = null
	_over_seconds = -1.0
	# the old scene leaves the tree in this call, its units with it: until bind_match nobody has a seat
	seats.clear()
	for c: Client in clients.values():
		c.seat = -1
	get_tree().paused = false
	get_tree().reload_current_scene()

# ---- packets -----------------------------------------------------------------------------

func _on_peer_joined(peer: int) -> void:
	if not guard.admit_connection(transport.address_of(peer), NetTransport.now_ms()): # rule 8: too many connects a minute
		_refuse_busy.call_deferred(peer) # not inside the socket's poll that announced the peer: a write there polls again
		return
	var c := Client.new()
	c.peer = peer
	c.last_heard_ms = NetTransport.now_ms()
	clients[peer] = c
	_report({"event": "peer_joined", "peer": peer})

## Rule 8's answer: the reason now, the hang-up half a second later (a close in the same write loses the reason)
func _refuse_busy(peer: int) -> void:
	transport.send(peer, NetProtocol.refused(NetProtocol.REFUSED_BUSY))
	transport.poll_out()
	get_tree().create_timer(0.5, true).timeout.connect(transport.kick.bind(peer))
	_report({"event": "refused_busy", "peer": peer, "refused": guard.refused_connects})

func _on_peer_left(peer: int) -> void:
	_drop(peer)

func _handle(peer: int, bytes: PackedByteArray) -> void:
	if bytes.is_empty() or not clients.has(peer):
		return
	var c: Client = clients[peer]
	var now := NetTransport.now_ms()
	c.silence_ms = maxf(c.silence_ms, now - c.last_heard_ms)
	c.last_heard_ms = now
	var buf := NetProtocol.reader(bytes)
	match buf.get_u8():
		NetProtocol.HELLO:
			if buf.get_u8() != NetProtocol.VERSION:
				transport.send(peer, NetProtocol.refused(NetProtocol.REFUSED_VERSION))
				return
			# the client's own text is read past and dropped: the server gives every player a generated name
			c.player_name = safety.name_for(c, NetProtocol.read_name(buf))
			c.team_wish = buf.get_u8() if buf.get_available_bytes() > 0 else 255
			c.interp_ms = clampf(buf.get_u8(), 0.0, NetLagComp.MAX_INTERP_MS) if buf.get_available_bytes() > 0 else 100.0
			if not safety.refuse_if_banned(c) and RoomPool.of(self).admit(c) and c.seat < 0 and _gm != null: # feature rooms: D21 pools
				_seat(c)
		NetProtocol.GUEST_TAG:
			safety.on_guest_tag(c, NetProtocol.read_guest_tag(buf))
		NetProtocol.REPORT:
			safety.on_report(c, NetProtocol.read_report(buf))
		NetProtocol.CMDS:
			if c.seat < 0 or buf.get_u8() != match_id & 0xFF:
				return # not seated, or sent for the match before this one
			for cmd: NetCmd in NetProtocol.read_cmds(buf, tick, c.last_seq, c.last_seq):
				# 4 s of commands waiting is the most a seat may queue (a flood is dropped, not run)
				if cmd.seq > c.last_seq and not c.pending.has(cmd.seq) and c.pending.size() < 240:
					c.pending[cmd.seq] = cmd
		NetProtocol.PING:
			var ping := NetProtocol.read_ping(buf)
			transport.send(peer, NetProtocol.pong(ping.client_ms, tick), true)
			c.rtt_ms = ping.rtt_ms
			if ping.fps >= 0:
				c.fps = ping.fps
				c.fps_low = ping.fps if c.fps_low < 0 else mini(c.fps_low, ping.fps)
		NetProtocol.BYE:
			_drop(peer)
		PerkNet.PERK_PICK:
			PerkNet.on_pick(self, c.seat, buf)
		RoleNet.PICK:
			RoleNet.on_pick(seats, c.seat, buf) # the role picked on the death screen (scripts/roles/)
		InputPool.POOL: # feature rooms (130-139): the joiner's input pool, just before HELLO (D21)
			RoomPool.of(self).on_pool(c, buf)
		RoomQueue.ASK: # feature rooms3: the room host's status question, answered with INFO 134 (scripts/rooms/room_info.gd)
			RoomInfo.of(self).on_ask(c)
		CharmNet.SHOUT:
			CharmNet.on_shout(self, c) # feature charm, id 160: the shout (scripts/charm/charm_net.gd)
		SiegeNet.BUY:
			SiegeNet.on_buy(self, c.seat, buf) # the siege shop (scripts/siege/siege_net.gd)
		var kind: # the front door's packets, ids 80-89: wake ping, parties (scripts/front/front_server.gd)
			FrontServer.of(self).handle(c, kind, buf)

# A client takes over a bot: the team with fewer humans (or the one it asked for), any bot body there
func _seat(c: Client) -> void:
	var humans := [0, 0]
	var taken := {}
	for other: Client in clients.values():
		if other.seat >= 0:
			taken[other.seat] = true
			humans[seats[other.seat].team] += 1
	var team := c.team_wish if c.team_wish in [0, 1] else (0 if humans[0] <= humans[1] else 1)
	team = FrontServer.of(self).team_for(c, team) # a party sits together; the room's "All on one side"
	if FrontServer.of(self).holds(c, team): # feature party: the party's side is full of humans: the friend waits for a seat there
		return
	var seat := -1
	for pass_no in 2:
		for i in seats.size():
			if not taken.has(i) and seats[i].team == team:
				seat = i
				break
		if seat >= 0:
			break
		team = 1 - team # that team is full of humans: the other one
	if seat < 0:
		transport.send(c.peer, NetProtocol.refused(NetProtocol.REFUSED_FULL))
		return
	c.seat = seat
	c.seated_tick = tick
	c.test_killed = false
	c.last_seq = 0
	c.pending.clear()
	c.events.clear()
	c.sim = NetSim.Seat.new()
	var unit := seats[seat]
	Moves.of(unit).clear() # no roll or climb left over from the last human in this seat
	var brain := unit.get_node_or_null("BotBrain") as BotBrain
	if brain:
		brain.set_physics_process(false)
	unit.character_name = c.player_name
	BotTag.set_human(unit, true)
	for weapon in unit.weapons:
		weapon.ray_resolver = lag.resolve
	_place_for_test(unit)
	transport.send(c.peer, MatchModes.packet(MatchModes.active_id())) # before WELCOME: the client loads the map in this mode
	transport.send(c.peer, NetProtocol.welcome(seat, match_id, tick, TICK_RATE, SNAP_EVERY, String(MapRegistry.active().id)))
	_roster_changed()
	_say("%s took seat %d (%s, was %s)" % [c.player_name, seat, "blue" if unit.team == 0 else "red", _bot_names[unit]])
	_report({"event": "seated", "peer": c.peer, "name": c.player_name, "seat": seat, "team": unit.team, "bot": _bot_names[unit]})

# The client is gone: its body goes back to its bot
func _drop(peer: int) -> void:
	if not clients.has(peer):
		return
	var c: Client = clients[peer]
	clients.erase(peer)
	guard.forget(peer, seats[c.seat] if c.seat >= 0 and c.seat < seats.size() and is_instance_valid(seats[c.seat]) else null)
	if c.seat >= 0 and c.seat < seats.size() and is_instance_valid(seats[c.seat]):
		var unit := seats[c.seat]
		unit.character_name = _bot_names[unit]
		BotTag.set_human(unit, false)
		for weapon in unit.weapons:
			weapon.ray_resolver = Callable()
			weapon.spread_rng = null
		unit.gun_side = 1.0 # R3: a bot fires from the right, whatever shoulder the client left on
		var brain := unit.get_node_or_null("BotBrain") as BotBrain
		if brain and not str(options.get("bots", "")) == "idle":
			brain.reset()
			brain.set_physics_process(true)
		_say("%s left; seat %d is %s again" % [c.player_name, c.seat, unit.character_name])
		_report({"event": "left", "peer": peer, "seat": c.seat, "bot": unit.character_name, "shots": c.shots, "hits": c.hits, "gaps": c.gaps})
		_roster_changed()

# ---- snapshots ---------------------------------------------------------------------------

func _on_unit_killed(victim: BaseCharacter, killer: BaseCharacter, is_headshot: bool) -> void:
	_event_id += 1
	_shared_events.append([tick + RELIABLE_SNAPS * SNAP_EVERY, {"type": NetProtocol.EV_KILL, "id": _event_id,
		"victim": seats.find(victim), "killer": seats.find(killer) if killer else NetProtocol.NO_UNIT, "headshot": is_headshot}])

func _on_shot(from: Vector3, to: Vector3, normal: Vector3, surface: WeaponBase.Surface, is_blazing: bool, unit_id: int) -> void:
	_shots.append({"type": NetProtocol.EV_SHOT, "shooter": unit_id, "surface": int(surface), "blazing": is_blazing, "to": to, "normal": normal, "from": from})

func _send_snapshots() -> void:
	_snap_count += 1
	_shared_events = _shared_events.filter(func(e: Array) -> bool: return e[0] > tick)
	_shared_events.append_array(RoleNet.server_events(seats, tick, RELIABLE_SNAPS * SNAP_EVERY)) # roles, tools set down, spots (scripts/roles/)
	_shared_events.append_array(ClipNet.server_events(self)) # feature clips2, 180: a tool clip on every peer (scripts/clips/)
	var units: Array = []
	for i in seats.size():
		var u := seats[i]
		if not is_instance_valid(u):
			continue
		var weapon := u.current_weapon
		var bits := 0
		bits |= NetProtocol.U_ALIVE if not u.health_component.is_dead else 0
		bits |= NetProtocol.U_FLOOR if u.is_on_floor() else 0
		bits |= NetProtocol.U_RELOADING if weapon and weapon.is_reloading else 0
		bits |= NetProtocol.U_BURNING if u.is_burning() else 0
		bits |= NetProtocol.U_BANDAGING if u.is_bandaging() else 0
		bits |= NetProtocol.U_BLAZING if u.is_blazing_active() else 0
		var human := _client_of(i)
		if human:
			bits |= NetProtocol.U_HUMAN
			bits |= NetProtocol.U_ADS if human.sim.ads_blend > 0.5 else 0
		units.append({"id": i, "bits": bits, "weapon": u.current_weapon_index, "pos": u.global_position, "yaw": u.rotation.y,
			"pitch": u.get_meta(UnitState.META_PITCH, 0.0), "hp": u.health_component.current_hp,
			"pose": Crouch.pose_of(Moves.of(u)) if u.has_meta(Moves.META) else NetProtocol.POSE_STAND})
		CartNet.put_pose(units.back(), u) # a cart rider's pose, 4-6 (scripts/vehicles/cart_net.gd)
	var flags: Array = []
	for f in NetBoot.flags_in_order(get_tree()):
		flags.append([int(f.current_owner), f.is_contested, f.capture_progress])
	var scores: Array = []
	if _snap_count % SCORES_EVERY_SNAPS == 0:
		for i in seats.size():
			var s: GameManager.Score = _gm.scores.get(seats[i])
			if s:
				scores.append([i, s.kills, s.deaths, s.flags])
	var state := {"blue": _gm.blue_tickets, "red": _gm.red_tickets, "over": _gm.is_game_over, "draw": _gm.is_draw,
		"winner_blue": _gm.winner_is_blue, "flags": flags, "units": units, "events": _shared_events.map(func(e: Array) -> Dictionary: return e[1]) + CartNet.snapshot_events(self) + SiegeNet.snapshot_events(self), # + the carts (50-59, scripts/vehicles/cart_net.gd)
		"scores": scores}
	var shared := NetProtocol.snapshot_shared(state)
	var cull := NetCull.of(self) # feature rooms5: rule 5, each client gets only what it may know (scripts/cheat/net_cull.gd)
	if cull:
		cull.begin(state, shared)
	var match_ms := roundi(_gm.match_time * 1000.0)
	for c: Client in clients.values():
		if c.seat < 0:
			continue
		c.events = c.events.filter(func(e: Array) -> bool: return e[0] > tick)
		var own := _own_state(c)
		var events: Array = c.events.map(func(e: Array) -> Dictionary: return e[1])
		for shot: Dictionary in _shots:
			if shot.shooter != c.seat:
				events.append(shot)
		transport.send(c.peer, NetProtocol.snapshot(match_id, tick, c.last_seq, match_ms, cull.shared_for(c) if cull else shared, own, events), true)
	_shots.clear()
	if tick % ROSTER_EVERY_TICKS == 0:
		_send_roster()

func _own_state(c: Client) -> Dictionary:
	var u := seats[c.seat]
	var w := u.current_weapon
	var ammo: Array = []
	for weapon in u.weapons:
		ammo.append(weapon.current_ammo)
	return {"vel": u.velocity, "coyote": u._coyote_timer, "jump_buffer": u._jump_buffer_timer, "was_on_floor": u._was_on_floor,
		"weapon": u.current_weapon_index, "ammo": ammo, "reloading": w.is_reloading if w else false,
		"reload_left": w.reload_timer if w and w.is_reloading else 0.0, "cooldown": w.fire_cooldown if w else 0.0,
		"bloom": w.continuous_shots if w else 0.0, "bandage_cd": maxf(0.0, u.bandage_cooldown_timer),
		"blazing_cd": maxf(0.0, u.blazing_cooldown_timer), "blazing_left": maxf(0.0, u.blazing_active_timer),
		"respawn_left": _gm.respawn_time_left(u)}

func _client_of(seat: int) -> Client:
	for c: Client in clients.values():
		if c.seat == seat:
			return c
	return null

func _roster_changed() -> void:
	_roster_version += 1
	_send_roster()

func _send_roster() -> void:
	var rows: Array = []
	for i in seats.size():
		if is_instance_valid(seats[i]):
			rows.append({"id": i, "team": int(seats[i].team), "human": _client_of(i) != null, "name": seats[i].character_name})
	var bytes := NetProtocol.roster(_roster_version, rows)
	for c: Client in clients.values():
		if c.seat >= 0:
			transport.send(c.peer, bytes)

# ---- measuring ---------------------------------------------------------------------------

func _report_stats() -> void:
	var cpu := _cpu_seconds()
	var now_us := Time.get_ticks_usec()
	var vcpu := -1.0
	if not _cpu_mark.is_empty() and cpu >= 0.0:
		vcpu = (cpu - _cpu_mark[1]) / maxf(1e-6, (now_us - _cpu_mark[0]) / 1e6)
	_cpu_mark = [now_us, cpu]
	var sorted_ms := _tick_ms.duplicate()
	sorted_ms.sort()
	var mean_ms := 0.0
	for ms in _tick_ms:
		mean_ms += ms
	mean_ms /= maxf(1.0, _tick_ms.size())
	var peers := {}
	for c: Client in clients.values():
		peers[str(c.peer)] = {"seat": c.seat, "name": c.player_name, "last_seq": c.last_seq, "shots": c.shots, "hits": c.hits, "gaps": c.gaps,
			"channel": transport.channel_of(c.peer),
			"bytes": transport.stats.get(c.peer, {}), "guard": guard.row(c.peer)}
		NetCull.audit_into(self, c.seat, peers[str(c.peer)]) # feature rooms5: rule 5's audit (net_session)
	# cpu_ms_per_tick is the honest cost (CPU time, from /proc); tick_ms is the physics frame's wall time, which other
	# programs on the machine stretch
	_report({"event": "stats", "tick": tick, "match_id": match_id, "tick_ms_mean": mean_ms, "cpu_ms_per_tick": vcpu * 1000.0 / TICK_RATE if vcpu >= 0.0 else -1.0,
		"match_s": _gm.match_time if _gm != null and is_instance_valid(_gm) else -1.0, "match_cpu_s": cpu - _cpu_at_bind if cpu >= 0.0 else -1.0,
		"over": _gm != null and is_instance_valid(_gm) and _gm.is_game_over,
		"tick_ms_p95": sorted_ms[int(sorted_ms.size() * 0.95)] if not sorted_ms.is_empty() else 0.0, "vcpu": vcpu, "peers": peers,
		"own_ms_per_tick": _own_ms_per_tick(),
		"rtc_log": transport.rtc_log.slice(-12),
		"lag_rewound": lag.rewound, "lag_clamped": lag.clamped, "refused_connects": guard.refused_connects, "rewind_ms_p50": _rewind_ms(0.5), "rewind_ms_p90": _rewind_ms(0.9), "rewind_ms_p95": _rewind_ms(0.95), "rewind_ms_p99": _rewind_ms(0.99),
		"tick_gap_ms_max": _tick_gap_max, "rewind_hist": _rewind_hist(), "mem_mb": _memory_mb(),
		"objects": Performance.get_monitor(Performance.OBJECT_COUNT), "nodes": Performance.get_monitor(Performance.OBJECT_NODE_COUNT), "resources": Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT), "static_mb": Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0, # feature leaks
		"humans": clients.values().filter(func(x: Client) -> bool: return x.seat >= 0).size(),
		"brains_on": seats.filter(func(u: BaseCharacter) -> bool: return is_instance_valid(u) and u.has_node("BotBrain") and u.get_node("BotBrain").is_physics_processing()).size(),
		"positions": seats.map(func(u: BaseCharacter) -> Array: return [u.global_position.x, u.global_position.y, u.global_position.z] if is_instance_valid(u) and u.is_inside_tree() else [])})
	_window.tick_p95 = maxf(_window.tick_p95, sorted_ms[int(sorted_ms.size() * 0.95)] if not sorted_ms.is_empty() else 0.0)
	_window.tick_gap = maxf(_window.tick_gap, _tick_gap_max)
	if vcpu >= 0.0:
		_window.vcpu += vcpu
		_window.vcpu_n += 1
	_tick_ms.clear()
	_tick_gap_max = 0.0

# The netcode's own wall milliseconds a tick since the last report, by part (the rest of a tick is the match itself:
# bots, bodies, flags)
func _own_ms_per_tick() -> Dictionary:
	var out := {}
	for part: String in _spent:
		out[part] = _spent[part] / 1000.0 / REPORT_EVERY_TICKS
		_spent[part] = 0
	return out

# rewinds asked for, in 20 ms bins
func _rewind_hist() -> Dictionary:
	var bins := {}
	for t in lag.rewind_ticks:
		var b := str(int(t * 1000.0 / TICK_RATE / 20.0) * 20)
		bins[b] = bins.get(b, 0) + 1
	return bins

func _rewind_ms(share: float) -> float:
	if lag.rewind_ticks.is_empty():
		return -1.0
	var sorted_ticks := lag.rewind_ticks.duplicate()
	sorted_ticks.sort()
	return sorted_ticks[int((sorted_ticks.size() - 1) * share)] * 1000.0 / TICK_RATE

# CPU seconds this process has used (Linux /proc; -1 where there is none)
## One console line while anyone is connected (Railway keeps the console): the server's own health over the window,
## then each player as its client sees it. Read together they tell where lag comes from: a slow server shows in the
## tick numbers; a slow laptop in a low fps; a bad line in a high ping with a good fps, long silences, lost commands.
func _log_stats() -> void:
	if clients.is_empty():
		_window = {"tick_p95": 0.0, "tick_gap": 0.0, "vcpu": 0.0, "vcpu_n": 0}
		return
	var line := "stats %d s: tick p95 %.1f ms, longest gap %.0f ms, %.2f vCPU, %d MB" % [_stats_log_ticks / TICK_RATE, _window.tick_p95,
		_window.tick_gap, _window.vcpu / maxf(1.0, _window.vcpu_n), roundi(_memory_mb())]
	for c: Client in clients.values():
		line += " | %s: ping %s, %s fps (low %s), silent %.0f ms, lost %d" % [c.player_name if c.player_name != "" else "peer %d" % c.peer,
			"%d ms" % c.rtt_ms if c.rtt_ms >= 0 else "--", c.fps if c.fps >= 0 else "--", c.fps_low if c.fps_low >= 0 else "--",
			c.silence_ms, c.gaps - c.gaps_logged]
		c.fps_low = c.fps
		c.silence_ms = 0.0
		c.gaps_logged = c.gaps
	_say(line)
	_window = {"tick_p95": 0.0, "tick_gap": 0.0, "vcpu": 0.0, "vcpu_n": 0}

## The process's resident memory in MB (what the host bills and kills on), from /proc; Godot's own count elsewhere
static func _memory_mb() -> float:
	var f := FileAccess.open("/proc/self/status", FileAccess.READ)
	while f != null and not f.eof_reached():
		var row := f.get_line()
		if row.begins_with("VmRSS:"):
			return row.split(" ", false)[1].to_float() / 1024.0
	return OS.get_static_memory_usage() / 1048576.0

static func _cpu_seconds() -> float:
	var f := FileAccess.open("/proc/self/stat", FileAccess.READ)
	if f == null:
		return -1.0
	var fields := f.get_line().split(") ", false, 1) # a /proc file reports size 0: read the line, not the "whole file"
	if fields.size() < 2:
		return -1.0
	var rest := fields[1].split(" ")
	# after the ")": state is field 0, utime field 11, stime field 12 (in clock ticks, 100 a second on Linux)
	return (rest[11].to_float() + rest[12].to_float()) / 100.0

func _report(row: Dictionary) -> void:
	if _report_file == null:
		return
	if safety:
		safety.label_row(row)
	row["ms"] = Time.get_ticks_msec()
	_report_file.store_line(JSON.stringify(row))
	_report_file.flush()

func _say(text: String) -> void:
	print_rich("[net server] " + text)

# Nobody looks at a server: the models, their clips and hand IK, the weapon effects, the birds and the screens
# stop processing (the rules never read them; signals still reach them). The hit boxes are not part of the model.
# The killcam, the finish replay and the 10 s replay ring behind them leave the match (a recording of the whole
# match, asked with record=<path>, stays and so do its two readers).
func _lean(main: Node) -> void:
	lean = true
	var recorder := main.get_node_or_null("ReplayRecorder") as ReplayRecorder
	if recorder == null or not recorder.full_match():
		for node_name in VIEWER_ONLY_NODES:
			var viewer := main.get_node_or_null(node_name)
			if viewer:
				viewer.queue_free()
	for unit in seats:
		if unit.visual:
			unit.visual.process_mode = Node.PROCESS_MODE_DISABLED
			unit.visual.silent = true # a sound played under a disabled node is never cleaned up (Godot 4.3): 75 MB a minute
		for weapon in unit.weapons:
			for child in weapon.get_children():
				if child is WeaponFX:
					child.process_mode = Node.PROCESS_MODE_DISABLED
					child.enabled = false # silent and invisible: its sounds would pile up like the voice's
	for path in ["HUD", "CombatFX", "TouchControls", "FeelLayer"]:
		var node := main.get_node_or_null(path)
		if node:
			node.process_mode = Node.PROCESS_MODE_DISABLED
	for node in main.find_children("*", "Node3D", true, false):
		if node is Wildlife:
			node.process_mode = Node.PROCESS_MODE_DISABLED

# ---- test switches (tests/suites/net_*.gd) -----------------------------------------------

func _apply_test_options() -> void:
	if str(options.get("bots", "")) == "idle":
		for unit in seats:
			var brain := unit.get_node_or_null("BotBrain") as BotBrain
			if brain:
				brain.set_physics_process(false)
	if str(options.get("immortal", "0")) == "1":
		for unit in seats:
			unit.health_component.max_hp = 1.0e6
			unit.health_component.current_hp = 1.0e6

# test_kill=<seconds>: that long after a human is seated an enemy unit kills it, once (the client's death, killcam
# and respawn are then on a clock a test can read)
func _kill_for_test(after_seconds: float) -> void:
	if _gm.is_game_over:
		return
	for c: Client in clients.values():
		if c.seat < 0 or c.test_killed or tick - c.seated_tick < int(after_seconds * TICK_RATE):
			continue
		var unit := seats[c.seat]
		if unit.health_component.is_dead:
			continue
		var enemies := seats.filter(func(u: BaseCharacter) -> bool: return is_instance_valid(u) and u.team != unit.team and not u.health_component.is_dead)
		if enemies.is_empty():
			continue
		c.test_killed = true
		unit.health_component.take_damage(unit.health_component.current_hp + 1.0, false, enemies[0])
		_report({"event": "test_kill", "seat": c.seat, "by": seats.find(enemies[0]), "match_s": _gm.match_time})

# place_blue=x,z,yaw_deg / place_red=...: a test stands each team's human on a known spot
func _place_for_test(unit: BaseCharacter) -> void:
	var key := "place_blue" if unit.team == BaseCharacter.Team.BLUE else "place_red"
	if not options.has(key):
		return
	var v := str(options[key]).split(",")
	if v.size() < 2:
		return
	var x := v[0].to_float()
	var z := v[1].to_float()
	var from := Vector3(x, 40.0, z)
	var ground := unit.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, Vector3(x, -10.0, z), 1))
	unit.global_position = Vector3(x, (ground.position.y if not ground.is_empty() else 0.0) + 0.05, z)
	unit.velocity = Vector3.ZERO
	if v.size() >= 3:
		unit.rotation.y = deg_to_rad(v[2].to_float())

## Runs after every other node's _physics_process in the tick and closes it
class _EndOfTick extends Node:
	var server: NetServer = null

	func _ready() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS
		process_physics_priority = 1000

	func _physics_process(_delta: float) -> void:
		if server.tick > 0:
			server.end_of_tick()

func _exit_tree() -> void:
	if _quitting:
		return
	_quitting = true
	transport.close()
