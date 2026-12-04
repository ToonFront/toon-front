class_name AccessInput
extends Node
# Hold or toggle for the held actions, and the player's own key bindings.
# Toggle: AccessLayer keeps one of these nodes in the match; every press of a toggled action flips it on or off, and
# held() answers for it, so the code that reads an action asks AccessInput.held(&"aim") in place of
# Input.is_action_pressed("aim") and works in both modes. The latch drops when the player falls or the match restarts.
# Bindings: one event per action, stored as text ("key:<physical keycode>", "mouse:<button>") in AccessSettings.
# A new binding that another action already uses is a conflict: the other action gets the old binding (a swap), so
# no action is ever left without one.
# The pause menu has two keys: "pause" (Esc) and "pause_alt" (P), both bindable on a desktop. In a browser Esc
# belongs to the browser (it ends pointer lock and fullscreen, and the page never sees it): there "pause" stays Esc,
# losing the pointer lock pauses the match (AccessLayer), and "pause_alt" is the pause key the player can move.

## The actions a player can bind, in the order the panel lists them, with the names it shows
const REMAPPABLE := {
	&"move_forward": "Move forward", &"move_backward": "Move back", &"move_left": "Move left", &"move_right": "Move right",
	&"jump": "Jump", &"shoot": "Shoot", &"aim": "Aim down sights", &"reload": "Reload", &"weapon_1": "Weapon 1",
	&"weapon_2": "Weapon 2", &"ability_bandage": "Field Bandage", &"ability_blazing": "Blazing Barrel",
	&"roll": "Dodge roll", &"shoulder_swap": "Swap shoulder", &"crouch": "Crouch",
	&"role_menu": "Role menu (in camp, setup)", # feature escort: scripts/modes/escort_role_menu.gd
	&"role_tool": "Role tool", &"melee": "Knife (the Corsair)",
	&"shout": "Shout", # feature charm: the shout (scripts/charm/shouts.gd)
	&"squad_orders": "Squad orders", &"scoreboard": "Scoreboard", &"pause": "Pause menu", &"pause_alt": "Pause menu (second key)",
}
## The second pause key: added at run time (project.godot stays as it is), P by default
const PAUSE_ALT := &"pause_alt"
const PAUSE_ALT_DEFAULT := KEY_P
const MOUSE_NAMES := {MOUSE_BUTTON_LEFT: "Left mouse", MOUSE_BUTTON_RIGHT: "Right mouse", MOUSE_BUTTON_MIDDLE: "Middle mouse",
	MOUSE_BUTTON_WHEEL_UP: "Wheel up", MOUSE_BUTTON_WHEEL_DOWN: "Wheel down", MOUSE_BUTTON_XBUTTON1: "Mouse 4", MOUSE_BUTTON_XBUTTON2: "Mouse 5"}

## Play by the browser's rules (Esc is not the game's) off the web too: the checks set it
static var force_web: bool = false
## action -> true while a toggled action is on
static var _latched: Dictionary = {}
# The project's own bindings, read before the first change, so a reset brings them back exactly
static var _project: Dictionary = {}

## Whether an action is held now: the key or button in "hold" mode, the latch in "toggle" mode
static func held(action: StringName) -> bool:
	if AccessSettings.is_toggle(action):
		return bool(_latched.get(action, false))
	return Input.is_action_pressed(action)

## Every toggle off (the player fell, the match restarted)
static func release_all() -> void:
	_latched.clear()

func _input(event: InputEvent) -> void:
	if event.is_echo():
		return
	for action: StringName in AccessSettings.MODE_KEYS:
		if AccessSettings.is_toggle(action) and InputMap.has_action(action) and event.is_action_pressed(action):
			_latched[action] = not bool(_latched.get(action, false))

# ---- bindings ----------------------------------------------------------------------------

static func on_web() -> bool:
	return force_web or OS.has_feature("web")

## Whether the player may move this action to another key: all of REMAPPABLE, but Esc's pause in a browser
static func can_remap(action: StringName) -> bool:
	return REMAPPABLE.has(action) and not (action == &"pause" and on_web())

## The actions this module adds itself (the second pause key)
static func ensure_actions() -> void:
	MoveInput.ensure_actions() # the roll and the shoulder swap (scripts/moves)
	load("res://scripts/roles/kit/knife.gd").ensure_action() # lane deadeye: the Corsair's knife, T
	load("res://scripts/charm/shouts.gd").ensure_action() # feature charm: the shout, H (loaded, not typed: no cycle into the match classes)
	if InputMap.has_action(PAUSE_ALT):
		return
	InputMap.add_action(PAUSE_ALT)
	var key := InputEventKey.new()
	key.physical_keycode = PAUSE_ALT_DEFAULT
	InputMap.action_add_event(PAUSE_ALT, key)

## The event an action is bound to now (its first)
static func binding_of(action: StringName) -> InputEvent:
	var events := InputMap.action_get_events(action)
	return events[0] if not events.is_empty() else null

## The other bindable action this event already triggers ("" = none)
static func conflict(action: StringName, event: InputEvent) -> StringName:
	for other: StringName in REMAPPABLE:
		if other != action and InputMap.has_action(other) and InputMap.event_is_action(event, other, true):
			return other
	return &""

## Binds `action` to `event`. A conflict is solved by a swap: the other action gets this action's old binding.
## Returns the action it swapped with ("" = none). Saved at once. Refused (returns "", nothing changes) for an action
## that cannot move, and for a key whose action cannot move (Esc in a browser): check rebind_refused() first.
static func rebind(action: StringName, event: InputEvent) -> StringName:
	var text := text_of(event)
	if text == "" or rebind_refused(action, event):
		return &""
	var other := conflict(action, event)
	var old := binding_of(action)
	AccessSettings.bindings[action] = text
	if other != &"" and old != null:
		AccessSettings.bindings[other] = text_of(old)
	apply_bindings(AccessSettings.bindings)
	AccessSettings.save()
	return other

## Why `event` cannot become `action`'s binding ("" = it can)
static func rebind_refused(action: StringName, event: InputEvent) -> String:
	if not can_remap(action):
		return "%s stays on %s in a browser." % [REMAPPABLE.get(action, str(action)), label_of(binding_of(action))]
	var other := conflict(action, event)
	if other != &"" and not can_remap(other):
		return "%s belongs to the browser here; pick another key." % label_of(event)
	return ""

## Every binding back to the project's (saved at once)
static func reset_bindings() -> void:
	AccessSettings.bindings.clear()
	apply_bindings(AccessSettings.bindings)
	AccessSettings.save()

## Puts the bindings into the InputMap: a changed action gets its one event, every other action the project's own
static func apply_bindings(changed: Dictionary) -> void:
	ensure_actions()
	for action: StringName in REMAPPABLE:
		if not InputMap.has_action(action):
			continue
		if not _project.has(action):
			_project[action] = InputMap.action_get_events(action).duplicate()
		InputMap.action_erase_events(action)
		var event := event_from_text(str(changed[action])) if changed.has(action) and can_remap(action) else null
		if event:
			InputMap.action_add_event(action, event)
		else:
			for original: InputEvent in _project[action]:
				InputMap.action_add_event(action, original)

## "key:<physical keycode>" or "mouse:<button>"; "" for an event that cannot be a binding
static func text_of(event: InputEvent) -> String:
	if event is InputEventKey:
		var key := event as InputEventKey
		var code := key.physical_keycode if key.physical_keycode != KEY_NONE else key.keycode
		return "key:%d" % code if code != KEY_NONE else ""
	if event is InputEventMouseButton:
		return "mouse:%d" % (event as InputEventMouseButton).button_index
	return ""

static func event_from_text(text: String) -> InputEvent:
	var parts := text.split(":")
	if parts.size() != 2 or not parts[1].is_valid_int() or parts[1].to_int() <= 0:
		return null
	if parts[0] == "key":
		var key := InputEventKey.new()
		key.physical_keycode = parts[1].to_int() as Key
		return key
	if parts[0] == "mouse":
		var button := InputEventMouseButton.new()
		button.button_index = parts[1].to_int() as MouseButton
		return button
	return null

## What the panel shows for a binding: "R", "Space", "Right mouse"
static func label_of(event: InputEvent) -> String:
	if event is InputEventKey:
		var key := event as InputEventKey
		return OS.get_keycode_string(key.physical_keycode if key.physical_keycode != KEY_NONE else key.keycode)
	if event is InputEventMouseButton:
		var index := (event as InputEventMouseButton).button_index
		return MOUSE_NAMES.get(index, "Mouse %d" % index)
	return "-"
