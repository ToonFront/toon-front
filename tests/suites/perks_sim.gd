extends "res://tests/lib/test_case.gd"
# One whole bot match (5 v 5, the player's seat a fifth blue bot) for the perk checks of GAME_DESIGN 6, read by
# tools/perks_gate.py. Not in the regular suite: tools/perks_gate.sh plays many of these through the slot gate.
#   -- seed=N arm=natural|blue|red|off lean=1 max_minutes=20 map=cove|lighthouse|... (default: the registry's active map)
#   natural  both crews level by their XP (the game as shipped)
#   blue/red that crew is forced one level ahead of the other (TeamLevels.lead_override): the causal perk gate
#   off      no team levels at all (the game before M6)
#   lean=1   the parts nobody watches stop (models, clips, weapon effects, HUD, replays), as on the match server
# Prints one line "PERKMATCH {json}" with the result, the level clock and the gap times.

var kills := [0, 0]

func run() -> void:
	timeout_sec = 1500.0
	var rng_seed: int = arg("seed", 1)
	var arm: String = arg("arm", "natural")
	var lean: int = arg("lean", 1)
	var max_minutes: float = arg("max_minutes", 20.0)
	var levels_on := arm != "off"
	var tl_script: Script = load("res://scripts/perks/team_levels.gd") if ResourceLoader.exists("res://scripts/perks/team_levels.gd") else null
	if tl_script:
		tl_script.set("mode_override", "on" if levels_on else "off")
		tl_script.set("lead_override", arm if arm in ["blue", "red"] else "")
	var map_id := StringName(str(arg("map", "")))
	if map_id != &"":
		MapRegistry.select(map_id) # lane perkpick: the fairness batch plays cove and lighthouse (the map before the boot)
	await boot(rng_seed)
	await replace_player_with_bot()
	if lean == 1:
		_lean()
	for u in characters():
		u.health_component.died.connect(func(killer):
			if killer is BaseCharacter and (killer as BaseCharacter).team != u.team:
				kills[(killer as BaseCharacter).team] += 1)
	var levels: Node = main_node.get_node_or_null("TeamLevels")
	var max_frames := int(max_minutes * 3600.0)
	var frame := 0
	var wall0 := Time.get_ticks_msec()
	while not gm.is_game_over and frame < max_frames:
		await physics_frame
		frame += 1
	var t_end: float = gm.match_time
	var winner := -1
	if gm.is_game_over:
		winner = 1 if gm.blue_tickets > 0 else 0
	var result := {"seed": rng_seed, "arm": arm, "lean": lean, "winner": winner, "duration": snappedf(t_end, 0.01),
		"tickets": [gm.blue_tickets, gm.red_tickets], "kills": kills,
		"wall": snappedf((Time.get_ticks_msec() - wall0) / 1000.0, 0.1), "levels_on": levels != null, "map": String(MapRegistry.active().id)}
	if levels:
		result["level_times"] = levels.level_times
		result["gap_seconds"] = levels.gap_seconds
		result["xp"] = [snappedf(levels.total_xp(0), 0.1), snappedf(levels.total_xp(1), 0.1)]
		# lane perkpick: each unit's own picks: [team, role at the end, its choices by tier ("role" or a card id), the cards it holds]
		var unit_perks: Script = load("res://scripts/perks/unit_perks.gd") if ResourceLoader.exists("res://scripts/perks/unit_perks.gd") else null
		if unit_perks:
			result["units"] = characters().map(func(u: BaseCharacter) -> Array:
				var role := Roles.of(u)
				var by_tier: Dictionary = unit_perks.choices(u)
				return [u.team, String(role.id) if role else "", [String(by_tier.get(2, "")), String(by_tier.get(3, ""))],
					unit_perks.cards(u).map(func(p) -> String: return String(p.id))])
	print("PERKMATCH " + JSON.stringify(result))
	metric("duration_s", t_end)
	metric("winner_blue", 1.0 if winner == 1 else 0.0)
	check("the match ends by tickets, not by the %d-minute timeout" % int(max_minutes), winner >= 0, "%.0f s played" % t_end)
	check("team levels run in this arm (%s)" % arm, (levels != null) == levels_on, "TeamLevels %s" % ("present" if levels else "missing"))
	if tl_script:
		tl_script.set("mode_override", "")
		tl_script.set("lead_override", "")

# NetServer._lean's list, kept here so a sim does not depend on the server: nothing the rules read
func _lean() -> void:
	for node_name in ["Killcam", "MatchReplay", "ReplayRecorder"]:
		var viewer := main_node.get_node_or_null(node_name)
		if viewer:
			viewer.queue_free()
	for unit: BaseCharacter in characters():
		if unit.visual:
			unit.visual.process_mode = Node.PROCESS_MODE_DISABLED
			unit.visual.silent = true
		for weapon in unit.weapons:
			for child in weapon.get_children():
				if child is WeaponFX:
					child.process_mode = Node.PROCESS_MODE_DISABLED
					child.enabled = false
	for path in ["HUD", "CombatFX", "TouchControls", "FeelLayer"]:
		var node := main_node.get_node_or_null(path)
		if node:
			node.process_mode = Node.PROCESS_MODE_DISABLED
	for node in main_node.find_children("*", "Node3D", true, false):
		if node is Wildlife:
			node.process_mode = Node.PROCESS_MODE_DISABLED
