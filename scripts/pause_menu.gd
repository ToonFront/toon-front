class_name PauseMenu
extends CanvasLayer
# Esc opens it: the match freezes, the cursor comes back, and the player can change mouse sensitivity, volume
# and enemy difficulty, restart, or quit. Settings apply as the sliders move and are saved when the menu closes; the
# enemy difficulty applies from the next match.

const SFX_CLICK: AudioStream = preload("res://assets/audio/ui_click.wav")
const DIFFICULTY_ORDER: Array[String] = ["easy", "normal", "hard"]

var is_open: bool = false
var _match: GameManager = null
var _click := AudioStreamPlayer.new()

@onready var root_control: Control = $Root
@onready var resume_button: Button = $Root/Panel/Rows/ResumeButton
@onready var sensitivity_slider: HSlider = $Root/Panel/Rows/Sensitivity/Slider
@onready var sensitivity_value: Label = $Root/Panel/Rows/Sensitivity/Value
@onready var volume_slider: HSlider = $Root/Panel/Rows/Volume/Slider
@onready var volume_value: Label = $Root/Panel/Rows/Volume/Value
@onready var difficulty_option: OptionButton = $Root/Panel/Rows/Difficulty/Option
@onready var restart_button: Button = $Root/Panel/Rows/RestartButton
@onready var quit_button: Button = $Root/Panel/Rows/QuitButton

func _ready() -> void:
	# The match freezes behind this menu (tree paused); the menu itself must keep running
	process_mode = Node.PROCESS_MODE_ALWAYS
	root_control.visible = false
	_click.stream = SFX_CLICK
	_click.bus = &"UI"
	_click.volume_db = -8.0
	add_child(_click)
	sensitivity_slider.min_value = GameSettings.SENSITIVITY_RANGE.x
	sensitivity_slider.max_value = GameSettings.SENSITIVITY_RANGE.y
	sensitivity_slider.step = 0.05
	volume_slider.min_value = 0.0
	volume_slider.max_value = 1.0
	volume_slider.step = 0.05
	difficulty_option.clear()
	for key in DIFFICULTY_ORDER:
		difficulty_option.add_item(key.capitalize())
	resume_button.pressed.connect(close)
	restart_button.pressed.connect(_on_restart_pressed)
	quit_button.pressed.connect(_on_quit_pressed)
	sensitivity_slider.value_changed.connect(_on_sensitivity_changed)
	volume_slider.value_changed.connect(_on_volume_changed)
	difficulty_option.item_selected.connect(_on_difficulty_selected)
	difficulty_option.tooltip_text = "From the next match: a match keeps the bot tier it started with"
	for button: BaseButton in [resume_button, restart_button, quit_button, difficulty_option]:
		button.pressed.connect(_click.play)

func bind_match(game_manager: GameManager) -> void:
	_match = game_manager

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		toggle()
		get_viewport().set_input_as_handled()

func toggle() -> void:
	if is_open:
		close()
	else:
		open()

func open() -> void:
	# The game-over screen owns the pause once the match is decided
	if is_open or (_match and _match.is_game_over):
		return
	is_open = true
	sensitivity_slider.set_value_no_signal(GameSettings.sensitivity_scale)
	volume_slider.set_value_no_signal(GameSettings.master_volume)
	difficulty_option.select(DIFFICULTY_ORDER.find(GameSettings.difficulty))
	_show_values()
	root_control.visible = true
	get_tree().paused = true
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	resume_button.grab_focus()

func close() -> void:
	if not is_open:
		return
	is_open = false
	root_control.visible = false
	GameSettings.save()
	get_tree().paused = false
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)

func _show_values() -> void:
	sensitivity_value.text = "%.2fx" % GameSettings.sensitivity_scale
	volume_value.text = "%d %%" % roundi(GameSettings.master_volume * 100.0)

func _on_sensitivity_changed(value: float) -> void:
	GameSettings.set_sensitivity(value)
	_show_values()

func _on_volume_changed(value: float) -> void:
	GameSettings.set_master_volume(value)
	_show_values()

# B15 (GAME_DESIGN 9.1): the bot tier never changes inside a match. The choice is saved and the next match (Restart)
# plays at it; this one keeps the tier it started with.
func _on_difficulty_selected(index: int) -> void:
	GameSettings.set_difficulty(DIFFICULTY_ORDER[index])

func _on_restart_pressed() -> void:
	close()
	get_tree().reload_current_scene()

func _on_quit_pressed() -> void:
	GameSettings.save()
	get_tree().quit()

# A node made in a member's initializer joins the tree in _ready; when this node is freed without ever entering the tree
# (a Main the web build's guard drops, scripts/front/match_loader.gd), it goes with this one instead of leaking
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for held: Variant in [_click]:
			if is_instance_valid(held) and (held as Node).get_parent() == null:
				(held as Node).free()
