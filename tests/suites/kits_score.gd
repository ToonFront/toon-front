extends "res://tests/suites/sim_match.gd"
# Feature kits step 5 (main's ruling for agent 7): the mode's own score per side, so the kits' win share can be read
# beside the base's. One whole match (sim_match, all its own checks), plus one line:
#   SCORE {"drained": [by blue, by red], "kills": [blue, red]}: the tickets each side drained from the other.
# It needs nothing of the kits, so the same file runs on the base build. kits_sim extends it.
#   -- seed=N scenario=bots|human

var tickets_start: Array = [] ## [blue, red] at the first instrumented unit (before the match clock runs)
var tickets_end: Array = []
var kills_by: Array = [0, 0]

func _instrument(u: BaseCharacter) -> void:
	super._instrument(u)
	if tickets_start.is_empty():
		tickets_start = [gm.blue_tickets, gm.red_tickets]
		tickets_end = tickets_start.duplicate()
		gm.tickets_updated.connect(func(b: int, r: int) -> void: tickets_end = [b, r])
		gm.unit_killed.connect(func(victim: BaseCharacter, killer: BaseCharacter, _h: bool) -> void:
			if killer and is_instance_valid(killer) and is_instance_valid(victim) and killer.team != victim.team:
				kills_by[killer.team] += 1)

func run() -> void:
	await super.run()
	var drained := [0, 0] if tickets_start.is_empty() else [int(tickets_start[1]) - int(tickets_end[1]), int(tickets_start[0]) - int(tickets_end[0])]
	print("SCORE " + JSON.stringify({"drained": drained, "kills": kills_by, "start": tickets_start, "end": tickets_end}))
	check("score: the match drained tickets (the score line read a running match)", drained[0] + drained[1] > 0, str(drained))
