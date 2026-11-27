class_name ToolClips
extends RefCounted
# Feature install (2026-11-24): a role's tool use plays its body clip once. The clip and its rate are data
# (RoleDef.tool_clip, tool_clip_speed in data/roles/<id>.tres): the boarder throws the grapnel, the lookout raises the
# spyglass, the cook stirs the stew, the sapper sets down sandbags (at 1.5x: the Mixamo take is 4.5 s). The clip plays
# out like a shout's cheer: CharacterVisual keeps the walking clips away while gesture_left_s lasts.
# Two hooks, one line each: RoleState._ready (tool_used: offline and on the server) and RoleNet.on_event (a client:
# the placing event of sandbags or a stew pot names the unit). No packet is added.
# Not wired: sent_packing (SentPacking hides the body at the knock-out, so the clip would never be seen), and the
# grapnel and the spyglass on a remote client (no event names their user; the lane has no network ids).

const BLEND_S: float = 0.12
const GESTURE_META := CharacterVisual.GESTURE_META # seconds left; CharacterVisual._process counts them down

## Plays the tool clip of `role_id` on `unit`. False when nothing played: dead, seated, celebrating, or no clip.
static func play_for(unit: BaseCharacter, role_id: StringName) -> bool:
	if unit == null or not is_instance_valid(unit) or unit.health_component.is_dead or unit.ride != null:
		return false
	var def := Roles.def(role_id)
	var visual := unit.visual
	if def == null or def.tool_clip == &"" or visual == null or visual.has_meta(BodyClips.META_VICTORY):
		return false
	var ap := visual.animation_player
	if ap == null or not ap.has_animation(def.tool_clip):
		return false
	# The real rate is custom_speed * speed_scale; CharacterVisual leaves speed_scale alone while the gesture plays
	ap.play(def.tool_clip, BLEND_S, def.tool_clip_speed / maxf(ap.speed_scale, 0.01))
	unit.set_meta(GESTURE_META, seconds(ap, def.tool_clip))
	return true

## How long the tool clip `clip` plays on `ap`, in seconds (INF: the clip is missing)
static func seconds(ap: AnimationPlayer, clip: StringName) -> float:
	if ap == null or not ap.has_animation(clip):
		return INF
	return ap.get_animation(clip).length / speed_of(clip)

## The rate the role data gives `clip` (1.0 when no role names it)
static func speed_of(clip: StringName) -> float:
	for id in Roles.ORDER:
		var def := Roles.def(id)
		if def and def.tool_clip == clip:
			return maxf(def.tool_clip_speed, 0.01)
	return 1.0
