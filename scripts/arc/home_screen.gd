class_name HomeScreen
extends Control
# Home: where the results step goes when nobody taps Stay (audit S8; the UK Children's Code, standard 13: a game
# must not start the next match by itself). The finished match stays paused behind it; Play is the only way on.
# A placeholder for the front door of milestone M3: the game's name, the next map and one button.

signal play_pressed()

const TITLE: String = "TOON FRONT"
const PLAY_TEXT: String = "Play"

var title_label: Label = null
var map_label: Label = null
var play_button: Button = null

## Adds a hidden Home over the match scene (`main`)
static func attach(main: Node) -> HomeScreen:
	var home := HomeScreen.new()
	home.name = "HomeScreen"
	main.add_child(home)
	return home

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS # the match is paused behind Home
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	visible = false
	var back := ColorRect.new()
	back.color = Color(0.04, 0.06, 0.1, 0.95)
	back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(back)
	var rows := VBoxContainer.new()
	rows.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	rows.grow_horizontal = Control.GROW_DIRECTION_BOTH
	rows.grow_vertical = Control.GROW_DIRECTION_BOTH
	rows.add_theme_constant_override("separation", 18)
	add_child(rows)
	title_label = Label.new()
	title_label.text = TITLE
	title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_label.add_theme_font_size_override("font_size", 40)
	rows.add_child(title_label)
	map_label = Label.new()
	map_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rows.add_child(map_label)
	play_button = Button.new()
	play_button.name = "PlayButton"
	play_button.text = PLAY_TEXT
	play_button.custom_minimum_size = Vector2(220.0, 44.0)
	play_button.pressed.connect(func() -> void: play_pressed.emit())
	rows.add_child(play_button)

## Shows Home: `next_map` is the map Play starts
func open(next_map: String) -> void:
	map_label.text = "Next map: %s" % next_map
	visible = true
	play_button.grab_focus()
