class_name MoveInput
extends RefCounted
# The keys of the moves, added at run time (project.godot stays as it is): the dodge roll, the shoulder swap, crouch.
# AccessInput lists both as remappable and calls ensure_actions() before it applies the player's bindings.

const ROLL := &"roll"
const SHOULDER_SWAP := &"shoulder_swap"
const CROUCH := &"crouch"
## Left Shift: there is no sprint button, and Ctrl is a browser shortcut (Ctrl+W closes the tab)
const ROLL_DEFAULT := KEY_SHIFT
## V: beside C (squad orders), free, and on a Chromebook's keyboard (a trackpad has no middle button)
const SHOULDER_SWAP_DEFAULT := KEY_V
## X: Ctrl closes the browser tab (Ctrl+W) and C is the order wheel; X sits under the left hand beside them, free in
## PLAY.md, and a Chromebook has it. Hold or toggle is the access setting (AccessSettings "crouch_mode").
const CROUCH_DEFAULT := KEY_X

static func ensure_actions() -> void:
	for pair in [[ROLL, ROLL_DEFAULT], [SHOULDER_SWAP, SHOULDER_SWAP_DEFAULT], [CROUCH, CROUCH_DEFAULT]]:
		if InputMap.has_action(pair[0]):
			continue
		InputMap.add_action(pair[0])
		var key := InputEventKey.new()
		key.physical_keycode = pair[1]
		InputMap.action_add_event(pair[0], key)

## The roll was pressed this frame (keys, or the touch layer's roll intent)
static func roll_pressed(touch: TouchIntent) -> bool:
	return (InputMap.has_action(ROLL) and Input.is_action_just_pressed(ROLL)) or (touch.active and touch.take(&"roll"))

## Crouch is on (the key held, or latched in toggle mode; or the touch layer's crouch toggle)
static func crouch_held(touch: TouchIntent) -> bool:
	return (InputMap.has_action(CROUCH) and AccessInput.held(CROUCH)) or (touch != null and touch.active and touch.crouch)
