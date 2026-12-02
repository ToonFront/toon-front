extends "res://tests/lib/test_case.gd"
# Lane lookadopt (N2, 2026-11-30): albedo_gamma is 1.0, so each character texture carries its own right lightness.
# Reads the image inside each body's GLB (the true source: the import extracts *_clean_albedo.* from it) and its mesh;
# Image only, nothing is rendered. The medians are surface-weighted, AO in, as tools/look/retone.py measures them.
#   skin    median Lab L of the skin (face and forearms) in SKIN, and within SPREAD of the mean of its team's bodies.
#   navy    median L of the Marines' navy in NAVY.
#   hue     median chroma of the base Marine's navy and the base Smuggler's bandana and vest at least CHROMA_KEEP of the
#           texture before the lift (CHROMA, this suite's numbers on 7e5acd6): lifting must not dull a hue.
#   emblem  no 4x4 texel block of the Marines' helmet emblem is under L4 (an inside-out patch there baked to a black blob),
#           nor under EMBLEM_SHARE of the emblem's median block. The known bad texture (its first AO bake) reads L10.5 against
#           a median of 36, so L4 alone passes it; the share is the bar that catches it.
# Base 7e5acd6: fails.
const BODIES := ["marine", "marine_boarder", "marine_lookout", "marine_sapper", "smuggler", "smuggler_boarder", "smuggler_lookout"]
const SKIN := [62.0, 82.0]
const SPREAD := 8.0
const NAVY := [14.0, 32.0]
const CHROMA := {"marine.navy": 13.93, "smuggler.bandana": 35.39, "smuggler.vest": 25.24}
const CHROMA_KEEP := 0.95
const BANDANA := AABB(Vector3(-0.3, 1.66, -1.0), Vector3(0.6, 0.3, 2.0))
const VEST := AABB(Vector3(-0.24, 1.05, -1.0), Vector3(0.48, 0.42, 2.0))
const EMBLEM_L := 4.0
const EMBLEM_SHARE := 0.55
const HUE_MAX := {"marine": 77.0, "smuggler": 62.0, "smuggler_boarder": 62.0, "smuggler_lookout": 62.0} # else 72
const FACE := AABB(Vector3(-0.11, 1.50, 0.0), Vector3(0.22, 0.16, 1.0))
const ARM := {"marine": [0.36, 0.47], "smuggler": [0.36, 1.0]} # |x|, the A-pose (the Smugglers' hands are bare)
const EMBLEM := AABB(Vector3(-0.05, 1.675, 0.0), Vector3(0.1, 0.09, 1.0))

var _skin := {} # faction -> {body: median L}

func run() -> void:
	timeout_sec = 240.0
	for body: String in BODIES:
		var path := "res://assets/characters/%s/%s.glb" % [body.get_slice("_", 0), body]
		if need_private_assets("%s: texture medians" % body, PackedStringArray([path])):
			_body(body, path)
	for faction: String in _skin:
		var all: Dictionary = _skin[faction]
		var avg := mean(all.values())
		for body: String in all:
			near("%s: skin median L beside its team's mean (%d bodies)" % [body, all.size()], all[body], avg, SPREAD)

func _body(body: String, path: String) -> void:
	var m := _read(path)
	if not check("%s: the GLB's body mesh and albedo read" % body, not m.is_empty()):
		return
	var img: Image = m.img
	var pos: PackedVector3Array = m.pos
	var uv: PackedVector2Array = m.uv
	var idx: PackedInt32Array = m.idx
	var faction := body.get_slice("_", 0)
	var size := Vector2(img.get_size())
	var last := img.get_size() - Vector2i.ONE
	var arm: Array = ARM[faction]
	var hue_max: float = HUE_MAX.get(body, 72.0)
	var skin: Array = [] # [L, area]
	var navy: Array = []
	var red := {"bandana": [], "vest": []} # [chroma, area]
	var dull: Array = [] # the navy's
	var blocks := {} # 4x4 texel block -> [sum of L, texels]
	for t in range(0, idx.size(), 3):
		var a := pos[idx[t]]
		var b := pos[idx[t + 1]]
		var c := pos[idx[t + 2]]
		var area := (b - a).cross(c - a).length()
		var mid := (a + b + c) / 3.0
		var zone: bool = FACE.has_point(mid) or (absf(mid.x) > arm[0] and absf(mid.x) < arm[1])
		var ua := uv[idx[t]]
		var ub := uv[idx[t + 1]] - ua
		var uc := uv[idx[t + 2]] - ua
		var cloth := ""
		if body == "smuggler":
			cloth = "bandana" if BANDANA.has_point(mid) else ("vest" if VEST.has_point(mid) else "")
		if zone or faction == "marine" or cloth:
			for i in 3:
				for k in 3 - i:
					var q := ua + ub * (i / 3.0 + 1.0 / 9.0) + uc * (k / 3.0 + 1.0 / 9.0)
					var l := _lab(img.get_pixelv(Vector2i(q * size).clamp(Vector2i.ZERO, last)))
					if zone and l.x > 48.0 and l.y > 3.0 and Vector2(l.y, l.z).length() > 14.0:
						var h := rad_to_deg(atan2(l.z, l.y))
						if h > 20.0 and h < hue_max:
							skin.append([l.x, area])
					if l.z < -6.0 and l.x < 45.0:
						navy.append([l.x, area])
						dull.append([Vector2(l.y, l.z).length(), area])
					if cloth: # red: its hue ends at 36, where the skin starts
						var chroma := Vector2(l.y, l.z).length()
						var hue := rad_to_deg(atan2(l.z, l.y))
						if chroma > 15.0 and hue > 10.0 and hue < 36.0:
							red[cloth].append([chroma, area])
		if faction == "marine" and EMBLEM.has_point(mid):
			var n := ceili(maxf((ub * size).length(), (uc * size).length())) * 2
			for i in n + 1:
				for k in n + 1 - i:
					var at := Vector2i((ua + ub * (float(i) / n) + uc * (float(k) / n)) * size).clamp(Vector2i.ZERO, last)
					var e: Dictionary = blocks.get_or_add(at / 4, {})
					e[at] = true
	var s := _median(skin)
	metric("%s.skin_L" % body, s)
	between("%s: skin median L (%d samples)" % [body, skin.size()], s, SKIN[0], SKIN[1])
	if not _skin.has(faction):
		_skin[faction] = {}
	_skin[faction][body] = s
	if body == "smuggler":
		for cloth: String in red:
			_hue("smuggler." + cloth, red[cloth])
	if body == "marine":
		_hue("marine.navy", dull)
	if faction != "marine":
		return
	var v := _median(navy)
	metric("%s.navy_L" % body, v)
	between("%s: navy median L" % body, v, NAVY[0], NAVY[1])
	var dark := 0
	var full := 0
	var least := 100.0
	var all: Array = []
	for e: Dictionary in blocks.values():
		if e.size() < 8: # half a block of the emblem
			continue
		full += 1
		var sum := 0.0
		for at: Vector2i in e:
			sum += _lab(img.get_pixelv(at)).x
		all.append([sum / e.size(), 1.0])
		least = minf(least, sum / e.size())
		dark += 1 if sum / e.size() < EMBLEM_L else 0
	check("%s: no emblem block under L%d" % [body, EMBLEM_L], full > 50 and dark == 0, "%d of %d blocks, darkest L %.1f" % [dark, full, least])
	var mid_l := _median(all)
	check("%s: no black blob in the emblem (darkest block at least %.2f of the median)" % [body, EMBLEM_SHARE], full > 50 and least >= EMBLEM_SHARE * mid_l, "darkest L %.1f, median L %.1f, share %.2f" % [least, mid_l, least / mid_l])

func _hue(what: String, rows: Array) -> void:
	var c := _median(rows)
	metric(what + "_C", c)
	check("%s: the lift keeps the chroma" % what, rows.size() > 100 and c >= CHROMA_KEEP * CHROMA[what], "median C %.2f (%d samples), before %.2f, share %.3f" % [c, rows.size(), CHROMA[what], c / CHROMA[what]])

func _median(rows: Array) -> float:
	if rows.is_empty():
		return -1.0
	rows.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var half := 0.0
	for r: Array in rows:
		half += r[1] * 0.5
	for r: Array in rows:
		half -= r[1]
		if half <= 0.0:
			return r[0]
	return rows[-1][0]

func _lab(c: Color) -> Vector3:
	var k := c.srgb_to_linear()
	var x := _f((0.4124 * k.r + 0.3576 * k.g + 0.1805 * k.b) / 0.95047)
	var y := _f(0.2126 * k.r + 0.7152 * k.g + 0.0722 * k.b)
	var z := _f((0.0193 * k.r + 0.1192 * k.g + 0.9505 * k.b) / 1.08883)
	return Vector3(116.0 * y - 16.0, 500.0 * (x - y), 200.0 * (y - z))

func _f(t: float) -> float:
	return pow(t, 1.0 / 3.0) if t > 0.008856 else 7.787 * t + 16.0 / 116.0

## {img, pos, uv, idx} of the GLB's largest primitive and its base colour image, or {}
func _read(path: String) -> Dictionary:
	var data := FileAccess.get_file_as_bytes(path)
	if data.size() < 28:
		return {}
	var n := data.decode_u32(12)
	var j: Dictionary = JSON.parse_string(data.slice(20, 20 + n).get_string_from_utf8())
	var bin := 28 + n
	var prim := {}
	for mesh: Dictionary in j.meshes:
		for p: Dictionary in mesh.primitives:
			if prim.is_empty() or j.accessors[p.indices].count > j.accessors[prim.indices].count:
				prim = p
	var tex: int = j.materials[prim.material].pbrMetallicRoughness.baseColorTexture.index
	var image: Dictionary = j.images[j.textures[tex].source]
	var raw := _slice(j, data, bin, image.bufferView)
	var img := Image.new()
	if (img.load_png_from_buffer(raw) if image.mimeType == "image/png" else img.load_jpg_from_buffer(raw)) != OK:
		return {}
	var out := {"img": img, "pos": PackedVector3Array(), "uv": PackedVector2Array(), "idx": PackedInt32Array()}
	var p := _floats(j, data, bin, prim.attributes.POSITION)
	for i in range(0, p.size(), 3):
		out.pos.append(Vector3(p[i], p[i + 1], p[i + 2]))
	var u := _floats(j, data, bin, prim.attributes.TEXCOORD_0)
	for i in range(0, u.size(), 2):
		out.uv.append(Vector2(u[i], u[i + 1]))
	var acc: Dictionary = j.accessors[prim.indices]
	var b := _slice(j, data, bin, acc.bufferView)
	var off := int(acc.get("byteOffset", 0))
	var wide := int(acc.componentType) == 5125
	for i in int(acc.count):
		out.idx.append(b.decode_u32(off + 4 * i) if wide else b.decode_u16(off + 2 * i))
	return out

func _floats(j: Dictionary, data: PackedByteArray, bin: int, accessor: int) -> PackedFloat32Array:
	var acc: Dictionary = j.accessors[accessor]
	var off := int(acc.get("byteOffset", 0))
	var size := int(acc.count) * (3 if acc.type == "VEC3" else 2) * 4
	return _slice(j, data, bin, acc.bufferView).slice(off, off + size).to_float32_array()

func _slice(j: Dictionary, data: PackedByteArray, bin: int, view: int) -> PackedByteArray:
	var v: Dictionary = j.bufferViews[view]
	var off := bin + int(v.get("byteOffset", 0))
	return data.slice(off, off + int(v.byteLength))
