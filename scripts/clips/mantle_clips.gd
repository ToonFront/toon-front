class_name MantleClips
extends RefCounted
# Feature clips2 (2026-11-24, item 5): the mantle (scripts/moves/moves.gd: a ledge up to 1.2 m climbed in 0.35 s) draws a
# climb. It used to draw nothing of its own: the body rose onto the ledge in its walk or jump clip. One clip, mantle
# (Mixamo "Climbing", cut to the pull-up and its travel cut at the merge: tools/character_pipeline/merge_clips.py; the
# game lifts the body), stretched over the climb (MANTLE_SECONDS). The hands let go of the gun and the gun is hidden
# for the climb (BodyClips' grip); both come back the frame after.
# Climbing: the unit's own move state (the server, offline play, a client's own predicted body), or for a body drawn
# from snapshots the pose the server sent (Crouch.ease_to keeps it in RollClips.META_NET_POSE).
# Static: one line in CharacterVisual._process, after the roll's. `visual` is untyped (CharacterVisual names this class).

const MANTLE: StringName = &"mantle"
const BLEND_S: float = 0.05
const META: StringName = &"mantle_clips"

## True while a climb's clip plays (CharacterVisual then sets no clip of its own this frame)
static func takes_over(visual, unit: BaseCharacter) -> bool:
	var ap: AnimationPlayer = visual.animation_player
	var moves: Moves = unit.get_meta(Moves.META) if unit.has_meta(Moves.META) else null
	var climbing := (moves != null and moves.is_mantling()) or int(unit.get_meta(RollClips.META_NET_POSE, Crouch.POSE_STAND)) == Crouch.POSE_MANTLE
	if not climbing or not ap.has_animation(MANTLE):
		if visual.has_meta(META):
			visual.remove_meta(META)
		return false
	if not visual.has_meta(META):
		visual.set_meta(META, true)
		var clip := ap.get_animation(MANTLE)
		clip.loop_mode = Animation.LOOP_NONE
		ap.speed_scale = clip.length / Moves.MANTLE_SECONDS
		ap.play(MANTLE, BLEND_S)
	BodyClips._grip(visual, unit, false)
	return true
