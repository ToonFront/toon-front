class_name ToolClips
extends RefCounted
# Feature install (2026-11-24): a role's tool use plays its body clip once. Lane kitfeel (2026-11-29: "the animation
# takes like two or three seconds (way too long) AND you can shoot while that animation is ongoing"):
#   - the clip is cut to the part that reads (RoleDef.tool_clip_in / tool_clip_out / tool_clip_speed): CAP_S at most, the
#     sapper's wall CAP_WALL_S. The effect itself is immediate, as before.
#   - the arms are solved onto the gun in every clip, so a clip alone reads as a lean: the left hand goes to one key pose
#     (RoleDef.tool_hand, KitAbility.hand; WeaponHold.reach_for). Gadgets and moments are the hand only.
#   - the gun wins: a shot, or a press of the trigger, ends the gesture in that frame (end), on every peer that draws the
#     shot (CharacterVisual listens to each weapon's shot_fired); no gesture starts within CharacterVisual.GUN_WINS_S of a shot.
# Hooks: RoleState._ready (tool_used, gadget_used, moment_used: offline and on the server), RoleNet.on_event (the placing
# events) and ClipNet (EV_TOOL_CLIP, every other use) on a client. `used` is the one entry: the gesture, then the cue
# (AbilityCues, the hooks of the effects).

const BLEND_S: float = 0.12
const GESTURE_META := CharacterVisual.GESTURE_META # seconds left; CharacterVisual._process counts them down
const CAP_S: float = 0.6
const CAP_WALL_S: float = 0.8
enum Slot { TOOL, GADGET, MOMENT }

## A unit used the ability of `slot` (seen on this peer): its gesture and its cue
static func used(unit: BaseCharacter, role_id: StringName, slot: int = Slot.TOOL) -> void:
	if unit == null or not is_instance_valid(unit):
		return
	play_for(unit, role_id, slot)
	AbilityCues.start(unit, role_id, slot)

## Plays the gesture of `role_id`'s ability. False when nothing played: dead, seated, celebrating, the gun just fired.
static func play_for(unit: BaseCharacter, role_id: StringName, slot: int = Slot.TOOL) -> bool:
	if unit == null or not is_instance_valid(unit) or unit.health_component.is_dead or unit.ride != null:
		return false
	var def := Roles.def(role_id)
	var visual := unit.visual
	if def == null or visual == null or visual.has_meta(BodyClips.META_VICTORY) or visual.shot_left > 0.0:
		return false
	if slot != Slot.TOOL:
		var kit: KitAbility = def.gadget if slot == Slot.GADGET else def.moment
		return kit != null and kit.hand != Vector3.ZERO and visual.reach_for(kit.hand, kit.hand_seconds)
	var ap := visual.animation_player
	if def.tool_clip == &"" or ap == null or not ap.has_animation(def.tool_clip):
		return false
	# The real rate is custom_speed * speed_scale; CharacterVisual leaves speed_scale alone while the gesture plays
	ap.play(def.tool_clip, BLEND_S, def.tool_clip_speed / maxf(ap.speed_scale, 0.01))
	ap.seek(def.tool_clip_in)
	var left := seconds(ap, def.tool_clip)
	unit.set_meta(GESTURE_META, left)
	visual.tool_clip = def.tool_clip
	if def.tool_hand != Vector3.ZERO:
		visual.reach_for(def.tool_hand, left)
	return true

## Ends a tool's gesture in this frame: the body, the hand and the gun stand as the gun's hold draws them. True when
## one was playing.
static func end(unit: BaseCharacter) -> bool:
	return unit != null and is_instance_valid(unit) and unit.visual != null and unit.visual.end_gesture()

## How long the gesture of the tool clip `clip` plays on `ap`, in seconds (INF: the clip is missing)
static func seconds(ap: AnimationPlayer, clip: StringName) -> float:
	if ap == null or not ap.has_animation(clip):
		return INF
	var length := ap.get_animation(clip).length
	for id in Roles.ORDER:
		var def := Roles.def(id)
		if def and def.tool_clip == clip:
			var out := def.tool_clip_out if def.tool_clip_out > 0.0 else length
			return (minf(out, length) - def.tool_clip_in) / maxf(def.tool_clip_speed, 0.01)
	return length
