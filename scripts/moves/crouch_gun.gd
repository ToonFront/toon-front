class_name CrouchGun
extends RefCounted
# Lane coverline C-13 (2026-12-03): a crouched body shoots from a lower point. Before this the round's start
# (ShotLine.gun_point) read the weapon mount only, 1.31 m over the feet in every stance, while the crouch lowered the
# camera 0.5 m, the hit boxes 0.8 m and the drawn gun about 0.69 m: a crouched body behind a 1.1 m wall (low_wall,
# the Sapper's sandbags) shot over it although its eye (0.95 m) and its drawn gun were under the top. Now the gun point
# goes down with the crouch, so to shoot over cover you stand up, and the blocked mark (scripts/blocked_mark.gd, the
# same ray 2) shows when a crouched round would meet the wall.
#
# DROP_M is MEASURED, not guessed: the drawn gun (WeaponHold._follow_chest moves WeaponHolder/Carry by the chest bone's
# travel under CrouchPose) sinks 0.686-0.694 m at full crouch, pitch 0, on the player's and every bot's skin
# (.runs/c13/probe1.log). tests/suites/crouch_gun.gd measures it again on every run and fails when the drawn drop and
# this constant part by more than 3 cm. A constant, not the drawn node: the server draws nothing (the lean server),
# and the rule must read the same on the server, the client's prediction and offline. It reads Crouch.amount_of
# (Moves.crouch_ticks, the shared move state that is predicted, saved and restored): no new wire bit.
#
# Bots (main's (b)): a Lookout crouches to steady its rifle in a fight (BotCrouch). With a lower gun it would fire
# into its own low wall, so it crouches there only while the crouched gun's line to the target is clear
# (line_clear); otherwise it fights standing.
#
# Flag: TF_CROUCH_GUN=0 or the user arg crouch_gun=0 (a gh_batch line carries no env) is the old rule (gun 1.31 m in
# every stance, the bot crouches as before). crouch_gun_bot=0 keeps the lower gun but the old bot rule (measure only).

## How far the gun point sinks at full crouch (the drawn gun's measured drop, see above)
const DROP_M: float = 0.69
## Where a bot aims on a target (its chest), as the line test's end point
const TARGET_CHEST: float = 1.0

static var enabled := OS.get_environment("TF_CROUCH_GUN") != "0" and not OS.get_cmdline_user_args().has("crouch_gun=0")
static var bot_rule := not OS.get_cmdline_user_args().has("crouch_gun_bot=0")

## How far `unit`'s gun point is below its standing one now (0 standing or with the flag off)
static func drop(unit: BaseCharacter) -> float:
	return DROP_M * Crouch.amount_of(unit) if enabled else 0.0

## Whether a round from `unit`'s fully crouched gun point would reach `target`'s chest (layer 1 only, as ray 2).
## True with the flag or the bot rule off: the old bot crouch.
static func line_clear(unit: BaseCharacter, target: BaseCharacter) -> bool:
	if not enabled or not bot_rule:
		return true
	var gun := ShotLine.gun_point(unit) + Vector3.DOWN * (DROP_M - drop(unit))
	var to := target.global_position + Vector3(0.0, minf(target.aim_height, TARGET_CHEST), 0.0)
	var query := PhysicsRayQueryParameters3D.create(gun, to, ShotLine.ENV_MASK)
	return unit.get_world_3d().direct_space_state.intersect_ray(query).is_empty()
