class_name HealZoneFX
extends MeshInstance3D
# Lane vfx (wave 5): the ground disc of a Cook's stew pot, laid over the ground it stands on. A pool of ToonFX: a pot
# borrows one for its life and gives it back 0.4 s after it ends. The edge is drawn at the rule's radius. Three stages:
# the disc opens from the pot (START), each heal tick that healed somebody sends a ring out (PULSE), the edge breaks up
# when the rule ends (END).

const START: float = 0.28
const END: float = 0.4
const PULSE: float = 0.45
const SEGMENTS: int = 64
const RINGS: Array[float] = [0.0, 0.25, 0.5, 0.75, 1.0] ## shares of the radius; the ground is read on the last three
const FENCE: float = 0.25 ## metres high: a flat faint ribbon (feet at most: a body in the zone stays seen)
const EDGE_PX: float = 1.6 ## the edge's ink line is never thinner than this many pixels
const LIFT: float = 0.03

var pot: Node3D = null
var live := false
var age: float = 0.0
var end_age: float = -1.0 ## >= 0: the end beat runs
var pulse: float = -1.0 ## seconds since the last heal tick
var pulses: int = 0
var _look: ShaderMaterial = null
var _steam: float = 0.0
var _radius: float = 4.0
var _feet := Vector3.ZERO ## where the pot stands

func _ready() -> void:
	mesh = ArrayMesh.new()
	_look = ShaderMaterial.new()
	_look.shader = preload("res://shaders/heal_zone.gdshader")
	_look.set_shader_parameter("leaf", FxRecipes.COLORS[FxRecipes.Pal.HEAL * 3 + 1])
	_look.set_shader_parameter("core", FxRecipes.COLORS[FxRecipes.Pal.HEAL * 3])
	_look.set_shader_parameter("ink", FxRecipes.COLORS[FxRecipes.Pal.HEAL * 3 + 2])
	_look.set_shader_parameter("edge_px", EDGE_PX)
	material_override = _look
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	top_level = true
	visible = false
	set_process(false)

## The zone of a pot that was set down now (StewPot._ready). Nothing on a match server.
static func open_for(new_pot: Node3D, team: int, radius: float) -> void:
	var fx := ToonFX.for_tree(new_pot.get_tree())
	if fx == null:
		return
	var free_zone: HealZoneFX = null
	for zone in fx.zones:
		if not zone.live:
			free_zone = zone
			break
		if free_zone == null or zone.age > free_zone.age:
			free_zone = zone
	free_zone._open(new_pot, team, radius)

func _open(new_pot: Node3D, team: int, radius: float) -> void:
	_radius = radius
	pot = new_pot
	live = true
	age = 0.0
	end_age = -1.0
	pulse = -1.0
	pulses = 0
	_steam = 0.0
	visible = false # the pot is put in its place after it is ready: the disc is laid on the next frame's start
	_look.set_shader_parameter("radius", radius)
	_look.set_shader_parameter("band", TeamPalette.color(team))
	new_pot.connect(&"ticked", _on_tick)
	new_pot.tree_exiting.connect(_close, CONNECT_ONE_SHOT)
	_lay.call_deferred()
	set_process(true)

func _lay() -> void:
	if not live or not is_instance_valid(pot) or not pot.is_inside_tree():
		return
	_feet = pot.global_position
	global_transform = Transform3D(Basis.IDENTITY, _feet)
	_build(_radius)
	_show()
	visible = true
	_toon().play(&"heal_start", FxRecipes.HEAL_START, _feet, Vector3.UP, _far())

func _toon() -> ToonFX:
	return get_parent() as ToonFX

func _far() -> Dictionary:
	return {"scale": _toon().far_gain(_feet, 10.0, FxRecipes.HEAL_FAR_GAIN)}

func _on_tick(gave: float) -> void:
	if gave <= 0.0 or end_age >= 0.0 or not visible:
		return
	pulse = 0.0
	pulses += 1
	_toon().play(&"heal_tick", FxRecipes.HEAL_TICK, _feet, Vector3.UP, _far())

# The pot left the world (its time is over, a newer pot took its place, the match ends)
func _close() -> void:
	pot = null
	if not is_inside_tree() or not visible:
		_free()
		return
	end_age = 0.0
	pulse = -1.0
	_toon().play(&"heal_end", FxRecipes.HEAL_END, _feet, Vector3.UP)

func _free() -> void:
	live = false
	visible = false
	set_process(false)

func _process(delta: float) -> void:
	if not visible:
		return
	age += delta
	if end_age >= 0.0:
		end_age += delta
		if end_age >= END:
			_free()
			return
	else:
		_steam += delta
		if _steam >= 0.22 and age > START:
			_steam = 0.0
			_toon().play(&"heal_steam", FxRecipes.HEAL_STEAM, _feet, Vector3.UP)
	if pulse >= 0.0:
		pulse += delta
		if pulse >= PULSE:
			pulse = -1.0
	_show()

func _show() -> void:
	var k := clampf(age / START, 0.0, 1.0)
	_look.set_shader_parameter("opened", 1.0 - pow(1.0 - k, 3.0) * 0.85)
	_look.set_shader_parameter("closed", clampf(end_age / END, 0.0, 1.0) if end_age >= 0.0 else 0.0)
	_look.set_shader_parameter("pulse", pulse / PULSE if pulse >= 0.0 else -1.0)
	_look.set_shader_parameter("clock", age)

# The disc's and the fence's triangles over the ground. The mesh is this node's own, its one surface made anew.
func _build(radius: float) -> void:
	var space := get_world_3d().direct_space_state
	var heights: Array = [] # ring -> heights round it
	for ring in RINGS.size():
		var row := PackedFloat32Array()
		row.resize(SEGMENTS + 1)
		for s in SEGMENTS + 1:
			if ring < 2:
				row[s] = LIFT
			elif s % 2 == 0 and s < SEGMENTS:
				var a := TAU * s / SEGMENTS
				var at := _feet + Vector3(cos(a), 0.0, sin(a)) * radius * RINGS[ring]
				var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3.UP * 1.0, at - Vector3.UP * 1.5, 1)) if space else {}
				row[s] = (clampf(hit.position.y - _feet.y, -1.5, 0.9) if not hit.is_empty() else 0.0) + LIFT
		if ring >= 2:
			row[SEGMENTS] = row[0]
			for s in range(1, SEGMENTS, 2):
				row[s] = (row[s - 1] + row[s + 1]) * 0.5
		heights.append(row)
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var index := PackedInt32Array()
	for ring in RINGS.size() + 2: # the last two rows are the fence's foot and top
		var fence := ring >= RINGS.size()
		var r := minf(ring, RINGS.size() - 1)
		for s in SEGMENTS + 1:
			var a := TAU * s / SEGMENTS
			var high: float = heights[int(r)][s] + (FENCE if ring == RINGS.size() + 1 else 0.0)
			verts.append(Vector3(cos(a) * radius * RINGS[int(r)], high, sin(a) * radius * RINGS[int(r)]))
			uvs.append(Vector2(float(s) / SEGMENTS, float(ring - RINGS.size()) if fence else RINGS[ring]))
			colors.append(Color(1.0 if fence else 0.0, 0.0, 0.0))
	for ring in RINGS.size() + 1:
		if ring == RINGS.size() - 1:
			continue # the disc's edge and the fence's foot are one line
		for s in SEGMENTS:
			var i := ring * (SEGMENTS + 1) + s
			var j := i + SEGMENTS + 1
			index.append_array(PackedInt32Array([i, j, i + 1, i + 1, j, j + 1]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = index
	(mesh as ArrayMesh).clear_surfaces()
	(mesh as ArrayMesh).add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
