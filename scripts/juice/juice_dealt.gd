class_name JuiceDealt
extends RefCounted
# The one door from the sim's hit code to the juice layer (lane juice, main's ruling 3): base_character.gd and
# net_client.gd hand a hit the player DEALT here. No typed reference to JuiceLayer or any scene class, so the two shared
# scripts pick up no load cycle (base_character.gd -> JuiceLayer -> ... -> bot.tscn -> base_character.gd broke the load).

const GROUP := &"juice_layer"

## Shows the number on the juice layer; false when no layer is up (no HUD), so the caller keeps its own label
static func show(tree: SceneTree, at: Vector3, amount: float, head: bool) -> bool:
	var layer: Node = tree.get_first_node_in_group(GROUP) if tree != null else null
	if layer == null:
		return false
	layer.call("add_number", at, roundi(amount), head)
	return true

## The killcam's caption with the death card in it (scripts/replay/killcam.gd, one line); unchanged with no layer
static func killcam_caption(by: Node, text: String) -> String:
	var layer: Node = by.get_tree().get_first_node_in_group(GROUP) if by and by.is_inside_tree() else null
	return layer.call("killcam_caption", by, text) if layer else text
