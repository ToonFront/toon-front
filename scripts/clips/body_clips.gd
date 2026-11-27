class_name BodyClips
extends RefCounted
# Feature clips (2026-11-23): the body clips beyond walking that the game plays by itself. A seated cart rider (the driver
# and both shooters, scripts/vehicles/mule_cart.gd) plays drive; on the match result every standing winner plays
# victory, behind the results screen (a draw: nobody). revive, carry and cheer are in both skins for lanes siege and
# charm; nothing here plays them. Static: one line in CharacterVisual._process (takes_over) and one in main.gd (attach).
#
# The driver's hands leave the gun for the reins and the gun is put away (its fire is blocked anyway); the shooters
# keep both hands on their guns over the drive clip. A winner puts the gun away and raises both arms. Under reduced
# motion a winner holds one still pose (STILL_AT_S: both hands over the head) instead of the loop.
# Feature clips2 (2026-11-24): a keg carrier (scripts/siege/siege_keg.gd) plays carry: the gun is put away, the clip's
# feet keep the ground's pace (CARRY_FOOT_MPS) and the keg node rides between the palms each frame.
#
# Feature clips2 (2026-11-24, item 4): on the result every standing loser plays defeated (Mixamo "Defeated", trimmed to
# a shake and the slump it holds: a one-shot), the gun put away, while the winners play victory; a draw: nobody.
# Under reduced motion a loser holds the slump (the clip's last frame) at once, like the winners' still pose.
#
# `visual` is untyped: CharacterVisual names this class, and a typed parameter back would make a class cycle.

const DRIVE: StringName = &"drive"
const CARRY: StringName = &"carry"
## The keg on its carrier (SiegeKeg.NODE): found by name, since the siege classes load the unit scenes (a cycle)
const KEG: NodePath = ^"SiegeKeg"
## The carry clip's planted-foot speed at speed_scale 1, on both GLBs (Blender probe): the clip plays at pace / this
const CARRY_FOOT_MPS: float = 1.0
const CARRY_MAX_SCALE: float = 3.5
const VICTORY: StringName = &"victory"
const DEFEATED: StringName = &"defeated"
## The loop mode of each new clip (glTF imports every clip as a one-shot; CharacterVisual sets its own seven)
const LOOPS := {&"revive": Animation.LOOP_LINEAR, &"carry": Animation.LOOP_LINEAR, &"drive": Animation.LOOP_LINEAR,
	&"cheer": Animation.LOOP_NONE, &"victory": Animation.LOOP_LINEAR, &"defeated": Animation.LOOP_NONE}
## The cross-fade into drive or victory, the same as the walking clips' (CharacterVisual)
const BLEND_S: float = 0.12
## Under reduced motion a winner holds victory at this time: both hands are over the head at every frame of the loop
const STILL_AT_S: float = 0.6
## ... and a loser the slump: defeated this far before its end (at the end a one-shot stops)
const STILL_END_S: float = 0.02
const META_LOOPS: StringName = &"body_clips_loops"
const META_LET_GO: StringName = &"body_clips_let_go"
const META_VICTORY: StringName = &"body_clips_victory"

## Called each frame by a living unit's visual. True: this class picked the clip, so the walking clips stay out.
static func takes_over(visual, unit: BaseCharacter) -> bool:
	var ap: AnimationPlayer = visual.animation_player
	_set_loops(ap)
	if visual.has_meta(META_VICTORY):
		return true
	var seated: bool = unit.ride != null
	var keg := unit.get_node_or_null(KEG) as Node3D
	var carrying := keg != null and not seated and ap.has_animation(CARRY)
	_grip(visual, unit, not carrying and not (seated and unit.ride.blocks_fire(unit)))
	if carrying:
		_carry(visual, unit, keg)
		return true
	if not seated or not ap.has_animation(DRIVE):
		return false
	if ap.current_animation != DRIVE:
		ap.play(DRIVE, BLEND_S)
	ap.speed_scale = 1.0
	return true

## The keg carrier's frame: carry at the ground's pace, the keg's centre on the palms' midpoint
static func _carry(visual, unit: BaseCharacter, keg: Node3D) -> void:
	var ap: AnimationPlayer = visual.animation_player
	if ap.current_animation != CARRY:
		ap.play(CARRY, BLEND_S)
	ap.speed_scale = clampf(Vector2(unit.velocity.x, unit.velocity.z).length() / CARRY_FOOT_MPS, 0.0, CARRY_MAX_SCALE)
	var sk: Skeleton3D = visual._skeleton
	if sk == null:
		return
	var left := sk.find_bone(visual.skin.bone_prefix + "LeftHand")
	var right := sk.find_bone(visual.skin.bone_prefix + "RightHand")
	if left < 0 or right < 0:
		return
	var palms := sk.global_transform * ((sk.get_bone_global_pose(left).origin + sk.get_bone_global_pose(right).origin) * 0.5)
	keg.global_position = palms - keg.global_basis * _keg_centre(keg)

## The keg model's centre in the keg node's space (its origin may sit at its foot), measured once
static func _keg_centre(keg: Node3D) -> Vector3:
	if keg.has_meta(&"body_clips_centre"):
		return keg.get_meta(&"body_clips_centre")
	var box := AABB()
	var first := true
	for mesh: MeshInstance3D in keg.find_children("*", "MeshInstance3D", true, false):
		var b := keg.global_transform.affine_inverse() * mesh.global_transform * mesh.get_aabb()
		box = b if first else box.merge(b)
		first = false
	keg.set_meta(&"body_clips_centre", box.get_center())
	return box.get_center()

## Connects the match result (main.gd, once)
static func attach(main: Node) -> void:
	var gm = main.get("game_manager") # untyped: GameManager preloads the unit scenes, which load this class (a cycle)
	if gm == null:
		return
	gm.match_ended.connect(func(winner_is_blue: bool) -> void: _on_match_ended(main, gm, winner_is_blue))
	DeathClips.attach(gm) # feature deaths: a client's fall picked from the match's kill

static func _on_match_ended(main: Node, gm, winner_is_blue: bool) -> void:
	if gm.is_draw or not main.is_inside_tree():
		return
	var team := BaseCharacter.Team.BLUE if winner_is_blue else BaseCharacter.Team.RED
	for node in main.get_tree().get_nodes_in_group("characters"):
		var unit := node as BaseCharacter
		if unit and not unit.health_component.is_dead:
			celebrate(unit, VICTORY if unit.team == team else DEFEATED)

## One winner raises its arms (`clip` victory), or one loser slumps (defeated). The results screen pauses the tree
## in the same emit: the model alone keeps running.
static func celebrate(unit: BaseCharacter, clip: StringName = VICTORY) -> void:
	var visual = unit.visual
	if visual == null or visual.animation_player == null or not visual.animation_player.has_animation(clip):
		return
	if visual.has_meta(META_VICTORY):
		return
	var ap: AnimationPlayer = visual.animation_player
	_set_loops(ap)
	visual.set_meta(META_VICTORY, true)
	_grip(visual, unit, false)
	visual.model.process_mode = Node.PROCESS_MODE_ALWAYS
	ap.speed_scale = 1.0
	if AccessSettings.reduced_motion:
		ap.play(clip, 0.0) # no cross-fade: the still pose shows at once
		ap.seek(STILL_AT_S if clip == VICTORY else ap.get_animation(clip).length - STILL_END_S, true)
		ap.speed_scale = 0.0 # held still, not paused: a paused player reports no current_animation
	else:
		ap.play(clip, BLEND_S)
	unit.respawned.connect(func() -> void: _after_victory(visual), CONNECT_ONE_SHOT)

## A new round (a respawn) ends the celebration: the walking clips and the hands on the gun come back
static func _after_victory(visual) -> void:
	if not is_instance_valid(visual):
		return
	visual.remove_meta(META_VICTORY)
	if visual.animation_player:
		visual.animation_player.speed_scale = 1.0
	if visual.model:
		visual.model.process_mode = Node.PROCESS_MODE_INHERIT

## The hands on the gun and the gun shown (`hold`), or both away; only on a change
static func _grip(visual, unit: BaseCharacter, hold: bool) -> void:
	if hold != visual.has_meta(META_LET_GO):
		return
	if hold:
		visual.remove_meta(META_LET_GO)
		if visual._hold:
			visual._hold.take_hold()
	else:
		visual.set_meta(META_LET_GO, true)
		if visual._hold:
			visual._hold.release()
	if unit.weapon_holder:
		unit.weapon_holder.visible = hold

static func _set_loops(ap: AnimationPlayer) -> void:
	if ap.has_meta(META_LOOPS):
		return
	ap.set_meta(META_LOOPS, true)
	for clip: StringName in LOOPS:
		if ap.has_animation(clip):
			ap.get_animation(clip).loop_mode = LOOPS[clip]
