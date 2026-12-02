class_name MapLight
extends Resource
# A light preset: one sun, the sky, fog, tone and the sea's colours. A map names one (MapDef.light); the map
# script puts it on the map's Sun, WorldEnvironment and sea at load. Presets live in data/maps/light/ and are
# shared: a new map picks noon or dusk, or copies one and changes numbers.

## Sky, ambient light, fog, glow, tonemap and colour adjustment (no SSAO, SSR, SDFGI or volumetric fog: lint)
@export var environment: Environment = null
## The sun's orientation: a directional light shines down its -Z, so basis.z points at the sun
@export var sun_basis: Basis = Basis.IDENTITY
@export var sun_color: Color = Color(1, 0.95, 0.84, 1)
@export var sun_energy: float = 0.95
## How far the sun's shadows reach from the camera (metres)
@export var shadow_max_distance: float = 95.0
## The lowest and highest sun this preset allows (degrees above the horizon; lint holds the sun inside it).
## Noon: 35 to 60, readable shadows. Dusk goes lower, for long warm light, and pays with longer shadows.
@export var sun_elevation_range: Vector2 = Vector2(35.0, 60.0)
## Sea shader uniforms (shaders/sea.gdshader; a missing key keeps the shader's default)
@export var sea_params: Dictionary = {}
## Ground shader uniforms the light changes (a tint at dusk); the map's own ground_params come after these
@export var ground_params: Dictionary = {}
## The sun's way over a match (presentation only, scripts/sky/sun_path.gd): from sun_basis it climbs x degrees (negative:
## sinks) and turns y degrees of compass bearing over sun_travel_s seconds of match time, then holds. Never leaves
## sun_elevation_range. Zero: the sun stands still.
@export var sun_travel: Vector2 = Vector2.ZERO
@export var sun_travel_s: float = 600.0
## The sun moves in steps of this many seconds of match time, so the shadow map's edges change in rare small jumps,
## not a crawl every frame (lane sky measured both: tools/sky/shimmer.gd)
@export var sun_step_s: float = 2.0
## Cloud shade (shaders/toon_light.gdshaderinc, sky_cloud_sun): how much of the sun a cloud takes (0 = no clouds; never
## the ambient), the size of a cloud in metres and the wind that drifts them (metres a second of match time, x and z)
@export var cloud_shade: float = 0.0
@export var cloud_size_m: float = 70.0
@export var cloud_wind: Vector2 = Vector2(1.4, 0.5)

## The sun's height above the horizon, in degrees
func sun_elevation_deg() -> float:
	return rad_to_deg(asin(clampf(sun_basis.z.normalized().y, -1.0, 1.0)))

## The sun's compass bearing, in degrees (0 = north, -Z; 90 = east, +X)
func sun_bearing_deg() -> float:
	var z := sun_basis.z
	return rad_to_deg(atan2(z.x, -z.z))

## A sun basis from its height above the horizon and its compass bearing (degrees; 0 = the sun stands in the
## north, -Z; 90 = in the east, +X). For a new preset: print the result and paste it into the .tres.
static func basis_toward(elevation_deg: float, bearing_deg: float) -> Basis:
	var e := deg_to_rad(elevation_deg)
	var b := deg_to_rad(bearing_deg)
	var to_sun := Vector3(sin(b) * cos(e), sin(e), -cos(b) * cos(e))
	return Basis.looking_at(-to_sun, Vector3.UP)

## Puts the preset on a map's nodes. Any argument may be null.
func apply(sun: DirectionalLight3D, world_environment: WorldEnvironment, sea: ShaderMaterial, ground: ShaderMaterial) -> void:
	if sun:
		sun.transform.basis = sun_basis
		sun.light_color = sun_color
		sun.light_energy = sun_energy
		sun.shadow_enabled = true
		sun.shadow_bias = 0.05
		sun.shadow_normal_bias = 1.4
		sun.shadow_blur = 0.9
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
		sun.directional_shadow_blend_splits = false
		sun.directional_shadow_max_distance = shadow_max_distance
	if world_environment and environment:
		world_environment.environment = environment
	if sea:
		for key: String in sea_params:
			sea.set_shader_parameter(key, sea_params[key])
		if sun:
			# a directional light shines down its -Z: the way to the sun is +Z
			sea.set_shader_parameter("sun_dir", sun.global_transform.basis.z if sun.is_inside_tree() else sun_basis.z)
	if sun:
		SkyDriver.attach(self, sun, sea) # the sun's way and the clouds over the match (scripts/sky/sky_driver.gd)
	if ground:
		for key: String in ground_params:
			ground.set_shader_parameter(key, ground_params[key])
