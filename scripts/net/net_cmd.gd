class_name NetCmd
extends RefCounted
# One physics tick of a player's input, as the client sends it and the server runs it. Both ends run the
# QUANTISED values (NetCmd.quantise), so the client's prediction and the server's step see identical numbers.

# Buttons. On the wire the first four ride in the command's first byte; the rare ones, and a weapon switch, in
# an extra byte that only a command using them carries (bit WIRE_EXTRA of the first byte says it is there).
const FIRE_HELD: int = 1
const FIRE_PRESSED: int = 2
const ADS: int = 4
const JUMP: int = 8
const RELOAD: int = 16
const BANDAGE: int = 32
const BLAZING: int = 64
## The move vector is a stick (touch): its length is the speed. Off: keys, a direction at full speed.
const ANALOG: int = 128
const NO_SWITCH: int = 255
const WIRE_EXTRA: int = 16
## Actions: one-shot inputs in their own byte, which only a command that uses one carries (bit WIRE_ACTIONS of the
## first byte says it is there). Each bit has ONE owner, set when the lanes were cut (2026-11-22); the free bit is
## taken only with the integrator's word. Read with `act()`.
const WIRE_ACTIONS: int = 32
const ROLL: int = 1 # the dodge roll (M5, feature moves)
const USE: int = 2 # get on or off a ride's seat; pick an item up (M13, feature cart)
const TOOL: int = 4 # the role tool (M4, feature roles)
const KIT_1: int = 8 # the kit's three buttons (M5 kits)
const KIT_2: int = 16
const KIT_3: int = 32
const PING: int = 64 # a ping or a quick-chat line (M3)
const CROUCH: int = 128 # held: crouch while set (M5, feature moves). Every command carries it while it is held
## R3: bit 6 of the first byte (free until 2026-11-23, feature intfix2): the view is over the left shoulder, so the round
## leaves the left side (ShotLine.gun_point). No byte of its own; a forged bit keeps the gun inside the body's capsule
const WIRE_LEFT_SHOULDER: int = 64
## A view's fraction between its two snapshots, 12 bits (the gap in ticks takes the top 4 bits of the same u16)
const ALPHA_MAX: int = 4095

const MOVE_SCALE: float = 127.0
const YAW_STEPS: float = 65536.0
const PITCH_SCALE: float = 10000.0
const AIM_DELTA_RAD: float = 0.000872665 # 0.05 degrees: an aim offset (shake, recoil yaw) of up to +/- 6.35 deg
const OFFSET_SCALE: float = 50.0 # 2 cm: the ray's start relative to the body, up to +/- 2.54 m
const BASE_BYTES: int = 7 # buttons, move x/y, yaw u16, pitch s16
const FIRE_BYTES: int = 9 # aim yaw/pitch offsets, the ray's start (3), the view (tick u16, gap and alpha u16)

var seq: int = 0
var buttons: int = 0
var weapon: int = NO_SWITCH
var actions: int = 0
## R3: the client's view is over the left shoulder (CameraRig.shoulder_side < 0); rides WIRE_LEFT_SHOULDER
var left_shoulder: bool = false
var move: Vector2 = Vector2.ZERO
## Body yaw (rotation.y) and the camera's pitch
var yaw: float = 0.0
var pitch: float = 0.0
## The crosshair ray as the client saw it: its direction (yaw, pitch) and its start relative to the body
var aim_yaw: float = 0.0
var aim_pitch: float = 0.0
var origin_offset: Vector3 = Vector3.ZERO
## What the client was looking at when it pressed: it interpolated between snapshot `view_tick` and
## `view_tick + view_gap` at `view_alpha` / ALPHA_MAX (lag compensation rewinds the targets to the same place)
var view_tick: int = 0
var view_gap: int = 0
var view_alpha: int = 0

func has(flag: int) -> bool:
	return buttons & flag != 0

func act(flag: int) -> bool:
	return actions & flag != 0

## Rounds every field to what the wire carries (the client predicts with these values)
func quantise() -> NetCmd:
	move = Vector2(roundf(clampf(move.x, -1.0, 1.0) * MOVE_SCALE), roundf(clampf(move.y, -1.0, 1.0) * MOVE_SCALE)) / MOVE_SCALE
	yaw = dq_yaw(q_yaw(yaw))
	pitch = clampf(roundf(pitch * PITCH_SCALE), -32767.0, 32767.0) / PITCH_SCALE
	aim_yaw = yaw + _q_delta(wrapf(aim_yaw - yaw, -PI, PI)) * AIM_DELTA_RAD
	aim_pitch = pitch + _q_delta(aim_pitch - pitch) * AIM_DELTA_RAD
	origin_offset = Vector3(_q_s8(origin_offset.x * OFFSET_SCALE), _q_s8(origin_offset.y * OFFSET_SCALE), _q_s8(origin_offset.z * OFFSET_SCALE)) / OFFSET_SCALE
	return self

## The crosshair ray's direction in world space
func aim_direction() -> Vector3:
	return Basis.from_euler(Vector3(aim_pitch, aim_yaw, 0.0)) * Vector3.FORWARD

func size() -> int:
	return BASE_BYTES + (1 if _needs_extra() else 0) + (1 if actions & 255 != 0 else 0) + (FIRE_BYTES if has(FIRE_HELD) else 0)

func _needs_extra() -> bool:
	return buttons & (RELOAD | BANDAGE | BLAZING | ANALOG) != 0 or weapon != NO_SWITCH

func write(buf: StreamPeerBuffer) -> void:
	var extra := _needs_extra()
	buf.put_u8((buttons & 15) | (WIRE_EXTRA if extra else 0) | (WIRE_ACTIONS if actions & 255 != 0 else 0) | (WIRE_LEFT_SHOULDER if left_shoulder else 0))
	if extra:
		var switch_to := 0 if weapon == NO_SWITCH else clampi(weapon + 1, 1, 15)
		buf.put_u8(((buttons >> 4) & 15) | (switch_to << 4))
	if actions & 255 != 0:
		buf.put_u8(actions & 255)
	buf.put_8(int(roundf(move.x * MOVE_SCALE)))
	buf.put_8(int(roundf(move.y * MOVE_SCALE)))
	buf.put_u16(q_yaw(yaw))
	buf.put_16(int(clampf(roundf(pitch * PITCH_SCALE), -32767.0, 32767.0)))
	if has(FIRE_HELD):
		buf.put_8(int(_q_delta(wrapf(aim_yaw - yaw, -PI, PI))))
		buf.put_8(int(_q_delta(aim_pitch - pitch)))
		buf.put_8(int(_q_s8(origin_offset.x * OFFSET_SCALE)))
		buf.put_8(int(_q_s8(origin_offset.y * OFFSET_SCALE)))
		buf.put_8(int(_q_s8(origin_offset.z * OFFSET_SCALE)))
		buf.put_u16(view_tick & 0xFFFF)
		buf.put_u16((clampi(view_gap, 0, 15) << 12) | clampi(view_alpha, 0, ALPHA_MAX))

## Reads one command; `now_tick` restores the full view tick from its low 16 bits
static func read(buf: StreamPeerBuffer, cmd_seq: int, now_tick: int) -> NetCmd:
	var c := NetCmd.new()
	c.seq = cmd_seq
	var first := buf.get_u8()
	c.buttons = first & 15
	c.left_shoulder = first & WIRE_LEFT_SHOULDER != 0
	if first & WIRE_EXTRA:
		var extra := buf.get_u8()
		c.buttons |= (extra & 15) << 4
		var switch_to := extra >> 4
		c.weapon = NO_SWITCH if switch_to == 0 else switch_to - 1
	if first & WIRE_ACTIONS:
		c.actions = buf.get_u8()
	c.move = Vector2(buf.get_8(), buf.get_8()) / MOVE_SCALE
	c.yaw = dq_yaw(buf.get_u16())
	c.pitch = buf.get_16() / PITCH_SCALE
	c.aim_yaw = c.yaw
	c.aim_pitch = c.pitch
	if c.has(FIRE_HELD):
		c.aim_yaw = c.yaw + buf.get_8() * AIM_DELTA_RAD
		c.aim_pitch = c.pitch + buf.get_8() * AIM_DELTA_RAD
		c.origin_offset = Vector3(buf.get_8(), buf.get_8(), buf.get_8()) / OFFSET_SCALE
		var low := buf.get_u16()
		c.view_tick = now_tick - ((now_tick - low) & 0xFFFF)
		var packed := buf.get_u16()
		c.view_gap = packed >> 12
		c.view_alpha = packed & ALPHA_MAX
	return c

## Steps over one command without making it (a packet repeats the last commands; the receiver has run most of them)
static func skip(buf: StreamPeerBuffer) -> void:
	var first := buf.get_u8()
	var rest := BASE_BYTES - 1 + (1 if first & WIRE_EXTRA else 0) + (1 if first & WIRE_ACTIONS else 0) + (FIRE_BYTES if first & FIRE_HELD else 0)
	buf.seek(mini(buf.get_position() + rest, buf.get_size()))

static func q_yaw(value: float) -> int:
	return int(roundf(wrapf(value, -PI, PI) / TAU * YAW_STEPS)) & 0xFFFF

static func dq_yaw(q: int) -> float:
	return wrapf(q / YAW_STEPS * TAU, -PI, PI)

static func _q_delta(rad: float) -> float:
	return _q_s8(rad / AIM_DELTA_RAD)

static func _q_s8(value: float) -> float:
	return clampf(roundf(value), -127.0, 127.0)
