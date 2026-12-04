extends BaseCharacter
# Lane deadeye: a suite body that counts as the human's seat (BaseCharacter.is_player_controlled), without a Player's
# camera and input. tests/suites/deadeye.gd puts it on a lone character before it enters the tree.

func is_player_controlled() -> bool:
	return true
