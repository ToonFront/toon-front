class_name HitMarker
extends Control
# The X that flashes on the crosshair when the player's shot damages an enemy. Drawn in code, no art asset.
# The node sits at the screen centre with zero size, so (0, 0) is the crosshair point.

const BODY_COLOR := Color(1.0, 1.0, 1.0)
const HEAD_COLOR := Color(1.0, 0.16, 0.12)
const OUTLINE_COLOR := Color(0.0, 0.0, 0.0, 0.55)
const BODY_INNER: float = 6.0
const BODY_OUTER: float = 13.0
const BODY_WIDTH: float = 2.5
const BODY_SECONDS: float = 0.18
const BODY_POP: float = 1.25
const HEAD_INNER: float = 9.0
const HEAD_OUTER: float = 23.0
const HEAD_WIDTH: float = 3.5
const HEAD_SECONDS: float = 0.32
const HEAD_POP: float = 1.5
const POP_SECONDS: float = 0.09
const DIAGONALS: Array[Vector2] = [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]

var is_headshot: bool = false
var _tween: Tween = null

func _ready() -> void:
	modulate.a = 0.0

func flash(headshot: bool) -> void:
	is_headshot = headshot
	queue_redraw()
	if _tween:
		_tween.kill()
	var seconds := HEAD_SECONDS if headshot else BODY_SECONDS
	modulate.a = 1.0
	scale = Vector2.ONE * (HEAD_POP if headshot else BODY_POP)
	if NetServer.lean: # the HUD is disabled there: its tweens never end (feature leaks)
		return
	_tween = create_tween().set_parallel(true)
	_tween.tween_property(self, "scale", Vector2.ONE, POP_SECONDS).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	# Hold full strength for the first third, then fade
	_tween.tween_property(self, "modulate:a", 0.0, seconds * 0.67).set_delay(seconds * 0.33).set_ease(Tween.EASE_IN)

func _draw() -> void:
	var inner := HEAD_INNER if is_headshot else BODY_INNER
	var outer := HEAD_OUTER if is_headshot else BODY_OUTER
	var width := HEAD_WIDTH if is_headshot else BODY_WIDTH
	var color := HEAD_COLOR if is_headshot else BODY_COLOR
	# A dark under-stroke keeps the white X readable against sand and sky
	for diagonal in DIAGONALS:
		var d := diagonal.normalized()
		draw_line(d * (inner - 1.0), d * (outer + 1.0), OUTLINE_COLOR, width + 2.0, true)
	for diagonal in DIAGONALS:
		var d := diagonal.normalized()
		draw_line(d * inner, d * outer, color, width, true)
