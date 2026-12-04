class_name KnifeSwing
extends Node3D
# Lane deadeye: what the Corsair's knife stab looks like (Knife is the rule). KitFx builds one under `Fx_stab` and
# shows it while the `stab` effect runs (EV_FX carries it to clients): the knife leaves the left hand, thrusts
# THRUST_M along the body's forward in OUT_S and comes back. Presentation only; names only the knife's file.

const KNIFE := "res://assets/roles/knife.glb"
## Where the thrust starts (unit space: -Z is forward): the left hand, as CloakVeil holds it
const FROM := Vector3(-0.3, 1.05, -0.42)
const THRUST_M: float = 0.75
const OUT_S: float = 0.08
const BACK_S: float = 0.2

var unit: Node3D = null
var _t: float = 0.0

func _ready() -> void:
	var n := get_parent()
	while n != null and not (&"current_weapon" in n):
		n = n.get_parent()
	unit = n as Node3D
	if ResourceLoader.exists(KNIFE):
		var knife := (load(KNIFE) as PackedScene).instantiate() as Node3D
		knife.name = "Knife"
		add_child(knife)
	visibility_changed.connect(func() -> void: _t = 0.0)

## How far along the thrust the blade is, 0..1, `t` seconds after the stab
static func reach_at(t: float) -> float:
	return clampf(t / OUT_S, 0.0, 1.0) if t <= OUT_S else clampf(1.0 - (t - OUT_S) / BACK_S, 0.0, 1.0)

func _process(delta: float) -> void:
	var knife := get_node_or_null(^"Knife") as Node3D
	if knife == null or unit == null or not is_instance_valid(unit) or not is_visible_in_tree():
		return
	_t += delta
	knife.global_transform = unit.global_transform * Transform3D(Basis.IDENTITY, FROM + Vector3(0.0, 0.0, -THRUST_M * reach_at(_t)))
