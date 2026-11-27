class_name AccessPanel
extends CanvasLayer
# The accessibility settings, opened from the pause menu's "Accessibility" button. Every row changes the game at once
# and is saved at once (AccessSettings). Built in code, one row per setting; each control has a stable node name
# (the checks find them by it). Rows are 48 px high or more, so a thumb can use them; it scrolls on a small screen.
# While a key row waits for a key, the next key or mouse button (never a finger) becomes that action's binding; a
# binding another action already has is swapped with it, and the line under the keys says so.

signal closed()
## The player changed the colour preset (AccessLayer repaints the units)
signal preset_changed()

const ROW_HEIGHT: float = 48.0
## On a touch screen a row is at least this much glass (48 dp is 7.6 mm), up to TOUCH_ROW_MAX canvas units
const TOUCH_ROW_MM: float = 8.0
const TOUCH_ROW_MAX: float = 96.0
const NAME_WIDTH: float = 230.0
const CAPTURE_SECONDS: float = 6.0
const WAIT_TEXT := "Press a key or button..."

var root_control: Control = null
var key_buttons: Dictionary = {} # action -> its Button
var key_status: Label = null
## The action waiting for a key ("" = none)
var capturing: StringName = &""

var _rows: VBoxContainer = null
var _row_height: float = ROW_HEIGHT
var _capture_left: float = 0.0
var _swatches: Array[ColorRect] = []
var _shake_value: Label = null
var _volume_values: Dictionary = {}

func _ready() -> void:
	layer = 11 # over the pause menu (10)
	var canvas_scale := float(get_window().size.y) / maxf(1.0, get_viewport().get_visible_rect().size.y)
	_row_height = row_height(float(DisplayServer.screen_get_dpi()), canvas_scale, DisplayServer.is_touchscreen_available())
	process_mode = Node.PROCESS_MODE_ALWAYS # the match is paused behind it
	root_control = Control.new()
	root_control.name = "Root"
	root_control.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root_control.visible = false
	add_child(root_control)
	var dim := ColorRect.new()
	dim.color = Color(0.03, 0.05, 0.1, 0.6)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root_control.add_child(dim)
	var panel := PanelContainer.new()
	panel.name = "Panel"
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.offset_left = -330.0
	panel.offset_right = 330.0
	panel.offset_top = 16.0
	panel.offset_bottom = -16.0
	root_control.add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	panel.add_child(column)
	var title := Label.new()
	title.text = "ACCESSIBILITY"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 26)
	column.add_child(title)
	var scroll := ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)
	_rows = VBoxContainer.new()
	_rows.name = "Rows"
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows.add_theme_constant_override("separation", 6)
	scroll.add_child(_rows)
	_build_rows()
	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 12)
	column.add_child(bottom)
	var reset := _button("ResetAll", "Reset all", func() -> void: _reset_all())
	reset.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(reset)
	var back := _button("Back", "Back", close)
	back.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(back)

## A row's height in canvas units: ROW_HEIGHT, and on a touch screen TOUCH_ROW_MM of glass (TouchControls' measure)
static func row_height(dpi: float, canvas_scale: float, touch: bool) -> float:
	if not touch:
		return ROW_HEIGHT
	return clampf(TOUCH_ROW_MM * TouchControls.canvas_per_mm(dpi, canvas_scale), ROW_HEIGHT, TOUCH_ROW_MAX)

func open() -> void:
	_refresh()
	root_control.visible = true
	(root_control.find_child("Back", true, false) as Control).grab_focus()

func close() -> void:
	if not root_control.visible:
		return
	_stop_capture()
	root_control.visible = false
	AccessSettings.save()
	closed.emit()

func is_open() -> bool:
	return root_control.visible

# ---- rows --------------------------------------------------------------------------------

func _build_rows() -> void:
	_heading("Seeing")
	_switch("EnemyCue", "Diamond over enemies", AccessSettings.enemy_cue, _set_flag.bind("enemy_cue"))
	var preset := OptionButton.new()
	preset.name = "ColourPreset"
	for key in AccessSettings.PRESETS:
		preset.add_item(TeamPalette.NAMES[key])
	preset.item_selected.connect(_on_preset)
	_row("Team colours", preset)
	var preview := HBoxContainer.new()
	preview.name = "Preview"
	preview.add_theme_constant_override("separation", 8)
	for team_name in ["Marines", "Smugglers"]:
		var swatch := ColorRect.new()
		swatch.name = team_name
		swatch.custom_minimum_size = Vector2(36.0, 28.0)
		preview.add_child(swatch)
		_swatches.append(swatch)
		var label := Label.new()
		label.text = team_name
		preview.add_child(label)
	_row("Preview", preview)
	_switch("ShowSounds", "Show sounds (enemy gunfire, footsteps)", AccessSettings.show_sounds, _set_flag.bind("show_sounds"))

	_heading("Motion")
	_switch("ReducedMotion", "Reduced motion (no shake, no hit roll)", AccessSettings.reduced_motion, _set_flag.bind("reduced_motion"))
	_shake_value = Label.new()
	_slider("ShakeScale", "Camera shake", 0.0, 1.0, AccessSettings.shake_scale, _shake_value, func(v: float) -> void:
		AccessSettings.set_shake_scale(v)
		_shake_value.text = "%d %%" % roundi(v * 100.0)
		AccessSettings.save())

	_heading("Sound")
	var shouts: GDScript = load("res://scripts/charm/shouts.gd") # feature charm: the shout's switch (loaded, not typed)
	_switch("Shouts", "Shouts (a mate's \"Hip, hip!\" and the crew's chant)", shouts.on, func(v: bool) -> void: shouts.set_on(v))
	for bus in AccessSettings.volume_buses():
		var value := Label.new()
		_volume_values[bus] = value
		_slider("Volume" + bus, bus + " volume", 0.0, 1.0, AccessSettings.bus_volume(bus), value, func(v: float) -> void:
			AccessSettings.set_bus_volume(bus, v)
			(_volume_values[bus] as Label).text = "%d %%" % roundi(v * 100.0)
			AccessSettings.save())

	_heading("Controls")
	for action: StringName in AccessSettings.MODE_KEYS:
		var mode := OptionButton.new()
		mode.name = "Mode_" + str(action)
		mode.add_item("Hold")
		mode.add_item("Toggle")
		mode.item_selected.connect(func(index: int) -> void:
			AccessSettings.set_mode(action, AccessSettings.MODES[index])
			AccessInput.release_all()
			AccessSettings.save())
		_row({&"aim": "Aim", &"scoreboard": "Scoreboard", &"squad_orders": "Order wheel", &"crouch": "Crouch"}[action], mode)
	for action: StringName in AccessInput.REMAPPABLE:
		var button := _button("Key_" + str(action), "", _start_capture.bind(action))
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		key_buttons[action] = button
		_row(AccessInput.REMAPPABLE[action], button)
	key_status = Label.new()
	key_status.name = "KeyStatus"
	key_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_rows.add_child(key_status)
	_rows.add_child(_button("ResetKeys", "Reset keys", func() -> void:
		AccessInput.reset_bindings()
		key_status.text = "Keys are back to the game's own."
		_refresh()))

# A switch row: the AccessSettings flag of that name, saved at once
func _set_flag(on: bool, flag: String) -> void:
	match flag:
		"enemy_cue":
			AccessSettings.enemy_cue = on
		"show_sounds":
			AccessSettings.show_sounds = on
		"reduced_motion":
			AccessSettings.reduced_motion = on
	AccessSettings.save()

func _heading(text: String) -> void:
	var label := Label.new()
	label.text = text.to_upper()
	label.add_theme_font_size_override("font_size", 18)
	label.add_theme_color_override("font_color", Color(0.96, 0.9, 0.75))
	_rows.add_child(label)

func _row(text: String, control: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.custom_minimum_size = Vector2(0.0, _row_height)
	row.add_theme_constant_override("separation", 12)
	var label := Label.new()
	label.text = text
	label.custom_minimum_size = Vector2(NAME_WIDTH, 0.0)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(label)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	control.size_flags_vertical = Control.SIZE_FILL
	row.add_child(control)
	_rows.add_child(row)
	return row

func _switch(node_name: String, text: String, on: bool, changed: Callable) -> CheckButton:
	var check := CheckButton.new()
	check.name = node_name
	check.text = text
	check.button_pressed = on
	check.custom_minimum_size = Vector2(0.0, _row_height)
	check.toggled.connect(changed)
	_rows.add_child(check)
	return check

func _slider(node_name: String, text: String, lo: float, hi: float, value: float, value_label: Label, changed: Callable) -> HSlider:
	var slider := HSlider.new()
	slider.name = node_name
	slider.min_value = lo
	slider.max_value = hi
	slider.step = 0.05
	slider.value = value
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.value_changed.connect(changed)
	var row := _row(text, slider)
	value_label.custom_minimum_size = Vector2(62.0, 0.0)
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	value_label.text = "%d %%" % roundi(value * 100.0)
	row.add_child(value_label)
	return slider

func _button(node_name: String, text: String, pressed: Callable) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = text
	button.custom_minimum_size = Vector2(0.0, _row_height)
	button.pressed.connect(pressed)
	return button

## Shows what the settings are now (on open, after a reset, after a rebind)
func _refresh() -> void:
	(_rows.get_node("EnemyCue") as CheckButton).set_pressed_no_signal(AccessSettings.enemy_cue)
	(_rows.get_node("ShowSounds") as CheckButton).set_pressed_no_signal(AccessSettings.show_sounds)
	(_rows.get_node("Shouts") as CheckButton).set_pressed_no_signal(load("res://scripts/charm/shouts.gd").on) # feature charm
	(_rows.get_node("ReducedMotion") as CheckButton).set_pressed_no_signal(AccessSettings.reduced_motion)
	var preset := _rows.find_child("ColourPreset", true, false) as OptionButton
	preset.select(AccessSettings.PRESETS.find(AccessSettings.colour_preset))
	for i in _swatches.size():
		_swatches[i].color = TeamPalette.color(i)
	var shake := _rows.find_child("ShakeScale", true, false) as HSlider
	shake.set_value_no_signal(AccessSettings.shake_scale)
	_shake_value.text = "%d %%" % roundi(AccessSettings.shake_scale * 100.0)
	for bus: String in _volume_values:
		var slider := _rows.find_child("Volume" + bus, true, false) as HSlider
		slider.set_value_no_signal(AccessSettings.bus_volume(bus))
		(_volume_values[bus] as Label).text = "%d %%" % roundi(AccessSettings.bus_volume(bus) * 100.0)
	for action: StringName in AccessSettings.MODE_KEYS:
		(_rows.find_child("Mode_" + str(action), true, false) as OptionButton).select(AccessSettings.MODES.find(AccessSettings.mode(action)))
	for action: StringName in key_buttons:
		var button := key_buttons[action] as Button
		button.disabled = not AccessInput.can_remap(action)
		button.text = AccessInput.label_of(AccessInput.binding_of(action)) + ("  (the browser's)" if button.disabled else "")

func _on_preset(index: int) -> void:
	AccessSettings.set_colour_preset(AccessSettings.PRESETS[index])
	AccessSettings.save()
	for i in _swatches.size():
		_swatches[i].color = TeamPalette.color(i)
	preset_changed.emit()

func _reset_all() -> void:
	AccessSettings.reset()
	AccessInput.release_all()
	AccessSettings.save()
	key_status.text = ""
	_refresh()
	preset_changed.emit()

# ---- key capture -------------------------------------------------------------------------

func _start_capture(action: StringName) -> void:
	_stop_capture()
	capturing = action
	_capture_left = CAPTURE_SECONDS
	(key_buttons[action] as Button).text = WAIT_TEXT
	key_status.text = "%s: press the new key or mouse button (%d s)." % [AccessInput.REMAPPABLE[action], roundi(CAPTURE_SECONDS)]

func _stop_capture() -> void:
	if capturing != &"" and key_buttons.has(capturing):
		(key_buttons[capturing] as Button).text = AccessInput.label_of(AccessInput.binding_of(capturing))
	capturing = &""

func _process(delta: float) -> void:
	if capturing == &"":
		return
	_capture_left -= delta
	if _capture_left <= 0.0:
		key_status.text = "No key pressed: %s keeps its binding." % AccessInput.REMAPPABLE[capturing]
		_stop_capture()

func _input(event: InputEvent) -> void:
	if not root_control.visible:
		return
	if capturing != &"":
		var takes: bool = (event is InputEventKey and event.pressed and not event.is_echo()) or \
			(event is InputEventMouseButton and event.pressed and event.device != InputEvent.DEVICE_ID_EMULATION)
		if takes:
			get_viewport().set_input_as_handled()
			var action := capturing
			var refused := AccessInput.rebind_refused(action, event)
			if refused != "":
				_stop_capture()
				key_status.text = refused
				return
			var swapped := AccessInput.rebind(action, event)
			_stop_capture()
			var now := AccessInput.label_of(AccessInput.binding_of(action))
			key_status.text = "%s: %s." % [AccessInput.REMAPPABLE[action], now] if swapped == &"" else \
				"%s: %s. That was %s's: %s now uses %s." % [AccessInput.REMAPPABLE[action], now, AccessInput.REMAPPABLE[swapped],
				AccessInput.REMAPPABLE[swapped], AccessInput.label_of(AccessInput.binding_of(swapped))]
			_refresh()
		return
	var pause_key: bool = event.is_action_pressed("pause") or (InputMap.has_action(AccessInput.PAUSE_ALT) and event.is_action_pressed(AccessInput.PAUSE_ALT))
	if pause_key and not event.is_echo():
		get_viewport().set_input_as_handled() # a pause key closes this panel, not the pause menu under it
		close()
