class_name BotCrouch
extends RefCounted
# When a bot crouches (feature botwire step 6; feature moves built the crouch: Moves.step's `crouch`, BaseCharacter.crouching).
# BotBrain moves its body through move() (one line). Two cases, nothing more:
#   Lookout  fights with its rifle (a weapon that steadies when crouched) from inside its home band, where keep_range
#            holds its spot: down, aiming and reloading (RoleCombat.LOOKOUT_CROUCH_STEADY halves the cone)
#   any bot  reloads in a fight or behind cover, and a low wall between it and the threat hides its crouched chest
# A bot that wants neither stands, and once it stands it moves by step_movement as before (Moves.step also mantles:
# a standing bot's routes stay what they were).

## The decision is looked at this often (seconds; the wall test casts a ray)
const THINK_SECONDS: float = 0.25
## The top of a crouched torso above the feet (the standing torso top, about 1.35 m, less Crouch.DROP_M 0.8)
const CROUCHED_CHEST_TOP: float = 0.55
## The threat's eye above its feet
const THREAT_EYE: float = 1.4
const META := &"bot_crouch"

## The body's move this frame: Moves.step with the crouch while the bot wants it or is still getting up
static func move(brain: BotBrain, delta: float) -> void:
	var unit := brain.bot_character
	var want := _want(brain, delta)
	if want or Crouch.amount_of(unit) > 0.0:
		Moves.step(unit, brain._wish_velocity, delta, false, want)
	else:
		unit.step_movement(brain._wish_velocity, delta)

static func _want(brain: BotBrain, delta: float) -> bool:
	var st: Dictionary = brain.get_meta(META) if brain.has_meta(META) else {"t": 0.0, "want": false}
	st.t -= delta
	if st.t <= 0.0:
		st.t = THINK_SECONDS
		st.want = wants(brain)
	brain.set_meta(META, st)
	return bool(st.want)

## Whether the bot should be down now (no cache)
static func wants(brain: BotBrain) -> bool:
	var unit := brain.bot_character
	if unit.health_component.is_dead or not brain.current_state in [BotBrain.State.COMBAT, BotBrain.State.TAKE_COVER]:
		return false
	var w := unit.current_weapon
	if brain.current_state == BotBrain.State.COMBAT and w and w.stats.steady_when_crouched \
			and is_instance_valid(brain.current_target):
		var home := RoleBot._home(unit)
		var margin := (home.y - home.x) * RoleBot.BAND_MARGIN
		var d := unit.global_position.distance_to(brain.current_target.global_position)
		if d >= home.x + margin and d <= home.y - margin and CrouchGun.line_clear(unit, brain.current_target):
			return true # C-13: down only while the crouched gun's line is clear (scripts/moves/crouch_gun.gd)
	if w and w.is_reloading and brain._threat_timer > 0.0:
		var eye := brain._threat_position + Vector3(0.0, THREAT_EYE, 0.0)
		return not brain._sight_clear(eye, unit.global_position + Vector3(0.0, CROUCHED_CHEST_TOP, 0.0))
	return false

## C-13 (lane coverline): a crouched bot whose crouched gun's line to its target is blocked holds fire (it is standing
## up: wants() said no, or says no at its next look). Standing, or with the flag off, it fires as before.
static func may_fire(brain: BotBrain) -> bool:
	var unit := brain.bot_character
	if Crouch.amount_of(unit) <= 0.0 or not is_instance_valid(brain.current_target):
		return true
	return CrouchGun.line_clear(unit, brain.current_target)
