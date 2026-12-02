class_name ChargeRing
extends ProgressBar
# The big moment's charge (button 3, Q) as a ring round its cell (lane calmhud, pillar 8). A rounded outline that fills
# clockwise from the top centre as the charge grows: a dim track, the filled part pale, the whole ring gold when full.
# It is still a ProgressBar (value / max_value), so the readers of RoleLayer.moment_bar keep working; its name or
# charge share is drawn inside the ring by the cell's label (one element: the gauge and its words).

const TRACK := Color(0.05, 0.06, 0.08, 0.55)
const FILL := Color(0.86, 0.88, 0.92, 0.95)
const FULL := Color(1.0, 0.78, 0.25)
const WIDTH: float = 3.0
const STEPS: int = 72

func _init() -> void:
	show_percentage = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var empty := StyleBoxEmpty.new()
	add_theme_stylebox_override(&"background", empty)
	add_theme_stylebox_override(&"fill", empty)
	value_changed.connect(func(_v: float) -> void: queue_redraw())
	changed.connect(queue_redraw)
	resized.connect(queue_redraw)

## The filled share, 0..1
func fill_share() -> float:
	return clampf((value - min_value) / (max_value - min_value), 0.0, 1.0) if max_value > min_value else 0.0

## The outline's points, clockwise from the top centre, closed (first point again at the end)
func outline() -> PackedVector2Array:
	var r := Rect2(Vector2.ONE * WIDTH, size - Vector2.ONE * WIDTH * 2.0)
	var rad := minf(r.size.y * 0.5, r.size.x * 0.5)
	var pts := PackedVector2Array()
	var top := r.position.x + r.size.x * 0.5
	# straight top half, right cap, bottom, left cap, top again: a stadium sampled by its length
	var straight := maxf(0.0, r.size.x - rad * 2.0)
	var total := straight * 2.0 + TAU * rad
	for i in STEPS + 1:
		var d := fposmod(total * float(i) / STEPS + straight * 0.5, total)
		pts.append(_at(r, rad, straight, d))
	pts[0] = Vector2(top, r.position.y)
	pts[STEPS] = pts[0]
	return pts

func _at(r: Rect2, rad: float, straight: float, d: float) -> Vector2:
	var left := r.position.x + rad
	if d < straight: # the top edge, left to right
		return Vector2(left + d, r.position.y)
	d -= straight
	if d < PI * rad: # the right cap, top to bottom
		var a := -PI * 0.5 + d / rad
		return Vector2(left + straight, r.position.y + rad) + Vector2(cos(a), sin(a)) * rad
	d -= PI * rad
	if d < straight: # the bottom edge, right to left
		return Vector2(left + straight - d, r.end.y)
	d -= straight
	var b := PI * 0.5 + d / rad # the left cap, bottom to top
	return Vector2(left, r.position.y + rad) + Vector2(cos(b), sin(b)) * rad

func _draw() -> void:
	var pts := outline()
	draw_polyline(pts, TRACK, WIDTH + 2.0, true)
	var s := fill_share()
	if s >= 1.0:
		draw_polyline(pts, FULL, WIDTH, true)
		return
	var n := floori(s * STEPS)
	if n < 1:
		return
	draw_polyline(pts.slice(0, n + 1), FILL, WIDTH, true)
