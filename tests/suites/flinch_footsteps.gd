extends "res://tests/lib/test_case.gd"
# Hit flinch and footsteps, measured in the engine. The flinch: how far a hit bends the spine and for how long,
# that it bends along the shot, that the two-handed hold stays closed through it, that hit boxes and the
# crosshair ray do not move, the local player's view kick, no flinch from a burn tick or on a dead body, and the
# fallback model. Footsteps: the surface under a foot at known spots, steps follow the run clip's foot contacts and
# the speed, nothing in the air or when dead, own steps quieter, every surface has its own variants.

var _chest_world: Array = [] # the head bone in world space, per frame, read inside skeleton_updated (Godot 4.3 restores the pose after modifiers)

func flinch_of(unit: BaseCharacter) -> HitFlinch:
	return unit.visual.get_node_or_null("HitFlinch") as HitFlinch

func skeleton_of(unit: BaseCharacter) -> Skeleton3D:
	var found: Array = unit.visual.model.find_children("*", "Skeleton3D", true, false)
	return found[0] if not found.is_empty() else null

# Holds the clip on idle's first frame, so what moves is the flinch and nothing else
func freeze_clip(unit: BaseCharacter) -> void:
	var v: CharacterVisual = unit.visual
	v.set_process(false)
	if v.animation_player:
		v.animation_player.play(&"idle", 0.0)
		v.animation_player.seek(0.0, true)
		v.animation_player.pause()

func hit_box_offsets(unit: BaseCharacter) -> Array:
	var out := []
	for box in unit.get_node("HitBoxes").get_children():
		out.append((box as Node3D).global_position - unit.global_position)
	return out

# One hit from `attacker`, then `n` frames: the bend each frame, the worst hold gap, the hit boxes' worst drift
func hit_and_watch(unit: BaseCharacter, attacker: BaseCharacter, damage: float, n: int = 16) -> Dictionary:
	var flinch := flinch_of(unit)
	var boxes_before := hit_box_offsets(unit)
	_chest_world.clear()
	var trace: Array[float] = []
	var gap := Vector2.ZERO
	var drift := 0.0
	unit.health_component.take_damage(damage, false, attacker, body_point(unit))
	for i in n:
		await frames(1)
		trace.append(flinch.measured_deg)
		if unit.visual.holds_weapon():
			gap = gap.max(unit.visual.hold_gap())
		var boxes := hit_box_offsets(unit)
		for k in boxes.size():
			drift = maxf(drift, (boxes[k] as Vector3).distance_to(boxes_before[k]))
	unit.health_component.current_hp = unit.health_component.max_hp
	return {"trace": trace, "peak": trace.max(), "gap": gap, "drift": drift}

func run() -> void:
	base_bodies() # D20: this suite measures the base body (100 HP, 6.5 m/s, the SMG)
	# ---------- the shape of a flinch, as numbers ----------
	check("a flinch is short: back at rest %.2f s after the hit (limit 0.15 s)" % HitFlinch.DURATION, HitFlinch.DURATION <= 0.15 and HitFlinch.envelope(HitFlinch.DURATION) == 0.0 and HitFlinch.envelope(0.0) == 0.0)
	var env_peak := 0.0
	for i in 151:
		env_peak = maxf(env_peak, HitFlinch.envelope(i * 0.001))
	near("the envelope peaks at 1 (full bend) early in the flinch", env_peak, 1.0, 0.01)
	check("the bend grows with the damage and stops growing at %.0f damage" % HitFlinch.FULL_DAMAGE,
		HitFlinch.amplitude_deg(5.0) < HitFlinch.amplitude_deg(12.0) and HitFlinch.amplitude_deg(12.0) < HitFlinch.amplitude_deg(24.0) and HitFlinch.amplitude_deg(30.0) == HitFlinch.amplitude_deg(80.0) and HitFlinch.amplitude_deg(80.0) == HitFlinch.MAX_DEG,
		"5: %.1f, 12: %.1f, 24: %.1f, 80: %.1f deg" % [HitFlinch.amplitude_deg(5.0), HitFlinch.amplitude_deg(12.0), HitFlinch.amplitude_deg(24.0), HitFlinch.amplitude_deg(80.0)])

	# ---------- a skinned bot takes hits ----------
	await boot(31)
	await freeze_ai()
	var p := player()
	var mate: BaseCharacter = team_units(BaseCharacter.Team.BLUE).filter(func(c): return c != p)[0]
	var foe: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	var spot := Vector3(-20.0, 0.1, 25.0)
	place(mate, spot, 0.0)
	place(foe, spot + Vector3(8.0, 0.0, 0.0), 90.0) # east of the mate, on its right hand
	place(p, spot + Vector3(-6.0, 0.0, -6.0), 0.0)
	for c in characters():
		if c != mate and c != foe and c != p:
			place(c, Vector3(55, 0, 30 - characters().find(c) * 1.5))
	await frames(4)
	var flinch := flinch_of(mate)
	if not check("every unit carries a HitFlinch", flinch != null and flinch_of(foe) != null and flinch_of(p) != null):
		return
	var skel := skeleton_of(mate)
	var skinned: bool = skel != null and mate.visual.skin.bone_prefix != ""
	# the head: the top of the bent spine, where a flinch shows most
	var head := skel.find_bone(mate.visual.skin.bone_prefix + "Head") if skinned else -1
	if skinned:
		# lane fuse: in the model's frame. The juice lurch (JuiceLurch, its own suite) hops the whole model on a hit;
		# this check is the flinch's bend, so the lurch's offset comes off the head
		skel.skeleton_updated.connect(func() -> void: _chest_world.append(skel.global_transform * skel.get_bone_global_pose(head).origin - _lurch_world(mate)))
	freeze_clip(mate)
	await frames(4)
	var chest_rest: Vector3 = _chest_world.back() if not _chest_world.is_empty() else Vector3.ZERO

	var light := await hit_and_watch(mate, foe, 12.0)
	var heavy := await hit_and_watch(mate, foe, 36.0)
	var want_light := HitFlinch.amplitude_deg(12.0)
	between("a 12-damage hit (an SMG round) bends the spine %.1f deg at the peak, measured on the chest bone" % want_light, light["peak"], want_light * 0.8, want_light * 1.05, " deg")
	between("a 36-damage hit (a pistol headshot) bends it the full %.0f deg" % HitFlinch.MAX_DEG, heavy["peak"], HitFlinch.MAX_DEG * 0.8, HitFlinch.MAX_DEG * 1.05, " deg")
	metric("flinch_peak_deg_12dmg", light["peak"])
	metric("flinch_peak_deg_36dmg", heavy["peak"])
	var back_at := -1
	var trace: Array[float] = heavy["trace"]
	for i in trace.size():
		if i > 2 and trace[i] < 0.05 and back_at < 0:
			back_at = i
	check("the body is back at rest within 0.2 s of the hit", back_at >= 0 and back_at <= 12, "rest at frame %d; trace %s" % [back_at, str(trace.map(func(x): return snappedf(x, 0.1)))])
	metric("flinch_frames_to_rest", back_at)
	if skinned and mate.visual.holds_weapon():
		check("the two-handed hold stays closed through a flinch: each palm within 3 cm of its grip every frame",
			(light["gap"] as Vector2).x < 0.03 and (light["gap"] as Vector2).y < 0.03 and (heavy["gap"] as Vector2).x < 0.03 and (heavy["gap"] as Vector2).y < 0.03,
			"worst gap: 12 dmg %.1f / %.1f mm, 36 dmg %.1f / %.1f mm" % [light["gap"].x * 1000.0, light["gap"].y * 1000.0, heavy["gap"].x * 1000.0, heavy["gap"].y * 1000.0])
		metric("flinch_worst_hold_gap_m", maxf(maxf(light["gap"].x, light["gap"].y), maxf(heavy["gap"].x, heavy["gap"].y)))
	else:
		skip("the two-handed hold stays closed through a flinch", "the skin in use (%s) has no skeleton hold" % mate.visual.skin.model_path)
	check("hit boxes do not move during a flinch (the shot is judged by the unit, not its bones)", light["drift"] < 0.0001 and heavy["drift"] < 0.0001, "drift %.5f m" % maxf(light["drift"], heavy["drift"]))

	# the chest tips along the shot: the foe stands east, the round travels west
	if skinned:
		_chest_world.clear()
		mate.health_component.take_damage(36.0, false, foe, body_point(mate))
		await frames(3)
		var moved: Vector3 = (_chest_world.back() as Vector3) - chest_rest
		var push := (mate.global_position - foe.global_position).normalized()
		check("the head is pushed the way the round travelled (away from the shooter)", moved.dot(push) > 0.03 and moved.dot(push) > moved.length() * 0.8 and moved.length() < 0.15, "head moved %.3f m along the shot, %.3f m in all" % [moved.dot(push), moved.length()])
		await sim_seconds(0.4)
	else:
		skip("the head is pushed the way the round travelled", "the skin in use has no skeleton")

	# no flinch from a burn tick (it has no point), none on a dead body
	mate.health_component.current_hp = 100.0
	mate.apply_burn_debuff(foe)
	var burn_peak := 0.0
	for i in 70:
		mate.process_abilities_and_buffs(TICK) # the unit's own tick is frozen with the AI
		await frames(1)
		burn_peak = maxf(burn_peak, flinch.measured_deg)
	check("a burn tick (damage without a point) does not flinch", burn_peak == 0.0 and mate.health_component.current_hp < 100.0, "peak %.2f deg, hp %.0f" % [burn_peak, mate.health_component.current_hp])
	mate.health_component.take_damage(500.0, false, foe, body_point(mate))
	var dead_peak := 0.0
	for i in 12:
		await frames(1)
		dead_peak = maxf(dead_peak, flinch.measured_deg)
	check("a killing hit does not flinch the falling body", dead_peak == 0.0 and not flinch.active(), "peak %.2f deg" % dead_peak)

	# ---------- the player: own body and the view kick ----------
	freeze_clip(p)
	p.force_mouse_focus = true
	p.camera_pivot.rotation.x = 0.0
	p.camera_pivot.trauma = 0.0
	await frames(6)
	var pf := flinch_of(p)
	var chest_pt := p.global_position + Vector3(0.0, p.aim_height, 0.0)
	var rest_ray: Array = p.camera_pivot.aim_ray(chest_pt)
	var worst_turn := 0.0
	var worst_shift := 0.0
	var roll_peak := 0.0
	var fov_dip := 0.0
	p.health_component.take_damage(24.0, false, foe, body_point(p))
	p.camera_pivot.trauma = 0.0 # the rig's random shake on damage is its own feature, and it does turn the view
	var roll_trace: Array[float] = []
	for i in 14:
		await frames(1)
		var ray: Array = p.camera_pivot.aim_ray(chest_pt)
		worst_turn = maxf(worst_turn, rad_to_deg((ray[1] as Vector3).angle_to(rest_ray[1])))
		worst_shift = maxf(worst_shift, (ray[0] as Vector3).distance_to(rest_ray[0]))
		roll_peak = maxf(roll_peak, absf(pf.kick_roll_deg))
		fov_dip = maxf(fov_dip, p.camera_pivot.base_fov - p.camera.fov)
		roll_trace.append(absf(rad_to_deg(p.spring_arm.rotation.z)))
	p.health_component.current_hp = 100.0
	between("being hit kicks the local player's view: the camera arm rolls (peak)", roll_peak, 0.5, HitFlinch.KICK_ROLL_DEG * 1.01, " deg")
	check("the view kick narrows the field of view a little and the roll is gone within 0.2 s", fov_dip > 0.1 and fov_dip <= HitFlinch.KICK_FOV_DEG + 0.01 and roll_trace[11] < 0.01 and absf(p.camera.fov - p.camera_pivot.base_fov) < 0.001,
		"fov dip %.2f deg, roll at 0.2 s %.3f deg" % [fov_dip, roll_trace[11]])
	check("the kick never turns the crosshair ray (the shake from the damage aside, which this check holds at zero)", worst_turn < 0.01 and worst_shift < 0.01,
		"turned %.4f deg, origin moved %.4f m" % [worst_turn, worst_shift])
	metric("view_kick_roll_peak_deg", roll_peak)
	check("bots have no view kick (their flinch has no camera)", flinch_of(foe).kick_roll_deg == 0.0 and flinch_of(foe)._arm == null)
	await unboot()

	# ---------- the fallback model (no skeleton) tips as one piece ----------
	CharacterVisual.forced_skin_path = "res://data/skins/robot.tres"
	var robot := lone_character(BaseCharacter.Team.RED, Vector3(0, 50, 0))
	var shooter := lone_character(BaseCharacter.Team.BLUE, Vector3(6, 50, 0))
	CharacterVisual.forced_skin_path = ""
	await frames(2)
	var rf := flinch_of(robot)
	var rest_basis: Basis = robot.visual.model.transform.basis
	robot.health_component.take_damage(30.0, false, shooter, robot.global_position + Vector3(0, 1, 0))
	var tip := 0.0
	for i in 4:
		await frames(1)
		tip = maxf(tip, rad_to_deg(robot.visual.model.transform.basis.y.normalized().angle_to(rest_basis.y.normalized())))
	await sim_seconds(0.25)
	check("the fallback robot (no skeleton) tips as one piece and stands straight again",
		rf != null and tip > HitFlinch.MAX_DEG * HitFlinch.WHOLE_BODY_SHARE * 0.8 and tip <= HitFlinch.MAX_DEG * HitFlinch.WHOLE_BODY_SHARE * 1.01 and robot.visual.model.transform.basis.is_equal_approx(rest_basis), "tipped %.1f deg" % tip)
	robot.queue_free()
	shooter.queue_free()
	await frames(2)

	await footsteps_checks()

# ---------------------------------------------------------------------------------------------------------------
# footsteps

# A straight, level, open strip of `length` metres running south (+z) on one surface, found by scanning the map:
# the spots come from what is there, not from coordinates written here. null when the map has none.
func find_strip(space: PhysicsDirectSpaceState3D, extent: Rect2, surface: StringName, length: float) -> Variant:
	var probe := CapsuleShape3D.new()
	probe.radius = 0.6
	probe.height = 1.6
	for gx in range(int(extent.position.x) + 4, int(extent.end.x) - 4, 3):
		for gz in range(int(extent.position.y) + 4, int(extent.end.y) - int(length) - 4, 3):
			var ok := true
			var y0 := 0.0
			for k in int(length) + 1:
				for side: float in [-0.6, 0.0, 0.6]: # the strip is as wide as a stride: both feet land on it
					var top := Vector3(gx + side, 40.0, gz + k)
					var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(top, top + Vector3.DOWN * 60.0, 1))
					if hit.is_empty() or hit.normal.y < 0.97 or SurfaceLookup.of_collider(hit.collider, hit.position, hit.normal) != surface:
						ok = false
						break
					if k == 0 and side == -0.6:
						y0 = hit.position.y
					elif absf(hit.position.y - y0) > 0.25:
						ok = false
						break
				if not ok:
					break
				var q := PhysicsShapeQueryParameters3D.new()
				q.shape = probe
				q.transform = Transform3D(Basis.IDENTITY, Vector3(gx, y0 + 1.15, gz + k))
				q.collision_mask = 1
				if not space.intersect_shape(q, 1).is_empty():
					ok = false
					break
			if ok:
				return Vector3(gx, y0 + 0.05, gz)
	return null

# Runs the player south along a strip for `seconds`; returns every footfall [surface, how far the landing foot was
# above the lowest it got during the run, which foot]
func run_strip(p: Player, start: Vector3, seconds: float) -> Array:
	var feet: Footsteps = p.visual.get_node("Footsteps")
	var heard: Array = []
	var listen := func(surface: StringName, _at: Vector3) -> void: heard.append([surface, feet.last_foot_height, feet.last_foot])
	feet.stepped.connect(listen)
	place(p, start, 180.0) # facing +z
	await sim_seconds(0.3)
	Input.action_press("move_forward")
	var lowest := [INF, INF] # each foot's own lowest in the run
	for i in roundi(seconds * 60.0):
		await frames(1)
		if feet.by_contacts() and p.is_on_floor():
			for k in 2:
				lowest[k] = minf(lowest[k], feet._foot(k).y)
	for step: Array in heard:
		step[1] = (step[1] as float) - (lowest[step[2]] if step[2] >= 0 else 0.0)
	Input.action_release("move_forward")
	await sim_seconds(0.4)
	feet.stepped.disconnect(listen)
	return heard

func footsteps_checks() -> void:
	# ---------- the lookup, as rules ----------
	check("a name names its surface: pier, crate wall, jetty -> wood; bastion wall, quay, steps -> stone; sandbags -> sand; bushes -> grass",
		SurfaceLookup.by_name("PierAlpha") == &"wood" and SurfaceLookup.by_name("CrateWallEast") == &"wood" and SurfaceLookup.by_name("pier_section.tscn") == &"wood"
		and SurfaceLookup.by_name("bastion_wall.tscn") == &"stone" and SurfaceLookup.by_name("quay_edge") == &"stone" and SurfaceLookup.by_name("stone_steps.tscn") == &"stone"
		and SurfaceLookup.by_name("sandbags.tscn") == &"sand" and SurfaceLookup.by_name("bushes") == &"grass" and SurfaceLookup.by_name("Ground") == &"")
	var tagged := StaticBody3D.new()
	tagged.name = "CrateOfSand"
	tagged.set_meta(&"surface", "sand")
	var tagged_child := Node3D.new()
	tagged.add_child(tagged_child)
	check("a node's meta \"surface\" overrides its name, also for a collider under it", SurfaceLookup.of_collider(tagged, Vector3.ZERO, Vector3.UP) == &"sand" and SurfaceLookup.of_collider(tagged_child, Vector3.ZERO, Vector3.UP) == &"sand")
	tagged.free()
	var plain := StaticBody3D.new()
	check("an unknown thing is the default surface (%s)" % SurfaceLookup.DEFAULT, SurfaceLookup.of_collider(plain, Vector3.ZERO, Vector3.UP) == SurfaceLookup.DEFAULT)
	plain.free()
	var shader := load("res://shaders/ground.gdshader") as Shader
	var defaults := SurfaceLookup.parse_uniform_defaults(shader.code)
	check("the ground's zones are read from the ground shader itself (its uniform defaults)", defaults.get("sand_to_turf") is Vector2 and defaults.get("apron_radius") is float and defaults.has("rim_sand"), str(defaults.keys()))
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("flag_a", Vector2(-10.0, 0.0))
	var sand_x: float = (defaults["sand_to_turf"] as Vector2).x - 5.0
	var turf_x: float = (defaults["sand_to_turf"] as Vector2).y + 5.0
	check("on the ground: stone on a flag's apron and on steep rock, sand west of the turf line and below the wet level, grass inland",
		SurfaceLookup.ground_surface(mat, Vector3(-10.0 + 2.0, 0.0, 0.0), Vector3.UP) == &"stone"
		and SurfaceLookup.ground_surface(mat, Vector3(turf_x, 0.0, 0.0), Vector3(0.8, 0.6, 0.0).normalized()) == &"stone"
		and SurfaceLookup.ground_surface(mat, Vector3(sand_x, 0.0, 0.0), Vector3.UP) == &"sand"
		and SurfaceLookup.ground_surface(mat, Vector3(turf_x, 0.0, 0.0), Vector3.UP) == &"grass")

	await boot(41)
	await freeze_ai()
	var p := player()
	p.set_physics_process(true) # the player runs on the keys; everyone else stands
	p.force_mouse_focus = true
	var space := main_node.get_viewport().world_3d.direct_space_state
	for c in characters():
		if c != p:
			place(c, Vector3(55, 0, 30 - characters().find(c) * 1.5))
	# ---------- known spots on the map in play, found from its nodes ----------
	var spots := {}
	var blue_base := get_first_node_in_group("base_blue") as Node3D
	var red_base := get_first_node_in_group("base_red") as Node3D
	if blue_base:
		spots["the blue camp on the west shore"] = [blue_base.global_position, &"sand"]
	if red_base:
		spots["the red camp in the east village"] = [red_base.global_position, &"grass"]
	var bravo := flag("bravo")
	if bravo:
		spots["the stone apron round flag B"] = [bravo.global_position + Vector3(3.0, 0.0, -3.0), &"stone"]
	for node in main_node.find_children("*Pier*", "StaticBody3D", true, false):
		spots["the pier deck (%s)" % node.name] = [(node as Node3D).global_position + Vector3(2.0, 0.0, -6.0), &"wood"]
		break
	var wrong := []
	for spot: String in spots:
		var got := SurfaceLookup.at(space, (spots[spot][0] as Vector3) + Vector3(0.0, 0.05, 0.0))
		if got != spots[spot][1]:
			wrong.append("%s: %s, want %s" % [spot, got, spots[spot][1]])
	check("the surface under a foot at known spots: %s" % ", ".join(spots.keys()), spots.size() >= 4 and wrong.is_empty(), str(wrong))

	# ---------- a run on each surface sounds that surface ----------
	var extent: Rect2 = MapReader.read(get_root())["extent"]
	var runs := {}
	var heights: Array[float] = []
	for surface: StringName in SurfaceLookup.SURFACES:
		var start: Variant = find_strip(space, extent, surface, 7.0)
		if start == null:
			skip("a run on %s sounds %s, and only %s" % [surface, surface, surface], "this map has no level, open 7 m strip of %s to run on" % surface)
			continue
		var heard := await run_strip(p, start, 0.9)
		var kinds := {}
		for step: Array in heard:
			kinds[step[0]] = true
			heights.append(step[1])
		runs[surface] = "%d steps on %s at %s" % [heard.size(), str(kinds.keys()), str(start)]
		check("a run on %s sounds %s, and only %s" % [surface, surface, surface], heard.size() >= 2 and kinds.size() == 1 and kinds.has(surface), runs[surface])

	# ---------- the cadence follows the clip and the speed ----------
	var feet: Footsteps = p.visual.get_node("Footsteps")
	var open_ground: Variant = find_strip(space, extent, &"grass", 14.0)
	if open_ground == null:
		open_ground = Vector3(0.0, 0.1, 22.0)
	var full := await run_strip(p, open_ground, 2.0)
	var full_rate := full.size() / 2.0
	metric("steps_per_s_full_speed", full_rate)
	if feet.by_contacts():
		var clip_len: float = p.visual.animation_player.get_animation(&"walk").length
		between("at a full run the footfalls follow the run clip: about 2 a cycle (the clip is %.2f s)" % clip_len, full_rate, 2.0 / clip_len * 0.75, 2.0 / clip_len * 1.1, " steps/s")
	else:
		between("at a full run (no feet bones on this skin) a footfall every %.1f m" % Footsteps.STEP_LENGTH_M, full_rate, BaseCharacter.RUN_SPEED / Footsteps.STEP_LENGTH_M * 0.75, BaseCharacter.RUN_SPEED / Footsteps.STEP_LENGTH_M * 1.1, " steps/s")
	# half speed: the touch stick pushed half way (the clip slows with it)
	p.touch.active = true
	p.touch.move = Vector2(0.0, -0.5)
	var slow: Array = []
	var listen := func(surface: StringName, at: Vector3) -> void: slow.append(surface)
	feet.stepped.connect(listen)
	place(p, open_ground, 180.0)
	await sim_seconds(2.0)
	feet.stepped.disconnect(listen)
	p.touch.move = Vector2.ZERO
	p.touch.active = false
	var slow_rate := slow.size() / 2.0
	metric("steps_per_s_half_speed", slow_rate)
	between("at half speed the footfalls come at about half the rate", slow_rate / maxf(full_rate, 0.01), 0.35, 0.7, "x the full-speed rate")
	await sim_seconds(0.4)
	if feet.by_contacts() and not heights.is_empty():
		heights.sort()
		check("each footfall sounds as its foot comes down: the landing foot is within 4 cm of the lowest it gets in the run clip", heights.back() < 0.04 and heights[0] >= -0.001,
			"%d steps: the landing foot %.3f..%.3f m above that" % [heights.size(), heights[0], heights.back()])

	# ---------- silence in the air, standing and dead ----------
	var air_steps := [0]
	var count := func(_s: StringName, _a: Vector3) -> void: air_steps[0] += int(not p.is_on_floor())
	feet.stepped.connect(count)
	var standing_before := feet.steps_taken
	place(p, open_ground, 180.0)
	await sim_seconds(1.0)
	check("standing still is silent", feet.steps_taken == standing_before)
	place(p, (open_ground as Vector3) + Vector3(0.0, 6.0, 0.0), 180.0)
	Input.action_press("move_forward")
	await sim_seconds(0.7)
	var in_air := not p.is_on_floor()
	Input.action_release("move_forward")
	await sim_seconds(1.0)
	feet.stepped.disconnect(count)
	check("running in the air (a fall from 6 m) sounds no footfall", in_air and air_steps[0] == 0, "airborne %s, steps in the air %d" % [in_air, air_steps[0]])
	var mate: BaseCharacter = team_units(BaseCharacter.Team.BLUE).filter(func(c): return c != p)[0]
	var mate_feet: Footsteps = mate.visual.get_node("Footsteps")
	place(mate, open_ground, 180.0)
	await frames(2)
	for i in 40:
		mate.step_movement(mate.global_transform.basis * Vector3(0, 0, -BaseCharacter.RUN_SPEED), TICK)
		await frames(1)
	# backing and strafing step too (their clips have their own contacts)
	var other_moves := {}
	# each faced so that it moves south, along the open strip: backing faces north, strafing left faces west, right east
	for move: Array in [["back", Vector3(0, 0, BaseCharacter.BACKWARD_SPEED), 0.0], ["strafe left", Vector3(-BaseCharacter.RUN_SPEED, 0, 0), 90.0], ["strafe right", Vector3(BaseCharacter.RUN_SPEED, 0, 0), -90.0]]:
		place(mate, open_ground, move[2])
		await frames(2)
		var before := mate_feet.steps_taken
		for i in 90:
			mate.step_movement(mate.global_transform.basis * (move[1] as Vector3), TICK)
			await frames(1)
		other_moves[move[0]] = mate_feet.steps_taken - before
	check("backing and strafing sound footfalls too (1.5 s each)", other_moves.values().all(func(n): return n >= 2), str(other_moves))
	place(mate, open_ground, 180.0)
	for i in 40:
		mate.step_movement(mate.global_transform.basis * Vector3(0, 0, -BaseCharacter.RUN_SPEED), TICK)
		await frames(1)
	var alive_steps := mate_feet.steps_taken
	mate.health_component.take_damage(1000.0, false, p, body_point(mate))
	var at_death := mate_feet.steps_taken
	for i in 60:
		await frames(1)
	check("a dead unit makes no footfall", alive_steps > 0 and mate_feet.steps_taken == at_death, "%d steps alive, %d after death" % [alive_steps, mate_feet.steps_taken - at_death])

	# ---------- the sound itself ----------
	var heard_streams: Array = []
	var foe: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	foe.visual.voiced.connect(func(stream: AudioStream) -> void: heard_streams.append(stream))
	place(foe, open_ground, 180.0)
	await frames(2)
	for i in 240:
		foe.step_movement(foe.global_transform.basis * Vector3(0, 0, -BaseCharacter.RUN_SPEED), TICK)
		await frames(1)
		if i % 60 == 59:
			place(foe, open_ground, 180.0) # back to the start: the strip is 14 m
	var all_variants := []
	for surface: StringName in Footsteps.STREAMS:
		all_variants.append_array(Footsteps.STREAMS[surface])
	var step_streams := heard_streams.filter(func(s): return s in all_variants)
	var repeats := 0
	for i in range(1, step_streams.size()):
		repeats += int(step_streams[i] == step_streams[i - 1])
	var distinct := {}
	for s in step_streams:
		distinct[s] = true
	check("another unit's steps play on its own 3D voice, never the same variant twice in a row, at least 3 of the 4 in 4 s",
		foe.visual._voice is AudioStreamPlayer3D and step_streams.size() >= 8 and repeats == 0 and distinct.size() >= 3, "%d steps, %d variants, %d repeats" % [step_streams.size(), distinct.size(), repeats])
	var files_ok := true
	for surface: StringName in SurfaceLookup.SURFACES:
		var list: Array = Footsteps.STREAMS.get(surface, [])
		var unique := {}
		for s in list:
			unique[(s as AudioStream).resource_path] = true
		files_ok = files_ok and list.size() >= 3 and list.size() <= 4 and unique.size() == list.size()
	check("every surface has 3 to 4 sound variants of its own", files_ok)
	check("the player's own steps are quieter than another unit's on the same ground", Footsteps.OWN_STEP_DB <= -3.0)

## The juice lurch's offset of `unit`'s model in world space (zero without a lurch)
func _lurch_world(unit: BaseCharacter) -> Vector3:
	var lurch := unit.visual.get_node_or_null("JuiceLurch") if is_instance_valid(unit) and unit.visual else null
	if lurch == null:
		return Vector3.ZERO
	return (unit.visual.get_parent() as Node3D).global_basis * (lurch.get("_offset") as Vector3)
