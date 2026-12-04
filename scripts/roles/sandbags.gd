class_name Sandbags
extends StaticBody3D
# The Sapper's tool: a short wall of sandbags set down AHEAD metres in front, across the way the crosshair points.
# It is Environment (layer 1): it stops rounds (WeaponBase's ray), sight (bots, the enemy cue) and bodies, like the
# harbour's low wall, and it is as high (1.1 m: a standing body is covered to the chest, the head is not). A body
# pressed against it hops over (RoleLayer), so it never traps a bot. It stands LIFETIME seconds; one wall a Sapper.

const GROUP := &"role_sandbags"
const MODEL := "res://assets/roles/sandbags.glb"
## Across, high, deep (the model's footprint)
const SIZE := Vector3(2.4, 1.1, 0.6)
## The wall's middle stands this far in front of the Sapper's feet
const AHEAD: float = 1.4
const LIFETIME: float = 25.0
## The ground under the wall may sit this far above or below the Sapper's feet
const STEP: float = 0.6

var team: int = 0
var by: BaseCharacter = null
## A net client's copy (it collides the same, so the client's prediction meets the same wall)
var shown_only: bool = false
var age: float = 0.0

## Sets the wall down. False (nothing placed) when the spot is in a wall or a body, off the ground, or behind cover
## the Sapper would have to reach through.
static func place(state: RoleState, direction: Vector3) -> bool:
	var unit := state.unit
	var spot: Variant = fit(unit, direction)
	if spot == null:
		return false
	RoleTools.replace_placed(state, GROUP)
	var wall := Sandbags.new()
	wall.name = "Sandbags"
	wall.team = unit.team
	wall.by = unit
	wall.set_meta(&"placed_by", unit)
	unit.get_parent().add_child(wall)
	wall.global_transform = spot
	return true

## Where the wall would stand for `unit` along `direction` (its base on the ground), or null when it has no room
## (feature kits: the aim marker draws this ghost; place() sets it down)
static func fit(unit: BaseCharacter, direction: Vector3) -> Variant:
	var flat := Vector3(direction.x, 0.0, direction.z)
	if flat.length() < 0.1:
		flat = -unit.global_basis.z
	flat = flat.normalized()
	var world := unit.get_world_3d()
	var centre_xz := unit.global_position + flat * AHEAD
	var at: Variant = RoleTools.ground(world, centre_xz, STEP + 0.5, STEP + 0.3)
	if at == null or absf((at as Vector3).y - unit.global_position.y) > STEP:
		return null
	var base := at as Vector3
	var space := world.direct_space_state
	var waist := Vector3(0.0, 0.6, 0.0)
	if not space.intersect_ray(PhysicsRayQueryParameters3D.create(unit.global_position + waist, base + waist, ShotSkin.unit_mask())).is_empty():
		return null # a wall between the Sapper and the spot
	var basis := Basis(Vector3.UP, atan2(-flat.x, -flat.z))
	var box := BoxShape3D.new()
	box.size = SIZE
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = box
	query.collision_mask = ShotSkin.unit_mask() | 2 | 4 # the map and the bodies of both teams
	query.transform = Transform3D(basis, base + Vector3(0.0, SIZE.y * 0.5 + 0.04, 0.0))
	query.exclude = [unit.get_rid()]
	if not space.intersect_shape(query, 1).is_empty():
		return null
	return Transform3D(basis, base)

func _ready() -> void:
	add_to_group(GROUP)
	collision_layer = 1
	collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = SIZE
	shape.shape = box
	shape.position = Vector3(0.0, SIZE.y * 0.5, 0.0)
	add_child(shape)
	if ResourceLoader.exists(MODEL):
		var model := (load(MODEL) as PackedScene).instantiate() as Node3D
		ToonKit.restyle(model, RoleWear.LOOK)
		add_child(model)

func _physics_process(delta: float) -> void:
	age += delta
	if age >= LIFETIME:
		get_parent().remove_child(self)
		queue_free()
