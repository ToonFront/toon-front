extends "res://tests/suites/gags_world.gd"
# The gate sample of gags_world (N_FULL Cove bot matches): run_all passes a suite no arguments, so this file sets
# `full=1`. A "slow" entry in tests/suites.d/gags.list: an hour or more of bot matches, never in --quick.

func run() -> void:
	_extra["full"] = "1"
	await super()
