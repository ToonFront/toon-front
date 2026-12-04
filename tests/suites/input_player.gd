extends "res://tests/lib/test_case.gd"
# The human player's controls, driven by synthetic input events: mouse look, shooting, aiming, hotkeys, camera.
# A headless engine cannot capture the cursor (get_mouse_mode() stays VISIBLE), so the captured path is
# switched on with Player.force_mouse_focus and the uncaptured path is tested as it is.

func motion(dx: float, dy: float) -> void:
	var ev := InputEventMouseMotion.new()
	ev.relative = Vector2(dx, dy)
	Input.parse_input_event(ev)

func tap(action: String) -> void:
	Input.action_press(action)
	await frames(2)
	Input.action_release(action)
	await frames(1)

func run() -> void:
	base_bodies() # D20: this suite measures the base body (100 HP, 6.5 m/s, the SMG)
	await boot(31)
	var p := player()
	var foes: Array = team_units(BaseCharacter.Team.RED)
	var mates: Array = team_units(BaseCharacter.Team.BLUE).filter(func(c): return c != p)
	for c in characters():
		if c != p:
			c.set_physics_process(false)
			var b := brain_of(c)
			if b:
				b.set_physics_process(false)
	for f in flags():
		f.set_process(false)
	for i in foes.size():
		place(foes[i], Vector3(55, 0, 28 - i * 2))
	for i in mates.size():
		place(mates[i], Vector3(55, 0, 10 - i * 2))
	place(p, Vector3(-20, 0.1, -25), -90.0)
	await sim_seconds(0.3)
	var smg: WeaponBase = p.weapons[0]
	var pistol: WeaponBase = p.weapons[1]
	for w in [smg, pistol]:
		w.stats.base_spread_deg = 0.0
		w.stats.max_spread_deg = 0.0

	# ---------- cursor not captured (what a headless engine, or a player who pressed ESC, has) ----------
	check("headless engine really cannot capture the cursor (this suite's premise)", Input.get_mouse_mode() != Input.MOUSE_MODE_CAPTURED)
	var yaw0 := p.rotation.y
	motion(120, 40)
	await frames(2)
	check("mouse look is ignored while the cursor is free", p.rotation.y == yaw0 and p.camera_pivot.rotation.x == 0.0)
	var ammo0: int = smg.current_ammo
	Input.action_press("shoot")
	Input.action_press("aim")
	await sim_seconds(0.5)
	check("shooting and aiming are ignored while the cursor is free", not p.is_shooting and smg.current_ammo == ammo0 and not p.is_aiming and absf(p.camera.fov - 75.0) < 0.01)
	Input.action_release("shoot")
	Input.action_release("aim")
	await frames(2)

	# ---------- cursor captured ----------
	p.force_mouse_focus = true
	motion(100, 0)
	await frames(2)
	near("mouse right by 100 px turns the body by -100 x 0.0022 rad", p.rotation.y - yaw0, -0.22, 0.001, " rad")
	motion(0, 100)
	await frames(2)
	near("mouse down by 100 px pitches the camera by -0.22 rad", p.camera_pivot.rotation.x, -0.22, 0.001, " rad")
	for i in 12:
		motion(0, 200)
		await frames(1)
	near("pitch is clamped at -70 deg looking down", p.camera_pivot.rotation.x, CameraRig.PITCH_MIN, 0.0001, " rad")
	for i in 24:
		motion(0, -200)
		await frames(1)
	near("pitch is clamped at +60 deg looking up", p.camera_pivot.rotation.x, CameraRig.PITCH_MAX, 0.0001, " rad")
	p.camera_pivot.rotation.x = 0.0
	p.rotation.y = deg_to_rad(-90.0)

	# ---------- aim down sights ----------
	Input.action_press("aim")
	await sim_seconds(0.6)
	check("holding right mouse zooms the camera to 65 deg", p.is_aiming and absf(p.camera.fov - 65.0) < 0.5, "%.2f deg" % p.camera.fov)
	Input.action_release("aim")
	await sim_seconds(0.6)
	check("releasing returns the camera to 75 deg", not p.is_aiming and absf(p.camera.fov - 75.0) < 0.5, "%.2f deg" % p.camera.fov)

	# ---------- shooting: crosshair ray from the camera ----------
	var f := -p.global_transform.basis.z
	var r := p.global_transform.basis.x
	var foe: BaseCharacter = foes[0]
	const FOE_HP := 10000.0 # a punching bag: it must not die and respawn at its base mid-test
	foe.health_component.max_hp = FOE_HP
	foe.health_component.reset()
	place(foe, p.global_position + f * 12.0 + r * CameraRig.SHOULDER.x)
	await frames(3)
	smg.current_ammo = 30
	smg.fire_cooldown = 0.0
	await aim_at(p, head_point(foe)) # level aim is chest height on a human-sized skin: put the crosshair on the head
	Input.action_press("shoot")
	await frames(1)
	check("one frame of the fire button fires one round at the crosshair point (head height: the SMG's head damage, %.0f)" % smg.stats.damage_head, FOE_HP - foe.health_component.current_hp == smg.stats.damage_head and smg.current_ammo == 29, "foe lost %.0f hp, ammo %d" % [FOE_HP - foe.health_component.current_hp, smg.current_ammo])
	await sim_seconds(1.0)
	Input.action_release("shoot")
	var fired: int = 29 - smg.current_ammo
	metric("player_smg_rounds_in_1s_hold", fired)
	between("holding the button on the SMG sustains ~10 rounds/s", fired, 9, 11)
	# a second of automatic fire has climbed the muzzle; the next check needs it level again (recoil settles in ~0.3 s)
	await sim_seconds(0.6)

	# the same aim does not hurt a teammate standing in the lane
	foe.health_component.reset()
	place(mates[0], p.global_position + f * 6.0 + r * CameraRig.SHOULDER.x)
	await frames(3)
	smg.current_ammo = 30
	smg.fire_cooldown = 0.0
	await tap("shoot")
	check("a teammate in the line of fire is passed through (no friendly fire)", mates[0].health_component.current_hp == 100.0 and foe.health_component.current_hp < FOE_HP)
	place(mates[0], Vector3(55, 0, 10))

	# ---------- pistol is semi-automatic ----------
	await tap("weapon_2")
	check("key 2 draws the Pug Pistol, HUD name follows", p.current_weapon == pistol and main_node.get_node("HUD").weapon_label.text == "Pug Pistol")
	pistol.current_ammo = 8
	pistol.fire_cooldown = 0.0
	foe.health_component.reset()
	await aim_at(p, head_point(foe))
	Input.action_press("shoot")
	await sim_seconds(1.5)
	Input.action_release("shoot")
	check("holding the button fires the semi-auto pistol exactly once", pistol.current_ammo == 7, "ammo %d" % pistol.current_ammo)
	check("pistol head shot at the crosshair does its sheet head damage (%.0f)" % pistol.stats.damage_head, FOE_HP - foe.health_component.current_hp == pistol.stats.damage_head, "%.0f" % (FOE_HP - foe.health_component.current_hp))
	await tap("weapon_1")
	check("key 1 returns to the SMG", p.current_weapon == smg)

	# ---------- reload, abilities ----------
	smg.current_ammo = 10
	await tap("reload")
	check("R reloads a part-empty magazine", smg.is_reloading)
	await sim_seconds(2.0)
	check("and the HUD ammo reads 30 / 30 afterwards", smg.current_ammo == 30 and main_node.get_node("HUD").ammo_label.text == "30 / 30")
	# feature kits: E and Q are the role's gadget and big moment. A Cook: E the Field Bandage, Q the Pepper Pot
	var st: RoleState = Roles.assign(p, &"cook")
	await frames(1)
	p.health_component.current_hp = 50.0
	var g0 := st.gadget_uses
	await tap("ability_bandage")
	check("E uses the role's gadget: a Cook's Field Bandage", st.gadget_uses == g0 + 1 and st.gadget_ready_in() > 13.0 and p.bandage_ticks_remaining > 0,
		"uses %d -> %d, cooldown %.1f s, ticks %d" % [g0, st.gadget_uses, st.gadget_ready_in(), p.bandage_ticks_remaining])
	await sim_seconds(3.5)
	near("and it heals the player 40 hp (HUD bar follows)", p.health_component.current_hp, 90.0, 0.5, " hp")
	check("HUD hp label says 90 / 100 HP", main_node.get_node("HUD").hp_label.text == "90 / 100", main_node.get_node("HUD").hp_label.text)
	foe.health_component.reset()
	await aim_at(p, head_point(foe))
	var m0 := st.moment_uses
	await tap("ability_blazing")
	check("Q does nothing while the big moment is not charged (no shared Blazing)", st.moment_uses == m0 and not p.is_blazing_active(), "uses %d -> %d" % [m0, st.moment_uses])
	st.add_charge(st.role.moment.charge)
	await tap("ability_blazing")
	check("Q, charged, throws the Cook's Pepper Pot (the charge is spent)", st.moment_uses == m0 + 1 and st.moment_charge == 0.0, "uses %d -> %d, charge %.1f" % [m0, st.moment_uses, st.moment_charge])
	await sim_seconds(PepperCloud.FLIGHT + BigMoment.WINDUP + 0.2) # the pot flies, the call winds up (lane moments), then the cloud bursts
	var foe_st := Roles.state(foe)
	check("the pepper lands on the enemy in the crosshair: it is peppered (spread up)", foe.kit_spread_scale > 1.0 and foe_st != null and foe_st.pepper_left > 0.0,
		"spread x%.2f, pepper %.2f s, clouds %d" % [foe.kit_spread_scale, foe_st.pepper_left if foe_st else -1.0, get_nodes_in_group(PepperCloud.GROUP).size()])

	# ---------- camera arm retracts against a wall ----------
	place(p, Vector3(17.3, 0.1, -8.0), 90.0) # back to the bastion west wall (x = 19), facing west
	await sim_seconds(0.4)
	var open_len := 3.0
	var hit_len: float = p.spring_arm.get_hit_length()
	check("with a wall behind the player the camera arm pulls in (no clipping into the wall)", hit_len < open_len - 0.5, "%.2f m of 3.0" % hit_len)
	place(p, Vector3(-20, 0.1, -25), -90.0)
	await sim_seconds(0.4)
	near("in the open the arm is the full 3.0 m", p.spring_arm.get_hit_length(), 3.0, 0.05, " m")

	# ---------- death and respawn ----------
	var pos_dead: Vector3 = p.global_position
	p.health_component.take_damage(1000.0, false, foe)
	await frames(2)
	var ammo_dead: int = smg.current_ammo
	Input.action_press("move_forward")
	Input.action_press("shoot")
	await sim_seconds(1.0)
	Input.action_release("move_forward")
	Input.action_release("shoot")
	check("a dead player cannot move or shoot", p.global_position.distance_to(pos_dead) < 0.05 and smg.current_ammo == ammo_dead)
	await sim_seconds(gm.respawn_time_left(p) + 0.5) # its wave (SpawnWaves)
	check("the player respawns after the delay with full health, a full magazine and reset abilities",
		not p.health_component.is_dead and p.health_component.current_hp == 100.0 and smg.current_ammo == 30 and p.blazing_cooldown_timer == 0.0 and p.bandage_cooldown_timer == 0.0 and Roles.state(p).gadget_ready_in() == 0.0)
	var respawn_pos: Vector3 = p.global_position
	Input.action_press("move_forward")
	await sim_seconds(0.8)
	Input.action_release("move_forward")
	check("and the respawned player controls work again", p.global_position.distance_to(respawn_pos) > 2.0, "%.1f m" % p.global_position.distance_to(respawn_pos))
