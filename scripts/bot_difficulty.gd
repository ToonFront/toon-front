class_name BotDifficulty
extends Resource
# Everything that makes a bot easier or harder, in one place. data/bots/normal.tres holds the PRD section 6
# numbers; easy.tres and hard.tres are the same sheet with other values. GameManager hands one to every bot
# it spawns (the enemy team's follows the difficulty chosen in the pause menu).

@export var display_name: String = "Normal"

@export_group("Senses")
@export var engagement_range: float = 25.0 ## enemies farther than this are ignored (PRD 6)
@export var view_cone_deg: float = 115.0 ## full width of the cone the bot sees in (bot contract B2: 110-120, about a player's screen)
@export var awareness_radius: float = 9.0 ## inside this it notices an enemy on any side (footsteps)
@export var alert_seconds: float = 4.0 ## how long it stays alert to whoever just shot it
@export var reaction_time: Vector2 = Vector2(0.36, 0.5) ## min/max seconds from seeing a new target to the first shot (bot contract B1: 0.28 or more)

@export_group("Shooting")
@export var aim_error_radius: float = 0.35 ## metres of spherical noise round the aim point (PRD 6)
@export var head_aim_chance: float = 0.25 ## share of rounds aimed at the head instead of the centre of mass
@export var burst_rounds: Vector2i = Vector2i(3, 5)
@export var burst_pause: float = 0.3
@export var blazing_uses_per_second: float = 2.4 ## chance rate of lighting the Blazing Barrel while it is ready in a fight

@export_group("Movement")
@export var travel_speed_scale: float = 0.9
@export var retreat_speed_scale: float = 0.85
@export var combat_speed_scale: float = 0.6
@export var turn_rate_travel: float = 8.0
@export var turn_rate_combat: float = 10.0
@export var preferred_range: Vector2 = Vector2(8.0, 15.0) ## closes in beyond the far value, backs off inside the near one
@export var strafe_seconds: Vector2 = Vector2(0.8, 1.5)

@export_group("Tactics")
@export var retreat_below_hp: float = 30.0
@export var rejoin_above_hp: float = 65.0
@export var cover_use: float = 0.75 ## chance of running for cover when the magazine runs dry in a fight
@export var cover_search_radius: float = 10.0
@export var flank_chance: float = 0.3 ## chance of taking a side lane to a flag it does not hold
@export var hold_seconds: float = 3.0 ## how long it guards a flag it has just taken before moving on
