class_name ClipLink
extends RefCounted
# The share link's moment (lane shareclip, 2026-11-27; showpiece pillar 5, rubric D2): the Play of the Match's replay
# slice packed into the address's fragment, so the link plays the same moment in a browser and no server stores
# anything (a fragment never leaves the browser). https://<front/public_host>/clip.html#<payload>
#
# The payload: deflate(var_to_bytes({v, map, hz, t0, potm, units, flags, s, e})) in URL-safe base64, MAX_FRAGMENT
# bytes or less. The samples are re-packed at LINK_HZ (half the recorder's rate; ReplayRecording.state_at
# interpolates between them): per unit its position in cm, yaw, pitch, hp and the state bits; no velocity (rebuilt
# from the positions) and no ammo. A slice too big drops the unit furthest from the hero (a kill's victim last: its kill rides with it), then halves the rate.
#
# Privacy (brief item 5): a unit's name rides only as a bot's name from the match's own list (GameManager) or a
# generated callsign (PlayerNames.is_generated); any other name becomes "Player". The own player offline ("Player")
# rides as the player's callsign when it is a generated one. A muted name stays hidden (Moderation.shown_name). Bots
# keep their BOT tag: each unit carries its bot flag. The caption is rebuilt from the kept names.

const VERSION: int = 1
const MAX_FRAGMENT: int = 8192
const LINK_HZ: float = 10.0
const PAGE := "clip.html"
const POTM_KEYS: Array[String] = ["kind", "title", "hero", "hero_name", "team", "bot", "from", "to", "key_time", "start",
	"gag", "accent", "yelp", "line_id", "line_t", "deed", "step", "slots", "commander", "victim", "head", "count",
	"comeback", "caption"]
const K := ReplayRecording.Kind

## The link to `potm` (PlayOfMatch.choose) of `rec` (the whole match recording): "" when there is no moment.
## `humans`: the recorder ids people played.
static func url(potm: Dictionary, rec: ReplayRecording, humans: Array = []) -> String:
	var payload := encode(potm, rec, humans)
	if payload == "":
		return ""
	return "https://%s/%s#%s" % [str(ProjectSettings.get_setting(ShareCard.PLAY_HOST_SETTING, "")), PAGE, payload]

## The fragment (no "#"), MAX_FRAGMENT bytes or less; "" when it cannot fit or there is no moment
static func encode(potm: Dictionary, rec: ReplayRecording, humans: Array = []) -> String:
	if potm.is_empty() or rec == null or rec.samples.is_empty():
		return ""
	var slice := rec.slice(float(potm["from"]), float(potm["to"]))
	var names := safe_names(slice, humans)
	var keep: Array = _units_by_distance(slice, int(potm["hero"]), int(potm.get("victim", -1)))
	var hz := LINK_HZ
	while true:
		var text := _pack(potm, slice, names, keep, hz)
		if text.length() <= MAX_FRAGMENT:
			return text
		if keep.size() > 2:
			keep.pop_back()
		elif hz > 2.6:
			hz /= 2.0
		else:
			return ""
	return ""

## {"rec": ReplayRecording, "potm": Dictionary, "map": String}, or {} for a payload that does not read
static func decode(fragment: String) -> Dictionary:
	var text := fragment.trim_prefix("#").strip_edges()
	if text == "" or text.length() > MAX_FRAGMENT:
		return {}
	var b64 := text.replace("-", "+").replace("_", "/")
	while b64.length() % 4 != 0:
		b64 += "="
	var packed := Marshalls.base64_to_raw(b64)
	if packed.size() < 5:
		return {}
	var raw := packed.decompress_dynamic(1 << 20, FileAccess.COMPRESSION_DEFLATE)
	var data = bytes_to_var(raw) if not raw.is_empty() else null
	if not data is Dictionary or int(data.get("v", 0)) != VERSION:
		return {}
	var rec := ReplayRecording.new()
	rec.meta = {"map": str(data["map"]), "sample_hz": float(data["hz"]), "flags": (data["flags"] as Array).map(
		func(p: Array) -> Dictionary: return {"id": p[0], "name": str(p[1]), "short": str(p[2]), "pos": Vector3(p[3], p[4], p[5]) / 100.0})}
	for id: int in data["units"]:
		var u: Array = data["units"][id]
		rec.units[id] = {"team": int(u[0]), "name": str(u[1])}
	_unpack_samples(rec, data["s"], float(data["t0"]), float(data["hz"]))
	var t0 := float(data["t0"])
	rec.events = (data["e"] as Array).map(func(row: Array) -> Array: return _event_in(row, t0))
	var potm: Dictionary = data["potm"]
	potm["bot_ids"] = (data["units"] as Dictionary).keys().filter(func(id: int) -> bool: return bool(data["units"][id][2]))
	return {"rec": rec, "potm": potm, "map": str(data["map"])}

# ---- names ---------------------------------------------------------------------------------------

## id -> [team, the name the link may carry, bot]
static func safe_names(rec: ReplayRecording, humans: Array) -> Dictionary:
	var out := {}
	for id: int in rec.units:
		var name := str(rec.units[id].get("name", ""))
		var human := humans.has(id)
		var shown := "Player"
		if not human and (GameManager.BLUE_BOT_NAMES.has(name) or GameManager.RED_BOT_NAMES.has(name)):
			shown = name
		elif PlayerNames.is_generated(name):
			shown = name
		elif human and name == "Player" and PlayerNames.is_generated(PlayerNames.own_name):
			shown = PlayerNames.own_name
		shown = Moderation.shown_name(shown) if shown != "Player" else shown
		out[id] = [rec.unit_team(id), shown, not human]
	return out

# ---- packing ----------------------------------------------------------------------------------

static func _pack(potm: Dictionary, slice: ReplayRecording, names: Dictionary, keep: Array, hz: float) -> String:
	var units := {}
	for id: int in keep:
		units[id] = names[id]
	var p := {}
	for k: String in POTM_KEYS:
		if potm.has(k):
			p[k] = potm[k]
	var hero := int(potm["hero"])
	if names.has(hero):
		p["hero_name"] = names[hero][1]
	p["caption"] = _safe_caption(str(potm.get("caption", "")), slice, names)
	var data := {"v": VERSION, "map": str(slice.meta.get("map", "")), "hz": hz, "t0": slice.start_time(), "potm": p,
		"units": units, "flags": (slice.meta.get("flags", []) as Array).map(func(f: Dictionary) -> Array:
			var v: Vector3 = f["pos"]
			return [f["id"], str(f.get("name", "")), str(f.get("short", "")), roundi(v.x * 100.0), roundi(v.y * 100.0), roundi(v.z * 100.0)]),
		"s": _pack_samples(slice, keep, hz), "e": _events_out(slice, keep)}
	var raw := var_to_bytes(data)
	var packed := raw.compress(FileAccess.COMPRESSION_DEFLATE)
	return Marshalls.raw_to_base64(packed).replace("+", "-").replace("/", "_").replace("=", "")

## Every name in the caption that the link may not carry becomes the name it carries
static func _safe_caption(caption: String, rec: ReplayRecording, names: Dictionary) -> String:
	var out := caption
	for id: int in names:
		var name := str(rec.units[id].get("name", ""))
		if name != "" and name != str(names[id][1]):
			out = out.replace(name, str(names[id][1]))
	return out

## The units in the slice, the hero and the victim first, then the victims of the slice's other kills, then by their nearest distance to the hero
static func _units_by_distance(rec: ReplayRecording, hero: int, victim: int) -> Array:
	var near := {}
	for i in rec.samples.size():
		var s := rec.sample(i)
		var h: Dictionary = s["units"].get(hero, {})
		for id: int in s["units"]:
			var d := 0.0 if h.is_empty() else (s["units"][id]["pos"] as Vector3).distance_to(h["pos"])
			near[id] = minf(float(near.get(id, INF)), d)
	var ids: Array = near.keys()
	var dying := {} # the victim of every kill in the slice: a kill's event rides only with its victim (_events_out), so a far one is dropped last
	for e: Array in rec.events:
		if int(e[1]) == K.KILL:
			dying[int(e[2])] = true
	ids.sort_custom(func(a: int, b: int) -> bool:
		var ra := 0 if a == hero else (1 if a == victim else (2 if dying.has(a) else 3))
		var rb := 0 if b == hero else (1 if b == victim else (2 if dying.has(b) else 3))
		return ra < rb if ra != rb else (near[a] < near[b] if near[a] != near[b] else a < b))
	return ids

## One buffer: u8 sample count; each sample: u16 time from t0 (ms), u16 x2 tickets, u8 flags + (u8 owner bits,
## i16 progress) each, u8 units + (u8 id, i16 x3 pos cm, i16 yaw, i8 pitch, u8 hp, u8 bits) each
static func _pack_samples(rec: ReplayRecording, keep: Array, hz: float) -> PackedByteArray:
	var buf := StreamPeerBuffer.new()
	var t0 := rec.start_time()
	var times: Array[float] = []
	var t := t0
	while t <= rec.end_time() + 0.0001:
		times.append(t)
		t += 1.0 / hz
	if times[times.size() - 1] < rec.end_time() - 0.001:
		times.append(rec.end_time())
	buf.put_u16(times.size())
	for at: float in times:
		var s := rec.sample(rec.index_at(at))
		buf.put_u16(clampi(roundi((float(s["t"]) - t0) * 1000.0), 0, 65535))
		buf.put_u16((s["tickets"] as Vector2i).x)
		buf.put_u16((s["tickets"] as Vector2i).y)
		buf.put_u8((s["flags"] as Array).size())
		for f: Array in s["flags"]:
			buf.put_u8(int(f[0]) | (128 if f[2] else 0))
			buf.put_16(clampi(roundi(float(f[1]) * 100.0), -32767, 32767))
		var ids: Array = (s["units"] as Dictionary).keys().filter(func(id: int) -> bool: return keep.has(id))
		buf.put_u8(ids.size())
		for id: int in ids:
			var u: Dictionary = s["units"][id]
			var pos: Vector3 = u["pos"]
			buf.put_u8(id)
			buf.put_16(clampi(roundi(pos.x * 100.0), -32767, 32767))
			buf.put_16(clampi(roundi(pos.y * 100.0), -32767, 32767))
			buf.put_16(clampi(roundi(pos.z * 100.0), -32767, 32767))
			buf.put_16(clampi(roundi(wrapf(float(u["yaw"]), -PI, PI) * ReplayRecording.ANGLE_SCALE), -32767, 32767))
			buf.put_8(clampi(roundi(float(u["pitch"]) / PI * 127.0), -127, 127))
			buf.put_u8(clampi(ceili(float(u["hp"])), 0, 255))
			buf.put_u8(int(u["alive"]) | int(u["reloading"]) << 1 | int(u["floor"]) << 2 | int(u["burning"]) << 3
				| int(u["bandaging"]) << 4 | (clampi(int(u["weapon"]), 0, 7) << 5))
	return buf.data_array

static func _unpack_samples(rec: ReplayRecording, bytes: PackedByteArray, t0: float, hz: float) -> void:
	var buf := StreamPeerBuffer.new()
	buf.data_array = bytes
	var rows: Array = []
	for i in buf.get_u16():
		var t := t0 + buf.get_u16() / 1000.0
		var tickets := Vector2i(buf.get_u16(), buf.get_u16())
		var flags: Array = []
		for k in buf.get_u8():
			var bits := buf.get_u8()
			flags.append([bits & 127, buf.get_16() / 100.0, bits >= 128])
		var states: Array = []
		for k in buf.get_u8():
			var id := buf.get_u8()
			var pos := Vector3(buf.get_16(), buf.get_16(), buf.get_16()) / 100.0
			var yaw := buf.get_16() / ReplayRecording.ANGLE_SCALE
			var pitch := buf.get_8() / 127.0 * PI
			var hp := buf.get_u8()
			var bits := buf.get_u8()
			states.append({"id": id, "pos": pos, "yaw": yaw, "pitch": pitch, "vel": Vector3.ZERO, "hp": hp,
				"alive": bits & 1 != 0, "reloading": bits & 2 != 0, "floor": bits & 4 != 0, "burning": bits & 8 != 0,
				"bandaging": bits & 16 != 0, "weapon": bits >> 5, "ammo": 0})
		rows.append([t, tickets, flags, states])
	for i in rows.size(): # the velocity: the move to the next sample (the last keeps the one before)
		var nxt: Array = rows[mini(i + 1, rows.size() - 1)]
		var prv: Array = rows[maxi(i - 1, 0)] if i == rows.size() - 1 else rows[i]
		var dt := maxf(0.001, float(nxt[0]) - float(prv[0]))
		for st: Dictionary in rows[i][3]:
			var a := _state_of(prv[3], int(st["id"]))
			var b := _state_of(nxt[3], int(st["id"]))
			if not a.is_empty() and not b.is_empty() and (b["pos"] as Vector3).distance_to(a["pos"]) < ReplayRecording.TELEPORT_M:
				st["vel"] = ((b["pos"] as Vector3) - (a["pos"] as Vector3)) / dt
		rec.add_sample(ReplayRecording.encode_sample(rows[i][0], rows[i][1], rows[i][2], rows[i][3]), rows[i][0])

static func _state_of(states: Array, id: int) -> Dictionary:
	for s: Dictionary in states:
		if int(s["id"]) == id:
			return s
	return {}

# ---- events -----------------------------------------------------------------------------------

## The slice's events of the kept units (a shot of a dropped unit would fly from nowhere), times in ms from the slice's
## start, positions in cm
static func _events_out(rec: ReplayRecording, keep: Array) -> Array:
	var t0 := rec.start_time()
	var out: Array = []
	for e: Array in rec.events:
		var kind := int(e[1])
		if kind in [K.SHOT, K.DAMAGE, K.KILL, K.RESPAWN, K.SPAWN, K.LEAVE, K.DEED, K.ROLE] and not keep.has(int(e[2])):
			continue
		if kind == K.SPAWN: # [t, SPAWN, unit, team, name]: the name the link carries is in its units
			continue
		var row: Array = [roundi((float(e[0]) - t0) * 1000.0)]
		for v in e.slice(1):
			if v is Vector3:
				row.append_array([roundi(v.x * 100.0), roundi(v.y * 100.0), roundi(v.z * 100.0)])
				row.append(null) # marks the three before it as one Vector3
			elif v is float:
				row.append(snappedf(v, 0.01))
			else:
				row.append(v)
		out.append(row)
	return out

## The other way: [ms, kind, ...] with (x, y, z, null) runs back to Vector3, the time back to match seconds
static func _event_in(row: Array, t0: float) -> Array:
	var e: Array = [0.0]
	var i := 1
	while i < row.size():
		if i + 3 < row.size() and row[i + 3] == null and row[i] is int and row[i + 1] is int and row[i + 2] is int:
			e.append(Vector3(row[i], row[i + 1], row[i + 2]) / 100.0)
			i += 4
		else:
			e.append(row[i])
			i += 1
	e[0] = t0 + float(row[0]) / 1000.0
	return e
