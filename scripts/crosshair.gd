class_name Crosshair
extends Control
# The player's crosshair, drawn in code. Four ticks stand at the edge of the weapon's current cone of fire, so
# the bloom of a long burst and the tightening of aimed fire are on screen, not only in the numbers.
# The node sits at the screen centre with zero size: (0, 0) is the aim point.

const COLOR := Color(1.0, 1.0, 1.0, 0.92)
const OUTLINE := Color(0.0, 0.0, 0.0, 0.55)
const TICK_LENGTH: float = 7.0
const TICK_WIDTH: float = 2.0
const MIN_GAP: float = 4.0
const DOT_RADIUS: float = 1.5
const FOLLOW_RATE: float = 22.0

## Distance in pixels from the centre to the ticks (the cone's radius on screen)
var gap: float = MIN_GAP
var _target_gap: float = MIN_GAP

## `spread_rad` is the half-angle of the cone, `fov_deg` the camera's vertical field of view
func show_spread(spread_rad: float, fov_deg: float) -> void:
	var half_height := get_viewport_rect().size.y * 0.5
	_target_gap = maxf(MIN_GAP, tan(spread_rad) / tan(deg_to_rad(fov_deg) * 0.5) * half_height)

func _process(delta: float) -> void:
	var next := lerpf(gap, _target_gap, minf(1.0, delta * FOLLOW_RATE))
	if absf(next - gap) > 0.01:
		gap = next
		queue_redraw()

func _draw() -> void:
	for dir: Vector2 in [Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN]:
		draw_line(dir * (gap - 1.0), dir * (gap + TICK_LENGTH + 1.0), OUTLINE, TICK_WIDTH + 2.0)
	for dir: Vector2 in [Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN]:
		draw_line(dir * gap, dir * (gap + TICK_LENGTH), COLOR, TICK_WIDTH)
	draw_circle(Vector2.ZERO, DOT_RADIUS + 1.0, OUTLINE)
	draw_circle(Vector2.ZERO, DOT_RADIUS, COLOR)
