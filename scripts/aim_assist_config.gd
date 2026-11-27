class_name AimAssistConfig
extends Resource
# Every number of the touch controls and the aim assist, in one place (data/aim_assist.tres). Each one says what
# the game feels like when it is too high, because that is how you find the right value: raise it until that
# happens, then back off.
# The assist never fires and never bends a bullet. It only changes how the camera turns.

@export_group("Who gets the assist")
## Touch screens. The mouse never gets any assist: there is no switch for it.
@export var for_touch: bool = true
## A gamepad (none is wired yet)
@export var for_gamepad: bool = false

@export_group("Target choice")
## Enemies farther than this are ignored. Too high: the view drags on specks at the far end of the map.
@export var range_m: float = 45.0
## The assist is at full strength up to this distance and fades to nothing at range_m.
## Too high: sniping across the map feels as sticky as a fight at arm's length.
@export var full_strength_m: float = 22.0
## Half-angle of the window around the crosshair in which a target counts, in degrees.
## Too high: the crosshair is slowed by enemies you are not looking at, and turning past a group feels like mud.
@export var window_deg: float = 9.0
## Inside this half-angle the assist is at full strength; between it and window_deg it fades out.
## Too high: the edge of the window is a wall you feel instead of a slope.
@export var inner_deg: float = 2.5
## Scoring: one metre of distance counts as this many degrees off the crosshair (nearer wins a tie).
@export var distance_weight_deg_per_m: float = 0.03
## A new target must score this share better than the current one to take over.
## Too high: the assist stays on a unit you have clearly aimed away from. Too low: it flickers between two.
@export_range(0.0, 0.9) var hysteresis: float = 0.25
## A target hidden by cover is left alone for this long before its line of sight is tried again
@export var blocked_seconds: float = 0.25

@export_group("Friction: the look slows down on a target")
## Look speed at the centre of the window, from the hip (1 = no friction).
## Too LOW (strong friction): you cannot sweep across an enemy to aim at the next one; it feels like glue.
@export_range(0.1, 1.0) var friction_hip: float = 0.62
## The same while aiming down sights. Stronger than the hip: the player has said "I am aiming now".
@export_range(0.1, 1.0) var friction_ads: float = 0.42

@export_group("Adhesion: the view follows a target while you give input")
## Share of the target's motion across the view that the camera takes, from the hip.
## Too high: the game aims for you; strafing past an enemy turns your head, and players call it a cheat.
@export_range(0.0, 1.0) var adhesion_hip: float = 0.3
## The same while aiming down sights
@export_range(0.0, 1.0) var adhesion_ads: float = 0.5
## The camera never turns faster than this from adhesion, in degrees per second.
## Too high: a unit that runs across your nose yanks the view.
@export var adhesion_cap_deg_per_s: float = 35.0
## Adhesion works only while the player moves or looks, and for this long after the last input.
## Too high: the view keeps drifting after the thumbs have stopped, which reads as the game moving by itself.
@export var input_grace_s: float = 0.12

@export_group("Aim pull: one small turn when the aim button goes down")
## Only a target within this half-angle of the crosshair is pulled to. Too high: aiming snaps to things you did not mean.
@export var pull_cone_deg: float = 5.0
## The pull never turns the view more than this. Too high: a visible snap; the player sees the game aim.
@export var pull_max_deg: float = 3.0
## Share of the angle to the target that the pull covers (1 = lands on it, if the cap allows)
@export_range(0.0, 1.0) var pull_share: float = 0.75
## How long the pull takes. Too high: the view slides after the press. Too low: it pops.
@export var pull_seconds: float = 0.14

@export_group("Per weapon")
## Strength of friction and adhesion per weapon (by its display name; a weapon not listed gets 1).
## A slow, precise weapon wants less help than a spray weapon.
@export var weapon_strength: Dictionary = {"Pug Pistol": 0.8}

@export_group("Touch look and move")
## Radians of turn for a millimetre of thumb travel, at a medium drag speed.
## Too high: tiny corrections overshoot. Too low: a full turn needs two swipes.
@export var look_rad_per_mm: float = 0.06
## The response curve: a drag slower than slow_mm_per_s turns at slow_gain (precise), one faster than
## fast_mm_per_s at fast_gain (a flick), smoothly in between.
## slow_gain too high: fine aim jitters. fast_gain too high: a flick spins you past the target.
@export var slow_gain: float = 0.55
@export var fast_gain: float = 1.7
@export var slow_mm_per_s: float = 25.0
@export var fast_mm_per_s: float = 320.0
## Up and down turn this much slower than left and right (thumbs are sloppier vertically)
@export_range(0.2, 1.0) var pitch_ratio: float = 0.75
## The move stick: full deflection at this many millimetres from where the thumb landed
@export var stick_radius_mm: float = 11.0
## Share of the stick's radius that does nothing. Too high: the unit starts late. Too low: a resting thumb creeps.
@export_range(0.0, 0.5) var stick_dead_zone: float = 0.18
## The left share of the screen where a touch starts the move stick (the rest looks)
@export_range(0.2, 0.6) var move_side: float = 0.42

@export_group("Touch layout")
## Diameter of the fire button and of the other buttons, in millimetres on the glass. Never under 9.
@export var fire_button_mm: float = 15.0
@export var button_mm: float = 11.0
## Gap between a control and the safe area's edge, and between two controls
@export var margin_mm: float = 4.0
## The HUD and the controls are drawn this much larger on a screen shorter than small_screen_mm
@export var small_screen_ui_scale: float = 1.3
@export var small_screen_mm: float = 85.0

@export_group("Rendering on a touch device")
## 3D render scale while touch is in use (1 = native). Lower it after measuring on a real phone.
@export_range(0.4, 1.0) var touch_render_scale: float = 1.0

## The smallest control the layout will make, whatever the numbers above say (millimetres)
const MIN_CONTROL_MM: float = 9.0

func strength_for(weapon_name: String) -> float:
	return float(weapon_strength.get(weapon_name, 1.0))
