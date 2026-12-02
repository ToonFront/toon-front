extends "res://tests/lib/test_case.gd"
# The netcode's parts, in one process and no sockets except one loopback: the network-condition simulator, the
# packet formats, the analytic hit boxes against the physics engine, the rewind, the shared command step that
# makes prediction exact, the puppet contract (UnitState), the server and client roles of the match, and that
# the offline game is the game it was (the one-minute sims of the base build, recorded in
# tests/net_offline_baseline.json: re-record with tools/record_offline_baseline.sh when the offline game
# changes on purpose).

const BASELINE := "res://tests/net_offline_baseline.json"
const RECORD_CMD := "tools/record_offline_baseline.sh (runs the minutes in a Debian 12 container)"

func run() -> void:
	timeout_sec = 200.0
	_conditions()
	_commands()
	_snapshots()
	await _loopback()
	await boot(7)
	await freeze_ai()
	_analytic_hit_boxes()
	await _rewind()
	await _shared_step()
	await _puppets()
	await _honest_ray_starts()
	await unboot()
	await _roles()
	await _touch_assist_online()
	_welcome_after_a_slow_wake()
	_offline_unchanged()

# ---- the network-condition simulator -----------------------------------------------------------

func _conditions() -> void:
	var link := NetConditions.new(5).configure("lat=75,jit=20,loss=0.02,dup=0.01")
	var sent_at := {}
	var delays: Array = []
	var arrivals: Array = []
	var now := 0.0
	for i in 20000:
		now += 5.0 # a packet every 5 ms
		link.push(now, 1, PackedByteArray([i & 0xFF, (i >> 8) & 0xFF]))
		sent_at[i] = now
		for item in link.pop_ready(now):
			var id: int = item[1][0] | (item[1][1] << 8)
			delays.append(now - sent_at[id])
			arrivals.append(id)
	var lost := 1.0 - float(arrivals.size() - link.duplicated) / 20000.0
	delays.sort()
	var overtaken := 0
	for i in range(1, arrivals.size()):
		if arrivals[i] < arrivals[i - 1]:
			overtaken += 1
	metric("sim_loss_share", lost)
	metric("sim_delay_p50_ms", percentile(delays, 0.5))
	between("simulator: 2 % loss asked, the share dropped is 2 % (+/- 0.4)", lost, 0.016, 0.024)
	between("simulator: 1 % duplicates asked, 1 % (+/- 0.3) arrive twice", link.duplicated / 20000.0, 0.007, 0.013)
	between("simulator: the median delay is the latency, 75 ms (+/- 5, released on a 5 ms clock)", percentile(delays, 0.5), 70.0, 82.0, " ms")
	check("simulator: every delay lies in latency +/- jitter (55..95 ms, plus the 5 ms clock)", delays[0] >= 55.0 and delays.back() <= 100.0, "%.1f..%.1f" % [delays[0], delays.back()])
	check("simulator: an unordered link lets a packet overtake one sent earlier (jitter 40 ms > spacing 5 ms)", overtaken > 100, str(overtaken))
	var ordered := NetConditions.new(5).configure("lat=75,jit=20,ordered=1")
	var last := -1
	var in_order := true
	now = 0.0
	for i in 2000:
		now += 5.0
		ordered.push(now, 1, PackedByteArray([i & 0xFF, (i >> 8) & 0xFF]))
		for item in ordered.pop_ready(now):
			var id: int = item[1][0] | (item[1][1] << 8)
			in_order = in_order and id > last
			last = id
	check("simulator: an ordered link (TCP-like) never reorders", in_order)
	var by_hand := NetConditions.new().configure(NetConditions.spec_from_options({"lag": "150", "jitter": "20", "loss": "2"}))
	check("by hand, lag=150 jitter=20 loss=2 is 75 ms each way, +/- 20 ms, 2 % lost", is_equal_approx(by_hand.latency_ms, 75.0) and is_equal_approx(by_hand.jitter_ms, 20.0) and is_equal_approx(by_hand.loss, 0.02))
	check("no lag, jitter, loss or dup option: no simulated line", NetConditions.spec_from_options({"connect": "ws://x"}) == "")
	var clean := NetConditions.new()
	clean.push(10.0, 1, PackedByteArray([1]))
	check("simulator: a clean link releases a packet at once", clean.is_clean() and clean.pop_ready(10.0).size() == 1)

# ---- packets ---------------------------------------------------------------------------------

func _commands() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var list: Array = []
	for i in 3:
		var c := NetCmd.new()
		c.seq = 131070 + i # crosses a 16-bit wrap in the header
		c.buttons = NetCmd.FIRE_HELD | NetCmd.ADS | (NetCmd.JUMP if i == 1 else 0) | NetCmd.ANALOG
		c.weapon = 1 if i == 2 else NetCmd.NO_SWITCH
		c.actions = NetCmd.ROLL | NetCmd.PING if i == 1 else 0 # one command carries the action byte
		c.left_shoulder = i == 2 # R3: one command is over the left shoulder (a bit of the first byte)
		c.move = Vector2(rng.randf_range(-1, 1), rng.randf_range(-1, 1))
		c.yaw = rng.randf_range(-PI, PI)
		c.pitch = rng.randf_range(-1.0, 0.9)
		c.aim_yaw = c.yaw + deg_to_rad(rng.randf_range(-5.0, 5.0))
		c.aim_pitch = c.pitch + deg_to_rad(rng.randf_range(-3.0, 3.0))
		c.origin_offset = Vector3(rng.randf_range(-1, 1), rng.randf_range(0, 2), rng.randf_range(-1, 1))
		c.view_tick = 65530 + i * 4 # crosses the 16-bit wrap
		c.view_gap = 3
		c.view_alpha = 4000 + i
		list.append(c.quantise())
	var bytes := NetProtocol.cmds(list, 7)
	var buf := NetProtocol.reader(bytes)
	buf.get_u8()
	var packet_match := buf.get_u8()
	var back := NetProtocol.read_cmds(buf, 65545, 131065)
	var same := back.size() == 3
	for i in mini(3, back.size()):
		var a: NetCmd = list[i]
		var b: NetCmd = back[i]
		same = same and a.seq == b.seq and a.buttons == b.buttons and a.weapon == b.weapon and a.actions == b.actions and a.move.is_equal_approx(b.move) \
			and is_equal_approx(a.yaw, b.yaw) and is_equal_approx(a.pitch, b.pitch) and absf(wrapf(a.aim_yaw - b.aim_yaw, -PI, PI)) < 1e-5 \
			and absf(a.aim_pitch - b.aim_pitch) < 1e-5 and a.origin_offset.is_equal_approx(b.origin_offset) and a.view_tick == b.view_tick \
			and a.view_gap == b.view_gap and a.view_alpha == b.view_alpha
	check("a CMDS packet reads back as the quantised commands it carried (match, sequence, buttons, aim, view across the 16-bit wrap)", same and packet_match == 7)
	var sides := back.map(func(c: NetCmd) -> bool: return c.left_shoulder)
	check("R3: the left-shoulder bit (bit 6 of the first byte) reads back on its command only", sides == list.map(func(c: NetCmd) -> bool: return c.left_shoulder) and sides.count(true) == 1, str(sides))
	_skip_repeats(list, bytes)
	check("three firing commands (touch, one weapon switch) fit in %d bytes (a tick's packet; 60 a second)" % bytes.size(), bytes.size() == 5 + 3 * (NetCmd.BASE_BYTES + 1 + NetCmd.FIRE_BYTES) + 1)
	var plain := NetCmd.new()
	plain.seq = 5
	plain.buttons = NetCmd.FIRE_HELD
	var keys_packet := NetProtocol.cmds([plain, plain, plain])
	check("three firing commands on keys and mouse take %d bytes (no extra byte)" % keys_packet.size(), keys_packet.size() == 5 + 3 * (NetCmd.BASE_BYTES + NetCmd.FIRE_BYTES))
	metric("cmds_packet_bytes_firing", bytes.size())
	var owners := [NetCmd.ROLL, NetCmd.USE, NetCmd.TOOL, NetCmd.KIT_1, NetCmd.KIT_2, NetCmd.KIT_3, NetCmd.PING, NetCmd.CROUCH]
	var union := 0
	for bit: int in owners:
		union |= bit
	check("the action bits are 8 distinct bits, one owner each, and the action flag is not a button bit",
		union == 255 and NetCmd.WIRE_ACTIONS & (15 | NetCmd.WIRE_EXTRA) == 0)
	for bit: int in owners:
		var one := NetCmd.new()
		one.actions = bit
		var b1 := NetProtocol.cmds([one])
		var r1 := NetProtocol.reader(b1)
		r1.get_u8()
		r1.get_u8()
		var got := NetProtocol.read_cmds(r1, 0, 0)
		if got.size() != 1 or (got[0] as NetCmd).actions != bit or r1.get_available_bytes() != 0:
			check("action bit %d reads back alone" % bit, false)
	var raw := NetCmd.new()
	raw.yaw = 1.234567
	raw.aim_yaw = 1.234567 + deg_to_rad(2.0)
	raw.move = Vector2(0.3337, -0.9)
	var q := NetCmd.new()
	q.yaw = raw.yaw
	q.aim_yaw = raw.aim_yaw
	q.move = raw.move
	q.quantise()
	check("quantising moves the body yaw by under 0.006 deg and the stick by under 1 %", absf(rad_to_deg(q.yaw - raw.yaw)) < 0.006 and q.move.distance_to(raw.move) < 0.01)
	var d := q.aim_direction()
	check("the aim direction points where the aim yaw and pitch say", is_equal_approx(atan2(-d.x, -d.z), q.aim_yaw) and absf(asin(d.y) - q.aim_pitch) < 1e-6)

# A packet repeats the last commands: the server steps over the ones it has run and makes only the new ones
func _skip_repeats(list: Array, bytes: PackedByteArray) -> void:
	var buf := NetProtocol.reader(bytes)
	buf.get_u8()
	buf.get_u8()
	var newest: int = (list.back() as NetCmd).seq
	var fresh := NetProtocol.read_cmds(buf, 0, newest, newest - 1)
	check("a server that has run all but the newest command of a packet makes only that one, and reads it right (the repeats are stepped over byte-exact)",
		fresh.size() == 1 and (fresh[0] as NetCmd).seq == newest and (fresh[0] as NetCmd).buttons == (list.back() as NetCmd).buttons
		and is_equal_approx((fresh[0] as NetCmd).yaw, (list.back() as NetCmd).yaw) and (fresh[0] as NetCmd).move.is_equal_approx((list.back() as NetCmd).move)
		and buf.get_available_bytes() == 0, "%d made, %d bytes left" % [fresh.size(), buf.get_available_bytes()])
	buf = NetProtocol.reader(bytes)
	buf.get_u8()
	buf.get_u8()
	check("and none when it has run them all", NetProtocol.read_cmds(buf, 0, newest, newest).is_empty() and buf.get_available_bytes() == 0)

func _snapshots() -> void:
	var units: Array = []
	for i in 10:
		units.append({"id": i, "bits": NetProtocol.U_ALIVE | (NetProtocol.U_FLOOR if i % 2 == 0 else 0), "weapon": i % 2,
			"pos": Vector3(-79.3 + i * 15.7, 3.81 + i * 0.1, -49.2 + i * 9.9), "yaw": -3.0 + i * 0.6, "pitch": 0.3, "hp": 100.0 - i * 7, "pose": i % 7}) # every pose value, weapon 0 and 1
	var events := [{"type": NetProtocol.EV_KILL, "id": 65535, "victim": 3, "killer": 7, "headshot": true}]
	var shared := NetProtocol.snapshot_shared({"blue": 160, "red": 12, "over": false, "winner_blue": false,
		"flags": [[1, false, 100.0], [0, true, -37.0], [2, false, -100.0]], "units": units, "events": events, "scores": []})
	var own := {"vel": Vector3(6.5, -3.2, -1.1), "coyote": 0.1, "jump_buffer": 0.08, "was_on_floor": true, "weapon": 1, "ammo": [30, 7],
		"reloading": true, "reload_left": 0.73, "cooldown": -0.004, "bloom": 3.5, "bandage_cd": 12.5, "blazing_cd": 0.0, "blazing_left": 4.25, "respawn_left": 0.0}
	var client_events := [{"type": NetProtocol.EV_HIT, "id": 9, "seq": 70001, "target": 6, "headshot": true, "killed": false, "damage": 18.0, "pos": Vector3(1, 2, 3)},
		{"type": NetProtocol.EV_SHOT, "shooter": 4, "surface": 2, "blazing": true, "to": Vector3(10, 1, -5), "normal": Vector3(0, 1, 0)}]
	var bytes := NetProtocol.snapshot(3, 123456, 70001, 61234, shared, own, client_events)
	var buf := NetProtocol.reader(bytes)
	buf.get_u8()
	var s := NetProtocol.read_snapshot(buf)
	var worst := 0.0
	var same: bool = s.units.size() == 10
	for i in mini(10, s.units.size()):
		worst = maxf(worst, (s.units[i].pos as Vector3).distance_to(units[i].pos))
		same = same and s.units[i].bits == units[i].bits and s.units[i].weapon == units[i].weapon and s.units[i].pose == units[i].get("pose", 0) and absf(wrapf(s.units[i].yaw - units[i].yaw, -PI, PI)) < 0.0002 and s.units[i].hp == units[i].hp
	check("a snapshot reads back: header, 10 units (bits, weapon, yaw, hp), flags, tickets", same and s.tick == 123456 and s.ack == 70001 and s.match_ms == 61234
		and s.blue == 160 and s.red == 12 and s.flags.size() == 3 and s.flags[1][1] == true and s.flags[1][2] == -37.0 and s.flags[2][0] == 2)
	check("snapshot positions come back within 3.4 mm (1/256 m per axis)", worst <= 0.0034, "%.4f m" % worst)
	check("the own section reads back (velocity, timers, ammo, cooldowns)", (s.own.vel as Vector3).distance_to(own.vel) < 0.01 and s.own.ammo == [30, 7]
		and s.own.reloading and absf(s.own.reload_left - 0.73) < 0.002 and absf(s.own.bandage_cd - 12.5) < 0.01 and absf(s.own.blazing_left - 4.25) < 0.01 and s.own.was_on_floor)
	var kinds: Array = s.events.map(func(e: Dictionary) -> int: return e.type)
	check("the events read back: a kill (shared), a hit confirmation and a shot (own)", kinds == [NetProtocol.EV_KILL, NetProtocol.EV_HIT, NetProtocol.EV_SHOT]
		and s.events[0].id == 65535 and s.events[0].headshot and s.events[1].seq == 70001 & 0xFFFF and s.events[1].damage == 18.0 and s.events[2].surface == 2 and s.events[2].blazing)
	metric("snapshot_bytes", bytes.size())
	var wbuf := NetProtocol.reader(NetProtocol.welcome(3, 258, 123456, 60, 3, "lighthouse"))
	var w := NetProtocol.read_welcome(wbuf) if wbuf.get_u8() == NetProtocol.WELCOME else {}
	check("WELCOME reads back: version, seat, match, tick, the two rates and the map's id", w.get("version") == NetProtocol.VERSION and w.get("seat") == 3
		and w.get("match_id") == 258 & 0xFF and w.get("tick") == 123456 and w.get("tick_rate") == 60 and w.get("snap_every") == 3 and w.get("map") == "lighthouse", str(w))
	check("a full snapshot for 10 units stays under 250 bytes (%d): 20 a second is under 5 kB/s" % bytes.size(), bytes.size() < 250)

# ---- the transport seam on a real socket ---------------------------------------------------------

func _loopback() -> void:
	var port := -1
	for p in range(Ports.at(9095), Ports.at(9100)):
		var probe := TCPServer.new()
		if probe.listen(p) == OK:
			probe.stop()
			port = p
			break
	if port < 0:
		skip("transport loopback", "no free port in 9095-9099")
		return
	var server := NetTransport.new()
	var client := NetTransport.new()
	check("transport: the server listens on %d" % port, server.listen(port, "127.0.0.1") == OK)
	client.use_webrtc = false # this part measures the WebSocket alone (as with transport=ws)
	client.up.configure("lat=40")
	client.down.configure("lat=40")
	client.connect_to("ws://127.0.0.1:%d" % port)
	var until := Time.get_ticks_msec() + 4000
	while client.state() != NetTransport.State.CONNECTED and Time.get_ticks_msec() < until:
		server.poll()
		client.poll()
		OS.delay_msec(5)
	check("transport: the client connects", client.state() == NetTransport.State.CONNECTED)
	var rtts: Array = []
	var sent_ms := 0.0
	for i in 5:
		sent_ms = NetTransport.now_ms()
		client.send(NetTransport.SERVER_PEER, PackedByteArray([7, i]))
		var answered := false
		until = Time.get_ticks_msec() + 2000
		while not answered and Time.get_ticks_msec() < until:
			server.poll()
			for packet in server.receive():
				server.send(packet[0], packet[1])
			server.poll_out()
			client.poll()
			for packet in client.receive():
				answered = packet[1][1] == i
			OS.delay_msec(1)
		rtts.append(NetTransport.now_ms() - sent_ms)
	rtts.sort()
	metric("loopback_rtt_ms_at_40_each_way", percentile(rtts, 0.5))
	between("transport: a round trip through 40 ms each way takes 80 ms (+/- 15)", percentile(rtts, 0.5), 78.0, 95.0, " ms")
	check("transport: bytes are counted with the WebSocket framing (2 B header + 4 B client mask)", client.stats[NetTransport.SERVER_PEER].sent_bytes == 5 * (2 + 2 + 4))
	check("transport: with no WebRTC channel the game packets ride the WebSocket", client.channel_of(NetTransport.SERVER_PEER) == "websocket")
	client.close()
	server.close()
	await frames(1)
	var ice := NetTransport.ice_from_options({"ice": "stun:stun.example:3478,turn:turn.example:3478", "ice_user": "u", "ice_pass": "p"})
	check("ice=stun:...,turn:... with ice_user/ice_pass becomes two ICE servers, the TURN one with its login",
		ice.size() == 2 and ice[0].urls == ["stun:stun.example:3478"] and not ice[0].has("username") and ice[1].username == "u" and ice[1].credential == "p")
	check("no ice option: no ICE server (direct and LAN routes only)", NetTransport.ice_from_options({}).is_empty())
	await _rtc_loopback(port)

# The WebRTC wire in one process: the client offers over the WebSocket, the channel opens, an unreliable packet
# takes it and a reliable one the WebSocket. Skipped where the extension is not installed.
func _rtc_loopback(port: int) -> void:
	if not NetTransport.webrtc_available():
		skip("transport: a WebRTC data channel opens next to the WebSocket", "the webrtc-native extension is not installed (tools/fetch_webrtc.sh)")
		return
	var server := NetTransport.new()
	var client := NetTransport.new()
	server.listen(port, "127.0.0.1")
	client.connect_to("ws://127.0.0.1:%d" % port)
	var until := Time.get_ticks_msec() + 8000
	while client.channel_of(NetTransport.SERVER_PEER) != "webrtc" and Time.get_ticks_msec() < until:
		server.poll()
		client.poll()
		OS.delay_msec(5)
	check("transport: the client offers a WebRTC data channel over the WebSocket and it opens", client.channel_of(NetTransport.SERVER_PEER) == "webrtc",
		str(client.rtc_log.slice(-3)))
	var got := {}
	client.send(NetTransport.SERVER_PEER, PackedByteArray([7, 1]), true)
	client.send(NetTransport.SERVER_PEER, PackedByteArray([7, 2]), false)
	until = Time.get_ticks_msec() + 3000
	while got.size() < 2 and Time.get_ticks_msec() < until:
		server.poll()
		client.poll()
		for packet in server.receive():
			got[packet[1][1]] = true
		OS.delay_msec(5)
	var row: Dictionary = client.stats[NetTransport.SERVER_PEER]
	check("transport: an unreliable packet takes the channel, a reliable one the WebSocket; both arrive", got.size() == 2 and row.rtc_packets == 1)
	client.close()
	server.close()
	await frames(1)

# ---- hit boxes in maths ---------------------------------------------------------------------------

func _analytic_hit_boxes() -> void:
	var target: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	place(target, Vector3(3.0, 40.0, 30.0), 37.0) # in the air: nothing but the unit near the rays
	await frames(3) # the physics engine sees the areas where the unit now stands
	var space := target.get_world_3d().direct_space_state
	var others: Array[RID] = []
	for c in characters():
		if c != target:
			others.append_array(c.hit_box_rids)
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var disagree: Array = []
	var worst_point := 0.0
	var hits := 0
	var tested := 2000
	var centre := target.global_position + Vector3(0.0, 1.1, 0.0)
	for i in tested:
		var from := centre + Vector3(rng.randf_range(-1, 1), rng.randf_range(-0.6, 0.6), rng.randf_range(-1, 1)).normalized() * rng.randf_range(4.0, 25.0)
		var aim := centre + Vector3(rng.randf_range(-0.5, 0.5), rng.randf_range(-1.1, 0.8), rng.randf_range(-0.5, 0.5))
		var dir := (aim - from).normalized()
		var query := PhysicsRayQueryParameters3D.create(from, from + dir * 60.0, 8, others)
		query.collide_with_areas = true
		query.collide_with_bodies = false
		var engine := space.intersect_ray(query)
		var maths := NetLagComp.ray_unit(target, target.global_position, target.rotation.y, from, dir, 60.0)
		if engine.is_empty() != maths.is_empty() or (not engine.is_empty() and engine.collider != maths.collider):
			disagree.append(i)
			continue
		if not engine.is_empty():
			hits += 1
			worst_point = maxf(worst_point, (engine.position as Vector3).distance_to(maths.position))
	metric("analytic_disagreements", disagree.size())
	check("the hit boxes in maths agree with the physics engine on %d random rays (%d hits): same box or both miss" % [tested, hits],
		disagree.size() <= tested / 500 and hits > tested / 5, "%d disagree" % disagree.size())
	check("and on where the round strikes (worst %.4f m)" % worst_point, worst_point < 0.01)

func _rewind() -> void:
	var target: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	var shooter: BaseCharacter = team_units(BaseCharacter.Team.BLUE)[0]
	place(shooter, Vector3(0.0, 40.0, 20.0), 0.0)
	var lag := NetLagComp.new(60)
	for t in range(1, 31):
		target.global_position = Vector3(-3.0 + 0.2 * t, 40.0, 0.0) # 12 m/s along x
		lag.record(t, [target, shooter])
	await frames(2)
	var torso := (target.get_node("HitBoxes/TorsoHitBox") as Node3D).global_position
	var from := Vector3(0.0, torso.y, 20.0)
	# tick 21: the target stood at x = 1.2; it now stands at x = 3.0
	lag.view = [21, 0, 0]
	var past := Vector3(1.2, torso.y, 0.0)
	var query := PhysicsRayQueryParameters3D.create(from, from + (past - from).normalized() * 100.0, 1 | 8)
	var r := lag.resolve(query, shooter)
	check("rewind: a shot at where the target stood 9 ticks ago (150 ms) hits it there", not r.is_empty() and r.collider is HitBox and (r.collider as HitBox).character == target,
		str(r.get("position", "miss")))
	var now_query := PhysicsRayQueryParameters3D.create(from, from + (Vector3(3.0, torso.y, 0.0) - from).normalized() * 100.0, 1 | 8)
	now_query.collide_with_areas = true # as WeaponBase.fire asks
	r = lag.resolve(now_query, shooter)
	check("rewind: the same shot at where it stands now misses (it was not there then)", r.is_empty() or not (r.collider is HitBox))
	# between two snapshots: ticks 21 and 24 at alpha 1/3 is tick 22 (x = 1.4)
	lag.view = [21, 3, NetCmd.ALPHA_MAX / 3]
	query = PhysicsRayQueryParameters3D.create(from, from + (Vector3(1.4, torso.y, 0.0) - from).normalized() * 100.0, 1 | 8)
	r = lag.resolve(query, shooter)
	check("rewind: between two snapshots it interpolates as the client drew it", not r.is_empty() and r.collider is HitBox and absf((r.position as Vector3).x - 1.4) < 0.3)
	# with no interpolation delay a view 25 ticks old (417 ms) is past the 200 ms cap: tested 12 ticks back (tick 18, x = 0.6)
	var clamped_before := lag.clamped
	lag.interp_ms = 0.0
	lag.view = [5, 0, 0]
	query = PhysicsRayQueryParameters3D.create(from, from + (Vector3(0.6, torso.y, 0.0) - from).normalized() * 100.0, 1 | 8)
	r = lag.resolve(query, shooter)
	check("rewind: a view older than 200 ms of lag is tested at the 200 ms cap", lag.clamped == clamped_before + 1 and not r.is_empty() and r.collider is HitBox,
		"clamped %d, %s" % [lag.clamped - clamped_before, str(r.get("position", "miss"))])
	# the shooter's interpolation delay rides on top of the cap: 100 ms of it makes 18 ticks back fine (tick 12, x = -0.6)
	lag.interp_ms = 100.0
	clamped_before = lag.clamped
	lag.view = [12, 0, 0]
	query = PhysicsRayQueryParameters3D.create(from, from + (Vector3(-0.6, torso.y, 0.0) - from).normalized() * 100.0, 1 | 8)
	r = lag.resolve(query, shooter)
	check("rewind: the shooter's interpolation delay (100 ms) is compensated on top of the 200 ms of lag", lag.clamped == clamped_before and not r.is_empty() and r.collider is HitBox)
	lag.enabled = false
	r = lag.resolve(now_query, shooter)
	check("rewind off: the live world answers (the unit stands where it is now)", not r.is_empty() and r.collider is HitBox)
	lag.view = []

# ---- the shared command step ---------------------------------------------------------------------

func _shared_step() -> void:
	var unit: BaseCharacter = team_units(BaseCharacter.Team.BLUE)[1]
	var start := Vector3(-30.0, 1.0, -36.0)
	place(unit, start, -90.0)
	await frames(30)
	var cmds: Array = []
	var rng := RandomNumberGenerator.new()
	rng.seed = 21
	for i in 240:
		var c := NetCmd.new()
		c.seq = i + 1
		c.move = Vector2(rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized() if i % 40 < 30 else Vector2.ZERO
		c.yaw = -PI / 2.0 + sin(i * 0.05)
		c.buttons = NetCmd.JUMP if i % 60 == 10 else 0
		cmds.append(c.quantise())
	var still := NetCmd.new()
	still.yaw = -PI / 2.0
	still.quantise()
	var runs: Array = []
	for attempt in 2:
		# the same full state each time: placed, then settled on the floor (the body's floor contact is state too)
		place(unit, start, -90.0)
		unit._coyote_timer = 0.0
		unit._jump_buffer_timer = 0.0
		for i in 30:
			NetSim.replay_move(unit, still, TICK)
			await physics_frame
		var seat := NetSim.Seat.new()
		var path: Array = []
		for c: NetCmd in cmds:
			NetSim.step(unit, c, seat, TICK, false)
			path.append(unit.global_position)
			await physics_frame
		runs.append(path)
	var worst := 0.0
	for i in cmds.size():
		worst = maxf(worst, (runs[0][i] as Vector3).distance_to(runs[1][i]))
	metric("shared_step_worst_divergence_m", worst)
	check("the same 240 commands from the same state give the same path (prediction is exact)", worst < 1e-4, "%.6f m" % worst)
	check("and the path went somewhere (moved %.1f m, jumped)" % (runs[0].back() as Vector3).distance_to(start), (runs[0].back() as Vector3).distance_to(start) > 1.0)
	# the movement-only replay walks the same path
	place(unit, start, -90.0)
	unit._coyote_timer = 0.0
	unit._jump_buffer_timer = 0.0
	for i in 30:
		NetSim.replay_move(unit, still, TICK)
		await physics_frame
	var replay_worst := 0.0
	for i in cmds.size():
		NetSim.replay_move(unit, cmds[i], TICK)
		replay_worst = maxf(replay_worst, unit.global_position.distance_to(runs[0][i]))
		await physics_frame
	check("replaying the commands (movement only) walks the same path", replay_worst < 1e-4, "%.6f m" % replay_worst)

# ---- the puppet contract (scripts/sim/unit_state.gd, the replay lane's file, used here as it is) --------------

func _puppets() -> void:
	var source: BaseCharacter = team_units(BaseCharacter.Team.RED)[2]
	var puppet: BaseCharacter = team_units(BaseCharacter.Team.RED)[3]
	place(source, Vector3(20.0, 1.0, -36.0), 45.0)
	source.switch_weapon(1)
	await frames(10)
	var state := UnitState.capture(source)
	check("capture: position, yaw, weapon, alive, hp", (state.pos as Vector3).is_equal_approx(source.global_position) and is_equal_approx(state.yaw, source.rotation.y)
		and state.weapon == 1 and state.alive and state.hp == source.health_component.current_hp)
	UnitState.apply(puppet, state)
	check("apply: the puppet stands there, faces that way, holds that weapon, and its AI and physics are off",
		puppet.global_position.is_equal_approx(source.global_position) and is_equal_approx(puppet.rotation.y, source.rotation.y) and puppet.current_weapon_index == 1
		and not puppet.is_physics_processing() and not brain_of(puppet).is_physics_processing() and UnitState.is_puppet(puppet))
	# walking: the clip follows the velocity, on the ground (a puppet never touches the physics floor itself)
	for i in 20:
		UnitState.apply(puppet, {"pos": Vector3(20.0 + i * 0.1, 0.0, -36.0), "vel": puppet.global_transform.basis * Vector3(0, 0, -6.0), "floor": true})
		await process_frame
	check("a puppet moving forward on the ground plays walk, not jump", puppet.visual.locomotion_state() == &"walk", str(puppet.visual.locomotion_state()))
	UnitState.apply(puppet, {"vel": Vector3(0, 2.0, 0), "floor": false})
	await process_frame
	check("in the air it plays jump", puppet.visual.locomotion_state() == &"jump")
	if puppet.visual.fit_for_two_hands():
		UnitState.apply(puppet, {"vel": puppet.global_transform.basis * Vector3(0, 0, -6.0), "floor": true})
		await frames(20)
		var gap: Vector2 = puppet.visual.hold_gap()
		check("a puppet's hands stay on its gun (left gap %.3f m < 3 cm)" % gap.y, gap.y < 0.03 and gap.x < 0.03)
	else:
		skip("a puppet's hands stay on its gun", "this skin cannot hold two-handed: " + puppet.visual.arm_fit_report())
	var died := [0]
	puppet.health_component.died.connect(func(_k: Node) -> void: died[0] += 1)
	UnitState.apply(puppet, {"alive": false})
	UnitState.apply(puppet, {"alive": false})
	check("alive -> dead: the unit dies once (death clip, its hit boxes out)", died[0] == 1 and puppet.health_component.is_dead and puppet.collision_layer == 0)
	UnitState.apply(puppet, {"alive": true, "pos": Vector3(25.0, 0.0, -36.0)})
	check("dead -> alive: full health, standing, still a puppet", not puppet.health_component.is_dead and puppet.health_component.current_hp == puppet.health_component.max_hp
		and not puppet.is_physics_processing() and UnitState.is_puppet(puppet))

# ---- the match's three roles ---------------------------------------------------------------------

func _roles() -> void:
	await boot(3)
	check("offline (no net arguments): the match seats the human player, nothing networked runs",
		gm.net_role == GameManager.NetRole.OFFLINE and player() != null and NetBoot.mode == NetBoot.Mode.OFFLINE
		and root.get_node_or_null("NetServer") == null and root.get_node_or_null("NetClient") == null and not player().net_driver.is_valid())
	var offline_tickets := [gm.blue_tickets, gm.red_tickets]
	var menu_rows := main_node.get_node("PauseMenu/Root/Panel/Rows")
	check("offline with no server address: the pause menu has no online entry", menu_rows.get_node_or_null("NetButton") == null)
	await unboot()
	NetBoot.server_url = "ws://127.0.0.1:9"
	await boot(3)
	var entry := main_node.get_node_or_null("PauseMenu/Root/Panel/Rows/NetButton") as Button
	check("with a server address configured the pause menu offers \"Play online\", above Restart", entry != null and entry.text == "Play online"
		and entry.get_index() < (main_node.get_node("PauseMenu") as PauseMenu).restart_button.get_index())
	NetBoot.server_url = ""
	await unboot()
	# the server's match: the player's slot is a bot, the tickets are the same
	paused = false
	seed(3)
	main_node = load(MAIN_SCENE).instantiate()
	(main_node.get_node("GameManager") as GameManager).net_role = GameManager.NetRole.SERVER
	root.add_child(main_node)
	gm = main_node.get_node("GameManager")
	await frames(3)
	check("server role: 10 bots and no player; the blue leader's slot is the bot Pat", characters().size() == 10 and player() == null
		and characters().any(func(c: BaseCharacter) -> bool: return c.character_name == "Pat" and c.team == BaseCharacter.Team.BLUE))
	check("server role: the same tickets as offline after the spawn", [gm.blue_tickets, gm.red_tickets] == offline_tickets, "%s vs %s" % [[gm.blue_tickets, gm.red_tickets], offline_tickets])
	await _server_in_process()
	await unboot()
	main_node = load(MAIN_SCENE).instantiate()
	(main_node.get_node("GameManager") as GameManager).net_role = GameManager.NetRole.CLIENT
	root.add_child(main_node)
	gm = main_node.get_node("GameManager")
	await frames(30)
	check("client role: the match spawns nobody, runs no clock and bleeds no ticket (the server's snapshots fill it)",
		characters().is_empty() and gm.match_time == 0.0 and gm.blue_tickets == gm.starting_tickets and gm.starting_tickets == MapRegistry.active().tickets and not gm.is_physics_processing())
	await unboot()
	check("the ping line reads as it should", NetHud.ping_text(-1.0) == "Ping --" and NetHud.ping_text(47.6) == "Ping 48 ms"
		and NetHud.ping_colour(40.0).g > NetHud.ping_colour(200.0).g)
	check("the fps follows the ping on that line", NetHud.fps_text(59.6) == "   60 fps")
	var ping := NetProtocol.read_ping(_after_type(NetProtocol.ping(123456, 48, 60)))
	var bare := NetProtocol.read_ping(_after_type(NetProtocol.ping(77)))
	var old := StreamPeerBuffer.new() # an older client's ping: the time alone
	old.put_u32(99)
	old.seek(0)
	var old_read := NetProtocol.read_ping(old)
	check("a ping carries the client's own ping and fps for the server's log; unknown and an older client's ping read as -1",
		ping.client_ms == 123456 and ping.rtt_ms == 48 and ping.fps == 60 and bare.client_ms == 77 and bare.rtt_ms == -1 and bare.fps == -1
		and old_read.client_ms == 99 and old_read.rtt_ms == -1 and old_read.fps == -1, "%s %s %s" % [ping, bare, old_read])

func _after_type(bytes: PackedByteArray) -> StreamPeerBuffer:
	var buf := NetProtocol.reader(bytes)
	buf.get_u8()
	return buf

# A NetServer bound to the booted server-role match, in this process: what it takes out of a match nobody watches,
# and that it posts no play statistics even on a machine whose player said yes.
func _server_in_process() -> void:
	var port := -1
	for candidate in range(Ports.at(9096), Ports.at(9100)):
		var probe := TCPServer.new()
		if probe.listen(candidate, "127.0.0.1") == OK:
			probe.stop()
			port = candidate
			break
	if not check("a free port in 9096-9099 for the in-process server", port > 0):
		return
	var telemetry := root.get_node_or_null("Telemetry") as TelemetryService
	var posts: Array = []
	ProjectSettings.set_setting(TelemetryService.HOST_SETTING, "https://stats.invalid")
	ProjectSettings.set_setting(TelemetryService.KEY_SETTING, "phc_check")
	FeelSettings.statistics_consent = FeelSettings.CONSENT_YES
	FeelSettings.anonymous_id = "check-id"
	if telemetry:
		telemetry.sender = func(url: String, _body: String) -> void: posts.append(url)
	GameSettings.set_difficulty("hard") # what the player of this machine last chose in the pause menu
	var had := ["Killcam", "MatchReplay", "ReplayRecorder"].filter(func(n: String) -> bool: return main_node.has_node(n))
	var server := NetServer.new({"port": port})
	root.add_child(server)
	server.bind_match(main_node)
	await frames(3)
	check("server: the killcam, the finish replay and the replay ring leave a match nobody watches (the scene had %s)" % str(had),
		had.size() == 3 and not main_node.has_node("Killcam") and not main_node.has_node("MatchReplay") and not main_node.has_node("ReplayRecorder"))
	# a sound played under a node that does not process is never cleaned up (Godot 4.3): 75 MB a minute on the host
	var fxs: Array = []
	for unit in characters():
		for weapon in unit.weapons:
			fxs.append_array(weapon.get_children().filter(func(n: Node) -> bool: return n is WeaponFX))
	check("server: no sound is played (every unit's voice silent, all %d weapon effects off): none piles up" % fxs.size(),
		characters().size() == 10 and characters().all(func(u: BaseCharacter) -> bool: return u.visual == null or u.visual.silent)
		and fxs.size() >= 10 and fxs.all(func(f: WeaponFX) -> bool: return not f.enabled))
	var normal := load(GameSettings.DIFFICULTY_PATHS["normal"]) as BotDifficulty
	var red_brains := characters().filter(func(c: BaseCharacter) -> bool: return c.team == BaseCharacter.Team.RED).map(func(c: BaseCharacter) -> BotBrain: return c.get_node("BotBrain") as BotBrain)
	check("server: the enemy bots play at normal, not at the difficulty in this machine's settings (hard)", GameSettings.difficulty == "normal"
		and red_brains.size() == 5 and red_brains.all(func(b: BotBrain) -> bool: return b.difficulty == normal))
	if check("the Telemetry autoload is running, set up to send (host, key, a yes)", telemetry != null and telemetry.enabled()):
		telemetry.track("match_start", {"difficulty": "normal"})
		telemetry.flush()
		check("server: no statistics leave it (the batch goes to a sender that posts nothing)", posts.is_empty(), str(posts))
		telemetry.queue.clear()
		telemetry.sender = telemetry._post
	ProjectSettings.set_setting(TelemetryService.HOST_SETTING, "")
	ProjectSettings.set_setting(TelemetryService.KEY_SETTING, "")
	FeelSettings.statistics_consent = FeelSettings.CONSENT_UNASKED
	FeelSettings.anonymous_id = ""
	GameSettings.set_difficulty("normal")
	await _ray_start_clamp(server)
	server.queue_free()
	Engine.max_fps = 0 # the server capped the frame rate for its idle loop: this suite runs as fast as it can
	await frames(2)

# ---- R2: the server clamps the crosshair ray's start (GAME_DESIGN 7.2) ----------------------------------

var _honest_starts: Array = [] # [what, ray start - feet] from the real camera rig, facing east
const START_YAW: float = -PI / 2.0

## Where an honest client's crosshair ray starts (NetClient._read_input sends ray[0] - feet), from the real CameraRig:
## hip and aimed, the arm's shoulder slid in by a wall on the right (a wall hug), the arm folded by a wall behind, the
## camera shaking at full trauma, every pitch the rig allows, and both shoulders (the left one mirrored: R3's
## shoulder swap is designed, not built).
func _honest_ray_starts() -> void:
	var p := player()
	var rig := p.camera_pivot
	var b := Basis(Vector3.UP, START_YAW)
	var at := Vector3(-22.0, 0.0, -27.0) # the Cove's open lane
	var ground := root.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3.UP * 40.0, at + Vector3.DOWN * 10.0, 1))
	at.y = (ground.position as Vector3).y if not ground.is_empty() else 0.0
	place(p, at, rad_to_deg(START_YAW))
	var slab := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	(shape.shape as BoxShape3D).size = Vector3(0.4, 3.0, 3.0)
	slab.add_child(shape)
	for state: String in ["hip", "aimed", "wall hug on the right (shoulder slid in)", "wall right behind (arm folded)", "full trauma (shaking)"]:
		rig.is_aiming = state == "aimed"
		slab.position = Vector3(0.0, -50.0, 0.0)
		if state.begins_with("wall hug"):
			slab.position = at + b.x * 0.62 + Vector3.UP * 1.5 # its face 0.42 m right of the body's centre (radius 0.4)
			slab.rotation.y = START_YAW
		elif state.begins_with("wall right behind"):
			slab.position = at + b.z * 0.62 + Vector3.UP * 1.5
			slab.rotation.y = START_YAW + PI / 2.0
		if slab.get_parent() == null:
			main_node.add_child(slab)
		await sim_seconds(0.5)
		var pitch := CameraRig.PITCH_MIN
		while pitch <= CameraRig.PITCH_MAX + 0.001:
			rig.rotation.x = minf(pitch, CameraRig.PITCH_MAX)
			for sample in (30 if state.begins_with("full trauma") else 1):
				if state.begins_with("full trauma"):
					rig.trauma = 1.0
				await process_frame
				await physics_frame
				var ray := rig.aim_ray(p.global_position + Vector3(0.0, p.aim_height, 0.0))
				var off: Vector3 = ray[0] - p.global_position
				_honest_starts.append([state, off])
				if state == "hip" or state == "aimed":
					var right := b.x
					_honest_starts.append([state + ", left shoulder", off - 2.0 * off.dot(right) * right])
			pitch += deg_to_rad(10.0)
	rig.is_aiming = false
	rig.trauma = 0.0
	rig.rotation.x = 0.0
	slab.queue_free()
	await frames(2)
	var chest := Vector3(0.0, p.aim_height, 0.0)
	var worst := 0.0
	var worst_what := ""
	for row in _honest_starts:
		var d: float = (row[1] - chest).length()
		if d > worst:
			worst = d
			worst_what = row[0]
	var by_state := {}
	for row in _honest_starts:
		by_state[row[0]] = maxf(by_state.get(row[0], 0.0), (row[1] - chest).length())
	metric("honest_ray_start_from_chest_max_m", worst)
	print("INFO  %d honest crosshair ray starts: the farthest from the chest is %.3f m (%s); by state %s" % [_honest_starts.size(), worst, worst_what,
		str(by_state.keys().map(func(k: String) -> String: return "%s %.3f" % [k, by_state[k]]))])

## The seat's clamp, run by the server on commands it was handed: honest starts stay as sent, far ones come in to the
## radius (measured from the chest, never from the feet). Read on the commands after the server ran them.
func _ray_start_clamp(server: NetServer) -> void:
	var peer := 4242
	server._on_peer_joined(peer)
	server._handle(peer, NetProtocol.hello("Honest", 0))
	var c: NetServer.Client = server.clients.get(peer)
	if not check("R2: a test seat is taken on the in-process server", c != null and c.seat >= 0):
		return
	var unit := server.seats[c.seat]
	var radius := 0.6 # the design's figure; scripts/shot_line.gd holds the one in force
	if ResourceLoader.exists("res://scripts/shot_line.gd"):
		radius = (load("res://scripts/shot_line.gd") as Script).get_script_constant_map().get("ORIGIN_RADIUS", radius)
	var chest := Vector3(0.0, unit.aim_height, 0.0)
	var rows: Array = [] # [what, sent offset, NetCmd]
	# every calm start, and the 40 shaking ones farthest from the chest (a seat runs one command a tick)
	var shaking := _honest_starts.filter(func(r: Array) -> bool: return str(r[0]).begins_with("full trauma"))
	shaking.sort_custom(func(x: Array, y: Array) -> bool: return (x[1] - chest).length() > (y[1] - chest).length())
	for row in _honest_starts.filter(func(r: Array) -> bool: return not str(r[0]).begins_with("full trauma")) + shaking.slice(0, 40):
		rows.append([row[0], row[1]])
	var b := Basis(Vector3.UP, START_YAW)
	for dir: Vector3 in [b.x, -b.x, Vector3.UP, Vector3.DOWN, -b.z, b.z, (b.x + Vector3.UP - b.z).normalized()]:
		rows.append(["far", chest + dir * (radius + 0.5)])
	var seq := 0
	for row in rows:
		seq += 1
		var cmd := NetCmd.new()
		cmd.seq = seq
		cmd.buttons = NetCmd.FIRE_HELD
		cmd.yaw = START_YAW
		cmd.aim_yaw = START_YAW
		cmd.origin_offset = row[1]
		cmd.view_tick = server.tick - server.tick % NetServer.SNAP_EVERY
		row.append(cmd)
		c.pending[seq] = cmd
		if seq % 4 == 0:
			await physics_frame
	var until := Time.get_ticks_msec() + 5000
	while c.last_seq < seq and Time.get_ticks_msec() < until:
		await physics_frame
	var honest_moved: Array = []
	var far_kept: Array = []
	var worst_far := 0.0
	for row in rows:
		var sent: Vector3 = row[1]
		var got: Vector3 = (row[2] as NetCmd).origin_offset
		if row[0] == "far":
			worst_far = maxf(worst_far, (got - chest).length())
			if (got - chest).length() > radius + 0.001 or (got - chest).normalized().dot((sent - chest).normalized()) < 0.999:
				far_kept.append("%.2f m" % (got - chest).length())
		elif not got.is_equal_approx(sent):
			honest_moved.append("%s: %.3f m" % [row[0], (got - chest).length()])
	check("R2: honest crosshair ray starts (%d: hip, aimed, both shoulders, a wall hug, a folded arm, full shake, every pitch) are left as sent" % (rows.size() - 7),
		c.last_seq == seq and honest_moved.is_empty(), "%d moved: %s" % [honest_moved.size(), str(honest_moved.slice(0, 4))])
	check("R2: a ray start %.2f m from the chest (7 directions) is clamped to %.2f m from it, the same way out" % [radius + 0.5, radius],
		c.last_seq == seq and far_kept.is_empty(), "farthest after the server: %.2f m; not clamped: %s" % [worst_far, str(far_kept)])
	server._drop(peer)

# ---- touch aim assist on the online input path ----------------------------------------------------

# Online, the client reads the thumbs (NetClient._read_devices) where Player reads them offline. The assist must
# still steer the look there, and that look is the yaw the command sends.
func _touch_assist_online() -> void:
	await boot(31)
	await freeze_ai()
	var p := player()
	p.set_physics_process(true)
	var reds := team_units(BaseCharacter.Team.RED)
	for i in reds.size():
		place(reds[i], Vector3(60.0 + i * 3.0, 0.05, 20.0))
	var home := Vector3(-8.0, 0.05, -28.0) # the open lane touch_assist uses
	place(p, home, -90.0)
	var foe: BaseCharacter = reds[0]
	place(foe, home + Vector3(15.0, 0.0, 0.0))
	await frames(10)
	var reader := NetClient.new({})
	var sent: Array = []
	p.net_driver = func(delta: float) -> void:
		var cmd := NetCmd.new()
		reader._read_devices(cmd, p, delta)
		cmd.yaw = p.rotation.y
		sent.append(cmd)
	p.touch.active = true
	for i in 4: # the crosshair 3 degrees left of the foe's body point
		var local: Vector3 = p.camera.global_transform.affine_inverse() * (foe.global_position + Vector3(0.0, foe.aim_height, 0.0))
		p.look(atan2(-local.x, -local.z), atan2(local.y, -local.z))
		await frames(1)
	p.look(deg_to_rad(3.0), 0.0)
	await frames(3)
	var before := p.rotation.y
	p.touch.aim_held = true
	await sim_seconds(0.4)
	var turned := absf(wrapf(p.rotation.y - before, -PI, PI))
	check("online, the touch aim assist still pulls the view toward the foe on the aim press (%.2f deg)" % rad_to_deg(turned),
		p.aim_assist.enabled and turned > deg_to_rad(0.5) and turned <= deg_to_rad(p.aim_assist.config.pull_max_deg) + 0.0001)
	check("and the commands carry it: aim held, the stick as analog, the steered yaw", not sent.is_empty() and (sent.back() as NetCmd).has(NetCmd.ADS)
		and is_equal_approx((sent.back() as NetCmd).yaw, p.rotation.y))
	p.touch.aim_held = false
	p.touch.move = Vector2(0.4, 0.0)
	await frames(2)
	check("a stick on the thumb is sent as analog input", (sent.back() as NetCmd).has(NetCmd.ANALOG) and (sent.back() as NetCmd).move.is_equal_approx(Vector2(0.4, 0.0)))
	p.touch.move = Vector2.ZERO
	p.touch.active = false
	p.net_driver = Callable()
	reader.free()
	await unboot()

# ---- a server that wakes from sleep -------------------------------------------------------------------

## Railway's Serverless server takes about 3 s to say WELCOME after it wakes (measured 2026-11-20). The client counted
## that wait as silence and showed "Connection lost" for a second right after joining.
func _welcome_after_a_slow_wake() -> void:
	var c := NetClient.new({})
	c._last_snap_ms = NetTransport.now_ms() - 4.0 * NetClient.LOST_AFTER_MS / 3.0 # connected 4 s ago, nothing since
	c._on_welcome(0, 1, "")
	var silent := NetTransport.now_ms() - c._last_snap_ms
	check("a WELCOME after a slow wake starts the lost clock: no 'Connection lost' before the first snapshot (silent %.0f ms, limit %.0f)" % [silent, NetClient.LOST_AFTER_MS],
		c.seat == 0 and silent < NetClient.LOST_AFTER_MS)
	c.free()

# ---- the offline game is unchanged ---------------------------------------------------------------

func _offline_unchanged() -> void:
	var f := FileAccess.open(BASELINE, FileAccess.READ)
	if f == null:
		check("the offline baseline file exists", false, BASELINE)
		return
	var base: Dictionary = JSON.parse_string(f.get_as_text())
	# The frozen minute binds to the C math library: a libm that returns other bits plays another minute (glibc 2.43
	# does; 2.36 and 2.39 agree). The numbers are recorded in a Debian 12 container with the libm fingerprint beside
	# them. Same fingerprint: the numbers must match exactly. Another one: a WARN here, a FAIL in CI (CI=true), so a
	# runner image upgrade cannot switch the check off quietly. Every machine also plays each minute twice.
	var libm: String = preload("res://tests/ci/libm.gd").fingerprint()
	var want_libm: String = str(base.get("libm", ""))
	var same_libm := libm == want_libm
	gated("offline: this machine's libm is the one the frozen minute was recorded on", same_libm, OS.get_environment("CI") == "true",
		"libm %s, recorded on %s: runner libm changed: re-record with %s" % [libm, want_libm, RECORD_CMD])
	for key in ["seed_1", "seed_2"]:
		var want: Dictionary = base.one_minute[key]
		var got = _one_minute(int(want.seed))
		var again = _one_minute(int(want.seed))
		check("offline, %s: the same seed plays the same minute twice (tickets, kills, flag flips, the ticket curve)" % key.replace("_", " "),
			got != null and again != null and got.tickets == again.tickets and got.kills == again.kills and got.flips == again.flips and got.tickets_log == again.tickets_log,
			"%s vs %s" % [str(got), str(again)])
		if not same_libm:
			continue
		check("offline, %s: the first minute is the base build's minute (tickets, kills, flag flips)" % key.replace("_", " "),
			got != null and got.tickets == want.tickets and got.kills == want.kills and got.flips == want.flips and got.tickets_log == want.tickets_log,
			"%s vs %s" % [str(got), str(want)])

func _one_minute(rng_seed: int):
	var out: Array = []
	OS.execute(OS.get_executable_path(), ["--headless", "--fixed-fps", "60", "--path", ProjectSettings.globalize_path("res://"), "--script",
		"res://tests/suites/sim_match.gd", "--", "seed=%d" % rng_seed, "scenario=bots", "max_minutes=1"], out, true)
	for line in str(out[0]).split("\n"):
		if line.begins_with("MATCH "):
			return JSON.parse_string(line.substr(6))
	return null
