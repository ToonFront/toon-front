class_name KillMarker
extends Control
# The kill confirm (GAME_DESIGN 7.3, combat report 4.4): a third marker shape beside the hit marker's two X's.
# Four orange arcs ring the crosshair, wider than the head X and slower to go, so a kill never reads as one
# more hit. The HUD flashes it when the match names the player as the killer (GameManager.unit_killed): offline
# that is the local kill, on a net client the server's EV_KILL, so both show it. Drawn in code, no art asset.
# The node sits at the screen centre with zero size, so (0, 0) is the crosshair point.

const COLOR := Color(1.0, 0.6, 0.1)
const OUTLINE_COLOR := Color(0.0, 0.0, 0.0, 0.55)
const RADIUS: float = 26.0 # outside the head X (23 px), so the two never overlap on a killing headshot
const WIDTH: float = 4.0
const ARC_DEG: float = 52.0 # each of the four arcs, centred on the diagonals like the X's arms
const SECONDS: float = 0.6
const POP: float = 1.6
const POP_SECONDS: float = 0.12
const CENTRES_DEG: Array[float] = [45.0, 135.0, 225.0, 315.0]

## How many kills this marker has shown (the staged tests count it)
var shown: int = 0
var _tween: Tween = null

func _init() -> void:
	name = "KillMarker"
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _ready() -> void:
	set_anchors_preset(Control.PRESET_CENTER)
	size = Vector2.ZERO
	modulate.a = 0.0

func flash() -> void:
	shown += 1
	if _tween:
		_tween.kill()
	modulate.a = 1.0
	scale = Vector2.ONE * POP
	if NetServer.lean: # the HUD is disabled there: its tweens never end (feature leaks)
		return
	_tween = create_tween().set_parallel(true)
	_tween.tween_property(self, "scale", Vector2.ONE, POP_SECONDS).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_tween.tween_property(self, "modulate:a", 0.0, SECONDS * 0.5).set_delay(SECONDS * 0.5).set_ease(Tween.EASE_IN)
	queue_redraw()

func is_showing() -> bool:
	return modulate.a > 0.02

func _draw() -> void:
	var half := deg_to_rad(ARC_DEG * 0.5)
	for centre in CENTRES_DEG:
		var a := deg_to_rad(centre)
		draw_arc(Vector2.ZERO, RADIUS, a - half, a + half, 12, OUTLINE_COLOR, WIDTH + 2.0, true)
	for centre in CENTRES_DEG:
		var a := deg_to_rad(centre)
		draw_arc(Vector2.ZERO, RADIUS, a - half, a + half, 12, COLOR, WIDTH, true)
