extends "res://tests/lib/test_case.gd"
# Combat numbers measured in the real engine: time-to-kill per weapon and range (the post-MVP roadmap wants
# 1.8 - 2.4 s at medium range), hit rate by distance, and whether a mirrored 1 v 1 is a fair fight.

const TRIALS := 60
## The aim and the duelling bots use a frozen copy of the Normal sheet of 2026-11-22, not a live tier: these numbers
## measure the weapons, and move only when the weapons change (a tier tuned for the bot contract leaves them be)
const REFERENCE: BotDifficulty = preload("res://data/bots/reference_duel.tres")
# 300 duels, not 100: a fair coin lands outside 40-60 % about once in 28 runs of 100, and once in 2000 runs of 300
const DUELS := 300
## A duel's cap, frames (10 s): with the old 30 s cap no decided duel took over 10 s (0 of 111 on bebc76e, w2 P6)
const DUEL_FRAMES := 600

func lone_pair(dist: float) -> Array:
	var shooter := lone_character(BaseCharacter.Team.BLUE, Vector3(0, 0, 0))
	var victim := lone_character(BaseCharacter.Team.RED, Vector3(dist, 0, 0))
	# The victim faces the shooter, as in a fight. (It used to stand side-on by accident of its default yaw, which
	# hardly mattered for the squat robot but halves the target a human-shaped skin offers.)
	victim.rotation.y = yaw_towards(victim.global_position, shooter.global_position)
	return [shooter, victim]

# One victim, one weapon, trigger held until the victim dies. `sheet` = the bot difficulty that aims (its head-aim
# chance and aim error, drawn by BotBrain.sample_aim_point exactly as a bot in a match draws them); null = perfect aim
# at the centre of mass. Returns [seconds, hits, shots] (seconds = -1 if no kill).
func kill_run(shooter: BaseCharacter, victim: BaseCharacter, weapon: WeaponBase, sheet: BotDifficulty, held: bool = true) -> Array:
	victim.health_component.reset()
	weapon.reset_state()
	var hits := 0
	var shots := 0
	var origin := shooter.global_position + Vector3(0, BotBrain.MUZZLE_HEIGHT, 0)
	for f in 900:
		weapon.process_weapon(TICK, held)
		if weapon.can_fire():
			var aim := BotBrain.sample_aim_point(victim, sheet) if sheet else victim.global_position + Vector3(0, victim.aim_height, 0)
			var hp0: float = victim.health_component.current_hp
			weapon.fire(origin, (aim - origin).normalized(), false, shooter)
			shots += 1
			if victim.health_component.current_hp < hp0:
				hits += 1
			if victim.health_component.is_dead:
				return [f / 60.0, hits, shots]
	return [-1.0, hits, shots]

func run() -> void:
	timeout_sec = 600.0 # a hang guard, not a speed bar: 300 live duels take ~375 s under load (w2 P6), the 240 s default cut them
	base_bodies() # D20: this suite measures the base body (100 HP, 6.5 m/s, the SMG)
	seed(77)
	var pair := lone_pair(10.0)
	var shooter: BaseCharacter = pair[0]
	var victim: BaseCharacter = pair[1]
	await frames(3)
	var smg: WeaponBase = shooter.weapons[0]
	var pistol: WeaponBase = shooter.weapons[1]
	(smg.get_node("FX") as WeaponFX).enabled = false # thousands of simulated shots: no effects
	(pistol.get_node("FX") as WeaponFX).enabled = false

	# ---------- ideal numbers from the stat sheet ----------
	var smg_ideal := (ceilf(100.0 / smg.stats.damage_torso) - 1.0) / smg.stats.fire_rate
	var pistol_ideal := (ceilf(100.0 / pistol.stats.damage_torso) - 1.0) / pistol.stats.fire_rate
	metric("smg_ideal_ttk_torso_s", smg_ideal)
	metric("pistol_ideal_ttk_torso_s", pistol_ideal)
	metric("smg_dps_torso", smg.stats.damage_torso * smg.stats.fire_rate)
	metric("pistol_dps_torso", pistol.stats.damage_torso * pistol.stats.fire_rate)
	check("SMG (D20 pass) needs 10 torso hits (100 hp / 11), 9 intervals: 1.0 s at 9 rounds/s", is_equal_approx(smg_ideal, 1.0), "%.2f s" % smg_ideal)
	check("Pistol needs %d torso hits (100 hp / %.0f) and" % [int(ceilf(100.0 / pistol.stats.damage_torso)), pistol.stats.damage_torso] + " out-damages the SMG per shot but not per second", pistol_ideal > 1.0 and pistol.stats.damage_torso * pistol.stats.fire_rate < smg.stats.damage_torso * smg.stats.fire_rate, "%.2f s, dps %.0f vs %.0f" % [pistol_ideal, pistol.stats.damage_torso * pistol.stats.fire_rate, smg.stats.damage_torso * smg.stats.fire_rate])

	# ---------- measured: SMG, perfect aim vs bot aim, by distance ----------
	var ttk_bot := {}
	for d in [5.0, 10.0, 15.0, 20.0, 25.0]:
		victim.global_position = Vector3(d, 0, 0)
		await frames(2)
		for sheet in [null, REFERENCE]:
			var times: Array = []
			var hit_total := 0
			var shot_total := 0
			var kills := 0
			for i in TRIALS:
				var r: Array = await kill_run(shooter, victim, smg, sheet)
				hit_total += r[1]
				shot_total += r[2]
				if r[0] >= 0.0:
					times.append(r[0])
					kills += 1
			times.sort()
			var tag := "%s_%dm" % ["perfect" if sheet == null else "bot", int(d)]
			metric("smg_ttk_median_" + tag, percentile(times, 0.5))
			metric("smg_hit_rate_" + tag, hit_total / maxf(1.0, shot_total))
			metric("smg_kill_share_" + tag, kills / float(TRIALS))
			if sheet != null:
				ttk_bot[d] = percentile(times, 0.5)
	check("at 5 m an SMG spray kills in under 1.5 s even with bot-quality aim", ttk_bot[5.0] < 1.5, "%.2f s" % ttk_bot[5.0])
	check("TTK grows with distance (spread costs hits): 25 m is slower than 5 m", ttk_bot[25.0] > ttk_bot[5.0], "%.2f s vs %.2f s" % [ttk_bot[25.0], ttk_bot[5.0]])
	between("medium-range (15 m) SMG TTK with bot aim is within 0.8 - 3.5 s (roadmap: < 1.0 s feels like Counter-Strike, > 3.5 s like a bullet sponge)", ttk_bot[15.0], 0.8, 3.5, " s")

	# ---------- pistol ----------
	victim.global_position = Vector3(10, 0, 0)
	await frames(2)
	var ptimes: Array = []
	for i in TRIALS:
		# semi-auto: one press per shot, as fast as the cooldown allows
		var r: Array = await kill_run(shooter, victim, pistol, REFERENCE, false)
		if r[0] >= 0.0:
			ptimes.append(r[0])
	ptimes.sort()
	metric("pistol_ttk_median_bot_10m", percentile(ptimes, 0.5))
	check("the pistol kills at 10 m in a believable time (0.8 - 3 s)", ptimes.size() > TRIALS * 0.8 and percentile(ptimes, 0.5) > 0.8 and percentile(ptimes, 0.5) < 3.0, "%.2f s, %d/%d kills" % [percentile(ptimes, 0.5), ptimes.size(), TRIALS])

	# ---------- full-magazine headroom ----------
	victim.global_position = Vector3(25, 0, 0)
	await frames(2)
	var empties := 0
	for i in TRIALS:
		var r: Array = await kill_run(shooter, victim, smg, REFERENCE)
		if r[0] < 0.0 or r[2] > smg.stats.magazine_size:
			empties += 1
	metric("smg_runs_needing_a_reload_25m", empties / float(TRIALS))

	shooter.queue_free()
	victim.queue_free()
	await frames(2)

	# ---------- mirrored 1 v 1 between two real bots: is the fight fair? ----------
	await boot(88)
	if gm.arc:
		gm.arc.time_cap_seconds = 0.0 # the arc's 900 s cap ended the match at duel ~140: the rest were void (w2 bisect)
	await freeze_ai()
	for f in flags():
		f.set_process(false)
	var blue: BaseCharacter = team_units(BaseCharacter.Team.BLUE)[1]
	var red: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	for c in characters():
		if c != blue and c != red:
			place(c, Vector3(-55 + randf() * 10, 0, 30))
	var bb := brain_of(blue)
	var rb := brain_of(red)
	bb.difficulty = REFERENCE
	rb.difficulty = REFERENCE
	var blue_wins := 0
	var decided := 0
	var duel_times: Array = []
	for i in DUELS:
		blue.health_component.reset()
		red.health_component.reset()
		blue.reset_for_respawn()
		red.reset_for_respawn()
		blue.collision_layer = 2
		red.collision_layer = 4
		place(blue, Vector3(-7.5, 0, -25), -90.0)
		place(red, Vector3(7.5, 0, -25), 90.0)
		await frames(3)
		bb.reset()
		rb.reset()
		bb.set_physics_process(true)
		rb.set_physics_process(true)
		var t := 0
		while not (blue.health_component.is_dead or red.health_component.is_dead) and t < DUEL_FRAMES:
			await physics_frame
			t += 1
		bb.set_physics_process(false)
		rb.set_physics_process(false)
		if blue.health_component.is_dead != red.health_component.is_dead:
			decided += 1
			duel_times.append(t / 60.0)
			if red.health_component.is_dead:
				blue_wins += 1
		await frames(2)
	duel_times.sort()
	metric("duel_bot_vs_bot_15m_median_s", percentile(duel_times, 0.5))
	metric("duel_blue_win_share", blue_wins / maxf(1.0, decided))
	between("a mirrored bot-vs-bot duel at 15 m is settled in under 6 s (median)", percentile(duel_times, 0.5), 0.5, 6.0, " s")
	metric("duel_decided", decided)
	# w2 bisect (2026-11-26): the arc's 900 s cap ended the match at duel ~140 and the rest waited out 1800 void frames
	# each, so "300 duels" were 111. A cap must never void most duels silently: 200 of 300 is the floor.
	check("most duels are decided (a cap never voids them silently): >= 200 of %d" % DUELS, decided >= 200, "%d decided" % decided)
	between("and it is a fair fight: blue (which acts first each frame) wins 40 - 60 %% of %d duels" % DUELS, blue_wins / maxf(1.0, decided), 0.4, 0.6)
