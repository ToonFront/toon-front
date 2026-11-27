extends RefCounted
# Own view (feature ownview, 2026-11-24): how much of the local player's own screen its own body, props and weapon cover.
# A mask pass on the CPU through the real camera: every own mesh is skinned with the skeleton's current pose (the
# body, a garment) or placed by its node (the role prop, the gun), projected with the camera's own transform, FOV and
# near plane, and rasterized into a grid. Never a guess from bone positions. tools/snapshot_ownview.gd checks this
# mask against a GPU mask of the same frame.
#
# Screen units: x and y in half screen heights from the crosshair (y up). With Godot's KEEP_HEIGHT camera the own
# pixels in these units are the same at every aspect: one raster on the widest screen serves every device; only the
# screen's and the aim box's width change. The numbers, per aspect:
#   box    share of the AIM BOX (BOX_W of the width x BOX_H of the height, round the crosshair) that own pixels cover
#   ring   the own pixel nearest the crosshair, in % of the screen height (exact, from the triangles); < RING_PCT = hit
#   screen share of the whole screen that own pixels cover

const ASPECTS: Array[String] = ["16:9", "16:10", "19.5:9"]
const ASPECT_OF := {"16:9": 16.0 / 9.0, "16:10": 1.6, "19.5:9": 19.5 / 9.0}
const WIDEST: float = 19.5 / 9.0
const BOX_W: float = 0.20
const BOX_H: float = 0.30
const RING_PCT: float = 4.0
## Grid rows over the screen height; the columns follow the widest aspect
const GRID_H: int = 240
## Mask bits: which kind of own mesh covers a pixel
const BIT_BODY: int = 1
const BIT_PROP: int = 2
const BIT_GUN: int = 4
const BIT_OTHER: int = 8

var grid_w: int = int(ceil(WIDEST * GRID_H))
var mask := PackedByteArray()
## Clearance of the nearest own triangle to the crosshair, in screen-height units (half heights * 0.5)
var nearest: float = INF
## the same, counting the dithered meshes too, and the gun alone (solid or dithered): main's gun-ring bar
var nearest_all: float = INF
var nearest_gun: float = INF
## A mesh under the own-view lens (scripts/own_view.gd, own_lens > 0) is rasterized with its kind bit shifted up by
## DITHERED: in the zone each of its pixels counts at the lens's kept share there (lens_weight: 0 inside the aim ring,
## 1 from LENS_OUT on, the shader's smoothstep between), and it is left out of the solid ring; everywhere else (the
## shoulder quadrant, the screen, the body floor) it counts in full. `lens` is the strongest lens met.
const DITHERED: int = 4
const LENS_IN: float = 0.04 # shaders/own_dither.gdshaderinc OWN_LENS_IN / OUT, in screen heights
const LENS_OUT: float = 0.12
var lens: float = 0.0
var lens_out: float = LENS_OUT # the widest own_lens_out of the lensed body and prop meshes (OwnView sets one value on them)
var gun_lens_out: float = 0.0 # the gun's own_lens_out (item 7: the gun's alpha fade has its own width); 0: as lens_out
var gun_floor: float = 0.0 # the gun outline's own_alpha_floor (item 7): the gun's rim never counts below it
## Triangles dropped because a corner lay behind the near plane (the camera inside a mesh): reported, never hidden
var clipped: int = 0
## The last rasterize's camera (inverse) and focal factor, for project()
var _inv := Transform3D()
var _f: float = 1.0

## Every own mesh drawn with `unit` by the current camera: visible, on a layer the camera draws, not top level (an effect that flies free), not under an "FX" node (the
## muzzle flash), not a flat PlaneMesh (the contact blob on the ground under the feet). The body, a garment, the role
## prop, the drawn gun, anything a later lane hangs on the unit.
static func own_meshes(unit: Node3D) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	var cam := unit.get_viewport().get_camera_3d() if unit.is_inside_tree() else null
	for node in unit.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null or mi.mesh is PlaneMesh or not mi.is_visible_in_tree() or mi.top_level or _under_fx(mi, unit):
			continue
		if cam != null and mi.layers & cam.cull_mask == 0:
			continue # the current camera does not draw it (OwnView's short-arm cull)
		out.append(mi)
	return out

static func _under_fx(node: Node, top: Node) -> bool:
	var at := node.get_parent()
	while at != null and at != top:
		if at.name == &"FX":
			return true
		at = at.get_parent()
	return false

static func kind_bit(mi: MeshInstance3D, unit: Node3D) -> int:
	if mi.skin != null:
		return BIT_BODY
	var path := String(unit.get_path_to(mi))
	if path.contains("RoleProp"):
		return BIT_PROP
	if path.contains("WeaponHolder"):
		return BIT_GUN
	return BIT_OTHER

## Every own mesh as [world vertices, triangle indices, kind bit, name]: the skinned ones on the CPU with the
## skeleton's current pose. `opacity_of` (optional, Callable(mi) -> float) drops a mesh drawn at 0.
func world_tris(unit: Node3D) -> Array:
	var out: Array = []
	lens = 0.0
	lens_out = 0.0 # the lensed meshes' own_lens_out (a crouch lens may be narrower than LENS_OUT); LENS_OUT when none set one
	gun_lens_out = 0.0
	gun_floor = 0.0
	for mi in own_meshes(unit):
		var skeleton: Skeleton3D = mi.get_node_or_null(mi.skeleton) as Skeleton3D if mi.skin else null
		var xf := mi.global_transform
		for s in mi.mesh.get_surface_count():
			var arrays := _arrays(mi, s)
			var verts: PackedVector3Array = arrays[0]
			var world: PackedVector3Array
			if skeleton:
				world = _skinned(mi, skeleton, verts, arrays[2], arrays[3], xf)
			else:
				world = xf * verts
			var bit := kind_bit(mi, unit)
			out.append([world, arrays[1], bit << (DITHERED if _dithered(mi, bit == BIT_GUN) else 0), mi.name])
	return out

func _dithered(mi: MeshInstance3D, gun: bool = false) -> bool:
	var mat := mi.get_active_material(0) as ShaderMaterial
	var strength = mat.get_shader_parameter(&"own_lens") if mat else null
	if strength == null or float(strength) <= 0.0:
		return false
	lens = maxf(lens, float(strength))
	var out = mat.get_shader_parameter(&"own_lens_out")
	if out != null and gun:
		gun_lens_out = maxf(gun_lens_out, float(out))
		var outline := mi.material_overlay as ShaderMaterial
		var fl = outline.get_shader_parameter(&"own_alpha_floor") if outline else null
		if fl != null:
			gun_floor = maxf(gun_floor, float(fl))
	elif out != null:
		lens_out = maxf(lens_out, float(out))
	return true

## The share of a lensed pixel the shader keeps at grid pixel (x, y)
## (gun: the gun's width, gun_lens_out). A pixel of a lensed gun and a lensed body counts at the larger share (mask_weight).
func lens_weight(x: int, y: int, gun: bool = false) -> float:
	var r := Vector2(x + 0.5 - grid_w * 0.5, y + 0.5 - GRID_H * 0.5).length() / GRID_H
	var out := gun_lens_out if gun and gun_lens_out > 0.0 else (lens_out if lens_out > 0.0 else LENS_OUT)
	return lerpf(1.0, smoothstep(LENS_IN, out, r), lens)

## The kept share of a pixel with mask bits m that has only lensed kinds on it
func mask_weight(m: int, x: int, y: int) -> float:
	const NOT_GUN := BIT_BODY | BIT_PROP | BIT_OTHER
	var w := lens_weight(x, y) if m & NOT_GUN << DITHERED else 0.0
	return maxf(w, gun_weight(x, y)) if m & BIT_GUN << DITHERED else w

## A lensed gun pixel's kept share: its fade, and on the gun's rim (a 4-neighbour without the gun) the outline copy's
## share over the fade (shaders/own_dither.gdshaderinc own_outline_alpha: none inside the aim ring). One grid pixel is
## 3-4.5 screen pixels, wider than the 2.5 px outline: the rim count errs high.
const RING_EASE: float = 0.02 # own_dither.gdshaderinc OWN_RING_EASE
func gun_weight(x: int, y: int) -> float:
	var w := lens_weight(x, y, true)
	var r := Vector2(x + 0.5 - grid_w * 0.5, y + 0.5 - GRID_H * 0.5).length() / GRID_H
	var line := gun_floor * (1.0 - w) * smoothstep(LENS_IN, LENS_IN + RING_EASE, r)
	if line <= 0.0:
		return w
	const GUN := BIT_GUN | BIT_GUN << DITHERED
	var i := y * grid_w + x
	var rim := x == 0 or x == grid_w - 1 or y == 0 or y == GRID_H - 1 \
		or not (mask[i - 1] & GUN and mask[i + 1] & GUN and mask[i - grid_w] & GUN and mask[i + grid_w] & GUN)
	return w + line * (1.0 - w) if rim else w

var _cache: Dictionary = {}

func _arrays(mi: MeshInstance3D, s: int) -> Array:
	var key := "%d:%d" % [mi.mesh.get_instance_id(), s]
	if not _cache.has(key):
		var a := mi.mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX] if a[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		if idx.is_empty():
			for i in verts.size():
				idx.append(i)
		var bones: PackedInt32Array = a[Mesh.ARRAY_BONES] if a[Mesh.ARRAY_BONES] != null else PackedInt32Array()
		var weights: PackedFloat32Array = a[Mesh.ARRAY_WEIGHTS] if a[Mesh.ARRAY_WEIGHTS] != null else PackedFloat32Array()
		_cache[key] = [verts, idx, bones, weights]
	return _cache[key]

static func _skinned(mi: MeshInstance3D, skeleton: Skeleton3D, verts: PackedVector3Array, bones: PackedInt32Array, weights: PackedFloat32Array, xf: Transform3D) -> PackedVector3Array:
	var mats: Array[Transform3D] = []
	for b in mi.skin.get_bind_count():
		var bone := mi.skin.get_bind_bone(b)
		if bone < 0:
			bone = skeleton.find_bone(mi.skin.get_bind_name(b))
		mats.append(xf * skeleton.get_bone_global_pose(bone) * mi.skin.get_bind_pose(b))
	var world := PackedVector3Array()
	world.resize(verts.size())
	var per := bones.size() / maxi(1, verts.size())
	for v in verts.size():
		var p := Vector3.ZERO
		var at := v * per
		for k in per:
			var wgt := weights[at + k]
			if wgt > 0.0:
				p += (mats[bones[at + k]] * verts[v]) * wgt
		world[v] = p
	return world

## Rasterizes `tris` (world_tris) through a camera at `cam` (Camera3D.get_camera_transform()) with a vertical FOV.
## Fills `mask`, `nearest` and `clipped`.
func rasterize(tris: Array, cam: Transform3D, fov_deg: float, near: float) -> void:
	mask = PackedByteArray()
	mask.resize(grid_w * GRID_H)
	nearest = INF
	nearest_all = INF
	nearest_gun = INF
	clipped = 0
	var inv := cam.affine_inverse()
	var f := 1.0 / tan(deg_to_rad(fov_deg) * 0.5)
	_inv = inv
	_f = f
	var half := GRID_H * 0.5
	var cx := grid_w * 0.5
	var ring_px := RING_PCT * 0.01 * GRID_H * 2.0 # search a little wider than the ring for the exact distance
	for entry in tris:
		var view: PackedVector3Array = inv * (entry[0] as PackedVector3Array)
		var idx: PackedInt32Array = entry[1]
		var bit: int = entry[2]
		var pts := PackedVector2Array()
		pts.resize(view.size())
		var behind := PackedByteArray()
		behind.resize(view.size())
		for v in view.size():
			var p := view[v]
			if -p.z < near:
				behind[v] = 1
				continue
			var k := f / -p.z
			pts[v] = Vector2(cx + p.x * k * half, half - p.y * k * half)
		for t in range(0, idx.size(), 3):
			var i0 := idx[t]
			var i1 := idx[t + 1]
			var i2 := idx[t + 2]
			if behind[i0] + behind[i1] + behind[i2] > 0:
				clipped += 1
				continue
			var a := pts[i0]
			var b := pts[i1]
			var c := pts[i2]
			var lo_x := minf(a.x, minf(b.x, c.x))
			var hi_x := maxf(a.x, maxf(b.x, c.x))
			var lo_y := minf(a.y, minf(b.y, c.y))
			var hi_y := maxf(a.y, maxf(b.y, c.y))
			if hi_x < 0.0 or lo_x > grid_w or hi_y < 0.0 or lo_y > GRID_H:
				continue
			if lo_x < cx + ring_px and hi_x > cx - ring_px and lo_y < half + ring_px and hi_y > half - ring_px:
				var d := _distance(Vector2(cx, half), a, b, c)
				nearest_all = minf(nearest_all, d)
				if bit & (BIT_GUN | BIT_GUN << DITHERED):
					nearest_gun = minf(nearest_gun, d)
				if bit < 1 << DITHERED:
					nearest = minf(nearest, d)
			_fill(a, b, c, lo_x, hi_x, lo_y, hi_y, bit)

func _fill(a: Vector2, b: Vector2, c: Vector2, lo_xf: float, hi_xf: float, lo_yf: float, hi_yf: float, bit: int) -> void:
	var lo_x := maxi(0, int(floorf(lo_xf - 0.5)))
	var hi_x := mini(grid_w - 1, int(ceilf(hi_xf - 0.5)))
	var lo_y := maxi(0, int(floorf(lo_yf - 0.5)))
	var hi_y := mini(GRID_H - 1, int(ceilf(hi_yf - 0.5)))
	if lo_x > hi_x or lo_y > hi_y:
		return
	var area := (b - a).cross(c - a)
	if absf(area) < 1e-9:
		return
	var sgn := signf(area)
	for sy in range(lo_y, hi_y + 1):
		var py := sy + 0.5
		var row := sy * grid_w
		for sx in range(lo_x, hi_x + 1):
			var p := Vector2(sx + 0.5, py)
			if (b - a).cross(p - a) * sgn >= 0.0 and (c - b).cross(p - b) * sgn >= 0.0 and (a - c).cross(p - c) * sgn >= 0.0:
				mask[row + sx] |= bit

# Distance in grid px from `o` to the triangle abc (0 inside)
static func _distance(o: Vector2, a: Vector2, b: Vector2, c: Vector2) -> float:
	var area := (b - a).cross(c - a)
	if absf(area) > 1e-9:
		var sgn := signf(area)
		if (b - a).cross(o - a) * sgn >= 0.0 and (c - b).cross(o - b) * sgn >= 0.0 and (a - c).cross(o - c) * sgn >= 0.0:
			return 0.0
	return minf(_seg(o, a, b), minf(_seg(o, b, c), _seg(o, c, a)))

static func _seg(o: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var len2 := ab.length_squared()
	var t := 0.0 if len2 < 1e-12 else clampf((o - a).dot(ab) / len2, 0.0, 1.0)
	return o.distance_to(a + ab * t)

## The numbers of the last raster at one aspect: {box, box_body, box_prop, box_gun, ring_pct, ring_hit, screen} and,
## split by `body_side` (the screen side the own body is framed on: -1 left, the right-shoulder camera; +1 right):
##   quad       own share of the SHOULDER QUADRANT: the aim box's lower quadrant on the body side
##   zone       own share of the TARGET ZONE: the rest of the box (all above the crosshair line, the far lower quadrant)
##   zone_body / zone_prop / zone_gun   the same per kind (a pixel of two kinds counts for both)
##   prop_above prop pixels inside the box above the crosshair line (grid px)
##   body_quad / body_far   body pixels in the shoulder quadrant / the far lower quadrant (proves the side is right)
func numbers(aspect: String, body_side: float = -1.0) -> Dictionary:
	var asp: float = ASPECT_OF[aspect]
	var half := GRID_H * 0.5
	var cx := grid_w * 0.5
	var bw := BOX_W * asp * half # box half-width in px (screen width = 2 * asp * half)
	var bh := BOX_H * half
	var bx0 := int(round(cx - bw))
	var bx1 := int(round(cx + bw))
	var by0 := int(round(half - bh))
	var by1 := int(round(half + bh))
	var n := 0
	var by_bit := {BIT_BODY: 0, BIT_PROP: 0, BIT_GUN: 0, BIT_OTHER: 0}
	var zone_bit := {BIT_BODY: 0.0, BIT_PROP: 0.0, BIT_GUN: 0.0, BIT_OTHER: 0.0}
	var zone := 0.0
	var zone_own := 0.0 # all but the gun: the body, the prop and the worn rigid meshes (a hat)
	var quad := 0
	var quad_px := 0
	var prop_above := 0
	var prop_dither := 0
	var body_quad := 0
	var body_far := 0
	for y in range(by0, by1):
		var row := y * grid_w
		var lower := y + 0.5 > half
		for x in range(bx0, bx1):
			var in_quad := lower and (x + 0.5 - cx) * body_side > 0.0
			if in_quad:
				quad_px += 1
			var m := mask[row + x]
			if m == 0:
				continue
			n += 1
			for bit in by_bit:
				if m & (bit | bit << DITHERED):
					by_bit[bit] += 1
			if in_quad:
				quad += 1
				if m & (BIT_BODY | BIT_BODY << DITHERED):
					body_quad += 1
			else:
				var w := 1.0 if m & 15 else mask_weight(m, x, y)
				zone += w
				const NOT_GUN := BIT_BODY | BIT_PROP | BIT_OTHER
				zone_own += 1.0 if m & NOT_GUN else (lens_weight(x, y) if m & NOT_GUN << DITHERED else 0.0)
				for bit in zone_bit:
					if m & bit:
						zone_bit[bit] += 1.0
					elif m & bit << DITHERED:
						zone_bit[bit] += gun_weight(x, y) if bit == BIT_GUN else lens_weight(x, y)
				if lower and m & (BIT_BODY | BIT_BODY << DITHERED):
					body_far += 1
			if not lower and (m & BIT_PROP or m & BIT_PROP << DITHERED and lens_weight(x, y) > 0.5): # more than half drawn
				prop_above += 1
			elif not lower and m & BIT_PROP << DITHERED:
				prop_dither += 1
	var box_px := float((bx1 - bx0) * (by1 - by0))
	var zone_px := maxf(1.0, box_px - quad_px)
	var sx0 := int(round(cx - asp * half))
	var sx1 := int(round(cx + asp * half))
	var clear := 0
	for y in GRID_H:
		clear += mask.slice(y * grid_w + sx0, y * grid_w + sx1).count(0)
	var screen_px := float((sx1 - sx0) * GRID_H)
	var ring := nearest / GRID_H * 100.0 if nearest < INF else 100.0
	return {
		"box": n / box_px, "box_body": by_bit[BIT_BODY] / box_px, "box_prop": by_bit[BIT_PROP] / box_px,
		"box_gun": by_bit[BIT_GUN] / box_px, "ring_pct": ring, "ring_hit": ring < RING_PCT,
		"ring_all": nearest_all / GRID_H * 100.0 if nearest_all < INF else 100.0,
		"ring_gun": nearest_gun / GRID_H * 100.0 if nearest_gun < INF else 100.0,
		"screen": 1.0 - clear / screen_px,
		"zone": zone / zone_px, "zone_body": zone_bit[BIT_BODY] / zone_px, "zone_prop": zone_bit[BIT_PROP] / zone_px,
		"zone_gun": zone_bit[BIT_GUN] / zone_px, "zone_other": zone_bit[BIT_OTHER] / zone_px, "zone_own": zone_own / zone_px, "quad": quad / maxf(1.0, quad_px), "prop_above": prop_above, "prop_dither": prop_dither, "lens": lens,
		"body_quad": body_quad, "body_far": body_far,
	}

## The share of the own body's pixels on one screen that the lens leaves drawn (a lensed pixel counts at
## lens_weight; main's crouch bar 01:45 2026-11-25: >= 60 %, so the lens does not clear the zone by erasing the body).
## 1.0 when no body pixel is on screen.
func body_solid(aspect: String) -> float:
	var half := GRID_H * 0.5
	var sx0 := int(round(grid_w * 0.5 - ASPECT_OF[aspect] * half))
	var sx1 := int(round(grid_w * 0.5 + ASPECT_OF[aspect] * half))
	var px := 0
	var kept := 0.0
	for y in GRID_H:
		var row := y * grid_w
		for x in range(sx0, sx1):
			var m := mask[row + x]
			if m & BIT_BODY:
				px += 1
				kept += 1.0
			elif m & BIT_BODY << DITHERED:
				px += 1
				kept += lens_weight(x, y)
	return kept / px if px > 0 else 1.0

## The own body on one screen (body floor, design note 22:25 2026-11-24): its share of the screen and its height as a
## share of the screen height (rows holding a body pixel / GRID_H).
func body_numbers(aspect: String) -> Dictionary:
	var half := GRID_H * 0.5
	var sx0 := int(round(grid_w * 0.5 - ASPECT_OF[aspect] * half))
	var sx1 := int(round(grid_w * 0.5 + ASPECT_OF[aspect] * half))
	var px := 0
	var rows := 0
	for y in GRID_H:
		var n := 0
		for m in mask.slice(y * grid_w + sx0, y * grid_w + sx1):
			n += 1 if m & (BIT_BODY | BIT_BODY << DITHERED) else 0
		px += n
		rows += 1 if n > 0 else 0
	return {"share": px / float((sx1 - sx0) * GRID_H), "rows": rows / float(GRID_H)}

## Whether a world point lies on the screen of `aspect` through the last rasterize's camera
func on_screen(world: Vector3, aspect: String) -> bool:
	var v := _inv * world
	if -v.z < 0.05:
		return false
	var k := _f / -v.z
	return absf(v.x * k) <= ASPECT_OF[aspect] and absf(v.y * k) <= 1.0

## The quadrant's name for a check line: the body sits left of the crosshair over the right shoulder
static func quadrant_name(body_side: float) -> String:
	return "lower-left (R shoulder)" if body_side < 0.0 else "lower-right (L shoulder)"

## The mask of the last raster at one aspect as an image (own pixels white), for a sheet
func mask_image(aspect: String) -> Image:
	var asp: float = ASPECT_OF[aspect]
	var half := GRID_H * 0.5
	var sx0 := int(round(grid_w * 0.5 - asp * half))
	var w := int(round(grid_w * 0.5 + asp * half)) - sx0
	var img := Image.create(w, GRID_H, false, Image.FORMAT_L8)
	for y in GRID_H:
		for x in w:
			if mask[y * grid_w + sx0 + x] != 0:
				img.set_pixel(x, y, Color.WHITE)
	return img
