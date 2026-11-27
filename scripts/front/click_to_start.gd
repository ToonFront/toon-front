class_name ClickToStart
extends CanvasLayer
# "Click to start" after the loading screen on the web (feature webload, 2026-11-24). A browser locks the pointer only
# within about 5 s of a click; the PLAY click is older than that once the packs are in, so the player's capture request
# (player.gd _ready) is refused and the match would start with a free cursor and no hint. The loading screen opens this
# layer as it hands over to the match: when the cursor is still free a moment later, it shows over the match, and the
# first click captures the mouse (which starts the player's look and fire) and closes it. The match never waits for
# it: the scene changes as before and the clock runs. Off on desktop and on touch screens (no pointer to lock there,
# the test player.gd uses), and gone once the cursor is captured, the click is made, or the match scene is left.

## How long the capture request may take before the layer shows (a granted lock arrives a frame or two later)
const GRACE_SECONDS: float = 0.4
## Below the pause menu (layer 10); hidden while the game is paused
const LAYER: int = 9

## Test seams: -1 = ask the platform; 0 = no; 1 = yes
static var web_override: int = -1
static var touch_override: int = -1
## Test seam for the capture: -1 = Input's mouse mode; 0 = refused, 1 = captured (a click sets 1 in place of the lock)
static var captured_override: int = -1

var panel: Control
var _wait := 0.0
var _scene_id := 0

## Web with a mouse: where a refused capture needs a click
static func wanted() -> bool:
	var web := web_override == 1 if web_override >= 0 else OS.has_feature("web")
	var touch := touch_override == 1 if touch_override >= 0 else DisplayServer.is_touchscreen_available()
	return web and not touch

## Puts the layer under the tree root, where it outlives the change from the loading screen to the match (null when
## not wanted)
static func open() -> ClickToStart:
	if not wanted():
		return null
	var node := ClickToStart.new()
	node.name = "ClickToStart"
	(Engine.get_main_loop() as SceneTree).root.add_child(node)
	return node

func _ready() -> void:
	layer = LAYER
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	panel = ColorRect.new()
	(panel as ColorRect).color = Color(0.05, 0.11, 0.17, 0.55) # the loading screen's colour, the match showing through
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(panel)
	var label := Label.new()
	label.text = "CLICK TO START"
	label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 56)
	panel.add_child(label)

func _process(delta: float) -> void:
	if _captured():
		queue_free()
		return
	var scene := get_tree().current_scene
	if scene != null and not (scene is LoadingScreen):
		if _scene_id == 0:
			_scene_id = scene.get_instance_id()
		elif scene.get_instance_id() != _scene_id: # the match ended or was left before a click
			queue_free()
			return
	_wait += delta
	visible = _wait >= GRACE_SECONDS and not get_tree().paused

func _input(event: InputEvent) -> void:
	if visible and event is InputEventMouseButton and event.pressed:
		get_viewport().set_input_as_handled() # the click starts the match input; it fires nothing
		if captured_override >= 0:
			captured_override = 1
		else:
			Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
		queue_free()

func _captured() -> bool:
	if captured_override >= 0:
		return captured_override == 1
	return Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED
