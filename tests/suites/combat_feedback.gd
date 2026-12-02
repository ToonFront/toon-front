extends "res://tests/lib/test_case.gd"
# Combat juice (post-MVP roadmap Prompt 1): the hit-marker X and its two sounds, floating damage numbers, and the
# camera trauma shake. Unit checks on each piece, then the whole chain through the player's real fire button.

const FOE_HP := 10000.0 # a punching bag: it must not die and respawn at its base mid-test
const VIEW_CENTRE := Vector2(640, 360)

## Lane juice (main's ruling 6): a hit the player DEALS shows as a number on the juice layer, in screen space. Its
## spot (the projected hit point it is drawn from) must lie within NUMBER_SPOT_PX of the target's projected point, and
## its drawn box within NUMBER_BOX_SHARE of the screen height of it (the box rises and keeps out of the aim box).
const NUMBER_SPOT_PX := 12.0
const NUMBER_BOX_SHARE := 0.10

func juice_numbers(hud: HUD) -> Array:
	var layer: Node = hud.get("juice")
	return layer.call("number_rects") if layer and layer.has_method("number_rects") else []

func juice_count(hud: HUD) -> int:
	var layer: Node = hud.get("juice")
	return int(layer.call("number_count")) if layer and layer.has_method("number_count") else 0

## The juice numbers made since `n0` sat on the layer, each as {amount, head, spot_px, box_px} against `target`
func made_numbers(hud: HUD, n0: int, target: Vector3) -> Array:
	var cam := hud.get_viewport().get_camera_3d()
	var at := cam.unproject_position(target)
	var all := juice_numbers(hud)
	return all.slice(maxi(0, all.size() - (juice_count(hud) - n0))).map(func(n: Dictionary) -> Dictionary:
		return {"amount": n.amount, "head": n.head, "spot_px": (n.anchor as Vector2).distance_to(at), "box_px": (n.rect as Rect2).get_center().distance_to(at)})

func labels() -> Array:
	return root.get_children().filter(func(n): return n is FloatingDamageLabel and not n.is_queued_for_deletion())

func rgb(c: Color) -> Vector3:
	return Vector3(c.r, c.g, c.b)

func same_rgb(a: Color, b: Color) -> bool:
	return rgb(a).distance_to(rgb(b)) < 0.01

func shot(p: Player) -> void:
	Input.action_press("shoot")
	await frames(1)
	Input.action_release("shoot")
	await frames(1)

func run() -> void:
	base_bodies() # D20: this suite measures the base body (100 HP, 6.5 m/s, the SMG)
	await boot(61)
	var hud: HUD = main_node.get_node("HUD")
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
	p.force_mouse_focus = true
	var smg: WeaponBase = p.weapons[0]
	smg.stats.base_spread_deg = 0.0
	smg.stats.max_spread_deg = 0.0
	await sim_seconds(0.3)

	# ---------- the data a hit carries ----------
	var hp := HealthComponent.new()
	root.add_child(hp)
	check("a fresh health component has no hit point", not hp.last_hit_position.is_finite())
	hp.take_damage(10.0, false, null, Vector3(1, 2, 3))
	check("take_damage remembers where the hit landed", hp.last_hit_position == Vector3(1, 2, 3))
	hp.take_damage(5.0, false, null)
	check("a hit without a point (a burn tick) clears it", not hp.last_hit_position.is_finite())
	hp.free()

	var lone := lone_character(BaseCharacter.Team.RED, Vector3(0, 0, 80))
	var torso: HitBox = lone.get_node("HitBoxes/TorsoHitBox")
	torso.receive_damage(7.0, null, Vector3(4, 5, 6))
	check("a hitbox hands the hit point on to the health component", lone.health_component.last_hit_position == Vector3(4, 5, 6))
	var before := labels().size()
	lone.health_component.take_damage(5.0, false, null, Vector3(0, 1, 80))
	check("damage between two non-player units shows no number (ten units firing would bury the screen)", labels().size() == before)
	lone.queue_free()

	# ---------- floating damage label ----------
	var base := Vector3(0, 1, 90)
	var normal := FloatingDamageLabel.spawn(self, base, 12.0, false)
	var head := FloatingDamageLabel.spawn(self, base, 18.0, true)
	check("a body-hit number reads 12, white", normal.text == "12" and same_rgb(normal.modulate, FloatingDamageLabel.NORMAL_COLOR) and normal.modulate.a == 1.0, "%s %s" % [normal.text, normal.modulate])
	check("a headshot number reads 18!, gold, bigger", head.text == "18!" and same_rgb(head.modulate, FloatingDamageLabel.HEADSHOT_COLOR) and head.font_size > normal.font_size, "%s %s size %d/%d" % [head.text, head.modulate, head.font_size, normal.font_size])
	check("gold is gold: strong red and green, little blue", head.modulate.r > 0.9 and head.modulate.g > 0.7 and head.modulate.b < 0.3)
	check("the number faces the camera and shows through walls", normal.billboard == BaseMaterial3D.BILLBOARD_ENABLED and normal.no_depth_test and normal.fixed_size)
	var frac := FloatingDamageLabel.spawn(self, base, 2.5, false)
	var tiny := FloatingDamageLabel.spawn(self, base, 0.2, false)
	check("2.5 damage rounds to 3 and a sliver still reads 1, never 0", frac.text == "3" and tiny.text == "1", "%s / %s" % [frac.text, tiny.text])
	tiny.queue_free()
	frac.queue_free()
	await sim_seconds(0.3)
	var rise := normal.position.y - base.y
	between("half-way (0.3 s) the number has risen most of the way up (quad ease-out)", rise, 0.55, 0.9, " m")
	between("and is half faded", normal.modulate.a, 0.5, 0.95)
	check("the outline fades with the text", normal.outline_modulate.a < 0.95 and normal.outline_modulate.a > 0.0, "%.2f" % normal.outline_modulate.a)
	await sim_seconds(0.27)
	check("still alive just before the 0.6 s are up", is_instance_valid(normal) and not normal.is_queued_for_deletion())
	near("by then it has risen the full 1 m", normal.position.y - base.y, 1.0, 0.05, " m")
	await sim_seconds(0.15)
	check("both numbers free themselves after 0.6 s", not is_instance_valid(normal) and not is_instance_valid(head))
	check("no stray labels are left in the tree", labels().is_empty(), str(labels().size()))

	# ---------- hit marker ----------
	var marker: HitMarker = hud.hit_marker
	check("the hit marker is hidden until a hit", marker.modulate.a == 0.0)
	check("it sits at the screen centre with no size of its own", marker.get_global_rect().position.distance_to(VIEW_CENTRE) < 1.0 and marker.size == Vector2.ZERO, "%s %s" % [marker.get_global_rect(), marker.size])
	check("and ignores the mouse like the rest of the HUD", marker.mouse_filter == Control.MOUSE_FILTER_IGNORE)
	check("a headshot X is larger, thicker and slower than a body X", HitMarker.HEAD_OUTER > HitMarker.BODY_OUTER and HitMarker.HEAD_WIDTH > HitMarker.BODY_WIDTH and HitMarker.HEAD_SECONDS > HitMarker.BODY_SECONDS and HitMarker.HEAD_POP > HitMarker.BODY_POP)
	check("body X is white, headshot X is red", same_rgb(HitMarker.BODY_COLOR, Color.WHITE) and HitMarker.HEAD_COLOR.r > 0.9 and HitMarker.HEAD_COLOR.g < 0.3 and HitMarker.HEAD_COLOR.b < 0.3)
	marker.flash(false)
	check("a body flash pops: full opacity, scaled up, not a headshot", marker.modulate.a == 1.0 and marker.scale.x > 1.0 and not marker.is_headshot, "%.2f %s" % [marker.modulate.a, marker.scale])
	await sim_seconds(0.05)
	check("it holds for the first third", marker.modulate.a > 0.9, "%.2f" % marker.modulate.a)
	near("and has settled to normal size by 0.09 s", marker.scale.x, 1.0, 0.05)
	await sim_seconds(HitMarker.BODY_SECONDS)
	check("the body X is gone after %.2f s" % HitMarker.BODY_SECONDS, marker.modulate.a < 0.02, "%.2f" % marker.modulate.a)
	marker.flash(true)
	check("a headshot flash is red and bigger", marker.is_headshot and marker.scale.x > HitMarker.BODY_POP)
	await sim_seconds(HitMarker.BODY_SECONDS + 0.04)
	check("a headshot X outlasts the body X", marker.modulate.a > 0.2, "%.2f" % marker.modulate.a)
	marker.flash(false)
	check("a second hit mid-flash restarts at full strength", marker.modulate.a == 1.0 and not marker.is_headshot)
	await sim_seconds(0.5)
	check("and still fades out cleanly", marker.modulate.a < 0.02 and marker.scale.is_equal_approx(Vector2.ONE), "%.2f %s" % [marker.modulate.a, marker.scale])

	# ---------- hit sounds ----------
	check("the HUD owns a tick player and a ping player with their own streams", hud.tick_player.stream == HUD.SFX_HIT_TICK and hud.ping_player.stream == HUD.SFX_HIT_PING and hud.tick_player != hud.ping_player)
	check("the hit sounds sit under the master level (the ping is the louder one)", hud.tick_player.volume_db < 0.0 and hud.ping_player.volume_db < 0.0 and hud.ping_player.volume_db > hud.tick_player.volume_db)
	hud.show_hit_marker(false)
	check("a body hit plays the tick and flashes the white X", hud.tick_player.playing and not hud.ping_player.playing and not marker.is_headshot)
	hud.tick_player.stop()
	hud.show_hit_marker(true)
	check("a headshot plays the ping and flashes the red X", hud.ping_player.playing and not hud.tick_player.playing and marker.is_headshot)
	hud.ping_player.stop()
	await sim_seconds(0.5)

	# ---------- the chain through the real fire button ----------
	var f := -p.global_transform.basis.z
	var r := p.global_transform.basis.x
	var foe: BaseCharacter = foes[0]
	foe.health_component.max_hp = FOE_HP
	foe.health_component.reset()
	place(foe, p.global_position + f * 12.0 + r * CameraRig.SHOULDER.x)
	smg.current_ammo = 30
	smg.fire_cooldown = 0.0
	await frames(3)
	var hits: Array = []
	p.enemy_hit.connect(func(is_head: bool): hits.append(is_head))
	var foe_head := head_point(foe)
	var foe_torso := body_point(foe)

	# crosshair on the head (the skin decides how high that is; level aim is chest height on a human-sized skin)
	await aim_at(p, foe_head)
	p.camera_pivot.trauma = 0.0
	var n0 := juice_count(hud)
	await shot(p)
	check("a shot with the crosshair on the head hits the head: enemy_hit(true), once", hits == [true], str(hits))
	check("the HUD marker answers with the red X and the ping", marker.is_headshot and marker.modulate.a > 0.5 and hud.ping_player.playing, "head=%s a=%.2f" % [marker.is_headshot, marker.modulate.a])
	var h := hud.get_viewport().get_visible_rect().size.y
	var made := made_numbers(hud, n0, foe_head)
	var head_txt := "%d!" % int(smg.stats.damage_head)
	var torso_txt := "%d" % int(smg.stats.damage_torso)
	check("one number appears for the player's hit: %s, a headshot (the SMG's head damage; juice layer)" % head_txt, made.size() == 1 and made[0].amount == int(smg.stats.damage_head) and made[0].head, str(made))
	check("it shows where the bullet landed, on the head: spot within %.0f px, box within %.0f %% of the height" % [NUMBER_SPOT_PX, NUMBER_BOX_SHARE * 100.0], made.size() == 1 and made[0].spot_px <= NUMBER_SPOT_PX and made[0].box_px <= NUMBER_BOX_SHARE * h, str(made))
	check("one shot adds firing trauma (%.1f, minus two frames of decay)" % CameraRig.TRAUMA_PER_SHOT, p.camera_pivot.trauma > 0.1 and p.camera_pivot.trauma <= CameraRig.TRAUMA_PER_SHOT, "%.3f" % p.camera_pivot.trauma)
	await sim_seconds(0.7)

	# aim a little lower: the torso
	hits.clear()
	await aim_at(p, foe_torso)
	smg.fire_cooldown = 0.0
	n0 = juice_count(hud)
	await shot(p)
	check("aiming lower hits the torso: enemy_hit(false)", hits == [false], str(hits))
	check("the HUD marker answers with the white X and the tick", not marker.is_headshot and hud.tick_player.playing)
	made = made_numbers(hud, n0, foe_torso)
	var head_px := hud.get_viewport().get_camera_3d().unproject_position(foe_head).distance_to(hud.get_viewport().get_camera_3d().unproject_position(foe_torso))
	check("the torso number is %s, not a headshot (the SMG's torso damage; juice layer)" % torso_txt, made.size() == 1 and made[0].amount == int(smg.stats.damage_torso) and not made[0].head, str(made))
	check("it shows on the torso, not the head: spot within %.0f px of the torso point (the head is %.0f px away)" % [NUMBER_SPOT_PX, head_px], made.size() == 1 and made[0].spot_px <= NUMBER_SPOT_PX and made[0].spot_px < head_px * 0.5 and made[0].box_px <= NUMBER_BOX_SHARE * h, str(made))
	await sim_seconds(0.7)

	# a miss: sky
	hits.clear()
	p.camera_pivot.rotation.x = 0.4
	await frames(2)
	smg.fire_cooldown = 0.0
	n0 = labels().size()
	p.camera_pivot.trauma = 0.0
	await shot(p)
	check("a shot into the sky is no hit: no marker signal, no number", hits.is_empty() and labels().size() == n0)
	check("but the gun still kicks the camera", p.camera_pivot.trauma > 0.1, "%.3f" % p.camera_pivot.trauma)
	await sim_seconds(0.5)

	# a teammate in the lane is passed through: no marker
	hits.clear()
	foe.health_component.reset()
	place(foe, Vector3(55, 0, 28))
	place(mates[0], p.global_position + f * 10.0 + r * CameraRig.SHOULDER.x)
	p.camera_pivot.rotation.x = 0.0
	await frames(3)
	smg.fire_cooldown = 0.0
	n0 = labels().size()
	await shot(p)
	check("a teammate in the line of fire shows no marker and no number", hits.is_empty() and labels().size() == n0 and mates[0].health_component.current_hp == 100.0)
	place(mates[0], Vector3(55, 0, 10))
	place(foe, p.global_position + f * 12.0 + r * CameraRig.SHOULDER.x)
	await frames(3)

	# the weapon reports what it dealt
	smg.fire_cooldown = 0.0
	var res_head: Dictionary = smg.fire(p.camera.global_position, (foe_head - p.camera.global_position).normalized(), false, p)
	smg.fire_cooldown = 0.0
	var res_body: Dictionary = smg.fire(p.camera.global_position, (foe_torso - p.camera.global_position).normalized(), false, p)
	smg.fire_cooldown = 0.0
	var res_sky: Dictionary = smg.fire(p.camera.global_position, Vector3.UP, false, p)
	check("fire() reports damage: %s head, %s torso (the SMG's sheet), 0 for a miss" % [head_txt.trim_suffix("!"), torso_txt], res_head.get("damage") == smg.stats.damage_head and res_body.get("damage") == smg.stats.damage_torso and res_sky.get("damage") == 0.0, "%s / %s / %s" % [res_head.get("damage"), res_body.get("damage"), res_sky.get("damage")])
	await sim_seconds(0.7)

	# ---------- numbers for hits the player takes, and for burn ticks ----------
	var shooter: BaseCharacter = foes[1]
	place(shooter, p.global_position + f * 10.0)
	await frames(2)
	var rifle: WeaponBase = shooter.current_weapon
	rifle.stats.base_spread_deg = 0.0
	rifle.stats.max_spread_deg = 0.0
	var chest: Vector3 = p.global_position + Vector3(0, 0.9, 0)
	var muzzle: Vector3 = shooter.global_position + Vector3(0, 1.2, 0)
	p.camera_pivot.trauma = 0.0
	n0 = labels().size()
	rifle.fire_cooldown = 0.0
	var taken: Dictionary = rifle.fire(muzzle, (chest - muzzle).normalized(), false, shooter)
	await frames(1)
	made = labels().slice(n0)
	check("a bot hitting the player makes a number at the hit (the player sees what they take)", taken.get("damage", 0.0) > 0.0 and made.size() == 1 and made[0].position.distance_to(chest) < 0.5, "%s labels, damage %s" % [made.size(), taken.get("damage")])
	check("it carries the damage dealt", made.size() == 1 and made[0].text.begins_with(str(int(taken.get("damage", 0.0)))), str(made.map(func(l): return l.text)))
	var after_hit := p.camera_pivot.trauma
	check("a hit on the player kicks the camera harder than a shot: at least %.2f trauma" % CameraRig.DAMAGE_TRAUMA_MIN, after_hit >= CameraRig.DAMAGE_TRAUMA_MIN - 0.03, "%.3f" % after_hit)
	await sim_seconds(0.7)

	# burn tick on an enemy the player set alight: no hit point, so the number floats above the head
	foe.health_component.reset()
	foe.apply_burn_debuff(p)
	n0 = juice_count(hud)
	var labels0 := labels().size()
	foe.process_abilities_and_buffs(BaseCharacter.BURN_TICK_INTERVAL)
	made = made_numbers(hud, n0, foe.global_position + Vector3(0, BaseCharacter.DAMAGE_LABEL_HEIGHT, 0))
	check("a burn tick the player caused shows a small number above the head (juice layer, spot within %.0f px; no 3D label)" % NUMBER_SPOT_PX, made.size() == 1 and made[0].amount == 3 and not made[0].head and made[0].spot_px <= NUMBER_SPOT_PX and labels().size() == labels0, str(made))
	foe.burn_ticks_remaining = 0
	await sim_seconds(0.7)
	var stranger := Node.new()
	foe.health_component.take_damage(4.0, false, stranger)
	check("damage from a plain Node attacker (not a unit) is handled without a number or a crash", labels().is_empty())
	stranger.free()

	# ---------- camera shake ----------
	check("at rest the camera is perfectly still", p.camera.rotation == Vector3.ZERO and p.camera.h_offset == 0.0 and p.camera.v_offset == 0.0)
	p.camera_pivot.rotation.x = 0.0
	p.camera_pivot.trauma = 0.0
	smg.current_ammo = 30
	smg.fire_cooldown = 0.0
	Input.action_press("shoot")
	var peak_trauma := 0.0
	var peak_fire_angle := 0.0
	var peak_labels := 0
	var moved := false
	for i in 72:
		await frames(1)
		peak_trauma = maxf(peak_trauma, p.camera_pivot.trauma)
		peak_fire_angle = maxf(peak_fire_angle, maxf(absf(p.camera.rotation.x), maxf(absf(p.camera.rotation.y), absf(p.camera.rotation.z))))
		peak_labels = maxi(peak_labels, labels().size() + juice_count(hud)) # lane juice: dealt numbers live on the juice layer
		moved = moved or p.camera.rotation != Vector3.ZERO
		if smg.current_ammo < 5:
			smg.current_ammo = 30
	Input.action_release("shoot")
	metric("peak_trauma_full_auto", peak_trauma)
	metric("peak_camera_angle_full_auto_deg", rad_to_deg(peak_fire_angle))
	metric("peak_labels_alive_full_auto", peak_labels)
	check("full-auto fire builds a rumble but stops at the cap (%.1f)" % CameraRig.SHOT_TRAUMA_CAP, peak_trauma > 0.3 and peak_trauma <= CameraRig.SHOT_TRAUMA_CAP + 0.001, "%.3f" % peak_trauma)
	check("the camera really moves while firing", moved and peak_fire_angle > 0.0)
	var fire_limit := deg_to_rad(CameraRig.SHAKE_MAX_ANGLE_DEG) * CameraRig.SHOT_TRAUMA_CAP * CameraRig.SHOT_TRAUMA_CAP
	check("and the firing rumble stays subtle (at most %.1f deg on any axis)" % rad_to_deg(fire_limit), peak_fire_angle <= fire_limit + 0.0001, "%.2f deg" % rad_to_deg(peak_fire_angle))
	check("a 10 round/s stream of numbers stays small: at most 8 alive at once", peak_labels <= 8, str(peak_labels))
	await sim_seconds(0.9)
	check("when the firing stops the camera settles to exactly rest", p.camera_pivot.trauma == 0.0 and p.camera.rotation == Vector3.ZERO and p.camera.h_offset == 0.0 and p.camera.v_offset == 0.0, "trauma %.3f rot %s" % [p.camera_pivot.trauma, p.camera.rotation])

	p.health_component.reset()
	p.health_component.take_damage(12.0, false, null)
	check("taking 12 damage jolts the camera (trauma %.2f-%.2f)" % [CameraRig.DAMAGE_TRAUMA_MIN, CameraRig.DAMAGE_TRAUMA_MAX], p.camera_pivot.trauma >= CameraRig.DAMAGE_TRAUMA_MIN and p.camera_pivot.trauma <= CameraRig.DAMAGE_TRAUMA_MAX, "%.3f" % p.camera_pivot.trauma)
	var peak_hit_angle := 0.0
	var peak_offset := 0.0
	# Three hits, not one: the shake is noise, and a single 0.4 s sample can catch it near a zero crossing
	for hit_no in 3:
		if hit_no > 0:
			await sim_seconds(0.6)
			p.health_component.reset()
			p.health_component.take_damage(12.0, false, null)
		for i in 20:
			await frames(1)
			peak_hit_angle = maxf(peak_hit_angle, maxf(absf(p.camera.rotation.x), maxf(absf(p.camera.rotation.y), absf(p.camera.rotation.z))))
			peak_offset = maxf(peak_offset, maxf(absf(p.camera.h_offset), absf(p.camera.v_offset)))
	metric("peak_camera_angle_after_12_damage_deg", rad_to_deg(peak_hit_angle))
	check("a hit shakes more than the gun does", peak_hit_angle > peak_fire_angle, "%.2f vs %.2f deg" % [rad_to_deg(peak_hit_angle), rad_to_deg(peak_fire_angle)])
	check("the shake never exceeds its design limit (%.0f deg, %.2f m)" % [CameraRig.SHAKE_MAX_ANGLE_DEG, CameraRig.SHAKE_MAX_OFFSET_M], peak_hit_angle <= deg_to_rad(CameraRig.SHAKE_MAX_ANGLE_DEG) and peak_offset <= CameraRig.SHAKE_MAX_OFFSET_M, "%.2f deg, %.3f m" % [rad_to_deg(peak_hit_angle), peak_offset])
	check("the offset moves too, not only the angle", peak_offset > 0.0005, "%.4f m" % peak_offset)
	await sim_seconds(1.0)
	check("a single hit is over inside a second", p.camera_pivot.trauma == 0.0 and p.camera.rotation == Vector3.ZERO)

	p.camera_pivot.add_trauma(5.0)
	check("trauma is capped at 1", p.camera_pivot.trauma == 1.0)
	p.camera_pivot.add_trauma(-5.0)
	check("and never drops below 0", p.camera_pivot.trauma == 0.0)
	p.health_component.reset()
	p.health_component.take_damage(1000.0, false, null)
	check("a huge hit tops out at %.1f, not at 1 (no screen-wrecking jolt from a death blow)" % CameraRig.DAMAGE_TRAUMA_MAX, p.camera_pivot.trauma <= CameraRig.DAMAGE_TRAUMA_MAX + 0.001, "%.3f" % p.camera_pivot.trauma)
	await sim_seconds(1.2)
	p.health_component.reset()

	# the shake must not use the seeded global RNG (a seeded match would shift)
	seed(99)
	var expected := randi()
	seed(99)
	p.camera_pivot.add_trauma(1.0)
	await frames(40)
	var got := randi()
	check("the shake draws nothing from the global RNG (seeded matches stay reproducible)", got == expected, "%d vs %d" % [got, expected])

	# ---------- respawn and leaks ----------
	await sim_seconds(1.0)
	var nodes_before := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	for i in 60:
		FloatingDamageLabel.spawn(self, Vector3(0, 1, 90), 10.0, i % 5 == 0)
	check("sixty labels at once exist", labels().size() == 60, str(labels().size()))
	await sim_seconds(0.8)
	var nodes_after := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	check("and every one is freed again (no node leak)", labels().is_empty() and absf(nodes_after - nodes_before) < 3.0, "%d -> %d nodes" % [nodes_before, nodes_after])
	p.health_component.take_damage(1000.0, false, foes[2])
	await sim_seconds(gm.respawn_time_left(p) + 0.5)
	hits.clear()
	foe.health_component.reset()
	place(p, Vector3(-20, 0.1, -25), -90.0)
	place(foe, p.global_position + p.global_transform.basis.x * CameraRig.SHOULDER.x - p.global_transform.basis.z * 12.0)
	await sim_seconds(0.3)
	await aim_at(p, body_point(foe))
	smg.fire_cooldown = 0.0
	await shot(p)
	check("after dying and respawning the same player still lands hit markers", hits.size() == 1 and marker.modulate.a > 0.2, "%s a=%.2f" % [hits, marker.modulate.a])
	check("the match HUD is wired to exactly one player listener", p.enemy_hit.get_connections().size() == 2, str(p.enemy_hit.get_connections().size()))
