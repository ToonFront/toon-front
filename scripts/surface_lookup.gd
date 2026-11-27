class_name SurfaceLookup
extends RefCounted
# What a foot stands on: sand, grass (grass and packed earth), wood or stone. The answer comes from what is really
# there, never from a list of map coordinates, so a new map needs no entry here:
#   1. a ray down finds the collider under the point;
#   2. that node (or one of its three nearest parents) may say it outright with meta "surface";
#   3. else its name or scene file names it (a pier, a crate wall, a quay edge ...), wood words first;
#   4. else, on the ground, the answer is what the ground shader paints there (its uniforms are read from the
#      material, defaults from the shader source): stone on the flag aprons and on steep rock, sand on the west
#      shore, the rims and a wet beach, turf and earth inland;
#   5. else DEFAULT.

const SURFACES: Array[StringName] = [&"sand", &"grass", &"wood", &"stone"]
const DEFAULT: StringName = &"grass"
const META: StringName = &"surface"
## Words in a node's name or scene file that name its surface. Wood is tried first: a wall of crates is crates.
const WORDS := {
	&"wood": ["pier", "jetty", "deck", "plank", "boardwalk", "stall", "crate", "barrel", "fence", "hut", "boat", "sloop",
		"ship", "wreck", "crane", "tower", "cart", "wagon", "trap", "driftwood", "wood", "tent"],
	&"stone": ["wall", "quay", "step", "stone", "rock", "boulder", "lighthouse", "bastion", "statue", "fountain", "well",
		"ruin", "cannon", "lamp", "pole", "cliff", "skull", "arch", "terrace", "cobble", "pav", "placeholder", "boundary",
		"hall", "store", "house", "building"],
	&"sand": ["sand", "dune", "beach", "sack"],
	&"grass": ["grass", "bush", "palm", "turf", "cypress", "earth", "dirt", "field"],
}
## Ground steeper than this (the up part of its normal) is painted as rock (ground.gdshader's steep band, middle)
const STEEP_NORMAL_Y: float = 0.71
const RAY_UP: float = 0.5
const RAY_DOWN: float = 1.2

static var _uniforms := {} # shader instance id -> {uniform name: default value parsed from its code}

## The surface under `point` (a foot): a ray down on the environment layer. &"" when nothing is under it.
static func at(space: PhysicsDirectSpaceState3D, point: Vector3) -> StringName:
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(point + Vector3.UP * RAY_UP, point + Vector3.DOWN * RAY_DOWN, 1))
	if hit.is_empty():
		return &""
	return of_collider(hit.collider as Node, hit.position, hit.normal)

## The surface of `node` at `point` (where a ray met it, with the surface normal there)
static func of_collider(node: Node, point: Vector3, normal: Vector3) -> StringName:
	var ground := _ground_material(node)
	if ground:
		return ground_surface(ground, point, normal)
	var asked := node
	for depth in 4:
		if asked == null:
			break
		if asked.has_meta(META) and StringName(asked.get_meta(META)) in SURFACES:
			return StringName(asked.get_meta(META))
		var named := by_name("%s %s" % [asked.name, asked.scene_file_path.get_file()])
		if named != &"":
			return named
		asked = asked.get_parent()
	return DEFAULT

## The surface a name points to (a node name, a scene file), &"" when it names none
static func by_name(text: String) -> StringName:
	var lower := text.to_lower()
	for surface: StringName in WORDS:
		for word: String in WORDS[surface]:
			if lower.contains(word):
				return surface
	return &""

## What the ground shader paints at `point`, without its noise: the zones it blends between
static func ground_surface(material: ShaderMaterial, point: Vector3, normal: Vector3) -> StringName:
	if normal.y < STEEP_NORMAL_Y:
		return &"stone"
	var p := Vector2(point.x, point.z)
	var apron: float = _uniform(material, "apron_radius", 0.0)
	for flag: String in ["flag_a", "flag_b", "flag_c"]:
		var flag_xz: Variant = _uniform(material, flag, null)
		if flag_xz is Vector2 and p.distance_to(flag_xz) < apron:
			return &"stone"
	var sand_to_turf: Vector2 = _uniform(material, "sand_to_turf", Vector2(-INF, -INF))
	var turf_to_earth: Vector2 = _uniform(material, "turf_to_earth", Vector2(INF, INF))
	var rim_sand: Vector2 = _uniform(material, "rim_sand", Vector2(INF, INF))
	var to_grass := smoothstep(sand_to_turf.x, sand_to_turf.y, p.x)
	var to_earth := smoothstep(turf_to_earth.x, turf_to_earth.y, p.x)
	var rim := smoothstep(rim_sand.x, rim_sand.y, absf(p.y))
	var sandy := maxf(1.0 - to_grass, rim * (1.0 - to_earth))
	if point.y < float(_uniform(material, "wet_level", -1000.0)) + 0.3:
		sandy = 1.0 # a beach running into the sea
	return &"sand" if sandy > 0.5 else &"grass"

# The ground's material, when `node` is ground painted by a shader with the ground's zones (a terrain), else null
static func _ground_material(node: Node) -> ShaderMaterial:
	if node == null:
		return null
	for child in node.get_children():
		var mesh := child as MeshInstance3D
		if mesh and mesh.mesh:
			var material := mesh.get_active_material(0) as ShaderMaterial
			if material and material.shader and material.shader.code.contains("sand_to_turf"):
				return material
	return null

# A uniform's value: as the material sets it, else the default written in the shader, else `fallback`
static func _uniform(material: ShaderMaterial, uniform: String, fallback: Variant) -> Variant:
	var value: Variant = material.get_shader_parameter(uniform)
	if value != null:
		return value
	var id := material.shader.get_instance_id()
	if not _uniforms.has(id):
		_uniforms[id] = parse_uniform_defaults(material.shader.code)
	return (_uniforms[id] as Dictionary).get(uniform, fallback)

## Every `uniform <type> <name> = <value>;` of a shader whose value is a float or a vec2, by name
static func parse_uniform_defaults(code: String) -> Dictionary:
	var out := {}
	var rx := RegEx.create_from_string("uniform\\s+(float|vec2)\\s+(\\w+)\\s*(?::[^=;]*)?=\\s*([^;]+);")
	for m in rx.search_all(code):
		var text := m.get_string(3).strip_edges()
		if m.get_string(1) == "vec2":
			var parts := text.trim_prefix("vec2(").trim_suffix(")").split(",")
			if parts.size() == 2:
				out[m.get_string(2)] = Vector2(parts[0].to_float(), parts[1].to_float())
		else:
			out[m.get_string(2)] = text.to_float()
	return out
