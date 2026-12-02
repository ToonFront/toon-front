class_name Lanterns
extends Node3D
# Lane lamps: real short-range light from the map's lanterns and lit windows when the light preset is dim (dusk, fog
# morning); at noon none. The places come from the map's own kit pieces: every KitPiece whose faces use the kit
# palette's glow row (UV.y < 0.5: lantern glass, lit windows; the same faces toon.gdshader's palette_glow lights) gives
# one spot per cluster of glow faces, set out a little along the faces' normal (a window lights the lane in front of
# it, a lantern all round). Only CAP lights live at once: the spots nearest the camera, picked again every PICK_S.
# A slow small flicker; a newly picked spot fades in. Presentation only: no sim state, no match RNG.

const GROUP := &"lamp_lanterns"
const CAP := 3 ## lights alive at once (each mesh a light touches is one more draw pass on the web)
const PICK_S := 0.3
const REACH := 45.0 ## a spot farther than this from the camera never takes a light
const CLUSTER := 1.2 ## glow faces closer than this (metres) are one spot
const OUT := 0.35 ## metres a spot stands out along its glow faces' normal
const FADE_S := 0.4

var level := 0.0 ## LampLook.LANTERN_LEVEL of the preset: 0 = off
var spots: Array[Vector3] = []
var _lights: Array[OmniLight3D] = []
var _held: Array[int] = [] ## the spot each light holds (-1 = none)
var _age: Array[float] = []
var _t := 0.0
var _pick := 0.0
var _found := false

static var _mesh_cache := {} ## Mesh -> Array of [centre, normal] in the mesh's own space

## The tree's lanterns (null before a map attached them)
static func for_tree(tree: SceneTree) -> Lanterns:
	return tree.get_first_node_in_group(GROUP) as Lanterns if tree else null

## Map root's one hook: lanterns for `map` under `preset` (a MapLight; its file name picks the level). Again on a new
## preset (the look study, a replay) only changes the level.
static func light_map(map: Node, preset: Resource) -> Lanterns:
	var lanterns := map.get_node_or_null(^"Lanterns") as Lanterns # this map's own: an old map may still be in the tree
	if lanterns == null:
		lanterns = Lanterns.new()
		lanterns.name = "Lanterns"
		map.add_child(lanterns)
	lanterns.set_preset(preset)
	return lanterns

static func preset_name(preset: Resource) -> String:
	return preset.resource_path.get_file().get_basename() if preset else ""

func _ready() -> void:
	add_to_group(GROUP)
	for i in CAP:
		var light := OmniLight3D.new()
		light.shadow_enabled = false
		light.omni_attenuation = 0.0 # 1 at the light, 0 at its range: toon_point cuts it into discs
		light.omni_range = float(LampLook.LANTERN.range)
		light.light_color = LampLook.LANTERN.color
		light.visible = false
		add_child(light)
		_lights.append(light)
		_held.append(-1)
		_age.append(0.0)
	set_process(level > 0.0)

func set_preset(preset: Resource) -> void:
	level = float(LampLook.LANTERN_LEVEL.get(preset_name(preset), 0.0))
	if level <= 0.0:
		for i in _lights.size():
			_lights[i].visible = false
			_held[i] = -1
	_pick = 0.0
	set_process(level > 0.0)

## Lights alive now
func lights_alive() -> int:
	return _lights.filter(func(l: OmniLight3D) -> bool: return l.visible).size()

## Finds the spots (once, after the pieces stand on the ground)
func find_spots() -> void:
	_found = true
	spots.clear()
	var root := get_parent()
	for piece in root.find_children("*", "KitPiece", true, false):
		if float(piece.get("palette_glow")) <= 0.0:
			continue
		for mi: MeshInstance3D in piece.find_children("*", "MeshInstance3D", true, false):
			if mi.mesh == null or not mi.is_visible_in_tree():
				continue
			for c: Array in _clusters(mi.mesh):
				var n: Vector3 = mi.global_transform.basis * c[1]
				spots.append(mi.global_transform * c[0] + (n.normalized() * OUT if n.length() > 0.001 else Vector3.ZERO))

## The glow clusters of one mesh, in its own space: [centre, mean normal] (a lantern's normals cancel out)
static func _clusters(mesh: Mesh) -> Array:
	if _mesh_cache.has(mesh):
		return _mesh_cache[mesh]
	var points: Array[Vector3] = []
	var normals: Array[Vector3] = []
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
		var vs: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var ns: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] if arrays[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
		if uv.size() != vs.size():
			continue
		for i in vs.size():
			if uv[i].y < 0.5:
				points.append(vs[i])
				normals.append(ns[i] if i < ns.size() else Vector3.ZERO)
	var out := []
	var sums := [] ## [point sum, normal sum, count]
	for i in points.size():
		var home := -1
		for k in out.size():
			if (out[k] as Vector3).distance_to(points[i]) < CLUSTER:
				home = k
				break
		if home < 0:
			out.append(points[i])
			sums.append([Vector3.ZERO, Vector3.ZERO, 0])
			home = out.size() - 1
		sums[home][0] += points[i]
		sums[home][1] += normals[i]
		sums[home][2] += 1
		out[home] = sums[home][0] / float(sums[home][2])
	var result := []
	for k in out.size():
		var n: Vector3 = sums[k][1] / float(sums[k][2])
		result.append([out[k], n if n.length() > 0.5 else Vector3.ZERO])
	_mesh_cache[mesh] = result
	return result

## The CAP spots nearest `from` within REACH, nearest first
func nearest(from: Vector3) -> Array[int]:
	var order: Array[int] = []
	for i in spots.size():
		if spots[i].distance_to(from) <= REACH:
			order.append(i)
	order.sort_custom(func(a: int, b: int) -> bool: return spots[a].distance_squared_to(from) < spots[b].distance_squared_to(from))
	return order.slice(0, CAP)

func _process(delta: float) -> void:
	advance(delta, get_viewport().get_camera_3d())

## One frame of the lanterns (the frame calls it; a frozen look shot or a check calls it with its own camera)
func advance(delta: float, cam: Camera3D) -> void:
	if level <= 0.0 or cam == null:
		return
	if not _found:
		find_spots()
	_t += delta
	_pick -= delta
	if _pick <= 0.0 and cam:
		_pick = PICK_S
		var want := nearest(cam.global_position)
		for i in _lights.size(): # a light whose spot left the choice is free
			if _held[i] >= 0 and not want.has(_held[i]):
				_held[i] = -1
		for s in want:
			if _held.has(s):
				continue
			var i := _held.find(-1)
			_held[i] = s
			_age[i] = 0.0
			_lights[i].global_position = spots[s]
	for i in _lights.size():
		var on := _held[i] >= 0
		_lights[i].visible = on
		if not on:
			continue
		_age[i] += delta
		var ph := float(_held[i]) * 1.7
		var flicker := 1.0 + float(LampLook.LANTERN.flicker) * (0.6 * sin(_t * 2.3 + ph) + 0.4 * sin(_t * 3.7 + 2.0 * ph))
		_lights[i].light_energy = float(LampLook.LANTERN.energy) * level * flicker * minf(1.0, _age[i] / FADE_S)
