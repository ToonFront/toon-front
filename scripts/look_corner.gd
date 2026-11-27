extends Node3D
# The look gate: one 20 x 20 m harbour corner dressed with the world kit at final density, under the game's own
# sun, sky and fog. It exists to be looked at (tools/snapshot_corner.gd shoots it), not to be played: there is no
# match here, only a Bluejacket and a Crimson standing in it for scale.

## The painted ground. Worn ground where units walk (pairs of world xz points: from, to), and grass tufts at
## the foot of walls (the same). The ground shader takes up to 8 of each.
@export var walk_from: PackedVector2Array = PackedVector2Array()
@export var walk_to: PackedVector2Array = PackedVector2Array()
@export var tuft_from: PackedVector2Array = PackedVector2Array()
@export var tuft_to: PackedVector2Array = PackedVector2Array()

@onready var sun: DirectionalLight3D = $Sun
@onready var sea: MeshInstance3D = $Sea
@onready var units: Node3D = $Units

func _ready() -> void:
	# a directional light shines down its -Z: the way to the sun is +Z (the sea's glints point there)
	(sea.get_active_material(0) as ShaderMaterial).set_shader_parameter("sun_dir", sun.global_transform.basis.z)

	var ground := ($Ground/MeshInstance3D as MeshInstance3D).get_active_material(0) as ShaderMaterial
	for lines: Array in [["walk", walk_from, walk_to], ["tuft", tuft_from, tuft_to]]:
		var from: PackedVector2Array = (lines[1] as PackedVector2Array).duplicate()
		var to: PackedVector2Array = (lines[2] as PackedVector2Array).duplicate()
		var count := mini(mini(from.size(), to.size()), 8)
		from.resize(8)
		to.resize(8)
		ground.set_shader_parameter(lines[0] + "_count", count)
		ground.set_shader_parameter(lines[0] + "_a", from)
		ground.set_shader_parameter(lines[0] + "_b", to)

func _physics_process(delta: float) -> void:
	# nobody drives these two: one movement step with no wish keeps them standing on the ground, in idle
	for unit in units.get_children():
		(unit as BaseCharacter).step_movement(Vector3.ZERO, delta)
