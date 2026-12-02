class_name StoryControlsCard
extends Control
# The controls card (lane story; the game-feel study: "a controls card on every spawn countdown"): while the player waits
# to go in (the opening fly-in, and each respawn countdown) it shows this role's own controls, and it is gone the
# moment the player is in play. Desktop: a key card at the left edge, the keys read from the InputMap (a rebound key
# shows as rebound). Phone (the touch layer in use): the same card, larger, its rows the two thumbs' jobs and each
# touch button by the label it wears (callouts beside the buttons were under 1 mm tall and lay on the next button:
# the LOOK sheet of 2026-11-27). Display only; it never takes input (mouse_filter IGNORE).

const FADE_S: float = 0.25
const PAD: float = 14.0
const ROW_H: float = 30.0
const KEY_W: float = 118.0
const CARD_W: float = 340.0
const LEFT: float = 24.0
## The card's top: under the minimap (it ends above the role picker of a respawn countdown, 415 on a 720 canvas)
const TOP: float = 150.0
## ... and on an upright screen, this share of its height (the minimap sits lower there)
const TOP_UPRIGHT: float = 0.13
## The phone card's width, as a share of the canvas's short side
const TOUCH_SHARE: float = 0.58
const FONT: int = 20
const TITLE_FONT: int = 17
const BACK := Color(0.06, 0.09, 0.14, 0.86)
const KEYCAP := Color(0.93, 0.89, 0.80)
const KEY_INK := Color(0.10, 0.10, 0.12)
const INK := Color(1.0, 0.97, 0.90)
const TITLE_INK := Color(1.0, 0.84, 0.42)
## What each touch button does, by its TouchControls name (the tool's row says the role's tool)
const TOUCH_JOBS := {&"fire": "Shoot", &"aim": "Aim tighter", &"jump": "Jump", &"reload": "Reload", &"tool": "Tool"}

## True while the card should be up (StoryLayer sets it)
var showing: bool = false
var touch: TouchControls = null
var role_name: String = ""
var tool_name: String = ""
## The rows as drawn: [[keys, job], ...] (desktop) or [[button, job], ...] (phone); the checks read them
var rows: Array = []
var alpha: float = 0.0

func _ready() -> void:
	name = "StoryControlsCard"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	modulate.a = 0.0

## The phone layout is in use: the touch layer is up
func on_touch() -> bool:
	return touch != null and touch.active

## The desktop rows: [keys, job], read from the InputMap
func desktop_rows() -> Array:
	var out: Array = [
		[" ".join([key_of(&"move_forward"), key_of(&"move_left"), key_of(&"move_backward"), key_of(&"move_right")]), "Move"],
		["Mouse", "Look"],
		[key_of(&"shoot"), "Shoot"],
		[key_of(&"aim"), "Aim tighter (hold)"],
		[key_of(&"jump"), "Jump"],
		[key_of(&"reload"), "Reload"],
	]
	if tool_name != "" and InputMap.has_action(&"role_tool"):
		out.append([key_of(&"role_tool"), tool_name])
	return out

## The phone rows: [what the thumb touches, job]: the two thumbs, then each touch button on screen that has a job
## here, by the label the button wears (TouchControls.LABELS)
func touch_rows() -> Array:
	var out: Array = [["Left thumb", "Move"], ["Right thumb", "Look (drag)"]]
	for button: StringName in TOUCH_JOBS:
		if touch and touch.controls.has(button):
			out.append([str(TouchControls.LABELS.get(button, button)), tool_name if button == &"tool" and tool_name != "" else str(TOUCH_JOBS[button])])
	return out

## The first key or mouse button bound to `action`, as a short label ("W", "Left mouse")
static func key_of(action: StringName) -> String:
	if not InputMap.has_action(action):
		return "?"
	for event in InputMap.action_get_events(action):
		if event is InputEventKey:
			var key := event as InputEventKey
			var code := key.physical_keycode if key.physical_keycode != KEY_NONE else key.keycode
			var mapped := key.physical_keycode != KEY_NONE and DisplayServer.get_name() != "headless" # the headless display has no layout
			var shown := DisplayServer.keyboard_get_keycode_from_physical(code) if mapped else code
			var text := OS.get_keycode_string(shown if shown != KEY_NONE else code)
			return text if text != "" else "?"
		if event is InputEventMouseButton:
			match (event as InputEventMouseButton).button_index:
				MOUSE_BUTTON_LEFT: return "Left mouse"
				MOUSE_BUTTON_RIGHT: return "Right mouse"
				MOUSE_BUTTON_MIDDLE: return "Middle mouse"
	return "?"

func _process(delta: float) -> void:
	var goal := 1.0 if showing else 0.0
	alpha = move_toward(alpha, goal, delta / FADE_S)
	modulate.a = alpha
	visible = alpha > 0.0
	if visible:
		rows = touch_rows() if on_touch() else desktop_rows()
		queue_redraw()

## The card's size factor: 1 on a desktop; on a phone the card is TOUCH_SHARE of the canvas's short side wide (a phone
## held upright has a 1280-wide canvas on about 70 mm of glass: text at the desktop size would be under 1 mm tall)
func card_scale() -> float:
	return maxf(1.0, TOUCH_SHARE * minf(size.x, size.y) / CARD_W) if on_touch() else 1.0

## The card's rectangle: left edge, under the minimap, above the role picker of a respawn (the checks keep it clear
## of the aim box and the radio card)
func drawn_rects() -> Array:
	return [card_rect()]

func card_rect() -> Rect2:
	var k := card_scale()
	var n := (touch_rows() if on_touch() else desktop_rows()).size()
	var h := (PAD * 2.0 + 30.0 + ROW_H * n) * k
	var top := TOP if size.y <= size.x else maxf(TOP, size.y * TOP_UPRIGHT)
	return Rect2(LEFT, top, CARD_W * k, h)

func _draw() -> void:
	var font := get_theme_default_font()
	var k := card_scale()
	var r := card_rect()
	var box := StyleBoxFlat.new()
	box.bg_color = BACK
	box.set_corner_radius_all(roundi(10 * k))
	box.border_color = Color(TITLE_INK, 0.6)
	box.set_border_width_all(2)
	draw_style_box(box, r)
	var title_size := roundi(TITLE_FONT * k)
	var body := roundi(FONT * k)
	var y := r.position.y + (PAD + TITLE_FONT) * k
	draw_string(font, Vector2(r.position.x + PAD * k, y), ("CONTROLS  -  " + role_name.to_upper()) if role_name != "" else "CONTROLS",
		HORIZONTAL_ALIGNMENT_LEFT, (CARD_W - 2.0 * PAD) * k, title_size, TITLE_INK)
	y += 16.0 * k
	var cap := StyleBoxFlat.new()
	cap.bg_color = KEYCAP
	cap.set_corner_radius_all(roundi(5 * k))
	for row: Array in rows:
		var key_rect := Rect2(r.position.x + PAD * k, y + 3.0 * k, KEY_W * k, (ROW_H - 6.0) * k)
		draw_style_box(cap, key_rect)
		var key_size := roundi((FONT - 2 if str(row[0]).length() <= 8 else FONT - 6) * k)
		draw_string(font, Vector2(key_rect.position.x, key_rect.get_center().y + key_size * 0.35), str(row[0]), HORIZONTAL_ALIGNMENT_CENTER, KEY_W * k, key_size, KEY_INK)
		draw_string(font, Vector2(key_rect.end.x + 12.0 * k, key_rect.get_center().y + body * 0.35), str(row[1]), HORIZONTAL_ALIGNMENT_LEFT, (CARD_W - KEY_W - 2.0 * PAD - 12.0) * k, body, INK)
		y += ROW_H * k
