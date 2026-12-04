class_name ShotSkin
extends RefCounted
# Lane coverline (2026-12-02, main's ruling C-1): a round meets what the player sees, a unit walks into what it always
# walked into. Two layers per kit piece:
#
#   shot layer 1 (Environment)  a "ShotSkin" child body: a trimesh of each drawn mesh of the piece. Every ray that asks
#                               for layer 1 (ShotLine ray 2, ray 1, bot sight, aim assist, the camera arm) meets the
#                               model, not the air of a box or a hull round it (the Cove fountain: 46 % of its hull).
#   walk layer WALK             the piece's own shapes as before (given box, hull, the scene's shapes). Units and carts
#                               mask WALK instead of 1; the navigation bake parses WALK only, so its mesh is unchanged.
#
# Everything else that blocks (ground, walls, boundary, props, a Sapper's sandbags, the cart) keeps layer 1 and also
# gets WALK, so a unit still stands on it. All of it happens in install (one hook in MapRoot._ready, before the bake):
# every kit piece in the tree wears its skin, every body is adopted, the bake reads WALK; a body that enters later gets
# one deferred look after its _ready. Without a map nothing changes: a test that lays its own floor and kit pieces
# keeps the old one-layer world.

## The walk layer (layer 6; 1-5 are named in project.godot, 18 and 20 are share_card's camera layers)
const WALK: int = 1 << 5
const ENV: int = 1
const GROUP := &"shot_skin"
## The plain props (a rock, a cypress, a crate) are cover too: they wear a skin like a kit piece
const PROPS := "res://scenes/props/"

static var _active: int = 0
## false: install does nothing, the old one-layer world (the measures' "before" arm: skin=0)
static var enabled := OS.get_environment("TF_SHOT_SKIN") != "0" and not OS.get_cmdline_user_args().has("shot_skin=0") # TF_SHOT_SKIN=0 or the user arg shot_skin=0 (a gh_batch line carries no env): the old world
static var _shapes := {} # Mesh -> ConcavePolygonShape3D: twenty crates share one

## The mask a unit moves with: WALK while a map with shot skins is up, else the old Environment layer
static func unit_mask() -> int:
	return WALK if _active > 0 else ENV

static func active() -> bool:
	return _active > 0

## The body a ray result stands for: a shot skin answers for its kit piece (a caller that asks "did I hit that
## piece / that building" compares this, never the raw collider)
static func owner_of(collider: Object) -> Object:
	if collider is Node and (collider as Node).is_in_group(GROUP):
		return (collider as Node).get_parent()
	return collider

## The piece's shot skin: its walk shapes leave layer 1 for WALK, a trimesh of each drawn mesh takes layer 1.
## A piece not on layer 1 (dressing a round passes) is left as it is.
static func wear(piece: StaticBody3D) -> void:
	if piece.collision_layer & ENV == 0 or piece.get_node_or_null("ShotSkin") != null:
		return
	var skin := StaticBody3D.new()
	skin.name = "ShotSkin"
	skin.collision_layer = ENV
	skin.collision_mask = 0
	skin.add_to_group(GROUP)
	var to_piece := piece.global_transform.affine_inverse()
	for node in piece.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		if mesh_instance.mesh == null or not mesh_instance.visible:
			continue
		var part := CollisionShape3D.new()
		part.shape = _trimesh(mesh_instance.mesh)
		part.transform = to_piece * mesh_instance.global_transform
		skin.add_child(part)
	if skin.get_child_count() == 0:
		skin.free() # nothing drawn: the piece's own shapes keep layer 1
		return
	piece.collision_layer = (piece.collision_layer & ~ENV) | WALK
	piece.add_child(skin)

static func _trimesh(mesh: Mesh) -> Shape3D:
	if not _shapes.has(mesh):
		var shape := mesh.create_trimesh_shape()
		shape.backface_collision = true # a round from inside an open model (a hull, a basin) stops on its far wall
		_shapes[mesh] = shape
	return _shapes[mesh]

## MapRoot._ready, before the bake: the whole tree gets WALK where it has layer 1, units and carts move on WALK, and
## the bake reads WALK only. Undone when the map leaves the tree.
static func install(map: Node, region: NavigationRegion3D) -> void:
	if not enabled:
		return
	_active += 1
	var tree := map.get_tree()
	_walk(tree.root)
	if region and region.navigation_mesh:
		region.navigation_mesh.geometry_collision_mask = WALK
	if not tree.node_added.is_connected(_on_node_added):
		tree.node_added.connect(_on_node_added)
	map.tree_exiting.connect(_uninstall.bind(tree), CONNECT_ONE_SHOT)

static func _uninstall(tree: SceneTree) -> void:
	_active = maxi(_active - 1, 0)
	if _active == 0 and tree.node_added.is_connected(_on_node_added):
		tree.node_added.disconnect(_on_node_added)

static func _walk(root: Node) -> void:
	if root is PhysicsBody3D:
		adopt(root as PhysicsBody3D)
	for node in root.find_children("*", "PhysicsBody3D", true, false):
		adopt(node as PhysicsBody3D)

static func _on_node_added(node: Node) -> void:
	if node is PhysicsBody3D:
		(func() -> void: if is_instance_valid(node) and _active > 0: adopt(node as PhysicsBody3D)).call_deferred()

## One body into the two-layer world: a blocker on layer 1 also gets WALK; a mover (a unit, the cart) that masks
## layer 1 masks WALK instead, so it meets the walk shapes, never a shot skin.
static func adopt(body: PhysicsBody3D) -> void:
	if body.is_in_group(GROUP):
		return
	if body is KitPiece or (body is StaticBody3D and body.scene_file_path.begins_with(PROPS)):
		wear(body as StaticBody3D)
	if body is CharacterBody3D:
		if body.collision_mask & ENV:
			body.collision_mask = (body.collision_mask & ~ENV) | WALK
	if body.collision_layer & ENV:
		body.collision_layer |= WALK
