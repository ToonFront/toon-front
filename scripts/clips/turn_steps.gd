class_name TurnSteps
extends RefCounted
# Feature clips2 (2026-11-24, item 7): turn in place. A standing body (pick_state's idle) that turns used to pivot the
# idle clip on its own axis, both feet sliding round on the ground (about 1.2 m of toe over 180 deg). Once it has
# turned BAR_DEG away from where its feet were planted it plays turn_l (yaw up: to the left, seen from above) or turn_r
# instead, scrubbed by the turn: clip time = turn since the plant / STEP_DEG * length. The two clips are Mixamo's
# "turn 90 left/right" with the hips' own turn taken out and retimed linear in the turn
# (tools/character_pipeline/merge_clips.py derotate), so the body's yaw does the turning and the stepping foot lands
# where the clip puts it: the planted foot stays on its spot (it slides 0.07 m a step, Mixamo's own shuffle). The
# first step starts where idle has pivoted the feet to, so they do not slide back. A full step (STEP_DEG) moves the plant on; the clip's end
# is its start (idle's stance), so the next step follows on. A body that holds still for SETTLE_S stands in idle again
# where it is (a short blend), and so does any body this hook did not see last frame (dead, seated, carrying,
# gesturing). Static: one line in CharacterVisual._process. `visual` is untyped (CharacterVisual names this class).

const LEFT: StringName = &"turn_l"
const RIGHT: StringName = &"turn_r"
## The turn away from the plant that starts a step; below it idle pivots (a 10 deg pivot moves a toe about 7 cm)
const BAR_DEG: float = 10.0
## The turn one clip covers (the hips turn the merge took out of each)
const STEP_DEG: float = 90.0
## A body that has not turned for this long settles in idle where it stands
const SETTLE_S: float = 0.25
## Below this a frame's yaw change is not a turn (rad; about 1.7 deg/s)
const STILL_RAD: float = 0.0005
const BLEND_S: float = 0.12
const META: StringName = &"turn_steps"

## True while a standing turn's clip plays (CharacterVisual then sets no clip of its own this frame)
static func takes_over(visual, unit: Node3D, state: StringName) -> bool:
	var ap: AnimationPlayer = visual.animation_player
	var yaw := unit.global_rotation.y
	var frame := Engine.get_process_frames()
	var m: Dictionary = visual.get_meta(META, {})
	if m.is_empty() or int(m.frame) != frame - 1 or state != &"idle" or not (ap.has_animation(LEFT) and ap.has_animation(RIGHT)):
		visual.set_meta(META, {"plant": yaw, "last": yaw, "still_s": 0.0, "frame": frame})
		return false
	m.frame = frame
	var turned := absf(wrapf(yaw - float(m.last), -PI, PI)) > STILL_RAD
	m.still_s = 0.0 if turned else float(m.still_s) + (visual as Node).get_process_delta_time()
	m.last = yaw
	if float(m.still_s) > SETTLE_S:
		m.plant = yaw # held still: the feet stand where they are (a step under way blends back to idle)
		return false
	var d := wrapf(yaw - float(m.plant), -PI, PI)
	var step := deg_to_rad(STEP_DEG)
	var clip := StringName(ap.current_animation)
	if not clip in [LEFT, RIGHT]:
		if absf(d) < deg_to_rad(BAR_DEG):
			return false # a small turn: idle pivots
		# the step starts where idle has the feet now (idle pivoted them with the body): no slide back to the old plant
		clip = LEFT if d > 0.0 else RIGHT
		m.plant = yaw
		d = 0.0
	elif absf(d) >= step:
		m.plant = wrapf(float(m.plant) + signf(d) * step, -PI, PI) # a full step: the next one starts from here
		d -= signf(d) * step
	if d != 0.0:
		clip = LEFT if d > 0.0 else RIGHT
	if StringName(ap.current_animation) != clip:
		ap.get_animation(clip).loop_mode = Animation.LOOP_LINEAR # the end is the start: a step runs on into the next
		ap.play(clip, BLEND_S)
	ap.speed_scale = 1.0
	ap.seek(absf(d) / step * ap.current_animation_length, true)
	return true
