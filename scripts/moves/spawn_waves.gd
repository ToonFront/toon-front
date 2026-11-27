class_name SpawnWaves
extends RefCounted
# Respawn in waves (GAME_DESIGN 7.4, PRD 3.3): one wave every 5 s of match time, at the home camp or a safe held flag.
# A dead unit waits at least MIN_WAIT_S and comes back on the next wave after that: 6 to 11 s, 8.5 s on average,
# which is the fixed delay the match length was tuned with (GameManager.RESPAWN_DELAY, 7-9 minute matches), so the
# waves group the dead without moving the length of a match. Deaths a few seconds apart come back together.

const WAVE_S: float = 5.0
## GameManager.RESPAWN_DELAY (8.5) less half a wave: the mean wait stays 8.5 s (the suite checks the sum)
const MIN_WAIT_S: float = 6.0
## A held flag is a spawn point only with no living enemy this near (PRD 3.3: "a contested flag cannot be
## reinforced by magic")
const SAFE_RADIUS_M: float = 15.0

## The match time at which a unit that died at `death_time` comes back
static func respawn_time(death_time: float) -> float:
	return ceilf((death_time + MIN_WAIT_S) / WAVE_S - 0.0001) * WAVE_S

## No living enemy of `team` within SAFE_RADIUS_M of `spot` (on the ground plane)
static func is_safe(spot: Node3D, team: BaseCharacter.Team) -> bool:
	var at := Vector2(spot.global_position.x, spot.global_position.z)
	for node in spot.get_tree().get_nodes_in_group("characters"):
		var unit := node as BaseCharacter
		if unit and unit.team != team and not unit.health_component.is_dead \
				and at.distance_to(Vector2(unit.global_position.x, unit.global_position.z)) < SAFE_RADIUS_M:
			return false
	return true
