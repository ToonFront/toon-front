class_name KnifeHint
extends RefCounted
# Lane deadeye, main's ruling D-16: the knife has no cell of its own, so the Corsair's first LIVES lives say its key,
# in the style of the kit's on-use lines (RoleLayer._say_line: the lit line over the tool cell, counted per device in
# RoleLayer.lines_seen and kept in the settings file). A life starts when the local player is alive and was not, or is
# a new body. Shown with the key in use (a remapped key shows as remapped).
# Duck-typed on the layer (line_label, line_left, why_left, why_cell, tool_box, lines_seen): names no RoleLayer.

const ID := &"knife"
const LIVES: int = 3
const SECONDS: float = 3.0
const TEXT := "[%s] Knife: a KO from behind"
const _WAS := &"knife_hint_was" # the layer's meta: [player instance id, alive]

## The text shown for the key in use
static func text() -> String:
	Knife.ensure_action()
	return TEXT % AccessInput.label_of(AccessInput.binding_of(Knife.ACTION))

## RoleLayer, each frame: at the start of a life of a local Corsair, while he has seen it fewer than LIVES times
static func tick(layer: Node, player: Node) -> bool:
	var alive := player != null and is_instance_valid(player) and not (player as BaseCharacter).health_component.is_dead
	var was: Array = layer.get_meta(_WAS, [0, false])
	var id := player.get_instance_id() if player != null and is_instance_valid(player) else 0
	layer.set_meta(_WAS, [id, alive])
	if not alive or (was[0] == id and was[1]) or not Knife.carries(player):
		return false
	var seen: Dictionary = layer.get(&"lines_seen")
	var label := layer.get(&"line_label") as Label
	if label == null or int(seen.get(ID, 0)) >= LIVES:
		return false
	seen[ID] = int(seen.get(ID, 0)) + 1
	layer.call(&"_save_line", ID)
	layer.set(&"why_left", 0.0)
	layer.set(&"why_cell", layer.get(&"tool_box"))
	label.text = text()
	layer.set(&"line_left", SECONDS)
	return true
