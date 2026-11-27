class_name LoadingScreen
extends Control
# The loading screen before a match on the web (feature webload, 2026-11-23): the map's name, a bar that fills with the
# bytes of the packs the match still lacks (scripts/front/match_loader.gd), and one tip line that turns over. The match
# starts only once every pack it needs is mounted; a pack already here makes it start at once. A failed download shows
# a plain message and RETRY, never a hang. Built in code in the door's colours; outside the web it is never shown.

## How long each tip stays
const TIP_SECONDS: float = 4.0
## In the house tone (GAME_DESIGN 4): at most 72 characters, no player names
const TIPS: Array[String] = [
	"Hold more flags than they do and their tickets drain away.",
	"A beaten toon is only sent packing. The hat stays behind.",
	"Parcels? What parcels?",
	"Halt in the name of the Harbour Board!",
	"Marines confiscate tea as evidence. Then they drink the evidence.",
	"The Tax is the only villain here. Everyone else just wants tea.",
	"Gull. Gull. Enemy. Gull.",
]

## Test seam, as on the door: how the match scene is opened
var scene_changer: Callable = Callable()
var map_label: Label
var bar: ProgressBar
var bytes_label: Label
var tip_label: Label
var message_label: Label
var retry_button: Button
var loader: MatchLoader
var _tip := 0
var _tip_time := 0.0
var _started := false

func _ready() -> void:
	if not scene_changer.is_valid():
		scene_changer = _change_scene
	_build()
	var def := MatchLoader.match_map()
	map_label.text = def.display_name if def else ""
	_tip = int(Time.get_unix_time_from_system()) % TIPS.size()
	tip_label.text = TIPS[_tip]
	loader = MatchLoader.new()
	loader.name = "MatchLoader"
	add_child(loader)
	loader.progressed.connect(_on_progress)
	loader.finished.connect(_on_finished)
	loader.failed.connect(_on_failed)
	loader.start(def.id if def else &"")

func _process(delta: float) -> void:
	_tip_time += delta
	if _tip_time >= TIP_SECONDS:
		_tip_time = 0.0
		_tip = (_tip + 1) % TIPS.size()
		tip_label.text = TIPS[_tip]

func _on_progress(done: int, total: int) -> void:
	bar.max_value = maxf(1.0, float(total))
	bar.value = float(done) if total > 0 else bar.max_value
	bytes_label.text = "%.1f of %.1f MB" % [done / 1e6, total / 1e6] if total > 0 else ""

func _on_finished() -> void:
	if _started:
		return
	_started = true
	MatchLoader.start_background() # the voices: after the match starts, never on this screen
	ClickToStart.open() # the PLAY click is too old to lock the pointer now: a click on the match does it (web, mouse)
	scene_changer.call_deferred(FrontConfig.MAIN_SCENE)

func _on_failed(message: String) -> void:
	message_label.text = message
	message_label.visible = true
	retry_button.visible = true

func _retry() -> void:
	message_label.visible = false
	retry_button.visible = false
	loader.retry()

func _change_scene(path: String) -> void:
	get_tree().change_scene_to_file(path)

func _build() -> void:
	var back := ColorRect.new()
	back.color = Color(0.05, 0.11, 0.17)
	back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(back)
	var rows := VBoxContainer.new()
	rows.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	rows.custom_minimum_size = Vector2(560.0, 0.0)
	rows.position = Vector2(-280.0, -120.0)
	rows.add_theme_constant_override("separation", 18)
	add_child(rows)
	map_label = Label.new()
	map_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	map_label.add_theme_font_size_override("font_size", 48)
	rows.add_child(map_label)
	bar = ProgressBar.new()
	bar.custom_minimum_size = Vector2(560.0, 28.0)
	bar.show_percentage = false
	bar.max_value = 1.0
	rows.add_child(bar)
	bytes_label = Label.new()
	bytes_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	bytes_label.modulate = Color(1.0, 1.0, 1.0, 0.6)
	rows.add_child(bytes_label)
	tip_label = Label.new()
	tip_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tip_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tip_label.add_theme_font_size_override("font_size", 22)
	rows.add_child(tip_label)
	message_label = Label.new()
	message_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	message_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	message_label.visible = false
	rows.add_child(message_label)
	retry_button = Button.new()
	retry_button.name = "RetryButton"
	retry_button.text = "RETRY"
	retry_button.custom_minimum_size = Vector2(560.0, 64.0)
	retry_button.add_theme_font_size_override("font_size", 32)
	retry_button.visible = false
	retry_button.pressed.connect(_retry)
	rows.add_child(retry_button)
