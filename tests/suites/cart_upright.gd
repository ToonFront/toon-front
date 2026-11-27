extends "res://tests/suites/cart.gd"
# The mule cart stays upright (M13, GAME_DESIGN 21 "cart feel checks"): the fuzz of cart.gd (`_upright`, its bands and
# their reasons are there) on its own: 1,000 random drives of 6 s on each map of the rotation, about 1.1 M physics steps
# (0.3 ms a step on an idle core: about 6 minutes). Its own suite so the cart's unit checks finish fast whatever the load.

func run() -> void:
	timeout_sec = 3000.0
	SquadCommand.mode_override = "off" # nobody gives orders
	var t0 := Time.get_ticks_msec()
	await _upright()
	metric("part_upright_wall_s", (Time.get_ticks_msec() - t0) / 1000.0)
	SquadCommand.mode_override = ""
