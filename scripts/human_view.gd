class_name HumanView
extends RefCounted
# Is a point on some human's screen? B8 of the bot contract (GAME_DESIGN 9.1): a bot stuck for a long time may be moved
# on to its next route point, but only where no human can see it happen. The humans are the units BotTag does not call
# bots: offline the Player (its camera's frustum), on a server the seats clients took (no camera there: the screen is
# a cone round the way the unit faces, as wide as the widest screen). A dead human still looks at the world.

## Half the width of the widest screen (20:9 at Godot's 75 deg vertical FOV is 119 deg across), and a margin on top
const SCREEN_HALF_ANGLE_DEG: float = 65.0
## Nearer than this a human sees a bot whichever way it faces (a camera sits behind the shoulder)
const BESIDE_M: float = 3.0

static func sees(tree: SceneTree, point: Vector3) -> bool:
	for node in tree.get_nodes_in_group("characters"):
		var unit := node as BaseCharacter
		if unit == null or BotTag.is_bot(unit):
			continue
		var to := point - unit.global_position
		to.y = 0.0
		if to.length() < BESIDE_M:
			return true
		var player := unit as Player
		if player and player.camera and player.camera.is_inside_tree():
			if player.camera.is_position_in_frustum(point):
				return true
			continue
		var facing := -unit.global_transform.basis.z
		facing.y = 0.0
		if facing.angle_to(to) <= deg_to_rad(SCREEN_HALF_ANGLE_DEG):
			return true
	return false
