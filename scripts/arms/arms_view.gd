class_name ArmsView
extends RefCounted
# The aimed view of a D20 weapon (GAME_DESIGN 5): the long rifle zooms 2.5x and takes 0.35 s from hip to aimed. The
# camera rig asks here; a weapon that sets neither field keeps the rig's own aimed fov and blend time.

static func held_stats(rig: Node) -> WeaponStats:
	var unit := rig.get_parent() as BaseCharacter if rig else null
	return unit.current_weapon.stats if unit and unit.current_weapon and unit.current_weapon.stats else null

## The aimed fov: `zoom` times the magnification of `base_fov` (tan of the half angle), else the rig's `ads_fov`
static func aimed_fov(rig: Node, base_fov: float, ads_fov: float) -> float:
	var s := held_stats(rig)
	if s == null or s.zoom <= 1.0:
		return ads_fov
	return rad_to_deg(2.0 * atan(tan(deg_to_rad(base_fov) * 0.5) / s.zoom))

## Seconds from hip to aimed
static func aim_time(rig: Node, default_s: float) -> float:
	var s := held_stats(rig)
	return s.aim_time_s if s and s.aim_time_s > 0.0 else default_s
