class_name RoleCombat
extends RefCounted
# D20 (GAME_DESIGN 5, decided 2026-11-22: "Job + home range"): each role's body and weapons. This table is
# the one source of these numbers. Feature roles applies them at spawn (HealthComponent.max_hp, the move scale, the two
# weapons); feature arms builds the weapons with these ids, and its role_matrix suite reads this table. Until feature arms
# is merged a weapon file may not exist: use weapon_or_null() and keep the unit's current weapon when it returns null.
# Change a number here only with design note (both lanes read it).

## Weapons by id: data/weapons/<id>.tres (weapon_path). Ids, not paths, because feature arms makes three of these files
const WEAPONS_DIR := "res://data/weapons/"
const BLUNDERBUSS := &"blunderbuss"
const PEPPERBOX := &"peashooter_smg"
const KEG_MORTAR := &"keg_mortar"
const LONG_RIFLE := &"long_rifle"
const PUG_PISTOL := &"pug_pistol"

## role id -> max health; move scale (walk and sprint); main weapon; sidearm; home range in metres (min, max): the
## bots' preferred fight distance, the out-of-range cue and the role_matrix bands
const TABLE := {
	&"boarder": {"health": 125.0, "move": 1.10, "primary": BLUNDERBUSS, "sidearm": PUG_PISTOL, "home": Vector2(0.0, 10.0)},
	&"cook": {"health": 100.0, "move": 1.00, "primary": PEPPERBOX, "sidearm": PUG_PISTOL, "home": Vector2(5.0, 20.0)},
	&"sapper": {"health": 110.0, "move": 0.90, "primary": KEG_MORTAR, "sidearm": PUG_PISTOL, "home": Vector2(15.0, 30.0)},
	&"lookout": {"health": 80.0, "move": 1.00, "primary": LONG_RIFLE, "sidearm": PUG_PISTOL, "home": Vector2(20.0, 50.0)},
}
## The lowest health of any role: no single shot or keg may do this much damage (GAME_DESIGN 7.1, D20)
## The ONE exception (the design owner's R2 of 2026-12-02, main's ruling R-3): the Long Rifle's FULL-CHARGE HEAD shot is a KO on
## every role (scripts/roles/rifle_charge.gd). Its full-charge body shot is 75, and the Spyglass Mark's 1.15x stops at 79.
## The SECOND named exception (main's ruling D-8): the Corsair's knife stab from BEHIND (the foe's back 120 deg) is a KO
## (scripts/roles/kit/knife.gd); from the front it does 60 (69 on a marked foe). There is no third.
const MIN_HEALTH: float = 80.0
## A crouched Lookout's sway and spread are multiplied by this ("steady when crouched")
const LOOKOUT_CROUCH_STEADY: float = 0.5

static func of(role: StringName) -> Dictionary:
	return TABLE.get(role, {})

static func weapon_path(weapon_id: StringName) -> String:
	return WEAPONS_DIR + String(weapon_id) + ".tres"

## The weapon's stats resource, or null while its file does not exist yet (keep the unit's current weapon then)
static func weapon_or_null(weapon_id: StringName) -> Resource:
	var path := weapon_path(weapon_id)
	return load(path) if String(weapon_id) != "" and ResourceLoader.exists(path) else null

## Whether a unit is crouched: feature moves owns crouch and exposes `crouching: bool` on BaseCharacter
static func is_crouched(unit: Object) -> bool:
	return unit != null and unit.get("crouching") == true
