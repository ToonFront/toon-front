class_name EightWay
extends RefCounted
# Feature clips2 (2026-11-24, item 8): eight-way movement. CharacterVisual.pick_state still answers one of four moving
# states (walk, back, strafe_l, strafe_r: footsteps and the unit checks read it); the clip a moving body plays is
# picked here from the eight run clips both GLBs carry: the four of 2026-11-15 and the four diagonals (walk_l, walk_r
# = Mixamo "run forward left/right", back_l, back_r = "run backward left/right", merged plain on the shipped rigs by
# tools/character_pipeline/merge_clips.py). Each clip covers 45 degrees of heading around the way it travels; a clip
# keeps playing until the move leaves its sector by HYSTERESIS_DEG / 2, so a move along a sector edge does not flicker.
# The worst gap between the move and the playing clip's own travel falls from 55 deg (four sectors) to 27.5 deg.
# A model without the diagonals keeps the four-way clip. Static: one line in CharacterVisual._process.

const DIAGONALS: Array[StringName] = [&"walk_l", &"walk_r", &"back_l", &"back_r"]
## The way each moving clip travels: degrees off straight ahead, + to the right (pick_state's sign). Measured on both
## GLBs from the planted foot (lane .runs/probe/travel.py): walk_r 38, strafe_r 86, back_r 136, back_l -138, walk_l -44.
const HEADING := {&"walk": 0.0, &"walk_r": 45.0, &"strafe_r": 90.0, &"back_r": 135.0, &"back": 180.0,
	&"back_l": -135.0, &"strafe_l": -90.0, &"walk_l": -45.0}
const SECTOR_DEG: float = 45.0
## The band around a sector edge in which the clip does not change (the four-way's SECTOR_HYSTERESIS_DEG)
const HYSTERESIS_DEG: float = 10.0
const MOVING: Array[StringName] = [&"walk", &"back", &"strafe_l", &"strafe_r"]
const META_LOOPS: StringName = &"eight_way_loops"

## The clip a body in `state` moving at `local_velocity` (its own space: -Z ahead, +X right) plays. `four_way` is
## CharacterVisual.clip_for's answer, kept for every other state and for a model without the diagonals.
static func clip_for(state: StringName, local_velocity: Vector3, current: StringName, four_way: StringName, ap: AnimationPlayer) -> StringName:
	if not state in MOVING or ap == null or not DIAGONALS.all(ap.has_animation):
		return four_way
	_set_loops(ap)
	var heading := rad_to_deg(atan2(local_velocity.x, -local_velocity.z))
	if HEADING.has(current) and absf(wrapf(heading - float(HEADING[current]), -180.0, 180.0)) <= SECTOR_DEG * 0.5 + HYSTERESIS_DEG * 0.5:
		return current
	return pick(heading)

## The clip whose travel is nearest to `heading` (degrees, + right)
static func pick(heading: float) -> StringName:
	var best: StringName = &"walk"
	var gap := INF
	for clip: StringName in HEADING:
		var d := absf(wrapf(heading - float(HEADING[clip]), -180.0, 180.0))
		if d < gap:
			best = clip
			gap = d
	return best

static func _set_loops(ap: AnimationPlayer) -> void:
	if ap.has_meta(META_LOOPS):
		return
	ap.set_meta(META_LOOPS, true)
	for clip: StringName in DIAGONALS:
		ap.get_animation(clip).loop_mode = Animation.LOOP_LINEAR
