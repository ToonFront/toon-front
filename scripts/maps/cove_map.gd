class_name CoveMap
extends MapDef
# Smuggler's Cove's ground (data/maps/cove.tres). West to east mirrored (the function reads |x|):
#   - the inner 120 x 70 m is level ground at 0, as it always was, with Lighthouse Hill in it (flag B on top);
#   - a lane with low dunes runs along the north, under a cliff that closes the map;
#   - the south is a beach that slopes under the sea.
# Inside the keep (|x| <= 80, z from -49 to 46: every post of the ground a unit can stand on, the walls are at
# 79.5, -48.5 and 45.5) the expressions are the ones the map shipped with (scripts/terrain.gd before maps came from
# data): the same numbers in give the same bits out, so every seeded match plays as it did.
# Past the keep the map is a place, not a box (feature covemap, 2026-11-25):
#   - north: a cliff whose foot steps back up to 6 m behind a rock shelf, 6.7 to 12 m high, down to the sea at both ends;
#   - west and east: the sea. A bank drops into the water at the wall, and sea stacks stand in it;
#   - south: groynes, low sand bars that run 5 m out into the sea.
# The ground past the keep is given on the 1 m posts of the mesh (`_post`), and height() between the posts is the
# mesh's own triangles. Two rules keep the navigation mesh inside the walls as it was (tests/suites/cove_frames.gd
# checks both): the first posts past the keep's north, west and east sides stand 1.3 m or more above or below the
# keep's edge (too steep to walk, as the cliff's foot was), and the groynes stay under 35 degrees (the sea bed in
# the south was walkable and still is).

## Lighthouse Hill: a cone frustum, 3.8 m high, 25 degrees: a unit runs up it from any side
const HILL_CENTRE := Vector2(0.0, 6.0)
const HILL_TOP_RADIUS: float = 8.0
const HILL_FOOT_RADIUS: float = 16.0
const HILL_HEIGHT: float = 3.8
const CLIFF_HEIGHT: float = 9.0
## The keep: the ground here is the shipped expression (see the head of this file)
const KEEP_X: int = 80
const KEEP_NORTH: int = -49
const KEEP_SOUTH: int = 46
## The sea bed past the shore
const SEA_BED: float = -1.6
## The first post past the keep stands at least this far above or below the keep's edge
const SEAM_STEP: float = 1.3
## Rock points on the west and east shore: [first z, last z] of each. In plan each is a half ellipse on the wall that
## reaches up to 6 m out, highest in its middle (a lobe, not a slab); between them the bank drops into the water
const STACKS: Array[Vector2i] = [Vector2i(-49, -40), Vector2i(-23, -12), Vector2i(12, 22), Vector2i(37, 50)]
## Sea stacks standing free in the water: (z, posts out from the keep's edge, radius); kept off z -3..13 (the shore
## by the bases stays open sea) and off the mesh's rim
const ISLETS: Array[Vector3] = [Vector3(-31.0, 4.6, 2.4), Vector3(31.0, 5.0, 2.1), Vector3(-6.0, 5.4, 1.8)]
## The north cliff's end past the keep's corner, post by post outwards (1 = the cliff, 0 = the sea bed)
const CORNER_PROFILE: Array[float] = [1.0, 0.92, 0.8, 0.62, 0.4, 0.18, 0.0, 0.0, 0.0]
## The groynes of the south beach: |x| of each crest (two carry the piers), 3.5 m to each side, 5 m out
## The north cliff's bays: (first |x|, last |x|, metres the foot steps back). Between them the headlands stand at the
## wall. A step, not a wave: the 3 m contour of a slow wave or of evenly growing steps reads as one straight wall
## (frame_probe's 2 m tolerance), so each flat stays under 13 m and each step is 2 m or more.
const BAYS: Array[Vector3i] = [Vector3i(7, 11, 4), Vector3i(12, 16, 5), Vector3i(24, 29, 5), Vector3i(30, 34, 4), Vector3i(41, 47, 5), Vector3i(48, 52, 3), Vector3i(58, 64, 4)]

const GROYNES: Array[float] = [10.0, 30.0, 50.0, 66.0]
const GROYNE_HALF_WIDTH: float = 3.5
const GROYNE_CREST: float = -0.31

var _posts := PackedFloat32Array()
var _posts_wide: int = 0
var _posts_north: int = 0
var _posts_deep: int = 0

## terrain.gd: the height-map collider covers the keep's posts; past it the collider is the mesh's own faces, which
## cut the west cells as height() does (mirrored), so the collider is the height function on the cliffs too
func collider_keep() -> Rect2i:
	return Rect2i(-KEEP_X, KEEP_NORTH, 2 * KEEP_X, KEEP_SOUTH - KEEP_NORTH)

func height(x: float, z: float) -> float:
	var ax := absf(x)
	if ax <= KEEP_X and z >= KEEP_NORTH and z <= KEEP_SOUTH:
		return _shipped(x, z)
	# past the keep: the two triangles of the mesh's cell (terrain.gd: posts a, b, c and b, d, c)
	var px := floori(ax)
	var pz := floori(z)
	var fx := ax - px
	var fz := z - pz
	if fx == 0.0 and fz == 0.0:
		return _post_at(px, pz)
	var b := _post_at(px + 1, pz)
	var c := _post_at(px, pz + 1)
	if fx + fz <= 1.0:
		var a := _post_at(px, pz)
		return a + (b - a) * fx + (c - a) * fz
	var d := _post_at(px + 1, pz + 1)
	return d + (c - d) * (1.0 - fx) + (b - d) * (1.0 - fz)

# The ground as the map shipped with it
func _shipped(x: float, z: float) -> float:
	var ax := absf(x)
	# Lighthouse Hill
	var h := HILL_HEIGHT * clampf((HILL_FOOT_RADIUS - Vector2(x - HILL_CENTRE.x, z - HILL_CENTRE.y).length()) / (HILL_FOOT_RADIUS - HILL_TOP_RADIUS), 0.0, 1.0)
	# low dunes in the north lane (none on the inner ground, none under the cliff's foot)
	var lane := smoothstep(36.5, 39.5, -z) * (1.0 - smoothstep(44.5, 47.5, -z))
	h += lane * (0.28 * sin(ax * 0.37 + 0.6) * sin(z * 0.45 + 1.3) + 0.12 * sin(ax * 0.91) * sin(z * 1.07))
	# the cliffs: north, and behind both districts
	h += CLIFF_HEIGHT * maxf(smoothstep(-play_north, -play_north + 4.5, -z), smoothstep(play_half_x, play_half_x + 4.5, ax))
	# the beach: down under the sea in the south (the cliffs at its two ends stand on it)
	h -= 1.6 * smoothstep(41.5, 52.0, z)
	return h

# A post from the table (built once: the posts cost more than the shipped expression); past the mesh the rim goes on
func _post_at(px: int, pz: int) -> float:
	if _posts.is_empty():
		_posts_wide = mesh_max.x + 2
		_posts_north = mesh_min.y - 1
		_posts_deep = mesh_max.y - mesh_min.y + 3
		_posts.resize(_posts_wide * _posts_deep)
		for iz in _posts_deep:
			for ix in _posts_wide:
				_posts[iz * _posts_wide + ix] = _post(mini(ix, mesh_max.x), clampi(_posts_north + iz, mesh_min.y, mesh_max.y))
	return _posts[clampi(pz - _posts_north, 0, _posts_deep - 1) * _posts_wide + mini(px, _posts_wide - 1)]

# The ground at a post (px = |x|), in metres
func _post(px: int, pz: int) -> float:
	if px <= KEEP_X and pz >= KEEP_NORTH and pz <= KEEP_SOUTH:
		return _shipped(px, pz)
	if pz < KEEP_NORTH:
		var cliff := _cliff(mini(px, KEEP_X), KEEP_NORTH - pz)
		return cliff if px <= KEEP_X else lerpf(SEA_BED, cliff, CORNER_PROFILE[mini(px - KEEP_X, 8)])
	if px <= KEEP_X:
		return _groyne(px, pz)
	# the west and east shore
	var out := mini(px - KEEP_X, 8)
	var edge := _shipped(KEEP_X, clampi(pz, KEEP_NORTH, mesh_max.y))
	# never under the sea bed: the bake's grid starts at the lowest point, so a deeper hole moves every nav vertex
	var bank := maxf(minf(maxf(-1.0 - 0.3 * (out - 1), SEA_BED), edge - SEAM_STEP - 0.1), SEA_BED)
	for islet in ISLETS:
		var d := Vector2(px - KEEP_X - islet.y, pz - islet.x).length()
		if d < islet.z:
			return maxf(bank, SEA_BED + (5.4 + 0.8 * sin(islet.x)) * smoothstep(islet.z, islet.z * 0.45, d))
	for stack in STACKS:
		if pz >= stack.x and pz <= stack.y:
			var u := (pz - (stack.x + stack.y) * 0.5) / ((stack.y - stack.x) * 0.5 + 0.5)
			var lobe := sqrt(maxf(1.0 - u * u, 0.0))
			var reach := 1.0 + 5.2 * lobe * (0.8 + 0.2 * sin(pz * 0.9))
			var rock := SEA_BED + (2.2 + 4.6 * lobe) * (0.82 + 0.18 * sin(pz * 1.3 + out * 0.9)) * smoothstep(reach + 0.5, reach * 0.45, out)
			if out == 1:
				return maxf(rock, edge + SEAM_STEP + 0.1)
			return maxf(rock, bank)
	return bank

# The north cliff `north` posts behind the keep's edge, at |x| = px: a rock shelf, then the face
func _cliff(px: int, north: int) -> float:
	var ends := smoothstep(68.0, 80.0, px)
	var shelf := _shipped(px, KEEP_NORTH) + 2.1 + 0.25 * sin(px * 0.5)
	var top := lerpf(9.6 + 1.9 * cos(px * 0.11) + 1.0 * cos(px * 0.31 + 0.8), shelf + 0.9, ends)
	# a bay's outer columns are 2 m shallower: its corners are cut, not square
	var back := _bay(px)
	if back > 0 and (_bay(px - 1) == 0 or _bay(px + 1) == 0):
		back = maxi(back - 2, 1)
	if north <= back:
		return shelf + 0.03 * north
	return shelf + (top - shelf) * smoothstep(0.0, 3.0, north - back)

# How far the cliff's foot steps back at |x| = px (0 on a headland)
func _bay(px: int) -> int:
	for bay in BAYS:
		if px >= bay.x and px <= bay.y:
			return bay.z
	return 0

# The south beach past the keep: the shipped beach, lifted into a low bar at each groyne
func _groyne(px: int, pz: int) -> float:
	var beach := _shipped(px, pz)
	var lift := 0.0
	var out := float(pz - KEEP_SOUTH)
	for crest in GROYNES:
		var off := absf(px - crest)
		if off < GROYNE_HALF_WIDTH:
			lift = maxf(lift, (0.5 + 0.5 * cos(PI * off / GROYNE_HALF_WIDTH)) * smoothstep(0.3, 1.8, out) * (1.0 - smoothstep(4.5, 8.5, out)))
	return maxf(beach, lerpf(beach, GROYNE_CREST, lift))
