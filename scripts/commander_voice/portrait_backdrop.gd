# PortraitBackdrop (preloaded by portrait_puppet.gd as Backdrop; no class_name, so no import pass is needed)
extends RefCounted
# The mood backdrop of the living portrait (lane portrait, showpiece pillar 1, rubric C5; main's LOOK 2026-11-26: the six
# moods must read in a 1 s glance at card size). Drawn in code, no PNG: a colour field and flat shapes inside the painted
# oval, then the painted figure is drawn again over it through a soft mask (a grid mesh whose vertex alpha is 1 inside
# the commander's figure outline, PortraitPuppet.RIG "figure"), so the backdrop sits behind the body and the head
# without cutting the painting. All in the puppet's source pixels; `t` is the mood's own clock.

const GRID: float = 2.0 # the mask mesh's cell, source px
const FEATHER: float = 2.0 # the mask's edge ramps from 0 to 1 over this many source px, centred on the figure outline
const OVAL_N: int = 48

static var _mesh: Dictionary = {} # commander -> [indices, points, uvs, alpha, colours, colours' tint]

## The oval's outline (inside the painted ring), cut to the crop: the rig's oval runs past the crop's bottom and the
## backdrop showed below the card's frame (agent 5, r2 sheets). A y clamp of a convex outline is its cut by the slab.
static func oval(rig: Dictionary) -> PackedVector2Array:
	var c: Vector2 = rig.oval_c
	var r: Vector2 = rig.oval_r
	var pts := PackedVector2Array()
	for k in OVAL_N:
		var a := TAU * k / OVAL_N
		var p := c + Vector2(cos(a) * r.x, sin(a) * r.y)
		pts.append(Vector2(p.x, clampf(p.y, 0.0, PortraitPuppet.CROP_SIZE.y)))
	return pts

static func draw(ci: CanvasItem, who: String, rig: Dictionary, mood: String, t: float) -> void:
	var b: Dictionary = PortraitMoods.BACKDROP.get(mood, {})
	if b.is_empty():
		return
	var ov := oval(rig)
	var top: Color = b.top
	var bottom: Color = b.bottom
	var y0: float = (rig.oval_c as Vector2).y - (rig.oval_r as Vector2).y
	var y1: float = (rig.oval_c as Vector2).y + (rig.oval_r as Vector2).y
	var cols := PackedColorArray()
	for p in ov:
		cols.append(top.lerp(bottom, clampf((p.y - y0) / (y1 - y0), 0.0, 1.0)))
	ci.draw_polygon(ov, cols)
	var c: Vector2 = rig.burst_c
	match str(b.shape):
		"sparkle":
			_glow(ci, c, Vector2(80, 80), Color(1.0, 0.97, 0.8, 0.75))
			for k in 6:
				var ph := fmod(t * 0.45 + k * 0.17, 1.0)
				var at := c + Vector2(cos(k * 2.3 + 0.4), sin(k * 2.3 + 0.4) * 1.1) * (70.0 + 12.0 * (k % 2))
				_star4(ci, at, 5.0 + 9.0 * sin(ph * PI), Color(1, 1, 0.92, 0.35 + 0.65 * sin(ph * PI)), ov)
		"burst":
			_wedges(ci, c, 18, t * 0.35, Color(0.45, 0.04, 0.03, 0.55), ov)
			_glow(ci, c, Vector2(60, 60), Color(1.0, 0.6, 0.2, 0.55))
		"spot":
			var flicker := 1.0 + sin(t * TAU * 1.7) * 0.04 + sin(t * TAU * 4.3) * 0.03
			_glow(ci, c + Vector2(0, 55), Vector2(95, 120) * flicker, Color(1.0, 0.82, 0.45, 0.85))
		"zigzag":
			var pts := PackedVector2Array()
			var n := 14
			var spin := sin(t * TAU * 3.0) * 0.06
			for k in n * 2:
				var a := TAU * k / (n * 2) + spin
				var r := (118.0 if k % 2 == 0 else 72.0) * (1.0 + 0.05 * sin(t * TAU * 6.0 + k))
				pts.append(c + Vector2(cos(a) * r, sin(a) * r * 1.15))
			_clipped(ci, pts, Color("ffd23a"), ov)
			_clipped(ci, _scaled(pts, c, 0.62), Color("ff8a2a"), ov)
		"sky":
			_wedges(ci, c, 12, t * 0.12, Color(1.0, 0.95, 0.7, 0.55), ov)
			_bunting(ci, rig, t, ov)
		"rain":
			var lo: Vector2 = rig.oval_c - rig.oval_r
			var hi: Vector2 = rig.oval_c + rig.oval_r
			for k in 26:
				var ph := fmod(t * 1.3 + k * 0.137, 1.0)
				var x := lo.x + fmod(k * 37.0, hi.x - lo.x) + ph * 10.0
				var y := lo.y + ph * (hi.y - lo.y)
				var a := Vector2(x, y)
				var e := a + Vector2(-6, 22)
				if Geometry2D.is_point_in_polygon(a, ov) and Geometry2D.is_point_in_polygon(e, ov):
					ci.draw_line(a, e, Color(0.85, 0.9, 0.97, 0.75), 2.5)

## The painted figure again, over the backdrop, through its soft mask; `tint` colours it with the head
static func draw_figure(ci: CanvasItem, who: String, rig: Dictionary, body: Texture2D, tint: Color) -> void:
	var m: Array = _mesh_of(who, rig, body.get_size())
	if m[5] != tint: # the vertex colours are rebuilt only when the mood's tint changes
		var alpha: PackedFloat32Array = m[3]
		var cols := PackedColorArray()
		cols.resize(alpha.size())
		for i in alpha.size():
			cols[i] = Color(tint.r, tint.g, tint.b, alpha[i])
		m[4] = cols
		m[5] = tint
	RenderingServer.canvas_item_add_triangle_array(ci.get_canvas_item(), m[0], m[1], m[4], m[2], PackedInt32Array(),
		PackedFloat32Array(), body.get_rid())

## The mask mesh: a GRID-px grid over the body texture whose vertex alpha follows the signed distance to the figure
## outline (0.5 on the line, ramping over FEATHER px), so the edge is a smooth line, not the grid's stair steps (main's
## LOOK on r1: 5 px blocks round the hat). Only cells that touch the figure are drawn. Built once per commander.
static func _mesh_of(who: String, rig: Dictionary, tex: Vector2) -> Array:
	if _mesh.has(who):
		return _mesh[who]
	var fig := PackedVector2Array(rig.figure)
	var nx := int(ceil(tex.x / GRID)) + 1
	var ny := int(ceil(tex.y / GRID)) + 1
	var pts := PackedVector2Array()
	var uvs := PackedVector2Array()
	var dist := PackedFloat32Array()
	for j in ny:
		for i in nx:
			var p := Vector2(minf(i * GRID, tex.x), minf(j * GRID, tex.y))
			pts.append(p)
			uvs.append(p / tex)
			dist.append(FEATHER)
	# the distance to the outline, only for the vertices within FEATHER of a segment (its box), so the build is cheap
	for k in fig.size():
		var a := fig[k]
		var b := fig[(k + 1) % fig.size()]
		var lo := Vector2(minf(a.x, b.x), minf(a.y, b.y)) - Vector2(FEATHER, FEATHER)
		var hi := Vector2(maxf(a.x, b.x), maxf(a.y, b.y)) + Vector2(FEATHER, FEATHER)
		for j in range(clampi(int(floor(lo.y / GRID)), 0, ny - 1), clampi(int(ceil(hi.y / GRID)), 0, ny - 1) + 1):
			for i in range(clampi(int(floor(lo.x / GRID)), 0, nx - 1), clampi(int(ceil(hi.x / GRID)), 0, nx - 1) + 1):
				var v := j * nx + i
				dist[v] = minf(dist[v], pts[v].distance_to(Geometry2D.get_closest_point_to_segment(pts[v], a, b)))
	var alpha := PackedFloat32Array()
	alpha.resize(pts.size())
	for v in pts.size():
		var sd := dist[v] if Geometry2D.is_point_in_polygon(pts[v], fig) else -dist[v]
		alpha[v] = clampf(0.5 + sd / FEATHER, 0.0, 1.0)
	var idx := PackedInt32Array()
	for j in ny - 1:
		for i in nx - 1:
			var a := j * nx + i
			if alpha[a] + alpha[a + 1] + alpha[a + nx] + alpha[a + nx + 1] > 0.0:
				idx.append_array([a, a + 1, a + nx, a + 1, a + nx + 1, a + nx])
	_mesh[who] = [idx, pts, uvs, alpha, PackedColorArray(), Color(0, 0, 0, -1)]
	return _mesh[who]

## How far the mask's visible edge (its 0.5 alpha line, found on every grid edge it crosses) strays from the figure
## outline, in source px: the stair-step size the portrait test bounds (lane portrait agent 4, main's LOOK item 3)
static func mask_edge_error(who: String, rig: Dictionary, tex: Vector2) -> float:
	var m: Array = _mesh_of(who, rig, tex)
	var pts: PackedVector2Array = m[1]
	var alpha: PackedFloat32Array = m[3]
	var fig := PackedVector2Array(rig.figure)
	var nx := int(ceil(tex.x / GRID)) + 1
	var worst := 0.0
	for v in pts.size():
		for w in [v + 1, v + nx]:
			if w >= pts.size() or (w == v + 1 and (v + 1) % nx == 0):
				continue
			var a0 := alpha[v] - 0.5
			var a1 := alpha[w] - 0.5
			if a0 * a1 >= 0.0 or pts[v].is_equal_approx(pts[w]):
				continue
			var x := pts[v].lerp(pts[w], a0 / (a0 - a1))
			var d := INF
			for k in fig.size():
				d = minf(d, x.distance_to(Geometry2D.get_closest_point_to_segment(x, fig[k], fig[(k + 1) % fig.size()])))
			worst = maxf(worst, d)
	return worst

static func _glow(ci: CanvasItem, c: Vector2, r: Vector2, col: Color) -> void:
	var pts := PackedVector2Array([c])
	var cols := PackedColorArray([col])
	var edge := Color(col.r, col.g, col.b, 0.0)
	for k in 33:
		var a := TAU * k / 32.0
		pts.append(c + Vector2(cos(a) * r.x, sin(a) * r.y))
		cols.append(edge)
	var idx := PackedInt32Array()
	for k in 32:
		idx.append_array([0, k + 1, k + 2])
	RenderingServer.canvas_item_add_triangle_array(ci.get_canvas_item(), idx, pts, cols)

static func _wedges(ci: CanvasItem, c: Vector2, n: int, turn: float, col: Color, ov: PackedVector2Array) -> void:
	for k in n:
		if k % 2 == 1:
			continue
		var a0 := TAU * k / n + turn
		var a1 := TAU * (k + 1) / n + turn
		_clipped(ci, PackedVector2Array([c, c + Vector2(cos(a0), sin(a0)) * 400.0, c + Vector2(cos(a1), sin(a1)) * 400.0]), col, ov)

static func _star4(ci: CanvasItem, at: Vector2, r: float, col: Color, ov: PackedVector2Array) -> void:
	var w := r * 0.28
	_clipped(ci, PackedVector2Array([at + Vector2(0, -r), at + Vector2(w, -w), at + Vector2(r, 0), at + Vector2(w, w),
		at + Vector2(0, r), at + Vector2(-w, w), at + Vector2(-r, 0), at + Vector2(-w, -w)]), col, ov)

static func _bunting(ci: CanvasItem, rig: Dictionary, t: float, ov: PackedVector2Array) -> void:
	var lo: Vector2 = rig.oval_c - rig.oval_r
	var hi: Vector2 = rig.oval_c + rig.oval_r
	var y := lo.y + (hi.y - lo.y) * 0.16
	var a := Vector2(lo.x + 10.0, y)
	var b := Vector2(hi.x - 10.0, y)
	var flags := [Color("c8362c"), Color("f4f1ea"), Color("2f5fa8")]
	var n := 9
	var line := PackedVector2Array()
	for k in n + 1:
		var u := float(k) / n
		line.append(a.lerp(b, u) + Vector2(0, sin(u * PI) * 26.0))
	ci.draw_polyline(line, PortraitPuppet.INK, 2.0, true)
	for k in n:
		var p := line[k]
		var q := line[k + 1]
		var tip := p.lerp(q, 0.5) + Vector2(sin(t * TAU * 0.8 + k) * 3.0, 22.0)
		_clipped(ci, PackedVector2Array([p, q, tip]), flags[k % 3], ov)

static func _scaled(pts: PackedVector2Array, c: Vector2, k: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in pts:
		out.append(c + (p - c) * k)
	return out

## A shape cut to the oval (a wedge or a flash that runs past the painted ring)
static func _clipped(ci: CanvasItem, pts: PackedVector2Array, col: Color, ov: PackedVector2Array) -> void:
	for part: PackedVector2Array in Geometry2D.intersect_polygons(pts, ov):
		if not Geometry2D.triangulate_polygon(part).is_empty(): # a shape and an oval never cut a hole
			ci.draw_colored_polygon(part, col)
