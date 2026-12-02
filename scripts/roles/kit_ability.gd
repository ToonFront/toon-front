class_name KitAbility
extends Resource
# Feature kits: one ability of a role's kit (GAME_DESIGN 5 "Kits"): the gadget on button 2 (E) or the big moment on
# button 3 (Q). Data only, a sub-resource of data/roles/<role>.tres (RoleDef.gadget, RoleDef.moment). The rules that
# read it live in scripts/roles/kit_abilities.gd.

@export var id: StringName = &""
@export var display_name: String = ""
## The short text the HUD cell and the touch button show (3 letters at most)
@export var icon_text: String = ""
## What it does, one line (the deploy row, the HUD hint)
@export var hint: String = ""
## Gadget: seconds between two uses (0: a moment, which charges instead)
@export var cooldown: float = 0.0
## Moment: the charge points that fill it (kills, assists, captures, heals, spots, tool uses; KitCharge)
@export var charge: float = 0.0
## Lane kitfeel: what the button does in 2-4 words (its HUD cell); the line of at most 4 words its first uses show;
## the left hand's key pose while it is used (unit space, ZERO: none) and for how long
@export var verb: String = ""
@export var line: String = ""
@export var hand: Vector3 = Vector3.ZERO
@export var hand_seconds: float = 0.4

func is_moment() -> bool:
	return charge > 0.0
