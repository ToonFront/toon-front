class_name ReplayRecording
extends RefCounted
# A recorded stretch of a match: 20 samples a second of every unit (UnitState), the flags and the tickets, plus the
# events in between (shots, damage, kills, respawns, flag captures, tickets, the end). ReplayRecorder fills it,
# ReplayPlayer plays it back, the highlight finder reads it.
#
# A sample is packed binary (about 200 bytes for ten units): positions in centimetres, angles in 1/65536 of a turn.
# On disk:  "TFRP" + u32 version + u32 raw size + gzip(var_to_bytes({meta, units, times, samples, events})).
#
# Events are arrays that start with [t, kind]:
#   SHOT     [t, SHOT, shooter, from, to, normal, surface, blazing, target (-1 = none), headshot, weapon index]
#   DAMAGE   [t, DAMAGE, victim, attacker (-1), amount, headshot]
#   KILL     [t, KILL, victim, killer (-1), headshot, weapon name, distance m, killer hp]
#            + OPTIONAL [gag id, accent id] (feature slapstick, 2026-11-25): the kill gag the client played (KillGags), as
#            Strings, e.g. "rifle_zip", "spyglass_pop" ("" = no accent). Written when KillGags's gag_played comes (after
#            the death beat), so an event of a lean server, a client without gags, an old replay or a kill whose puff
#            had not come yet has 8 entries: read it with gag_of_kill / accent_of_kill (missing = no gag). For the clip
#            scorer and a replay of another client's kill; nothing in the sim or on the server reads it.
#   RESPAWN  [t, RESPAWN, unit]
#   FLAG     [t, FLAG, flag index, new owner, old owner]   (CapturePoint.OwnerTeam)
#   TICKETS  [t, TICKETS, blue, red]
#   END      [t, END, winner is blue]
#   SPAWN    [t, SPAWN, unit, team, name]
#   LEAVE    [t, LEAVE, unit]
#   DEED     [t, DEED, unit, deed id, ladder step, bank line id, {slot: closed fact}]  the commander's deed line for the
#            listener's own deed (CommanderVoice.deed_line, lane clip): ids and facts only, the clip scorer's caption
#   ROLE     [t, ROLE, unit, role id, kill t]  the victim's role at a gag kill (lane clip: the clip's yelp slot), bound to
#            its KILL by unit and kill time (role_of_kill). DEED and ROLE are new kinds only: no existing record changed,
#            so VERSION stays 1 (a base replay has none of them and reads as no line, no yelp; an old reader skips them)

enum Kind { SHOT, DAMAGE, KILL, RESPAWN, FLAG, TICKETS, END, SPAWN, LEAVE, DEED, ROLE }

const MAGIC := "TFRP"
const VERSION: int = 1
const SAMPLE_HZ: int = 20
const POS_SCALE: float = 100.0 # centimetres
const ANGLE_SCALE: float = 32767.0 / PI
const PROGRESS_SCALE: float = 100.0
const KILL_GAG: int = 8 # the index of a KILL event's optional gag id (its accent id follows)
const TELEPORT_M: float = 2.0 # two samples further apart than this are a respawn, never a walk

## map, seed, sample_hz, flags [{id, name, short, pos}], anything a tool adds
var meta: Dictionary = {}
## unit id -> {team, name}
var units: Dictionary = {}
var times := PackedFloat32Array()
var samples: Array[PackedByteArray] = []
var events: Array = []

var _cache_index: Array[int] = [-1, -1]
var _cache_value: Array[Dictionary] = [{}, {}]

# ---- samples ----------------------------------------------------------------------------

## Packs one sample. `flags`: [[owner, progress, contested], ...]; `states`: UnitState.capture dictionaries.
static func encode_sample(t: float, tickets: Vector2i, flags: Array, states: Array) -> PackedByteArray:
	var buf := StreamPeerBuffer.new()
	buf.put_float(t)
	buf.put_u16(clampi(tickets.x, 0, 65535))
	buf.put_u16(clampi(tickets.y, 0, 65535))
	buf.put_u8(flags.size())
	for f: Array in flags:
		buf.put_u8(int(f[0]) | (128 if f[2] else 0))
		buf.put_16(clampi(roundi(float(f[1]) * PROGRESS_SCALE), -32767, 32767))
	buf.put_u8(states.size())
	for s: Dictionary in states:
		buf.put_u8(int(s["id"]) & 255)
		_put_vec(buf, s["pos"])
		buf.put_16(_angle(s["yaw"]))
		buf.put_16(_angle(s["pitch"]))
		_put_vec(buf, s["vel"])
		buf.put_u8(clampi(ceili(float(s["hp"])), 0, 255))
		buf.put_u8(int(s["alive"]) | int(s["reloading"]) << 1 | int(s["floor"]) << 2 | int(s["burning"]) << 3
			| int(s["bandaging"]) << 4 | (clampi(int(s["weapon"]), 0, 7) << 5))
		buf.put_u8(clampi(int(s["ammo"]), 0, 255))
	return buf.data_array

## {t, tickets: Vector2i, flags: [[owner, progress, contested]], units: {id: state}}
static func decode_sample(bytes: PackedByteArray) -> Dictionary:
	var buf := StreamPeerBuffer.new()
	buf.data_array = bytes
	var t := buf.get_float()
	var tickets := Vector2i(buf.get_u16(), buf.get_u16())
	var flags: Array = []
	for i in buf.get_u8():
		var owner_bits := buf.get_u8()
		flags.append([owner_bits & 127, buf.get_16() / PROGRESS_SCALE, owner_bits >= 128])
	var states := {}
	for i in buf.get_u8():
		var id := buf.get_u8()
		var pos := _get_vec(buf)
		var yaw := buf.get_16() / ANGLE_SCALE
		var pitch := buf.get_16() / ANGLE_SCALE
		var vel := _get_vec(buf)
		var hp := float(buf.get_u8())
		var bits := buf.get_u8()
		states[id] = {"id": id, "pos": pos, "yaw": yaw, "pitch": pitch, "vel": vel, "hp": hp,
			"alive": bits & 1 != 0, "reloading": bits & 2 != 0, "floor": bits & 4 != 0, "burning": bits & 8 != 0,
			"bandaging": bits & 16 != 0, "weapon": bits >> 5, "ammo": buf.get_u8()}
	return {"t": t, "tickets": tickets, "flags": flags, "units": states}

static func _put_vec(buf: StreamPeerBuffer, v: Vector3) -> void:
	buf.put_16(clampi(roundi(v.x * POS_SCALE), -32767, 32767))
	buf.put_16(clampi(roundi(v.y * POS_SCALE), -32767, 32767))
	buf.put_16(clampi(roundi(v.z * POS_SCALE), -32767, 32767))

static func _get_vec(buf: StreamPeerBuffer) -> Vector3:
	return Vector3(buf.get_16(), buf.get_16(), buf.get_16()) / POS_SCALE

static func _angle(a: float) -> int:
	return clampi(roundi(wrapf(a, -PI, PI) * ANGLE_SCALE), -32767, 32767)

func add_sample(bytes: PackedByteArray, t: float) -> void:
	times.append(t)
	samples.append(bytes)

func sample(index: int) -> Dictionary:
	for slot in 2:
		if _cache_index[slot] == index:
			return _cache_value[slot]
	var value := decode_sample(samples[index])
	# keep the two most recent: playback reads a pair of neighbours every frame
	_cache_index[1] = _cache_index[0]
	_cache_value[1] = _cache_value[0]
	_cache_index[0] = index
	_cache_value[0] = value
	return value

func start_time() -> float:
	return times[0] if not times.is_empty() else 0.0

func end_time() -> float:
	return times[times.size() - 1] if not times.is_empty() else 0.0

func duration() -> float:
	return end_time() - start_time()

## Index of the last sample at or before `t` (0 when t is before the first)
func index_at(t: float) -> int:
	return clampi(times.bsearch(t + 0.0001, true) - 1, 0, maxi(0, times.size() - 1))

## The state at time `t`, between the two samples round it: {t, tickets, flags, units: {id: state}, next: {id: state}}.
## Positions, angles, velocity and flag progress are interpolated; the rest is the earlier sample's. A unit that
## jumped further than TELEPORT_M or changed between alive and dead is not interpolated (`next` has the later state).
func state_at(t: float) -> Dictionary:
	if samples.is_empty():
		return {"t": t, "tickets": Vector2i.ZERO, "flags": [], "units": {}, "next": {}}
	var i := index_at(t)
	var a := sample(i)
	if i + 1 >= samples.size() or t <= a["t"]:
		return {"t": t, "tickets": a["tickets"], "flags": a["flags"], "units": a["units"], "next": a["units"]}
	var b := sample(i + 1)
	var w := clampf((t - a["t"]) / maxf(0.0001, b["t"] - a["t"]), 0.0, 1.0)
	var mixed := {}
	for id: int in a["units"]:
		var sa: Dictionary = a["units"][id]
		var sb: Dictionary = b["units"].get(id, {})
		if sb.is_empty() or sa["alive"] != sb["alive"] or (sa["pos"] as Vector3).distance_to(sb["pos"]) > TELEPORT_M:
			mixed[id] = sa
			continue
		var s := sa.duplicate()
		s["pos"] = (sa["pos"] as Vector3).lerp(sb["pos"], w)
		s["vel"] = (sa["vel"] as Vector3).lerp(sb["vel"], w)
		s["yaw"] = lerp_angle(sa["yaw"], sb["yaw"], w)
		s["pitch"] = lerpf(sa["pitch"], sb["pitch"], w)
		mixed[id] = s
	var flags: Array = []
	for k in (a["flags"] as Array).size():
		var fa: Array = a["flags"][k]
		var fb: Array = b["flags"][k] if k < (b["flags"] as Array).size() else fa
		flags.append([fa[0], lerpf(fa[1], fb[1], w), fa[2]])
	return {"t": t, "tickets": a["tickets"], "flags": flags, "units": mixed, "next": b["units"]}

# ---- events -----------------------------------------------------------------------------

func add_event(e: Array) -> void:
	events.append(e)

## Index of the first event after time `t`
func first_event_after(t: float) -> int:
	var lo := 0
	var hi := events.size()
	while lo < hi:
		var mid := (lo + hi) / 2
		if float(events[mid][0]) <= t:
			lo = mid + 1
		else:
			hi = mid
	return lo

## The optional gag field of a KILL event (see the header): &"" when the event has none
static func gag_of_kill(e: Array) -> StringName:
	return StringName(str(e[KILL_GAG])) if e.size() > KILL_GAG else &""

static func accent_of_kill(e: Array) -> StringName:
	return StringName(str(e[KILL_GAG + 1])) if e.size() > KILL_GAG + 1 else &""

## The victim's role at this KILL (its ROLE event, lane clip: the yelp slot); &"" when none was recorded
func role_of_kill(e: Array) -> StringName:
	for r: Array in events:
		if r[1] == Kind.ROLE and r.size() > 4 and int(r[2]) == int(e[2]) and is_equal_approx(float(r[4]), float(e[0])):
			return StringName(str(r[3]))
	return &""

func events_of(kind: Kind) -> Array:
	return events.filter(func(e: Array) -> bool: return e[1] == kind)

## Drops everything older than `t` (the ring buffer)
func drop_before(t: float) -> void:
	var keep := times.bsearch(t, true)
	if keep > 0:
		times = times.slice(keep)
		samples = samples.slice(keep)
		_cache_index = [-1, -1]
	var first := first_event_after(t - 0.0001)
	if first > 0:
		events = events.slice(first)

## A copy of the stretch [from, to] (samples and events), sharing nothing that changes
func slice(from: float, to: float) -> ReplayRecording:
	var out := ReplayRecording.new()
	out.meta = meta.duplicate(true)
	out.units = units.duplicate(true)
	var i0 := index_at(from)
	var i1 := clampi(times.bsearch(to + 0.0001, true), i0, times.size())
	if i1 < times.size():
		i1 += 1 # the sample after `to`, so the last frames interpolate
	out.times = times.slice(i0, i1)
	out.samples = samples.slice(i0, i1)
	out.events = events.slice(first_event_after(from - 0.0001), first_event_after(to))
	return out

# ---- disk -------------------------------------------------------------------------------

func to_bytes() -> PackedByteArray:
	var raw := var_to_bytes({"meta": meta, "units": units, "times": times, "samples": samples, "events": events})
	var head := StreamPeerBuffer.new()
	head.put_data(MAGIC.to_ascii_buffer())
	head.put_u32(VERSION)
	head.put_u32(raw.size())
	return head.data_array + raw.compress(FileAccess.COMPRESSION_GZIP)

static func from_bytes(bytes: PackedByteArray) -> ReplayRecording:
	if bytes.size() < 12 or bytes.slice(0, 4).get_string_from_ascii() != MAGIC:
		return null
	var head := StreamPeerBuffer.new()
	head.data_array = bytes.slice(4, 12)
	var version := head.get_u32()
	var raw_size := head.get_u32()
	if version != VERSION:
		return null
	var data = bytes_to_var(bytes.slice(12).decompress(raw_size, FileAccess.COMPRESSION_GZIP))
	if not data is Dictionary:
		return null
	var rec := ReplayRecording.new()
	rec.meta = data["meta"]
	rec.units = data["units"]
	rec.times = data["times"]
	for s in data["samples"]:
		rec.samples.append(s)
	rec.events = data["events"]
	return rec

func save(path: String) -> Error:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_buffer(to_bytes())
	return OK

static func load_file(path: String) -> ReplayRecording:
	if not FileAccess.file_exists(path):
		return null
	return from_bytes(FileAccess.get_file_as_bytes(path))

# ---- lookups the players and the highlight finder share ---------------------------------

func unit_name(id: int) -> String:
	return String(units[id]["name"]) if units.has(id) else "?"

func unit_team(id: int) -> int:
	return int(units[id]["team"]) if units.has(id) else -1

func flag_count() -> int:
	return (meta.get("flags", []) as Array).size()

## The flag nearest to `pos` and its distance: {index, name, short, distance}
func nearest_flag(pos: Vector3) -> Dictionary:
	var best := {"index": -1, "name": "", "short": "", "distance": INF}
	var flags: Array = meta.get("flags", [])
	for k in flags.size():
		var at: Vector3 = flags[k]["pos"]
		var d := Vector2(pos.x - at.x, pos.z - at.z).length()
		if d < best["distance"]:
			best = {"index": k, "name": flags[k]["name"], "short": flags[k]["short"], "distance": d}
	return best

## Where unit `id` was at time `t` (its interpolated state), or {} when it is not in the recording then
func unit_at(id: int, t: float) -> Dictionary:
	return state_at(t)["units"].get(id, {})
