class_name MapFlag
extends Resource
# One conquest flag of a map (MapDef.flags). The map script makes or moves a CapturePoint node to it at load.

## alpha, bravo or charlie: the HUD, the ground shader and the tests know the flags by these
@export var id: StringName = &"alpha"
## The name the HUD shows, e.g. "Pier Outpost"
@export var name: String = ""
## The badge letter: A, B, C
@export var short_name: String = "A"
## Where the pole stands, on the ground (y = the terrain's height there)
@export var position: Vector3 = Vector3.ZERO
## The flag's set piece: the point a player at the pole should look at to know where they are (a gatehouse, a
## bell tower, a market arcade). The shot list frames it (tools/map_kit/map_shots.gd) and static_lint checks it is
## in sight from the pole. Zero: none named (the shots look at the middle of the map).
@export var set_piece: Vector3 = Vector3.ZERO
## The capture zone's radius. Today it must equal CapturePoint.CAPTURE_RADIUS (the zone's shape is in its scene).
@export var radius: float = 7.5
