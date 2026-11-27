extends "res://tests/suites/story_sims.gd"
# The gate sample of story_sims (60 novice runs, 200 full matches): run_all passes a suite no arguments, so this file
# sets `full=1`. A "slow" entry in tests/suites.d/story.list: hours of bot matches, never in --quick.

func run() -> void:
	_extra["full"] = "1"
	await super()
