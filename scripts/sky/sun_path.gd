class_name SunPath
extends RefCounted
# The sun's way over a match (lane sky, 2026-12-01). Presentation only: a pure function of the match second and the
# preset, so the server, every client and a replay show the same sun at the same second. The sim never reads it.
# From the preset's own sun (the adopted look, at second 0) the sun climbs or sinks sun_travel.x degrees and turns
# sun_travel.y degrees of bearing over sun_travel_s seconds, in steps of sun_step_s seconds, then holds.
# The turn is a rotation of the authored basis (about the world's up and the sun's own horizontal axis), so the
# shadow map's roll never jumps at the first step.

## The match second the sun shows at `match_s`: the start of its step
static func step_time(light: MapLight, match_s: float) -> float:
	var t := maxf(match_s, 0.0)
	return floorf(t / light.sun_step_s) * light.sun_step_s if light.sun_step_s > 0.0 else t

## How far along its way the sun is at `match_s` (0 at the start, 1 at the end of its travel)
static func progress(light: MapLight, match_s: float) -> float:
	if light.sun_travel == Vector2.ZERO or light.sun_travel_s <= 0.0:
		return 0.0
	return clampf(step_time(light, match_s) / light.sun_travel_s, 0.0, 1.0)

## The sun's basis at `match_s` (a directional light shines down its -Z, so basis.z points at the sun)
static func basis_at(light: MapLight, match_s: float) -> Basis:
	var p := progress(light, match_s)
	if p <= 0.0:
		return light.sun_basis
	var e0 := light.sun_elevation_deg()
	var rise := clampf(e0 + light.sun_travel.x * p, light.sun_elevation_range.x, light.sun_elevation_range.y) - e0
	var b := light.sun_basis.orthonormalized()
	var flat := Vector3(b.z.x, 0.0, b.z.z)
	if flat.length() > 0.001 and absf(rise) > 0.0:
		b = Basis(flat.normalized().cross(Vector3.UP).normalized(), deg_to_rad(rise)) * b
	# a turn about the world's up by -a moves the bearing by +a (map_light.gd basis_toward: x = sin b, z = -cos b)
	return Basis(Vector3.UP, deg_to_rad(-light.sun_travel.y * p)) * b

## The sun's height above the horizon at `match_s`, in degrees
static func elevation_at(light: MapLight, match_s: float) -> float:
	return rad_to_deg(asin(clampf(basis_at(light, match_s).z.normalized().y, -1.0, 1.0)))

## Where the clouds have drifted at `match_s` (metres; the shader adds it to the ground point)
static func cloud_offset(light: MapLight, match_s: float) -> Vector2:
	return -light.cloud_wind * maxf(match_s, 0.0)
