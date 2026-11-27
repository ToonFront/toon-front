extends "res://tests/lib/test_case.gd"
# WeaponBase / PeashooterSMG / PugPistol against PRD section 3.2, plus the hitscan rules.

func run() -> void:
	base_bodies() # D20: this suite measures the base body (100 HP, 6.5 m/s, the SMG)
	var shooter := lone_character(BaseCharacter.Team.BLUE, Vector3(0, 0, 0))
	var mate := lone_character(BaseCharacter.Team.BLUE, Vector3(5, 0, 0))
	var enemy := lone_character(BaseCharacter.Team.RED, Vector3(10, 0, 0))
	var far_enemy := lone_character(BaseCharacter.Team.RED, Vector3(20, 0, 0))
	await frames(3)

	var smg: WeaponBase = shooter.weapons[0]
	var pistol: WeaponBase = shooter.weapons[1]

	# --- PRD numbers ---
	check("SMG is a PeashooterSMG", smg is PeashooterSMG and pistol is PugPistol)
	check("SMG (D20 pass): 11 torso / 15 head, 9 rps, 30 rounds, 1.8 s reload, automatic",
		smg.stats.damage_torso == 11.0 and smg.stats.damage_head == 15.0 and smg.stats.fire_rate == 9.0 and smg.stats.magazine_size == 30 and smg.stats.reload_time == 1.8 and smg.stats.is_automatic)
	check("SMG spread 1.2 deg blooming to 3.5 deg (D20 decision 4), recovery 0.25 s",
		smg.stats.base_spread_deg == 1.2 and smg.stats.max_spread_deg == 3.5 and smg.stats.spread_recovery_time == 0.25)
	check("Pistol (D20): 20 torso / 30 head, 3 rps, 8 rounds, 1.1 s reload, semi-automatic",
		pistol.stats.damage_torso == 20.0 and pistol.stats.damage_head == 30.0 and pistol.stats.fire_rate == 3.0 and pistol.stats.magazine_size == 8 and pistol.stats.reload_time == 1.1 and not pistol.stats.is_automatic)
	check("each weapon's numbers come from its data file, and each gun owns a private copy",
		smg.stats.resource_path == "" and smg.weapon_name == "Musketoon" and pistol.weapon_name == "Pug Pistol"
		and (load("res://data/weapons/peashooter_smg.tres") as WeaponStats).damage_torso == smg.stats.damage_torso and smg.stats != mate.weapons[0].stats)
	check("both weapons start with a full magazine", smg.current_ammo == 30 and pistol.current_ammo == 8)
	var at0 := WeaponFX.reload_pose(0.0)
	var mid := WeaponFX.reload_pose(0.45)
	var at1 := WeaponFX.reload_pose(1.0)
	check("reload pose: level and on the fore-end at the start and the end, rolled with a magazine in the hand in the middle",
		at0["tilt"] == 0.0 and at0["leg"] == 0 and at0["s"] == 0.0 and at1["tilt"] == 0.0 and at1["leg"] == 2 and at1["s"] == 1.0
		and mid["tilt"] == 1.0 and mid["leg"] == 1 and mid["mag"] and not at0["mag"] and not at1["mag"], "%s / %s / %s" % [at0, mid, at1])
	check("every weapon has a muzzle marker in front (-Z) of its origin so tracers leave the barrel",
		smg.muzzle_point != null and smg.to_local(smg.muzzle_point.global_position).z < 0.0 and pistol.muzzle_point != null and pistol.to_local(pistol.muzzle_point.global_position).z < 0.0)

	# --- where the hands go ---
	# A weapon carries a Hold node with a grip marker per hand (-Z = fingers, +Y = back of the hand): in its own
	# scene, or inside the model a skin gave it.
	for w: WeaponBase in [smg, pistol]:
		var right := w.grip(&"RightGrip")
		var left := w.grip(&"LeftGrip")
		if not check("%s has a grip marker for each hand" % w.weapon_name, right != null and left != null):
			continue
		check("%s: the grips are not scaled or mirrored (a hand cannot follow a mirrored marker)" % w.weapon_name,
			[right, left].all(func(g: Node3D) -> bool: return g.global_transform.basis.is_equal_approx(g.global_transform.basis.orthonormalized()) and g.global_transform.basis.determinant() > 0.0),
			"right det %.3f, left det %.3f" % [right.global_transform.basis.determinant(), left.global_transform.basis.determinant()])
		var in_weapon := func(g: Node3D) -> Transform3D: return w.global_transform.affine_inverse() * g.global_transform
		var r_at: Transform3D = in_weapon.call(right)
		var l_at: Transform3D = in_weapon.call(left)
		check("%s: both hands point their fingers down the barrel (a grip's -Z is within 45 degrees of the weapon's -Z)" % w.weapon_name,
			(-r_at.basis.z).dot(Vector3.FORWARD) > 0.707 and (-l_at.basis.z).dot(Vector3.FORWARD) > 0.707, "right %.2f, left %.2f" % [(-r_at.basis.z).dot(Vector3.FORWARD), (-l_at.basis.z).dot(Vector3.FORWARD)])
		check("%s: the right hand's back faces right, the left hand's palm faces up (it carries the gun from below)" % w.weapon_name,
			r_at.basis.y.x > 0.5 and l_at.basis.y.y < -0.5, "right back %s, left back %s" % [r_at.basis.y.snapped(Vector3.ONE * 0.01), l_at.basis.y.snapped(Vector3.ONE * 0.01)])
		if w is PeashooterSMG:
			between("SMG: the left grip is at least 0.12 m ahead of the right one, under the handguard", r_at.origin.z - l_at.origin.z, 0.12, 0.6, " m")
			var muzzle_y: float = w.to_local(w.muzzle_point.global_position).y
			check("SMG: the left grip sits below the barrel line", l_at.origin.y < muzzle_y, "grip y %.3f, muzzle y %.3f" % [l_at.origin.y, muzzle_y])
		else:
			between("Pistol: the left hand cups the right one (grips within 0.08 m)", r_at.origin.distance_to(l_at.origin), 0.01, 0.08, " m")
			between("Pistol: the left grip is 3 to 4 cm under the right one", r_at.origin.y - l_at.origin.y, 0.03, 0.04, " m")
	# the weapon scenes' own grips (worn when a skin brings no gun of its own): the Model there is scaled negative
	for scene_path: String in ["res://scenes/weapons/peashooter_smg.tscn", "res://scenes/weapons/pug_pistol.tscn"]:
		var bare := (load(scene_path) as PackedScene).instantiate() as WeaponBase
		root.add_child(bare)
		var own_r := bare.grip(&"RightGrip")
		var own_l := bare.grip(&"LeftGrip")
		check("%s: its own grips exist, are outside the Model and are not scaled" % scene_path.get_file(), own_r != null and own_l != null and not (bare.get_node("Model") as Node3D).is_ancestor_of(bare.hold)
			and own_r.global_transform.basis.determinant() > 0.99 and own_l.global_transform.basis.determinant() > 0.99)
		if bare is PeashooterSMG and own_r and own_l:
			between("peashooter_smg.tscn: the left grip is at least 0.12 m ahead of the right one", own_r.position.z - own_l.position.z, 0.12, 0.6, " m")
		bare.free()
	# the grips ride the recoil, so the hands follow the gun
	var fx: WeaponFX = smg.get_node("FX")
	var grip_node := smg.grip(&"RightGrip")
	var model_node := smg.get_node("Model") as Node3D
	var grip_rest: Vector3 = smg.to_local(grip_node.global_position)
	var model_rest: Vector3 = model_node.position
	smg.fire(Vector3(0, 50, 0), Vector3.UP, false, shooter)
	await frames(1)
	var grip_kick: Vector3 = smg.to_local(grip_node.global_position) - grip_rest
	var model_kick: Vector3 = model_node.position - model_rest
	check("a shot kicks the grips back with the gun (same offset as the model, toward the shooter)", fx.enabled and grip_kick.z > 0.001 and grip_kick.is_equal_approx(model_kick), "grips %s, model %s" % [grip_kick, model_kick])
	await sim_seconds(0.4)
	check("and both are back at rest after the kick", smg.to_local(grip_node.global_position).is_equal_approx(grip_rest) and model_node.position.is_equal_approx(model_rest))
	smg.reset_state()
	# a skin's own gun: the model is swapped, and a Hold / MuzzlePoint inside it replace the weapon's own
	var own_gun := Node3D.new()
	var own_hold := Node3D.new()
	own_hold.name = "Hold"
	var own_right := Marker3D.new()
	own_right.name = "RightGrip"
	own_right.position = Vector3(0.0, 0.1, 0.05)
	var own_muzzle := Marker3D.new()
	own_muzzle.name = "MuzzlePoint"
	own_muzzle.position = Vector3(0.0, 0.3, -0.6)
	own_gun.add_child(own_hold)
	own_hold.add_child(own_right)
	own_gun.add_child(own_muzzle)
	for n: Node in [own_hold, own_right, own_muzzle]:
		n.owner = own_gun
	var own_scene := PackedScene.new()
	own_scene.pack(own_gun)
	own_gun.free()
	var spare := mate.weapons[1]
	var old_model := spare.get_node("Model")
	var swaps := [0]
	spare.model_swapped.connect(func() -> void: swaps[0] += 1)
	spare.swap_model(own_scene)
	check("swap_model puts a skin's own gun in place of the Model and takes its Hold and MuzzlePoint",
		swaps[0] == 1 and spare.get_node("Model") != old_model and spare.get_node("Model").is_ancestor_of(spare.hold) and spare.grip(&"RightGrip").position.is_equal_approx(Vector3(0.0, 0.1, 0.05))
		and spare.grip(&"LeftGrip") == null and spare.muzzle_point.position.is_equal_approx(Vector3(0.0, 0.3, -0.6)) and spare.current_ammo == spare.stats.magazine_size,
		"muzzle %s" % spare.muzzle_point.position)
	check("and the muzzle flash moves to the new muzzle", ((spare.get_node("FX") as WeaponFX).get("_flash") as Node3D).position.is_equal_approx(Vector3(0.0, 0.3, -0.68)), str(((spare.get_node("FX") as WeaponFX).get("_flash") as Node3D).position))
	check("the muzzle flash of a weapon sits at its muzzle, not at the weapon's origin", ((fx.get("_flash") as Node3D).position - smg.to_local(smg.muzzle_point.global_position)).length() < 0.1 and smg.to_local(smg.muzzle_point.global_position).z < -0.2, str((fx.get("_flash") as Node3D).position))

	# --- spread model ---
	smg.continuous_shots = 0.0
	near("spread at rest is 1.2 deg", rad_to_deg(smg.get_current_spread_angle()), 1.2, 0.001)
	smg.continuous_shots = 10.0
	near("spread at 10 continuous shots is 3.5 deg", rad_to_deg(smg.get_current_spread_angle()), 3.5, 0.001)
	smg.continuous_shots = 5.0
	near("spread halfway is 2.35 deg (linear bloom)", rad_to_deg(smg.get_current_spread_angle()), 2.35, 0.001)
	smg.continuous_shots = 99.0
	near("bloom is clamped at 3.5 deg", rad_to_deg(smg.get_current_spread_angle()), 3.5, 0.001)
	var worst := 0.0
	var sum := 0.0
	var dir := Vector3(0.3, 0.1, -0.9).normalized()
	for i in 4000:
		var out := smg.apply_cone_spread(dir, deg_to_rad(3.8))
		var ang := rad_to_deg(dir.angle_to(out))
		worst = maxf(worst, ang)
		sum += ang
	check("4000 sampled bullets all stay inside the 3.8 deg cone", worst <= 3.8 + 0.01, "worst %.3f deg" % worst)
	check("cone is filled, not a ring (mean angle well below the edge)", sum / 4000.0 < 3.0 and sum / 4000.0 > 0.8, "mean %.2f deg" % (sum / 4000.0))
	check("zero spread returns the exact direction", smg.apply_cone_spread(Vector3.RIGHT, 0.0) == Vector3.RIGHT)
	var straight_up := smg.apply_cone_spread(Vector3.UP, deg_to_rad(3.0))
	check("spread around a straight-up aim is not NaN (degenerate cross product)", is_finite(straight_up.x) and is_finite(straight_up.y) and is_finite(straight_up.z) and absf(straight_up.length() - 1.0) < 0.001)
	smg.continuous_shots = 0.0
	near("bloom reads 0 at rest", smg.get_bloom(), 0.0, 0.0001)
	# The first round of a burst leaves at the rest cone (PRD 3.2: base spread 1.2 deg). It used to be drawn after the
	# bloom had already opened one step (1.46 deg).
	var landed: Array = []
	var grab := func(_from, to, _normal, _surface, _blazing): landed.append(to)
	smg.shot_resolved.connect(grab)
	var up_origin := Vector3(0, 50, 0)
	for i in 300:
		smg.continuous_shots = 0.0
		smg.fire_cooldown = 0.0
		smg.current_ammo = 30
		smg.fire(up_origin, Vector3.UP, false, shooter)
	smg.shot_resolved.disconnect(grab)
	var first_worst := 0.0
	for to in landed:
		first_worst = maxf(first_worst, rad_to_deg(Vector3.UP.angle_to(((to as Vector3) - up_origin).normalized())))
	check("300 first rounds all leave inside the 1.2 deg rest cone, and use it", landed.size() == 300 and first_worst <= 1.2 + 0.01 and first_worst > 0.9, "worst %.3f deg" % first_worst)
	near("and one round opens the cone by one step for the next (1.43 deg: 1.2 + (3.5 - 1.2) / 10)", rad_to_deg(smg.get_current_spread_angle()), 1.43, 0.001)
	smg.continuous_shots = 0.0
	smg.fire_cooldown = 0.0
	smg.current_ammo = 30
	await sim_seconds(0.4)

	# --- hitscan damage (spread off so every bullet is exact) ---
	for w in [smg, pistol]:
		w.stats.base_spread_deg = 0.0
		w.stats.max_spread_deg = 0.0
	var hit := smg.fire(Vector3(0, 0.9, 0), Vector3.RIGHT, false, shooter)
	check("SMG torso shot: 11 damage on the enemy, teammate in the line of fire untouched",
		hit.get("target") == enemy and enemy.health_component.current_hp == 89.0 and mate.health_component.current_hp == 100.0 and not hit.get("is_headshot"),
		"enemy %.0f, mate %.0f" % [enemy.health_component.current_hp, mate.health_component.current_hp])
	check("hit result names the point of impact on the torso", absf(hit.get("position", Vector3.ZERO).x - 9.67) < 0.4 and hit.get("hit") == true, str(hit.get("position")))
	smg.fire_cooldown = 0.0
	var head := smg.fire(Vector3(0, head_height(enemy), 0), Vector3.RIGHT, false, shooter)
	check("SMG head shot: 15 damage flagged as headshot", head.get("is_headshot") == true and enemy.health_component.current_hp == 74.0, "enemy %.0f" % enemy.health_component.current_hp)
	enemy.health_component.reset()
	var pt := pistol.fire(Vector3(0, 0.9, 0), Vector3.RIGHT, false, shooter)
	pistol.fire_cooldown = 0.0
	var ph := pistol.fire(Vector3(0, head_height(enemy), 0), Vector3.RIGHT, false, shooter)
	check("Pistol: its sheet torso and head damage (%.0f + %.0f)" % [pistol.stats.damage_torso, pistol.stats.damage_head], pt.get("target") == enemy and ph.get("is_headshot") == true and enemy.health_component.current_hp == 100.0 - pistol.stats.damage_torso - pistol.stats.damage_head, "enemy %.0f" % enemy.health_component.current_hp)
	enemy.health_component.reset()

	# --- who a bullet can hit ---
	var miss := smg.fire(Vector3(0, 0.9, 0), Vector3.UP, false, shooter)
	check("a shot into the air hits nothing", miss.get("hit") == false and miss.get("target") == null)
	smg.fire_cooldown = 0.0
	var own_back := smg.fire(Vector3(0, 0.9, 0), Vector3.LEFT, false, shooter)
	check("firing away from everybody does not hit the shooter's own hitboxes", shooter.health_component.current_hp == 100.0 and own_back.get("target") == null)
	enemy.health_component.take_damage(1000.0, false, shooter)
	smg.fire_cooldown = 0.0
	var through := smg.fire(Vector3(0, 0.9, 0), Vector3.RIGHT, false, shooter)
	check("bullets pass through a corpse and hit the live enemy behind it",
		through.get("target") == far_enemy and far_enemy.health_component.current_hp < 100.0, "far enemy %.0f" % far_enemy.health_component.current_hp)
	enemy.health_component.reset()
	enemy.global_position = Vector3(10, 0, 6)
	far_enemy.global_position = Vector3(119.0, 0, 0)
	await frames(2)
	smg.fire_cooldown = 0.0
	var edge := smg.fire(Vector3(0, 0.9, 0), Vector3.RIGHT, false, shooter)
	check("range: a target at 119 m is hit", edge.get("target") == far_enemy)
	far_enemy.global_position = Vector3(125.0, 0, 0)
	await frames(2)
	smg.fire_cooldown = 0.0
	var beyond := smg.fire(Vector3(0, 0.9, 0), Vector3.RIGHT, false, shooter)
	check("range: 125 m is out of reach (120 m ray)", beyond.get("target") != far_enemy)
	far_enemy.global_position = Vector3(20, 0, 0)
	await frames(2)

	# --- fire-rate gate ---
	smg.fire_cooldown = 0.0
	smg.current_ammo = 30
	smg.fire(Vector3(0, 0.9, 0), Vector3.UP, false, shooter)
	var second := smg.fire(Vector3(0, 0.9, 0), Vector3.UP, false, shooter)
	check("a second shot in the same instant is refused (fire-rate gate)", smg.current_ammo == 29 and second.get("hit") == false)

	# --- measured rate of fire: hold the trigger for 2.5 s of game time ---
	smg.fire_cooldown = 0.0
	smg.current_ammo = 30
	var fired := [0]
	smg.shot_fired.connect(func(_b): fired[0] += 1)
	for i in 150:
		smg.process_weapon(TICK, true)
		smg.fire(Vector3(0, 0.9, 0), Vector3.UP, false, shooter)
	metric("smg_shots_in_2_5s", fired[0])
	between("SMG sustains ~9 rounds/s (22.5 in 2.5 s)", fired[0], 22, 23)
	pistol.fire_cooldown = 0.0
	pistol.current_ammo = 8
	var pfired := [0]
	pistol.shot_fired.connect(func(_b): pfired[0] += 1)
	for i in 120:
		pistol.process_weapon(TICK, true)
		pistol.fire(Vector3(0, 0.9, 0), Vector3.UP, false, shooter)
	metric("pistol_shots_in_2s", pfired[0])
	between("Pistol sustains ~3 rounds/s (6 in 2 s)", pfired[0], 5, 7)

	# --- ammo, reload ---
	smg.fire_cooldown = 0.0
	smg.is_reloading = false
	smg.current_ammo = 5
	var ammo_events := []
	smg.ammo_changed.connect(func(cur, mx): ammo_events.append([cur, mx]))
	smg.fire(Vector3(0, 0.9, 0), Vector3.UP, false, shooter)
	check("firing spends one round and announces the new count", smg.current_ammo == 4 and ammo_events.back() == [4, 30])
	smg.current_ammo = 30
	smg.start_reload()
	check("a full magazine does not reload", not smg.is_reloading)
	smg.current_ammo = 10
	var started := [0]
	var finished := [0]
	smg.reload_started.connect(func(): started[0] += 1)
	smg.reload_finished.connect(func(): finished[0] += 1)
	smg.start_reload()
	smg.start_reload()
	check("reload starts once even if requested twice", smg.is_reloading and started[0] == 1)
	smg.fire_cooldown = 0.0
	var blocked := smg.fire(Vector3(0, 0.9, 0), Vector3.UP, false, shooter)
	check("cannot fire while reloading", blocked.get("hit") == false and smg.current_ammo == 10)
	var t := 0
	while smg.is_reloading and t < 200:
		smg.process_weapon(TICK, false)
		t += 1
	metric("smg_reload_seconds", t * TICK)
	near("SMG reload takes 1.8 s", t * TICK, 1.8, 0.04, " s")
	check("reload refills the magazine and signals once", smg.current_ammo == 30 and finished[0] == 1)
	pistol.is_reloading = false
	pistol.current_ammo = 0
	pistol.fire_cooldown = 0.0
	var dry := pistol.fire(Vector3(0, 0.9, 0), Vector3.UP, false, shooter)
	check("pulling the trigger on an empty gun starts the reload", dry.get("hit") == false and pistol.is_reloading)
	t = 0
	while pistol.is_reloading and t < 200:
		pistol.process_weapon(TICK, false)
		t += 1
	near("Pistol reload takes 1.1 s", t * TICK, 1.1, 0.04, " s")

	# --- tracers come from a pool and go back to it ---
	# (a shot used to add a BulletTracer node and free it; now CombatFX lends one of 48 streaks)
	await sim_seconds(0.4)
	var pool := CombatFX.for_tree(self)
	check("one effect pool serves every weapon", CombatFX.for_tree(self) == pool and get_nodes_in_group(CombatFX.GROUP).size() == 1)
	var flying := pool.active_tracers()
	var pool_nodes := pool.get_child_count()
	smg.fire_cooldown = 0.0
	smg.current_ammo = 30
	smg.fire(Vector3(0, 0.9, 0), Vector3.UP, false, shooter)
	var launched := pool.active_tracers() - flying
	await sim_seconds(0.3)
	check("a shot launches one tracer, and it is back in the pool within 0.3 s", launched == 1 and pool.active_tracers() == 0, "launched %d, still flying %d" % [launched, pool.active_tracers()])
	var nodes_before := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	for i in 200:
		smg.fire_cooldown = 0.0
		smg.current_ammo = 30
		smg.fire(Vector3(0, 0.9, 0), Vector3.RIGHT if i % 2 == 0 else Vector3.UP, false, shooter)
	check("200 more shots make no node and never fly more tracers than the pool holds", Performance.get_monitor(Performance.OBJECT_NODE_COUNT) == nodes_before and pool.get_child_count() == pool_nodes and pool.active_tracers() <= CombatFX.TRACER_POOL,
		"%d -> %d nodes, %d flying" % [nodes_before, Performance.get_monitor(Performance.OBJECT_NODE_COUNT), pool.active_tracers()])
	far_enemy.health_component.reset()
	var silent: WeaponFX = pistol.get_node("FX")
	silent.enabled = false
	await sim_seconds(0.4)
	pistol.fire_cooldown = 0.0
	pistol.current_ammo = 8
	pistol.fire(Vector3(0, 0.9, 0), Vector3.UP, false, shooter)
	check("a weapon with its effects switched off fires without a tracer", pool.active_tracers() == 0)
	silent.enabled = true
	var resolved := []
	smg.shot_resolved.connect(func(from, to, normal, surface, blazing): resolved.append([from, to, surface, blazing]))
	smg.fire_cooldown = 0.0
	smg.current_ammo = 30
	smg.fire(Vector3(0, 0.9, 0), Vector3.RIGHT, true, shooter)
	check("the weapon reports each round's path: from its muzzle to the hit, on a unit, blazing",
		resolved.size() == 1 and (resolved[0][0] as Vector3).distance_to(smg.muzzle_point.global_position) < 0.001 and absf((resolved[0][1] as Vector3).x - 19.7) < 0.4
		and resolved[0][2] == WeaponBase.Surface.CHARACTER and resolved[0][3] == true, str(resolved))
	far_enemy.health_component.reset()

	# --- environment blocks bullets (needs the real map) ---
	for c in [shooter, mate, enemy, far_enemy]:
		c.remove_from_group("characters")
		c.queue_free()
	await frames(2)
	await boot(7)
	await freeze_ai()
	var blue: BaseCharacter = team_units(BaseCharacter.Team.BLUE)[1]
	var red: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	# Bastion west wall: 1.2 m thick at x = 19, spanning z -17..1. Shooter west of it, target inside the courtyard.
	place(blue, Vector3(14, 0, -8))
	place(red, Vector3(24, 0, -8))
	await frames(3)
	var w: WeaponBase = blue.current_weapon
	w.stats.base_spread_deg = 0.0
	w.stats.max_spread_deg = 0.0
	var wall_shot := w.fire(Vector3(14, 0.9, -8), Vector3.RIGHT, false, blue)
	check("a bullet stops at the bastion wall: no damage, impact on the wall face",
		wall_shot.get("hit") == true and wall_shot.get("target") == null and red.health_component.current_hp == 100.0 and absf(wall_shot.get("position").x - 18.4) < 0.3, str(wall_shot.get("position")))
	w.fire_cooldown = 0.0
	place(blue, Vector3(14, 0, -25))
	place(red, Vector3(24, 0, -25))
	await frames(3)
	var clear := w.fire(Vector3(14, 0.9, -25), Vector3.RIGHT, false, blue)
	check("outside the walls the same shot lands", clear.get("target") == red and red.health_component.current_hp == 100.0 - w.stats.damage_torso, "red %.0f" % red.health_component.current_hp)
