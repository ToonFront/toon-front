class_name DeathClips
extends RefCounted
# Feature deaths (2026-11-24; the fall pick from feature clips2 item 2): the kill moment (GAME_DESIGN 7.3: no time stop; the
# victim's pose holds 50-80 ms, then toon knockback and the KO puff). The beaten body holds its pose HOLD_S, then falls
# AWAY from the shot that beat it, and its fall is cut by the KO puff (SentPacking) PUFF_S after the beat. Only the
# drawing changes: the unit is out at the beat (BaseCharacter._on_died takes its collision away, the hit boxes leave
# every ray: WeaponBase._ray_exclusions), and respawn, score, kill feed and packets are as before.
#
# The fall is picked from the killer's place against the victim's facing, in sectors of 90 deg: ahead -> death (a fall
# backwards), behind -> death_fwd (Mixamo "Death From The Back": it falls forward), on its right -> death_r ("Death From
# Right"), on its left -> death_l (its mirror). A headshot, or a death without a killer, keeps death. The clips are merged
# into both skins (tools/character_pipeline/merge_clips.py: first frame anchored, half the hips travel kept) and played
# from START at SPEED, so the body is down when the puff comes (the Mixamo falls take 1.9-2.9 s; a toon fall takes a
# blink): the stagger before the drop is skipped, and the drop itself is drawn in about 18 frames.
#
# The same pick on every peer, with no packet: the server and offline play know the killer when the body dies
# (HealthComponent.died names it); a client learns it from the match's kill (GameManager.unit_killed, which NetClient
# emits from EV_KILL) before the snapshot that kills the body is drawn, so the pick waits on the visual (META) for its
# death. A kill event that comes after the body went down (a lost snapshot) still sets the fall during the hold, or
# turns it in its first SWITCH_S. Peers may differ by a few degrees at a sector's edge: it is a visual.
# Static: one line in CharacterVisual._on_died (begin) and one in BodyClips.attach (attach). `visual` is untyped
# (CharacterVisual names this class).

const DEATH: StringName = &"death"
const BEHIND: StringName = &"death_fwd"
const RIGHT: StringName = &"death_r"
const LEFT: StringName = &"death_l"
const FALLS: Array[StringName] = [DEATH, BEHIND, RIGHT, LEFT]
## The front sector's half width; past BACK_DEG the killer is behind
const FRONT_DEG: float = 45.0
const BACK_DEG: float = 135.0
## The pose hold at the beat (GAME_DESIGN 7.3: 50-80 ms)
const HOLD_S: float = 0.065
## The KO puff and the hat this long after the beat (the brief: about 0.5 s; the check's window is 0.4-0.6 s)
const PUFF_S: float = 0.5
## Each fall starts this far into its clip (s): about 0.1-0.2 s before its hips start to drop (the stagger before is
## skipped), and plays at SPEED (<= 2.0), so its head is under a third of its height on the last frame before the puff.
## Measured on both skins (PROGRESS.md, feature deaths agent 3: candidate B, chosen over speed alone by the LOOK strips).
const START := {DEATH: 0.75, BEHIND: 0.88, RIGHT: 0.70, LEFT: 0.70}
const SPEED := {DEATH: 2.0, BEHIND: 1.9, RIGHT: 2.0, LEFT: 2.0}
## A kill's pick waits this many frames for its body's death (a client draws remote bodies about 0.1 s behind)
const FRESH_FRAMES: int = 120
## A kill event after the fall began turns the fall only this early in it (real time)
const SWITCH_S: float = 0.25
const BLEND_S: float = 0.1
## The pick a kill left for the body's death: [clip, process frame]
const META: StringName = &"death_clips"
## What decided the last fall (read by the check): "killer" (died named it), "kill" (the match's kill), "none"
const META_FROM: StringName = &"death_clips_from"
## The fall the hold ends in (a kill event during the hold may change it); removed when the fall starts
const META_FALL: StringName = &"death_clips_fall"
## Beats this visual has had, and the beat whose fall has reached the puff (SentPacking waits for it)
const META_BEATS: StringName = &"death_clips_beats"
const META_DUE: StringName = &"death_clips_due"

## Connects the match's kills (BodyClips.attach, once)
static func attach(gm) -> void:
	if not gm.unit_killed.is_connected(_on_unit_killed):
		gm.unit_killed.connect(_on_unit_killed)

## The fall for a kill: the killer's place against the victim's facing (its -Z)
static func pick(victim: Node3D, killer: Node3D, headshot: bool) -> StringName:
	if headshot or killer == null or not is_instance_valid(killer) or killer == victim:
		return DEATH
	var local := victim.global_transform.basis.orthonormalized().inverse() * (killer.global_position - victim.global_position)
	if Vector2(local.x, local.z).length() < 0.01:
		return DEATH
	var deg := rad_to_deg(atan2(local.x, -local.z)) # 0 ahead, + right
	if absf(deg) <= FRONT_DEG:
		return DEATH
	if absf(deg) >= BACK_DEG:
		return BEHIND
	return RIGHT if deg > 0.0 else LEFT

## CharacterVisual._on_died, for a model with clips: the pose holds HOLD_S (held still, not paused: a paused player
## reports no current_animation), then the fall plays; PUFF_S after the beat the fall is due for its puff. `tween` is
## the visual's death tween (parallel; a respawn kills it, and with it the fall and the due mark).
static func begin(visual, unit: BaseCharacter, killer: Node, tween: Tween) -> void:
	var beat := int(visual.get_meta(META_BEATS, 0)) + 1
	visual.set_meta(META_BEATS, beat)
	visual.set_meta(META_FALL, on_died(visual, unit, killer))
	var ap: AnimationPlayer = visual.animation_player
	ap.speed_scale = 0.0
	tween.tween_callback(_fall.bind(visual)).set_delay(HOLD_S)
	tween.tween_callback(func() -> void: visual.set_meta(META_DUE, beat)).set_delay(PUFF_S)

## True once the visual's latest beat has reached its puff (SentPacking): `beat` is the beat the KO waits for
static func due(visual, beat: int) -> bool:
	return int(visual.get_meta(META_DUE, 0)) >= beat

## The beat a KO known now waits for: the body's current one when it is down already, else the next (a client's kill
## event comes before the snapshot that kills the body)
static func beat_for(visual) -> int:
	var beats := int(visual.get_meta(META_BEATS, 0))
	return beats if visual._state == &"death" and visual.has_meta(META_BEATS) else beats + 1

static func _fall(visual) -> void:
	if not is_instance_valid(visual) or not visual.has_meta(META_FALL):
		return
	var clip: StringName = visual.get_meta(META_FALL)
	visual.remove_meta(META_FALL)
	var ap: AnimationPlayer = visual.animation_player
	ap.speed_scale = float(SPEED.get(clip, 1.0))
	ap.play(clip, BLEND_S)
	ap.seek(float(START.get(clip, 0.0)))

## The fall a death picks. The model faces the body's way again (a death mid-roll left it turned).
static func on_died(visual, unit: BaseCharacter, killer: Node) -> StringName:
	var node: Node3D = visual
	node.transform.basis = visual.rest_basis
	var clip := DEATH
	var from := "none"
	var by := killer as Node3D
	if by != null:
		clip = pick(unit, by, unit.health_component.last_hit_headshot)
		from = "killer"
	elif visual.has_meta(META) and Engine.get_process_frames() - int(visual.get_meta(META)[1]) <= FRESH_FRAMES:
		clip = visual.get_meta(META)[0]
		from = "kill"
	if visual.has_meta(META):
		visual.remove_meta(META)
	visual.set_meta(META_FROM, from)
	var ap: AnimationPlayer = visual.animation_player
	return clip if ap != null and ap.has_animation(clip) else DEATH

static func _on_unit_killed(victim: BaseCharacter, killer: BaseCharacter, headshot: bool) -> void:
	if victim == null or not is_instance_valid(victim) or victim.visual == null:
		return
	var visual = victim.visual
	var clip := pick(victim, killer, headshot)
	if visual._state != &"death": # the body is not down yet (a client): its death takes the pick
		visual.set_meta(META, [clip, Engine.get_process_frames()])
		return
	if killer == null:
		return # a kill without a known killer never changes a fall
	var ap: AnimationPlayer = visual.animation_player
	if ap == null or not ap.has_animation(clip):
		return
	if visual.has_meta(META_FALL): # still in the hold: the fall starts as the kill says
		visual.set_meta(META_FALL, clip)
		visual.set_meta(META_FROM, "kill")
		return
	var playing := StringName(ap.current_animation)
	if playing == clip or not playing in FALLS or ap.speed_scale <= 0.0:
		return
	var fell := (ap.current_animation_position - float(START.get(playing, 0.0))) / ap.speed_scale # real time in the fall
	if fell <= SWITCH_S:
		ap.speed_scale = float(SPEED.get(clip, 1.0))
		ap.play(clip, BLEND_S)
		ap.seek(float(START.get(clip, 0.0)) + maxf(fell, 0.0) * ap.speed_scale) # the new fall lands at the same puff
		visual.set_meta(META_FROM, "kill")

## A bone's world place on the drawn model (Vector3.INF without one): SentPacking puffs a fallen body where it lies
static func bone_world(visual, bone: String) -> Vector3:
	if visual == null or not is_instance_valid(visual) or visual.model == null:
		return Vector3.INF
	var found: Array = visual.model.find_children("*", "Skeleton3D", true, false)
	if found.is_empty():
		return Vector3.INF
	var sk := found[0] as Skeleton3D
	var i := sk.find_bone(visual.skin.bone_prefix + bone)
	return sk.global_transform * sk.get_bone_global_pose(i).origin if i >= 0 else Vector3.INF
