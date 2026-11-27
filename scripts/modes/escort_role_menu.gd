class_name EscortRoleMenu
extends Node
# Escort's role change in the camp (design note 5, 2026-11-23; the genre's class menu in the spawn room). In the setup,
# while the player stands in its camp, the input action `role_menu` (B by default: the loadout key of the genre, a key
# no other action uses; rebindable in the accessibility panel) opens the death screen's role row (RoleRow), and the same
# action closes it. A / D (the player's own move_left / move_right) or a tap on a card picks, as on the death screen;
# EscortMode._respec_in_camp makes the pick the held role at once (online the pick packet asks the server). While the
# row is open the player stands: the move keys pick, they do not walk (released before NetClient and the player read
# them). The keys 1 / 2 stay the weapons. On a touch screen a ROLE button shows only in the camp during the setup. The
# row closes by itself when the player leaves the camp, falls, or the setup ends.

const ACTION := &"role_menu"
const MOVES: Array[StringName] = [&"move_left", &"move_right", &"move_forward", &"move_backward"]
const BUTTON_NAME := "EscortRoleButton"
const BUTTON_SIZE := Vector2(132.0, 60.0)
## Below the escort clock's two lines (TopBanner)
const BUTTON_TOP: float = 140.0

var mode: EscortMode = null
var hud: HUD = null
## The row is held open by this menu
var open: bool = false
## The touch button (null with no HUD)
var button: PanelContainer = null

static func create(escort: EscortMode, on_hud: HUD) -> EscortRoleMenu:
	var menu := EscortRoleMenu.new()
	menu.name = "RoleMenu"
	menu.mode = escort
	menu.hud = on_hud
	return menu

func _ready() -> void:
	process_physics_priority = -1010 # before NetClient (-1000) and the units: an open row holds the move keys
	if hud:
		_make_button()

## The player the role row is for (RoleRow.bind: the local player, online too)
func player() -> Player:
	var row := role_row()
	return row.player if row and is_instance_valid(row.player) else null

func role_row() -> RoleRow:
	return hud.get_node_or_null("RoleRow") as RoleRow if hud else null

## The row may be open: the setup of a running match, the player up and in its camp
func allowed() -> bool:
	var p := player()
	return p != null and mode != null and mode.phase == EscortMode.PHASE_SETUP and not mode.gm.is_game_over \
		and not p.health_component.is_dead and Roles.state(p) != null and mode.in_zone(p)

func set_open(on: bool) -> void:
	open = on and allowed()
	var row := role_row()
	if row:
		row.held_open = open

func toggle() -> void:
	set_open(not open)

func _unhandled_input(event: InputEvent) -> void:
	if event.is_echo() or not event.is_action_pressed(ACTION):
		return
	if open or allowed():
		toggle()
		get_viewport().set_input_as_handled()

func _physics_process(_delta: float) -> void:
	if open and not allowed():
		set_open(false)
	if open:
		for action in MOVES:
			Input.action_release(action)
		var p := player()
		if p and p.touch:
			p.touch.move = Vector2.ZERO
	if button:
		var p := player()
		button.visible = p != null and p.touch != null and p.touch.active and allowed()

# ---- the touch button ------------------------------------------------------------------------------------

func _make_button() -> void:
	button = PanelContainer.new()
	button.name = BUTTON_NAME
	button.set_anchors_preset(Control.PRESET_CENTER_TOP)
	button.offset_left = -BUTTON_SIZE.x * 0.5
	button.offset_right = BUTTON_SIZE.x * 0.5
	button.offset_top = BUTTON_TOP
	button.offset_bottom = BUTTON_TOP + BUTTON_SIZE.y
	button.custom_minimum_size = BUTTON_SIZE
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	var style := StyleBoxFlat.new()
	style.bg_color = Minimap.FRAME_COLOR
	style.border_color = Minimap.ORDER_COLOR
	style.set_border_width_all(2)
	style.set_corner_radius_all(8)
	button.add_theme_stylebox_override("panel", style)
	var label := Label.new()
	label.text = "ROLE"
	label.add_theme_font_size_override("font_size", 22)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.add_child(label)
	button.gui_input.connect(_on_button_input)
	button.visible = false
	hud.add_child(button)

## A finger on the button (the engine's mouse copy of that finger is skipped: one tap, one toggle)
func _on_button_input(event: InputEvent) -> void:
	var touch := event as InputEventScreenTouch
	var click := event as InputEventMouseButton
	if (touch and touch.pressed) or (click and click.pressed and click.button_index == MOUSE_BUTTON_LEFT and click.device != InputEvent.DEVICE_ID_EMULATION):
		toggle()
		button.accept_event()
