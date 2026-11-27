class_name LighthouseMap
extends MapDef
# Lighthouse Point's ground (data/maps/lighthouse.tres): a rocky headland at dusk. West to east mirrored (|x|):
#   - the Knoll: a plateau 5 m up in the middle north, the lighthouse and the keeper's yard on it (flag B);
#     its sides curve smoothly from the foot to the rim (30 degrees at the steepest), so a unit runs up it from
#     any side and the 1 m terrain collider stays within centimetres of the function (a sharp rim does not);
#   - two level shelves west and east of it: the marine bastion (flag A) and the smugglers' wharf (C), their
#     squares open to the south quay, where the sea starts;
#   - the camps stand on low bluffs (1 m) at the west and east ends;
#   - a heath lane with low swells runs between the Knoll and the north shore;
#   - it is a headland: past every wall the ground falls as a rocky shore into the sea within a few metres, so
#     the sea is in sight on every side (the walls themselves stay invisible colliders).

## The Knoll: a round plateau around its centre (x, z), its side a smoothstep from the foot to the rim
const KNOLL_CENTRE := Vector2(0.0, -14.0)
const KNOLL_TOP_RADIUS: float = 12.0
const KNOLL_FOOT_RADIUS: float = 25.0
const KNOLL_HEIGHT: float = 5.0
## The camps' bluffs rise this much between |x| 48 and 56
const BLUFF_HEIGHT: float = 1.0
## The rocky shore: past a wall the ground falls this far over this run (45 degrees at the steepest: rock), its
## corners rounded (a sharp crease makes the 1 m terrain collider miss the function by half a metre)
const SHORE_DROP: float = 4.0
const SHORE_RUN: float = 6.0

func height(x: float, z: float) -> float:
	var ax := absf(x)
	var knoll := (KNOLL_FOOT_RADIUS - Vector2(x - KNOLL_CENTRE.x, z - KNOLL_CENTRE.y).length()) / (KNOLL_FOOT_RADIUS - KNOLL_TOP_RADIUS)
	var h := KNOLL_HEIGHT * smoothstep(0.0, 1.0, knoll)
	h += BLUFF_HEIGHT * smoothstep(48.0, 56.0, ax)
	# the heath: low swells in the north lane, none on the Knoll's foot or under the cliff
	var heath := smoothstep(37.0, 39.0, -z) * (1.0 - smoothstep(42.0, 44.0, -z))
	h += heath * 0.22 * sin(ax * 0.31 + 0.4) * sin(z * 0.5 + 0.9)
	# how far past the walls a point is (0 inside the play area): the shore falls from the wall's foot
	var past := Vector2(maxf(0.0, maxf(play_north - z, z - play_south)), maxf(0.0, ax - play_half_x)).length()
	h -= SHORE_DROP * smoothstep(0.0, SHORE_RUN, past)
	return h
