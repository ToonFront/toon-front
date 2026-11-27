class_name HeroArms
extends RefCounted
# Every gun is its faction's hero prop (2026-11-23): a skin names its own model of any weapon, by RoleCombat
# weapon id, in CharacterSkin.weapon_models; the old smg_model_path / pistol_model_path still name the SMG's and the
# pistol's. A skin without an entry keeps today's model: the weapon's model_scene, else the scene's own.
# The three ways a weapon is given call dress(): CharacterVisual at spawn, RoleBody.arm and Arms.equip, in any order.
#
# The model is art. Hitscan rounds start at the weapon mount (ShotLine), never at MuzzlePoint; the tracer and the
# flash do start there (WeaponBase.shot_resolved, WeaponFX). The keg is the one rule that leaves the muzzle, so a skin's
# own model of a weapon that has a kit model_scene keeps the kit's muzzle as its launch point: a marine keg and a
# smuggler keg land on the same spot from the same aim (launch_point).
#
# Weapons are untyped here (Node): naming WeaponBase or the character classes from a file the visual loads closes
# a load cycle (trap #106). The meta names below are Arms.ID_META and RoleBody.META_WORN; hero_arms checks they match.

const ARMS_ID_META := &"arms_id" ## Arms.ID_META
const ROLE_WORN_META := &"role_weapon" ## RoleBody.META_WORN: the weapon file a role slot wears
const ID_META := &"hero_id" ## the weapon id the model was last dressed for
const MODEL_META := &"hero_model" ## the file of the model the weapon wears
const LAUNCH_META := &"hero_launch" ## the kit model's muzzle, in the weapon's own space (keg rules)

static var _kit_muzzles := {} # kit scene path -> its MuzzlePoint position in the scene's space (null: none)

## The model `skin` wears for weapon `id`: its weapon_models entry, else its old SMG / pistol field; "" when it names
## none (or the file is missing), and the weapon keeps today's model
static func model_path(skin: Resource, id: StringName) -> String:
	if skin == null:
		return ""
	var models: Dictionary = skin.get("weapon_models") if skin.get("weapon_models") is Dictionary else {}
	var path: String = models.get(id, models.get(String(id), ""))
	if path == "":
		path = skin.get("smg_model_path") if id == &"peashooter_smg" else skin.get("pistol_model_path") if id == &"pug_pistol" else ""
	return path if path != "" and ResourceLoader.exists(path) else ""

## The weapon id a weapon node holds: the last one dressed or given, else its scene's (peashooter_smg, pug_pistol)
static func weapon_id(weapon: Node) -> StringName:
	for key: StringName in [ID_META, ARMS_ID_META]:
		if weapon.has_meta(key):
			return weapon.get_meta(key)
	if weapon.has_meta(ROLE_WORN_META):
		return StringName(String(weapon.get_meta(ROLE_WORN_META)).get_file().get_basename())
	return StringName(weapon.scene_file_path.get_file().get_basename())

## Puts the model `skin` wears for weapon `id` in `weapon`'s hand (id "": the one it holds; skin null: its unit's).
## Nothing changes when that model is already worn, or when neither the skin nor the stats name one.
static func dress(weapon: Node, id: StringName = &"", skin: Resource = null) -> void:
	if weapon == null or not weapon.has_method("swap_model"):
		return
	if id == &"":
		id = weapon_id(weapon)
	if skin == null:
		skin = skin_of(weapon)
	weapon.set_meta(ID_META, id)
	var stats: Resource = weapon.get("stats")
	var kit: PackedScene = stats.get("model_scene") if stats else null
	var own := model_path(skin, id)
	var scene: PackedScene = load(own) as PackedScene if own != "" else kit
	if scene == null:
		return
	if own != "" and kit != null and kit.resource_path != own:
		weapon.set_meta(LAUNCH_META, _kit_muzzle(kit))
	elif weapon.has_meta(LAUNCH_META):
		weapon.remove_meta(LAUNCH_META)
	if weapon.get_meta(MODEL_META, "") == scene.resource_path:
		return
	var scene_hold: Node3D = weapon.get_node_or_null("Hold")
	weapon.swap_model(scene)
	weapon.set_meta(MODEL_META, scene.resource_path)
	_support_grip(weapon.get("hold"), scene_hold)

## The scene of the skin's unit, or null
static func skin_of(weapon: Node) -> Resource:
	var above := weapon.get_parent()
	while above and above.get("visual") == null:
		above = above.get_parent()
	var visual: Object = above.get("visual") if above else null
	return visual.get("skin") if visual else null

## Where a keg leaves `weapon` as drawn (world space): the kit model's muzzle when a skin's own model is worn, else
## MuzzlePoint. Art only: the rules start a keg at ArmsKeg.muzzle_of
static func launch_point(weapon: Node3D) -> Vector3:
	if weapon.has_meta(LAUNCH_META) and weapon.get_meta(LAUNCH_META) is Vector3:
		return weapon.to_global(weapon.get_meta(LAUNCH_META))
	var muzzle: Node3D = weapon.get("muzzle_point")
	return muzzle.global_position if muzzle else weapon.global_position

## Where a keg leaves `weapon`, in the weapon's own space, with the model at rest: the kit's muzzle under a skin's own
## model, else the worn scene's own MuzzlePoint, else MuzzlePoint as it sits now. The rules read this (ArmsKeg.muzzle_of),
## so it never follows the kick or the reload tilt WeaponFX gives the model: the lean server draws neither.
static func launch_local(weapon: Node3D) -> Vector3:
	if weapon.has_meta(LAUNCH_META) and weapon.get_meta(LAUNCH_META) is Vector3:
		return weapon.get_meta(LAUNCH_META)
	var worn: String = weapon.get_meta(MODEL_META, "")
	if worn != "":
		var scene: PackedScene = null if _kit_muzzles.has(worn) else load(worn) as PackedScene
		var at: Variant = _kit_muzzles.get(worn) if scene == null else _kit_muzzle(scene)
		if at is Vector3:
			return at
	var muzzle: Node3D = weapon.get("muzzle_point")
	if muzzle == null:
		return Vector3.ZERO
	var t := muzzle.transform
	var up := muzzle.get_parent() as Node3D
	while up and up != weapon:
		t = up.transform * t
		up = up.get_parent() as Node3D
	return t.origin

static func _kit_muzzle(kit: PackedScene) -> Variant:
	if not _kit_muzzles.has(kit.resource_path):
		var gun := kit.instantiate() as Node3D
		var muzzle := gun.find_child("MuzzlePoint", true, false) as Node3D if gun else null
		var at: Variant = null
		if muzzle:
			var t := muzzle.transform
			var up := muzzle.get_parent() as Node3D
			while up:
				t = up.transform * t # the scene root's own transform too: the weapon wears it as its Model
				up = up.get_parent() as Node3D if up != gun else null
			at = t.origin
		_kit_muzzles[kit.resource_path] = at
		if gun:
			gun.free()
	return _kit_muzzles[kit.resource_path]

# A one-handed model (a hero pistol: RightGrip only) in a weapon whose own scene holds it with two hands keeps the
# scene's support hand: the scene's LeftGrip, placed against the model's RightGrip as it sat against the scene's.
static func _support_grip(hold: Node3D, scene_hold: Node3D) -> void:
	if hold == null or scene_hold == null or hold == scene_hold or hold.get_node_or_null("LeftGrip") != null:
		return
	var right := hold.get_node_or_null("RightGrip") as Node3D
	var scene_right := scene_hold.get_node_or_null("RightGrip") as Node3D
	var scene_left := scene_hold.get_node_or_null("LeftGrip") as Node3D
	if right == null or scene_right == null or scene_left == null:
		return
	var left := Marker3D.new()
	left.name = "LeftGrip"
	hold.add_child(left)
	left.transform = right.transform * scene_right.transform.affine_inverse() * scene_left.transform
