extends "res://tests/lib/test_case.gd"
# BotBrain (PRD section 6): targeting, line of sight, combat behaviour, burst fire, retreat, flag choice, navigation.

const S := BotBrain.State

# Parks every unit in a far corner and stops its brain, so a test can wake exactly the ones it needs
func park_all(corner: Vector3 = Vector3(55, 0, 30)) -> void:
	var i := 0
	for c in characters():
		c.set_physics_process(false)
		var brain := brain_of(c)
		if brain:
			brain.set_physics_process(false)
		place(c, corner + Vector3(0, 0, -i * 1.5))
		i += 1
	for f in flags():
		f.set_process(false)
	await frames(3)

func wake(c: BaseCharacter) -> BotBrain:
	var brain := brain_of(c)
	brain.reset()
	brain.set_physics_process(true)
	return brain

# Units killed earlier in the suite come back at their base when their respawn clock runs out, wherever a later check
# has parked them, and a walker that sees one stops to fight. Wait the clocks out, then park everybody again.
func settle_respawns(corner: Vector3 = Vector3(55, 0, 30)) -> void:
	var longest := 0.0 # each down unit's own wave (SpawnWaves)
	for c in characters():
		longest = maxf(longest, gm.respawn_time_left(c))
	await sim_seconds(longest + 0.5)
	var i := 0
	for c in characters():
		var brain := brain_of(c)
		if brain:
			brain.set_physics_process(false)
		if c.health_component.is_dead:
			c.health_component.reset()
			c.reset_for_respawn()
		c.collision_layer = BaseCharacter.TEAM_LAYER[c.team]
		place(c, corner + Vector3(0, 0, -i * 1.5))
		i += 1
	await frames(3)

func make_invulnerable(c: BaseCharacter) -> void:
	c.health_component.max_hp = 1.0e6
	c.health_component.current_hp = 1.0e6

func run() -> void:
	base_bodies() # D20: this suite measures the base body and the sheet's fight range (roles.gd part range: the roles')
	await boot(21)
	var blues: Array = team_units(BaseCharacter.Team.BLUE).filter(func(c): return not c is Player)
	var reds: Array = team_units(BaseCharacter.Team.RED)
	await park_all()
	var bot: BaseCharacter = blues[0]
	var foe: BaseCharacter = reds[0]
	var mate: BaseCharacter = blues[1]

	# ---------- turn order ----------
	var prios: Array = characters().filter(func(c): return brain_of(c) != null).map(func(c): return brain_of(c).process_physics_priority)
	var distinct := {}
	for pr in prios:
		distinct[pr] = true
	check("bots act in a random order inside a frame (no team always shoots first)", distinct.size() >= 5 and prios.max() - prios.min() >= 20, "%d distinct priorities of %d bots, spread %d" % [distinct.size(), prios.size(), prios.max() - prios.min()])
	var before_prio: int = brain_of(blues[0]).process_physics_priority
	var changed := false
	for k in 8:
		brain_of(blues[0]).reset()
		changed = changed or brain_of(blues[0]).process_physics_priority != before_prio
	check("and a respawn re-rolls the turn order", changed)

	# ---------- senses: view cone, hearing, being shot ----------
	# Bots used to see through the back of their heads (any enemy inside 25 m, on any side). They now see in a cone,
	# hear what is close, and know who is shooting them. (Yaw -90 faces east, +90 west.)
	var brain := wake(bot)
	brain.set_physics_process(false)
	var sheet: BotDifficulty = brain.difficulty
	check("a spawned bot carries the Normal sheet with the PRD 6 numbers: 25 m range, 0.35 m aim noise, 3-5 round bursts, 0.3 s pause",
		sheet.display_name == "Normal" and sheet.engagement_range == 25.0 and sheet.aim_error_radius == 0.35 and sheet.burst_rounds == Vector2i(3, 5) and sheet.burst_pause == 0.3)
	make_invulnerable(foe)
	place(bot, Vector3(-10, 0, -25), -90.0)
	place(foe, Vector3(10, 0, -25))
	await frames(2)
	check("an enemy 20 m ahead in the open is noticed", brain.pick_target() == foe)
	place(bot, Vector3(-10, 0, -25), 90.0)
	await frames(2)
	check("the same enemy 20 m behind the bot's back is not noticed (view cone %d deg)" % int(sheet.view_cone_deg), brain.pick_target() == null)
	place(bot, Vector3(-10, 0, -25), 0.0)
	await frames(2)
	check("nor is one square to its side (90 deg off a %d deg cone)" % int(sheet.view_cone_deg), brain.pick_target() == null)
	place(foe, Vector3(-10 + sheet.awareness_radius - 1.0, 0, -25))
	place(bot, Vector3(-10, 0, -25), 90.0)
	await frames(2)
	check("an enemy %.0f m behind it is heard (awareness radius %.0f m)" % [sheet.awareness_radius - 1.0, sheet.awareness_radius], brain.pick_target() == foe)
	place(foe, Vector3(10, 0, -25))
	await frames(2)
	bot.health_component.take_damage(1.0, false, foe)
	check("an enemy that shoots it in the back is known at once", brain.pick_target() == foe)
	bot.health_component.reset()
	brain.reset()

	# ---------- targeting: range and line of sight ----------
	place(bot, Vector3(-10, 0, -25), -90.0)
	place(foe, Vector3(38, 0, -25))
	await frames(2)
	check("an enemy 48 m away is ignored", brain.pick_target() == null)
	place(foe, Vector3(-10 + 24.5, 0, -25))
	await frames(2)
	check("24.5 m is inside the range", brain.pick_target() == foe)
	place(foe, Vector3(-10 + 25.6, 0, -25))
	await frames(2)
	check("25.6 m is outside the range", brain.pick_target() == null)

	# the live brain: sees, waits its reaction time, then fires
	place(foe, Vector3(10, 0, -25))
	var first_shot := [-1]
	var count_first := func(_b): first_shot[0] = Engine.get_physics_frames() if first_shot[0] < 0 else first_shot[0]
	bot.current_weapon.shot_fired.connect(count_first)
	brain.set_physics_process(true)
	var seen_frame := Engine.get_physics_frames()
	await frames(8)
	check("an enemy 20 m away in the open is engaged", brain.current_state == S.COMBAT and brain.current_target == foe, "state %d" % brain.current_state)
	await frames(40)
	bot.current_weapon.shot_fired.disconnect(count_first)
	var react: float = (first_shot[0] - seen_frame) / 60.0
	between("the first shot comes after the bot's reaction time, not on the frame it sees the enemy", react, sheet.reaction_time.x - 0.02, sheet.reaction_time.y + 0.06, " s")

	# the bastion's west wall (x = 19, z -17..1) blocks sight
	place(bot, Vector3(14, 0, -8))
	place(foe, Vector3(24, 0, -8))
	await frames(3)
	check("an enemy 10 m away behind the bastion wall is not seen (no line of sight)", brain.has_line_of_sight(foe) == false and brain.pick_target() == null)
	place(foe, Vector3(24, 0, -25))
	place(bot, Vector3(14, 0, -25), -90.0)
	brain.set_physics_process(false)
	await frames(3)
	check("outside the wall the same distance is seen", brain.has_line_of_sight(foe) == true)

	# ignores: dead enemies and teammates
	var d2: BaseCharacter = reds[1]
	place(d2, Vector3(16, 0, -25))
	d2.health_component.take_damage(1000.0, false, null)
	place(mate, Vector3(15, 0, -22))
	await frames(2)
	check("targets the nearest LIVE ENEMY: ignores a corpse and a teammate that are closer", brain.pick_target() == foe)
	d2.health_component.reset()
	d2.collision_layer = 4
	place(d2, Vector3(55, 0, 20))
	place(mate, Vector3(55, 0, 25))
	brain.set_physics_process(true)
	await frames(2)

	# ---------- combat behaviour: facing, spacing, bursts, accuracy ----------
	brain.reset()
	place(bot, Vector3(-10, 0, -25), -90.0)
	place(foe, Vector3(8, 0, -25))
	await frames(2)
	var shots: Array = []
	var hits: Array = []
	var heads := [0]
	bot.current_weapon.shot_fired.connect(func(_b): shots.append(Engine.get_physics_frames()))
	foe.health_component.damage_taken.connect(func(a, h, who):
		if who == bot:
			hits.append(a)
			heads[0] += int(h))
	var dists: Array = []
	var yaw_err: Array = []
	var lateral := 0.0
	var last_z: float = bot.global_position.z
	# these 10 s judge the fight itself: the magazine runs dry in them, and whether the 75 % cover roll came up (and cover
	# was near where the strafing led) used to decide the facing and spacing checks (a shifted draw failed them). Cover
	# has its own checks below; here the bot reloads where it stands.
	brain.difficulty = sheet.duplicate()
	brain.difficulty.cover_use = 0.0
	for i in 600:
		await physics_frame
		dists.append(bot.global_position.distance_to(foe.global_position))
		if i > 60:
			var want := yaw_towards(bot.global_position, foe.global_position)
			yaw_err.append(absf(angle_difference(bot.rotation.y, want)))
		lateral += absf(bot.global_position.z - last_z)
		last_z = bot.global_position.z
	brain.difficulty = sheet
	check("combat: the bot turns to face its target", mean(yaw_err) < deg_to_rad(12.0), "mean error %.1f deg" % rad_to_deg(mean(yaw_err)))
	check("combat: the bot strafes (moves sideways while fighting)", lateral > 5.0, "%.1f m of sideways travel in 10 s" % lateral)
	var d_sorted := dists.duplicate()
	d_sorted.sort()
	metric("duel_distance_median_m", percentile(d_sorted, 0.5))
	between("combat: the bot holds a fighting distance of 8 to 16 m", percentile(d_sorted, 0.5), 8.0, 16.0, " m")
	check("combat: the bot never shoves into point-blank range (< 4 m)", d_sorted[0] > 4.0, "closest %.1f m" % d_sorted[0])
	var rate := hits.size() / maxf(1.0, shots.size())
	metric("bot_hit_rate_vs_idle_target", rate)
	metric("bot_headshot_share", heads[0] / maxf(1.0, hits.size()))
	between("bot accuracy vs a standing target at fighting range is neither a laser nor blind", rate, 0.15, 0.9)
	check("the bot actually fired", shots.size() > 40, "%d shots in 10 s" % shots.size())

	# burst structure: runs of 3-5 shots separated by a >= 0.3 s pause
	var bursts: Array = []
	var run_len := 1
	for i in range(1, shots.size()):
		var gap: int = shots[i] - shots[i - 1]
		if gap > 12 and gap < 60:
			bursts.append(run_len)
			run_len = 1
		elif gap >= 60:
			run_len = 1 # a reload split the burst, not a trigger-discipline pause
		else:
			run_len += 1
	var full := bursts.slice(1) # the first run may have started mid-burst
	var in_spec := full.filter(func(n): return n >= 3 and n <= 5).size()
	metric("burst_length_mean", mean(full))
	check("fire comes in bursts of 3-5 rounds with pauses (PRD 6)", full.size() >= 4 and in_spec >= full.size() - 1, "bursts %s" % str(full))
	var gaps: Array = []
	for i in range(1, shots.size()):
		var g: int = shots[i] - shots[i - 1]
		if g > 12 and g < 60:
			gaps.append(g / 60.0)
	check("pause between bursts is ~0.3 s (+ the 0.1 s cadence)", gaps.size() > 3 and mean(gaps) > 0.28 and mean(gaps) < 0.5, "mean %.2f s" % mean(gaps))

	# close-range: the bot backs off
	place(bot, Vector3(0, 0, -25), -90.0)
	place(foe, Vector3(3.5, 0, -25))
	await sim_seconds(2.5)
	check("starting at 3.5 m the bot backs away to open the range", bot.global_position.distance_to(foe.global_position) > 6.0, "%.1f m" % bot.global_position.distance_to(foe.global_position))

	# kills: bot vs a normal target
	foe.health_component.max_hp = 100.0
	foe.health_component.reset()
	place(bot, Vector3(-5, 0, -25), -90.0)
	place(foe, Vector3(8, 0, -25))
	brain.reset()
	var t_kill := 0
	while not foe.health_component.is_dead and t_kill < 1800:
		await physics_frame
		t_kill += 1
	metric("bot_kill_time_idle_target_13m_s", t_kill / 60.0)
	check("a bot kills a standing enemy at 13 m", foe.health_component.is_dead, "%.1f s" % (t_kill / 60.0))
	await frames(3)
	check("after the kill the bot drops its target and looks for a flag", brain.current_target == null and brain.current_state in [S.DECIDE_GOAL, S.NAVIGATE], "state %d" % brain.current_state)

	# ---------- retreat and bandage ----------
	# feature kits: the Field Bandage is the Cook's E. A bot of another role has no bandage: it does not run off to use one
	foe.health_component.reset()
	foe.collision_layer = 4
	place(foe, Vector3(55, 0, 20))
	var kit_st: RoleState = Roles.assign(bot, &"boarder")
	brain.reset()
	bot.bandage_cooldown_timer = 0.0
	bot.health_component.current_hp = 20.0
	place(bot, Vector3(-10, 0, -25), 90.0)
	await frames(3)
	check("a hurt bot without the bandage (a Boarder) does not retreat to bandage", brain.current_state != S.RETREAT_BANDAGE and bot.bandage_ticks_remaining == 0,
		"state %d, ticks %d" % [brain.current_state, bot.bandage_ticks_remaining])
	kit_st = Roles.assign(bot, &"cook")
	kit_st.gadget_cooldown = 0.0
	kit_st.tool_cooldown = 10.0 # lane deadeye: staged: the check is the bandage's heal; the Cook's own Stew pot, dropped at its feet as it ran, added one 3 hp tick (63 hp)
	brain.reset()
	bot.bandage_cooldown_timer = 0.0
	bot.health_component.current_hp = 20.0
	place(bot, Vector3(-10, 0, -25), 90.0)
	var g0 := kit_st.gadget_uses
	await frames(3)
	check("below 30% hp with the bandage ready: a Cook retreats and bandages through its E (the kit's 14 s cooldown spent)",
		brain.current_state == S.RETREAT_BANDAGE and bot.bandage_cooldown_timer > 13.0 and bot.bandage_ticks_remaining > 0 and kit_st.gadget_uses == g0 + 1 and kit_st.gadget_ready_in() > 13.0,
		"state %d, ticks %d, E uses %d -> %d, E cooldown %.1f s" % [brain.current_state, bot.bandage_ticks_remaining, g0, kit_st.gadget_uses, kit_st.gadget_ready_in()])
	var x0: float = bot.global_position.x
	await sim_seconds(2.0)
	check("the retreating bot runs toward its own base (west)", bot.global_position.x < x0 - 6.0, "%.1f m" % (x0 - bot.global_position.x))
	await sim_seconds(1.8)
	check("retreat ends when the heal is done, hp ~60", brain.current_state != S.RETREAT_BANDAGE and absf(bot.health_component.current_hp - 60.0) < 1.0, "state %d, %.1f hp" % [brain.current_state, bot.health_component.current_hp])
	bot.health_component.current_hp = 20.0
	await frames(3)
	check("with the bandage on cooldown a weak bot does not retreat again", brain.current_state != S.RETREAT_BANDAGE)
	bot.health_component.reset()

	# ---------- tactical reload ----------
	brain.reset()
	place(bot, Vector3(-30, 0, -28), 0.0)
	bot.current_weapon.current_ammo = 5
	bot.current_weapon.is_reloading = false
	await frames(4)
	check("out of combat with under half a magazine the bot reloads", bot.current_weapon.is_reloading or bot.current_weapon.current_ammo == 30)
	await sim_seconds(2.2)
	check("and finishes with a full magazine", bot.current_weapon.current_ammo == 30 and not bot.current_weapon.is_reloading)

	# ---------- dead bots are inert ----------
	var corpse: BaseCharacter = blues[2]
	var cbrain := wake(corpse)
	place(corpse, Vector3(-20, 0, -20))
	await frames(2)
	corpse.health_component.take_damage(1000.0, false, null)
	var cpos: Vector3 = corpse.global_position
	var ammo_c: int = corpse.current_weapon.current_ammo
	await sim_seconds(2.0)
	check("a dead bot neither moves nor shoots", corpse.global_position.distance_to(cpos) < 0.05 and corpse.current_weapon.current_ammo == ammo_c)
	cbrain.set_physics_process(false)

	# ---------- flag choice ----------
	for f in flags():
		f.current_owner = CapturePoint.OwnerTeam.BLUE
	flags()[2].current_owner = CapturePoint.OwnerTeam.NEUTRAL
	var picks := {}
	var pick_bot: BaseCharacter = blues[3]
	var pbrain := brain_of(pick_bot)
	place(pick_bot, Vector3(0, 0, 25))
	await frames(2)
	for i in 60:
		pbrain.flag_bias.clear()
		pbrain.current_state = S.DECIDE_GOAL
		pbrain.evaluate_and_pick_flag()
		picks[pbrain.target_flag.point_id] = picks.get(pbrain.target_flag.point_id, 0) + 1
	check("with two flags held and one neutral, bots go for the neutral one almost every time", picks.get("charlie", 0) >= 54, str(picks))
	for f in flags():
		f.current_owner = CapturePoint.OwnerTeam.NEUTRAL
	# 300 draws, not 60: from this spot the nearest flag wins a draw about 96 % of the time, so 60 draws all landed on it
	# about 8 % of the time on a correct build (a shifted random draw made it happen)
	var flag_set := {}
	for i in 300:
		pbrain.flag_bias.clear()
		pbrain.evaluate_and_pick_flag()
		flag_set[pbrain.target_flag.point_id] = true
	check("with every flag neutral the per-bot taste spreads choices over several flags", flag_set.size() >= 2, str(flag_set.keys()))
	flags()[1].current_owner = CapturePoint.OwnerTeam.RED
	pbrain.current_state = S.DECIDE_GOAL
	place(pick_bot, Vector3(-46, 0, 3))
	await frames(2)
	pbrain.difficulty = pbrain.difficulty.duplicate()
	pbrain.difficulty.flank_chance = 0.0
	pbrain.evaluate_and_pick_flag()
	# the goal used to be the pole itself; each bot now walks to its own spot inside the zone
	var spot_offset := Vector2(pbrain.nav_agent.target_position.x - pbrain.target_flag.global_position.x, pbrain.nav_agent.target_position.z - pbrain.target_flag.global_position.z).length()
	check("choosing a flag sets the NAVIGATE state and a navigation target inside that flag's zone, off the pole", pbrain.current_state == S.NAVIGATE and spot_offset < CapturePoint.CAPTURE_RADIUS - 2.0 and spot_offset > 1.0, "%.1f m from the pole" % spot_offset)
	var spots := {}
	for b in blues + reds:
		var bb2 := brain_of(b)
		bb2.flag_bias.clear()
		bb2.go_to_flag(flag("alpha"))
		spots[bb2.nav_agent.target_position.snapped(Vector3.ONE * 0.5)] = true
		bb2.current_state = S.DECIDE_GOAL
	check("nine bots sent to one flag get at least six different spots (the squad does not stack on the pole)", spots.size() >= 6, "%d spots" % spots.size())
	pbrain.difficulty.flank_chance = 1.0
	place(pick_bot, Vector3(-46, 0, 3))
	pbrain.go_to_flag(flag("charlie"), true)
	var lane: Vector3 = pbrain.nav_agent.target_position
	check("a flanking bot first heads for a side lane (z = +/-24), then for the flag", absf(absf(lane.z) - MapRegistry.active().flank_lane_z) < 2.5 and lane.x > -46.0 and lane.x < 28.0, str(lane))
	pbrain.go_to_flag(flag("charlie"), false)
	check("without leave to flank it goes straight for the zone", Vector2(pbrain.nav_agent.target_position.x - 28.0, pbrain.nav_agent.target_position.z + 8.0).length() < CapturePoint.CAPTURE_RADIUS)
	pbrain.current_state = S.DECIDE_GOAL
	for f in flags():
		f.current_owner = CapturePoint.OwnerTeam.NEUTRAL

	# ---------- navigation: every spawn reaches every flag ----------
	await settle_respawns()
	# A walk on foot, not an order: Red's scripted commander thinks every 2-4 s and sent the walker to another flag
	# (a Cook follows a mate, then takes charlie: feature roles' RoleOrders). Blue's never thinks here (the player leads).
	var squads := main_node.get_node_or_null("SquadCommand")
	if squads:
		squads.set_physics_process(false)
	for team in [BaseCharacter.Team.BLUE, BaseCharacter.Team.RED]:
		var walker: BaseCharacter = (blues[3] if team == BaseCharacter.Team.BLUE else reds[2])
		var home := Vector3(-46, 0.5, 3) if team == BaseCharacter.Team.BLUE else Vector3(46, 2.5, 0)
		var corner := Vector3(55, 0, 30) if team == BaseCharacter.Team.BLUE else Vector3(-55, 0, 30)
		for f in flags():
			for c in characters():
				if c != walker:
					place(c, corner)
			place(walker, home, 90.0 if team == BaseCharacter.Team.BLUE else -90.0)
			var wb := wake(walker)
			wb.order = null
			wb.go_to_flag(f)
			await frames(3)
			var secs := -1.0
			for i in 1800:
				await physics_frame
				var flat := Vector2(walker.global_position.x - f.global_position.x, walker.global_position.z - f.global_position.z).length()
				if flat < CapturePoint.CAPTURE_RADIUS - 1.0: # its spot in the zone (it used to walk to the pole: 5 m)
					secs = i / 60.0
					break
			var tag := "%s_to_%s" % ["blue" if team == BaseCharacter.Team.BLUE else "red", f.point_id]
			metric("walk_seconds_" + tag, secs)
			check("%s spawn reaches flag %s on foot inside 30 s" % ["blue" if team == BaseCharacter.Team.BLUE else "red", f.point_id], secs > 0.0 and secs < 30.0, "%.1f s" % secs)
			wb.set_physics_process(false)
	if squads:
		squads.set_physics_process(true)

	# ---------- regression: a capsule jammed against the bastion wall corner ----------
	# Found by sim_match: at this exact spot the physics engine reports a zero-length slide in every direction and a
	# bot froze for 205 s. The stuck watchdog (BotBrain.watch_for_stuck) must shift it free and get it moving again.
	var jam_bot: BaseCharacter = reds[3]
	for c in characters():
		if c != jam_bot:
			place(c, Vector3(-55, 0, 30))
	place(jam_bot, Vector3(19.9998, 0.000941, -17.00031), 0.0)
	await frames(3)
	var jb := wake(jam_bot)
	jb.go_to_flag(flag("alpha"))
	var jam_start := jam_bot.global_position
	await sim_seconds(4.0)
	check("a bot jammed on the wall corner is freed by the watchdog and walks on", jam_bot.global_position.distance_to(jam_start) > 8.0, "%.1f m in 4 s" % jam_bot.global_position.distance_to(jam_start))

	# ---------- cover: a dry magazine in a fight sends the bot behind something ----------
	await settle_respawns(Vector3(-55, 0, 30))
	var hider: BaseCharacter = blues[0]
	var threat: BaseCharacter = reds[0]
	threat.health_component.reset()
	make_invulnerable(threat)
	var hb := wake(hider)
	hb.difficulty = hb.difficulty.duplicate()
	hb.difficulty.cover_use = 1.0
	hider.health_component.reset()
	# north-west of the bastion: the enemy in the courtyard is in view round the end of the west wall
	place(threat, Vector3(26, 0, -12))
	place(hider, Vector3(14, 0, -22), rad_to_deg(yaw_towards(Vector3(14, 0, -22), Vector3(26, 0, -12))))
	await frames(10)
	check("setup: the bot sees and fights the enemy round the end of the bastion wall", hb.current_state == S.COMBAT and hb.has_line_of_sight(threat), "state %d" % hb.current_state)
	hider.current_weapon.current_ammo = 0
	var took_cover := false
	var hidden_frames := 0
	var reload_frames := 0
	for i in 150:
		await physics_frame
		took_cover = took_cover or hb.current_state == S.TAKE_COVER
		if hider.current_weapon.is_reloading:
			reload_frames += 1
			hidden_frames += int(not hb.has_line_of_sight(threat))
	check("with its magazine dry the bot runs for cover", took_cover, "state %d" % hb.current_state)
	check("and spends part of the reload out of the enemy's sight (behind the wall or the rock)", hidden_frames > 20, "%d of %d reload frames hidden" % [hidden_frames, reload_frames])
	check("it comes back reloaded (and may already be firing again)", not hider.current_weapon.is_reloading and hider.current_weapon.current_ammo >= 20 and hb.current_state != S.TAKE_COVER, "ammo %d, state %d" % [hider.current_weapon.current_ammo, hb.current_state])
	# in the open there is nothing to hide behind: it reloads where it stands and fights on
	hb.reset()
	place(threat, Vector3(13, 0, -27))
	place(hider, Vector3(0, 0, -27), -90.0)
	await frames(10)
	hider.current_weapon.current_ammo = 0
	var hid_in_open := false
	for i in 130:
		await physics_frame
		hid_in_open = hid_in_open or hb.current_state == S.TAKE_COVER
	check("on open ground (no cover inside %.0f m) the bot does not break off: it reloads in the fight" % hb.difficulty.cover_search_radius, not hid_in_open and hb.current_state == S.COMBAT, "state %d" % hb.current_state)
	hb.set_physics_process(false)
	place(threat, Vector3(-55, 0, 10))
	threat.health_component.max_hp = 100.0
	threat.health_component.reset()

	# ---------- a hurt bot retreats along a path, not into a wall ----------
	var runner: BaseCharacter = blues[1]
	var rb := wake(runner)
	place(runner, Vector3(24, 0, -8), 90.0) # inside the bastion courtyard: the straight line home goes through its west wall
	runner.bandage_cooldown_timer = 0.0
	runner.health_component.current_hp = 20.0
	var slow_frames := 0
	await frames(3)
	check("hurt inside the courtyard: it retreats", rb.current_state == S.RETREAT_BANDAGE)
	for i in 150:
		await physics_frame
		if i > 20 and rb.current_state == S.RETREAT_BANDAGE:
			slow_frames += int(Vector2(runner.velocity.x, runner.velocity.z).length() < 2.0)
	check("it leaves by a gate instead of running into the wall between it and its base", absf(runner.global_position.z + 8.0) > 6.0 and slow_frames < 15,
		"at %s after 2.5 s, %d slow frames" % [str(runner.global_position.snapped(Vector3.ONE * 0.1)), slow_frames])
	rb.set_physics_process(false)
	runner.health_component.reset()

	# ---------- holding a zone ----------
	var holder: BaseCharacter = blues[2]
	var hold_brain := wake(holder)
	var charlie := flag("charlie")
	charlie.set_process(true)
	charlie.current_owner = CapturePoint.OwnerTeam.NEUTRAL
	charlie.capture_progress = 0.0
	place(holder, Vector3(28, 0, -20), 180.0)
	await frames(2)
	hold_brain.go_to_flag(charlie)
	await sim_seconds(5.0)
	var flat_to_pole := Vector2(holder.global_position.x - 28.0, holder.global_position.z + 8.0).length()
	check("a bot that reaches a flag it must take stays in the zone and holds (it used to stand on the pole re-deciding every frame)",
		hold_brain.current_state == S.HOLD_ZONE and flat_to_pole < CapturePoint.CAPTURE_RADIUS and Vector2(holder.velocity.x, holder.velocity.z).length() < 0.5, "state %d, %.1f m from the pole" % [hold_brain.current_state, flat_to_pole])
	var spot: Vector3 = hold_brain.nav_agent.target_position
	var spot_from_pole := Vector2(spot.x - 28.0, spot.z + 8.0).length()
	check("its goal was its own spot in the zone (2 to 4 m from the pole), and it stands within arrival distance of it",
		spot_from_pole >= BotBrain.ZONE_SPOT_RADIUS.x - 0.3 and spot_from_pole <= BotBrain.ZONE_SPOT_RADIUS.y + 0.3 and Vector2(holder.global_position.x - spot.x, holder.global_position.z - spot.z).length() < 2.5,
		"spot %.1f m from the pole, bot %.1f m from its spot" % [spot_from_pole, Vector2(holder.global_position.x - spot.x, holder.global_position.z - spot.z).length()])
	var owned_at := -1
	var left_at := -1
	for i in 900:
		await physics_frame
		if owned_at < 0 and charlie.current_owner == CapturePoint.OwnerTeam.BLUE:
			owned_at = i
		if owned_at >= 0 and left_at < 0 and hold_brain.current_state != S.HOLD_ZONE:
			left_at = i
			break
	check("it holds until the flag is taken", owned_at > 0 and left_at >= owned_at, "owned at frame %d, left at %d" % [owned_at, left_at])
	near("then guards it for the sheet's hold_seconds before it moves on", (left_at - owned_at) / 60.0, hold_brain.difficulty.hold_seconds, 0.25, " s")
	hold_brain.set_physics_process(false)
	charlie.set_process(false)
	charlie.current_owner = CapturePoint.OwnerTeam.NEUTRAL
	charlie.capture_progress = 0.0

	# ---------- mates do not walk inside each other ----------
	var twin_a: BaseCharacter = blues[2]
	var twin_b: BaseCharacter = blues[3]
	var ta := wake(twin_a)
	var tb := wake(twin_b)
	place(twin_a, Vector3(-10, 0, 27), -90.0)
	place(twin_b, Vector3(-10, 0, 27), -90.0)
	ta._zone_angle = 1.0
	tb._zone_angle = 1.0
	await frames(2)
	ta.go_to_flag(charlie)
	tb.go_to_flag(charlie)
	await sim_seconds(2.0)
	var apart := twin_a.global_position.distance_to(twin_b.global_position)
	check("two mates that start on one spot with one goal drift apart as they run (soft separation)", apart > 0.6, "%.2f m apart after 2 s" % apart)
	ta.set_physics_process(false)
	tb.set_physics_process(false)

	# ---------- regression: a mate's push pins a bot against a wall ----------
	# Found by sim_match on Fog Harbour (seed 4): a bot cut a house corner and pressed into the wall, where only the
	# path's small sideways part (0.4) could move it; a mate standing at the wall ahead pushed back (soft separation,
	# 0.42) and the bot stood 4.5 s. Against a wall the push is left out: units do not collide, it is only spacing.
	var wall := StaticBody3D.new()
	var wall_shape := CollisionShape3D.new()
	var wall_box := BoxShape3D.new()
	wall_box.size = Vector3(1.0, 2.5, 7.5)
	wall_shape.shape = wall_box
	wall.add_child(wall_shape)
	root.add_child(wall)
	wall.global_position = Vector3(-8.0, 1.25, 25.75) # west face x = -8.5 (the navmesh does not know it: the path runs into it)
	var pinned: BaseCharacter = blues[2]
	var blocker: BaseCharacter = blues[3]
	place(blocker, Vector3(55.0, 0.0, -20.0))
	place(pinned, Vector3(-10.5, 0.0, 25.0), -90.0)
	await frames(3)
	var pb := wake(pinned)
	pb.target_flag = charlie
	pb._route = [pb._on_navmesh(Vector3(4.0, 0.0, 30.5))]
	pb.nav_agent.target_position = pb._route[0]
	pb.current_state = S.NAVIGATE
	await sim_seconds(1.0)
	pb.set_physics_process(false)
	await frames(2)
	var at_wall := pinned.is_on_wall()
	var alone_wish: Vector3 = Vector3.ZERO
	pb._follow_route(1.0, 1.0 / 60.0)
	alone_wish = pb._wish_velocity
	place(blocker, pinned.global_position + Vector3(0.0, 0.0, 0.4)) # a mate at the wall, the way the slide goes
	pb._follow_route(1.0, 1.0 / 60.0)
	var crowded_wish: Vector3 = pb._wish_velocity
	check("a bot pressed into a wall keeps its own way along it: a mate's spacing push is not added (it pinned bots in corners)",
		at_wall and crowded_wish.distance_to(alone_wish) < 0.01,
		"on wall %s, wish alone %s, with the mate 0.4 m ahead %s" % [str(at_wall), str(alone_wish), str(crowded_wish)])
	place(blocker, Vector3(55.0, 0.0, -20.0))
	wall.queue_free()
