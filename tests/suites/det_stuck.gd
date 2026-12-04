extends "res://tests/suites/det_twice.gd"
# Lane tools T-11 (2026-12-03): det_twice with bots made to stick, so the brain's stuck paths run (unstick,
# BotBackOut, the B8 move) in a live match. Each run, right after the boot, stages unstick_walks' two Cove spots:
# a Blue bot pressed into Cover/DistrictCrateAWest and a Red bot wedged between a Sandbags wall and CrateWallEast,
# each routed through the obstacle. The same staging in every run: the control's two runs must still match.

const STUCK := [
	{"team": BaseCharacter.Team.BLUE, "spot": Vector3(-54.249, 0.004, -12.847), "goal": Vector3(-31.841, 0.4, -7.127), "face": Vector3(-52.0, 0.4, -14.25)},
	{"team": BaseCharacter.Team.RED, "spot": Vector3(-19.9997, 0.0002, -17.0223), "goal": Vector3(-24.6999, 0.4, -8.9211), "face": Vector3(-22.7672, 0.4, -12.7538),
		"sandbags": Transform3D(Vector3(-0.216065, 0.0, -0.976379), Vector3(0.0, 1.0, 0.0), Vector3(0.976379, 0.0, -0.216065), Vector3(-20.73625, 0.0, -17.11147))},
]

var _brains: Array = []

func stage() -> void:
	_brains.clear()
	for case: Dictionary in STUCK:
		var unit: BaseCharacter = team_units(case.team)[0]
		if case.has("sandbags"):
			var wall := Sandbags.new()
			wall.team = case.team
			wall.by = unit # as Sandbags.place sets them: a wall without placed_by made role_tools' readers log errors
			wall.set_meta(&"placed_by", unit)
			gm.add_child(wall)
			wall.global_transform = case.sandbags
		place(unit, case.spot, rad_to_deg(yaw_towards(case.spot, case.face)))
		var brain := brain_of(unit)
		brain.reset()
		brain._route.clear()
		brain._route.append(case.goal)
		brain.nav_agent.target_position = case.goal
		brain.current_state = BotBrain.State.NAVIGATE
		_brains.append(brain)
	await frames(1)

## What ran in the staged bots' first 10 s: the watchdog (unstick, its meta LAST_FIRE), a back-out (POINT), a B8 move
var _seen := {"watchdog": 0, "back_out": 0, "b8": 0}

func _watch() -> void:
	for brain in _brains: # untyped: a brain freed at the unboot is an error in a typed var
		if not is_instance_valid(brain):
			continue
		_seen["watchdog"] += int(brain.has_meta(BotBackOut.LAST_FIRE))
		_seen["back_out"] += int(brain.has_meta(BotBackOut.POINT))
		_seen["b8"] = maxi(_seen["b8"], brain.recoveries)

func _run(world: Script, seed_n: int, on: bool) -> Dictionary:
	_seen = {"watchdog": 0, "back_out": 0, "b8": 0}
	physics_frame.connect(_watch)
	var r: Dictionary = await super(world, seed_n, on)
	physics_frame.disconnect(_watch)
	print("INFO  stuck paths seed %d: frames with a watchdog fire on record %d, frames backing out %d, B8 moves %d" % [seed_n, _seen["watchdog"], _seen["back_out"], _seen["b8"]])
	return r
