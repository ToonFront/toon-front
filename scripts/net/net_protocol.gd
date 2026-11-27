class_name NetProtocol
extends RefCounted
# The packets, byte by byte. Small binary records (StreamPeerBuffer, little endian), quantised fields:
# positions in 1/256 m (s16, +/- 128 m), yaw in 1/65536 of a turn. Every packet starts with its type byte.
#
#   client -> server: HELLO, CMDS (the last REDUNDANCY ticks of input), PING, BYE
#   server -> client: WELCOME, REFUSED, SNAP (20 a second), ROSTER (names and seats), PONG
#
# A snapshot is complete (no delta): ten units cost 13 bytes each and the whole packet stays near 250 bytes,
# 5 kB/s at 20 a second, a quarter of the budget. Delta encoding would not pay for its bookkeeping here.

const VERSION: int = 3 # 2: WELCOME names the map; 3: tool clips (EV_TOOL_CLIP), front ids 80-84 (release 2026-11-25)

const HELLO: int = 1
const WELCOME: int = 2
const REFUSED: int = 3
const CMDS: int = 4
const SNAP: int = 5
const PING: int = 6
const PONG: int = 7
const ROSTER: int = 8
const BYE: int = 9
## the match arc's block (30-39): final stand, overtime, reprieves, how it ended (scripts/arc/arc_net.gd)
const ARC: int = 30
const MODE: int = 90 # server -> client before WELCOME: the match's mode (scripts/modes/match_modes.gd; ids 90-99)

const REFUSED_FULL: int = 1
const REFUSED_VERSION: int = 2 # the client's build and the server's speak different packets
const REFUSED_BUSY: int = 40 # too many connections from this address this minute (NetGuard, rule 8; feature fairness's 40-49)

## Commands carried in every CMDS packet: the new one and the two before it (a lost packet costs nothing)
const REDUNDANCY: int = 3

const POS_SCALE: float = 256.0
const VEL_SCALE: float = 256.0
const NO_UNIT: int = 255

# unit bits in a snapshot
const U_ALIVE: int = 1
const U_FLOOR: int = 2
const U_ADS: int = 4
const U_RELOADING: int = 8
const U_BURNING: int = 16
const U_BANDAGING: int = 32
const U_BLAZING: int = 64
const U_HUMAN: int = 128

# A unit's pose rides in the top 4 bits of its weapon byte (the weapon index needs 4). Each value has one owner,
# set when the lanes were cut (2026-11-22): 0 stand, 1-3 feature moves, 4-6 feature cart, 7-15 free (the integrator's word).
const POSE_STAND: int = 0
const POSE_CROUCH: int = 1
const POSE_ROLL: int = 2
const POSE_MANTLE: int = 3
const POSE_DRIVE: int = 4
const POSE_RIDE_1: int = 5
const POSE_RIDE_2: int = 6

# events
const EV_KILL: int = 1 # reliable: victim, killer, headshot
const EV_HIT: int = 2 # reliable, to the shooter only: the server confirms a hit of one of its commands
const EV_SHOT: int = 3 # cosmetic: a unit fired; where the round went
const EV_KEG: int = 120 # feature arms (120-129), cosmetic: a lobbed keg left; its burst point and flight (ArmsNet)

static func writer() -> StreamPeerBuffer:
	var buf := StreamPeerBuffer.new()
	buf.big_endian = false
	return buf

static func reader(bytes: PackedByteArray) -> StreamPeerBuffer:
	var buf := writer()
	buf.data_array = bytes
	return buf

static func put_pos(buf: StreamPeerBuffer, p: Vector3) -> void:
	for axis in 3:
		buf.put_16(int(clampf(roundf(p[axis] * POS_SCALE), -32767.0, 32767.0)))

static func get_pos(buf: StreamPeerBuffer) -> Vector3:
	return Vector3(buf.get_16(), buf.get_16(), buf.get_16()) / POS_SCALE

## What a position becomes on the wire (the server keeps the same rounding in its history, so a rewind lands
## exactly where the client drew the target)
static func q_pos(p: Vector3) -> Vector3:
	return Vector3(clampf(roundf(p.x * POS_SCALE), -32767.0, 32767.0), clampf(roundf(p.y * POS_SCALE), -32767.0, 32767.0), clampf(roundf(p.z * POS_SCALE), -32767.0, 32767.0)) / POS_SCALE

static func put_vel(buf: StreamPeerBuffer, v: Vector3) -> void:
	for axis in 3:
		buf.put_16(int(clampf(roundf(v[axis] * VEL_SCALE), -32767.0, 32767.0)))

static func get_vel(buf: StreamPeerBuffer) -> Vector3:
	return Vector3(buf.get_16(), buf.get_16(), buf.get_16()) / VEL_SCALE

static func write_name(buf: StreamPeerBuffer, text: String) -> void:
	var raw := text.left(24).to_utf8_buffer()
	buf.put_u8(raw.size())
	buf.put_data(raw)

static func read_name(buf: StreamPeerBuffer) -> String:
	var n := buf.get_u8()
	if n == 0 or buf.get_available_bytes() < n:
		return ""
	var got: Array = buf.get_data(n)
	return (got[1] as PackedByteArray).get_string_from_utf8()

# ---- client -> server ------------------------------------------------------------------

## team_wish: 0 blue, 1 red, 255 whichever has fewer humans. interp_ms: how far in the past the client draws the
## others (the server adds it to the lag it compensates)
static func hello(player_name: String, team_wish: int = 255, interp_ms: int = 100) -> PackedByteArray:
	var buf := writer()
	buf.put_u8(HELLO)
	buf.put_u8(VERSION)
	write_name(buf, player_name)
	buf.put_u8(team_wish)
	buf.put_u8(clampi(interp_ms, 0, 255))
	return buf.data_array

## The newest command last; `cmds` are consecutive sequence numbers. The header carries the match the client was
## seated in (a packet still in flight from the last match is dropped) and the newest number's low 16 bits.
static func cmds(list: Array, match_id: int = 0) -> PackedByteArray:
	var buf := writer()
	buf.put_u8(CMDS)
	buf.put_u8(match_id & 0xFF)
	buf.put_u16((list.back() as NetCmd).seq & 0xFFFF)
	buf.put_u8(list.size())
	for c: NetCmd in list:
		c.write(buf)
	return buf.data_array

## [NetCmd, ...] oldest first, read after the match byte. `near_seq`: a sequence number the sender is close to
## (the last one run), from which the full numbers are restored; `now_tick` does the same for the views.
## `after_seq`: commands up to this number are stepped over, not made (the server passes the last one it ran: two of
## the three commands in a packet are repeats it has no use for).
static func read_cmds(buf: StreamPeerBuffer, now_tick: int, near_seq: int = 0, after_seq: int = -1) -> Array:
	var newest := unwrap16(buf.get_u16(), near_seq)
	var count := buf.get_u8()
	var out: Array = []
	for i in count:
		if buf.get_available_bytes() < NetCmd.BASE_BYTES:
			break
		var cmd_seq := newest - count + 1 + i
		if cmd_seq <= after_seq:
			NetCmd.skip(buf)
		else:
			out.append(NetCmd.read(buf, cmd_seq, now_tick))
	return out

## The full number nearest to `near` whose low 16 bits are `low`
static func unwrap16(low: int, near: int) -> int:
	var diff := (low - (near & 0xFFFF)) & 0xFFFF
	if diff >= 32768:
		diff -= 65536
	return near + diff

## rtt_ms and fps: what the client's HUD shows, for the server's log line (-1: not known yet). A server of an older
## build reads the time and ignores the rest; read_ping reads an older client's ping as the time alone.
static func ping(client_ms: int, rtt_ms: int = -1, fps: int = -1) -> PackedByteArray:
	var buf := writer()
	buf.put_u8(PING)
	buf.put_u32(client_ms)
	buf.put_u16(clampi(rtt_ms, 0, 65534) if rtt_ms >= 0 else 65535)
	buf.put_u8(clampi(fps, 0, 254) if fps >= 0 else 255)
	return buf.data_array

## {client_ms, rtt_ms, fps}, read after the type byte (-1 where the ping does not say)
static func read_ping(buf: StreamPeerBuffer) -> Dictionary:
	var p := {"client_ms": buf.get_u32(), "rtt_ms": -1, "fps": -1}
	if buf.get_available_bytes() >= 3:
		var rtt := buf.get_u16()
		var fps := buf.get_u8()
		p.rtt_ms = -1 if rtt == 65535 else rtt
		p.fps = -1 if fps == 255 else fps
	return p

static func bye() -> PackedByteArray:
	return PackedByteArray([BYE])

# ---- server -> client ------------------------------------------------------------------

## map_id: the map this match is played on (an id of MapRegistry); the client loads it before it draws anything
static func welcome(seat: int, match_id: int, tick: int, tick_rate: int, snap_every: int, map_id: String = "") -> PackedByteArray:
	var buf := writer()
	buf.put_u8(WELCOME)
	buf.put_u8(VERSION)
	buf.put_u8(seat)
	buf.put_u8(match_id & 0xFF)
	buf.put_u32(tick)
	buf.put_u8(tick_rate)
	buf.put_u8(snap_every)
	write_name(buf, map_id)
	return buf.data_array

## {version, seat, match_id, tick, tick_rate, snap_every, map}, read after the type byte
static func read_welcome(buf: StreamPeerBuffer) -> Dictionary:
	var w := {"version": buf.get_u8(), "seat": buf.get_u8(), "match_id": buf.get_u8(), "tick": buf.get_u32(), "tick_rate": buf.get_u8(),
		"snap_every": buf.get_u8()}
	w["map"] = read_name(buf) if buf.get_available_bytes() > 0 else ""
	return w

static func refused(reason: int) -> PackedByteArray:
	return PackedByteArray([REFUSED, reason])

static func pong(client_ms: int, tick: int) -> PackedByteArray:
	var buf := writer()
	buf.put_u8(PONG)
	buf.put_u32(client_ms)
	buf.put_u32(tick)
	return buf.data_array

## rows: [{id, team, human, name}, ...]
static func roster(version: int, rows: Array) -> PackedByteArray:
	var buf := writer()
	buf.put_u8(ROSTER)
	buf.put_u8(version & 0xFF)
	buf.put_u8(rows.size())
	for row: Dictionary in rows:
		buf.put_u8(row.id)
		buf.put_u8(row.team)
		buf.put_u8(1 if row.human else 0)
		write_name(buf, row.name)
	return buf.data_array

static func read_roster(buf: StreamPeerBuffer) -> Dictionary:
	var version := buf.get_u8()
	var rows: Array = []
	for i in buf.get_u8():
		var row := {"id": buf.get_u8(), "team": buf.get_u8(), "human": buf.get_u8() == 1}
		row["name"] = read_name(buf)
		rows.append(row)
	return {"version": version, "rows": rows}

# ---- snapshot ----------------------------------------------------------------------------
# [SNAP][match u8][tick u32][ack u32][match_ms u32] + shared part (the same bytes for every client) + own part

## The part of a snapshot every client gets. state = {blue, red, over, winner_blue, flags: [[owner, contested,
## progress]], units: [{id, bits, weapon, pos, yaw, pitch, hp, pose (optional, POSE_*)}], events: [...], scores: [[k, d, f], ...] or []}
static func snapshot_shared(state: Dictionary) -> PackedByteArray:
	var buf := writer()
	buf.put_u16(state.blue)
	buf.put_u16(state.red)
	buf.put_u8((1 if state.over else 0) | (2 if state.winner_blue else 0) | (4 if state.get("draw", false) else 0)) # 4: a draw (feature clips)
	buf.put_u8(state.flags.size())
	for f: Array in state.flags:
		buf.put_u8(int(f[0]) | (4 if f[1] else 0))
		buf.put_8(int(clampf(roundf(f[2]), -100.0, 100.0)))
	buf.put_u8(state.units.size())
	for u: Dictionary in state.units:
		buf.put_u8(u.id)
		buf.put_u8(u.bits)
		buf.put_u8((int(u.weapon) & 15) | ((int(u.get("pose", POSE_STAND)) & 15) << 4))
		put_pos(buf, u.pos)
		buf.put_u16(NetCmd.q_yaw(u.yaw))
		buf.put_8(int(clampf(roundf(u.pitch * 80.0), -127.0, 127.0)))
		buf.put_u8(clampi(roundi(u.hp), 0, 255))
	_put_events(buf, state.events)
	buf.put_u8(state.scores.size())
	for s: Array in state.scores:
		buf.put_u8(s[0])
		buf.put_u8(mini(s[1], 255))
		buf.put_u8(mini(s[2], 255))
		buf.put_u8(mini(s[3], 255))
	return buf.data_array

## own = {} (spectating) or {vel, coyote, jump_buffer, was_on_floor, weapon, ammo: [a, b], reloading, reload_left,
## cooldown, bloom, bandage_cd, blazing_cd, blazing_left, respawn_left}
static func snapshot(match_id: int, tick: int, ack: int, match_ms: int, shared: PackedByteArray, own: Dictionary, events: Array) -> PackedByteArray:
	var buf := writer()
	buf.put_u8(SNAP)
	buf.put_u8(match_id & 0xFF)
	buf.put_u32(tick)
	buf.put_u32(ack)
	buf.put_u32(match_ms)
	buf.put_data(shared)
	buf.put_u8(1 if not own.is_empty() else 0)
	if not own.is_empty():
		put_vel(buf, own.vel)
		buf.put_u8(clampi(roundi(own.coyote * 1000.0), 0, 255))
		buf.put_u8(clampi(roundi(own.jump_buffer * 1000.0), 0, 255))
		buf.put_u8((1 if own.was_on_floor else 0) | (2 if own.reloading else 0))
		buf.put_u8(own.weapon)
		buf.put_u8(own.ammo[0])
		buf.put_u8(own.ammo[1] if own.ammo.size() > 1 else 0)
		buf.put_u16(clampi(roundi(own.reload_left * 1000.0), 0, 65535))
		buf.put_16(clampi(roundi(own.cooldown * 10000.0), -32767, 32767))
		buf.put_u16(clampi(roundi(own.bloom * 1000.0), 0, 65535))
		buf.put_u16(clampi(roundi(own.bandage_cd * 100.0), 0, 65535))
		buf.put_u16(clampi(roundi(own.blazing_cd * 100.0), 0, 65535))
		buf.put_u16(clampi(roundi(own.blazing_left * 100.0), 0, 65535))
		buf.put_u16(clampi(roundi(own.respawn_left * 100.0), 0, 65535))
	_put_events(buf, events)
	return buf.data_array

static func read_snapshot(buf: StreamPeerBuffer) -> Dictionary:
	var s := {"match_id": buf.get_u8(), "tick": buf.get_u32(), "ack": buf.get_u32(), "match_ms": buf.get_u32()}
	s["blue"] = buf.get_u16()
	s["red"] = buf.get_u16()
	var over := buf.get_u8()
	s["over"] = over & 1 != 0
	s["winner_blue"] = over & 2 != 0
	s["draw"] = over & 4 != 0 # feature clips: a draw (equal tickets at the time cap) is nobody's win
	var flags: Array = []
	for i in buf.get_u8():
		var b := buf.get_u8()
		flags.append([b & 3, b & 4 != 0, float(buf.get_8())])
	s["flags"] = flags
	var units: Array = []
	for i in buf.get_u8():
		var u := {"id": buf.get_u8(), "bits": buf.get_u8()}
		var weapon_pose := buf.get_u8()
		u["weapon"] = weapon_pose & 15
		u["pose"] = weapon_pose >> 4
		u["pos"] = get_pos(buf)
		u["yaw"] = NetCmd.dq_yaw(buf.get_u16())
		u["pitch"] = buf.get_8() / 80.0
		u["hp"] = float(buf.get_u8())
		units.append(u)
	s["units"] = units
	s["events"] = _get_events(buf)
	var scores: Array = []
	for i in buf.get_u8():
		scores.append([buf.get_u8(), buf.get_u8(), buf.get_u8(), buf.get_u8()])
	s["scores"] = scores
	var own := {}
	if buf.get_u8() == 1:
		own["vel"] = get_vel(buf)
		own["coyote"] = buf.get_u8() / 1000.0
		own["jump_buffer"] = buf.get_u8() / 1000.0
		var bits := buf.get_u8()
		own["was_on_floor"] = bits & 1 != 0
		own["reloading"] = bits & 2 != 0
		own["weapon"] = buf.get_u8()
		own["ammo"] = [buf.get_u8(), buf.get_u8()]
		own["reload_left"] = buf.get_u16() / 1000.0
		own["cooldown"] = buf.get_16() / 10000.0
		own["bloom"] = buf.get_u16() / 1000.0
		own["bandage_cd"] = buf.get_u16() / 100.0
		own["blazing_cd"] = buf.get_u16() / 100.0
		own["blazing_left"] = buf.get_u16() / 100.0
		own["respawn_left"] = buf.get_u16() / 100.0
	s["own"] = own
	s["events"].append_array(_get_events(buf))
	return s

# events: kill {type, id, victim, killer, headshot}; hit {type, id, seq, target, headshot, killed, damage, pos};
# shot {type, shooter, surface, blazing, to, normal}
static func _put_events(buf: StreamPeerBuffer, events: Array) -> void:
	buf.put_u8(events.size())
	for e: Dictionary in events:
		buf.put_u8(e.type)
		match e.type:
			EV_KILL:
				buf.put_u16(e.id & 0xFFFF)
				buf.put_u8(e.victim)
				buf.put_u8(e.killer)
				buf.put_u8(1 if e.headshot else 0)
			EV_HIT:
				buf.put_u16(e.id & 0xFFFF)
				buf.put_u16(e.seq & 0xFFFF)
				buf.put_u8(e.target)
				buf.put_u8((1 if e.headshot else 0) | (2 if e.killed else 0))
				buf.put_u8(clampi(roundi(e.damage), 0, 255))
				put_pos(buf, e.pos)
			EV_SHOT:
				buf.put_u8(e.shooter)
				buf.put_u8(int(e.surface) | (4 if e.blazing else 0))
				put_pos(buf, e.to)
				for axis in 3:
					buf.put_8(int(clampf(roundf(e.normal[axis] * 127.0), -127.0, 127.0)))
			EV_KEG:
				ArmsNet.put_keg(buf, e)
			50, 51, 52, 53, 54, 55, 56, 57, 58, 59: # the mule cart's block (scripts/vehicles/cart_net.gd)
				CartNet.write_event(buf, e)
			CharmNet.EV_SHOUT, CharmNet.EV_CHANT: # feature charm, 161-162: the shout (scripts/charm/charm_net.gd)
				CharmNet.put_event(buf, e)
			ClipNet.EV_TOOL_CLIP: # feature clips2, 180: a tool clip on every peer (scripts/clips/clip_net.gd)
				ClipNet.put_event(buf, e)
			140, 141, 142, 143, 144, 145, 146, 147, 148, 149: # Harbour Siege's block (scripts/siege/siege_net.gd)
				SiegeNet.write_event(buf, e)
			_:
				if not PerkNet.put_event(buf, e): # ids 60-69: team levels (scripts/perks/perk_net.gd)
					RoleNet.put_event(buf, e) # ids 100-109: the crew roles (scripts/roles/role_net.gd)

static func _get_events(buf: StreamPeerBuffer) -> Array:
	var out: Array = []
	for i in buf.get_u8():
		var e := {"type": buf.get_u8()}
		match e.type:
			EV_KILL:
				e["id"] = buf.get_u16()
				e["victim"] = buf.get_u8()
				e["killer"] = buf.get_u8()
				e["headshot"] = buf.get_u8() == 1
			EV_HIT:
				e["id"] = buf.get_u16()
				e["seq"] = buf.get_u16()
				e["target"] = buf.get_u8()
				var bits := buf.get_u8()
				e["headshot"] = bits & 1 != 0
				e["killed"] = bits & 2 != 0
				e["damage"] = float(buf.get_u8())
				e["pos"] = get_pos(buf)
			EV_SHOT:
				e["shooter"] = buf.get_u8()
				var bits := buf.get_u8()
				e["surface"] = bits & 3
				e["blazing"] = bits & 4 != 0
				e["to"] = get_pos(buf)
				e["normal"] = Vector3(buf.get_8(), buf.get_8(), buf.get_8()) / 127.0
			EV_KEG:
				ArmsNet.get_keg(buf, e)
			50, 51, 52, 53, 54, 55, 56, 57, 58, 59: # the mule cart's block (scripts/vehicles/cart_net.gd)
				if not CartNet.read_event(buf, e):
					return out
			CharmNet.EV_SHOUT, CharmNet.EV_CHANT: # feature charm, 161-162: the shout (scripts/charm/charm_net.gd)
				CharmNet.get_event(buf, e)
			ClipNet.EV_TOOL_CLIP: # feature clips2, 180: a tool clip on every peer (scripts/clips/clip_net.gd)
				ClipNet.get_event(buf, e)
			140, 141, 142, 143, 144, 145, 146, 147, 148, 149: # Harbour Siege's block (scripts/siege/siege_net.gd)
				if not SiegeNet.read_event(buf, e):
					return out
			_:
				if not PerkNet.get_event(buf, e) and not RoleNet.get_event(buf, e): # ids 60-69 team levels (scripts/perks/perk_net.gd), 100-109 crew roles (scripts/roles/role_net.gd)
					return out # unknown event: the rest of the list cannot be read
		out.append(e)
	return out

# ---- safety (ids 20-29; scripts/safety/) -------------------------------------------------------
# client -> server: REPORT (a seat and a reason from a fixed list: no text), GUEST_TAG (8 random bytes for this play
# session, sent before HELLO: lets a ban hold for a match or a room with no address and no account).
# server -> client: REPORT_ACK (how the report went). A removal is a REFUSED with a reason below and a scope byte
# after it; an older client reads the reason alone. HELLO's name field is read and dropped: the server names everyone.

const REPORT: int = 20
const REPORT_ACK: int = 21
const GUEST_TAG: int = 22

const REPORT_CHEATING: int = 20
const REPORT_NAME: int = 21
const REPORT_GRIEFING: int = 22
const REPORT_OTHER: int = 23

const ACK_RECEIVED: int = 0
const ACK_LIMITED: int = 1 # too many reports in a minute
const ACK_ALREADY: int = 2 # this player, this reason, this match: once
const ACK_INVALID: int = 3 # not a human seat (left, a bot, oneself)

const REFUSED_REMOVED: int = 20 # by the host, no single cause
const REFUSED_CHEATING: int = 21
const REFUSED_GRIEFING: int = 22

const SCOPE_NOW: int = 0 # this connection only
const SCOPE_MATCH: int = 1 # not back until the next match starts
const SCOPE_ROOM: int = 2 # not back to this server until it restarts

static func report(target_seat: int, reason: int) -> PackedByteArray:
	return PackedByteArray([REPORT, target_seat & 0xFF, reason & 0xFF])

## {target, reason}, read after the type byte
static func read_report(buf: StreamPeerBuffer) -> Dictionary:
	if buf.get_available_bytes() < 2:
		return {"target": NO_UNIT, "reason": 0}
	return {"target": buf.get_u8(), "reason": buf.get_u8()}

static func report_ack(target_seat: int, status: int) -> PackedByteArray:
	return PackedByteArray([REPORT_ACK, target_seat & 0xFF, status & 0xFF])

## {target, status}, read after the type byte
static func read_report_ack(buf: StreamPeerBuffer) -> Dictionary:
	if buf.get_available_bytes() < 2:
		return {"target": NO_UNIT, "status": ACK_INVALID}
	return {"target": buf.get_u8(), "status": buf.get_u8()}

static func guest_tag(tag: PackedByteArray) -> PackedByteArray:
	var out := PackedByteArray([GUEST_TAG])
	out.append_array(tag.slice(0, 8))
	return out

## The 8 bytes, read after the type byte (empty when the packet is short)
static func read_guest_tag(buf: StreamPeerBuffer) -> PackedByteArray:
	if buf.get_available_bytes() < 8:
		return PackedByteArray()
	return buf.get_data(8)[1]

## A removal: REFUSED, the reason, the scope
static func removed(reason: int, scope: int) -> PackedByteArray:
	return PackedByteArray([REFUSED, reason & 0xFF, scope & 0xFF])
