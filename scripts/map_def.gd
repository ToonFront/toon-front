class_name MapDef
extends Resource
# One map as data: everything the match, the bots, the shaders, the tools and the tests need to know about a map
# that is not geometry. The geometry is the scene (`scene`): terrain, buildings, cover, walls, scenery.
# One file a map: data/maps/<id>.tres. The registry (scripts/map_registry.gd) lists them in rotation order.
#
# The ground is one pure function, height(x, z). This base class has a plain one (level ground, cliffs behind the
# walls, a beach into the sea in the south); a map with hills gives its .tres its own script that overrides it
# (scripts/maps/<id>_map.gd). The terrain mesh, its collider, the map script and the checks all ask that function.
#
# West and east are mirrored (x -> -x) by rule: one half of every number below is enough to describe both sides,
# and the checks (tests/suites/static_lint.gd) hold the map to it.

@export var id: StringName = &""
@export var display_name: String = ""
## One line: what the map is, for a menu or a store page
@export_multiline var pitch: String = ""
## The map's scene: its root carries scripts/map_root.gd
@export_file("*.tscn") var scene: String = ""

@export_group("Bounds")
## Where units can go: the boundary walls stand on these lines (metres). West/east: |x| up to play_half_x.
@export var play_half_x: float = 79.5
@export var play_north: float = -48.5
@export var play_south: float = 45.5
## The terrain mesh and its collider cover this rectangle, one vertex a metre (x, z)
@export var mesh_min: Vector2i = Vector2i(-88, -58)
@export var mesh_max: Vector2i = Vector2i(88, 56)
## The most triangles the terrain mesh may have
@export var triangle_budget: int = 45000
## The sea's surface (metres). The beach runs under it; the sea shader's foam follows the waterline.
@export var sea_level: float = -0.6

@export_group("Objectives")
## The three conquest flags, A B C west to east. A capture point node is made or moved to each at load.
@export var flags: Array[MapFlag] = []
## Where each team spawns and respawns while it holds no flag: small plain camps (PRD 3.3)
@export var blue_camp: Vector3 = Vector3(-70.0, 0.05, 0.0)
@export var red_camp: Vector3 = Vector3(70.0, 0.05, 0.0)
@export var camp_radius: float = 6.0
## Tickets each side starts with (PRD 4): the match-length knob a map tunes for its size
@export var tickets: int = 165
## The two side lanes run along z = +flank_lane_z and -flank_lane_z: a flanking bot heads there first
@export var flank_lane_z: float = 24.0
## How often this map's scripted commanders think, in seconds (lowest, highest; scripts/command/scripted_commander.gd
## draws each interval between the two). Tuned a map: it is the knob that set the map's blue/red balance over the
## six seeds of the simulated matches (sim_targets.winner_blue) once both teams had a commander.
@export var commander_think: Vector2 = Vector2(2.0, 4.0)

@export_group("Look")
## Sun, sky, fog and sea colours: a preset in data/maps/light/
@export var light: MapLight = null
## Ground shader uniforms for this map (shaders/ground.gdshader; a missing key keeps the shader's default)
@export var ground_params: Dictionary = {}
## Whether the ground casts shadows. A hill or a cliff over the play area needs it (the Cove's hill, the Knoll); on
## a level map switch it off: the terrain is 36,000 triangles drawn again in each of the sun's four shadow
## cascades, a third of a view's primitive budget, for shadows nobody can see.
@export var ground_casts_shadows: bool = true
## Named places for ambient sound and tools: harbour, village, beach, sea ... (name, position, radius)
@export var ambient_zones: Array[MapSpot] = []
## Named places the world's gags may use (feature slapstick): crab_west, barrel_east, awning_west ... Each stands on dry,
## open ground inside the play bounds (the Cove's frame suite checks it); a map without gags leaves it empty
@export var gag_spots: Array[MapSpot] = []

@export_group("Checks")
## Ground rectangles (x, z, width, depth) the test suites stand units in: nothing may be built on them
@export var test_spots: Array[Rect2] = []
## A rectangle around the middle (half width, half depth) where the west/east footprint mirror is not checked
## (the Cove's old quay, whose pier and bastion differ by design); zero = the whole map is checked
@export var mirror_exempt_half: Vector2 = Vector2.ZERO
## The map is a headland (sea on three or four sides): static_lint then checks the sea is in sight from every flag on
## at least two sides, and that the geometry agrees (3 or more sea sides). Said by the map, never guessed from terrain.
@export var headland: bool = false
## Design targets for the simulated matches (tests/suites/sim_match.gd metric -> Vector2(lowest, highest))
@export var sim_targets: Dictionary = {}

## Height of the ground at a point, in metres. Pure: the same numbers in, the same number out. Mirrored: reads |x|.
## The plain map: level at 0, cliffs behind the west, east and north walls, a beach down into the sea in the south.
func height(x: float, z: float) -> float:
	var ax := absf(x)
	var h := 9.0 * maxf(smoothstep(-play_north, -play_north + 4.5, -z), smoothstep(play_half_x, play_half_x + 4.5, ax))
	h -= 1.6 * smoothstep(play_south - 4.0, play_south + 6.5, z)
	return h

## The steepest slope of the ground at a point, in degrees (from the height function, 0.25 m apart)
func slope_deg(x: float, z: float) -> float:
	var dx := (height(x + 0.25, z) - height(x - 0.25, z)) / 0.5
	var dz := (height(x, z + 0.25) - height(x, z - 0.25)) / 0.5
	return rad_to_deg(atan(Vector2(dx, dz).length()))

## The walkable area as a rectangle (x, z)
func bounds() -> Rect2:
	return Rect2(-play_half_x, play_north, play_half_x * 2.0, play_south - play_north)

## A team's camp: BaseCharacter.Team.BLUE (0) or RED (1)
func camp(team: int) -> Vector3:
	return blue_camp if team == 0 else red_camp

func flag(flag_id: StringName) -> MapFlag:
	for f in flags:
		if f.id == flag_id:
			return f
	return null

func ambient_zone(zone_name: StringName) -> MapSpot:
	for zone in ambient_zones:
		if zone.name == zone_name:
			return zone
	return null

func gag_spot(spot_name: StringName) -> MapSpot:
	for spot in gag_spots:
		if spot.name == spot_name:
			return spot
	return null

## Area a player at 5 v 5 (PRD 3.2 wants 1,300 to 2,000 m2)
func area_per_player(players: int = 10) -> float:
	return bounds().get_area() / float(players)
