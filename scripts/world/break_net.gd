class_name BreakNet
# Lane breakable (2026-12-02; stages + cause 2026-12-03): how a net client learns each prop's stage. No message of its
# own: it rides RoleNet's EV_PLACE (101) with kind 10 (main's ruling B-3), so the wire and PROTOCOL_VERSION do not change.
#   one message   kind 10; `unit` = the prop's index (0..255); `yaw` = a small code: stage (3 bits, 0..7) | cause << 3
#                 (0 a round, 1 a blast) | quiet << 4, as code x YAW_STEP (the wire keeps yaw to 1/65536 of a turn,
#                 a step is 1/64 of one: the code survives it with room); `pos` = where the hit was; `id` 0 (not used)
#   on a change   the server sends it reliable (it rides RELIABLE_SNAPS snapshots); the client plays the step
#   late join     every REPEAT_SNAPS-th snapshot the server repeats ONE prop that is not whole (round robin), flagged
#                 quiet: a client that joined late, or lost the first one, sets the stage with no decoration
# The stage only moves forward (Breakables.set_state), so a repeat, a copy or a late message changes nothing. Only stage
# changes travel: a round that wears a prop down without a step sends nothing. Nothing is sent while every prop is whole.

const KIND: int = 10
const REPEAT_SNAPS: int = 6
const YAW_STEP: float = TAU / 64.0
const QUIET: int = 16

## Server: the codes the clients were told (prop index -> stage | cause << 3) and the repeat's place
static var _told: PackedByteArray = PackedByteArray()
static var _snaps: int = 0
static var _next: int = 0

## Server: this snapshot's events ([[until_tick, event], ...]), for RoleNet.server_events
static func server_events(tree: SceneTree, tick: int, reliable_until: int) -> Array:
	var out: Array = []
	var b := Breakables.of(tree)
	if b == null:
		_told = PackedByteArray()
		return out
	var states := b.states()
	var causes := b.causes()
	if _told.size() != states.size(): # a new match
		_told = PackedByteArray()
		_told.resize(states.size())
		_snaps = 0
		_next = 0
	var broken := 0
	for i in states.size():
		broken += int(states[i] > 0)
		var code := states[i] | (causes[i] << 3) if states[i] > 0 else 0
		if code != _told[i]:
			_told[i] = code
			out.append([reliable_until, _event(i, code, b.last_blast(i))])
	_snaps += 1
	if broken > 0 and _snaps % REPEAT_SNAPS == 0:
		for step in states.size():
			var i := (_next + step) % states.size()
			if states[i] > 0:
				_next = i + 1
				out.append([tick + 1, _event(i, _told[i] | QUIET, b.last_blast(i))])
				break
	return out

static func _event(index: int, code: int, at: Vector3) -> Dictionary:
	return {"type": 101, "id": 0, "kind": KIND, "unit": index & 0xFF, "pos": at, "yaw": code * YAW_STEP}

## The code a yaw carries back (the wire wraps yaw into -PI..PI: a code is under 32, so it stays under PI)
static func code_of(yaw: float) -> int:
	return posmod(roundi(yaw / YAW_STEP), 64)

## Client: an EV_PLACE of kind 10 from a snapshot. Always false (no unit's role changed).
static func on_event(e: Dictionary) -> bool:
	var b := Breakables.of(Engine.get_main_loop() as SceneTree)
	if b:
		var code := code_of(float(e.get("yaw", 0.0)))
		b.set_state(int(e.get("unit", 0)), code & 7, e.get("pos", Vector3.ZERO), code & QUIET != 0, (code >> 3) & 1)
	return false
