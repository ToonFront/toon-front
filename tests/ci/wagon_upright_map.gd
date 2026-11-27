extends "res://tests/suites/wagon_upright.gd"
# wagon_upright for one map of the rotation (-- map=N, the index in MapRegistry.ids()), as cart_upright_N does for the
# cart: the CI runs the three maps as three jobs. Each map is judged on its own, by the same bands.

func run() -> void:
	upright_map_index = int(arg("map", -1))
	await super.run()
