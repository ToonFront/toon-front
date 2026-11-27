extends "res://tests/lib/test_case.gd"
# Lane clip, one-off: records the fixture tests/fixtures/clip_base_replay.tfr ON THE LANE BASE (before the DEED and
# ROLE events), so clip_moment can show that a replay made before lane clip still parses, ranks and plays.
# Run it in a copy of the base tree: godot --headless --fixed-fps 60 --path . --script tools/clip_base_replay.gd -- out=<abs path>
# A 20 s seeded bot match with one forced hat-shot kill of the player (the gag fields, as the base records them).

func run() -> void:
	timeout_sec = 300.0
	await boot(11)
	await sim_seconds(12.0)
	var me := player()
	var foes := team_units(BaseCharacter.Team.RED).filter(func(c: BaseCharacter) -> bool: return not c.health_component.is_dead)
	if not me.health_component.is_dead and not foes.is_empty():
		var victim: BaseCharacter = foes[0]
		victim.global_position = me.global_position + Vector3(12.0, 0.0, 0.0)
		victim.health_component.take_damage(10000.0, true, me, victim.global_position + Vector3.UP * 1.6)
	await sim_seconds(8.0)
	var rec: ReplayRecording = (main_node.get_node("ReplayRecorder") as ReplayRecorder).recording
	var out := str(arg("out", ""))
	var kinds := {}
	for e: Array in rec.events:
		kinds[int(e[1])] = int(kinds.get(int(e[1]), 0)) + 1
	check("base replay saved to %s: %d samples, events by kind %s" % [out, rec.times.size(), str(kinds)], out != "" and rec.save(out) == OK)
	await unboot()
