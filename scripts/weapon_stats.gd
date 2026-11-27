class_name WeaponStats
extends Resource
# One weapon's numbers. The .tres files in data/weapons/ are the only place a weapon is tuned:
# rules (PRD 3.2) in the first group, feel in the second. A weapon duplicates its stats when it enters the
# tree, so a buff or a test can change one gun without touching the others.

@export var display_name: String = "Weapon"

@export_group("Rules")
@export var damage_torso: float = 12.0
@export var damage_head: float = 18.0
@export var fire_rate: float = 10.0 ## rounds per second
@export var magazine_size: int = 30
@export var reload_time: float = 1.8
@export var is_automatic: bool = true
@export var max_range: float = 120.0
@export var base_spread_deg: float = 1.2
@export var max_spread_deg: float = 3.8
@export var bloom_shots: float = 10.0 ## continuous rounds until the cone is fully open
@export var spread_recovery_time: float = 0.25 ## seconds from full bloom back to rest after the trigger is released
## A round fired after this long without firing leaves exactly along the aim (cone 0); held fire keeps its bloom
## (GAME_DESIGN 7.2, combat report 4.2). The pause is never shorter than first_shot_refire_factor refire times, so a
## gun fired at its full rate (the pistol: one round every 0.29 s) never counts as paused. Too low: tapping is a laser
## at any rate. Too high: the first round never is.
@export var first_shot_pause_s: float = 0.25
@export var first_shot_refire_factor: float = 1.5

@export_group("Arms")
## D20 (GAME_DESIGN 5, scripts/arms/): the defaults keep a plain hitscan gun as it was
@export var pellets: int = 1 ## rays a trigger pull; more than one never gets a head bonus
@export var pellet_cone_deg: float = 0.0 ## the pellets' cone, full width
@export var falloff_points: PackedVector2Array = PackedVector2Array() ## (metres, damage share) knots; empty = none
@export var reload_one_by_one: bool = false ## reload_time is a shell; a shot stops the reload
@export var zoom: float = 1.0 ## the aimed view's magnification
@export var aim_time_s: float = 0.0 ## hip to aimed; 0 = the camera's own blend
@export var steady_when_crouched: bool = false ## cone times RoleCombat.LOOKOUT_CROUCH_STEADY while crouched
@export var lobbed: bool = false ## fires a keg along an arc (ArmsKeg), not a ray
@export var min_range: float = 0.0 ## a lobbed shot lands at least this far away
@export var flight_s: Vector2 = Vector2.ZERO ## a lobbed shot's flight time at min_range and at max_range
@export var blast_radius: float = 0.0 ## damage_torso at the centre falls to blast_edge_damage here, none past it
@export var blast_edge_damage: float = 0.0
@export var model_scene: PackedScene = null ## the model Arms.equip puts in the hand; null keeps the scene's own
@export var shot_sound: AudioStream = null ## null keeps the scene's own

@export_group("Feel")
@export var ads_spread_scale: float = 0.6 ## cone multiplier while the player aims down sights
@export var recoil_pitch_deg: float = 0.22 ## camera climb per round (player only)
@export var recoil_yaw_deg: float = 0.08 ## sideways wander per round, random sign
@export var recoil_max_deg: float = 2.2 ## the climb never builds past this
@export var recoil_recover_deg_per_s: float = 14.0
@export var kick_back_m: float = 0.05 ## how far the model jolts back in the hand per round
@export var shot_volume_db: float = -6.0
@export var tracer_color: Color = Color(1.0, 0.86, 0.35)

## The pause before an exact round, in seconds: the design's 0.25 s, or 1.5 refire times when that is longer
func first_shot_rest_s() -> float:
	return maxf(first_shot_pause_s, first_shot_refire_factor / maxf(0.01, fire_rate))
