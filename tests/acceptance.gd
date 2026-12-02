extends SceneTree
# Headless acceptance test. Run from the project root (after one `--import`):
#   godot --headless --fixed-fps 60 --path . --script tests/acceptance.gd
# Exit code = number of failed checks.

var fails := 0

func check(label: String, ok: bool, detail: String = "") -> void:
	print(("PASS  " if ok else "FAIL  ") + label + ("   [" + detail + "]" if detail != "" else ""))
	if not ok:
		fails += 1

func frames(n: int) -> void:
	for i in n:
		await physics_frame

func _initialize() -> void:
	GameSettings.config_path = "" # memory only: the run neither reads nor writes the player's settings file
	RoleBody.neutral = true # D20: this suite measures the base body (100 HP, 6.5 m/s, the SMG)
	_run()

func _run() -> void:
	# Seeded like every suite (test_case.boot): the bots draw their goals and aim from the global RNG, and without a
	# seed each run played another match (the "bots face their direction of travel" check read 0.76 to 0.99).
	seed(1)
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	var gm: GameManager = main.get_node("GameManager")
	await frames(3)

	var chars: Array = get_nodes_in_group("characters")
	var player: Player = chars[0]
	var blues: Array = chars.filter(func(c): return c is BaseCharacter and c.team == BaseCharacter.Team.BLUE and not c is Player)
	var reds: Array = chars.filter(func(c): return c is BaseCharacter and c.team == BaseCharacter.Team.RED)
	var flags: Array = get_nodes_in_group("capture_points")

	# --- setup / map ---
	check("10 units spawned (1 player + 4 blue + 5 red)", chars.size() == 10, str(chars.size()))
	check("game manager cached 3 capture points", gm.capture_points.size() == 3, str(gm.capture_points.size()))
	check("each flag has its own material", flags[0].flag_material != flags[1].flag_material and flags[1].flag_material != flags[2].flag_material)
	var region: NavigationRegion3D = main.get_node("Map/NavigationRegion3D")
	check("navmesh baked", region.navigation_mesh.get_polygon_count() > 0, str(region.navigation_mesh.get_polygon_count()))
	var nav_map := region.get_navigation_map()
	for flag in flags:
		var path := NavigationServer3D.map_get_path(nav_map, Vector3(-48, 0, 2), flag.global_position, true)
		var end: Vector3 = path[path.size() - 1] if path.size() > 0 else Vector3(9999, 0, 0)
		var flat := Vector2(end.x - flag.global_position.x, end.z - flag.global_position.z).length()
		check("blue spawn can path to flag %s" % flag.point_id, path.size() > 1 and flat < 2.5, "end %.1f m from flag, %.2f m below/above" % [flat, end.y - flag.global_position.y])
	check("blue trooper collision layer is 2, red is 4", blues[0].collision_layer == 2 and reds[0].collision_layer == 4)
	check("player spawns facing +X (the enemy)", (-player.global_transform.basis.z).dot(Vector3.RIGHT) > 0.99)
	check("camera pivot at shoulder height, arm over right shoulder", player.camera_pivot.position.is_equal_approx(Vector3(0, 1.45, 0)) and player.spring_arm.position.is_equal_approx(CameraRig.SHOULDER))
	check("HUD ignores the mouse", main.get_node("HUD/TopBanner").mouse_filter == Control.MOUSE_FILTER_IGNORE) # lane fuse: calmhud took the banner's Panel out; the banner is the surface now

	# --- player locomotion ---
	Input.action_press("move_forward")
	await frames(3)
	var v3 := Vector2(player.velocity.x, player.velocity.z).length()
	await frames(20)
	var v20 := Vector2(player.velocity.x, player.velocity.z).length()
	check("acceleration: not instant, then full run speed", v3 > 0.5 and v3 < 5.0 and absf(v20 - 6.5) < 0.05, "after 3 frames %.2f, after 23 frames %.2f" % [v3, v20])
	Input.action_release("move_forward")
	await frames(1)
	var v_release := Vector2(player.velocity.x, player.velocity.z).length()
	await frames(15)
	var v_stop := Vector2(player.velocity.x, player.velocity.z).length()
	check("friction: slides briefly, then stops", v_release > 1.0 and v_stop < 0.01, "1 frame after release %.2f, 16 frames after %.2f" % [v_release, v_stop])

	var jumps := [0]
	player.jumped.connect(func(): jumps[0] += 1)
	var y0 := player.global_position.y
	var apex := y0
	Input.action_press("jump")
	for i in 90:
		await physics_frame
		if i == 1:
			Input.action_release("jump")
		apex = maxf(apex, player.global_position.y)
	check("jump apex ~1.38 m (gravity multiplier is fall-only)", absf((apex - y0) - 1.38) < 0.08 and jumps[0] == 1, "apex %.2f m, jumped signal x%d" % [apex - y0, jumps[0]])

	# --- bots move, face where they go, animate, reload, climb ---
	# 1.5 s in, everybody is still on the way (at 3 s the first bots already stand in the nearest zone and hold it)
	await create_timer(1.5).timeout
	var best_dot := -1.0
	var moving := 0
	var walkers := 0
	for c in blues + reds:
		var vel := Vector3(c.velocity.x, 0, c.velocity.z)
		if vel.length() > 3.0:
			moving += 1
			var fwd: Vector3 = -c.global_transform.basis.z
			best_dot = fwd.dot(vel.normalized()) if best_dot < -0.99 else minf(best_dot, fwd.dot(vel.normalized()))
			if c.visual.animation_player and c.visual.animation_player.current_animation == "walk":
				walkers += 1
	check("bots are running toward flags", moving >= 5, "%d moving" % moving)
	check("moving bots face their direction of travel", moving > 0 and best_dot > 0.8, "worst alignment %.2f" % best_dot)
	check("moving bots play the walk clip (idle/walk loop)", walkers == moving and blues[0].visual.animation_player.get_animation("idle").loop_mode == Animation.LOOP_LINEAR, "%d/%d walking" % [walkers, moving])

	# every unit holds its gun with both hands (models whose arms can reach a rifle's handguard; else it says why not)
	var loose := []
	var unfit := {}
	for c: BaseCharacter in chars:
		if not c.visual.fit_for_two_hands():
			unfit[c.visual.skin.model_path] = c.visual.arm_fit_report() + "; left palm %.1f mm from its grip now" % (c.visual.hold_gap().y * 1000.0)
		elif c.ride != null and c.ride.blocks_fire(c):
			pass # feature clips: a cart driver plays drive, both hands on the wheel and its gun away (tests/suites/clips.gd checks it)
		elif c.health_component.is_dead or not c.visual.hold_gap().y < 0.03:
			loose.append("%s %.1f mm" % [c.character_name, c.visual.hold_gap().y * 1000.0])
	for model: String in unfit:
		print("SKIP  1.5 s into a match every unit's left palm is within 3 cm of its grip   [%s: a grip is out of reach in the hold stance (measured %s)]" % [model, unfit[model]])
	if unfit.size() < chars.size():
		check("1.5 s into a match every unit's left palm is within 3 cm of its grip (two-handed hold)", loose.is_empty(), str(loose))

	# --- from here on, freeze the AI so tests are deterministic ---
	for c in chars:
		c.set_physics_process(false)
		var brain: Node = c.get_node_or_null("BotBrain")
		if brain:
			brain.set_physics_process(false)
	for f in flags:
		f.set_process(false)
	await frames(2)

	# ticket bleed
	var start_red: int = gm.red_tickets
	var start_blue: int = gm.blue_tickets
	flags[0].current_owner = CapturePoint.OwnerTeam.BLUE
	flags[1].current_owner = CapturePoint.OwnerTeam.BLUE
	flags[2].current_owner = CapturePoint.OwnerTeam.NEUTRAL
	await create_timer(10.2).timeout
	check("2 flags held: enemy bleeds 1 ticket per 5 s", start_red - gm.red_tickets == 2 and gm.blue_tickets == start_blue, "red -%d, blue -%d over 10.2 s" % [start_red - gm.red_tickets, start_blue - gm.blue_tickets])
	var mid_red: int = gm.red_tickets
	flags[2].current_owner = CapturePoint.OwnerTeam.BLUE
	await create_timer(6.1).timeout
	check("3 flags held: enemy bleeds 1 ticket per 2 s", mid_red - gm.red_tickets == 3, "red -%d over 6.1 s" % (mid_red - gm.red_tickets))
	for f in flags:
		f.current_owner = CapturePoint.OwnerTeam.NEUTRAL

	# reload + spread recovery on a frozen bot's SMG
	var shooter: BaseCharacter = blues[0]
	var mate: BaseCharacter = blues[1]
	var enemy: BaseCharacter = reds[0]
	shooter.global_position = Vector3(-4, 0, -28)
	mate.global_position = Vector3(0, 0, -28)
	enemy.global_position = Vector3(4, 0, -28)
	await frames(3)
	var smg: WeaponBase = shooter.current_weapon
	var spread := Vector2(smg.stats.base_spread_deg, smg.stats.max_spread_deg) # the damage and spread are the .tres's (D20)
	smg.stats.base_spread_deg = 0.0
	smg.stats.max_spread_deg = 0.0
	smg.current_ammo = 1
	var shot := smg.fire(Vector3(-4, 0.9, -28), Vector3.RIGHT, false, shooter)
	check("friendly fire off: bullet passes the teammate, hits the enemy torso for %.0f" % smg.stats.damage_torso, mate.health_component.current_hp == 100.0 and enemy.health_component.current_hp == 100.0 - smg.stats.damage_torso and shot.get("target") == enemy, "mate %.0f hp, enemy %.0f hp" % [mate.health_component.current_hp, enemy.health_component.current_hp])
	check("no self-hit when firing from inside own hitboxes", shooter.health_component.current_hp == 100.0)
	smg.process_weapon(1.0 / 60.0, true)
	check("empty magazine starts a reload by itself", smg.is_reloading and smg.current_ammo == 0)
	await frames(0)
	for i in 120:
		smg.process_weapon(1.0 / 60.0, true)
	check("reload finishes after 1.8 s with a full magazine", not smg.is_reloading and smg.current_ammo == 30, "ammo %d" % smg.current_ammo)
	smg.fire_cooldown = 0.0
	var head_y: float = (enemy.get_node("HitBoxes/HeadHitBox") as Node3D).global_position.y # the skin decides how tall the head is
	var head_shot := smg.fire(Vector3(-4, head_y, -28), Vector3.RIGHT, false, shooter)
	check("headshot does %.0f" % smg.stats.damage_head, head_shot.get("is_headshot", false) and enemy.health_component.current_hp == 100.0 - smg.stats.damage_torso - smg.stats.damage_head, "enemy %.0f hp" % enemy.health_component.current_hp)
	smg.stats.base_spread_deg = spread.x
	smg.stats.max_spread_deg = spread.y
	smg.continuous_shots = 10.0
	for i in 15:
		smg.process_weapon(1.0 / 60.0, false)
	check("spread bloom recovers within 0.25 s of trigger release", smg.continuous_shots < 0.01, "%.3f left" % smg.continuous_shots)

	# bandage: 40 HP over 3 s; damage resets the tick timer (heal is delayed, not cancelled)
	mate.health_component.current_hp = 50.0
	mate.use_bandage()
	for i in 186:
		mate.process_abilities_and_buffs(1.0 / 60.0)
	check("bandage heals 40 HP over 3 s", absf(mate.health_component.current_hp - 90.0) < 0.01, "%.1f hp" % mate.health_component.current_hp)
	mate.bandage_cooldown_timer = 0.0
	mate.health_component.current_hp = 50.0
	mate.use_bandage()
	for i in 180:
		if i == 72:
			mate.health_component.take_damage(10.0, false, null)
		mate.process_abilities_and_buffs(1.0 / 60.0)
	var hp_at_3s: float = mate.health_component.current_hp
	for i in 30:
		mate.process_abilities_and_buffs(1.0 / 60.0)
	check("bandage: damage at 1.2 s delays the heal (5 ticks by 3 s, all 6 by 3.5 s)", absf(hp_at_3s - 73.33) < 0.7 and absf(mate.health_component.current_hp - 80.0) < 0.01, "%.1f hp at 3.0 s, %.1f hp at 3.5 s" % [hp_at_3s, mate.health_component.current_hp])

	# blazing barrel burn
	enemy.health_component.current_hp = 100.0
	enemy.apply_burn_debuff(shooter)
	for i in 200:
		enemy.process_abilities_and_buffs(1.0 / 60.0)
	check("burn debuff deals 15 over 3 s", absf(enemy.health_component.current_hp - 85.0) < 0.01, "%.1f hp" % enemy.health_component.current_hp)

	# match end
	gm.red_tickets = 0
	await frames(3)
	var over_at_once: bool = gm.is_game_over # lane fuse, ruling R4: the sim ends at once
	for i in 360: # lane fuse, ruling R1: the screen shows at the finale's reveal (Finale.reveal_at, after its quiet beat)
		var fin := get_first_node_in_group(&"finale")
		if fin and float(fin.get("reveal_at")) >= 0.0:
			break
		await frames(1)
	var over: Control = main.get_node("GameOverScreen")
	check("0 tickets ends the match with the Victory screen", over_at_once and gm.is_game_over and over.visible and over.get_node("Panel/VBoxContainer/TitleLabel").text == "VICTORY!")

	print("---- %d failed ----" % fails)
	quit(fails)
