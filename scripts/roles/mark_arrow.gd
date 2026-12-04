class_name MarkArrow
extends Control
# Lane deadeye: ONE edge arrow of MarkCue (a marked foe out of the view). A small Control of its own, the size of the
# arrow's box, so the HUD audits (tests/lib/calmhud_audit.gd, tests/lib/ui_rects.gd) see where it draws: MarkCue
# itself covers the screen and draws nothing (it drew the arrows over its full rect, and both audits read that as a
# drawer over every enemy). MarkCue places, turns and fades it; this file only draws.

## Direction the arrow points (unit vector, screen), its length in px, its alpha
var dir := Vector2(0.0, 1.0)
var length: float = 20.0
var alpha: float = 1.0

## The half size of the box round the arrow's middle for `length`: the tip with its rim reaches length * 0.5 + 4.8
static func half_box(arrow_length: float) -> float:
	return arrow_length * 0.5 + 6.0

## Puts the arrow's middle on `at` (px, the HUD's canvas)
func show_at(at: Vector2, direction: Vector2, arrow_length: float, a: float) -> void:
	dir = direction
	length = arrow_length
	alpha = a
	var half := half_box(arrow_length)
	position = at - Vector2(half, half)
	size = Vector2(half, half) * 2.0
	visible = true
	queue_redraw()

func _draw() -> void:
	var mid := size * 0.5
	var side := Vector2(-dir.y, dir.x)
	var tip: Vector2 = mid + dir * length * 0.5
	var back: Vector2 = mid - dir * length * 0.5
	for pass_n in 2: # the dark rim first, then the fill
		var grow := 3.0 if pass_n == 0 else 0.0
		var colour := Color(SpotBoard.RIM_COLOR, alpha) if pass_n == 0 else Color(MarkCue.COLOR, alpha)
		draw_colored_polygon(PackedVector2Array([tip + dir * grow * 1.6, back + side * (length * 0.45 + grow) - dir * grow, back - dir * (grow - length * 0.22), back - side * (length * 0.45 + grow) - dir * grow]), colour)
