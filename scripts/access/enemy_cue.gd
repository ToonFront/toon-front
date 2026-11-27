class_name EnemyCue
extends Node
# What this screen draws over another unit's head, decided by who is looking (the local Player), not by team colour:
# - a mate: the chevron (a triangle, point down), shown through walls: you always know where your squad is;
# - an enemy: a diamond with a dark rim (AccessSettings.enemy_cue, on by default), so an enemy reads by shape alone
#   (Xbox Accessibility Guideline 103: no information by colour alone). The diamond keeps SCREEN_SHARE of the view's
#   height at any distance, sits clear above the head, and shows only while the player's camera can see the enemy's
#   head or chest: walls hide it, and a diamond above low cover never gives away an enemy crouched behind it.
# It runs after CharacterVisual in a frame (process_priority), which places the marker and shows it while alive.
# With no local Player (a match server, a bot-only sim) it leaves the marker as CharacterVisual built it.

## The diamond's height as a share of the view's height: 3.2 % is 23 px of the 720 px canvas, about 2 mm on a
## 6.1-inch phone held sideways (65 mm of screen height): about 23 arcmin at 30 cm
const SCREEN_SHARE: float = 0.032
## Gap between the top of the head and the diamond's lower tip, as a share of the diamond's height
const LIFT_SHARE: float = 0.25
const DIAMOND_WIDTH: float = 0.8 # the diamond is 1 high and this wide (mesh units)
const RIM_SHARE: float = 0.68 # the coloured fill's size inside the dark rim
const RIM_COLOR := Color(0.04, 0.04, 0.07)
## Where on the body the line-of-sight rays aim, as shares of the model's height: the head, the chest
const SIGHT_POINTS: Array[float] = [0.92, 0.6]

static var _diamond: ArrayMesh = null
static var _viewer: Player = null
static var _viewer_frame: int = -1

## Shown this frame: the line of sight is open and the enemy cue is on (the checks read it)
var seen: bool = true
## True while this unit is drawn as an enemy of the local player
var is_enemy: bool = false

var _unit: BaseCharacter = null
var _visual: CharacterVisual = null
var _marker: MeshInstance3D = null
var _chevron_mesh: Mesh = null
var _chevron_material: StandardMaterial3D = null
var _fill_material := StandardMaterial3D.new()
var _rim_material := StandardMaterial3D.new()
var _painted: String = ""

static func attach(visual: CharacterVisual, unit: BaseCharacter, marker: MeshInstance3D) -> EnemyCue:
	var cue := EnemyCue.new()
	cue.name = "EnemyCue"
	cue._unit = unit
	cue._visual = visual
	cue._marker = marker
	cue._chevron_mesh = marker.mesh
	cue._chevron_material = marker.material_override as StandardMaterial3D
	cue.process_priority = 1 # after CharacterVisual has placed and shown the marker this frame
	for material: StandardMaterial3D in [cue._fill_material, cue._rim_material]:
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		material.billboard_keep_scale = true
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
		material.render_priority = 5
	cue._rim_material.albedo_color = RIM_COLOR
	visual.add_child(cue)
	return cue

## The local player whose screen this is (null on a match server or in a bot-only sim)
static func viewer(tree: SceneTree) -> Player:
	var frame := Engine.get_process_frames()
	if frame != _viewer_frame or (_viewer != null and not is_instance_valid(_viewer)):
		_viewer_frame = frame
		_viewer = null
		for node in tree.get_nodes_in_group("characters"):
			if node is Player:
				_viewer = node
				break
	return _viewer

## The enemy's diamond: a dark rim round a coloured fill, 1 high and DIAMOND_WIDTH wide, point up and point down
static func diamond_mesh() -> ArrayMesh:
	if _diamond:
		return _diamond
	var outer := PackedVector3Array([Vector3(0, 0.5, 0), Vector3(DIAMOND_WIDTH * 0.5, 0, 0), Vector3(0, -0.5, 0), Vector3(-DIAMOND_WIDTH * 0.5, 0, 0)])
	var inner := PackedVector3Array()
	for corner in outer:
		inner.append(corner * RIM_SHARE)
	_diamond = ArrayMesh.new()
	var rim := PackedVector3Array()
	for i in 4:
		var j := (i + 1) % 4
		rim.append_array([outer[i], outer[j], inner[i], inner[i], outer[j], inner[j]])
	_diamond.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _arrays(rim))
	_diamond.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _arrays(PackedVector3Array([inner[0], inner[1], inner[2], inner[0], inner[2], inner[3]])))
	return _diamond

static func _arrays(vertices: PackedVector3Array) -> Array:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	return arrays

func _process(_delta: float) -> void:
	var me := viewer(get_tree())
	if me == null or _marker == null:
		return
	is_enemy = _unit.team != me.team
	if not is_enemy:
		_show_as_mate()
		return
	if _marker.mesh != diamond_mesh():
		_marker.mesh = diamond_mesh()
		_marker.material_override = null
		_marker.set_surface_override_material(0, _rim_material)
		_marker.set_surface_override_material(1, _fill_material)
	_paint()
	var camera := get_viewport().get_camera_3d()
	seen = AccessSettings.enemy_cue and camera != null and _in_sight(camera.global_position)
	_marker.visible = _marker.visible and seen
	if camera == null:
		return
	# the same share of the view at any distance, and its lower tip clear above the head
	var head_top := _unit.global_position + Vector3(0.0, _visual.model_height, 0.0)
	var tall := maxf(0.1, (head_top - camera.global_position).dot(-camera.global_transform.basis.z)) * 2.0 * tan(deg_to_rad(camera.fov) * 0.5) * SCREEN_SHARE
	_marker.scale = Vector3.ONE * tall
	_marker.global_position = head_top + Vector3(0.0, tall * (0.5 + LIFT_SHARE), 0.0)

func _show_as_mate() -> void:
	seen = true
	if _marker.mesh != _chevron_mesh:
		_marker.mesh = _chevron_mesh
		_marker.set_surface_override_material(0, null) # the chevron has one surface: the diamond's second is gone with it
		_marker.material_override = _chevron_material
		_marker.scale = Vector3.ONE * 0.022
	_paint()
	if _chevron_material:
		_chevron_material.no_depth_test = true # a mate shows through walls, whichever team this screen plays

## The marker in the team's colour on this screen (TeamPalette), again after the player changes the preset
func _paint() -> void:
	if _painted == AccessSettings.colour_preset:
		return
	_painted = AccessSettings.colour_preset
	_fill_material.albedo_color = TeamPalette.color(_unit.team)
	if _chevron_material:
		_chevron_material.albedo_color = TeamPalette.color(_unit.team).lightened(0.15)

## Whether the camera at `eye` sees this unit's head or chest past the walls (units do not block the view)
func _in_sight(eye: Vector3) -> bool:
	var space := _unit.get_world_3d().direct_space_state
	for share in SIGHT_POINTS:
		var point := _unit.global_position + Vector3(0.0, _visual.model_height * share, 0.0)
		if space.intersect_ray(PhysicsRayQueryParameters3D.create(eye, point, 1)).is_empty():
			return true
	return false
