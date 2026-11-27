class_name KitPiece
extends StaticBody3D
# One piece of the world as a map uses it: the model in the game's toon look, inside simple colliders a unit and a
# bullet meet. Two kinds of model wear this script:
#   - a kit piece (assets/kit/*.glb, one mesh in the kit's palette material): its wrapper scene in scenes/kit/
#     carries hand-made shapes, and its lantern glass and lit windows glow (palette_glow);
#   - a hero prop (assets/props/<name>/<name>.glb, a textured mesh): its wrapper in scenes/hero_props/ sets
#     palette_glow to 0 (its UVs use the whole texture) and may let the script make the collider from the mesh.
# A closed building also carries its footprint: the navigation bake sees a collider shell as walkable ground with a
# roof over it, so without the footprint the navmesh keeps a pocket inside every building.

enum ColliderFrom { SCENE, MODEL_BOX, MODEL_HULL, GIVEN_BOX }

## The ground outline of a closed building (local x and z, in metres). Empty: a piece units walk around or over.
@export var footprint: PackedVector2Array = PackedVector2Array()
## How tall the footprint is: at least the top of the highest collider, so no roof stays walkable either
@export var footprint_height: float = 0.0

## Share of the model's own colour that shows even in full shade (toon.gdshader's shade_fill): without it the
## shaded side of a crate or a wall sinks to a near-black navy under this sky
@export_range(0.0, 1.0) var shade_fill: float = 0.2

## How strongly the faces in the kit palette's glow row (lantern glass, lit windows) shine with their own colour.
## 0 for a model that does not wear the kit palette: there the row means nothing.
@export_range(0.0, 4.0) var palette_glow: float = 0.9
## The painted layer on the model (toon.gdshader's paint): brush noise, lighter tops, a darker foot
@export_range(0.0, 1.0) var paint: float = 0.75
@export_group("A baked texture (hero props)")
## Pulls a baked texture toward a blurred copy of itself, so its detail is no busier than the kit's
@export_range(0.0, 1.0) var texture_soften: float = 0.0
## 1 keeps the baked colours, lower takes them toward grey
@export_range(0.0, 1.5) var texture_saturation: float = 1.0
## Below 1 lifts the dark parts of the texture more than the light ones (a near-black cannon becomes dark iron)
@export_range(0.3, 1.5) var texture_gamma: float = 1.0
## Multiplies the texture: brightness and hue
@export var tint: Color = Color.WHITE
@export_group("")
## A soft dark blob on the ground under the piece, sized from its colliders. Off for a piece that does not
## stand on ground (a pier over water, a boat, stairs).
@export var contact_shadow: bool = true
## Small dressing is not drawn from further away than this (metres; 0 = always drawn). The render budget's lever:
## a bush across the map costs triangles and shows as a few pixels.
@export var draw_distance: float = 0.0
## Where the colliders come from: the shapes in the scene, or made at load from the model (one box around it, or
## one convex hull per mesh). The kit's own pieces carry their shapes in the scene.
@export var collider_from: ColliderFrom = ColliderFrom.SCENE
## For "Given Box": the collider is one box of this size standing on the piece's origin, whatever the model is.
## A map uses it where two different props must be the same obstacle (the west and east twins of a fair map).
@export var given_box: Vector3 = Vector3.ZERO

## The contact blob's place in this piece's own space (its scale is the blob's size in metres); null: none
var contact_blob: Variant = null

## The footprint as the navigation bake reads it (null: this piece has none)
var obstacle: NavigationObstacle3D = null

func _ready() -> void:
	ToonKit.restyle(self, {"fill": shade_fill, "glow": palette_glow, "paint": paint, "soften": texture_soften, "saturation": texture_saturation, "gamma": texture_gamma, "tint": tint})
	if collider_from == ColliderFrom.GIVEN_BOX:
		for old in find_children("*", "CollisionShape3D", true, false):
			old.free() # the wrapper's own shapes give way
		var given := CollisionShape3D.new()
		given.name = "Box"
		var given_shape := BoxShape3D.new()
		given_shape.size = given_box
		given.shape = given_shape
		given.position = Vector3(0.0, given_box.y * 0.5, 0.0)
		add_child(given)
	elif collider_from != ColliderFrom.SCENE:
		_collide_like_the_model()
	if contact_shadow:
		_lay_contact_blob()
	if draw_distance > 0.0:
		for node in find_children("*", "GeometryInstance3D", true, false):
			(node as GeometryInstance3D).visibility_range_end = draw_distance
	if footprint.size() >= 3 and footprint_height > 0.0:
		obstacle = NavigationObstacle3D.new()
		obstacle.name = "Footprint"
		var outline := PackedVector3Array()
		for corner in footprint:
			outline.append(Vector3(corner.x, 0.0, corner.y))
		obstacle.vertices = outline
		obstacle.height = footprint_height
		obstacle.affect_navigation_mesh = true
		obstacle.carve_navigation_mesh = true
		obstacle.avoidance_enabled = false # a building is not a moving agent: the bake is all it is for
		add_child(obstacle)

## Makes `region`'s next bake cut this building out. A piece placed under the region needs no call: the bake
## finds the footprint among the region's descendants. A piece that lives elsewhere hands its footprint over.
func register_footprint(region: NavigationRegion3D) -> void:
	if obstacle and not region.is_ancestor_of(obstacle):
		obstacle.reparent(region)

## register_footprint for every kit piece under `root`: call it before the bake
static func register_footprints(root: Node, region: NavigationRegion3D) -> void:
	for node in root.find_children("*", "StaticBody3D", true, false):
		if node is KitPiece:
			(node as KitPiece).register_footprint(region)

# A box around the whole model, or a convex hull around each of its meshes
func _collide_like_the_model() -> void:
	var box := AABB()
	var first := true
	for node in find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		if mesh_instance.mesh == null:
			continue
		var to_piece := global_transform.affine_inverse() * mesh_instance.global_transform
		if collider_from == ColliderFrom.MODEL_HULL:
			var hull := CollisionShape3D.new()
			hull.name = "Hull" + str(get_child_count())
			hull.shape = mesh_instance.mesh.create_convex_shape(true, false) # not simplified: a simplified hull lies inside the mesh
			hull.transform = to_piece
			add_child(hull)
		else:
			var part: AABB = to_piece * mesh_instance.get_aabb()
			box = part if first else box.merge(part)
			first = false
	if collider_from == ColliderFrom.MODEL_BOX and not first:
		var around := CollisionShape3D.new()
		around.name = "Box"
		var shape := BoxShape3D.new()
		shape.size = box.size
		around.shape = shape
		around.position = box.get_center()
		add_child(around)

# The ground the colliders cover, as a box in this piece's own space
func collider_bounds() -> AABB:
	var box := AABB()
	var first := true
	for node in find_children("*", "CollisionShape3D", true, false):
		var shape_node := node as CollisionShape3D
		var half := Vector3.ZERO
		if shape_node.shape is BoxShape3D:
			half = (shape_node.shape as BoxShape3D).size * 0.5
		elif shape_node.shape is CylinderShape3D:
			var cylinder := shape_node.shape as CylinderShape3D
			half = Vector3(cylinder.radius, cylinder.height * 0.5, cylinder.radius)
		elif shape_node.shape is ConvexPolygonShape3D:
			var hull := AABB()
			var points := (shape_node.shape as ConvexPolygonShape3D).points
			for i in points.size():
				hull = AABB(points[i], Vector3.ZERO) if i == 0 else hull.expand(points[i])
			var part_hull: AABB = (global_transform.affine_inverse() * shape_node.global_transform) * hull
			box = part_hull if first else box.merge(part_hull)
			first = false
			continue
		else:
			continue
		var part: AABB = (global_transform.affine_inverse() * shape_node.global_transform) * AABB(-half, half * 2.0)
		box = part if first else box.merge(part)
		first = false
	return box

# One soft dark blob under the piece: it reads as standing on the ground, not laid over it. All blobs of a scene
# are one MultiMesh (ContactBlobs), so a hundred pieces cost one draw call.
func _lay_contact_blob() -> void:
	var box := collider_bounds()
	if box.size.x <= 0.0 or box.size.z <= 0.0:
		return
	var size := Vector2(box.size.x, box.size.z) * 1.3 + Vector2(0.7, 0.7)
	contact_blob = Transform3D(Basis.from_scale(Vector3(size.x, 1.0, size.y)), Vector3(box.get_center().x, ContactBlobs.LIFT, box.get_center().z))
	ContactBlobs.for_piece(self).add(self, global_transform * (contact_blob as Transform3D))

