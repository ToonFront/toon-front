class_name NetClient
extends Node
# A player's end of an online match. It shows the server's match and decides nothing in it:
#   - the own unit: every physics tick the input becomes a NetCmd; the client runs it at once (NetSim.step, the
#     server's own code: prediction), keeps it, and sends it with the two before it (a lost packet costs nothing).
#     A snapshot says which command the server ran last and where that left the unit; a different answer puts the
#     unit there and runs the commands still unanswered again (reconciliation). The model and the camera glide over
#     a small correction instead of jumping.
#   - every other unit: a puppet (UnitState.apply) drawn INTERP_MS in the past, between the two snapshots around
#     that time. A shot names those two snapshots, so the server tests it against the same picture.
#   - the own shot: flash, tracer, sound and recoil at once; the hit marker and the damage only when the server
#     confirms the hit.
# The map is the server's: WELCOME names it, and the client loads that map before it draws a unit (its own
# setting and the rotation do not count online). The match clock runs locally between snapshots, so the replay
# ring, the killcam and the respawn countdown read a smooth time.
# It lives under the tree root: a new match reloads the scene and the connection stays.

const DEFAULT_INTERP_MS: float = 100.0
const PING_EVERY_MS: float = 500.0
const LOST_AFTER_MS: float = 3000.0
## A seated client lost this long goes back to the door (lane websoak: a dropped tab sat in a dead match for 29 min)
const HOME_AFTER_LOST_MS: float = 10000.0
## Predictions kept with no ack (10 s at 60 Hz): after a loss no ack comes, and one entry a tick piled up
const PREDICT_KEEP: int = 600
const SMOOTH_SECONDS: float = 0.1 # a correction glides out over about this long
const SNAP_DISTANCE: float = 2.0 # a correction this large is a teleport (respawn): no glide
const CORRECT_ABOVE_M: float = 0.01 # under this the prediction is right (the wire rounds positions to 4 mm)
const SNAP_BUFFER: int = 40
const REPORT_EVERY_MS: float = 1000.0
const STALL_MS: float = 100.0
const MAX_CMDS_PER_PACKET: int = 12
const CLOCK_SNAP_S: float = 0.25 # the local match clock is set to the server's when it is further off than this

## The newest snapshot's own row is about to be applied, whichever pump took it in (a test probe reads the
## prediction for `ack` here, before _own() erases it: tests/lib/cart_net_probe.gd)
signal own_snapshot(ack: int)

var transport := NetTransport.new()
var url: String = ""
var player_name: String = "Player"
var team_wish: int = 255
var options: Dictionary = {}
var interp_ms: float = DEFAULT_INTERP_MS

var seat: int = -1
var match_id: int = -1
## The map the server plays (an id of MapRegistry; "" until WELCOME)
var server_map: String = ""
var tick_rate: int = 60
## Round trip in ms (smoothed), -1 until the first answer
var rtt_ms: float = -1.0
var lost: bool = false
var refusal: int = -1 # feature rooms: the last REFUSED reason (the front door reads a refusal by pool)

var main: Node = null
var gm: GameManager = null
var player: Player = null
## unit id -> BaseCharacter (the own unit is a Player, the rest are puppets)
var units: Dictionary = {}

# prediction
var _seq: int = 0
var _sent: Array = [] # the last NetCmds, oldest first
var _predicted: Dictionary = {} # seq -> {pos, vel, ammo, weapon}
var _acked: int = 0
var _sim := NetSim.Seat.new()
var _smooth: Vector3 = Vector3.ZERO # what the model and camera are drawn off the body, in world space
var _model_rest: Vector3 = Vector3.ZERO
var _pivot_rest: Vector3 = Vector3.ZERO
var _last_drawn: Vector3 = Vector3.INF
var _last_frame_us: int = 0
var _unsent: int = 0 # commands made since the last packet left
var _last_frame_gap_ms: float = 0.0 # how long the last drawn frame took to come (a frozen process shows here)
var _motion_since_draw: Vector3 = Vector3.ZERO # the own unit's predicted steps since the last frame was drawn

# interpolation
var _snaps: Array = [] # [{tick, units: {id: state}}] oldest first
var _latest_tick: int = -1
var _clock_offset: float = 0.0 # server tick = now_ms * tick_rate / 1000 + offset
var _clock_set: bool = false
var _clock_samples: Array = []
var _held_flags: Array = [] # flags held by blue and red, as last told to the HUD
var _own_pending: Array = [] # the newest snapshot's own row, own section and ack, for the next physics tick
var _view: Array = [0, 0, 0]
var _pending_shots: Array = [] # [tick, event]: drawn when the picture reaches them
var _placed: Dictionary = {} # unit id -> true once a snapshot has put it in the world (not `visible`: the killcam
# and the finish replay hide the live units while they run)
var _shown_alive: Dictionary = {} # unit id -> alive as last drawn (a puppet's return is announced once)

var _roster: Dictionary = {} # id -> {team, human, name}
var _seen_events: Dictionary = {} # event id -> true
var _last_ping_ms: float = 0.0
var _last_snap_ms: float = 0.0
var _lost_ms: float = -1.0 # when a seated client got lost (-1: not lost, or lost at a refusal)
var _hud: NetHud = null
var _said_hello: bool = false
var _pilot: NetPilot = null

# measurements (tests read the report file)
var stats := {"pred_err": [], "display_err": [], "max_snap": 0.0, "corrections": 0, "replayed": 0, "snaps": 0, "shots": 0,
	"screen_hits": 0, "confirmed": 0, "confirmed_on_screen": 0, "confirmed_off_screen": 0, "kills_seen": 0, "frame_gap_max_ms": 0.0,
	"view_gaps": {}, "screen_hits_smooth": 0, "confirmed_smooth": 0, "big_errors": 0,
	"killcams_started": 0, "killcams_ended": 0, "killcam_live_drawn_max": 0, "own_deaths": 0, "own_respawns": 0}
var _killcam: Killcam = null
var _screen_hit_seqs: Dictionary = {} # seq -> unit id the client saw its round strike
var _shot_ms: Dictionary = {} # seq -> when that command fired (the hit marker's delay is measured from here)
var _confirm_ms: Array = [] # ms from a shot (flash, tracer and recoil are drawn then) to the server's confirmation
var _report_file: FileAccess = null
var _last_report_ms: float = 0.0
var _joined_ms: float = 0.0

func _init(opts: Dictionary = {}) -> void:
	options = opts
	name = "NetClient"
	url = str(opts.get("connect", ""))
	player_name = str(opts.get("name", "Player"))
	team_wish = {"blue": 0, "red": 1}.get(str(opts.get("team", "")), 255)
	interp_ms = float(opts.get("interp_ms", DEFAULT_INTERP_MS))
	var spec := str(opts.get("netsim", ""))
	var friendly := NetConditions.spec_from_options(opts) # lag=150 jitter=20 loss=2: a bad line to play on by hand
	if friendly != "":
		spec = friendly
	transport.up.configure(spec)
	transport.down.configure(spec)
	transport.up.configure(str(opts.get("netsim_up", "")))
	transport.down.configure(str(opts.get("netsim_down", "")))
	transport.use_webrtc = str(opts.get("transport", "auto")) != "ws" # transport=ws: never offer WebRTC
	transport.ice_servers = NetTransport.ice_from_options(opts)
	transport.rtc_debug = str(opts.get("rtc_debug", "0")) == "1"
	transport.rtc_timeout_ms = float(opts.get("rtc_timeout_ms", NetTransport.RTC_OPEN_TIMEOUT_MS))
	if opts.has("pilot"):
		_pilot = NetPilot.new(str(opts["pilot"]), int(opts.get("pilot_seed", 1)))

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_physics_priority = -1000
	if DisplayServer.get_name() == "headless":
		Engine.max_fps = 120 # a test client has no vsync to wait for: do not spin a core drawing nothing
	if str(options.get("report", "")) != "":
		_report_file = FileAccess.open(str(options["report"]), FileAccess.WRITE)
	if OS.has_feature("editor") and str(options.get("probe", "")).begins_with("res://tests/"):
		add_child(load(str(options["probe"])).new()) # a test's probe inside a real client: the editor binary only
	if options.has("quit_after"): # a test's client leaves (politely) after this long
		get_tree().create_timer(float(options["quit_after"]), true).timeout.connect(_quit)
	_connect()

func _quit() -> void:
	_report_stats()
	leave()
	get_tree().quit()

func _connect() -> void:
	lost = false
	seat = -1
	_said_hello = false
	var err := transport.connect_to(url, str(options.get("tls_ca", "")))
	_report({"event": "connecting", "url": url, "error": err})
	_last_snap_ms = NetTransport.now_ms()

## What the HUD adds after the ping: the simulated line when one is on (so a tester knows the lag is made)
func line_note() -> String:
	var up := transport.up
	if up.is_clean() and transport.down.is_clean():
		return ""
	return "  (simulated: +%d ms, +/-%d ms, %s %% loss)" % [roundi(up.latency_ms + transport.down.latency_ms), roundi(up.jitter_ms), str(snappedf(up.loss * 100.0, 0.1))]

## Leaves the server politely (the seat goes back to its bot at once)
func leave() -> void:
	transport.send(NetTransport.SERVER_PEER, NetProtocol.bye())
	transport.poll_out()
	RoomRejoin.linger(transport) # feature rooms5: a BYE that reaches the server with the close frame is lost (a drop)
	transport.close()

## A match scene is up (the first, or the next after a reload)
func bind_match(scene: Node) -> void:
	main = scene
	gm = scene.get_node("GameManager") as GameManager
	units.clear()
	player = null
	_snaps.clear()
	_clock_samples.clear()
	_own_pending = []
	_held_flags = []
	_latest_tick = -1
	_predicted.clear()
	_sent.clear()
	_pending_shots.clear()
	_placed.clear()
	_shown_alive.clear()
	_smooth = Vector3.ZERO
	if _wrong_map():
		# the scene came up on another map (Play Again rotates, a setting names one): the server's map, at once
		_load_server_map.call_deferred()
		return
	for f in NetBoot.flags_in_order(get_tree()):
		(f as CapturePoint).set_process(false) # the server's flags: the snapshot sets them
	_killcam = scene.get_node_or_null("Killcam") as Killcam
	if _killcam:
		_killcam.started.connect(func() -> void: stats.killcams_started += 1)
		_killcam.ended.connect(func(_skipped: bool) -> void: stats.killcams_ended += 1)
	CullView.watch(scene, self) # feature rooms5: a replay's end redraws exactly the units the snapshot placed (rule 5)
	gm.unit_killed.connect(func(victim: BaseCharacter, _killer: BaseCharacter, _headshot: bool) -> void:
		if victim == player:
			stats.own_deaths += 1)
	gm.unit_respawned.connect(func(unit: BaseCharacter) -> void:
		if unit == player:
			stats.own_respawns += 1)
	var hud := scene.get_node_or_null("HUD")
	if hud:
		_hud = NetHud.new()
		hud.add_child(_hud)
		_hud.bind(self)
	if transport.state() == NetTransport.State.CONNECTED and seat >= 0:
		_build_roster()

# ---- the loop ----------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if main != null and (not is_instance_valid(main) or not main.is_inside_tree()):
		return # the bound match left the tree (go_home, a reload): its units are not ours to touch until bind_match
	_pump()
	if gm != null and is_instance_valid(gm) and _latest_tick >= 0 and not gm.is_game_over:
		gm.match_time += delta # between snapshots the match clock runs here (_match_state keeps it on the server's)
	if not _own_pending.is_empty() and player and is_instance_valid(player):
		own_snapshot.emit(_own_pending[2])
		_own(_own_pending[0], _own_pending[1], _own_pending[2])
	_own_pending = []
	var now := NetTransport.now_ms()
	if transport.state() == NetTransport.State.CONNECTED:
		if not _said_hello:
			_said_hello = true
			# the session tag first: a ban for this match or room holds on it (scripts/safety/moderation.gd)
			transport.send(NetTransport.SERVER_PEER, NetProtocol.guest_tag(Moderation.guest_tag()))
			FrontNet.before_hello(self) # a party link asks for its party's side first (scripts/front/front_net.gd)
			InputPool.before_hello(self) # feature rooms: my input pool (D21, scripts/net/input_pool.gd)
			RoomList.before_hello(self) # feature rooms3: a private room (make=1) or a room's code (room=), scripts/rooms/room_list.gd
			transport.send(NetTransport.SERVER_PEER, NetProtocol.hello(player_name, team_wish, roundi(interp_ms)))
		if now - _last_ping_ms >= PING_EVERY_MS:
			_last_ping_ms = now
			transport.send(NetTransport.SERVER_PEER, NetProtocol.ping(int(now) & 0x7FFFFFFF, roundi(rtt_ms), roundi(Engine.get_frames_per_second())), true)
	var gone := transport.state() == NetTransport.State.CLOSED or (seat >= 0 and now - _last_snap_ms > LOST_AFTER_MS)
	if gone and not lost:
		lost = true
		_lost_ms = now if seat >= 0 else -1.0
		_report({"event": "lost"})
		if _hud:
			_hud.show_lost("Connection lost - back to the menu in %d s" % roundi(HOME_AFTER_LOST_MS / 1000.0) if seat >= 0 else "Connection lost")
	if lost and _lost_ms >= 0.0 and now - _lost_ms > HOME_AFTER_LOST_MS and is_inside_tree():
		_lost_ms = -1.0
		_report({"event": "lost_home", "seat": seat, "match_id": match_id})
		FrontDoor.go_home(get_tree())
	transport.poll_out()
	if _report_file and now - _last_report_ms >= REPORT_EVERY_MS:
		_last_report_ms = now
		_report_stats()

func _process(delta: float) -> void:
	if main != null and (not is_instance_valid(main) or not main.is_inside_tree()):
		return # as in _physics_process (feature frontdoor, 2026-11-23)
	var now_us := Time.get_ticks_usec()
	if _last_frame_us > 0:
		var gap_ms := (now_us - _last_frame_us) / 1000.0
		stats.frame_gap_max_ms = maxf(stats.frame_gap_max_ms, gap_ms)
		_last_frame_gap_ms = gap_ms
	_last_frame_us = now_us
	_flush_commands()
	_pump() # every frame, not only every tick: a packet waits less for the loop than for the 60 Hz clock
	_draw_others()
	_draw_own(delta)
	if _killcam and is_instance_valid(_killcam) and _killcam.active:
		# while the killcam plays, the live match stays out of sight behind it
		stats.killcam_live_drawn_max = maxi(stats.killcam_live_drawn_max, _units_drawn())

func _pump() -> void:
	transport.poll()
	for packet in transport.receive():
		_handle(packet[1])
	transport.poll_out()

# ---- packets -----------------------------------------------------------------------------

func _handle(bytes: PackedByteArray) -> void:
	if bytes.is_empty():
		return
	var buf := NetProtocol.reader(bytes)
	match buf.get_u8():
		NetProtocol.WELCOME:
			var w := NetProtocol.read_welcome(buf)
			tick_rate = w.tick_rate
			_on_welcome(w.seat, w.match_id, w.map)
		NetProtocol.MODE:
			MatchModes.on_server_packet(buf)
		NetProtocol.REFUSED:
			var reason := buf.get_u8()
			refusal = reason # feature rooms
			var scope := buf.get_u8() if buf.get_available_bytes() > 0 else NetProtocol.SCOPE_NOW
			_refuse(Moderation.refusal_text(reason, scope)) # a removal says why, for how long and how to appeal
			match_id = -1 # a snapshot still on its way must not hide the reason
			Moderation.fit_notice(_hud)
			_report({"event": "refused", "reason": reason, "scope": scope, "text": Moderation.refusal_text(reason, scope),
				"shown": _hud.lost_label.text if _hud and _hud.lost_panel.visible else ""})
		NetProtocol.REPORT_ACK:
			Moderation.on_ack(NetProtocol.read_report_ack(buf))
		NetProtocol.ROSTER:
			var r := NetProtocol.read_roster(buf)
			_roster.clear()
			for row: Dictionary in r.rows:
				_roster[row.id] = row
			_build_roster()
		NetProtocol.SNAP:
			_on_snapshot(NetProtocol.read_snapshot(buf))
		NetProtocol.ARC:
			ArcNet.receive(main, buf, match_id)
		NetProtocol.PONG:
			var sample := NetTransport.now_ms() - float(buf.get_u32())
			if sample >= 0.0 and sample < 10000.0:
				rtt_ms = sample if rtt_ms < 0.0 else lerpf(rtt_ms, sample, 0.25)
		CommanderWire.LINE:
			CommanderWire.receive(main, bytes)
		RoomList.ROOM_CODE: # feature rooms3: the room's code, its link
			RoomList.code = RoomList.read_code(buf)
		EscortNet.PACKET: # escort (feature escort, 150-159)
			EscortNet.receive(main, buf, match_id)
		WagonNet.PACKET: # the comeback wagon (feature escort, 151)
			WagonNet.receive(main, buf, match_id)
		var kind: # the front door's packets, ids 80-89 (scripts/front/front_net.gd)
			FrontNet.on_client_packet(self, kind, buf)

func _refuse(text: String) -> void:
	lost = true
	seat = -1
	if _hud:
		_hud.show_lost(text)

func _wrong_map() -> bool:
	return server_map != "" and (String(MapRegistry.active().id) != server_map or MatchModes.wrong_mode())

# The scene again, on the server's map (Main loads MapRegistry.active() when it is built)
func _load_server_map() -> void:
	MapRegistry.select(StringName(server_map))
	units.clear()
	player = null
	gm = null
	_snaps.clear()
	_own_pending = []
	get_tree().paused = false
	get_tree().reload_current_scene() # bind_match runs again with the fresh scene

func _on_welcome(new_seat: int, new_match: int, map_id: String = "") -> void:
	var first := match_id < 0
	var next_match := not first and new_match != match_id
	if map_id != "" and MapRegistry.get_def(StringName(map_id)) == null:
		_report({"event": "unknown_map", "map": map_id})
		_refuse("The server plays a map this game does not have (%s)" % map_id)
		return
	server_map = map_id
	seat = new_seat
	match_id = new_match
	_joined_ms = NetTransport.now_ms()
	# the lost clock starts at the seat, not at the connect: a hosted server that wakes from sleep takes seconds to say
	# WELCOME, and that wait counted as silence ("Connection lost" for a second, then the game went on)
	_last_snap_ms = _joined_ms
	# a new seat starts a new count: the server's knows nothing older
	_seq = 0
	_acked = 0
	_unsent = 0
	_sent.clear()
	_predicted.clear()
	_report({"event": "welcome", "seat": seat, "match_id": match_id, "map": server_map, "was_on": String(MapRegistry.active().id)})
	if main == null:
		return # the front door holds the connection until WELCOME, then loads the match on the server's map
	if next_match or _wrong_map():
		# a new match, or a map this scene is not: the scene again. The old scene's units are let go of at once,
		# they leave the tree before the next scene binds
		_load_server_map()
		return
	_build_roster()

# Makes the units the roster names: the own seat a Player, the others puppets
func _build_roster() -> void:
	if gm == null or not is_instance_valid(gm) or seat < 0 or _roster.is_empty():
		return
	for id: int in _roster:
		var row: Dictionary = _roster[id]
		var unit: BaseCharacter = units.get(id)
		var own := id == seat
		if unit and is_instance_valid(unit) and ((unit is Player) != own or int(unit.team) != row.team):
			_forget(unit)
			units.erase(id)
			unit.queue_free()
			unit = null
		if unit == null:
			unit = _spawn(id, row, own)
		unit.set_meta(&"roster", row) # seat, human and the server's name, for the safety menu (scripts/safety/)
		unit.character_name = StreamerMode.own(row.name) if own else Moderation.shown_name(row.name) # a muted player's name stays hidden here; streamer mode hides the others
		BotTag.set_human(unit, row.human) # the server's flag: the BOT tag (B12) is never the client's to set

func _spawn(id: int, row: Dictionary, own: bool) -> BaseCharacter:
	var scene: PackedScene = gm.player_scene if own else preload("res://scenes/characters/base_character.tscn")
	var unit := scene.instantiate() as BaseCharacter
	unit.team = row.team as BaseCharacter.Team
	unit.character_name = row.name
	unit.add_to_group("characters")
	gm.add_child(unit)
	unit.visible = false # until the first snapshot places it
	_placed.erase(id)
	_shown_alive.erase(id)
	units[id] = unit
	var score := GameManager.Score.new()
	score.unit = unit
	gm.scores[unit] = score
	if own:
		player = unit as Player
		player.net_driver = _player_tick
		for weapon in player.weapons:
			weapon.ray_resolver = _client_resolve
		_model_rest = player.visual.position if player.visual else Vector3.ZERO
		_pivot_rest = player.camera_pivot.position
		_acked = 0
		_predicted.clear()
		_sent.clear()
		gm.player_spawned.emit(player)
	else:
		UnitState.apply(unit, {"vel": Vector3.ZERO})
	gm.unit_spawned.emit(unit)
	return unit

func _forget(unit: BaseCharacter) -> void:
	gm.scores.erase(unit)
	if unit == player:
		player = null

# ---- snapshots ---------------------------------------------------------------------------

func _on_snapshot(s: Dictionary) -> void:
	if s.match_id != match_id or gm == null or not is_instance_valid(gm):
		return
	var now := NetTransport.now_ms()
	_last_snap_ms = now
	stats.snaps += 1
	if lost:
		lost = false
		_lost_ms = -1.0
		if _hud:
			_hud.hide_lost()
	# the clock: which server tick it is now. It follows the FASTEST snapshots of the last 2 s (the least delayed
	# says most about the server's own clock); a mean would put the picture the average jitter further back,
	# which the server would then count as lag against its cap.
	var sample := float(s.tick) - now * tick_rate / 1000.0
	_clock_samples.append(sample)
	if _clock_samples.size() > 40:
		_clock_samples.pop_front()
	var fastest: float = _clock_samples.max()
	if not _clock_set or absf(fastest - _clock_offset) > 30.0:
		_clock_offset = fastest
		_clock_set = true
	else:
		_clock_offset = lerpf(_clock_offset, fastest, 0.1)
	var fresh: bool = s.tick > _latest_tick
	_events(s.events, s.tick, fresh)
	if not fresh:
		return # older than what we have (overtaken or doubled): its reliable events were all it could add
	_latest_tick = s.tick
	var row := {}
	for u: Dictionary in s.units:
		row[u.id] = u
	_snaps.append({"tick": s.tick, "units": row})
	while _snaps.size() > SNAP_BUFFER:
		_snaps.pop_front()
	_match_state(s)
	if row.has(seat):
		# applied in the next physics tick: a replay runs move_and_slide, which takes its step length from the
		# physics clock only inside a physics frame (in a drawn frame it would use the frame's delta and drift)
		_own_pending = [row[seat], s.own, s.ack]

func _match_state(s: Dictionary) -> void:
	var server_time: float = s.match_ms / 1000.0
	if absf(gm.match_time - server_time) > CLOCK_SNAP_S or s.over:
		gm.match_time = server_time
	if s.blue != gm.blue_tickets or s.red != gm.red_tickets:
		gm.blue_tickets = s.blue
		gm.red_tickets = s.red
		gm.tickets_updated.emit(s.blue, s.red)
	var flags := NetBoot.flags_in_order(get_tree())
	var held := [0, 0]
	for i in mini(flags.size(), s.flags.size()):
		var f := flags[i] as CapturePoint
		var state: Array = s.flags[i]
		var owner_team := state[0] as CapturePoint.OwnerTeam
		var old := f.current_owner
		var changed: bool = owner_team != old or state[1] != f.is_contested or absf(state[2] - f.capture_progress) >= 1.0
		f.current_owner = owner_team
		f.is_contested = state[1]
		f.capture_progress = state[2]
		if owner_team != old:
			f.ownership_changed.emit(owner_team, old)
		if changed:
			f.state_changed.emit()
			f.update_visuals()
		if owner_team == CapturePoint.OwnerTeam.BLUE:
			held[0] += 1
		elif owner_team == CapturePoint.OwnerTeam.RED:
			held[1] += 1
	if held != _held_flags:
		_held_flags = held
		gm.bleed_rates_updated.emit(GameManager.bleed_interval(held[1]), GameManager.bleed_interval(held[0]))
	for sc: Array in s.scores:
		var unit: BaseCharacter = units.get(sc[0])
		if unit and gm.scores.has(unit):
			var score: GameManager.Score = gm.scores[unit]
			score.kills = sc[1]
			score.deaths = sc[2]
			score.flags = sc[3]
	if s.over and not gm.is_game_over:
		gm.is_game_over = true
		gm.is_draw = s.get("draw", false) # feature clips: a draw shows as a draw, and nobody plays victory
		gm.match_ended.emit(s.winner_blue)
		_await_next_match()

# Kills and hit confirmations ride in several snapshots (an id makes them count once); a shot only in its own
func _events(events: Array, at_tick: int, fresh: bool) -> void:
	for e: Dictionary in events:
		match e.type:
			NetProtocol.EV_KILL:
				if _seen(e.id):
					continue
				stats.kills_seen += 1
				var victim: BaseCharacter = units.get(e.victim)
				var killer: BaseCharacter = units.get(e.killer)
				if victim and is_instance_valid(victim):
					# the server's rule, known here at once (the own section refines it): the HUD's countdown and the
					# killcam's length read it at the kill
					gm._respawn_at[victim] = SpawnWaves.respawn_time(gm.match_time)
					gm.unit_killed.emit(victim, killer if killer and is_instance_valid(killer) else null, e.headshot)
			NetProtocol.EV_HIT:
				if _seen(e.id):
					continue
				_confirmed(e)
			NetProtocol.EV_SHOT, NetProtocol.EV_KEG:
				if fresh and e.shooter != seat:
					_pending_shots.append([at_tick, e])
			PerkNet.EV_TEAM_LEVELS:
				if fresh:
					PerkNet.on_state(self, e)
			50, 51, 52, 53, 54, 55, 56, 57, 58, 59: # the mule cart's block (scripts/vehicles/cart_net.gd)
				CartNet.client_event(self, e, at_tick, fresh)
			CharmNet.EV_SHOUT, CharmNet.EV_CHANT: # feature charm, 161-162: the shout (scripts/charm/charm_net.gd)
				CharmNet.on_event(self, e)
			ClipNet.EV_TOOL_CLIP: # feature clips2, 180: a tool clip on every peer (scripts/clips/clip_net.gd)
				ClipNet.on_event(self, e)
			140, 141, 142, 143, 144, 145, 146, 147, 148, 149: # Harbour Siege's block (scripts/siege/siege_net.gd)
				SiegeNet.client_event(self, e, fresh)
			_:
				if RoleNet.on_event(units, e) and int(e.unit) == seat: # ids 100-109: the crew roles (scripts/roles/role_net.gd)
					for guess: Dictionary in _predicted.values(): # the own guns changed: no pending guess is the old gun's
						if guess.weapon >= 0 and guess.weapon < player.weapons.size():
							guess.ammo = player.weapons[guess.weapon].current_ammo

func _seen(event_id: int) -> bool:
	if _seen_events.has(event_id):
		return true
	_seen_events[event_id] = true
	if _seen_events.size() > 512:
		_seen_events.erase(_seen_events.keys()[0])
	return false

# The server confirms a hit of one of our commands: hit marker, sound, damage number
func _confirmed(e: Dictionary) -> void:
	stats.confirmed += 1
	var full_seq := _seq - ((_seq - int(e.seq)) & 0xFFFF)
	if _shot_ms.has(full_seq):
		_confirm_ms.append(NetTransport.now_ms() - _shot_ms[full_seq])
		_shot_ms.erase(full_seq)
		if _confirm_ms.size() > 4000:
			_confirm_ms = _confirm_ms.slice(2000)
	if _screen_hit_seqs.has(full_seq):
		stats.confirmed_on_screen += 1
		stats.confirmed_smooth += 1 if _screen_hit_seqs[full_seq] else 0
	else:
		stats.confirmed_off_screen += 1
	if player and is_instance_valid(player):
		player.enemy_hit.emit(e.headshot)
	if not JuiceDealt.show(get_tree(), e.pos, e.damage, e.headshot): FloatingDamageLabel.spawn(get_tree(), e.pos, e.damage, e.headshot) # lane juice: a confirmed own hit shows on the juice layer

# ---- the own unit: prediction and reconciliation ------------------------------------------

## Player._physics_process hands its tick here: read the input, run it, keep it, send it
func _player_tick(delta: float) -> void:
	var p := player
	if p == null or seat < 0 or _latest_tick < 0 or not _placed.has(seat) or (gm and gm.is_game_over):
		return # nothing to steer yet, or the match is over (the server runs no more moves)
	var cmd := _read_input(p, delta)
	_seq += 1
	cmd.seq = _seq
	cmd.quantise()
	p.rotation.y = cmd.yaw
	var before := p.global_position
	var shot := NetSim.step(p, cmd, _sim, delta, false)
	_motion_since_draw += p.global_position - before
	if not shot.is_empty():
		stats.shots += 1
		_shot_ms[_seq] = NetTransport.now_ms()
		if _shot_ms.size() > 512:
			_shot_ms.erase(_shot_ms.keys()[0])
	var w := p.current_weapon
	_predicted[_seq] = {"pos": p.global_position, "ammo": w.current_ammo if w else 0, "weapon": p.current_weapon_index, "moves": Moves.of(p).save()}
	_predicted.erase(_seq - PREDICT_KEEP) # one key a tick: the oldest past the cap goes (acks trim the rest)
	_sent.append(cmd)
	while _sent.size() > 64:
		_sent.pop_front()
	_unsent += 1

# One packet a drawn frame: the commands made since the last one and the two before them. Normally that is one new
# command (one tick a frame); after a stall the engine runs several ticks in one frame, and their commands leave
# together instead of as a burst of packets an unreliable channel may drop together.
func _flush_commands() -> void:
	if _unsent <= 0 or seat < 0:
		return
	var count := mini(_unsent + NetProtocol.REDUNDANCY - 1, MAX_CMDS_PER_PACKET)
	var packet := _sent.slice(maxi(0, _sent.size() - count))
	_unsent = 0
	if not packet.is_empty():
		transport.send(NetTransport.SERVER_PEER, NetProtocol.cmds(packet, match_id), true)

func _read_input(p: Player, delta: float) -> NetCmd:
	var cmd := NetCmd.new()
	if _pilot:
		_pilot.fill(cmd, p, self, delta)
	else:
		_read_devices(cmd, p, delta)
	p.is_aiming = cmd.has(NetCmd.ADS)
	p.camera_pivot.is_aiming = p.is_aiming
	p.is_shooting = cmd.has(NetCmd.FIRE_HELD)
	cmd.yaw = p.rotation.y
	cmd.pitch = p.camera_pivot.rotation.x
	cmd.left_shoulder = p.camera_pivot.shoulder_side < 0.0 # R3: the server starts ray 2 on this side
	if cmd.has(NetCmd.FIRE_HELD):
		var ray := p.camera_pivot.aim_ray(p.global_position + Vector3(0.0, p.aim_height, 0.0))
		var d: Vector3 = ray[1]
		cmd.aim_yaw = atan2(-d.x, -d.z)
		cmd.aim_pitch = asin(clampf(d.y, -1.0, 1.0))
		cmd.origin_offset = ray[0] - p.global_position
		cmd.view_tick = _view[0]
		cmd.view_gap = _view[1]
		cmd.view_alpha = _view[2]
		stats.view_gaps[str(_view[1])] = stats.view_gaps.get(str(_view[1]), 0) + 1
	return cmd

# The same reads as Player._physics_process: keys and mouse, or the thumbs and the aim assist
func _read_devices(cmd: NetCmd, p: Player, delta: float) -> void:
	var has_focus := p.has_mouse_focus()
	var by_touch := p.touch.active
	p.aim_assist.enabled = by_touch and p.aim_assist.config.for_touch
	var b := 0
	if Input.is_action_just_pressed("jump") or (by_touch and p.touch.take(&"jump")):
		b |= NetCmd.JUMP
	if Input.is_action_just_pressed("weapon_1"):
		cmd.weapon = 0
	elif Input.is_action_just_pressed("weapon_2"):
		cmd.weapon = 1
	elif by_touch and p.touch.take(&"swap_weapon") and p.weapons.size() > 1:
		cmd.weapon = (p.current_weapon_index + 1) % p.weapons.size()
	if Input.is_action_just_pressed("reload") or (by_touch and p.touch.take(&"reload")):
		b |= NetCmd.RELOAD
	if p.has_kit(): # feature kits: buttons 2 and 3 are the role's gadget and big moment (the server runs them)
		if Input.is_action_just_pressed("ability_bandage") or (by_touch and p.touch.take(&"bandage")):
			cmd.actions |= NetCmd.KIT_2
		elif Input.is_action_just_pressed("ability_blazing") or (by_touch and p.touch.take(&"blazing")):
			cmd.actions |= NetCmd.KIT_3
	elif Input.is_action_just_pressed("ability_bandage") or (by_touch and p.touch.take(&"bandage")):
		b |= NetCmd.BANDAGE
	elif Input.is_action_just_pressed("ability_blazing") or (by_touch and p.touch.take(&"blazing")):
		b |= NetCmd.BLAZING
	if ToolHold.tick(Roles.state(p), has_focus): # play-test 2 (b): a placement tool on the release (scripts/roles/tool_hold.gd)
		cmd.actions |= NetCmd.TOOL # button 1, the role's tool (scripts/roles/)
	if Knife.pressed(p):
		cmd.actions |= NetCmd.KIT_1 # lane deadeye: the Corsair's knife (the server runs it: scripts/roles/kit/knife.gd)
	if Input.is_action_just_pressed("use"):
		cmd.actions |= NetCmd.USE # on or off the mule cart, a keg (the server runs it: scripts/vehicles/cart_depot.gd)
	var aiming := has_focus and (p.touch.aim_held if by_touch else AccessInput.held(&"aim"))
	if aiming:
		b |= NetCmd.ADS
	if by_touch and aiming and not p._touch_aim_was:
		p.aim_assist.on_aim_pressed(p)
	p._touch_aim_was = by_touch and aiming
	var auto_fire := by_touch and TouchAutoFire.held(p) # GAME_DESIGN 7.5: auto-fire on touch (scripts/touch_auto_fire.gd)
	if has_focus and (p.touch.fire_held if by_touch else Input.is_action_pressed("shoot")) or auto_fire:
		b |= NetCmd.FIRE_HELD
	if (p.touch.take(&"fire_pressed") if by_touch else Input.is_action_just_pressed("shoot")) or auto_fire:
		b |= NetCmd.FIRE_PRESSED
	if MoveInput.roll_pressed(p.touch):
		cmd.actions |= NetCmd.ROLL
	if MoveInput.crouch_held(p.touch):
		cmd.actions |= NetCmd.CROUCH # held: every command carries it while crouch is on
	var input_dir := Input.get_vector("move_left", "move_right", "move_forward", "move_backward")
	if by_touch and p.touch.move != Vector2.ZERO:
		input_dir = p.touch.move
		b |= NetCmd.ANALOG
	# the assist turns the view (the yaw and pitch this command sends): it never fires or bends a round
	p.aim_assist.update(p, delta, by_touch and input_dir != Vector2.ZERO)
	cmd.move = input_dir
	cmd.buttons = b

func _own(u: Dictionary, own: Dictionary, ack: int) -> void:
	var p := player
	var alive: bool = u.bits & NetProtocol.U_ALIVE != 0
	if not _placed.has(seat):
		# the first snapshot: the body starts where the server has it
		_placed[seat] = true
		p.visible = true
		_teleport(p, u.pos, own.get("vel", Vector3.ZERO), u.bits & NetProtocol.U_FLOOR != 0)
		p.rotation.y = u.yaw
	_life(p, u, alive)
	if not own.is_empty():
		p.bandage_cooldown_timer = own.bandage_cd
		p.blazing_cooldown_timer = own.blazing_cd
		p.blazing_active_timer = own.blazing_left
		p.burn_ticks_remaining = 1 if u.bits & NetProtocol.U_BURNING else 0
		p.bandage_ticks_remaining = 1 if u.bits & NetProtocol.U_BANDAGING else 0
		if gm:
			gm._respawn_at[p] = gm.match_time + own.respawn_left if own.respawn_left > 0.0 else gm.match_time
	if not alive or ack <= _acked or not _predicted.has(ack):
		_acked = maxi(_acked, ack)
		return
	_acked = ack
	var guess: Dictionary = _predicted[ack]
	var err := (u.pos as Vector3).distance_to(guess.pos)
	stats.pred_err.append(err)
	if stats.pred_err.size() > 20000: # feature leaks: 20 a second for the whole stay in a room (display_err's cap)
		stats.pred_err = stats.pred_err.slice(10000)
	if err > 0.02 and stats.big_errors < 20: # a large miss is worth its context in the report
		stats.big_errors += 1
		_report({"event": "pred_error", "seq": ack, "err": err, "server": [u.pos.x, u.pos.y, u.pos.z], "predicted": [guess.pos.x, guess.pos.y, guess.pos.z],
			"vel": [own.vel.x, own.vel.y, own.vel.z], "floor": u.bits & NetProtocol.U_FLOOR != 0, "unsent": _seq - ack, "since_join_s": (NetTransport.now_ms() - _joined_ms) / 1000.0})
	# the weapon: the server's count wins, shots still in flight stay predicted
	var w := p.current_weapon
	if w and own.weapon == guess.weapon and own.ammo.size() > p.current_weapon_index:
		var diff: int = own.ammo[p.current_weapon_index] - guess.ammo
		if diff != 0:
			w.current_ammo = clampi(w.current_ammo + diff, 0, w.stats.magazine_size)
			w.ammo_changed.emit(w.current_ammo, w.stats.magazine_size)
	for old in _predicted.keys():
		if old <= ack:
			_predicted.erase(old)
	if err <= CORRECT_ABOVE_M:
		return
	# reconcile: back to the server's answer, then the unanswered commands again (movement only)
	stats.corrections += 1
	var drawn := p.global_position
	CartNet.rewind(self) # a cart the unit drives goes back to the server's answer too (scripts/vehicles/cart_net.gd)
	_teleport(p, u.pos, own.vel, own.was_on_floor)
	p._coyote_timer = own.coyote
	p._jump_buffer_timer = own.jump_buffer
	p._was_on_floor = own.was_on_floor
	Moves.of(p).restore(guess.get("moves", {})) # the roll and mantle as they stood at that command
	var dt := 1.0 / tick_rate
	for cmd: NetCmd in _sent:
		if cmd.seq > ack:
			NetSim.replay_move(p, cmd, dt)
			stats.replayed += 1
			if _predicted.has(cmd.seq):
				_predicted[cmd.seq].pos = p.global_position
	p.rotation.y = _sent.back().yaw if not _sent.is_empty() else p.rotation.y
	var jump := drawn - p.global_position
	if jump.length() < SNAP_DISTANCE:
		_smooth += jump
	else:
		_smooth = Vector3.ZERO

# `on_floor`: the server's body stands on the ground there. A body that was just put somewhere does not know its
# floor until it has moved once; without it the first step would run as a fall (gravity, the looser grip of the air,
# no snap down a slope) and the prediction would start a few centimetres off.
func _teleport(p: BaseCharacter, pos: Vector3, vel: Vector3, on_floor: bool = false) -> void:
	p.global_position = pos
	p.velocity = vel
	if on_floor and not p.is_on_floor():
		p.apply_floor_snap()

# Death and respawn of the own unit, as the server says
func _life(p: Player, u: Dictionary, alive: bool) -> void:
	var health := p.health_component
	if not alive and not health.is_dead:
		health.take_damage(maxf(health.current_hp, 1.0), false, null)
		_smooth = Vector3.ZERO
	elif alive and health.is_dead:
		health.reset()
		p.reset_for_respawn()
		p.collision_layer = BaseCharacter.TEAM_LAYER[p.team]
		p.collision_mask = ShotSkin.unit_mask() # lane coverline: the walk layer
		p.set_physics_process(true)
		_teleport(p, u.pos, Vector3.ZERO, u.bits & NetProtocol.U_FLOOR != 0)
		p.rotation.y = u.yaw
		_predicted.clear()
		_smooth = Vector3.ZERO
		if gm:
			gm._respawn_at.erase(p)
			gm.unit_respawned.emit(p)
	elif alive:
		var hp: float = u.hp
		if hp < health.current_hp - 0.5:
			health.take_damage(health.current_hp - hp, false, null)
		elif hp > health.current_hp + 0.5:
			health.heal(hp - health.current_hp)

func _draw_own(delta: float) -> void:
	var p := player
	if p == null or not is_instance_valid(p) or not _placed.has(seat):
		return
	_smooth *= exp(-delta / SMOOTH_SECONDS)
	if _smooth.length() < 0.001:
		_smooth = Vector3.ZERO
	var local := p.global_transform.basis.inverse() * _smooth
	if p.visual and not p.health_component.is_dead:
		p.visual.position = _model_rest + local
	p.camera_pivot.position = _pivot_rest + local
	# what the screen shows: any move of the drawn unit that is not its own predicted steps is a correction
	# showing; one larger than a glide makes it in a frame is a visible snap
	var drawn := p.global_position + _smooth
	if p.health_component.is_dead:
		_last_drawn = Vector3.INF
	else:
		if _last_drawn.is_finite():
			stats.max_snap = maxf(stats.max_snap, (drawn - _last_drawn - _motion_since_draw).length())
		_last_drawn = drawn
		stats.display_err.append(_smooth.length()) # how far the drawn unit is from the corrected prediction
		if stats.display_err.size() > 20000:
			stats.display_err = stats.display_err.slice(10000)
	_motion_since_draw = Vector3.ZERO

# ---- everybody else: interpolation ---------------------------------------------------------

## The server tick the screen shows right now (fractional)
func render_tick() -> float:
	return NetTransport.now_ms() * tick_rate / 1000.0 + _clock_offset - interp_ms * tick_rate / 1000.0

func _draw_others() -> void:
	if _snaps.is_empty():
		return
	var t := render_tick()
	var a: Dictionary = _snaps[0]
	var b: Dictionary = _snaps[0]
	for i in _snaps.size():
		if float(_snaps[i].tick) <= t:
			a = _snaps[i]
			b = _snaps[i + 1] if i + 1 < _snaps.size() else _snaps[i]
	var gap: int = b.tick - a.tick
	var alpha := clampf((t - a.tick) / gap, 0.0, 1.0) if gap > 0 else 0.0
	_view = [a.tick, gap, roundi(alpha * NetCmd.ALPHA_MAX)]
	alpha = float(_view[2]) / NetCmd.ALPHA_MAX
	for id: int in units:
		if id == seat:
			continue
		var unit: BaseCharacter = units[id]
		if not is_instance_valid(unit) or not a.units.has(id):
			if is_instance_valid(unit) and _placed.erase(id): # feature rooms5: rule 5 left it out: hide it, not its last pose
				unit.visible = false
			continue
		var pose := pose_between(a.units[id], b.units.get(id, a.units[id]), alpha, float(gap) / tick_rate)
		if not _placed.has(id):
			_placed[id] = true
			unit.visible = not CullView.live_hidden(main) # feature rooms5: a unit rule 5 gives back stays behind a replay
		UnitState.apply(unit, pose)
		if pose.alive and _shown_alive.get(id, true) == false and gm:
			gm._respawn_at.erase(unit)
			gm.unit_respawned.emit(unit)
		_shown_alive[id] = pose.alive
		# the barrel's glow is not part of the shared state: the snapshot's bit sets it here
		unit.blazing_active_timer = 1.0 if (a.units[id].bits & NetProtocol.U_BLAZING) else 0.0
		Crouch.ease_to(unit, int(a.units[id].get("pose", NetProtocol.POSE_STAND))) # a tick toward the server's pose (scripts/moves)
	# the shots of others, when the picture reaches the tick they were fired in
	while not _pending_shots.is_empty() and float(_pending_shots[0][0]) <= t + 0.5:
		_draw_shot(_pending_shots.pop_front()[1])

func _units_drawn() -> int:
	var n := 0
	for id: int in units:
		if is_instance_valid(units[id]) and (units[id] as BaseCharacter).visible:
			n += 1
	return n

## True once a snapshot has put this unit in the world
func is_placed(id: int) -> bool:
	return _placed.has(id)

# The match is over: the server starts the next one by itself (the scene reloads at its WELCOME). Play Again would
# reload this scene on the next map of the rotation while the server is still on this one, so it waits instead.
func _await_next_match() -> void:
	var again := main.find_child("PlayAgainButton", true, false) as Button if main and is_instance_valid(main) else null
	if again:
		again.disabled = true
		again.text = "The next match starts in a moment"

## One unit's pose between two snapshot rows (the same rule as NetLagComp._lerp_rows)
static func pose_between(p: Dictionary, q: Dictionary, alpha: float, span_s: float) -> Dictionary:
	var p_alive: bool = p.bits & NetProtocol.U_ALIVE != 0
	var q_alive: bool = q.bits & NetProtocol.U_ALIVE != 0
	var src := p if alpha < 0.5 else q
	var pose := {"alive": p_alive if alpha < 0.5 else q_alive, "weapon": src.weapon, "hp": src.hp,
		"floor": src.bits & NetProtocol.U_FLOOR != 0, "reloading": src.bits & NetProtocol.U_RELOADING != 0,
		"burning": src.bits & NetProtocol.U_BURNING != 0, "bandaging": src.bits & NetProtocol.U_BANDAGING != 0, "pitch": src.pitch}
	if p_alive != q_alive or (p.pos as Vector3).distance_to(q.pos) > 4.0:
		pose["pos"] = src.pos
		pose["yaw"] = src.yaw
		pose["vel"] = Vector3.ZERO
	else:
		pose["pos"] = (p.pos as Vector3).lerp(q.pos, alpha)
		pose["yaw"] = lerp_angle(p.yaw, q.yaw, alpha)
		pose["vel"] = ((q.pos as Vector3) - (p.pos as Vector3)) / span_s if span_s > 0.0 else Vector3.ZERO
	return pose

func _draw_shot(e: Dictionary) -> void:
	if e.type == NetProtocol.EV_KEG: # feature arms: a lobbed keg's arc
		ArmsNet.draw_keg(units.get(e.shooter), e)
		return
	var shooter: BaseCharacter = units.get(e.shooter)
	if shooter == null or not is_instance_valid(shooter) or shooter.current_weapon == null:
		return
	var w := shooter.current_weapon
	w.shot_fired.emit(e.blazing)
	# after shot_fired, as WeaponBase.fire reads it: the shot ends a tool's gesture, and the gun with it (lane kitfeel, K4)
	var from := w.muzzle_point.global_position if w.muzzle_point else w.global_position
	w.shot_resolved.emit(from, e.to, e.normal, e.surface as WeaponBase.Surface, e.blazing)

# The own weapon's ray: walls from the world, bodies where this screen shows them. It damages nothing (the
# server decides); the round's end point is real, so the tracer and the impact land where they will.
func _client_resolve(query: PhysicsRayQueryParameters3D, attacker: Node) -> Dictionary:
	var shooter := attacker as BaseCharacter
	var env := shooter.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(query.from, query.to, 1))
	var best_t := query.from.distance_to(env.position) if not env.is_empty() else INF
	var dir := (query.to - query.from).normalized()
	var length := query.from.distance_to(query.to)
	var best := env
	var struck := -1
	for id: int in units:
		var unit: BaseCharacter = units[id]
		if id == seat or not is_instance_valid(unit) or unit.team == shooter.team or unit.health_component.is_dead:
			continue
		var hit := NetLagComp.ray_unit(unit, unit.global_position, unit.rotation.y, query.from, dir, minf(length, best_t))
		if not hit.is_empty() and hit.t < best_t:
			best_t = hit.t
			best = {"position": hit.position, "normal": hit.normal}
			struck = id
	if not best.is_empty():
		best["collider"] = null
	if struck >= 0:
		# the frame gap at the moment of firing: a shot fired while this process was frozen (in the catch-up ticks
		# after a stall, or right after a long frame) was aimed at an old picture. Counted, and also counted apart.
		var gap_now := maxf((Time.get_ticks_usec() - _last_frame_us) / 1000.0, _last_frame_gap_ms) if _last_frame_us > 0 else 0.0
		var smooth := gap_now <= STALL_MS
		_screen_hit_seqs[_seq] = smooth
		stats.screen_hits += 1
		stats.screen_hits_smooth += 1 if smooth else 0
		if _screen_hit_seqs.size() > 4096:
			_screen_hit_seqs.erase(_screen_hit_seqs.keys()[0])
	return best

# ---- reporting ---------------------------------------------------------------------------

func _report_stats() -> void:
	var row := {"event": "stats", "seat": seat, "match_id": match_id, "rtt_ms": rtt_ms, "lost": lost, "predicted": _predicted.size(), "seq": _seq, "acked": _acked,
		"map": String(MapRegistry.active().id), "mode": String(MatchModes.active_id()), "match_s": gm.match_time if gm != null and is_instance_valid(gm) else -1.0,
		"channel": transport.channel_of(NetTransport.SERVER_PEER), "rtc_log": transport.rtc_log.slice(-12),
		"snaps": stats.snaps, "corrections": stats.corrections, "replayed": stats.replayed, "max_snap_m": stats.max_snap,
		"shots": stats.shots, "screen_hits": stats.screen_hits, "confirmed": stats.confirmed,
		"confirmed_on_screen": stats.confirmed_on_screen, "confirmed_off_screen": stats.confirmed_off_screen,
		"kills_seen": stats.kills_seen, "units": units.size(), "frame_gap_max_ms": stats.frame_gap_max_ms, "view_gaps": stats.view_gaps,
		"screen_hits_smooth": stats.screen_hits_smooth, "confirmed_smooth": stats.confirmed_smooth, "bytes": transport.stats.get(NetTransport.SERVER_PEER, {}),
		"since_join_s": (NetTransport.now_ms() - _joined_ms) / 1000.0}
	for key in ["pred_err", "display_err"]:
		var values: Array = stats[key].duplicate()
		values.sort()
		row[key + "_n"] = values.size()
		row[key + "_p50"] = values[values.size() / 2] if not values.is_empty() else 0.0
		row[key + "_p95"] = values[int(values.size() * 0.95)] if not values.is_empty() else 0.0
		row[key + "_p99"] = values[int(values.size() * 0.99)] if not values.is_empty() else 0.0
		row[key + "_max"] = values.back() if not values.is_empty() else 0.0
	var confirm := _confirm_ms.duplicate()
	confirm.sort()
	row["confirm_ms_n"] = confirm.size()
	row["confirm_ms_p50"] = confirm[confirm.size() / 2] if not confirm.is_empty() else -1.0
	row["confirm_ms_p95"] = confirm[int(confirm.size() * 0.95)] if not confirm.is_empty() else -1.0
	for key in ["killcams_started", "killcams_ended", "killcam_live_drawn_max", "own_deaths", "own_respawns"]:
		row[key] = stats[key]
	row["killcam_active"] = _killcam != null and is_instance_valid(_killcam) and _killcam.active
	row["units_drawn"] = _units_drawn()
	row.merge(CullView.row(self)) # feature rooms5: units_culled, culled_teammates (rule 5)
	if _hud and is_instance_valid(_hud):
		row["hud_ping"] = _hud.ping_label.text
		row["hud_lost"] = _hud.lost_panel.visible
	if player and is_instance_valid(player):
		row["own_pos"] = [player.global_position.x, player.global_position.y, player.global_position.z]
		row["own_alive"] = not player.health_component.is_dead
	_report(row)

func _report(row: Dictionary) -> void:
	if _report_file == null:
		return
	row["ms"] = Time.get_ticks_msec()
	_report_file.store_line(JSON.stringify(row))
	_report_file.flush()

func _exit_tree() -> void:
	if transport.state() == NetTransport.State.CONNECTED:
		leave()
