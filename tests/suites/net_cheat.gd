extends "res://tests/lib/test_case.gd"
# The server's checks on what a client sends (GAME_DESIGN 13.2, research/2026-11-22/trust_access_perf.md 4.2): rules
# 1-4, 8 and 9, against a NetServer in this process bound to a server-role match (bots idle, every unit immortal).
# A hostile client here is a peer id the test makes up: its packets go through the server's own decoder
# (NetServer._handle); the few values no wire can carry (NaN) go straight into its queue. Rule 8 opens real WebSocket
# connections on localhost. The new server state is read by name (server.get("guard")) so this suite also runs, and
# fails, on a tree without it.
#   1 10,000 hostile commands: no speed over the maximum plus a margin, the pitch held in range, NaN dropped, no crash
#   2 fire twice a tick for 30 s: rounds at most rate x time + 1 (each weapon, and in every second); ammo never below 0
#   3 a forged ray start beyond a wall, or round its edge, gives no EV_HIT (an honest shot at the same enemy does)
#   4 a view naming a snapshot not yet sent is clamped and counted
#   8 50 connects in a minute from one address: the ones over the limit are refused
#   9 a seat with no input for 60 s earns nothing (no XP exists yet: the match sheet's flag credit)

const HOSTILE_COMMANDS: int = 10000
const PORTS := Vector2i(9140, 9159)

var server: NetServer = null
var _peer_next: int = 7000
var _seq: Dictionary = {} # peer -> last command number sent

func run() -> void:
	timeout_sec = 280.0
	base_bodies() # D20: this suite measures the base body (100 HP, 6.5 m/s, the SMG)
	var port := -1
	for candidate in range(Ports.at(PORTS.x), Ports.at(PORTS.y) + 1):
		var probe := TCPServer.new()
		if probe.listen(candidate, "127.0.0.1") == OK:
			probe.stop()
			port = candidate
			break
	if not check("a free port in %d-%d for the in-process server" % [PORTS.x, PORTS.y], port > 0):
		return
	paused = false
	seed(5)
	main_node = load(MAIN_SCENE).instantiate()
	(main_node.get_node("GameManager") as GameManager).net_role = GameManager.NetRole.SERVER
	root.add_child(main_node)
	gm = main_node.get_node("GameManager")
	await frames(3)
	server = NetServer.new({"port": port, "max_fps": 0, "bots": "idle", "immortal": "1", "stats_log": 0})
	root.add_child(server)
	server.bind_match(main_node)
	# The server runs uncapped (max_fps 0), so match time outruns real time: the arc's 15-minute cap (feature arc) would
	# end the match during rule 8's real-time waits and leave rule 1 no seat. These are the server's input rules, not
	# the end of a match: no cap here.
	var arc := main_node.get_node_or_null("MatchArc")
	if arc:
		arc.set("time_cap_seconds", 0.0)
	await frames(3)
	# fresh bodies first: a seat a test client leaves goes back to a bot, and the next client may take that body
	await _rule_3_forged_start()
	await _rule_9_idle_earns_nothing()
	await _rule_2_fire_rate()
	await _rule_8_connects(port)
	await _rule_1_input_shape() # last: on a server without rule 1 its NaN commands break the body they run on
	server.queue_free()
	Engine.max_fps = 0
	await frames(3)
	await unboot()

# ---- helpers ---------------------------------------------------------------------------------------

func _ground_at(p: Vector3) -> Vector3:
	var r := root.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(p.x, 40.0, p.z), Vector3(p.x, -10.0, p.z), 1))
	return Vector3(p.x, (r.position as Vector3).y + 0.05 if not r.is_empty() else p.y, p.z)

## A made-up peer joins and takes a blue seat; its body stands at `at` facing `yaw`. null when no seat was given.
func _join(player_name: String, at: Vector3, yaw: float) -> NetServer.Client:
	_peer_next += 1
	var peer := _peer_next
	server._on_peer_joined(peer)
	server._handle(peer, NetProtocol.hello(player_name, 0))
	var c: NetServer.Client = server.clients.get(peer)
	if c == null or c.seat < 0:
		print("INFO  %s got no seat: client %s, match over %s, seats %d, humans %s" % [player_name, c != null, gm.is_game_over if is_instance_valid(gm) else "no match",
			server.seats.size(), str(server.clients.values().map(func(x: NetServer.Client) -> int: return x.seat))])
		return null
	var unit := _unit(c)
	unit.global_position = _ground_at(at)
	unit.rotation.y = yaw
	unit.velocity = Vector3.ZERO
	_seq[peer] = 0
	return c

func _unit(c: NetServer.Client) -> BaseCharacter:
	return server.seats[c.seat]

func _leave(c: NetServer.Client) -> void:
	if c != null and server.clients.has(c.peer):
		server._drop(c.peer)

func _cmd(c: NetServer.Client, yaw: float, buttons: int = 0) -> NetCmd:
	_seq[c.peer] += 1
	var cmd := NetCmd.new()
	cmd.seq = _seq[c.peer]
	cmd.yaw = yaw
	cmd.aim_yaw = yaw
	cmd.buttons = buttons
	cmd.view_tick = server.tick - server.tick % NetServer.SNAP_EVERY # the newest snapshot sent
	return cmd

func _send(c: NetServer.Client, cmds: Array) -> void:
	server._handle(c.peer, NetProtocol.cmds(cmds, server.match_id))

## A firing command whose crosshair ray starts at `start` (world) and points at `at`
func _aimed(c: NetServer.Client, start: Vector3, at: Vector3) -> NetCmd:
	var d := (at - start).normalized()
	var cmd := _cmd(c, atan2(-d.x, -d.z), NetCmd.FIRE_HELD | NetCmd.FIRE_PRESSED)
	cmd.aim_yaw = cmd.yaw
	cmd.pitch = asin(clampf(d.y, -1.0, 1.0))
	cmd.aim_pitch = cmd.pitch
	cmd.origin_offset = start - _unit(c).global_position
	return cmd

## Commands with no input, one a tick: the seat's clock (its weapon's cooldown) runs on its commands
func _pass_time(c: NetServer.Client, ticks: int) -> void:
	for i in ticks:
		_send(c, [_cmd(c, _unit(c).rotation.y)])
		await physics_frame

func _guard_row(c: NetServer.Client) -> Dictionary:
	var guard: Variant = server.get("guard")
	return guard.row(c.peer) if guard != null else {}

func _hits_for(c: NetServer.Client, seq: int) -> int:
	return c.events.filter(func(e: Array) -> bool: return e[1].type == NetProtocol.EV_HIT and e[1].seq == seq).size()

func _slab(centre: Vector3, size: Vector3, yaw: float) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	(shape.shape as BoxShape3D).size = size
	body.add_child(shape)
	main_node.add_child(body)
	body.global_transform = Transform3D(Basis(Vector3.UP, yaw), centre)
	return body

# ---- rule 1: input shape ----------------------------------------------------------------------------

func _hostile(rng: RandomNumberGenerator, seq: int) -> NetCmd:
	var cmd := NetCmd.new()
	cmd.seq = seq
	cmd.buttons = rng.randi_range(0, 255)
	cmd.weapon = [NetCmd.NO_SWITCH, NetCmd.NO_SWITCH, 0, 1, 2, 7, 14][rng.randi_range(0, 6)]
	var edge := func() -> float: return [-1.0, 1.0, rng.randf_range(-1.0, 1.0)][rng.randi_range(0, 2)]
	cmd.move = Vector2(edge.call(), edge.call())
	cmd.yaw = rng.randf_range(-PI, PI)
	cmd.pitch = [rng.randf_range(-3.27, 3.27), 3.2767, -3.2767][rng.randi_range(0, 2)]
	cmd.aim_yaw = cmd.yaw + rng.randf_range(-0.11, 0.11)
	cmd.aim_pitch = cmd.pitch + rng.randf_range(-0.11, 0.11)
	cmd.origin_offset = Vector3(rng.randf_range(-2.54, 2.54), rng.randf_range(-2.54, 2.54), rng.randf_range(-2.54, 2.54))
	cmd.view_tick = server.tick - rng.randi_range(-30, 400)
	cmd.view_gap = rng.randi_range(0, 15)
	cmd.view_alpha = rng.randi_range(0, NetCmd.ALPHA_MAX)
	return cmd

## A command that only wants speed: full stick on both axes (length 1.41), the same way for two seconds, then back
func _push(rng: RandomNumberGenerator, seq: int) -> NetCmd:
	var cmd := NetCmd.new()
	cmd.seq = seq
	cmd.yaw = -PI / 2.0 if (server.tick / 120) % 2 == 0 else PI / 2.0
	cmd.move = Vector2(1.0 if (server.tick / 240) % 2 == 0 else -1.0, -1.0)
	cmd.buttons = (NetCmd.ANALOG if rng.randf() < 0.5 else 0) | (NetCmd.JUMP if rng.randf() < 0.05 else 0)
	return cmd

func _rule_1_input_shape() -> void:
	var c := _join("Fuzz", Vector3(-10.0, 0.0, -26.0), -PI / 2.0)
	if not check("rule 1: a hostile seat is taken", c != null):
		return
	var unit := _unit(c)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	var seq := 1000
	var sent := 0
	var noise := 0
	var path: Array = [unit.global_position]
	var pitch_max := 0.0
	var start_tick := server.tick
	while sent < HOSTILE_COMMANDS:
		# the last 3,000 only want speed: several a tick, and now and then a stall followed by a burst
		var pushing := sent >= HOSTILE_COMMANDS - 3000
		if pushing and rng.randf() < 0.1:
			for stall in rng.randi_range(4, 12):
				await physics_frame
				path.append(unit.global_position)
		for k in (rng.randi_range(2, 5) if pushing else rng.randi_range(0, 4)):
			var roll := rng.randf()
			if roll < 0.04:
				seq += rng.randi_range(100, 30000) # a jump ahead
			elif roll < 0.10:
				seq -= rng.randi_range(1, 60) # numbers it sent before
			var list: Array = []
			for i in rng.randi_range(1, 6):
				seq += 1
				list.append(_push(rng, seq) if pushing else _hostile(rng, seq))
			_send(c, list)
			sent += list.size()
			if rng.randf() < 0.15: # bytes that are no command at all: a CMDS header and noise, cut short
				var junk := PackedByteArray([NetProtocol.CMDS, server.match_id & 0xFF])
				for i in rng.randi_range(0, 48):
					junk.append(rng.randi_range(0, 255))
				server._handle(c.peer, junk)
				noise += 1
		await physics_frame
		path.append(unit.global_position)
		pitch_max = maxf(pitch_max, absf(float(unit.get_meta(UnitState.META_PITCH, 0.0))))
	var ticks := server.tick - start_tick
	var worst_second := 0.0
	var worst_tick := 0.0
	var finite := true
	for i in range(1, path.size()):
		var a: Vector3 = path[i - 1]
		var b: Vector3 = path[i]
		finite = finite and b.is_finite()
		worst_tick = maxf(worst_tick, Vector2(b.x - a.x, b.z - a.z).length())
		if i >= 60:
			var w: Vector3 = path[i - 60]
			worst_second = maxf(worst_second, Vector2(b.x - w.x, b.z - w.z).length())
	# a seat runs one command a tick, and up to CREDIT_MAX at once after a stall: 68 commands in 60 ticks at most
	var limit := BaseCharacter.RUN_SPEED * (60.0 + NetServer.CREDIT_MAX) / 60.0 * 1.05
	metric("hostile_commands_sent", sent)
	metric("hostile_ticks", ticks)
	metric("fastest_second_m", worst_second)
	metric("fastest_tick_m", worst_tick)
	metric("pitch_max_rad", pitch_max)
	check("rule 1: %d hostile commands (and %d packets of noise) over %d ticks: the seat never covers more than %.2f m in a second (max speed %.1f m/s, catch-up credit, 5 %%)" % [sent, noise, ticks, limit, BaseCharacter.RUN_SPEED],
		finite and worst_second <= limit and path.size() > 600, "fastest second %.2f m, fastest tick %.3f m" % [worst_second, worst_tick])
	check("rule 1: the pitch a hostile command carries is held to the camera's range (%.2f..%.2f rad)" % [CameraRig.PITCH_MIN, CameraRig.PITCH_MAX],
		pitch_max <= maxf(-CameraRig.PITCH_MIN, CameraRig.PITCH_MAX) + 0.002, "largest pitch run: %.3f rad" % pitch_max)
	# values no wire can carry, straight into the queue: a command with a NaN or an infinity is dropped
	var before := unit.global_position
	var bad := [NAN, INF, -INF]
	for i in 30:
		seq = c.last_seq + 1 + i
		var cmd := _hostile(rng, seq)
		cmd.buttons = NetCmd.FIRE_HELD | NetCmd.FIRE_PRESSED
		match i % 5:
			0: cmd.yaw = bad[i % 3]
			1: cmd.pitch = bad[i % 3]
			2: cmd.move = Vector2(bad[i % 3], 0.0)
			3: cmd.origin_offset = Vector3(0.0, bad[i % 3], 0.0)
			4: cmd.aim_yaw = bad[i % 3]
		c.pending[seq] = cmd
	await frames(40)
	var row := _guard_row(c)
	check("rule 1: commands carrying NaN or an infinity are dropped: the seat stays a finite body",
		unit.global_position.is_finite() and is_finite(unit.rotation.y) and row.get("dropped", 0) == 30,
		"position %s, yaw %s, dropped %s" % [unit.global_position, unit.rotation.y, row.get("dropped", "-")])
	# no crash: the seat still answers an honest command. The fuzz left it anywhere (maybe facing a wall) with hostile
	# commands still queued: let the queue drain, then walk it down the open lane from a standstill
	var until := server.tick + 300
	while not c.pending.is_empty() and server.tick < until:
		await physics_frame
	unit.global_position = _ground_at(Vector3(-20.0, 0.0, -26.0))
	unit.velocity = Vector3.ZERO
	var start := unit.global_position
	for i in 60:
		var cmd := _cmd(c, -PI / 2.0)
		_seq[c.peer] = maxi(_seq[c.peer], c.last_seq + 1)
		cmd.seq = _seq[c.peer]
		cmd.move = Vector2(0.0, -1.0)
		_send(c, [cmd])
		await physics_frame
	var walked := Vector2(unit.global_position.x - start.x, unit.global_position.z - start.z).length()
	check("rule 1: after all that the server still runs the seat: an honest second of walking down the open lane covers 4-7 m", walked > 4.0 and walked < 7.0,
		"%.2f m (%d hostile commands were still queued)" % [walked, c.pending.size()])
	_leave(c)

# ---- rule 2: fire rate, ammo, reload on the server's clock --------------------------------------------

func _rule_2_fire_rate() -> void:
	var c := _join("Trigger", Vector3(-4.0, 0.0, -26.0), -PI / 2.0)
	if not check("rule 2: a seat is taken", c != null):
		return
	var unit := _unit(c)
	var shots := {} # weapon index -> [tick of each round]
	for i in unit.weapons.size():
		var w: WeaponBase = unit.weapons[i]
		w.reset_state()
		shots[i] = []
		w.shot_fired.connect(func(_b: bool) -> void: shots[i].append(server.tick))
	var lowest := 999
	var t0 := server.tick
	var plan := [[0, 1800], [1, 600], [-1, 600]] # the SMG 30 s, the pistol 10 s, then a switch every command for 10 s
	for leg: Array in plan:
		for t in leg[1]:
			var pair: Array = []
			for k in 2: # fire, twice a tick
				var cmd := _cmd(c, -PI / 2.0, NetCmd.FIRE_HELD | NetCmd.FIRE_PRESSED)
				cmd.pitch = 0.5
				cmd.aim_pitch = 0.5
				cmd.weapon = leg[0] if leg[0] >= 0 else _seq[c.peer] % 2
				pair.append(cmd)
			_send(c, pair)
			await physics_frame
			for w in unit.weapons:
				lowest = mini(lowest, w.current_ammo)
	var seconds := (server.tick - t0) / float(NetServer.TICK_RATE)
	var over: Array = []
	for i in unit.weapons.size():
		var w: WeaponBase = unit.weapons[i]
		var ticks: Array = shots[i]
		var busiest := 0
		var first := 0
		for j in ticks.size():
			while ticks[j] - ticks[first] >= NetServer.TICK_RATE:
				first += 1
			busiest = maxi(busiest, j - first + 1)
		metric("rounds_%s" % w.name.to_snake_case(), ticks.size())
		metric("busiest_second_%s" % w.name.to_snake_case(), busiest)
		if ticks.size() > w.stats.fire_rate * seconds + 1.0 or busiest > w.stats.fire_rate + 1.0:
			over.append("%s: %d rounds in %.1f s, %d in its busiest second (rate %.1f)" % [w.name, ticks.size(), seconds, busiest, w.stats.fire_rate])
	check("rule 2: firing twice a tick for %.0f s (one weapon, the other, then switching every command): each weapon fires at most rate x time + 1, and rate + 1 in any second" % seconds,
		over.is_empty() and shots[0].size() > 100 and shots[1].size() > 20, str(over) if not over.is_empty() else "SMG %d, pistol %d rounds" % [shots[0].size(), shots[1].size()])
	check("rule 2: ammo never below 0 (lowest %d)" % lowest, lowest >= 0)
	_leave(c)

# ---- rule 3: a forged ray start; rule 4: the view ----------------------------------------------------

func _rule_3_forged_start() -> void:
	var yaw := -PI / 2.0 # facing east: ahead is +x, the right hand +z
	var b := Basis(Vector3.UP, yaw)
	var c := _join("Forger", Vector3(14.0, 0.0, -26.0), yaw)
	var foe: BaseCharacter = null
	for u in server.seats:
		if u.team == BaseCharacter.Team.RED and server._client_of(server.seats.find(u)) == null:
			foe = u
			break
	if not check("rule 3: a seat is taken and an enemy stands 8 m in front of it", c != null and foe != null):
		return
	var unit := _unit(c)
	foe.global_position = _ground_at(unit.global_position - b.z * 8.0)
	foe.rotation.y = yaw + PI
	await frames(4)
	var torso := (foe.get_node("HitBoxes/TorsoHitBox") as Node3D).global_position
	var chest := unit.global_position + Vector3(0.0, unit.aim_height, 0.0)
	# control: an honest start beside the chest, nothing between: the server confirms the hit
	var honest := _aimed(c, chest + b.x * 0.3 + Vector3.UP * 0.4, torso)
	_send(c, [honest])
	await frames(3)
	check("rule 3 (control): an honest shot at the enemy is confirmed (EV_HIT)", _hits_for(c, honest.seq) == 1, "%d shots run" % c.shots)
	# a full wall 1.0-1.3 m ahead; the start forged 2 m ahead, beyond it
	var wall := _slab(unit.global_position + Vector3.UP * 1.5 - b.z * 1.15, Vector3(6.0, 3.0, 0.3), yaw)
	await _pass_time(c, 20)
	var shots_before := c.shots
	var beyond := _aimed(c, unit.global_position + Vector3.UP * 1.45 - b.z * 2.0, torso)
	_send(c, [beyond])
	await frames(3)
	check("rule 3: a ray start forged 2 m ahead, beyond a wall, gives no EV_HIT", c.shots == shots_before + 1 and _hits_for(c, beyond.seq) == 0,
		"%d shot(s) run, %d hit(s)" % [c.shots - shots_before, _hits_for(c, beyond.seq)])
	wall.queue_free()
	# a wall that ends 0.3 m right of the body's centre; the start forged 1.1 m right, round its edge (inside the radius)
	var edge := _slab(unit.global_position + Vector3.UP * 1.5 - b.z * 1.15 + b.x * (0.3 - 3.0) * 0.5, Vector3(3.3, 3.0, 0.3), yaw)
	await _pass_time(c, 20)
	shots_before = c.shots
	var round_edge := _aimed(c, unit.global_position + Vector3.UP * 1.45 + b.x * 1.1, torso)
	_send(c, [round_edge])
	await frames(3)
	check("rule 3: a ray start forged 1.1 m to the side, round the wall's edge, gives no EV_HIT (the round leaves the gun)",
		c.shots == shots_before + 1 and _hits_for(c, round_edge.seq) == 0, "%d shot(s) run, %d hit(s)" % [c.shots - shots_before, _hits_for(c, round_edge.seq)])
	edge.queue_free()
	await _pass_time(c, 20)
	await _rule_4_views(c, torso)
	_leave(c)

func _rule_4_views(c: NetServer.Client, torso: Vector3) -> void:
	var unit := _unit(c)
	var chest := unit.global_position + Vector3(0.0, unit.aim_height, 0.0)
	# a tick the server has recorded but sent no snapshot of (one is sent every SNAP_EVERY ticks)
	await _pass_time(c, 20)
	while server.tick % NetServer.SNAP_EVERY == 0:
		await physics_frame
	var lag_before := server.lag.clamped
	var row_before := _guard_row(c)
	var unsent := _aimed(c, chest + Vector3.UP * 0.4, torso)
	unsent.view_tick = server.tick
	_send(c, [unsent])
	await frames(2)
	var counted: int = server.lag.clamped - lag_before + int(_guard_row(c).get("views_clamped", 0)) - int(row_before.get("views_clamped", 0))
	check("rule 4: a shot that names a snapshot not yet sent (tick %d, the newest sent %d) is clamped and counted" % [unsent.view_tick, unsent.view_tick - unsent.view_tick % NetServer.SNAP_EVERY],
		counted == 1, "counted %d" % counted)
	await _pass_time(c, 20)
	lag_before = server.lag.clamped
	row_before = _guard_row(c)
	var future := _aimed(c, chest + Vector3.UP * 0.4, torso)
	future.view_tick = server.tick - server.tick % NetServer.SNAP_EVERY
	future.view_gap = 12
	_send(c, [future])
	await frames(2)
	counted = server.lag.clamped - lag_before + int(_guard_row(c).get("views_clamped", 0)) - int(row_before.get("views_clamped", 0))
	check("rule 4: a shot that names a snapshot 12 ticks in the future is clamped and counted", counted == 1, "counted %d" % counted)
	await _pass_time(c, 20)
	lag_before = server.lag.clamped
	row_before = _guard_row(c)
	var honest := _aimed(c, chest + Vector3.UP * 0.4, torso)
	_send(c, [honest])
	await frames(2)
	counted = server.lag.clamped - lag_before + int(_guard_row(c).get("views_clamped", 0)) - int(row_before.get("views_clamped", 0))
	check("rule 4: a shot that names the newest snapshot sent is not counted, and is confirmed", counted == 0 and _hits_for(c, honest.seq) == 1,
		"counted %d, %d hit(s)" % [counted, _hits_for(c, honest.seq)])

# ---- rule 9: an idle seat earns nothing ------------------------------------------------------------------

func _rule_9_idle_earns_nothing() -> void:
	var idle := _join("Idle", Vector3(-20.0, 0.0, -24.0), 0.0)
	var busy := _join("Busy", Vector3(-16.0, 0.0, -24.0), 0.0)
	if not check("rule 9: two seats are taken", idle != null and busy != null):
		return
	var still := _unit(idle)
	var moving := _unit(busy)
	# 61 s: one command a tick each; Idle sends no input at all, Busy turns its view a little every tick
	var yaw := 0.0
	for t in int(61.0 * NetServer.TICK_RATE):
		_send(idle, [_cmd(idle, 0.0)])
		yaw = wrapf(yaw + 0.01, -PI, PI)
		_send(busy, [_cmd(busy, yaw)])
		await physics_frame
	var idle_row := _guard_row(idle)
	check("rule 9: after 60 s without input the seat is idle; the one that turns its view is not",
		idle_row.get("idle", false) and not _guard_row(busy).get("idle", true) and still.has_meta(&"net_idle") and not moving.has_meta(&"net_idle"),
		"idle %s, busy %s" % [idle_row, _guard_row(busy)])
	# both now stand on a neutral flag, each alone; nobody else is near a flag
	var points := flags()
	for u in server.seats:
		if u != still and u != moving:
			u.global_position.y += 60.0
	for f: CapturePoint in points:
		f.current_owner = CapturePoint.OwnerTeam.NEUTRAL
		f.capture_progress = 0.0
	var sheet_idle: GameManager.Score = gm.scores[still]
	var sheet_busy: GameManager.Score = gm.scores[moving]
	var before := [sheet_idle.flags, sheet_busy.flags]
	still.global_position = _ground_at(points[0].global_position)
	moving.global_position = _ground_at(points[2].global_position)
	for t in int(10.0 * NetServer.TICK_RATE):
		_send(idle, [_cmd(idle, 0.0)])
		yaw = wrapf(yaw + 0.01, -PI, PI)
		_send(busy, [_cmd(busy, yaw)])
		await physics_frame
	var owners := [points[0].current_owner, points[2].current_owner]
	check("rule 9 (control): the seat with input takes its flag and gets it on its sheet", owners[1] == CapturePoint.OwnerTeam.BLUE and sheet_busy.flags == before[1] + 1,
		"flag %s, sheet %d -> %d" % [owners[1], before[1], sheet_busy.flags])
	check("rule 9: the idle seat's body still takes its flag, but its sheet earns nothing", owners[0] == CapturePoint.OwnerTeam.BLUE and sheet_idle.flags == before[0],
		"flag %s, sheet %d -> %d" % [owners[0], before[0], sheet_idle.flags])
	_leave(idle)
	_leave(busy)
	check("rule 9: a body its human left earns again (the bot is not idle)", not still.has_meta(&"net_idle"))
	for f: CapturePoint in points: # no side bleeds tickets for the rest of the suite
		f.current_owner = CapturePoint.OwnerTeam.NEUTRAL
		f.capture_progress = 0.0
	still.global_position = _ground_at(Vector3(-20.0, 0.0, -24.0))
	moving.global_position = _ground_at(Vector3(-16.0, 0.0, -24.0))

# ---- rule 8: connections a minute from one address -----------------------------------------------------

func _rule_8_connects(port: int) -> void:
	var limit := 30
	var guard: Variant = server.get("guard")
	if guard != null:
		limit = guard.connect_limit
	var admitted := 0
	var refused := 0
	var refused_busy := 0
	var undecided := 0
	var busy_code: int = (load("res://scripts/net/net_protocol.gd") as Script).get_script_constant_map().get("REFUSED_BUSY", -1)
	var started := Time.get_ticks_msec()
	Engine.max_fps = 60 # this part waits on the wall clock: the match need not race through minutes meanwhile
	for i in 50:
		var t := NetTransport.new()
		t.use_webrtc = false
		t.connect_to("ws://127.0.0.1:%d" % port)
		var until := Time.get_ticks_msec() + 3000
		var open_since := -1
		var outcome := ""
		while outcome == "" and Time.get_ticks_msec() < until:
			await physics_frame
			t.poll()
			for packet in t.receive():
				var bytes: PackedByteArray = packet[1]
				if bytes.size() >= 2 and bytes[0] == NetProtocol.REFUSED:
					outcome = "refused"
					refused_busy += 1 if bytes[1] == busy_code else 0
			if outcome == "" and t.state() == NetTransport.State.CLOSED:
				outcome = "refused" if open_since >= 0 else "failed"
			if t.state() == NetTransport.State.CONNECTED and open_since < 0:
				open_since = Time.get_ticks_msec()
			if outcome == "" and open_since >= 0 and Time.get_ticks_msec() - open_since > 150:
				outcome = "admitted"
		match outcome:
			"admitted": admitted += 1
			"refused": refused += 1
			_: undecided += 1
		t.close()
	Engine.max_fps = 0
	var seconds := (Time.get_ticks_msec() - started) / 1000.0
	metric("connects_admitted", admitted)
	metric("connects_refused", refused)
	check("rule 8: 50 connects from one address in %.0f s: the first %d are let in, the other %d refused, each told why (server busy)" % [seconds, limit, 50 - limit],
		seconds < 60.0 and admitted == limit and refused == 50 - limit and refused_busy == refused and undecided == 0,
		"admitted %d, refused %d (%d told 'busy'), undecided %d" % [admitted, refused, refused_busy, undecided])
	if guard != null:
		var t0 := 1.0e6
		var window: Array = []
		for i in limit:
			window.append(guard.admit_connection("10.0.0.9", t0 + i))
		var over: bool = guard.admit_connection("10.0.0.9", t0 + 59000.0)
		var other: bool = guard.admit_connection("10.0.0.10", t0 + 59000.0)
		var later: bool = guard.admit_connection("10.0.0.9", t0 + 60001.0)
		check("rule 8: the limit is a minute and per address: the next connect is refused, another address is not, a minute later it is let in",
			window.all(func(x: bool) -> bool: return x) and not over and other and later)
	else:
		check("rule 8: the limit is a minute and per address", false, "no connection gate on this server")
