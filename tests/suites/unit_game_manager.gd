extends "res://tests/lib/test_case.gd"
# GameManager: spawning, tickets, conquest bleed, respawn, game over (PRD section 4).

func set_flags(a: int, b: int, c: int) -> void:
	var f := flags()
	f[0].current_owner = a
	f[1].current_owner = b
	f[2].current_owner = c

# Tickets lost by `team_is_red` over `secs` of game time
func bleed_over(secs: float) -> Array:
	var b0: int = gm.blue_tickets
	var r0: int = gm.red_tickets
	gm.blue_bleed_timer = 0.0
	gm.red_bleed_timer = 0.0
	await sim_seconds(secs)
	return [b0 - gm.blue_tickets, r0 - gm.red_tickets]

func run() -> void:
	base_bodies() # D20: this suite measures the base body (100 HP, 6.5 m/s, the SMG)
	await boot(5)
	var B := CapturePoint.OwnerTeam.BLUE
	var R := CapturePoint.OwnerTeam.RED
	var N := CapturePoint.OwnerTeam.NEUTRAL

	# --- spawning ---
	var units := characters()
	var blues := team_units(BaseCharacter.Team.BLUE)
	var reds := team_units(BaseCharacter.Team.RED)
	check("10 units: 1 player + 4 blue bots vs 5 red bots", units.size() == 10 and blues.size() == 5 and reds.size() == 5 and player() != null)
	check("only the player is a Player; the 9 others carry a BotBrain", units.filter(func(c): return c is Player).size() == 1 and units.filter(func(c): return brain_of(c) != null).size() == 9)
	check("blue squad is named Dawson, Miller, Hayes, Brooks; red Richter..Graves",
		["Dawson", "Miller", "Hayes", "Brooks"].all(func(n): return blues.any(func(c): return c.character_name == n)) and ["Richter", "Vance", "Kane", "Brandt", "Graves"].all(func(n): return reds.any(func(c): return c.character_name == n)))
	check("blue spawns on the west shore, red on the east cliff", blues.all(func(c): return c.global_position.x < -40.0) and reds.all(func(c): return c.global_position.x > 40.0))
	var unmatched := []
	for b in blues:
		var mirror := Vector3(-b.global_position.x, b.global_position.y, b.global_position.z)
		if not reds.any(func(r): return r.global_position.distance_to(mirror) < 0.6):
			unmatched.append(b.character_name)
	check("the two squads start in mirrored formations (nobody is a step nearer the middle flag)", unmatched.is_empty(), str(unmatched))
	check("every spawn is on solid ground, not floating or buried", units.all(func(c): return c.global_position.y > -0.5 and c.global_position.y < 4.5))
	check("each spawn costs a ticket: 165 - 5 = 160 each", gm.blue_tickets == 160 and gm.red_tickets == 160, "%d / %d" % [gm.blue_tickets, gm.red_tickets])
	# Measured on a unit the moment it is spawned: three frames into the match the bots have begun to turn toward
	# their flags (their goals are spots in the zones and side lanes now, a sharper first turn than the old pole).
	check("the player faces east at the start", (-player().global_transform.basis.z).dot(Vector3.RIGHT) > 0.99)
	var tickets_then := [gm.blue_tickets, gm.red_tickets]
	gm.spawn_bot(BaseCharacter.Team.BLUE, "ProbeBlue", Vector3(-50, 1, 8))
	gm.spawn_bot(BaseCharacter.Team.RED, "ProbeRed", Vector3(50, 1, 8))
	var probes: Array = characters().slice(-2)
	check("a unit is spawned facing the enemy: blue east, red west", (-probes[0].global_transform.basis.z).dot(Vector3.RIGHT) > 0.99 and (-probes[1].global_transform.basis.z).dot(Vector3.LEFT) > 0.99)
	for probe in probes:
		probe.remove_from_group("characters")
		probe.queue_free()
	gm.blue_tickets = tickets_then[0]
	gm.red_tickets = tickets_then[1]
	await frames(2)
	check("units start with full hp and a loaded SMG", units.all(func(c): return c.health_component.current_hp == 100.0 and c.current_weapon is PeashooterSMG and c.current_weapon.current_ammo == 30))
	check("spawn yaw helper: blue -90 deg, red +90 deg", is_equal_approx(gm.get_spawn_yaw(BaseCharacter.Team.BLUE), -PI / 2.0) and is_equal_approx(gm.get_spawn_yaw(BaseCharacter.Team.RED), PI / 2.0))

	await freeze_ai()
	for f in flags():
		f.set_process(false)
	gm.blue_tickets = 150
	gm.red_tickets = 150

	# --- conquest bleed (PRD 4.2) ---
	set_flags(N, N, N)
	var r := await bleed_over(12.0)
	check("0 flags held: nobody bleeds", r == [0, 0], str(r))
	set_flags(B, N, N)
	r = await bleed_over(12.0)
	check("1 flag held: nobody bleeds (<= 1 flag)", r == [0, 0], str(r))
	set_flags(B, B, N)
	r = await bleed_over(10.2)
	check("blue holds 2: red loses 1 ticket / 5 s, blue loses none", r == [0, 2], str(r))
	set_flags(B, B, B)
	r = await bleed_over(6.1)
	check("blue holds 3: red loses 1 ticket / 2 s (domination)", r == [0, 3], str(r))
	set_flags(R, R, N)
	r = await bleed_over(10.2)
	check("red holds 2: blue loses 1 ticket / 5 s", r == [2, 0], str(r))
	set_flags(R, R, R)
	r = await bleed_over(6.1)
	check("red holds 3: blue loses 1 ticket / 2 s", r == [3, 0], str(r))
	set_flags(B, R, N)
	r = await bleed_over(12.0)
	check("a split map (1 flag each) bleeds nobody", r == [0, 0], str(r))
	set_flags(B, B, R)
	r = await bleed_over(10.2)
	check("2 v 1: only the minority bleeds", r == [0, 2], str(r))
	set_flags(B, B, N)
	gm.red_bleed_timer = 4.0
	await frames(1)
	set_flags(B, N, N)
	await frames(1)
	check("dropping below 2 flags resets the bleed timer", gm.red_bleed_timer == 0.0, "%.2f" % gm.red_bleed_timer)
	set_flags(N, N, N)

	# --- tickets signal ---
	gm.blue_tickets = 150
	gm.red_tickets = 150
	var seen := []
	gm.tickets_updated.connect(func(bt, rt): seen.append([bt, rt]))
	gm.deduct_spawn_ticket(BaseCharacter.Team.RED)
	check("every ticket change is announced to the HUD", seen.size() == 1 and seen.back() == [150, 149], str(seen))
	check("HUD ticket labels follow the manager", main_node.get_node("HUD").red_ticket_label.text == "149" and main_node.get_node("HUD").blue_ticket_label.text == "150")

	# --- respawn ---
	var victim: BaseCharacter = blues[2]
	var tickets_before: int = gm.blue_tickets
	victim.apply_burn_debuff(reds[0])
	victim.use_bandage()
	victim.health_component.take_damage(1000.0, false, reds[0])
	check("a kill drops the unit out of the fight at once", victim.health_component.is_dead and victim.collision_layer == 0)
	await sim_seconds(gm.respawn_time_left(victim) - 0.2) # its 5 s wave (SpawnWaves)
	check("no respawn before the delay is over", victim.health_component.is_dead and gm.blue_tickets == tickets_before)
	await sim_seconds(0.5)
	check("respawn once the delay is over: alive, full hp, physics back on, collision layer restored",
		not victim.health_component.is_dead and victim.health_component.current_hp == 100.0 and victim.is_physics_processing() and victim.collision_layer == 2)
	check("respawn costs exactly 1 ticket", gm.blue_tickets == tickets_before - 1, "%d -> %d" % [tickets_before, gm.blue_tickets])
	check("respawn at the home base (no friendly flag): west shore, standing still, facing east",
		victim.global_position.x < -40.0 and victim.velocity == Vector3.ZERO and (-victim.global_transform.basis.z).dot(Vector3.RIGHT) > 0.99, str(victim.global_position))
	check("a respawned unit carries no burn or bandage from its past life",
		victim.burn_ticks_remaining == 0 and victim.bandage_ticks_remaining == 0, "burn %d, bandage %d" % [victim.burn_ticks_remaining, victim.bandage_ticks_remaining])

	# respawn near a friendly flag
	set_flags(B, N, N)
	var flag_pos: Vector3 = flags()[0].global_position
	var pts: Array[float] = []
	for i in 40:
		pts.append(gm.get_team_spawn_position(BaseCharacter.Team.BLUE).distance_to(flag_pos))
	check("with a blue flag held, blue respawns within 4 m x 4 m of it", pts.all(func(d): return d < 6.0), "max %.1f m" % pts.max())
	var red_pts: Array[float] = []
	for i in 40:
		red_pts.append(gm.get_team_spawn_position(BaseCharacter.Team.RED).x)
	check("red with no flag still spawns at its own base (east)", red_pts.all(func(x): return x > 44.0))
	set_flags(N, N, N)

	# --- game over ---
	var ended := []
	gm.match_ended.connect(func(w): ended.append(w))
	gm.red_tickets = 0
	await frames(2)
	check("red at 0 tickets: blue wins, match_ended fires once", gm.is_game_over and ended == [true], str(ended))
	var b_after: int = gm.blue_tickets
	set_flags(R, R, R)
	await sim_seconds(5.0)
	check("after game over nothing bleeds and the signal is not repeated", gm.blue_tickets == b_after and ended.size() == 1)
	var dead: BaseCharacter = reds[0]
	dead.health_component.take_damage(1000.0, false, blues[0])
	var r_before: int = gm.red_tickets
	await sim_seconds(gm.respawn_time_left(dead) + 1.0)
	check("no respawn once the match is over", dead.health_component.is_dead and gm.red_tickets == r_before)

	await unboot()
	await boot(6)
	await freeze_ai()
	var ended2 := []
	gm.match_ended.connect(func(w): ended2.append(w))
	gm.blue_tickets = 0
	await frames(2)
	# lane fuse, rulings R1/R4: the signal is sim and comes at once; only the screen's title waits for the reveal
	var ended_at_once := ended2.duplicate()
	await to_reveal_of_finale()
	check("blue at 0 tickets: red wins (match_ended false)", ended_at_once == [false] and ended2 == [false] and main_node.get_node("GameOverScreen").get_node("Panel/VBoxContainer/TitleLabel").text == "DEFEAT")
	await unboot()
	await boot(8)
	await freeze_ai()
	var ended3 := []
	gm.match_ended.connect(func(w): ended3.append(w))
	gm.blue_tickets = 0
	gm.red_tickets = 0
	await frames(2)
	check("both at 0 in the same frame resolves to one result", ended3.size() == 1, str(ended3))
	await unboot()
	await boot(9)
	await freeze_ai()
	gm.red_tickets = 1
	gm.deduct_spawn_ticket(BaseCharacter.Team.RED)
	gm.deduct_spawn_ticket(BaseCharacter.Team.RED)
	check("tickets never go negative", gm.red_tickets == 0, str(gm.red_tickets))
