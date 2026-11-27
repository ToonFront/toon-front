class_name ConsentPanel
extends CanvasLayer
# The statistics question, asked once (FeelLayer shows it only while TelemetryService.should_ask()). It does not
# block: the match runs on under it, and it waits for an answer. Yes and No are buttons for the pointer and the
# thumbs, and the keys Y and N while the mouse is held by the game. No answer is no consent: nothing is stored, and
# the question comes back at the next launch. An answer is final here; the pause menu can change it.

signal answered(allowed: bool)

## Statistics are for players aged 16 or older only (Gate L, D-L1; legal/privacy.html says the same)
const QUESTION := "Are you 16 or older? Help improve Toon Front — send anonymous play statistics?"
const DETAIL := "Under 16: press No. No cookies, no names, nothing typed. The game plays the same either way. You can change this in the pause menu."
const WIDTH: float = 460.0
## The panel's top edge: under the banner, the announcer line and a zone's status
const TOP: float = 196.0
const LAYER: int = 6 # above the HUD and the thumbs' layer, under the pause menu

var panel: PanelContainer = null
var yes_button: Button = null
var no_button: Button = null

func _ready() -> void:
	layer = LAYER
	panel = PanelContainer.new()
	panel.name = "Panel"
	panel.custom_minimum_size = Vector2(WIDTH, 0.0)
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.offset_left = -WIDTH * 0.5
	panel.offset_right = WIDTH * 0.5
	panel.offset_top = TOP
	panel.grow_vertical = Control.GROW_DIRECTION_END
	add_child(panel)
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 6)
	panel.add_child(rows)
	var question := Label.new()
	question.text = QUESTION
	question.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	question.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	question.add_theme_font_size_override("font_size", 17)
	rows.add_child(question)
	var detail := Label.new()
	detail.text = DETAIL
	detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	detail.add_theme_font_size_override("font_size", 12)
	detail.modulate = Color(1.0, 1.0, 1.0, 0.75)
	rows.add_child(detail)
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	buttons.add_theme_constant_override("separation", 16)
	rows.add_child(buttons)
	yes_button = Button.new()
	yes_button.name = "Yes"
	yes_button.text = "Yes  [Y]"
	no_button = Button.new()
	no_button.name = "No"
	no_button.text = "No  [N]"
	for button: Button in [yes_button, no_button]:
		button.custom_minimum_size = Vector2(130.0, 34.0)
		button.focus_mode = Control.FOCUS_NONE # the game keeps the keyboard: Space must still jump
		buttons.add_child(button)
	yes_button.pressed.connect(choose.bind(true))
	no_button.pressed.connect(choose.bind(false))

func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	if key.keycode == KEY_Y:
		choose(true)
		get_viewport().set_input_as_handled()
	elif key.keycode == KEY_N:
		choose(false)
		get_viewport().set_input_as_handled()

## The player's answer: told once, then the panel is gone
func choose(allowed: bool) -> void:
	if is_queued_for_deletion():
		return
	answered.emit(allowed)
	queue_free()
