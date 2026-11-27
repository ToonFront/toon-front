class_name TouchControls
extends CanvasLayer
# The thumbs' layer: a floating move stick on the left, look by dragging anywhere on the right, and the buttons.
# It writes a TouchIntent (the player reads it where it reads keyboard and mouse) and sends look drags to
# Player.look_from_touch. It is hidden and does nothing until a finger touches the screen, or `force_on` is set.
# Each control owns the finger that pressed it: move, look and fire work at the same time, and lifting one
# finger never lets go of another control.

const BUTTONS: Array[StringName] = [&"fire", &"aim", &"jump", &"reload", &"bandage", &"blazing", &"swap", &"pause", &"orders", &"crouch", &"tool", &"shout"]
const LABELS := {&"fire": "FIRE", &"aim": "AIM", &"jump": "JUMP", &"reload": "R", &"bandage": "+", &"blazing": "B", &"swap": "1/2", &"pause": "II", &"orders": "ORD", &"crouch": "CR", &"tool": "TOOL", &"shout": "HUZ"}
const FALLBACK_DPI: float = 160.0
## Sizes come from the screen's short side, so a wide, short phone in a browser gets buttons that fit it:
## FIRE is at most this share of the short side across, the other buttons at most this
const FIRE_MAX_SHARE: float = 0.17
const BUTTON_MAX_SHARE: float = 0.12
## FIRE's centre stands this share of the height above the bottom edge: under a resting right thumb, and clear
## of the ammo readout in the corner below it
const FIRE_UP_SHARE: float = 0.275
## The squad orders button's centre stands this share of the height below the top edge, on the left edge: clear
## of the minimap above it and of the squad line and the health block below it
const ORDERS_DOWN_SHARE: float = 0.6
## No control comes nearer the safe area's edge than this (canvas units)
const EDGE_MARGIN: float = 10.0

## Shows the layer without a touch screen (tests, trying the layout on a desktop)
static var force_on: bool = false

var intent: TouchIntent = null
var config: AimAssistConfig = null
var player: Player = null
## The squad order wheel the ORD button opens (SquadCommand sets it offline). null: no such button (online).
var orders: OrderWheel = null
## True while the layer is in use
var active: bool = false
## name -> {centre: Vector2, radius: float}, in canvas units (laid out for the current window)
var controls: Dictionary = {}

var _owner_of: Dictionary = {} # finger index -> StringName of what it holds (&"move", &"look", or a button)
var _stick_origin: Vector2 = Vector2.ZERO
var _stick_now: Vector2 = Vector2.ZERO
var _mm: float = 6.0 # canvas units to a millimetre of glass
var _pad: Control = null
var _last_pos: Dictionary = {} # finger index -> where it was at its last event (canvas units)
var _look_pending: Vector2 = Vector2.ZERO # look drag since the last frame (canvas units)

func _ready() -> void:
	layer = 5
	config = load(AimAssist.CONFIG_PATH) as AimAssistConfig
	if config == null:
		config = AimAssistConfig.new()
	_pad = Control.new()
	_pad.name = "Pad"
	_pad.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pad.draw.connect(_paint)
	add_child(_pad)
	visible = false
	get_viewport().size_changed.connect(_relayout)
	if force_on:
		_activate()

## The match's player: its intent is what this layer fills
func bind_player(unit: Player) -> void:
	player = unit
	intent = unit.touch
	intent.active = active

## Canvas units to a millimetre of glass, for a screen of `dpi` whose canvas is drawn `canvas_scale` times larger
static func canvas_per_mm(dpi: float, canvas_scale: float) -> float:
	return clampf(dpi if dpi > 0.0 else FALLBACK_DPI, 72.0, 700.0) / 25.4 / maxf(0.01, canvas_scale)

## How much larger the HUD and the controls are drawn on a screen this tall (millimetres)
static func ui_scale_for(screen_height_mm: float, tuning: AimAssistConfig) -> float:
	return tuning.small_screen_ui_scale if screen_height_mm < tuning.small_screen_mm else 1.0

## A screen's reported DPI can be trusted for millimetre sizes: not in a browser (it reports 96 times the pixel
## ratio, whatever the glass is) and not outside what real panels have
static func dpi_is_believable(dpi: float, on_web: bool) -> bool:
	return not on_web and dpi >= 110.0 and dpi <= 700.0

## Where every control sits: `safe` is the part of the canvas clear of notches and rounded corners, `mm` is
## canvas units to a millimetre. Pure: the checks lay it out for a desktop window and for phones.
## FIRE sits in the bottom right corner, where the right thumb rests; the other buttons stand on two arcs above and
## to the left of it, all in the lower part of the screen (the kill feed and the score are at the top).
## Sizes: a share of the short side; the millimetre sizes of the tuning file apply only when `mm_known` (the
## DPI is believable), and never past the share.
static func layout(safe: Rect2, mm: float, tuning: AimAssistConfig, mm_known: bool = true) -> Dictionary:
	var short := minf(safe.size.x, safe.size.y)
	var fire_d := short * FIRE_MAX_SHARE * 0.94
	var d := short * BUTTON_MAX_SHARE * 0.94
	if mm_known:
		fire_d = minf(short * FIRE_MAX_SHARE, maxf(tuning.fire_button_mm, AimAssistConfig.MIN_CONTROL_MM) * mm)
		d = minf(short * BUTTON_MAX_SHARE, maxf(tuning.button_mm, AimAssistConfig.MIN_CONTROL_MM) * mm)
	var fire_r := fire_d * 0.5
	var r := d * 0.5
	var gap := maxf(short * 0.02, 6.0)
	var edge := maxf(gap, EDGE_MARGIN)
	var out := {}
	var fire := Vector2(safe.end.x - edge - fire_r - r * 0.5, safe.end.y - safe.size.y * FIRE_UP_SHARE)
	fire.y = minf(fire.y, safe.end.y - edge - fire_r)
	var ring := fire_r + gap + r # the first arc: the buttons used in a fight
	var far_ring := ring + r * 2.0 + gap # the second arc: the ones used now and then
	var on_arc := func(radius: float, degrees: float) -> Vector2: # 180 = straight left of FIRE, 90 = straight above it
		return fire + Vector2(cos(deg_to_rad(degrees)), -sin(deg_to_rad(degrees))) * radius
	out[&"fire"] = {"centre": fire, "radius": fire_r}
	out[&"aim"] = {"centre": on_arc.call(ring, 180.0), "radius": r}
	out[&"reload"] = {"centre": on_arc.call(ring, 135.0), "radius": r}
	out[&"jump"] = {"centre": on_arc.call(ring, 90.0), "radius": r}
	out[&"bandage"] = {"centre": on_arc.call(far_ring, 180.0), "radius": r}
	out[&"blazing"] = {"centre": on_arc.call(far_ring, 150.0), "radius": r}
	out[&"swap"] = {"centre": on_arc.call(far_ring, 120.0), "radius": r}
	# crouch (scripts/moves): a third arc, low, nearest the resting thumb and clear of the ammo readout. CROUCH below and
	# TOOL above the commander's radio card (bottom centre, x 350-930 and y 488-592 at 1280 x 720; commander_voice)
	out[&"crouch"] = {"centre": on_arc.call(far_ring + r * 2.0 + gap, 204.0), "radius": r}
	out[&"tool"] = {"centre": on_arc.call(far_ring + r * 2.0 + gap, 162.0), "radius": r} # button 1, the role's tool (scripts/roles/): a third arc, left of BANDAGE, 42 deg above CROUCH
	out[&"shout"] = {"centre": on_arc.call(far_ring + r * 2.0 + gap, 145.0), "radius": r} # feature charm: the shout, the third arc above TOOL (low enough, clear of the ammo readout and the radio card)
	# squad orders: on the left edge under the left thumb (press, drag to a segment, lift), so the right thumb keeps aiming
	out[&"orders"] = {"centre": Vector2(safe.position.x + edge + r, safe.position.y + safe.size.y * ORDERS_DOWN_SHARE), "radius": r}
	out[&"pause"] = {"centre": Vector2(safe.position.x + edge + r, safe.position.y + edge + r), "radius": r}
	# nothing leaves the safe area, whatever the window's shape
	for key: StringName in out:
		var c: Vector2 = out[key]["centre"]
		var rad: float = out[key]["radius"]
		out[key]["centre"] = Vector2(clampf(c.x, safe.position.x + rad + edge, safe.end.x - rad - edge), clampf(c.y, safe.position.y + rad + edge, safe.end.y - rad - edge))
	return out

## The look response: radians of turn (x yaw to the left, y pitch up) for a drag of `drag_mm` millimetres at
## `speed_mm_per_s`. Slow drags are precise, flicks are fast, and the change between is smooth.
static func look_response(drag_mm: Vector2, speed_mm_per_s: float, tuning: AimAssistConfig) -> Vector2:
	var gain := lerpf(tuning.slow_gain, tuning.fast_gain, smoothstep(tuning.slow_mm_per_s, tuning.fast_mm_per_s, speed_mm_per_s))
	return Vector2(-drag_mm.x, -drag_mm.y * tuning.pitch_ratio) * tuning.look_rad_per_mm * gain

## The move stick: thumb offset from where it landed (millimetres) to the move vector (x right, y back, 0..1)
static func stick_response(offset_mm: Vector2, tuning: AimAssistConfig) -> Vector2:
	var deflection := offset_mm.length() / maxf(0.1, tuning.stick_radius_mm)
	if deflection <= tuning.stick_dead_zone:
		return Vector2.ZERO
	return offset_mm.normalized() * minf(1.0, (deflection - tuning.stick_dead_zone) / (1.0 - tuning.stick_dead_zone))

func _canvas_size() -> Vector2:
	return get_viewport().get_visible_rect().size

func _relayout() -> void:
	var canvas := _canvas_size()
	var window_px := Vector2(get_window().size)
	var canvas_scale := window_px.y / maxf(1.0, canvas.y)
	_mm = canvas_per_mm(float(DisplayServer.screen_get_dpi()), canvas_scale)
	# the display's safe area, from screen pixels to canvas units (the whole canvas where the platform reports none)
	var safe := Rect2(Vector2.ZERO, canvas)
	var reported := Rect2(DisplayServer.get_display_safe_area())
	var screen := Vector2(DisplayServer.screen_get_size())
	if reported.size.x > 0.0 and reported.size.y > 0.0 and screen.x > 0.0 and reported.size.x <= screen.x and reported.size.y <= screen.y:
		var to_canvas := canvas / screen
		safe = Rect2(reported.position * to_canvas, reported.size * to_canvas).intersection(safe)
	controls = layout(safe, _mm, config, dpi_is_believable(float(DisplayServer.screen_get_dpi()), OS.has_feature("web")))
	if orders == null:
		controls.erase(&"orders") # no wheel in this match (online): no button, and no room kept for one
	if _pad:
		_pad.queue_redraw()

func _activate() -> void:
	if active:
		return
	active = true
	visible = true
	if intent:
		intent.active = true
	var dpi := float(DisplayServer.screen_get_dpi())
	var height_mm := float(DisplayServer.screen_get_size().y) / (clampf(dpi if dpi > 0.0 else FALLBACK_DPI, 72.0, 700.0) / 25.4)
	var ui_scale := ui_scale_for(height_mm, config)
	if ui_scale != 1.0 and DisplayServer.screen_get_size().y > 0: # (no screen, no size: a headless run)
		get_window().content_scale_factor = ui_scale # the HUD's text and bars, and these controls, grow together
	if config.touch_render_scale < 1.0:
		get_viewport().scaling_3d_scale = config.touch_render_scale
	_relayout()

func _deactivate() -> void:
	if not active or force_on:
		return
	active = false
	visible = false
	_owner_of.clear()
	_last_pos.clear()
	_look_pending = Vector2.ZERO
	if intent:
		intent.release_all()
		intent.aim_held = false
		intent.crouch = false
		intent.active = false

func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		if not active:
			_activate()
		if event.pressed:
			_press(event.index, event.position)
		else:
			_release(event.index)
	elif event is InputEventScreenDrag and active:
		_drag(event.index, event.position)
	elif event is InputEventMouseButton and event.pressed and event.device != InputEvent.DEVICE_ID_EMULATION:
		_deactivate() # a real mouse is in use again

## Feature kits: per-button label overrides (RoleLayer sets the role's F, E, Q icon text on tool, bandage and blazing)
var label_override: Dictionary = {}
const KIT_ACTIONS := {&"bandage": &"ability_bandage", &"blazing": &"ability_blazing"}
var _covered: Array = []

## Feature kits: the buttons the open score sheet covers. They are not drawn and take no touch while it is open.
func covered() -> Array:
	var out: Array = []
	for sheet in get_tree().get_nodes_in_group(&"score_sheet"):
		if not (sheet as CanvasItem).is_visible_in_tree():
			continue
		var rect: Rect2 = sheet.call(&"sheet_rect")
		for key: StringName in BUTTONS:
			if controls.has(key):
				var c: Vector2 = controls[key]["centre"]
				var nearest := Vector2(clampf(c.x, rect.position.x, rect.end.x), clampf(c.y, rect.position.y, rect.end.y))
				if c.distance_to(nearest) < (controls[key]["radius"] as float) * 1.12:
					out.append(key)
	return out

## Feature kits: sets the label overrides, redrawn when they change
func set_labels(labels: Dictionary) -> void:
	if labels != label_override:
		label_override = labels
		if _pad:
			_pad.queue_redraw()

## Feature kits: the label a button shows now
func label_of(key: StringName) -> String:
	return label_override.get(key, LABELS[key])

func _button_at(at: Vector2) -> StringName:
	for key: StringName in BUTTONS:
		if controls.has(key) and not _covered.has(key) and at.distance_to(controls[key]["centre"]) <= (controls[key]["radius"] as float) * 1.12:
			return key
	return &""

func _press(finger: int, at: Vector2) -> void:
	_last_pos[finger] = at
	if intent == null or _owner_of.has(finger):
		return
	var button := _button_at(at)
	if button == &"" :
		# open glass: the left part starts the move stick, the rest looks
		var role: StringName = &"move" if at.x < _canvas_size().x * config.move_side else &"look"
		if _owner_of.values().has(role):
			return # that thumb's job is taken: a second finger there does nothing
		_owner_of[finger] = role
		if role == &"move":
			_stick_origin = at
			_stick_now = at
	else:
		if _owner_of.values().has(button):
			return
		_owner_of[finger] = button
		match button:
			&"fire":
				intent.fire_held = true
				intent.fire_pressed = true
			&"aim":
				intent.aim_held = not intent.aim_held # a toggle: the thumb is needed for looking
			&"crouch":
				intent.crouch = not intent.crouch # a toggle too
			&"jump":
				intent.jump = true
			&"reload":
				intent.reload = true
			&"bandage", &"blazing":
				if label_override.has(button):
					Input.action_press(KIT_ACTIONS[button]) # feature kits: the role's E or Q; RoleLayer and NetClient read the action
				else:
					intent.set(button, true)
			&"swap":
				intent.swap_weapon = true
			&"tool":
				Input.action_press(&"role_tool") # the role's tool: RoleLayer reads the action (scripts/roles/)
			&"shout":
				Input.action_press(&"shout") # feature charm: Shouts reads the action (scripts/charm/shouts.gd)
			&"orders":
				orders.open()
			&"pause":
				var press := InputEventAction.new()
				press.action = &"pause"
				press.pressed = true
				Input.parse_input_event(press)
	_pad.queue_redraw()

# A drag's step is this finger's own travel since its last event, never the event's `relative` or `velocity`:
# the web export fills those from a slot shared between fingers, so with two thumbs down a small move of one
# arrives as a jump the size of the distance between them.
func _drag(finger: int, at: Vector2) -> void:
	var step: Vector2 = at - (_last_pos.get(finger, at) as Vector2)
	_last_pos[finger] = at
	if intent == null or not _owner_of.has(finger):
		return
	var role: StringName = _owner_of[finger]
	if role == &"move":
		_stick_now = at
		intent.move = stick_response((at - _stick_origin) / _mm, config)
		_pad.queue_redraw()
	elif role == &"look" or role == &"fire":
		_look_pending += step # the fire finger keeps aiming while it holds the trigger: fire and drag with one thumb
	elif role == &"orders" and orders:
		orders.point(step) # the finger's travel from the button picks the wheel's segment

# One look turn a frame from all the drag events of that frame; the speed is the travel over the frame's time
func _process(delta: float) -> void:
	if active:
		var now := covered()
		if now != _covered:
			_covered = now
			_pad.queue_redraw()
	if _look_pending == Vector2.ZERO:
		return
	var drag_mm := _look_pending / _mm
	_look_pending = Vector2.ZERO
	var turn := look_response(drag_mm, drag_mm.length() / maxf(delta, 1.0 / 240.0), config)
	if player and is_instance_valid(player):
		player.look_from_touch(turn.x, turn.y)

func _release(finger: int) -> void:
	if intent == null or not _owner_of.has(finger):
		return
	var role: StringName = _owner_of[finger]
	_owner_of.erase(finger)
	_last_pos.erase(finger)
	if role == &"move":
		intent.move = Vector2.ZERO
	elif role == &"fire":
		intent.fire_held = false
	elif role == &"orders" and orders:
		orders.release()
	elif role == &"tool":
		Input.action_release(&"role_tool")
	elif KIT_ACTIONS.has(role):
		Input.action_release(KIT_ACTIONS[role])
	elif role == &"shout":
		Input.action_release(&"shout")
	_pad.queue_redraw()

## The order wheel came or went: lay the buttons out again
func orders_changed() -> void:
	if active:
		_relayout()

## What a finger holds (&"" for none): the checks ask
func held_by(finger: int) -> StringName:
	return _owner_of.get(finger, &"")

func _paint() -> void:
	if not active:
		return
	var font := ThemeDB.fallback_font
	for key: StringName in BUTTONS:
		if not controls.has(key) or _covered.has(key):
			continue
		var centre: Vector2 = controls[key]["centre"]
		var radius: float = controls[key]["radius"]
		var down: bool = _owner_of.values().has(key) or (intent != null and ((key == &"aim" and intent.aim_held) or (key == &"crouch" and intent.crouch)))
		_pad.draw_circle(centre, radius, Color(1.0, 1.0, 1.0, 0.34 if down else 0.14))
		_pad.draw_arc(centre, radius, 0.0, TAU, 40, Color(1.0, 1.0, 1.0, 0.55), 2.0, true)
		var text: String = label_of(key)
		var size := int(radius * (0.5 if text.length() > 2 else 0.8))
		var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_CENTER, -1, size).x
		_pad.draw_string(font, centre + Vector2(-width * 0.5, size * 0.35), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(1.0, 1.0, 1.0, 0.8))
	if _owner_of.values().has(&"move"):
		var reach := config.stick_radius_mm * _mm
		_pad.draw_arc(_stick_origin, reach, 0.0, TAU, 48, Color(1.0, 1.0, 1.0, 0.4), 2.0, true)
		var knob := _stick_origin + (_stick_now - _stick_origin).limit_length(reach)
		_pad.draw_circle(knob, reach * 0.42, Color(1.0, 1.0, 1.0, 0.3))
