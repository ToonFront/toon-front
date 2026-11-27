class_name FlagBadge
extends Control
# One flag in the top banner: its letter, who holds it (the frame), and how far the capture has gone
# (the fill, in the colour of the side that is taking it). Amber and pulsing while both sides are in the zone.

const NEUTRAL_COLOR := Color(0.7, 0.7, 0.7)
const BLUE_COLOR := Color(0.2, 0.5, 1.0)
const RED_COLOR := Color(1.0, 0.2, 0.2)
const CONTESTED_COLOR := Color(1.0, 0.8, 0.2)
const BACK_COLOR := Color(0.04, 0.07, 0.13, 0.85)
const LETTER_COLOR := Color(1.0, 0.98, 0.94)
const FRAME_WIDTH: float = 3.0
const FONT_SIZE: int = 20

@export var letter: String = "A"

## The colour the badge shows for the flag's state (what a player reads at a glance)
var display_color: Color = NEUTRAL_COLOR
## -100 (red holds it) .. +100 (blue holds it)
var progress: float = 0.0
var contested: bool = false

func _ready() -> void:
	custom_minimum_size = Vector2(58.0, 32.0)

func show_state(owner_team: int, is_contested: bool, capture_progress: float) -> void:
	contested = is_contested
	progress = capture_progress
	if is_contested:
		display_color = CONTESTED_COLOR
	elif owner_team == CapturePoint.OwnerTeam.BLUE:
		display_color = TeamPalette.shade(BLUE_COLOR, BaseCharacter.Team.BLUE)
	elif owner_team == CapturePoint.OwnerTeam.RED:
		display_color = TeamPalette.shade(RED_COLOR, BaseCharacter.Team.RED)
	else:
		display_color = NEUTRAL_COLOR
	set_process(is_contested)
	queue_redraw()

func _process(_delta: float) -> void:
	queue_redraw() # the contested pulse

func _draw() -> void:
	var rect := Rect2(Vector2.ZERO, size)
	draw_rect(rect, BACK_COLOR)
	var share := clampf(absf(progress) / 100.0, 0.0, 1.0)
	if share > 0.0:
		var fill := TeamPalette.shade(BLUE_COLOR, BaseCharacter.Team.BLUE) if progress > 0.0 else TeamPalette.shade(RED_COLOR, BaseCharacter.Team.RED)
		fill.a = 0.85
		draw_rect(Rect2(0.0, 0.0, size.x * share, size.y), fill)
	var frame := display_color
	if contested:
		frame = frame.lerp(Color.WHITE, 0.5 + 0.5 * sin(Time.get_ticks_msec() / 110.0))
	draw_rect(rect.grow(-FRAME_WIDTH * 0.5), frame, false, FRAME_WIDTH)
	var font := get_theme_default_font()
	var baseline := Vector2(0.0, size.y * 0.5 + FONT_SIZE * 0.36)
	draw_string_outline(font, baseline, letter, HORIZONTAL_ALIGNMENT_CENTER, size.x, FONT_SIZE, 6, Color(0, 0, 0, 0.8))
	draw_string(font, baseline, letter, HORIZONTAL_ALIGNMENT_CENTER, size.x, FONT_SIZE, LETTER_COLOR)
