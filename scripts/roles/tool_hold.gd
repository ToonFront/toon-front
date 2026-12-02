class_name ToolHold
extends RefCounted
# Play-test 2 (b), the design owner: "if the sandbags are not on cooldown irregardless of whether the ability is selected you walk
# around with a box in front of you at all times". The tools that set something down (the Sapper's sandbags, the Cook's
# pot) are now selected by holding button 1: while it is held the ghost wall or the pot's ring shows where it lands
# (ToolMark), the release sets it down (a tap still places), and a press of the trigger or of aim while it is held
# cancels (nothing placed, the preview gone). The other tools fire on the press, as before: their marker shows only
# on a target (a ledge in reach, an enemy in the glass), which is not the fault.
# The player's own input only: offline RoleLayer uses the tool on the tick tick() says, online NetClient sets the
# command's TOOL bit on that same tick, and the server's rule is unchanged. tick() is asked by both in one physics
# frame, so it decides once a frame and gives the same answer to the second caller.

const ROLES: Array[StringName] = [&"sapper", &"cook"]

## Button 1 is down on a placement tool and was not cancelled: its preview shows
static var held: bool = false
static var _frame: int = -1
static var _fires: bool = false

## The role sets its tool down on the release of button 1
static func applies(state: RoleState) -> bool:
	return state != null and state.role != null and ROLES.has(state.role.id)

## True on the physics tick the player's tool is used: the press for most tools, the release for a placement tool
static func tick(state: RoleState, focus: bool) -> bool:
	var now := Engine.get_physics_frames()
	if now == _frame:
		return _fires
	_frame = now
	_fires = false
	var pressed := Input.is_action_just_pressed(RoleLayer.ACTION) and focus
	if not applies(state) or state.unit == null or state.unit.health_component.is_dead:
		held = false
		_fires = pressed
		return _fires
	if pressed:
		held = true
	if held and (Input.is_action_just_pressed(&"shoot") or Input.is_action_just_pressed(&"aim")):
		held = false # cancelled
	if held and not Input.is_action_pressed(RoleLayer.ACTION):
		held = false
		_fires = focus
	return _fires

## Cancels a held placement (death, a role change, a test)
static func clear() -> void:
	held = false
