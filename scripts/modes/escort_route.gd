class_name EscortRoute
extends RefCounted
# The escort cart's fixed route (GAME_DESIGN 10, Featured: Escort; M15 pulled forward by D22, feature escort). A route is
# a polyline on the ground; the cart stands at a distance `s` along it and nothing else, so it cannot leave it.
#
# The route is data, the same on every end: the Cove's was taken once from the cart's own navmesh (CartRoads, 1.5 m
# clear of every prop) from the blue camp's south gate (-58.5, -18) through flags A, B and C, resampled each metre
# with the floor found by a ray, then thinned to 26 points (0.2 m tolerance). 111 m long; the ramps up to and down from
# B are 26 deg, under the cart's 32 deg. Blue attacks west to east along it; Red attacks the mirror image (x -> -x),
# east to west, so both attacks meet the same ground (the map is mirrored west and east).

## The attackers' route a map plays Escort on, as Blue attacks it (west to east). One Small map (the brief: one map).
const ROUTES := {
	&"cove": [Vector3(-58.5, 0.0, -18.0), Vector3(-57.1, 0.0, -21.8), Vector3(-55.7, 0.0, -23.1), Vector3(-49.7, 0.0, -23.5),
		Vector3(-47.8, 0.0, -23.1), Vector3(-39.5, 0.0, -14.5), Vector3(-38.7, 0.0, -13.9), Vector3(-34.8, 0.0, -13.1),
		Vector3(-32.0, 0.05, -10.2), Vector3(-28.5, 0.05, -8.3), Vector3(-28.0, 0.05, -7.6), Vector3(-27.8, 0.05, -2.6),
		Vector3(-27.4, 0.05, -1.7), Vector3(-26.6, 0.05, -1.1), Vector3(-20.6, 0.0, 2.5), Vector3(-15.7, 0.09, 3.6),
		Vector3(-8.7, 3.46, 5.2), Vector3(-6.8, 3.8, 5.7), Vector3(8.2, 3.72, 6.3), Vector3(13.6, 1.12, 6.5),
		Vector3(14.5, 0.72, 6.2), Vector3(16.1, 0.0, 5.2), Vector3(20.3, 0.0, 2.6), Vector3(21.4, 0.0, 1.0),
		Vector3(23.9, 0.0, -5.6), Vector3(28.0, 0.0, -8.0)],
}
## Half the chord the cart's heading is read over (m): a corner of the polyline turns the cart over 4 m, not at once
const HEADING_CHORD: float = 2.0

var points: PackedVector3Array = PackedVector3Array()
var _cum: PackedFloat32Array = PackedFloat32Array() # distance along the route at each point

static func plays_on(map_id: StringName) -> bool:
	return ROUTES.has(map_id)

## The route `team` attacks along on a map (Blue: as stored; Red: the mirror image); null when the map has none
static func for_attack(map_id: StringName, team: int) -> EscortRoute:
	if not ROUTES.has(map_id):
		return null
	var route := EscortRoute.new()
	for p: Vector3 in ROUTES[map_id]:
		route.points.append(p if team == 0 else Vector3(-p.x, p.y, p.z))
	route._measure()
	return route

func _measure() -> void:
	_cum.resize(points.size())
	var total := 0.0
	for i in points.size():
		if i > 0:
			total += points[i].distance_to(points[i - 1])
		_cum[i] = total

func length() -> float:
	return _cum[_cum.size() - 1] if not _cum.is_empty() else 0.0

## The point at distance `s` along the route (clamped to its ends)
func at(s: float) -> Vector3:
	if points.is_empty():
		return Vector3.ZERO
	s = clampf(s, 0.0, length())
	var i := _segment(s)
	var span := _cum[i + 1] - _cum[i]
	return points[i].lerp(points[i + 1], (s - _cum[i]) / span if span > 0.0 else 0.0)

## The cart's yaw at `s` (forward is -Z, as every body in the game), along the chord from s - 2 m to s + 2 m
func yaw_at(s: float) -> float:
	var d := at(s + HEADING_CHORD) - at(s - HEADING_CHORD)
	return atan2(-d.x, -d.z)

## The flat unit vector to the left of the way the route runs at `s`
func side_at(s: float) -> Vector3:
	var d := at(s + HEADING_CHORD) - at(s - HEADING_CHORD)
	var flat := Vector3(d.x, 0.0, d.z).normalized()
	return Vector3(flat.z, 0.0, -flat.x)

## The distance along the route of the route's point nearest to `pos` (flat)
func nearest_s(pos: Vector3) -> float:
	var best := INF
	var best_s := 0.0
	for i in points.size() - 1:
		var a := Vector2(points[i].x, points[i].z)
		var b := Vector2(points[i + 1].x, points[i + 1].z)
		var p := Vector2(pos.x, pos.z)
		var ab := b - a
		var t := clampf((p - a).dot(ab) / ab.length_squared(), 0.0, 1.0) if ab.length_squared() > 0.0 else 0.0
		var d := p.distance_to(a + ab * t)
		if d < best:
			best = d
			best_s = lerpf(_cum[i], _cum[i + 1], t)
	return best_s

## How far `pos` stands off the route (flat metres)
func off_route(pos: Vector3) -> float:
	var on := at(nearest_s(pos))
	return Vector2(pos.x - on.x, pos.z - on.z).length()

## The distance along the route of each flag, in the order the attack meets them (the last is the route's end)
func checkpoints(flag_positions: Array) -> Array[float]:
	var out: Array[float] = []
	for p: Vector3 in flag_positions:
		out.append(nearest_s(p))
	out.sort()
	return out

func _segment(s: float) -> int:
	var lo := 0
	var hi := _cum.size() - 2
	while lo < hi:
		var mid := (lo + hi + 1) / 2
		if _cum[mid] <= s:
			lo = mid
		else:
			hi = mid - 1
	return lo
