class_name MapSpot
extends Resource
# A named place on a map: an ambient zone (sea, harbour, village ...) for sound and tools (MapDef.ambient_zones).

@export var name: StringName = &""
@export var position: Vector3 = Vector3.ZERO
## How far the place reaches (metres)
@export var radius: float = 10.0
