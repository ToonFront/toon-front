class_name BotBounds
extends RefCounted
# Bots stay inside the active map's play rect (MapDef: the boundary walls stand on its lines). The navmesh reaches
# past the walls (the Arena's beach), so a route point snapped there, the B8 watchdog's jump to it, or a role's
# range push into a wall could put a bot outside the map (quick_modes "nobody leaves the map", feature botwire step 1).
# BotBrain._on_navmesh routes every bot route point through snap(); the watchdog and RoleBot.keep_range ask here too.

## A body's radius (0.4 m) and some room: a point this far inside a wall line can be stood on without touching it
const MARGIN: float = 0.75

## The point moved inside the play rect, less MARGIN (x and z; the height stays)
static func clamp_xz(p: Vector3) -> Vector3:
	var d := MapRegistry.active()
	return Vector3(clampf(p.x, -d.play_half_x + MARGIN, d.play_half_x - MARGIN), p.y,
		clampf(p.z, d.play_north + MARGIN, d.play_south - MARGIN))

## Whether the point lies inside the play rect less MARGIN (`slack` metres of tolerance)
static func inside(p: Vector3, slack: float = 0.0) -> bool:
	var d := MapRegistry.active()
	return absf(p.x) <= d.play_half_x - MARGIN + slack and p.z >= d.play_north + MARGIN - slack \
		and p.z <= d.play_south - MARGIN + slack

## The walkable point nearest to `point` inside the play rect (the rect wins where the navmesh runs on past a wall)
static func snap(nav_map: RID, point: Vector3) -> Vector3:
	var p := NavigationServer3D.map_get_closest_point(nav_map, clamp_xz(point))
	return p if inside(p, 0.01) else clamp_xz(p)

## A wish velocity with no part toward a wall the unit stands within two MARGINs of
static func keep_in(pos: Vector3, wish: Vector3) -> Vector3:
	var d := MapRegistry.active()
	var edge := MARGIN * 2.0
	if (wish.x > 0.0 and pos.x > d.play_half_x - edge) or (wish.x < 0.0 and pos.x < -d.play_half_x + edge):
		wish.x = 0.0
	if (wish.z > 0.0 and pos.z > d.play_south - edge) or (wish.z < 0.0 and pos.z < d.play_north + edge):
		wish.z = 0.0
	return wish
