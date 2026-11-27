extends "res://tests/lib/test_case.gd"
# Touch controls and aim assist: the input seam, the touch layer's fingers and layout, and the three parts of the
# assist (friction, adhesion, aim pull) with the rules that keep it honest: enemies in sight only, nothing while
# the thumbs are still, never the mouse, never a shot the player did not fire.

var p: Player = null
var touch: TouchControls = null
var cfg: AimAssistConfig = null

func finger(index: int, at: Vector2, pressed: bool) -> void:
	var ev := InputEventScreenTouch.new()
	ev.index = index
	ev.position = at
	ev.pressed = pressed
	Input.parse_input_event(ev)

func drag(index: int, at: Vector2, relative: Vector2) -> void:
	var ev := InputEventScreenDrag.new()
	ev.index = index
	ev.position = at
	ev.relative = relative
	Input.parse_input_event(ev)

func mouse_move(relative: Vector2) -> void:
	var ev := InputEventMouseMotion.new()
	ev.relative = relative
	Input.parse_input_event(ev)

# Stands a unit somewhere, facing the player, with its own logic off
func stand(unit: BaseCharacter, at: Vector3) -> void:
	place(unit, at)
	unit.health_component.reset()

# Turns the player's view until the crosshair is on a unit's body point (plus an offset to the left, in degrees)
func aim_at_unit(unit: BaseCharacter, off_deg: float = 0.0) -> void:
	for i in 4:
		var local: Vector3 = p.camera.global_transform.affine_inverse() * (unit.global_position + Vector3(0.0, unit.aim_height, 0.0))
		p.look(atan2(-local.x, -local.z), atan2(local.y, -local.z))
		await frames(1)
	p.look(deg_to_rad(off_deg), 0.0)
	await frames(2)

func view() -> Vector2:
	return Vector2(p.rotation.y, p.camera_pivot.rotation.x)

func run() -> void:
	base_bodies() # D20: this suite measures the base body (100 HP, 6.5 m/s, the SMG)
	await boot(31)
	await freeze_ai()
	p = player()
	touch = main_node.get_node("TouchControls")
	cfg = p.aim_assist.config
	p.set_physics_process(true)
	var reds := team_units(BaseCharacter.Team.RED)
	var blues := team_units(BaseCharacter.Team.BLUE).filter(func(c): return c != p)
	# everybody out of the way; the lane north of the hill is open, level ground
	for i in reds.size():
		stand(reds[i], Vector3(60.0 + i * 3.0, 0.05, 20.0))
	for i in blues.size():
		stand(blues[i], Vector3(-60.0 - i * 3.0, 0.05, 20.0))
	var home := Vector3(-8.0, 0.05, -28.0)
	place(p, home, -90.0) # facing +X, along the lane
	var foe: BaseCharacter = reds[0]
	var other: BaseCharacter = reds[1]
	var mate: BaseCharacter = blues[0]
	stand(foe, home + Vector3(15.0, 0.0, 0.0))
	await sim_seconds(0.5)
	var space := root.get_world_3d().direct_space_state
	check("the test lane is clear: nothing stands between the player and the enemy 15 m ahead",
		space.intersect_ray(PhysicsRayQueryParameters3D.create(p.camera.global_position, foe.global_position + Vector3(0, foe.aim_height, 0), 1)).is_empty())

	# ---------- mouse play: no touch layer, no assist, the same view as before ----------
	check("with no finger on the screen the touch layer is hidden and the assist is off", not touch.visible and not touch.active and not p.touch.active and not p.aim_assist.enabled and p.aim_assist.target == null)
	await aim_at_unit(foe)
	p.force_mouse_focus = true
	var before := view()
	var turn: float = p.mouse_sensitivity * GameSettings.sensitivity_scale * p.camera_pivot.look_scale()
	var moves: Array[Vector2] = [Vector2(40, -12), Vector2(-25, 30), Vector2(7, 3), Vector2(-90, -41), Vector2(63, 18)]
	var expect := before
	for move in moves:
		mouse_move(move)
		expect = Vector2(expect.x - move.x * turn, clampf(expect.y - move.y * turn, CameraRig.PITCH_MIN, CameraRig.PITCH_MAX))
		await frames(1)
	await frames(3)
	check("assist off = today's behaviour: a scripted mouse look across an enemy ends at exactly the yaw and pitch the old formula gives",
		is_equal_approx(view().x, expect.x) and is_equal_approx(view().y, expect.y) and p.aim_assist.target == null and p.aim_assist.rays_last_update == 0,
		"yaw %.6f (want %.6f), pitch %.6f (want %.6f)" % [view().x, expect.x, view().y, expect.y])
	p.force_mouse_focus = false

	# ---------- the layout: a desktop window, a phone app, and a phone's browser (wide, short, DPI unknown) ----------
	# The canvas is 720 units high and as wide as the screen's shape makes it. The HUD's fixed parts, in canvas
	# units: the score at the top centre, the kill feed top right, the ammo readout bottom right.
	var circle_hits := func(c: Vector2, r: float, rect: Rect2) -> bool:
		return c.distance_to(Vector2(clampf(c.x, rect.position.x, rect.end.x), clampf(c.y, rect.position.y, rect.end.y))) < r
	for screen: Array in [["1280 x 720", Rect2(0, 0, 1280, 720), TouchControls.canvas_per_mm(160.0, 1.0), true],
			["a 2400 x 1080 phone at 420 dpi with a notch inset", Rect2(60, 0, 1500, 720), TouchControls.canvas_per_mm(420.0, 1.5), true],
			["a 1940 x 665 phone browser (aspect 2.9, DPI not to be trusted)", Rect2(0, 0, 2100, 720), TouchControls.canvas_per_mm(96.0, 0.92), false]]:
		var safe: Rect2 = screen[1]
		var mm: float = screen[2]
		var laid := TouchControls.layout(safe, mm, cfg, screen[3])
		var hud_rects := {"the score": Rect2(safe.get_center().x - 270.0, 0.0, 540.0, 115.0), "the kill feed": Rect2(safe.end.x - 270.0, 0.0, 270.0, 135.0), "the ammo readout": Rect2(safe.end.x - 235.0, 720.0 - 92.0, 235.0, 92.0)}
		var outside := []
		var touching := []
		var high := []
		var over_hud := []
		var too_big := []
		var too_small := []
		for key: StringName in laid:
			var c: Vector2 = laid[key]["centre"]
			var r: float = laid[key]["radius"]
			if c.x - r < safe.position.x + 8.0 or c.y - r < safe.position.y + 8.0 or c.x + r > safe.end.x - 8.0 or c.y + r > safe.end.y - 8.0:
				outside.append(key)
			var share := r * 2.0 / minf(safe.size.x, safe.size.y)
			if share > (TouchControls.FIRE_MAX_SHARE if key == &"fire" else TouchControls.BUTTON_MAX_SHARE) + 0.0001:
				too_big.append("%s %.0f %%" % [key, share * 100.0])
			# 9 mm on the glass where the DPI is known, unless the share of the short side is the smaller limit
			if screen[3] and r * 2.0 / mm < AimAssistConfig.MIN_CONTROL_MM - 0.01 and share < (TouchControls.FIRE_MAX_SHARE if key == &"fire" else TouchControls.BUTTON_MAX_SHARE) - 0.0001:
				too_small.append("%s %.1f mm" % [key, r * 2.0 / mm])
			if key != &"pause" and c.y < safe.position.y + safe.size.y * 0.45:
				high.append("%s at %.0f %%" % [key, (c.y - safe.position.y) / safe.size.y * 100.0])
			for what: String in hud_rects:
				if circle_hits.call(c, r, hud_rects[what]):
					over_hud.append("%s over %s" % [key, what])
			for key2: StringName in laid:
				if key < key2 and c.distance_to(laid[key2]["centre"]) < r + (laid[key2]["radius"] as float):
					touching.append("%s/%s" % [key, key2])
		var fire_c: Vector2 = laid[&"fire"]["centre"]
		var fire_up := (safe.end.y - fire_c.y) / safe.size.y
		check("layout at %s: all %d controls inside the safe area by 8 units, none overlapping, none larger than its share of the short side (FIRE 17 %%, others 12 %%), none under 9 mm unless that share is the limit" % [screen[0], laid.size()],
			laid.size() == TouchControls.BUTTONS.size() and outside.is_empty() and touching.is_empty() and too_big.is_empty() and too_small.is_empty(),
			"outside %s, overlapping %s, too big %s, too small %s; FIRE is %.0f %% of the short side, the others %.0f %%" % [str(outside), str(touching), str(too_big), str(too_small),
			(laid[&"fire"]["radius"] as float) * 200.0 / minf(safe.size.x, safe.size.y), (laid[&"aim"]["radius"] as float) * 200.0 / minf(safe.size.x, safe.size.y)])
		check("layout at %s: FIRE is in the bottom right corner (its centre 20 to 35 %% up from the bottom edge), and every button's centre is in the lower 55 %% of the height" % screen[0],
			fire_c.x > safe.position.x + safe.size.x * 0.75 and fire_up >= 0.2 and fire_up <= 0.35 and high.is_empty(), "FIRE centre %.0f %% up, %.0f %% across; too high: %s" % [fire_up * 100.0, (fire_c.x - safe.position.x) / safe.size.x * 100.0, str(high)])
		check("layout at %s: no button stands over the score, the kill feed or the ammo readout" % screen[0], over_hud.is_empty(), str(over_hud))
	check("a browser's DPI is not believed, nor a number no panel has; a phone app's is", not TouchControls.dpi_is_believable(288.0, true) and not TouchControls.dpi_is_believable(72.0, false) and TouchControls.dpi_is_believable(420.0, false))
	check("small screens get a larger HUD and controls; the 3D render scale is a tunable that changes nothing by default",
		TouchControls.ui_scale_for(65.0, cfg) > 1.0 and TouchControls.ui_scale_for(150.0, cfg) == 1.0 and cfg.touch_render_scale == 1.0)

	# ---------- the look response and the stick ----------
	var slow := TouchControls.look_response(Vector2(1, 0), 10.0, cfg)
	var fast := TouchControls.look_response(Vector2(1, 0), 500.0, cfg)
	var biggest_step := 0.0
	var last := slow.x
	var rising := true
	for speed in range(10, 501, 5):
		var now := TouchControls.look_response(Vector2(1, 0), float(speed), cfg).x
		biggest_step = maxf(biggest_step, absf(now - last) / absf(slow.x))
		rising = rising and absf(now) >= absf(last) - 0.000001
		last = now
	check("the look response is precise when slow and fast when flicked, with no jump between (a drag to the right turns right)", slow.x < 0.0 and absf(fast.x) > absf(slow.x) * 2.0 and rising and biggest_step < 0.08,
		"1 mm at 10 mm/s turns %.2f deg, at 500 mm/s %.2f deg; largest step between samples %.1f %% of the slow turn" % [rad_to_deg(absf(slow.x)), rad_to_deg(absf(fast.x)), biggest_step * 100.0])
	check("the move stick has a dead zone, then runs to full deflection at its radius and no further",
		TouchControls.stick_response(Vector2(cfg.stick_radius_mm * cfg.stick_dead_zone * 0.9, 0), cfg) == Vector2.ZERO and is_equal_approx(TouchControls.stick_response(Vector2(0, -cfg.stick_radius_mm), cfg).length(), 1.0)
		and is_equal_approx(TouchControls.stick_response(Vector2(cfg.stick_radius_mm * 3.0, 0), cfg).length(), 1.0) and TouchControls.stick_response(Vector2(0, -cfg.stick_radius_mm * 0.6), cfg).y < 0.0)

	# ---------- fingers: move, look and fire at the same time ----------
	stand(foe, Vector3(60.0, 0.05, 26.0)) # nothing in the crosshair: the fingers are measured without the assist
	await frames(2)
	finger(0, Vector2(220, 520), true)
	await frames(2)
	check("the first finger on the screen shows the touch layer and switches the player to touch", touch.visible and touch.active and p.touch.active and touch.held_by(0) == &"move")
	var mm_now: float = touch.get("_mm")
	drag(0, Vector2(220, 520 - cfg.stick_radius_mm * mm_now), Vector2(0, -cfg.stick_radius_mm * mm_now))
	var fire_at: Vector2 = touch.controls[&"fire"]["centre"]
	finger(1, fire_at, true)
	await frames(2)
	var yaw0 := p.rotation.y
	var ammo0: int = p.current_weapon.current_ammo
	var pos0 := p.global_position
	for i in 20:
		drag(1, fire_at + Vector2(4.0 * (i + 1), 0.0), Vector2(4.0, 0.0))
		await frames(1)
	var moved := Vector2(p.global_position.x - pos0.x, p.global_position.z - pos0.z).length()
	check("move + look + fire at once: the stick runs the unit, the fire finger turns the view while it holds the trigger, and rounds leave the gun",
		is_equal_approx(p.touch.move.length(), 1.0) and moved > 1.0 and p.rotation.y < yaw0 - 0.05 and p.touch.fire_held and p.current_weapon.current_ammo < ammo0 and touch.held_by(1) == &"fire",
		"ran %.1f m, turned %.1f deg, fired %d rounds" % [moved, rad_to_deg(yaw0 - p.rotation.y), ammo0 - p.current_weapon.current_ammo])
	check("a finger that has slid off the fire button still holds the trigger (fire and drag), until it lifts", fire_at.distance_to(fire_at + Vector2(80, 0)) > (touch.controls[&"fire"]["radius"] as float) and p.touch.fire_held)
	finger(0, Vector2(220, 480), false)
	await frames(2)
	check("lifting the move finger stops the unit's stick and does not release the trigger", p.touch.move == Vector2.ZERO and p.touch.fire_held and touch.held_by(1) == &"fire" and touch.held_by(0) == &"")
	finger(1, fire_at + Vector2(80, 0), false)
	await frames(2)
	var ammo1: int = p.current_weapon.current_ammo
	await sim_seconds(0.5)
	check("lifting the fire finger stops the fire: no round leaves the gun without a finger on the trigger", not p.touch.fire_held and p.current_weapon.current_ammo == ammo1)
	# look by dragging open glass on the right, a second finger there does nothing, buttons are one-shot or a toggle
	finger(2, Vector2(900, 300), true)
	finger(3, Vector2(1000, 250), true)
	await frames(1)
	var yaw1 := p.rotation.y
	drag(2, Vector2(880, 300), Vector2(-20, 0))
	drag(3, Vector2(1030, 250), Vector2(30, 0))
	await frames(2) # the layer turns once a frame, from all of that frame's drags
	check("a drag on open glass on the right looks (left drag turns left); a second finger there is ignored", touch.held_by(2) == &"look" and touch.held_by(3) == &"" and p.rotation.y > yaw1)
	finger(2, Vector2(880, 300), false)
	finger(3, Vector2(1030, 250), false)
	# the web export sends a drag's `relative` from a slot shared between fingers: with two thumbs down a small
	# move arrives as a jump. The layer must turn by the finger's own travel.
	finger(0, Vector2(220, 520), true)
	finger(2, Vector2(900, 300), true)
	await frames(2)
	var yaw_a := p.rotation.y
	drag(2, Vector2(890, 300), Vector2(-680, -220)) # 10 units of real travel, a bogus step
	await frames(2)
	var turn_bogus := absf(p.rotation.y - yaw_a)
	yaw_a = p.rotation.y
	drag(2, Vector2(880, 300), Vector2(-10, 0)) # the same travel, an honest step
	await frames(2)
	var turn_honest := absf(p.rotation.y - yaw_a)
	check("two fingers down: a look drag turns by the finger's own travel, whatever step the event reports (the web export's shared slot)",
		turn_honest > 0.0 and absf(turn_bogus - turn_honest) < turn_honest * 0.05, "bogus step turned %.2f deg, honest step %.2f deg" % [rad_to_deg(turn_bogus), rad_to_deg(turn_honest)])
	# feature kits: the ability hints are the role's E and Q cells (RoleLayer); the + and B buttons show the role's icon text
	var kit_st: RoleState = Roles.assign(p, &"cook")
	await frames(2)
	var layer := main_node.get_node("RoleLayer")
	var texts := [layer.gadget_label.text, layer.moment_label.text]
	var want := ["[%s] %s" % [touch.label_of(&"bandage"), kit_st.role.gadget.display_name], "[%s] " % touch.label_of(&"blazing")]
	var keys := [AccessInput.label_of(AccessInput.binding_of(&"ability_bandage")), AccessInput.label_of(AccessInput.binding_of(&"ability_blazing"))]
	check("on touch the ability hints name the touch buttons, not keyboard keys", texts[0] == want[0] and texts[1].begins_with(want[1])
		and not texts[0].begins_with("[%s]" % keys[0]) and not texts[1].begins_with("[%s]" % keys[1]) and layer.gadget_label.is_visible_in_tree(), "%s, want %s, keys %s" % [str(texts), str(want), str(keys)])
	finger(0, Vector2(220, 520), false)
	finger(2, Vector2(880, 300), false)
	await frames(1)
	var jumps := [0]
	p.jumped.connect(func(): jumps[0] += 1)
	finger(4, touch.controls[&"jump"]["centre"], true)
	await frames(3)
	finger(4, touch.controls[&"jump"]["centre"], false)
	await sim_seconds(1.0)
	finger(5, touch.controls[&"aim"]["centre"], true)
	await frames(2)
	finger(5, touch.controls[&"aim"]["centre"], false)
	await frames(2)
	var aiming_after_first := p.is_aiming
	finger(5, touch.controls[&"aim"]["centre"], true)
	await frames(2)
	finger(5, touch.controls[&"aim"]["centre"], false)
	await frames(2)
	check("jump is one press, one jump; aim is a toggle (the thumb is needed for looking)", jumps[0] == 1 and aiming_after_first and not p.is_aiming, "%d jumps" % jumps[0])
	p.current_weapon.current_ammo = 5
	finger(6, touch.controls[&"reload"]["centre"], true)
	await frames(2)
	finger(6, touch.controls[&"reload"]["centre"], false)
	var reloading: bool = p.current_weapon.is_reloading
	p.current_weapon.finish_reload()
	finger(6, touch.controls[&"swap"]["centre"], true)
	await frames(2)
	finger(6, touch.controls[&"swap"]["centre"], false)
	var swapped := p.current_weapon is PugPistol
	finger(6, touch.controls[&"swap"]["centre"], true)
	await frames(2)
	finger(6, touch.controls[&"swap"]["centre"], false)
	p.health_component.current_hp = 50.0
	kit_st.gadget_cooldown = 0.0
	kit_st.add_charge(kit_st.role.moment.charge)
	var kit_uses := [kit_st.gadget_uses, kit_st.moment_uses]
	finger(6, touch.controls[&"bandage"]["centre"], true)
	await frames(2)
	finger(6, touch.controls[&"bandage"]["centre"], false)
	finger(6, touch.controls[&"blazing"]["centre"], true)
	await frames(2)
	finger(6, touch.controls[&"blazing"]["centre"], false)
	await frames(1)
	check("reload, weapon swap and both abilities (a Cook's E bandage, its Q pepper pot) answer their buttons", reloading and swapped and p.current_weapon is PeashooterSMG
		and p.bandage_ticks_remaining > 0 and kit_st.gadget_uses == kit_uses[0] + 1 and kit_st.moment_uses == kit_uses[1] + 1,
		"reload %s, swap %s, ticks %d, E %d -> %d, Q %d -> %d" % [reloading, swapped, p.bandage_ticks_remaining, kit_uses[0], kit_st.gadget_uses, kit_uses[1], kit_st.moment_uses])
	p.reset_for_respawn()
	p.health_component.reset()
	place(p, home, -90.0)
	await sim_seconds(0.3)

	# ---------- target choice ----------
	stand(foe, home + Vector3(15.0, 0.0, 0.0))
	await aim_at_unit(foe)
	var max_rays := 0
	check("touch in use: the assist is on and takes the enemy in the crosshair", p.aim_assist.enabled and p.aim_assist.target == foe and p.aim_assist.weight > 0.95, "weight %.2f" % p.aim_assist.weight)
	stand(mate, home + Vector3(12.0, 0.0, 0.0))
	stand(foe, Vector3(60.0, 0.05, 26.0))
	await aim_at_unit(mate)
	check("no assist on a team-mate", p.aim_assist.target == null and p.aim_assist.friction(p) == 1.0)
	stand(mate, Vector3(-60.0, 0.05, 26.0))
	stand(foe, home + Vector3(15.0, 0.0, 0.0))
	await aim_at_unit(foe)
	foe.health_component.take_damage(1000.0, false, null)
	await frames(3)
	check("no assist on a dead unit", p.aim_assist.target == null and p.aim_assist.friction(p) == 1.0)
	foe.health_component.reset()
	foe.reset_for_respawn()
	(gm.get("_respawn_at") as Dictionary).erase(foe) # the match must not move it back to its base in 8.5 s
	stand(foe, home + Vector3(15.0, 0.0, 0.0))
	await aim_at_unit(foe)
	var wall := StaticBody3D.new()
	var wall_shape := CollisionShape3D.new()
	var wall_box := BoxShape3D.new()
	wall_box.size = Vector3(0.4, 4.0, 6.0)
	wall_shape.shape = wall_box
	wall.add_child(wall_shape)
	root.add_child(wall)
	wall.global_position = home + Vector3(8.0, 2.0, 0.0)
	await frames(4)
	var behind_wall := p.aim_assist.target == null and p.aim_assist.friction(p) == 1.0
	var before_wall := view()
	for i in 30:
		p.aim_assist.note_input()
		foe.global_position.z += 0.1
		await frames(1)
		max_rays = maxi(max_rays, p.aim_assist.rays_last_update)
	check("no assist through a wall: no target, no friction, and the view does not follow the enemy moving behind it", behind_wall and p.aim_assist.target == null and view() == before_wall)
	wall.queue_free()
	await sim_seconds(0.5) # the wall is gone, and the target it hid is tried again
	stand(foe, home + Vector3(15.0, 0.0, 0.0))
	await aim_at_unit(foe, 2.0)
	# hysteresis: the current target at 2 degrees; a second enemy must score 25 % better to take over
	var foe_off: float = p.aim_assist.target_angle_deg
	var eye_now := p.camera.global_position
	var ahead := -p.camera.global_transform.basis.z
	var far := (foe.global_position + Vector3(0, foe.aim_height, 0) - eye_now).length()
	var beside := func(deg: float) -> Vector3: # a spot `deg` degrees to the left of the crosshair, as far away as the current target
		var at: Vector3 = eye_now + ahead.rotated(Vector3.UP, deg_to_rad(deg)) * far
		return Vector3(at.x, 0.05, at.z)
	stand(other, beside.call(1.75)) # a little nearer the crosshair than the current target, not 25 % better
	await frames(4)
	var held := p.aim_assist.target == foe
	var angle_other_a := rad_to_deg((-p.camera.global_transform.basis.z).angle_to(other.global_position + Vector3(0, other.aim_height, 0) - p.camera.global_position))
	stand(other, beside.call(0.3)) # nearly on the crosshair
	await frames(4)
	var angle_other_b := rad_to_deg((-p.camera.global_transform.basis.z).angle_to(other.global_position + Vector3(0, other.aim_height, 0) - p.camera.global_position))
	check("hysteresis: a second enemy a little nearer the crosshair does not take the assist; one that beats the current target by more than %d %% does" % roundi(cfg.hysteresis * 100.0),
		held and p.aim_assist.target == other and angle_other_a < 2.0 and angle_other_b < angle_other_a, "the current target is %.1f deg off; with the second at %.1f deg the assist stayed (%s), at %.1f deg it moved to the second (%s)" % [foe_off, angle_other_a, held, angle_other_b, p.aim_assist.target == other])
	stand(other, Vector3(63.0, 0.05, 26.0))
	await frames(3)

	# ---------- friction ----------
	var strength := cfg.strength_for(p.current_weapon.weapon_name)
	var samples: Array[float] = []
	var biggest := 0.0
	var slowed_outside := []
	for i in 61:
		await aim_at_unit(foe, i * 0.2)
		samples.append(p.aim_assist.friction(p))
		max_rays = maxi(max_rays, p.aim_assist.rays_last_update)
		var off := rad_to_deg((-p.camera.global_transform.basis.z).angle_to(foe.global_position + Vector3(0, foe.aim_height, 0) - p.camera.global_position))
		if off > cfg.window_deg and samples[i] != 1.0:
			slowed_outside.append("%.1f deg" % off)
		if i > 0:
			biggest = maxf(biggest, absf(samples[i] - samples[i - 1]))
	var want_centre := lerpf(1.0, cfg.friction_hip, strength)
	check("friction: on the target the look slows to the configured factor, outside the window it is unchanged, and between them there is no step larger than 0.04 per 0.2 degrees",
		absf(samples[0] - want_centre) < 0.02 and samples[60] == 1.0 and slowed_outside.is_empty() and biggest <= 0.04 and samples[5] <= samples[30],
		"%.3f on the target (want %.3f), %.3f at 6 deg, %.3f at 12 deg; largest step %.3f" % [samples[0], want_centre, samples[30], samples[60], biggest])
	await aim_at_unit(foe)
	var y0 := p.rotation.y
	p.look_from_touch(0.01, 0.0)
	var on_target := p.rotation.y - y0
	await aim_at_unit(foe, 12.0)
	y0 = p.rotation.y
	p.look_from_touch(0.01, 0.0)
	var off_target := p.rotation.y - y0
	check("friction is what a drag gets: the same drag turns the view less on the target, by that factor", absf(on_target / off_target - want_centre) < 0.03 and is_equal_approx(off_target, 0.01), "%.4f rad on the target, %.4f rad off it" % [on_target, off_target])
	# Friction is for stopping on a target, not for reaching it (feature touch, 2026-11-23: a slowed approach cost the
	# thumb 0.96 s to acquire at 15 m against the mouse's 0.33 s). The crosshair stands left of the target, inside the
	# window; a drag of 0.01 rad (0.57 deg, shorter than the gap) toward it, across it (up) and away from it (left).
	var toward_kept := []
	var across_ratio := []
	for off in [1.5, 3.0, 6.0]:
		await aim_at_unit(foe, off)
		var f_here := p.aim_assist.friction(p)
		var v0 := view()
		p.look_from_touch(-0.01, 0.0) # toward: the target is to the right
		toward_kept.append(absf(view().x - v0.x) / 0.01)
		await aim_at_unit(foe, off)
		v0 = view()
		p.look_from_touch(0.0, 0.01) # across: straight up, square to the gap
		var up := absf(view().y - v0.y) / 0.01
		await aim_at_unit(foe, off)
		v0 = view()
		p.look_from_touch(0.01, 0.0) # away: further left
		var away := absf(view().x - v0.x) / 0.01
		across_ratio.append([off, f_here, up, away])
	var worst_kept: float = toward_kept.min()
	check("friction: a swipe toward a target inside the friction window keeps at least 95 % of its speed (1.5, 3 and 6 deg off it)",
		worst_kept >= 0.95, "share kept %s" % str(toward_kept))
	var worst_across := 0.0
	for r in across_ratio:
		worst_across = maxf(worst_across, maxf(absf(r[2] - r[1]), absf(r[3] - r[1])))
	check("friction: a swipe across the target or away from it is still slowed by the friction factor (within 0.03)",
		worst_across < 0.03 and across_ratio[1][1] < 0.9, "[deg off, factor, across, away] %s" % str(across_ratio))
	await aim_at_unit(foe)
	p.touch.aim_held = true
	await sim_seconds(0.5)
	await aim_at_unit(foe)
	var ads := p.aim_assist.friction(p)
	check("friction is stronger while aiming down sights", absf(ads - lerpf(1.0, cfg.friction_ads, strength)) < 0.02 and ads < samples[0], "%.3f aimed, %.3f from the hip" % [ads, samples[0]])
	p.touch.aim_held = false
	await sim_seconds(0.5)

	# ---------- adhesion ----------
	await aim_at_unit(foe)
	var still := view()
	var tracked_frames := 0
	for i in 60:
		foe.global_position.z += 0.03 # 1.8 m/s across the view
		await frames(1)
		max_rays = maxi(max_rays, p.aim_assist.rays_last_update)
		tracked_frames += int(p.aim_assist.target == foe)
	check("adhesion: with no player input the camera does not move, whatever the target does (60 frames, a target crossing at 1.8 m/s)", view() == still and tracked_frames == 60,
		"view moved by %s; the assist had the target in %d of 60 frames" % [str(view() - still), tracked_frames])
	stand(foe, home + Vector3(15.0, 0.0, 0.0))
	await aim_at_unit(foe)
	var worst_share := 0.0
	var followed := 0.0
	var crossed := 0.0
	var over_cap := 0.0
	for i in 40:
		var eye := p.camera.global_position
		var d0: Vector3 = foe.global_position + Vector3(0, foe.aim_height, 0) - eye
		foe.global_position.z += 0.02 # 1.2 m/s: about 4.5 degrees a second, under the cap
		var d1: Vector3 = foe.global_position + Vector3(0, foe.aim_height, 0) - eye
		var bearing_step := wrapf(atan2(-d1.x, -d1.z) - atan2(-d0.x, -d0.z), -PI, PI)
		p.aim_assist.note_input()
		await frames(1)
		var took: Vector2 = p.aim_assist.last_adhesion
		if i > 0 and absf(bearing_step) > 0.00001:
			worst_share = maxf(worst_share, absf(took.x / bearing_step - cfg.adhesion_hip * p.aim_assist.weight * strength))
			followed += took.x
			crossed += bearing_step
		over_cap = maxf(over_cap, took.length() - deg_to_rad(cfg.adhesion_cap_deg_per_s) * TICK)
	check("adhesion: with input the camera takes the configured share of the target's motion across the view (frame by frame, within 0.03)", worst_share < 0.03 and followed / crossed > 0.1 and followed / crossed <= cfg.adhesion_hip + 0.03,
		"took %.2f of the motion overall (configured %.2f at the centre); worst frame off by %.3f" % [followed / crossed, cfg.adhesion_hip, worst_share])
	stand(foe, home + Vector3(15.0, 0.0, -1.0))
	await aim_at_unit(foe)
	var fastest := 0.0
	for i in 12:
		foe.global_position.z += 0.5 # 30 m/s: far over the cap
		p.aim_assist.note_input()
		await frames(1)
		fastest = maxf(fastest, p.aim_assist.last_adhesion.length())
	check("adhesion never turns the view faster than its cap", fastest > 0.0 and fastest <= deg_to_rad(cfg.adhesion_cap_deg_per_s) * TICK + 0.00001 and over_cap <= 0.00001,
		"fastest %.1f deg/s, cap %.1f deg/s" % [rad_to_deg(fastest) * 60.0, cfg.adhesion_cap_deg_per_s])

	# ---------- the aim pull ----------
	stand(foe, home + Vector3(15.0, 0.0, 0.0))
	await aim_at_unit(foe, 3.0)
	var start := view()
	var error_before := p.aim_assist.target_angle_deg
	p.touch.aim_held = true
	await sim_seconds(0.4)
	var pulled := view() - start
	var settled := view()
	await sim_seconds(0.5)
	var local_after: Vector3 = p.camera.global_transform.affine_inverse() * (foe.global_position + Vector3(0, foe.aim_height, 0))
	check("the aim pull: one eased turn toward the target on the aim press, never over its cap, and then the view is still while aim stays held",
		pulled.length() > deg_to_rad(0.5) and pulled.length() <= deg_to_rad(cfg.pull_max_deg) + 0.0001 and view() == settled and rad_to_deg(Vector2(local_after.x, local_after.y).length() / -local_after.z) < error_before,
		"pulled %.2f deg (cap %.1f) from %.1f deg off the target" % [rad_to_deg(pulled.length()), cfg.pull_max_deg, error_before])
	p.touch.aim_held = false
	await sim_seconds(0.4)
	await aim_at_unit(foe, 3.0)
	start = view()
	p.touch.aim_held = true
	await sim_seconds(0.4)
	var again := (view() - start).length()
	p.touch.aim_held = false
	await sim_seconds(0.4)
	await aim_at_unit(foe, cfg.pull_cone_deg + 1.5)
	start = view()
	p.touch.aim_held = true
	await sim_seconds(0.4)
	check("the aim pull fires once per press (a second press pulls again) and does nothing outside its cone", again > deg_to_rad(0.5) and view() == start,
		"second press pulled %.2f deg; at %.1f deg off the view moved %s" % [rad_to_deg(again), cfg.pull_cone_deg + 1.5, str(view() - start)])
	p.touch.aim_held = false
	await sim_seconds(0.4)

	# ---------- never a shot the player did not fire; cost ----------
	await aim_at_unit(foe)
	p.current_weapon.reset_state()
	var full: int = p.current_weapon.current_ammo
	for i in 90:
		p.aim_assist.note_input()
		await frames(1)
	check("no auto-fire: 1.5 s with an enemy in the crosshair, the assist working and no finger on the trigger fires nothing", p.current_weapon.current_ammo == full and p.aim_assist.target == foe and foe.health_component.current_hp == foe.health_component.max_hp)
	check("the assist makes at most one ray query a frame", max_rays == 1, "most in any frame: %d" % max_rays)
	var t0 := Time.get_ticks_usec()
	for i in 2000:
		p.aim_assist.update(p, 0.0, false)
	var cost_ms := (Time.get_ticks_usec() - t0) / 2000.0 / 1000.0
	metric("assist_update_ms", cost_ms)
	check("the assist costs under 0.1 ms a frame with ten units on the map", cost_ms < 0.1, "%.4f ms an update" % cost_ms)

	# ---------- a real mouse takes over again ----------
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.device = 0
	Input.parse_input_event(click)
	click = click.duplicate()
	click.pressed = false
	Input.parse_input_event(click)
	await frames(3)
	check("mouse play: a real mouse button hides the touch layer and switches the assist off", not touch.visible and not p.touch.active and not p.aim_assist.enabled and p.aim_assist.target == null)
