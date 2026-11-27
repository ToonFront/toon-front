class_name ArenaMap
extends MapDef
# A map of the Arena rung (GAME_DESIGN 10: about 40 x 45 m, 3-5 a side, the Quick modes, no rides). Beside MapDef's
# data it names the modes it is built for and the king of the hill's spots; it has no conquest flags. Its ground:
# level where units walk, cliffs behind the west, north and east walls, a beach down into the sea in the south.

## The cliffs: this high, risen over this run past a wall. The rise is measured as the distance outside the play
## rectangle, so the two corners are round: MapDef's plain max() of the two sides makes a crease the 1 m terrain
## collider misses by 0.8 m (map_terrain, first Arena build). The run sets the bend the collider's 1 m triangles
## must follow: a round corner bends along a cell's diagonal, so 4.5 m was still 0.41 m off; 7 m is 0.24 m at the
## worst cell centre of the whole mesh (0.13 m where map_terrain samples), inside its 25 cm.
const CLIFF_HEIGHT: float = 9.0
const CLIFF_RUN: float = 7.0
const BEACH_DROP: float = 1.6

## The Quick modes this map plays, its default first (MatchModes.modes_of). It is never in the conquest rotation.
@export var modes: Array[StringName] = [&"tdm", &"koth"]
## King of the hill: where the hill stands, in the order it moves (KingOfTheHillMode). On the middle line (x = 0),
## so neither camp is nearer to any of them.
@export var hill_spots: Array[Vector3] = []
## Tickets for a mode whose score runs at another pace than the default mode's (MatchMode.tickets); a mode not
## named here starts with `tickets`. Tuned by seeded sims to a 3-5 min match (PROGRESS.md, feature modes).
@export var mode_tickets: Dictionary = {}

func height(x: float, z: float) -> float:
	var past := Vector2(maxf(0.0, play_north - z), maxf(0.0, absf(x) - play_half_x)).length()
	return CLIFF_HEIGHT * smoothstep(0.0, CLIFF_RUN, past) - BEACH_DROP * smoothstep(play_south - 4.0, play_south + 6.5, z)
