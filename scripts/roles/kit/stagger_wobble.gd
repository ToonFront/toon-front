class_name StaggerWobble
extends Node3D
# Role wave, contract 2: what a staggered unit looks like. A child of KitFx's "stagger" effect node: while that node
# shows, the unit's model sways side to side (a dizzy wobble); when it hides, the model stands straight again. The
# look only: it turns the CharacterModel node, never the body, the aim or a hit box (presentation never moves the sim).

const SWAY_RAD: float = 0.2
const SWAYS_PER_SECOND: float = 3.5

var _t: float = 0.0
var _swaying: bool = false

func _process(delta: float) -> void:
	var model := _model()
	if model == null:
		return
	if is_visible_in_tree():
		_t += delta
		model.rotation.z = sin(_t * TAU * SWAYS_PER_SECOND) * SWAY_RAD
		_swaying = true
	elif _swaying:
		model.rotation.z = 0.0
		_swaying = false
		_t = 0.0

func _exit_tree() -> void:
	var model := _model()
	if model and _swaying:
		model.rotation.z = 0.0

# KitFx hangs under the unit; the effect node under KitFx; this under the effect node
func _model() -> Node3D:
	var at: Node = self
	for i in 4:
		at = at.get_parent()
		if at == null:
			return null
		if at is BaseCharacter:
			return (at as BaseCharacter).visual
	return null
