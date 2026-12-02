extends RefCounted
# Lane vfx: what an effect paints on a 1366x768 view, counted on the CPU (a headless engine draws no pixels). It reads the
# pieces that are drawn now: the ToonFX quads (the shape fields are a port of shaders/toon_fx.gdshader: keep them in step),
# or on a build without ToonFX the glow dots (MeshInstance3D billboards) and the emitters of the old effects.
# tools/vfx_strip.gd measures the same numbers on real frames.

const VIEW := Vector2i(1366, 768)
const DOT := 0.8 ## the share of a glow dot's radius that is seen (energy 3-4, its edge is soft)

var cam: Camera3D = null
var _inv := Transform3D.IDENTITY
var _focal := 1.0

func at_camera(c: Camera3D) -> RefCounted:
	cam = c
	_inv = c.global_transform.affine_inverse()
	_focal = VIEW.y * 0.5 / tan(deg_to_rad(c.fov) * 0.5)
	return self

func depth(w: Vector3) -> float:
	return -(_inv * w).z

func project(w: Vector3) -> Vector2:
	var v := _inv * w
	var z := maxf(-v.z, 0.05)
	return Vector2(VIEW.x * 0.5 + v.x * _focal / z, VIEW.y * 0.5 - v.y * _focal / z)

# ---- the pieces drawn now ----

## {kind, c, x, y (half vectors), age, seed, ink, core, pal, recipe, held, depth}
func toon_pieces(toon: Node) -> Array:
	var out: Array = []
	for q in toon.call("shown"):
		var c: Vector3 = toon.call("place_of", q)
		var s: Vector2 = toon.call("size_of", q)
		if s.x < 0.002:
			continue
		var x := Vector3.ZERO
		var y := Vector3.ZERO
		var view := (c - cam.global_position).normalized()
		match int(q.face):
			0:
				var turn: float = q.seed * TAU
				var b := cam.global_basis
				x = (b.x * cos(turn) + b.y * sin(turn)) * s.x
				y = (b.y * cos(turn) - b.x * sin(turn)) * s.y
			1:
				x = (q.heading as Vector3) * s.x
				y = x.cross(view).normalized() * s.y
			_:
				var up := Vector3.UP if absf(q.heading.y) < 0.95 else Vector3.RIGHT
				var side := (q.heading as Vector3).cross(up).normalized()
				x = side * s.x
				y = side.cross(q.heading).normalized() * s.y
		out.append({"kind": int(q.shape), "c": c, "x": x, "y": y, "age": q.t / q.life, "seed": q.seed, "ink": float(q.ink), "core": float(q.get("core")) if q.get("core") != null else 0.5,
			"cell": int(q.cell), "least": 0.5 if q.get("core") != null else 1.0, "cap": INK_CAP if q.get("core") != null else 0.62,
			"pal": int(q.pal), "recipe": q.recipe, "held": q.anchor != null, "depth": depth(c), "q": q})
	return out

## The old effects' pieces under `root`: discs. `frame` is the drawn frame since the event (the emitters have no clock to read)
func old_pieces(root: Node, frame: int) -> Array:
	var out: Array = []
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var m := n as MeshInstance3D
		if m.is_visible_in_tree() and m.mesh is QuadMesh and (m.mesh as QuadMesh).size == Vector2.ONE:
			out.append(_disc(m.global_position, m.global_basis.get_scale().x * 0.5 * DOT))
	for n in root.find_children("*", "GPUParticles3D", true, false):
		var e := n as GPUParticles3D
		var age := (frame - 1) / 60.0
		if not e.emitting or not e.is_visible_in_tree() or age > e.lifetime or not e.process_material is ParticleProcessMaterial:
			continue
		var pm := e.process_material as ParticleProcessMaterial
		var size := (pm.scale_min + pm.scale_max) * 0.5
		var went := (pm.initial_velocity_min + pm.initial_velocity_max) * 0.5 * age
		var dir := pm.direction.normalized()
		var side := dir.cross(Vector3.UP if absf(dir.y) < 0.95 else Vector3.RIGHT).normalized()
		var up := side.cross(dir).normalized()
		var lean := deg_to_rad(pm.spread) * 0.5
		for i in e.amount:
			var a := TAU * i / e.amount
			var heading := (dir * cos(lean) + (side * cos(a) + up * sin(a)) * sin(lean)).normalized()
			out.append(_disc(e.global_position + heading * went + pm.gravity * 0.5 * age * age, size * 0.5 * DOT))
	return out

func _disc(c: Vector3, radius: float) -> Dictionary:
	var b := cam.global_basis
	return {"kind": 100, "c": c, "x": b.x * radius, "y": b.y * radius, "age": 0.0, "seed": 0.0, "ink": 0.0, "core": 0.5, "least": 0.5, "cap": INK_CAP, "pal": -1, "recipe": &"old",
		"held": true, "depth": depth(c)}

# ---- painting ----

## Pixel index -> [depth, "core" | "rim" | "ink" | "unread" (a sprite that could not be read), pal] of the piece painted last (pieces are in their drawing order)
func paint(pieces: Array) -> Dictionary:
	var out := {}
	for piece: Dictionary in pieces:
		if piece.depth < 0.1:
			continue
		var c := project(piece.c)
		var ax := project(piece.c + piece.x) - c
		var ay := project(piece.c + piece.y) - c
		var det := ax.x * ay.y - ax.y * ay.x
		if absf(det) < 0.0001:
			continue
		var ext := Vector2(absf(ax.x) + absf(ay.x), absf(ax.y) + absf(ay.y))
		var lo := (c - ext).floor().clamp(Vector2.ZERO, Vector2(VIEW))
		var hi := (c + ext).ceil().clamp(Vector2.ZERO, Vector2(VIEW))
		for py in range(int(lo.y), int(hi.y)):
			for px in range(int(lo.x), int(hi.x)):
				var d := Vector2(px + 0.5, py + 0.5) - c
				var p := Vector2((d.x * ay.y - d.y * ay.x) / det, (ax.x * d.y - ax.y * d.x) / det)
				if absf(p.x) > 1.0 or absf(p.y) > 1.0:
					continue
				if piece.kind == 5:
					var sprite := sheet_part(piece, p, ax.length())
					if sprite != "":
						out[py * VIEW.x + px] = [piece.depth, sprite, piece.pal]
					continue
				var f := field(piece, p)
				if f >= 0.0:
					continue
				var part := "rim"
				if piece.kind < 100:
					var fw := absf(field(piece, p + Vector2(ay.y, -ax.y) / det) - f) + absf(field(piece, p + Vector2(-ay.x, ax.x) / det) - f)
					if -f / maxf(fw, 0.0001) < piece.ink * maxf(piece.least, VIEW.y / 1080.0) and f > -piece.cap:
						part = "ink"
					elif f < -piece.core:
						part = "core"
				out[py * VIEW.x + px] = [piece.depth, part, piece.pal]
	return out

const INK_CAP := 0.4 ## shaders/toon_fx.gdshader INK_CAP (a Quad without `core` is the draft 1687943: 0.62, ink never thinner)
const ATLAS := "res://assets/vfx/vfx_atlas.png"
const RAW := 31 ## a sheet in its own colours
var _atlas: Image = null
var _sprites := {} ## [cell, pixels] -> the cell at the size it is drawn

## A sprite's part at p (the shader's sheet branch; its blur at a small size is the cell shrunk to it), "" where it is clear
func sheet_part(piece: Dictionary, p: Vector2, half: float) -> String:
	if _atlas == null:
		_atlas = Image.load_from_file(ProjectSettings.globalize_path(ATLAS)) if FileAccess.file_exists(ATLAS) else Image.new()
	if _atlas.is_empty():
		return "unread" if p.length() < 0.8 else ""
	var n := clampi(int(half * 2.0), 8, 128)
	var key := [piece.cell, n]
	if not _sprites.has(key):
		var cut := _atlas.get_region(Rect2i((piece.cell % 8) * 128, (piece.cell / 8) * 128, 128, 128))
		cut.resize(n, n, Image.INTERPOLATE_LANCZOS)
		_sprites[key] = cut
	var uv := Vector2(p.x + 1.0, 1.0 - p.y) * 0.5
	var tex := _texel(_sprites[key], uv)
	if piece.pal == RAW:
		return "" if tex.a < 0.475 else ("ink" if tex.get_luminance() < 0.12 else "rim")
	var grown := tex.a
	var wide: float = piece.ink * maxf(piece.least, VIEW.y / 1080.0) / (half * 2.0)
	for i in 8:
		grown = maxf(grown, _texel(_sprites[key], uv + Vector2.from_angle(i * 0.7854) * wide).a)
	if grown < 0.475: # the middle of smoothstep(0.35, 0.6)
		return ""
	if tex.a < 0.475:
		return "ink"
	return "core" if tex.b > 0.55 else "rim"

func _texel(cut: Image, uv: Vector2) -> Color:
	uv = uv.clamp(Vector2.ONE * 0.02, Vector2.ONE * 0.98)
	return cut.get_pixel(mini(int(uv.x * cut.get_width()), cut.get_width() - 1), mini(int(uv.y * cut.get_height()), cut.get_height() - 1))

func _fract(v: float) -> float:
	return v - floorf(v)

func _hash(n: float, seed: float) -> float:
	return _fract(sin(n * 127.1 + seed * 311.7) * 43758.5453)

func _spindle(p: Vector2, mid: float) -> float:
	var wide := (p.x + 1.0) / (mid + 1.0) if p.x < mid else (1.0 - p.x) / (1.0 - mid)
	return absf(p.y) / maxf(wide, 0.0001) - 1.0

func _star(p: Vector2, n: float, inner: float, seed: float) -> float:
	var turn := atan2(p.y, p.x) / TAU + 0.5
	var k := floorf(turn * n)
	var off := absf(_fract(turn * n) - 0.5) * 2.0
	var reach := lerpf(0.72, 1.0, _hash(fmod(k, n), seed))
	return p.length() / lerpf(reach, inner, pow(off, 0.62)) - 1.0

## f of shaders/toon_fx.gdshader: < 0 inside the shape
func field(piece: Dictionary, p: Vector2) -> float:
	var age: float = piece.age
	var seed: float = piece.seed
	var fade := smoothstep(0.45, 1.0, age)
	match int(piece.kind):
		0:
			var f := _star(p, 5.0 + floorf(seed * 2.99), 0.4, seed)
			return maxf(f, 1.0 - p.length() / maxf(0.001, fade * 0.6) if fade > 0.0 else -1.0)
		1:
			var t := clampf(p.x * 0.5 + 0.5, 0.0, 1.0)
			var wide := (0.95 * sqrt(t) * pow(1.0 - t, 0.75) * 1.55 + 0.1 * sin(t * 19.0 + seed * 9.0) * (1.0 - t)) * (1.0 - 0.75 * fade)
			return absf(p.y) / maxf(wide, 0.02) - 1.0
		2:
			var thick := lerpf(0.16, 0.05, age)
			var arc := _fract(atan2(p.y, p.x) / TAU * 6.0 + seed)
			var f := absf(p.length() - (1.0 - thick)) / thick - 1.0
			return maxf(f, absf(arc - 0.5) / maxf(0.02, 0.5 * (1.0 - fade)) - 1.0 if age > 0.4 else -1.0)
		3:
			return _spindle(Vector2(p.x, p.y / maxf(0.08, 1.0 - fade)), 0.45)
		7:
			var q := p.abs()
			return minf(maxf(q.x / 0.95, q.y / 0.36), maxf(q.y / 0.95, q.x / 0.36)) - 1.0
		8: # arcs: three of uneven length, thin at their ends
			var turn := (atan2(p.y, p.x) / TAU + 0.5) * 3.0
			var k := floorf(turn)
			var long := lerpf(0.16, 0.36, _hash(fmod(k, 3.0), seed)) * (1.0 - 0.7 * fade)
			var along := absf(_fract(turn) - 0.5 + (_hash(fmod(k, 3.0) + 7.0, seed) - 0.5) * 0.2) / long
			var thick := 0.17 * sqrt(maxf(0.0, 1.0 - along)) * (1.0 - 0.5 * age)
			return absf(p.length() - 0.8) / maxf(thick, 0.0005) - 1.0 if along < 1.0 else 1.0
		100:
			return p.length() - 1.0
	return 1.0

## The pixels of a unit's hit boxes (their own boxes' corners, an ellipse in their hull): its body as the shot sees it
func body_pixels(unit: Node3D) -> Dictionary:
	var out := {}
	for n in unit.get_node("HitBoxes").find_children("*", "CollisionShape3D", true, false):
		var shape := (n as CollisionShape3D).shape
		var half := Vector3.ONE * 0.2
		if shape is BoxShape3D:
			half = shape.size * 0.5
		elif shape is CapsuleShape3D:
			half = Vector3(shape.radius, shape.height * 0.5, shape.radius)
		elif shape is SphereShape3D:
			half = Vector3.ONE * shape.radius
		elif shape is CylinderShape3D:
			half = Vector3(shape.radius, shape.height * 0.5, shape.radius)
		var lo := Vector2.INF
		var hi := -Vector2.INF
		for i in 8:
			var corner := Vector3(half.x if i & 1 else -half.x, half.y if i & 2 else -half.y, half.z if i & 4 else -half.z)
			var s := project((n as Node3D).global_transform * corner)
			lo = lo.min(s)
			hi = hi.max(s)
		var mid := (lo + hi) * 0.5
		var r := (hi - lo) * 0.5
		for py in range(maxi(0, int(lo.y)), mini(VIEW.y, int(hi.y) + 1)):
			for px in range(maxi(0, int(lo.x)), mini(VIEW.x, int(hi.x) + 1)):
				var d := (Vector2(px + 0.5, py + 0.5) - mid) / r
				if pow(absf(d.x), 3.0) + pow(absf(d.y), 3.0) < 1.0:
					out[py * VIEW.x + px] = depth((n as Node3D).global_position)
	# the legs: the hit boxes end at the hips
	var torso := (unit.get_node("HitBoxes/TorsoHitBox") as Node3D).global_position
	var feet := project(unit.global_position)
	var hips := project(torso)
	var wide := 0.2 * _focal / maxf(depth(torso), 0.1)
	for py in range(maxi(0, int(minf(hips.y, feet.y))), mini(VIEW.y, int(maxf(hips.y, feet.y)) + 1)):
		for px in range(maxi(0, int(feet.x - wide)), mini(VIEW.x, int(feet.x + wide) + 1)):
			out[py * VIEW.x + px] = depth(torso)
	return out

## WCAG contrast of two sRGB colours
static func contrast(a: Color, b: Color) -> float:
	var la := a.srgb_to_linear().get_luminance()
	var lb := b.srgb_to_linear().get_luminance()
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)
