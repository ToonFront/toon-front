class_name ContactBlobs
extends MultiMeshInstance3D
# Every contact blob of one scene in one draw call. A KitPiece hands its blob in at load; the MultiMesh is
# rebuilt once, at the end of the frame, however many pieces arrived in it.

const SHADER: Shader = preload("res://shaders/contact_blob.gdshader")
const LIFT: float = 0.02 # above the surface the piece stands on: no two faces share a plane
const NODE_NAME := "ContactBlobs"

static var _material: ShaderMaterial = null

var _blobs: Dictionary = {} # piece instance id -> Transform3D (world)
var _dirty: bool = false

## The shared blob material (units use it too)
static func material() -> ShaderMaterial:
	if _material == null:
		_material = ShaderMaterial.new()
		_material.shader = SHADER
	return _material

## The blob holder of the scene a piece belongs to (made on first use, beside the scene's other children)
static func for_piece(piece: Node3D) -> ContactBlobs:
	var host: Node = piece.owner if piece.owner else piece.get_parent()
	# (the holder joins the tree at the end of the frame, so it is remembered on the host, not looked up by name)
	var found := host.get_meta(NODE_NAME) as ContactBlobs if host.has_meta(NODE_NAME) and is_instance_valid(host.get_meta(NODE_NAME)) else null
	if found == null:
		found = ContactBlobs.new()
		found.name = NODE_NAME
		found.top_level = true
		var quad := PlaneMesh.new()
		quad.size = Vector2.ONE
		quad.material = material()
		found.multimesh = MultiMesh.new()
		found.multimesh.transform_format = MultiMesh.TRANSFORM_3D
		found.multimesh.mesh = quad
		found.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		host.add_child.call_deferred(found)
		host.set_meta(NODE_NAME, found)
	return found

func add(piece: Node3D, blob: Transform3D) -> void:
	_blobs[piece.get_instance_id()] = blob
	piece.tree_exiting.connect(_forget.bind(piece.get_instance_id()), CONNECT_ONE_SHOT)
	_touch()

## How many blobs lie in this scene
func count() -> int:
	return _blobs.size()

func _forget(id: int) -> void:
	_blobs.erase(id)
	_touch()

func _touch() -> void:
	if not _dirty:
		_dirty = true
		_rebuild.call_deferred()

func _rebuild() -> void:
	_dirty = false
	if not is_inside_tree():
		return
	global_transform = Transform3D.IDENTITY
	multimesh.instance_count = _blobs.size()
	var i := 0
	for id: int in _blobs:
		multimesh.set_instance_transform(i, _blobs[id])
		i += 1
