class_name RoleWear
extends RefCounted
# Hangs a role's prop on a unit (GAME_DESIGN 5, reading rule 3: one prop of 0.4 m or more above the shoulder line).
# The prop (tools/world_kit/roles.py) is modelled in body space: origin at the feet, facing the unit's forward, for a
# 1.80 m body. On a skinned model it rides the upper spine (a BoneAttachment3D), so it leans with the body, flinches
# with a hit and goes down with the death clip; a model with no skeleton carries it on its visual node. It wears the
# body's own outline material, so the team colour, a colour preset and a burn reach it too. RolePropGuard hides it while
# it is tipped over (100 deg), and the own view never draws it (OwnView).

const Guard := preload("res://scripts/roles/role_prop_guard.gd")
const NODE_NAME := "RoleProp"
const MOUNT_NAME := "RolePropMount"
## The bone it rides (after the skin's bone prefix)
const SPINE_BONES: Array[String] = ["Spine2", "Spine1", "Spine"]
## The props are modelled for a body this tall
const BODY_M: float = 1.8
const LOOK := {"rim": 0.6, "fill": 0.25, "glow": 0.9}

## Puts `role`'s prop on `unit` (and takes any other off). Returns the prop, or null when there is none to wear.
static func dress(unit: BaseCharacter, role: RoleDef) -> Node3D:
	undress(unit)
	if role == null:
		return null
	var path := role.prop_for(unit.team)
	if path == "" or not ResourceLoader.exists(path):
		return null
	var prop := (load(path) as PackedScene).instantiate() as Node3D
	prop.name = NODE_NAME
	ToonKit.restyle(prop, LOOK)
	var visual := unit.get_node_or_null("CharacterModel") as CharacterVisual
	var outline := _outline_of(visual)
	for node in prop.find_children("*", "MeshInstance3D", true, false):
		if outline:
			(node as MeshInstance3D).material_overlay = outline
	var size := visual.model_height / BODY_M if visual else 1.0
	var body := Transform3D(unit.global_basis.orthonormalized().scaled(Vector3.ONE * size), unit.global_position)
	var skeleton := _skeleton(visual)
	var bone := _spine_bone(skeleton, visual.skin.bone_prefix if visual and visual.skin else "")
	if bone >= 0:
		var mount := BoneAttachment3D.new()
		mount.name = MOUNT_NAME
		skeleton.add_child(mount)
		mount.bone_name = skeleton.get_bone_name(bone)
		mount.add_child(prop)
		prop.transform = (skeleton.global_transform * skeleton.get_bone_global_pose(bone)).affine_inverse() * body
	else:
		var holder: Node3D = visual if visual else unit
		holder.add_child(prop)
		prop.global_transform = body
	prop.add_child(Guard.new())
	return prop

static func undress(unit: BaseCharacter) -> void:
	for node in unit.find_children(MOUNT_NAME, "BoneAttachment3D", true, false):
		node.get_parent().remove_child(node)
		node.queue_free()
	for node in unit.find_children(NODE_NAME, "Node3D", true, false):
		node.get_parent().remove_child(node)
		node.queue_free()

## The prop a unit wears now (null: none)
static func prop_of(unit: BaseCharacter) -> Node3D:
	var found := unit.find_children(NODE_NAME, "Node3D", true, false)
	return found[0] as Node3D if not found.is_empty() else null

static func _skeleton(visual: CharacterVisual) -> Skeleton3D:
	if visual == null or visual.model == null:
		return null
	var found := visual.model.find_children("*", "Skeleton3D", true, false)
	return found[0] as Skeleton3D if not found.is_empty() else null

static func _spine_bone(skeleton: Skeleton3D, prefix: String) -> int:
	if skeleton == null:
		return -1
	for name in SPINE_BONES:
		var bone := skeleton.find_bone(prefix + name)
		if bone >= 0:
			return bone
	return -1

# The outline the body wears (CharacterVisual puts one material on every mesh of the model)
static func _outline_of(visual: CharacterVisual) -> Material:
	if visual == null or visual.model == null:
		return null
	for node in visual.model.find_children("*", "MeshInstance3D", true, false):
		var overlay := (node as MeshInstance3D).material_overlay
		if overlay:
			return overlay
	return null
