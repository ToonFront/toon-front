class_name StoryTitle
extends Control
# The title screen is Commodore Puddifoot's bathtub (lane story, goal 1; GAME_DESIGN pillar 6): behind the front
# door's column the screen is the inside of the flagship bath. Soap bubbles rise, bath water laps along the bottom
# with a toy boat on it, and the Commodore himself looks out of his frame (the living portrait, PortraitPuppet: he
# breathes, blinks and mouths a greeting; no sound before the first tap, and never a human voice, D8).
# On a wide screen the portrait stands in the left margin beside the column; on a tall one (a phone held upright) it
# stands above the column. Where neither has room it is left out: the bath stays.
# Display only: it takes no input (mouse_filter IGNORE) and sits behind the column, right after the door's backdrop.

const COMMANDER: String = CommanderCast.PUDDIFOOT
const NAMEPLATE: String = "COMMODORE PUDDIFOOT"
const PLATE_SUB: String = "commanding from the flagship bath"
## What he mouths from his frame, in turn (the bubble above the portrait)
const GREETINGS: Array[String] = [
	"Ahoy! Press PLAY: the water is lovely.",
	"Take a flag, hold it, and send them flying!",
	"Down is never out in my fleet, Marine.",
]
const GREET_FIRST_S: float = 0.8
const GREET_EVERY_S: float = 7.0
const GREET_HOLD_S: float = 5.0
## The front door's column is 560 px wide in the middle (FrontDoor._build) and starts 170 px above the middle
const COLUMN_HALF: float = 280.0
const COLUMN_UP: float = 170.0
const GAP: float = 24.0
const PLATE_H: float = 58.0
const BUBBLE_H: float = 54.0
const PORTRAIT_ASPECT: float = 230.0 / 307.0 # PortraitPuppet.CROP_SIZE
const MAX_W_WIDE: float = 330.0
const MAX_H_TALL: float = 720.0
const MIN_W: float = 120.0
const WATER_H: float = 46.0
const BUBBLES: int = 30
const FOOTER_HALF: float = 170.0 # the footer's links stay clear of the foam
## Tints of the door's own backdrop and of the cards' inks (no new palette entry)
const BACK := Color(0.05, 0.11, 0.17)
const WATER := Color(0.09, 0.24, 0.33)
const WATER_DEEP := Color(0.06, 0.16, 0.24)
const FOAM := StoryControlsCard.KEYCAP
const BRASS := StoryControlsCard.TITLE_INK
const INK := StoryControlsCard.KEY_INK

var puppet: PortraitPuppet = null
## The greeting on show ("" between two) and how many he has given
var greeting: String = ""
var greetings_given: int = 0
var clock: float = 0.0
var _bubbles: Array = [] # [x share, speed px/s, radius, phase, sway px, start share]
var _foam: Array = [] # [x share, radius]
var _plate: StyleBoxFlat = null
var _speech: StyleBoxFlat = null
var _frame: StyleBoxFlat = null
var _next_greet: float = GREET_FIRST_S
var _greet_end: float = 0.0

## Puts the bath behind the door's column: called right after the door's backdrop is added
static func attach(door: Control) -> StoryTitle:
	var title := StoryTitle.new()
	title.name = "StoryTitle"
	door.add_child(title)
	return title

## True on a screen where the portrait stands beside the column: not held upright, and the left margin has room
## (`margin`: the left margin's width, the door's column's own left edge; under 0 = a centred column)
static func is_wide(view: Vector2, margin: float = -1.0) -> bool:
	return view.y <= view.x * 1.2 and (margin if margin >= 0.0 else view.x * 0.5 - COLUMN_HALF) - 2.0 * GAP >= MIN_W

## Where the portrait stands on a screen of `view` px: a rectangle, or an empty one where it has no room
static func portrait_box(view: Vector2, left: float = -1.0) -> Rect2:
	var dress := PLATE_H + BUBBLE_H + 3.0 * GAP # the bubble above it, the nameplate below it, and air
	if is_wide(view, left): # in the left margin
		var margin := left if left >= 0.0 else view.x * 0.5 - COLUMN_HALF
		var w := minf(margin - 2.0 * GAP, MAX_W_WIDE)
		var h := w / PORTRAIT_ASPECT
		var room := view.y - WATER_H - dress
		if h > room:
			h = room
			w = h * PORTRAIT_ASPECT
		if w < MIN_W:
			return Rect2()
		return Rect2((margin - w) * 0.5, BUBBLE_H + 1.5 * GAP + (room - h) * 0.5, w, h)
	var above := view.y * 0.5 - COLUMN_UP - dress # held upright: above the column
	var tall_h := minf(above, MAX_H_TALL)
	var tall_w := tall_h * PORTRAIT_ASPECT
	if tall_w < MIN_W or tall_w > view.x - 2.0 * GAP:
		return Rect2()
	return Rect2((view.x - tall_w) * 0.5, BUBBLE_H + 1.5 * GAP + (above - tall_h) * 0.5, tall_w, tall_h)

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var rng := RandomNumberGenerator.new() # its own generator: the bath never draws from the match's
	rng.seed = hash("flagship bath")
	for i in BUBBLES:
		_bubbles.append([rng.randf(), rng.randf_range(16.0, 44.0), rng.randf_range(5.0, 21.0), rng.randf_range(0.0, TAU), rng.randf_range(6.0, 26.0), rng.randf()])
	for i in 44:
		_foam.append([(i + rng.randf_range(0.1, 0.9)) / 44.0, rng.randf_range(7.0, 15.0)])
	_plate = _box(Color(INK, 0.88), BRASS, 10)
	_speech = _box(FOAM, INK, 14)
	_frame = _box(BRASS.darkened(0.25), INK, 12)
	puppet = PortraitPuppet.new()
	puppet.name = "TitlePortrait"
	add_child(puppet)
	puppet.show_speaker(COMMANDER, CommanderCast.team_of(COMMANDER))
	resized.connect(_place)
	_place()

func _box(fill: Color, border: Color, radius: int) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = fill
	box.border_color = border
	box.set_border_width_all(2)
	box.set_corner_radius_all(radius)
	return box

var _placed_margin: float = -1.0

func _place() -> void:
	_placed_margin = margin()
	var box := portrait_box(size, _placed_margin)
	puppet.visible = box.size.x > 0.0 and puppet.has_rig()
	if puppet.visible:
		puppet.position = box.position
		puppet.size = box.size

## The portrait's rectangle on screen (empty when it is left out)
func portrait_rect() -> Rect2:
	return Rect2(puppet.position, puppet.size) if puppet.visible else Rect2()

## The left margin's width: up to the door's column where it really stands (it does not follow a canvas wider than
## 1280 to the middle: tests/suites/story_title.gd, "phone on its side"), or to a centred column without a door
func margin() -> float:
	var column := get_parent().get("_rows") as Control if get_parent() else null
	return column.position.x if column and column.position.x > 0.0 else size.x * 0.5 - COLUMN_HALF

func _process(delta: float) -> void:
	clock += delta
	if not is_equal_approx(margin(), _placed_margin):
		_place() # the door built or moved its column after the bath
	if greeting == "" and clock >= _next_greet:
		greeting = GREETINGS[greetings_given % GREETINGS.size()]
		greetings_given += 1
		_greet_end = clock + GREET_HOLD_S
		_next_greet = clock + GREET_EVERY_S
		puppet.speak(greeting, GibberishVoice.seconds_for(greeting))
	elif greeting != "" and clock >= _greet_end:
		greeting = ""
		puppet.stop_speaking()
	elif greeting != "" and puppet.speaking and clock >= _greet_end - GREET_HOLD_S + GibberishVoice.seconds_for(greeting):
		puppet.stop_speaking() # the line is said: the bubble stays up a little longer
	queue_redraw()

## Bubble `i` at `t` s on a screen of `view` px: its centre (the checks read it too)
func bubble_at(i: int, t: float, view: Vector2) -> Vector2:
	var b: Array = _bubbles[i]
	var span := view.y + 80.0
	var y := view.y + 40.0 - fposmod(float(b[5]) * span + t * float(b[1]), span)
	return Vector2(float(b[0]) * view.x + sin(t * 0.7 + float(b[3])) * float(b[4]), y)

## The water's top edge at screen x
func water_y(x: float) -> float:
	return size.y - WATER_H + sin(x * 0.018 + clock * 1.3) * 4.0 + sin(x * 0.041 - clock * 0.9) * 2.0

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BACK)
	draw_rect(Rect2(0.0, size.y * 0.55, size.x, size.y * 0.45), Color(WATER_DEEP, 0.45))
	for i in _bubbles.size():
		var at := bubble_at(i, clock, size)
		var r: float = _bubbles[i][2]
		draw_circle(at, r, Color(FOAM, 0.05))
		draw_arc(at, r, 0.0, TAU, 28, Color(FOAM, 0.34), 1.6, true)
		draw_arc(at, r * 0.62, PI * 1.08, PI * 1.5, 10, Color(1.0, 1.0, 1.0, 0.5), 1.6, true)
	_draw_boat()
	_draw_water()
	if puppet.visible:
		_draw_portrait_dress()

func _draw_water() -> void:
	var pts := PackedVector2Array()
	var x := 0.0
	while x <= size.x + 16.0:
		pts.append(Vector2(x, water_y(x)))
		x += 16.0
	pts.append(Vector2(size.x + 16.0, size.y))
	pts.append(Vector2(0.0, size.y))
	draw_colored_polygon(pts, WATER)
	var mid := size.x * 0.5
	for f: Array in _foam:
		var fx: float = float(f[0]) * size.x
		if absf(fx - mid) < FOOTER_HALF:
			continue
		draw_circle(Vector2(fx, water_y(fx) + 2.0), float(f[1]), Color(FOAM, 0.9))

## The toy boat on the bath water, right of the column (as in his painting)
func _draw_boat() -> void:
	var margin := size.x * 0.5 - COLUMN_HALF
	var bx := size.x * 0.5 + COLUMN_HALF + margin * 0.5 if wide() else size.x * 0.8
	var k := clampf(margin / 240.0, 0.9, 1.7) if wide() else 1.6
	draw_set_transform(Vector2(bx, water_y(bx) - 2.0 * k), sin(clock * 1.3 + 0.6) * 0.07, Vector2(k, k))
	draw_line(Vector2(0.0, 0.0), Vector2(0.0, -58.0), INK, 3.0, true)
	draw_colored_polygon(PackedVector2Array([Vector2(3.0, -56.0), Vector2(34.0, -10.0), Vector2(3.0, -10.0)]), FOAM)
	draw_colored_polygon(PackedVector2Array([Vector2(-3.0, -48.0), Vector2(-24.0, -10.0), Vector2(-3.0, -10.0)]), FOAM.darkened(0.12))
	draw_colored_polygon(PackedVector2Array([Vector2(0.0, -58.0), Vector2(16.0, -63.0), Vector2(0.0, -68.0)]), CommanderCast.colour(0))
	draw_colored_polygon(PackedVector2Array([Vector2(-40.0, -6.0), Vector2(40.0, -6.0), Vector2(28.0, 12.0), Vector2(-28.0, 12.0)]), BRASS.darkened(0.45))
	draw_polyline(PackedVector2Array([Vector2(-40.0, -6.0), Vector2(40.0, -6.0), Vector2(28.0, 12.0), Vector2(-28.0, 12.0), Vector2(-40.0, -6.0)]), INK, 2.0, true)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

## The brass frame round the portrait, his nameplate below it and the greeting above it
func _draw_portrait_dress() -> void:
	var box := Rect2(puppet.position, puppet.size)
	var font := get_theme_default_font()
	draw_style_box(_frame, box.grow(8.0))
	var plate := plate_rect()
	draw_style_box(_plate, plate)
	var name_px := 22 if plate.size.x >= 250.0 else 15
	draw_string(font, plate.position + Vector2(0.0, 25.0), NAMEPLATE, HORIZONTAL_ALIGNMENT_CENTER, plate.size.x, name_px, BRASS)
	draw_string(font, plate.position + Vector2(0.0, 47.0), PLATE_SUB, HORIZONTAL_ALIGNMENT_CENTER, plate.size.x, 14 if plate.size.x >= 250.0 else 11, StoryControlsCard.INK)
	if greeting == "":
		return
	var speech := speech_rect()
	draw_style_box(_speech, speech)
	var tip := Vector2(box.position.x + box.size.x * 0.5, speech.end.y)
	draw_colored_polygon(PackedVector2Array([tip + Vector2(-12.0, -1.0), tip + Vector2(12.0, -1.0), tip + Vector2(0.0, 14.0)]), FOAM)
	var px := speech_font()
	var text_h := font.get_multiline_string_size(greeting, HORIZONTAL_ALIGNMENT_CENTER, speech.size.x - 16.0, px, 2).y
	draw_multiline_string(font, speech.position + Vector2(8.0, (speech.size.y - text_h) * 0.5 + font.get_ascent(px)), greeting, HORIZONTAL_ALIGNMENT_CENTER, speech.size.x - 16.0, px, 2, INK)

## True on a screen wide enough for the portrait to stand beside the column
func wide() -> bool:
	return is_wide(size, margin())

## The widest a plate or bubble may be: the left margin on a wide screen, the screen on a tall one
func _room() -> float:
	return (margin() if wide() else size.x) - 16.0

func plate_rect() -> Rect2:
	var box := Rect2(puppet.position, puppet.size)
	var w := minf(maxf(box.size.x + 16.0, 250.0), _room())
	return Rect2(box.position.x + box.size.x * 0.5 - w * 0.5, box.end.y + 14.0, w, PLATE_H - 6.0)

## The greeting's bubble: above the portrait, two lines at most, kept in the margin (wide) or on the screen (tall)
func speech_rect() -> Rect2:
	var box := Rect2(puppet.position, puppet.size)
	var w := minf(340.0 if wide() else 520.0, _room())
	return Rect2(box.position.x + box.size.x * 0.5 - w * 0.5, box.position.y - BUBBLE_H - 20.0, w, BUBBLE_H)

func speech_font() -> int:
	return 16 if wide() else 22
