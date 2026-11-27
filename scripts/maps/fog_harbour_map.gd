class_name FogHarbourMap
extends MapDef
# Fog Harbour's ground (data/maps/fog_harbour.tres): a walled fort town on an island at a river mouth, on a misty
# morning. West to east mirrored (|x|):
#   - level ground everywhere units walk: a town of tight streets needs no hill;
#   - two river arms run north to south at |x| = RIVER_X, one between each camp's bank and the town. An arm is a
#     shallow channel a unit wades through (1 m deep, the water to the knee), 9 m from lip to lip, its sides one
#     smooth curve (18 degrees at the steepest), so the 1 m terrain collider follows it within centimetres;
#   - a bridge kit piece stands IN the channel on its centre line: its deck is BRIDGE_DECK (1 m) above its origin,
#     so RIVER_DEPTH must stay 1 m and RIVER_HALF half the deck's 9 m (tools/world_kit/props.py);
#   - north and south the ground falls as a shore into the sea past the walls (the rivers' mouths); west and east
#     the base map's cliffs close the map behind the camps.

## The middle of each river arm, and half its width from lip to lip
const RIVER_X: float = 45.0
const RIVER_HALF: float = 4.5
## How deep the channel is on its centre line: the bridges' deck height
const RIVER_DEPTH: float = 1.0
## The cliffs behind the camps: this high over this run (65 degrees at the steepest; a shorter run bends faster than
## the 1 m terrain collider can follow: 9 m over 4.5 m was 30 cm off at the cliff's top edge)
const CLIFF_HEIGHT: float = 9.0
const CLIFF_RUN: float = 6.0
## The shore: past the north and south walls the ground falls this far over this run
const SHORE_DROP: float = 4.0
const SHORE_RUN: float = 6.0

func height(x: float, z: float) -> float:
	var ax := absf(x)
	var h := -RIVER_DEPTH * smoothstep(RIVER_HALF, 0.0, absf(ax - RIVER_X))
	var shore := smoothstep(0.0, SHORE_RUN, maxf(0.0, maxf(play_north - z, z - play_south)))
	h += CLIFF_HEIGHT * smoothstep(play_half_x, play_half_x + CLIFF_RUN, ax)
	h -= SHORE_DROP * shore
	return h
