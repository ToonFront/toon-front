class_name MapRoot
extends Node3D
# The root of every map scene. Its geometry is the scene and the terrain (scripts/terrain.gd); its data is its
# MapDef (data/maps/<id>.tres). At load this script makes its MapDef the active map, moves the flags and the camps
# to where the data says, stands the kit pieces on the ground, puts the light preset on the sun, sky and sea, tells
# the ground and sea shaders where the flags, bases and shore are (they keep no copies of their own), bakes the
# navigation mesh, and starts the ambient loop.

const SEA_LOOP: AudioStream = preload("res://assets/audio/sea_loop.wav")
const CAPTURE_POINT: PackedScene = preload("res://scenes/environment/capture_point.tscn")

## This map's data: flags, camps, bounds, ground, light, ambient zones, test spots, sim targets
@export var def: MapDef = null
## Grass tufts at the foot of walls and cliffs: pairs of world xz points (from, to); the ground shader takes 8
@export var tuft_from: PackedVector2Array = PackedVector2Array()
@export var tuft_to: PackedVector2Array = PackedVector2Array()
## The painted ground's soft tone variation (0 = flat colour)
@export_range(0.0, 1.0) var ground_variation: float = 0.7

@onready var nav_region: NavigationRegion3D = $NavigationRegion3D
@onready var sun: DirectionalLight3D = get_node_or_null("Sun")
@onready var sea: MeshInstance3D = get_node_or_null("Scenery/Sea")

# Before any child is readied (the terrain builds itself from the active map's height function in its _ready)
func _enter_tree() -> void:
	MapRegistry.use(def)

func _ready() -> void:
	_place_flags_and_camps()
	_stand_pieces_on_ground()
	_tell_the_shaders()
	ShotSkin.install(self, nav_region) # lane coverline: shots meet the drawn model, units and the bake the walk shapes
	# Bake from the colliders under the region at load, so geometry edits never need a manual re-bake.
	# (A kit building's footprint is its child and so under the region: the bake cuts it out.)
	_bake_navigation()
	Breakables.build(self) # lane breakable: the map's list of cover that breaks (none: nothing is built)
	var ambience := AudioStreamPlayer.new()
	var loop := SEA_LOOP as AudioStreamWAV # one stream for every match: each copy made its own web AudioBuffer (lane websoak)
	if loop:
		loop.loop_mode = AudioStreamWAV.LOOP_FORWARD
		loop.loop_end = int(loop.get_length() * loop.mix_rate)
	ambience.stream = loop
	ambience.bus = &"Ambience"
	add_child(ambience)
	ambience.play()

# The flags (Flags/CapturePoint<Id>) and the base markers (Bases/BlueBase, Bases/RedBase) stand where the data says.
# A scene may carry the nodes (their order is kept) or leave them out (they are made here).
func _place_flags_and_camps() -> void:
	var flags_node := _child_or_new(self, "Flags")
	for flag_def in def.flags:
		var point := flags_node.get_node_or_null("CapturePoint" + String(flag_def.id).capitalize()) as CapturePoint
		if point == null:
			point = CAPTURE_POINT.instantiate() as CapturePoint
			point.name = "CapturePoint" + String(flag_def.id).capitalize()
			flags_node.add_child(point)
		point.point_id = String(flag_def.id)
		point.point_name = flag_def.name
		point.short_name = flag_def.short_name
		point.position = flag_def.position
	var bases := _child_or_new(self, "Bases")
	for camp: Array in [["BlueBase", "base_blue", def.blue_camp], ["RedBase", "base_red", def.red_camp]]:
		var marker := bases.get_node_or_null(String(camp[0])) as Node3D
		if marker == null:
			marker = Marker3D.new()
			marker.name = camp[0]
			bases.add_child(marker)
		marker.add_to_group(camp[1])
		marker.position = camp[2]

func _child_or_new(parent: Node, child_name: String) -> Node3D:
	var child := parent.get_node_or_null(child_name) as Node3D
	if child == null:
		child = Node3D.new()
		child.name = child_name
		parent.add_child(child)
	return child

# Every kit piece (and placeholder) stands on the terrain under its own origin: the scene gives x and z only
func _stand_pieces_on_ground() -> void:
	for node in nav_region.find_children("*", "StaticBody3D", true, false):
		if node is KitPiece:
			var piece := node as KitPiece
			piece.global_position.y = def.height(piece.global_position.x, piece.global_position.z)

# Where things are comes from the nodes: the flags, the bases, the terrain's shore. The shaders hold no copies.
func _tell_the_shaders() -> void:
	var ground_mesh := get_node_or_null("NavigationRegion3D/Ground/MeshInstance3D") as MeshInstance3D
	var ground := ground_mesh.get_active_material(0) as ShaderMaterial if ground_mesh else null
	var sea_material := sea.get_active_material(0) as ShaderMaterial if sea else null
	if ground_mesh and not def.ground_casts_shadows:
		ground_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if def.light:
		def.light.apply(sun, get_node_or_null("WorldEnvironment") as WorldEnvironment, sea_material, ground)
		Lanterns.light_map(self, def.light) # lane lamps: lantern lights when the preset is dim
	var spots := {}
	for flag in get_tree().get_nodes_in_group("capture_points"):
		spots[(flag as CapturePoint).point_id] = Vector2((flag as Node3D).global_position.x, (flag as Node3D).global_position.z)
	for group: String in ["base_blue", "base_red"]:
		var base := get_tree().get_first_node_in_group(group) as Node3D
		if base:
			spots[group] = Vector2(base.global_position.x, base.global_position.z)
	if ground:
		for key: String in def.ground_params:
			ground.set_shader_parameter(key, def.ground_params[key])
		for pair: Array in [["flag_a", "alpha"], ["flag_b", "bravo"], ["flag_c", "charlie"], ["base_blue", "base_blue"], ["base_red", "base_red"]]:
			if spots.has(pair[1]):
				ground.set_shader_parameter(pair[0], spots[pair[1]])
		ground.set_shader_parameter("variation", ground_variation)
		ground.set_shader_parameter("wet_level", def.sea_level + 0.25)
		# worn ground along the two flank lanes, base to base (the paths through the flags are the shader's own)
		if spots.has("base_blue") and spots.has("base_red"):
			var west: Vector2 = spots["base_blue"]
			var east: Vector2 = spots["base_red"]
			var from := PackedVector2Array()
			var to := PackedVector2Array()
			for lane_z: float in [def.play_north + 6.5, def.play_south - 6.5]:
				var a := Vector2(west.x + 8.0, lane_z)
				var b := Vector2(east.x - 8.0, lane_z)
				from.append_array([west, a, b])
				to.append_array([a, b, east])
			_set_segments(ground, "walk", from, to)
		_set_segments(ground, "tuft", tuft_from, tuft_to)
	if sea_material:
		var shore := shore_rect()
		sea_material.set_shader_parameter("quay_half", shore.size * 0.5)
		sea_material.set_shader_parameter("quay_centre", shore.get_center())

## The land as the sea sees it (x, z): its foam and fake depth follow this rectangle. Walking out from the middle of
## each wall to where the ground goes under the sea: a beach or a rocky shore. A side closed by a cliff has no
## waterline: the rectangle reaches the terrain's edge there, and a map with cliffs to the north (the Cove) keeps the
## land centred on the origin, as it always was.
func shore_rect() -> Rect2:
	var south := _waterline(Vector2(0.0, def.play_south), Vector2(0.0, 1.0), float(def.mesh_max.y))
	var north := _waterline(Vector2(0.0, def.play_north), Vector2(0.0, -1.0), float(-def.mesh_min.y))
	var mid_z := (def.play_north + def.play_south) * 0.5
	var east := _waterline(Vector2(def.play_half_x, mid_z), Vector2(1.0, 0.0), float(def.mesh_max.x))
	if north >= float(-def.mesh_min.y):
		north = south # no sea in the north: the old rectangle, centred on the origin
	return Rect2(-east, -north, east * 2.0, north + south)

# How far out along a line from a wall's middle the ground first goes under the sea (`limit` when it never does)
func _waterline(from: Vector2, out: Vector2, limit: float) -> float:
	var at := from
	while def.height(at.x, at.y) > def.sea_level and absf(at.dot(out)) < limit:
		at += out * 0.05
	return minf(absf(at.dot(out)), limit)

func _set_segments(material: ShaderMaterial, prefix: String, from: PackedVector2Array, to: PackedVector2Array) -> void:
	var a := from.duplicate()
	var b := to.duplicate()
	var count := mini(mini(a.size(), b.size()), 8)
	a.resize(8)
	b.resize(8)
	material.set_shader_parameter(prefix + "_count", count)
	material.set_shader_parameter(prefix + "_a", a)
	material.set_shader_parameter(prefix + "_b", b)

## Harbour Siege only: the bake parses the region AND the map's walls (Boundary) and dressing (Dressing), which stand
## outside it: navmesh beside an unbaked wall led a bot into the wall, where it stood (feature siege; tests/suites/nav_bake.gd).
## Through a source group, so no node moves (code finds Map/Boundary); the group and the mode are undone after. Every
## other mode keeps the region-only bake: the walls' bake moved Conquest's mirror and pacing (design note 2026-11-24).
func _bake_navigation() -> void:
	if MatchModes.active_id() != MatchModes.SIEGE:
		nav_region.bake_navigation_mesh(false)
		return
	var mesh := nav_region.navigation_mesh
	var parts: Array = [nav_region, get_node_or_null("Boundary"), get_node_or_null("Dressing")].filter(func(n: Node) -> bool: return n != null)
	for part: Node in parts:
		part.add_to_group(&"nav_bake_source")
	mesh.geometry_source_geometry_mode = NavigationMesh.SOURCE_GEOMETRY_GROUPS_WITH_CHILDREN
	mesh.geometry_source_group_name = &"nav_bake_source"
	nav_region.bake_navigation_mesh(false)
	mesh.geometry_source_geometry_mode = NavigationMesh.SOURCE_GEOMETRY_ROOT_NODE_CHILDREN
	for part: Node in parts:
		part.remove_from_group(&"nav_bake_source")
