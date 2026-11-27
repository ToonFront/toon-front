class_name PerkDef
extends Resource
# One team perk (GAME_DESIGN 6): picked when the crew reaches a level, on every unit of the team until the match
# ends. A minor perk (level 2) changes one number by 10 % or less, or adds a utility; a major perk (level 3) makes an
# ability behave differently. Never raw damage: no field here touches damage, fire rate, health or the burn.
# The files are data/perks/<id>.tres; PerkTable lists them. Every field left at its default changes nothing.

enum Tier { MINOR = 2, MAJOR = 3 } ## the crew level that offers the perk

@export var id: StringName = &""
@export var display_name: String = "Perk"
## One line on the pick card
@export var blurb: String = ""
@export var tier: Tier = Tier.MINOR

@export_group("Numbers (minor)")
## Reload time of every weapon (0.9 = 10 % faster)
@export var reload_time_scale: float = 1.0
## The bandage's cooldown after a use (0.9 = ready 10 % sooner)
@export var bandage_cooldown_scale: float = 1.0
## How fast the team's units take a flag (1.1 = 10 % faster)
@export var capture_rate_scale: float = 1.0

@export_group("Behaviours (major)")
## > 0: a bandage also heals every live teammate within this many metres (the same 40 HP over 3 s)
@export var bandage_share_radius: float = 0.0
## Damage no longer interrupts a running bandage
@export var bandage_holds_under_fire: bool = false
## A kill refills the weapon in the killer's hands at once (a reload under way ends)
@export var refill_on_kill: bool = false

## The numbers this perk changes, as {name: scale}; a scale of 1.0 is left out
func scales() -> Dictionary:
	var out := {}
	for key: String in ["reload_time_scale", "bandage_cooldown_scale", "capture_rate_scale"]:
		if not is_equal_approx(get(key), 1.0):
			out[key] = get(key)
	return out

## The behaviours this perk switches on (names of the behaviour fields)
func behaviours() -> Array[String]:
	var out: Array[String] = []
	if bandage_share_radius > 0.0:
		out.append("bandage_share_radius")
	if bandage_holds_under_fire:
		out.append("bandage_holds_under_fire")
	if refill_on_kill:
		out.append("refill_on_kill")
	return out
