extends "res://tests/lib/test_case.gd"
# Game feel, measured in the engine: coyote time, the jump buffer, air control, hard landings, footsteps;
# the camera rig (sights blend, shoulder slide at a wall, where the crosshair ray starts); recoil; the crosshair
# that shows the cone of fire; and that none of the presentation draws from the seeded global RNG.

func motion(dx: float, dy: float) -> void:
	var ev := InputEventMouseMotion.new()
	ev.relative = Vector2(dx, dy)
	Input.parse_input_event(ev)

func hspeed(p: Player) -> float:
	return Vector2(p.velocity.x, p.velocity.z).length()

# Runs east off the top of the pier's south crate and presses jump `frames_late` frames after the feet leave it.
# Returns the number of jumps that fired.
func ledge_jump(p: Player, crate: Node3D, frames_late: int) -> int:
	var jumps := [0]
	var count := func(): jumps[0] += 1
	p.jumped.connect(count)
	place(p, crate.global_position + Vector3(0.0, 0.8, 0.0), -90.0)
	await sim_seconds(0.4)
	Input.action_press("move_forward")
	var guard := 0
	while p.is_on_floor() and guard < 120:
		await physics_frame
		guard += 1
	await frames(frames_late)
	Input.action_press("jump")
	await frames(2)
	Input.action_release("jump")
	Input.action_release("move_forward")
	await sim_seconds(0.8)
	p.jumped.disconnect(count)
	return jumps[0]

func run() -> void:
	base_bodies() # D20: this suite measures the base body (100 HP, 6.5 m/s, the SMG)
	await boot(71)
	var p := player()
	var hud: HUD = main_node.get_node("HUD")
	var foes: Array = team_units(BaseCharacter.Team.RED)
	for c in characters():
		if c != p:
			c.set_physics_process(false)
			var b := brain_of(c)
			if b:
				b.set_physics_process(false)
			place(c, Vector3(55, 0, 30 - characters().find(c) * 1.5))
	for f in flags():
		f.set_process(false)
	p.force_mouse_focus = true
	var smg: WeaponBase = p.weapons[0]
	var pistol: WeaponBase = p.weapons[1]
	var rig: CameraRig = p.camera_pivot

	# ---------- coyote time ----------
	var crate: Node3D = main_node.get_node("Map/NavigationRegion3D/Cover/ZoneCrateSouthWest")
	check("coyote time and jump buffer are short, human-scale windows", BaseCharacter.COYOTE_TIME >= 0.06 and BaseCharacter.COYOTE_TIME <= 0.15 and BaseCharacter.JUMP_BUFFER_TIME >= 0.08 and BaseCharacter.JUMP_BUFFER_TIME <= 0.2)
	var late_ok := await ledge_jump(p, crate, 3)
	check("a jump pressed 3 frames after running off a ledge still fires (coyote time %.2f s)" % BaseCharacter.COYOTE_TIME, late_ok == 1, "%d jumps" % late_ok)
	var too_late := await ledge_jump(p, crate, 12)
	check("a jump pressed 12 frames after leaving the ledge does not (no air jump)", too_late == 0, "%d jumps" % too_late)

	# ---------- jump buffer ----------
	var open_ground := Vector3(-20, 0.1, 25)
	place(p, open_ground + Vector3(0, 3.0, 0))
	var fall_frames := 0
	while (fall_frames < 3 or not p.is_on_floor()) and fall_frames < 300:
		await physics_frame
		fall_frames += 1
	await sim_seconds(0.3)
	for case in [[5, 1], [14, 0]]:
		var jumps := [0]
		var count := func(): jumps[0] += 1
		p.jumped.connect(count)
		place(p, open_ground + Vector3(0, 3.0, 0))
		await frames(fall_frames - case[0])
		Input.action_press("jump")
		await frames(2)
		Input.action_release("jump")
		await sim_seconds(0.5)
		p.jumped.disconnect(count)
		check("a jump pressed %d frames before landing %s (buffer %.2f s)" % [case[0], "fires on touchdown" if case[1] == 1 else "is forgotten", BaseCharacter.JUMP_BUFFER_TIME], jumps[0] == case[1], "%d jumps" % jumps[0])
		await sim_seconds(0.8)

	# ---------- air control ----------
	place(p, open_ground)
	p.rotation.y = 0.0
	await sim_seconds(0.4)
	Input.action_press("jump")
	await frames(2)
	Input.action_release("jump")
	Input.action_press("move_right")
	await frames(18)
	var air_speed := hspeed(p)
	var airborne := not p.is_on_floor()
	Input.action_release("move_right")
	await sim_seconds(1.0)
	Input.action_press("move_right")
	await frames(18)
	var ground_speed := hspeed(p)
	Input.action_release("move_right")
	await sim_seconds(0.5)
	check("in the air a unit can steer, but more loosely than on the ground", airborne and air_speed > 2.0 and air_speed < ground_speed - 0.5, "0.3 s of input: %.1f m/s in the air, %.1f m/s on the ground" % [air_speed, ground_speed])

	# ---------- landings ----------
	var landings: Array = []
	p.landed.connect(func(speed: float): landings.append(speed))
	place(p, open_ground + Vector3(0, 4.0, 0))
	rig.trauma = 0.0
	await sim_seconds(1.5)
	check("a 4 m drop announces one hard landing, with its speed", landings.size() == 1 and landings[0] >= BaseCharacter.HARD_LANDING_SPEED, str(landings))
	landings.clear()
	place(p, open_ground + Vector3(0, 0.4, 0))
	await sim_seconds(0.8)
	check("a 0.4 m step down is not a hard landing", landings.is_empty(), str(landings))
	place(p, open_ground + Vector3(0, 4.0, 0))
	rig.trauma = 0.0
	var peak := 0.0
	for i in 90:
		await physics_frame
		peak = maxf(peak, rig.trauma)
	check("a hard landing dips the camera (trauma %.1f)" % CameraRig.LANDING_TRAUMA, peak > CameraRig.LANDING_TRAUMA - 0.1 and peak <= CameraRig.LANDING_TRAUMA, "%.2f" % peak)

	# ---------- footsteps ----------
	var steps := [0]
	(p.visual.get_node("Footsteps") as Footsteps).stepped.connect(func(_surface, _at): steps[0] += 1)
	place(p, open_ground)
	p.rotation.y = -PI / 2.0
	await sim_seconds(0.3)
	Input.action_press("move_forward")
	await sim_seconds(1.5)
	Input.action_release("move_forward")
	between("running 1.5 s (about 9.5 m) sounds 3 to 7 footfalls (the run clip's foot contacts; suite flinch_footsteps has the cadence)", steps[0], 3, 7)
	await sim_seconds(0.25) # the last stride as the body stops may still land
	steps[0] = 0
	await sim_seconds(1.0)
	check("standing still is silent", steps[0] == 0)

	# ---------- aim down sights: field of view, shoulder, arm, turn rate, cone ----------
	place(p, open_ground, -90.0)
	rig.rotation.x = 0.0
	await sim_seconds(0.4)
	check("from the hip: 75 deg, the arm 3.0 m long over the right shoulder", absf(p.camera.fov - 75.0) < 0.01 and absf(p.spring_arm.spring_length - CameraRig.ARM_LENGTH) < 0.001 and p.spring_arm.position.is_equal_approx(CameraRig.SHOULDER))
	check("the cone of fire is the weapon's own from the hip", p.current_spread_scale() == 1.0)
	Input.action_press("aim")
	await frames(4)
	var mid_blend := rig.aim_blend
	await sim_seconds(0.5)
	check("the sights come up over %.2f s, not in one frame" % CameraRig.ADS_BLEND_SECONDS, mid_blend > 0.1 and mid_blend < 0.9 and rig.aim_blend == 1.0, "%.2f after 4 frames" % mid_blend)
	check("aimed: 65 deg, the arm pulled in to %.1f m and toward the head" % CameraRig.ADS_ARM_LENGTH, absf(p.camera.fov - 65.0) < 0.01 and absf(p.spring_arm.spring_length - CameraRig.ADS_ARM_LENGTH) < 0.001 and p.spring_arm.position.is_equal_approx(CameraRig.ADS_SHOULDER), "%s" % p.spring_arm.position)
	check("aimed fire is tighter: the cone is scaled by the weapon's ads_spread_scale (%.1f)" % smg.stats.ads_spread_scale, is_equal_approx(p.current_spread_scale(), smg.stats.ads_spread_scale) and smg.stats.ads_spread_scale < 1.0)
	var yaw_then := p.rotation.y
	motion(100, 0)
	await frames(2)
	near("aimed, the mouse turns the view more slowly, in step with the zoom (x 65/75)", p.rotation.y - yaw_then, -0.22 * 65.0 / 75.0, 0.002, " rad")
	await frames(6)
	var aimed_gap: float = hud.crosshair.gap
	Input.action_release("aim")
	await sim_seconds(0.5)
	var hip_gap: float = hud.crosshair.gap
	check("releasing returns the rig to the hip exactly", rig.aim_blend == 0.0 and absf(p.camera.fov - 75.0) < 0.01 and p.spring_arm.position.is_equal_approx(CameraRig.SHOULDER))

	# ---------- the crosshair shows the cone ----------
	var expect_px := tan(deg_to_rad(smg.stats.base_spread_deg)) / tan(deg_to_rad(75.0) * 0.5) * 360.0
	near("at rest the crosshair ticks stand at the edge of the 1.2 deg cone (%.1f px on a 720 px screen)" % expect_px, hip_gap, expect_px, 0.6, " px")
	check("aimed, the crosshair closes in", aimed_gap < hip_gap - 1.0, "%.1f px vs %.1f px" % [aimed_gap, hip_gap])
	rig.rotation.x = 0.5 # into the sky: nothing gets hurt
	smg.current_ammo = 30
	Input.action_press("shoot")
	await sim_seconds(1.1)
	var bloom_gap: float = hud.crosshair.gap
	var bloom := smg.get_bloom()
	Input.action_release("shoot")
	check("a long burst opens the crosshair with the bloom", bloom == 1.0 and bloom_gap > hip_gap * 2.0, "%.1f px at full bloom vs %.1f px at rest" % [bloom_gap, hip_gap])
	await sim_seconds(0.6)
	near("and it closes again within the weapon's recovery time", hud.crosshair.gap, hip_gap, 0.6, " px")

	# ---------- recoil ----------
	await sim_seconds(0.5)
	rig.rotation.x = 0.0
	rig.trauma = 0.0
	smg.current_ammo = 30
	smg.fire_cooldown = 0.0
	Input.action_press("shoot")
	await frames(1)
	Input.action_release("shoot")
	await frames(1)
	near("one SMG round climbs the muzzle by its recoil_pitch_deg (%.2f)" % smg.stats.recoil_pitch_deg, rad_to_deg(rig.rotation.x), smg.stats.recoil_pitch_deg, 0.02, " deg")
	await sim_seconds(0.5)
	near("and the view settles back to where it was aimed", rig.rotation.x, 0.0, 0.0001, " rad")
	check("with no sideways drift left over", rig.rotation.y == 0.0)
	smg.current_ammo = 30
	Input.action_press("shoot")
	var climb := 0.0
	for i in 90:
		await physics_frame
		climb = maxf(climb, rad_to_deg(rig.rotation.x))
		if smg.current_ammo < 5:
			smg.current_ammo = 30
	Input.action_release("shoot")
	check("sustained fire climbs, but never past the weapon's recoil_max_deg (%.1f)" % smg.stats.recoil_max_deg, climb > smg.stats.recoil_max_deg * 0.8 and climb <= smg.stats.recoil_max_deg + 0.01, "%.2f deg" % climb)
	await sim_seconds(0.7)
	near("after the burst the view returns to the aim point", rig.rotation.x, 0.0, 0.0001, " rad")
	check("the pistol kicks harder per round than the SMG", pistol.stats.recoil_pitch_deg > smg.stats.recoil_pitch_deg * 2.0)
	rig.rotation.x = CameraRig.PITCH_MAX
	smg.fire_cooldown = 0.0
	smg.current_ammo = 30
	Input.action_press("shoot")
	await sim_seconds(0.3)
	Input.action_release("shoot")
	check("recoil cannot push the view past the +60 deg pitch limit", rig.rotation.x <= CameraRig.PITCH_MAX + 0.0001, "%.4f" % rig.rotation.x)
	await sim_seconds(0.6)
	rig.rotation.x = 0.0

	# ---------- the crosshair ray starts level with the player, not at the lens ----------
	var foe: BaseCharacter = foes[0]
	place(p, Vector3(-20, 0.1, -25), -90.0)
	await sim_seconds(0.4)
	var forward := -p.global_transform.basis.z
	var ray := rig.aim_ray(p.global_position + Vector3(0, p.aim_height, 0))
	check("the shot ray starts beside the player's chest, not 3 m behind at the camera", (ray[0] - p.global_position).dot(forward) > -0.05 and (ray[0] - p.camera.global_position).length() > 2.5, "%.2f m ahead of the feet" % (ray[0] - p.global_position).dot(forward))
	check("it still points exactly where the crosshair does", ray[1].is_equal_approx(p.camera.project_ray_normal(Vector2(640, 360))))
	# an enemy standing between the camera and the player's back, right in the lens's line
	place(foe, p.camera.global_position.lerp(p.global_position + p.global_transform.basis.x * CameraRig.SHOULDER.x, 0.5) * Vector3(1, 0, 1))
	await frames(3)
	smg.stats.base_spread_deg = 0.0
	smg.stats.max_spread_deg = 0.0
	smg.fire_cooldown = 0.0
	smg.current_ammo = 30
	Input.action_press("shoot")
	await frames(2)
	Input.action_release("shoot")
	check("an enemy between the lens and the player's back is not shot when the player fires forward", foe.health_component.current_hp == 100.0 and smg.current_ammo < 30, "%.0f hp" % foe.health_component.current_hp)
	place(foe, Vector3(55, 0, 30))

	# ---------- the shoulder slides in beside a wall ----------
	# back at the hip the arm's root sits CameraRig.SHOULDER.x to the right: with a wall 0.5 m to the right it would start inside it
	place(p, Vector3(17.9, 0.1, -8.0), 0.0) # facing north, the bastion's west wall (face at x = 18.4) on the right hand
	await sim_seconds(0.4)
	check("hugging a wall on the right, the camera's shoulder slides in and the lens stays on the player's side of it", p.spring_arm.position.x < 0.35 and p.camera.global_position.x < 18.4, "shoulder %.2f m, lens at x %.2f" % [p.spring_arm.position.x, p.camera.global_position.x])
	place(p, Vector3(14.0, 0.1, -25.0), 0.0)
	await sim_seconds(0.5)
	near("in the open the shoulder is back at CameraRig.SHOULDER.x", p.spring_arm.position.x, CameraRig.SHOULDER.x, 0.001, " m")

	# ---------- none of it touches the seeded RNG ----------
	place(p, Vector3(-20, 0.1, -25), -90.0)
	place(foe, p.global_position + forward * 10.0 + p.global_transform.basis.x * CameraRig.SHOULDER.x)
	foe.health_component.max_hp = 10000.0
	foe.health_component.reset()
	await sim_seconds(0.4)
	await aim_at(p, body_point(foe))
	seed(123)
	var expected := randi()
	seed(123)
	smg.current_ammo = 30
	Input.action_press("shoot") # spread is zero, so the rules draw nothing either: only presentation could
	await sim_seconds(0.6)
	Input.action_release("shoot")
	await sim_seconds(0.4)
	var got := randi()
	check("a burst with every effect on (flash, tracer, impact, recoil, hurt and step sounds) draws nothing from the global RNG", got == expected and foe.health_component.current_hp < 10000.0, "%d vs %d" % [got, expected])
