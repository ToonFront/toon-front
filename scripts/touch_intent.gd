class_name TouchIntent
extends RefCounted
# What the player's thumbs ask for, in the words the game already uses. The touch layer writes it, Player reads
# it where it reads the keyboard and mouse. Nothing else knows that a touch screen exists.

## True while a touch screen is in use. False: Player ignores this object and reads keyboard and mouse only.
var active: bool = false
## The move stick: x right, y back (like Input.get_vector), length 0..1
var move: Vector2 = Vector2.ZERO
var fire_held: bool = false
var aim_held: bool = false
# One-shot presses: set by the touch layer, taken (and cleared) by Player on its next physics frame
var fire_pressed: bool = false
var jump: bool = false
var reload: bool = false
var bandage: bool = false
var blazing: bool = false
var swap_weapon: bool = false
var roll: bool = false # the dodge roll (scripts/moves); the touch HUD's button comes with M5's kit buttons
var crouch: bool = false # the crouch toggle's state (scripts/moves): a touch button flips it; not a one-shot

## Reads a one-shot and clears it
func take(what: StringName) -> bool:
	var was: bool = get(what)
	set(what, false)
	return was

func release_all() -> void:
	move = Vector2.ZERO
	fire_held = false
	for what: StringName in [&"fire_pressed", &"jump", &"reload", &"bandage", &"blazing", &"swap_weapon", &"roll"]:
		set(what, false)
