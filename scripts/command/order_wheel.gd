class_name OrderWheel
extends Control
# The player's order wheel (PRD 3.4: "player orders are presets on an order wheel"). Hold the key (action
# "squad_orders", C) and it opens at once; the game goes on. While it is open the look input moves a pointer over
# the wheel instead of the view; letting go confirms the segment under it. A short tap repeats the last order.
# On a touch screen the ORD button does the same: press, drag toward a segment, lift.
# It only says what was picked (`picked`); SquadCommand turns the pick into orders.

signal picked(choice: int)

enum Choice { AUTO, FOLLOW_ME, PUSH, FLANK, DEFEND, TAKE, HOLD }
const LABELS: Array[String] = ["Auto", "Follow me", "Push", "Flank", "Defend", "Take", "Hold"]
const ACTION := &"squad_orders"
## The wheel's radius, the pointer's reach and the dead zone in its middle (canvas units)
const RADIUS: float = 150.0
const REACH: float = 110.0
const DEAD_ZONE: float = 34.0
## Open for less than this and nothing pointed at: a tap, the last order again
const TAP_SECONDS: float = 0.25
const PLATE_COLOR := Minimap.FRAME_COLOR
const EDGE_COLOR := Minimap.EDGE_COLOR
const TEXT_COLOR := Color(1.0, 0.97, 0.9) # the HUD's announcer white
const PICK_COLOR := CapturePoint.BLUE_COLOR

var is_open: bool = false
## Where the look input has moved the pointer, from the wheel's middle (canvas units)
var pointer: Vector2 = Vector2.ZERO
## The last order picked (-1: none yet)
var last_choice: int = -1
var open_seconds: float = 0.0

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT) # the wheel is drawn round the middle of the screen
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false

## The segment a pointer offset is on (Choice), or -1 inside the dead zone. Segment 0 (Auto) is at the top, the
## others follow clockwise.
static func segment_at(offset: Vector2) -> int:
	if offset.length() < DEAD_ZONE:
		return -1
	var turn := fposmod(atan2(offset.x, -offset.y), TAU) # 0 = up, clockwise
	return int(fposmod(turn + PI / LABELS.size(), TAU) / (TAU / LABELS.size())) % LABELS.size()

## The middle of a segment, as a direction from the wheel's centre
static func segment_direction(choice: int) -> Vector2:
	var turn := choice * TAU / LABELS.size()
	return Vector2(sin(turn), -cos(turn))

func selected() -> int:
	return segment_at(pointer)

func open() -> void:
	if is_open:
		return
	is_open = true
	pointer = Vector2.ZERO
	open_seconds = 0.0
	visible = true
	queue_redraw()

## Moves the pointer by a look step (mouse motion or a finger's travel, canvas units)
func point(step: Vector2) -> void:
	if not is_open:
		return
	pointer = (pointer + step).limit_length(REACH)
	queue_redraw()

## Closes the wheel. `confirm`: the segment under the pointer is picked; with none and a short tap, the last one.
func release(confirm: bool = true) -> void:
	if not is_open:
		return
	is_open = false
	visible = false
	if not confirm:
		return
	var choice := selected()
	if choice < 0 and open_seconds < TAP_SECONDS:
		choice = last_choice
	if choice >= 0:
		last_choice = choice
		picked.emit(choice)

func _input(event: InputEvent) -> void:
	if event.is_action_pressed(ACTION) and not event.is_echo():
		if is_open and AccessSettings.is_toggle(ACTION):
			release() # toggle mode (AccessSettings): press to open, press again to give the order
		else:
			open()
	elif event.is_action_released(ACTION) and not AccessSettings.is_toggle(ACTION):
		release()
	elif is_open and event is InputEventMouseMotion and event.device != InputEvent.DEVICE_ID_EMULATION:
		point(event.relative)
		get_viewport().set_input_as_handled() # the view stays where it is while the wheel is open

func _process(delta: float) -> void:
	if is_open:
		open_seconds += delta

func _draw() -> void:
	if not is_open:
		return
	var centre := size * 0.5
	var font := ThemeDB.fallback_font
	var chosen := selected()
	draw_circle(centre, RADIUS, PLATE_COLOR)
	draw_arc(centre, RADIUS, 0.0, TAU, 64, EDGE_COLOR, 2.0, true)
	draw_arc(centre, DEAD_ZONE, 0.0, TAU, 32, EDGE_COLOR, 1.5, true)
	var half := PI / LABELS.size()
	for choice in LABELS.size():
		var dir := segment_direction(choice)
		var edge := dir.rotated(half)
		draw_line(centre + edge * DEAD_ZONE, centre + edge * RADIUS, EDGE_COLOR, 1.0, true)
		if choice == chosen:
			var from := dir.angle() - half
			draw_arc(centre, (RADIUS + DEAD_ZONE) * 0.5, from, from + half * 2.0, 24, Color(PICK_COLOR, 0.75), RADIUS - DEAD_ZONE - 6.0, true)
		var text: String = LABELS[choice]
		var text_size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16)
		draw_string(font, centre + dir * (RADIUS * 0.66) + Vector2(-text_size.x * 0.5, 5.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, TEXT_COLOR)
	draw_circle(centre + pointer, 6.0, TEXT_COLOR)
