class_name Arms
extends RefCounted
# How a unit gets a D20 weapon (GAME_DESIGN 5; feature roles calls this at spawn with RoleCombat's ids). Every D20
# behaviour (pellets, falloff, the keg, zoom, crouch steady) is a WeaponStats field, so a weapon node becomes another
# weapon by taking a private copy of that weapon's stats, a fresh magazine and the model the stats name.

## Makes `weapon` the weapon `what` names: a RoleCombat weapon id (StringName), a res:// path or a WeaponStats.
## False (and the weapon unchanged) when there is no such weapon yet.
## The weapon node's meta that names the RoleCombat id it holds (ArmsRangeCue reads it: equipped stats are a copy)
const ID_META := &"arms_id"

static func equip(weapon: WeaponBase, what: Variant) -> bool:
	var source: Resource = what as WeaponStats if what is WeaponStats else null
	if what is StringName:
		source = RoleCombat.weapon_or_null(what)
	elif what is String:
		source = load(what) if ResourceLoader.exists(what) else null
	if weapon == null or not source is WeaponStats:
		return false
	weapon.set_meta(ID_META, StringName(source.resource_path.get_file().get_basename()))
	weapon.stats = (source as WeaponStats).duplicate() as WeaponStats
	weapon.reset_state() # a full magazine of the new weapon
	HeroArms.dress(weapon, weapon.get_meta(ID_META)) # the unit's skin's own model of it, else the stats' model_scene
	ArmsSound.bind(weapon) # its own shot, or the scene's own back
	if weapon.stats.lobbed and weapon.get_node_or_null("ArcPreview") == null:
		weapon.add_child(ArmsArcPreview.new()) # the arc shown while aiming; it frees itself when the weapon changes again
	return true
