class_name CineProps
extends Node3D
# The things a story short adds to the map: set dressing (a chalk board, a ladder, any kit or hero-prop scene) and
# small animals that move on a path or ride on an actor's bone (a gull landing on a head). Like the actors, every
# prop is a pure function of scene time:
#
#   {"id": "gull1", "kind": "gull", "keys": [{"t": 0, "at": [x, h, z], "model": "fly", "face": [x, z], "flap": 0.55},
#                                             {"t": 1.5, "at": [x, h, z], "model": "stand", "yaw_deg": 15}], "curve": true,
#    "attach": {"t": 1.5, "actor": "graves", "bone": "Head", "offset": [0, 0.2, 0], "yaw_deg": 0}}
#   {"id": "board", "kind": "chalk_board", "at": [x, z], "yaw_deg": 30}
#   {"id": "box", "kind": "scene", "path": "res://scenes/kit/crate.tscn", "at": [x, z], "yaw_deg": 0, "scale": 1}
#
# "at" is scene-local: [x, z] stands on the terrain, [x, h, z] is h metres above it, a key's "y" is world height.

const WILDLIFE_SHADER: Shader = preload("res://shaders/wildlife.gdshader")
const GULL_MODELS := {"fly": "res://assets/props/gull_fly/gull_fly.glb", "stand": "res://assets/props/gull/gull.glb"}
const CHALK_MAP := "res://assets/cinema/chalk_map.png"
const WOOD := Color("8a6a45")
const WOOD_DARK := Color("5c4430")
const HAT_BLACK := Color(0.12, 0.11, 0.13)
const HAT_GOLD := Color("d9a93a")
const IRON := Color(0.16, 0.17, 0.2)

var id: String = ""
var spec: Dictionary = {}
var origin: Vector3 = Vector3.ZERO
var actor_of: Callable # id -> CineActor (the director's)
var _models: Dictionary = {} # model name -> Node3D (gulls: fly / stand)
var _keys: Array = []

## A prop node for `what` ("kind"), or null for a kind this file does not know
static func make(what: Dictionary) -> Node3D:
	match String(what.get("kind", "")):
		"captain_hat":
			return _captain_hat()
		"chalk_board":
			return _chalk_board()
		"ladder":
			return _ladder(float(what.get("length", 6.0)))
		"line": # a rope or a wire between two points given in the prop's own space (metres): "to": [x, y, z]
			var to: Array = what.get("to", [0.0, 1.0, 0.0])
			return _line(Vector3(to[0], to[1], to[2]), float(what.get("radius", 0.012)), Color(String(what.get("colour", "c9b28a"))))
		"rail_ring":
			return _rail_ring(float(what.get("radius", 2.95)), float(what.get("height", 0.95)), float(what.get("gap_deg", 0.0)))
		"scene":
			var path := String(what.get("path", ""))
			return (load(path) as PackedScene).instantiate() as Node3D if ResourceLoader.exists(path) else null
	return null

func setup(prop_spec: Dictionary, scene_origin: Vector3) -> void:
	spec = prop_spec
	id = String(spec["id"])
	name = "Prop_" + id
	origin = scene_origin
	if String(spec.get("kind", "")) == "gull":
		var phase := float(abs(hash(id)) % 1000) / 1000.0
		for model_name: String in GULL_MODELS:
			var holder := _wildlife(GULL_MODELS[model_name], 0.55 if model_name == "fly" else 0.0, phase)
			holder.scale = Vector3.ONE * float(spec.get("scale", 0.8))
			add_child(holder)
			_models[model_name] = holder
	else:
		var node := make(spec)
		if node:
			add_child(node)
	_keys = spec.get("keys", [])
	if _keys.is_empty():
		_keys = [{"t": 0.0, "at": spec.get("at", [0.0, 0.0])}]
	if spec.has("y"):
		_keys[0]["y"] = spec["y"]

# One animal of the cove's own kind: its mesh under the wildlife shader (toon light, wing flap in the vertex stage)
static func _wildlife(path: String, flap: float, phase: float) -> Node3D:
	var model := (load(path) as PackedScene).instantiate()
	var source := model.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
	var material := ShaderMaterial.new()
	material.shader = WILDLIFE_SHADER
	var skin := source.get_active_material(0) as BaseMaterial3D
	if skin and skin.albedo_texture:
		material.set_shader_parameter("albedo_tex", skin.albedo_texture)
	material.set_shader_parameter("flap", flap)
	material.set_shader_parameter("flap_speed", 14.0)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = source.mesh
	mm.instance_count = 1
	mm.set_instance_transform(0, Transform3D.IDENTITY)
	mm.set_instance_custom_data(0, Color(phase, 0.0, 0.0, 0.0))
	var holder := MultiMeshInstance3D.new()
	holder.multimesh = mm
	holder.material_override = material
	holder.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	model.free()
	return holder

func _key_pos(key: Dictionary) -> Vector3:
	var at: Array = key["at"]
	var x := origin.x + float(at[0])
	var z := origin.z + float(at[at.size() - 1])
	var y := Terrain.height(x, z) + (float(at[1]) if at.size() == 3 else 0.0)
	if key.has("y"):
		y = float(key["y"])
	return Vector3(x, y, z)

static func _catmull(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, u: float) -> Vector3:
	var u2 := u * u
	var u3 := u2 * u
	return 0.5 * ((2.0 * p1) + (-p0 + p2) * u + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * u2 + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * u3)

func position_at(t: float) -> Vector3:
	if _keys.size() == 1 or t <= float(_keys[0]["t"]):
		return _key_pos(_keys[0])
	for i in range(1, _keys.size()):
		if t < float(_keys[i]["t"]):
			var u := (t - float(_keys[i - 1]["t"])) / maxf(0.0001, float(_keys[i]["t"]) - float(_keys[i - 1]["t"]))
			u = CineActor._ease(u, String(_keys[i].get("ease", "linear")))
			if spec.get("curve", false):
				var p0 := _key_pos(_keys[maxi(0, i - 2)])
				var p3 := _key_pos(_keys[mini(_keys.size() - 1, i + 1)])
				return _catmull(p0, _key_pos(_keys[i - 1]), _key_pos(_keys[i]), p3, u)
			return _key_pos(_keys[i - 1]).lerp(_key_pos(_keys[i]), u)
	return _key_pos(_keys[-1])

func _key_at(t: float) -> Dictionary:
	var out: Dictionary = _keys[0]
	for k: Dictionary in _keys:
		if float(k["t"]) <= t:
			out = k
	return out

func evaluate(t: float) -> void:
	var key := _key_at(t)
	var attach: Dictionary = spec.get("attach", {})
	var model_name := String(key.get("model", "stand"))
	for m: String in _models:
		(_models[m] as Node3D).visible = m == model_name
	if _models.has("fly") and key.has("flap"): # how hard the wings beat from this key on (a flare before landing)
		((_models["fly"] as MultiMeshInstance3D).material_override as ShaderMaterial).set_shader_parameter("flap", float(key["flap"]))
	if not attach.is_empty() and t >= float(attach["t"]) and actor_of.is_valid():
		var actor: CineActor = actor_of.call(String(attach["actor"]))
		var bone := actor.bone_index(String(attach.get("bone", "Head")))
		if actor and bone >= 0:
			var bw := actor.bone_world(bone)
			var off: Array = attach.get("offset", [0.0, 0.0, 0.0])
			var at := bw.origin + Vector3(off[0], off[1], off[2])
			var yaw := actor.rotation.y + deg_to_rad(float(attach.get("yaw_deg", 0.0)))
			global_transform = Transform3D(Basis(Vector3.UP, yaw), at)
			return
	var here := position_at(t)
	var yaw := deg_to_rad(float(spec.get("yaw_deg", 0.0)))
	if key.has("yaw_deg"):
		yaw = deg_to_rad(float(key["yaw_deg"]))
	elif key.has("face"):
		var f: Array = key["face"]
		var to := Vector3(origin.x + float(f[0]), here.y, origin.z + float(f[1])) - here
		yaw = atan2(to.x, to.z) # the cove's animals face their +Z
	elif spec.get("face_path", false):
		var d := position_at(t + 0.05) - position_at(t - 0.05)
		if Vector2(d.x, d.z).length() > 0.001:
			yaw = atan2(d.x, d.z)
	var tilt: Array = spec.get("tilt_deg", [0.0, 0.0, 0.0])
	var basis := Basis(Vector3.UP, yaw) * Basis.from_euler(Vector3(deg_to_rad(tilt[0]), deg_to_rad(tilt[1]), deg_to_rad(tilt[2])))
	if _models.is_empty() and spec.has("scale"): # set dressing may be made smaller or bigger (a gull scales its own model)
		basis = basis * Basis.from_scale(Vector3.ONE * float(spec["scale"]))
	global_transform = Transform3D(basis, here)

# ---- built from primitives in the toon look -----------------------------------------------------------------
static func _box(size: Vector3, colour: Color, at: Vector3, basis: Basis = Basis.IDENTITY) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = ToonKit.flat(colour, 0.2)
	mi.transform = Transform3D(basis, at)
	return mi

static func _cylinder(r_top: float, r_bottom: float, h: float, colour: Color, at: Vector3, segments: int = 16) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = r_top
	mesh.bottom_radius = r_bottom
	mesh.height = h
	mesh.radial_segments = segments
	mesh.rings = 1
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = ToonKit.flat(colour, 0.25)
	mi.position = at
	return mi

# A tricorn: a low crown inside three brims turned up into a triangle (one corner to the front, +Z of the head
# bone), gold trim on their top edges. It sits on the head bone (origin at the crown's foot).
static func _captain_hat() -> Node3D:
	var hat := Node3D.new()
	hat.name = "CaptainHat"
	hat.add_child(_cylinder(0.088, 0.108, 0.15, HAT_BLACK, Vector3(0.0, 0.075, 0.0)))
	hat.add_child(_cylinder(0.04, 0.088, 0.035, HAT_BLACK, Vector3(0.0, 0.167, 0.0)))
	var inradius := 0.104
	var side_len := 2.0 * sqrt(3.0) * inradius + 0.05
	for i in 3:
		var a := deg_to_rad(60.0 + 120.0 * i) # the walls face away from the corners at 0, 120 and 240 degrees
		var wall := Basis(Vector3.UP, a) * Basis(Vector3.RIGHT, deg_to_rad(16.0))
		var out := Vector3(sin(a), 0.0, cos(a))
		hat.add_child(_box(Vector3(side_len, 0.085, 0.018), HAT_BLACK, out * inradius + wall * Vector3(0.0, 0.0425, 0.0) + Vector3.UP * 0.012, wall))
		hat.add_child(_box(Vector3(side_len, 0.016, 0.024), HAT_GOLD, out * inradius + wall * Vector3(0.0, 0.085, 0.0) + Vector3.UP * 0.012, wall))
	return hat

# A slate board on an easel, the plan drawn on it in chalk (assets/cinema/chalk_map.png). Faces +Z.
static func _chalk_board() -> Node3D:
	var board := Node3D.new()
	board.name = "ChalkBoard"
	var tilt := Basis(Vector3.RIGHT, deg_to_rad(-12.0))
	var centre := Vector3(0.0, 1.32, 0.0)
	board.add_child(_box(Vector3(1.62, 1.12, 0.06), WOOD_DARK, centre, tilt))
	var quad := QuadMesh.new()
	quad.size = Vector2(1.5, 1.0)
	var slate := MeshInstance3D.new()
	slate.mesh = quad
	var src := StandardMaterial3D.new()
	if ResourceLoader.exists(CHALK_MAP):
		src.albedo_texture = load(CHALK_MAP)
	else:
		src.albedo_color = Color(0.18, 0.22, 0.2)
	slate.material_override = ToonKit.from_material(src, {"fill": 0.7, "rim": 0.0})
	slate.transform = Transform3D(tilt, centre + tilt * Vector3(0.0, 0.0, 0.032))
	board.add_child(slate)
	var lean := tan(deg_to_rad(12.0)) # the slate leans back: at height y its face is (1.32 - y) * lean in front of the centre
	for x: float in [-0.62, 0.62]: # two legs just behind the slate, one leg behind them; the slate rests on a ledge
		board.add_child(_box(Vector3(0.06, 1.95, 0.06), WOOD, Vector3(x, 0.95, (1.32 - 0.95) * lean - 0.07), tilt))
	board.add_child(_box(Vector3(0.06, 1.9, 0.06), WOOD, Vector3(0.0, 0.92, -0.32), Basis(Vector3.RIGHT, deg_to_rad(18.0))))
	board.add_child(_box(Vector3(1.4, 0.05, 0.12), WOOD, Vector3(0.0, 0.74, (1.32 - 0.74) * lean + 0.05), tilt)) # the chalk ledge
	return board

# A long timber ladder, rungs every 0.3 m, standing up its +Y, 0.5 m wide. One mesh.
static func _ladder(length: float) -> Node3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var parts: Array = []
	for x: float in [-0.25, 0.25]:
		parts.append([Vector3(0.07, length, 0.06), Vector3(x, length * 0.5, 0.0)])
	var y := 0.3
	while y < length - 0.1:
		parts.append([Vector3(0.5, 0.045, 0.045), Vector3(0.0, y, 0.0)])
		y += 0.3
	for p: Array in parts:
		var box := BoxMesh.new()
		box.size = p[0]
		st.append_from(box, 0, Transform3D(Basis.IDENTITY, p[1]))
	var mi := MeshInstance3D.new()
	mi.name = "Ladder"
	mi.mesh = st.commit()
	mi.material_override = ToonKit.flat(WOOD, 0.2)
	var root := Node3D.new()
	root.add_child(mi)
	return root

# A gallery railing: iron posts and a top rail round a circle of `radius`, open for gap_deg around +X (where a
# ladder arrives). One mesh.
static func _rail_ring(radius: float, height: float, gap_deg: float) -> Node3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var segments := 48
	for i in segments:
		var a0 := TAU * i / segments
		var a1 := TAU * (i + 1) / segments
		var mid := (a0 + a1) * 0.5
		if absf(angle_difference(mid, 0.0)) < deg_to_rad(gap_deg * 0.5):
			continue
		var p0 := Vector3(cos(a0), 0.0, sin(a0)) * radius
		var p1 := Vector3(cos(a1), 0.0, sin(a1)) * radius
		var centre := (p0 + p1) * 0.5
		var along := (p1 - p0)
		var basis := Basis.looking_at(along.normalized(), Vector3.UP)
		for y: float in [height, height * 0.5]:
			var bar := BoxMesh.new()
			bar.size = Vector3(0.05 if y == height else 0.035, 0.05 if y == height else 0.035, along.length() + 0.02)
			st.append_from(bar, 0, Transform3D(basis, centre + Vector3.UP * y))
		if i % 3 == 0:
			var post := BoxMesh.new()
			post.size = Vector3(0.05, height, 0.05)
			st.append_from(post, 0, Transform3D(Basis.IDENTITY, p0 + Vector3.UP * height * 0.5))
	var mi := MeshInstance3D.new()
	mi.name = "Rail"
	mi.mesh = st.commit()
	mi.material_override = ToonKit.flat(IRON, 0.25)
	var root := Node3D.new()
	root.add_child(mi)
	return root

# A thin rope from the prop's origin to `to` (the prop's own space)
static func _line(to: Vector3, radius: float, colour: Color) -> Node3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = to.length()
	mesh.radial_segments = 6
	mesh.rings = 1
	var mi := MeshInstance3D.new()
	mi.name = "Line"
	mi.mesh = mesh
	mi.material_override = ToonKit.flat(colour, 0.0)
	var up := to.normalized()
	var side := up.cross(Vector3.RIGHT if absf(up.x) < 0.9 else Vector3.FORWARD).normalized()
	mi.transform = Transform3D(Basis(side, up, side.cross(up)), to * 0.5)
	var root := Node3D.new()
	root.add_child(mi)
	return root

