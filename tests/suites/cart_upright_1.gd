extends "res://tests/suites/cart_upright.gd"
# The cart's upright fuzz for map 1 of the rotation only (see cart.gd `upright_map_index`): one map a job, so each
# fits its watchdog under load and the maps run side by side.

func _init() -> void:
	upright_map_index = 1
