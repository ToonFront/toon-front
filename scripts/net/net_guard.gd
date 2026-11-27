class_name NetGuard
extends RefCounted
# The server's checks on what a client sends (GAME_DESIGN 13.2: the server checks, the client is advice;
# research/2026-11-22/trust_access_perf.md 4.2). NetServer runs every command through admit() before NetSim.step and
# every new connection through admit_connection(). The rule numbers are the design's; tests/suites/net_cheat.gd checks
# each one.
#   1 input shape: a command with a field that is not a finite number is dropped; the move vector is held to length 1
#     and the pitch to the camera's range. Command numbers must rise and a seat runs at most one command a tick (plus
#     NetServer.CREDIT_MAX after a stall): NetServer did both already.
#   2 fire rate, ammo and reload: the weapon runs on the commands, and the credit holds those to the server's clock.
#     Nothing to add here.
#   3 the aim ray: R2 (ShotLine.clamp_origin, the ray's start near the chest) and R1 (the round leaves the server's own
#     gun point, ShotLine.through_gun), so a forged start cannot shoot through a wall
#   4 a shot's view may not name a snapshot the server has not sent yet: it is moved to the newest one sent, and counted
#   8 at most `connect_limit` new connections a minute from one address (server option connect_limit=, 0 = off)
#   9 a seat with no input for IDLE_SECONDS carries META_IDLE and earns nothing. No XP exists yet: what it withholds now
#     is the match sheet's flag credit (GameManager._on_flag_ownership_changed); XP must read the same flag.

const CONNECTS_PER_MINUTE: int = 30
const IDLE_SECONDS: float = 60.0
## Set on a unit whose human has given no input for IDLE_SECONDS (removed on the next input or when the human leaves)
const META_IDLE := &"net_idle"
## A quantised key diagonal is up to 0.5 % over length 1; only more than that is reshaped
const MOVE_SLACK: float = 0.01
const PITCH_SLACK: float = 0.001

## One seat's record
class Record extends RefCounted:
	var last_input_tick: int = -1
	var last_yaw: float = 0.0
	var last_pitch: float = 0.0
	var dropped: int = 0 # rule 1: not finite
	var reshaped: int = 0 # rule 1: move or pitch out of range
	var origins_clamped: int = 0 # R2
	var views_clamped: int = 0 # rule 4
	var idle: bool = false # rule 9

var connect_limit: int = CONNECTS_PER_MINUTE
var refused_connects: int = 0
var _records: Dictionary = {} # peer -> Record
var _connects: Dictionary = {} # address -> [ms of each connection let in, the last minute]

func _init(opts: Dictionary = {}) -> void:
	connect_limit = int(opts.get("connect_limit", CONNECTS_PER_MINUTE))

## Rules 1, 3 (R2), 4 and 9 on one command about to run on `unit`. False: drop it. `last_snap_tick`: the newest
## snapshot the server has sent.
func admit(peer: int, unit: BaseCharacter, cmd: NetCmd, tick: int, last_snap_tick: int) -> bool:
	var r: Record = _records.get(peer)
	if r == null:
		r = Record.new()
		r.last_input_tick = tick
		r.last_yaw = cmd.yaw
		r.last_pitch = cmd.pitch
		_records[peer] = r
	if not (cmd.move.is_finite() and is_finite(cmd.yaw) and is_finite(cmd.pitch) and is_finite(cmd.aim_yaw) and is_finite(cmd.aim_pitch)
			and cmd.origin_offset.is_finite()):
		r.dropped += 1
		return false
	if cmd.move.length() > 1.0 + MOVE_SLACK:
		cmd.move = cmd.move.limit_length(1.0)
		r.reshaped += 1
	if cmd.pitch < CameraRig.PITCH_MIN - PITCH_SLACK or cmd.pitch > CameraRig.PITCH_MAX + PITCH_SLACK:
		var held := clampf(cmd.pitch, CameraRig.PITCH_MIN, CameraRig.PITCH_MAX)
		cmd.aim_pitch += held - cmd.pitch # the aim offset (shake, recoil) rides on the pitch
		cmd.pitch = held
		r.reshaped += 1
	if cmd.buttons != 0 or cmd.move != Vector2.ZERO or cmd.yaw != r.last_yaw or cmd.pitch != r.last_pitch:
		r.last_input_tick = tick
	r.last_yaw = cmd.yaw
	r.last_pitch = cmd.pitch
	r.idle = tick - r.last_input_tick >= int(IDLE_SECONDS * NetServer.TICK_RATE)
	if r.idle:
		unit.set_meta(META_IDLE, true)
	elif unit.has_meta(META_IDLE):
		unit.remove_meta(META_IDLE)
	if cmd.has(NetCmd.FIRE_HELD):
		var held_origin := ShotLine.clamp_origin(unit, cmd.origin_offset)
		if held_origin != cmd.origin_offset:
			cmd.origin_offset = held_origin
			r.origins_clamped += 1
		if cmd.view_tick + cmd.view_gap > last_snap_tick:
			cmd.view_tick = last_snap_tick
			cmd.view_gap = 0
			cmd.view_alpha = 0
			r.views_clamped += 1
	return true

## The newest snapshot tick a command run during `tick` may name (snapshots leave at the end of every SNAP_EVERY-th tick)
static func last_snapshot_tick(tick: int) -> int:
	return (tick - 1) - posmod(tick - 1, NetServer.SNAP_EVERY)

## The human of `peer` left `unit` (or null): the body goes back to a bot, which earns as bots do
func forget(peer: int, unit: BaseCharacter) -> void:
	_records.erase(peer)
	if unit and is_instance_valid(unit) and unit.has_meta(META_IDLE):
		unit.remove_meta(META_IDLE)

## Rule 8: may a new connection from `address` in? Only the ones let in fill the minute.
func admit_connection(address: String, now_ms: float) -> bool:
	if connect_limit <= 0:
		return true
	if _connects.size() > 256: # forget the addresses that have been quiet a minute
		for old: String in _connects.keys():
			if (_connects[old] as Array).is_empty() or now_ms - float(_connects[old].back()) >= 60000.0:
				_connects.erase(old)
	var times: Array = (_connects.get(address, []) as Array).filter(func(t: float) -> bool: return now_ms - t < 60000.0)
	if times.size() >= connect_limit:
		_connects[address] = times
		refused_connects += 1
		return false
	times.append(now_ms)
	_connects[address] = times
	return true

## What the server's report says about `peer`
func row(peer: int) -> Dictionary:
	var r: Record = _records.get(peer)
	if r == null:
		return {}
	return {"dropped": r.dropped, "reshaped": r.reshaped, "origins_clamped": r.origins_clamped, "views_clamped": r.views_clamped, "idle": r.idle}
