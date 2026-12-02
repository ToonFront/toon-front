extends Node
# Hides a role prop in every view from the moment its up tips past TIPPED_DEG from the world's up (a roll, a death) until
# it is back under (W2, 2026-11-29): a prop rides the upper spine, so it went upside down with the body; and from the
# first frame of death until the body is up again (W6: a lying body's prop went through the floor at 91 deg, under the
# angle). A replay's and the killcam's puppets carry the same health, so it holds there too. Drawing only: the prop is a visual child of a bone, the sim never reads it. A child of the prop (RoleWear.dress adds it).

const TIPPED_DEG: float = 100.0
const GROUP := &"role_props"

var _prop: Node3D = null
var _unit: BaseCharacter = null # whose body it rides

func _ready() -> void:
	_prop = get_parent() as Node3D
	_prop.add_to_group(GROUP)
	var at := _prop.get_parent()
	while at != null and not at is BaseCharacter:
		at = at.get_parent()
	_unit = at as BaseCharacter
	process_mode = Node.PROCESS_MODE_ALWAYS # a replay's bodies move while the tree is paused
	process_priority = 100
	# the pose: the bone attachment above moves on the same signal and connected first, so no frame draws the old verdict
	var mount := _prop.get_parent() as BoneAttachment3D
	if mount and mount.get_parent() is Skeleton3D:
		(mount.get_parent() as Skeleton3D).skeleton_updated.connect(judge)

func _process(_delta: float) -> void:
	judge() # the body's own heading and tilt, which no pose update announces

func judge() -> void:
	if _prop.is_inside_tree():
		var dead := _unit != null and _unit.health_component != null and _unit.health_component.is_dead
		_prop.visible = not dead and _prop.global_basis.y.angle_to(Vector3.UP) <= deg_to_rad(TIPPED_DEG)
