extends "res://tests/lib/test_case.gd"
# BaseCharacter and Player: constants, abilities, weapon switching, looks, movement (PRD 3.1 and 3.3).

func total_damage(c: BaseCharacter, secs: float) -> float:
	var h0: float = c.health_component.current_hp
	for i in roundi(secs * 60.0):
		c.process_abilities_and_buffs(TICK)
	return h0 - c.health_component.current_hp

# Reads both arms while the skeleton still holds its modified pose: inside skeleton_updated. After the frame the
# engine has put the clip's pose back, so a reading taken after `await physics_frame` shows arms that are not on
# the gun. The palm and the back of the hand are derived here from the rest pose, not taken from WeaponHold.
func watch_arms(unit: BaseCharacter) -> Dictionary:
	var seen := {"frames": 0}
	var sk: Skeleton3D = unit.visual.model.find_children("*", "Skeleton3D", true, false)[0]
	var prefix: String = unit.visual.skin.bone_prefix
	var palm_m: float = unit.visual.skin.palm_offset_m
	sk.skeleton_updated.connect(func() -> void:
		var metres := sk.global_transform.basis.get_scale().x
		seen["frames"] += 1
		for side: String in ["Right", "Left"]:
			var hand := sk.find_bone(prefix + side + "Hand")
			var rest_hand := sk.get_bone_global_rest(hand)
			var fingers: Vector3 = (rest_hand.origin - sk.get_bone_global_rest(sk.find_bone(prefix + side + "ForeArm")).origin).normalized()
			# in an A-pose and in a T-pose the back of a resting hand faces up and the thumb faces ahead (+Z)
			var back: Vector3 = fingers.cross(Vector3.BACK).normalized()
			back *= signf(back.y)
			var pose := sk.get_bone_global_pose(hand)
			var to_pose: Basis = pose.basis * rest_hand.basis.inverse()
			seen[side] = {
				"shoulder": sk.global_transform * sk.get_bone_global_pose(sk.find_bone(prefix + side + "Arm")).origin,
				"elbow": sk.global_transform * sk.get_bone_global_pose(sk.find_bone(prefix + side + "ForeArm")).origin,
				"wrist": sk.global_transform * pose.origin,
				"palm": sk.global_transform * (pose.origin + (to_pose * fingers).normalized() * palm_m / metres),
				"fingers": (sk.global_transform.basis * (to_pose * fingers)).normalized(),
				"back": (sk.global_transform.basis * (to_pose * back)).normalized(),
			})
	return seen

func skin_of(unit: BaseCharacter) -> CharacterSkin:
	return unit.visual.skin

func mm(v: Vector2) -> String:
	return "right %.1f mm, left %.1f mm" % [v.x * 1000.0, v.y * 1000.0]

# The two-handed hold on one unit: the solver against synthetic markers, the elbows, the reach clamp, an
# independent reading of the gap, death, respawn and a weapon switch.
func hold_checks(unit: BaseCharacter) -> void:
	var v: CharacterVisual = unit.visual
	if not check("a skin with a bone prefix finds its arm bones and holds the weapon with a WeaponHold", v.holds_weapon(), v.skin.model_path):
		return
	var seen := watch_arms(unit)
	# the clip stands still for the solver checks: what is measured is the hold, not the clip moving the shoulders
	v.set_process(false)
	v.animation_player.play(&"idle", 0.0)
	v.animation_player.seek(0.0, true)
	v.animation_player.pause()
	await frames(3)
	var reach_max := WeaponHold.REACH_LIMIT + 0.00001 # reach() is a 32-bit Vector2: 0.98 reads back as 0.98000002
	var sides: Array[String] = ["Right", "Left"]
	var weapon := unit.current_weapon
	var grips := {"Right": weapon.grip(&"RightGrip"), "Left": weapon.grip(&"LeftGrip")}
	var homes := {"Right": (grips["Right"] as Node3D).transform, "Left": (grips["Left"] as Node3D).transform}
	var palm_m: float = v.skin.palm_offset_m
	var own_gap := func() -> Vector2:
		return Vector2((seen["Right"]["palm"] as Vector3).distance_to((grips["Right"] as Node3D).global_position), (seen["Left"]["palm"] as Vector3).distance_to((grips["Left"] as Node3D).global_position))
	print("INFO  two-hand fit of %s: %s -> %s" % [v.skin.model_path, v.arm_fit_report(), "fit" if v.fit_for_two_hands() else "not fit"])

	# -- one independent reading agrees with what the hold reports (the scene's own grips)
	var said: Vector2 = v.hold_gap()
	var read: Vector2 = own_gap.call()
	check("hand_gap() agrees within 5 mm with a palm-to-grip distance read inside skeleton_updated (the scene's own grips)",
		seen["frames"] >= 3 and absf(said.x - read.x) <= 0.005 and absf(said.y - read.y) <= 0.005, "hold says %s; read %s" % [mm(said), mm(read)])
	metric("hold_gap_right_scene_grips_m", said.x)
	metric("hold_gap_left_scene_grips_m", said.y)

	# -- solver exactness: a synthetic marker each hand can reach (wrist at 80 % of the straight arm)
	var lengths := {}
	var goals := {}
	for side in sides:
		var arm: Dictionary = seen[side]
		lengths[side] = (arm["shoulder"] as Vector3).distance_to(arm["elbow"]) + (arm["elbow"] as Vector3).distance_to(arm["wrist"])
		var inward: Vector3 = unit.global_transform.basis.x * (-1.0 if side == "Right" else 1.0)
		var dir: Vector3 = (-unit.global_transform.basis.z * 0.8 + Vector3.DOWN * 0.45 + inward * 0.3).normalized()
		goals[side] = (arm["shoulder"] as Vector3) + dir * (lengths[side] as float) * 0.8
		var grip: Node3D = grips[side]
		grip.global_position = (goals[side] as Vector3) - grip.global_transform.basis.z.normalized() * palm_m
	await frames(3)
	said = v.hold_gap()
	read = own_gap.call()
	check("solver exactness: with a marker at 80 % reach both palms sit on it within 1 mm", said.x <= 0.001 and said.y <= 0.001 and read.x <= 0.001 and read.y <= 0.001, "hold says %s; read %s" % [mm(said), mm(read)])
	var reach: Vector2 = v.hold_reach()
	check("and reach() reports the 80 %", absf(reach.x - 0.8) <= 0.005 and absf(reach.y - 0.8) <= 0.005, "right %.3f, left %.3f" % [reach.x, reach.y])
	for side in sides:
		var arm: Dictionary = seen[side]
		var grip: Node3D = grips[side]
		var shoulder: Vector3 = arm["shoulder"]
		var elbow: Vector3 = arm["elbow"]
		var wrist: Vector3 = arm["wrist"]
		var kept: float = shoulder.distance_to(elbow) + elbow.distance_to(wrist)
		check("%s arm: the wrist is on its goal and the bones kept their length (only rotations were written)" % side,
			wrist.distance_to(goals[side]) <= 0.001 and absf(kept - (lengths[side] as float)) <= 0.0005, "wrist off by %.2f mm, arm %.4f m -> %.4f m" % [wrist.distance_to(goals[side]) * 1000.0, lengths[side], kept])
		var mid := (shoulder + wrist) * 0.5
		var outward: Vector3 = unit.global_transform.basis.x * (1.0 if side == "Right" else -1.0)
		var bend := elbow - mid
		check("%s arm: the elbow is below the shoulder-to-wrist midpoint, below the shoulder, and points outward" % side,
			elbow.y < mid.y - 0.01 and elbow.y < shoulder.y and bend.dot(outward) > 0.0,
			"elbow %.3f m under the midpoint, %.3f m outward, %.0f degrees from straight down" % [mid.y - elbow.y, bend.dot(outward), rad_to_deg(bend.angle_to(Vector3.DOWN))])
		check("%s hand: the fingers point along the marker's -Z and the back of the hand along its +Y" % side,
			(arm["fingers"] as Vector3).dot(-grip.global_transform.basis.z.normalized()) > 0.999 and (arm["back"] as Vector3).dot(grip.global_transform.basis.y.normalized()) > 0.99,
			"fingers %.4f, back %.4f (1 = exact)" % [(arm["fingers"] as Vector3).dot(-grip.global_transform.basis.z.normalized()), (arm["back"] as Vector3).dot(grip.global_transform.basis.y.normalized())])

	# -- the reach clamp: a marker out of reach, then one on the shoulder itself
	var right: Node3D = grips["Right"]
	var shoulder_r: Vector3 = seen["Right"]["shoulder"]
	right.global_position = shoulder_r - unit.global_transform.basis.z * 3.0
	await frames(3)
	var straight: float = (seen["Right"]["wrist"] as Vector3).distance_to(seen["Right"]["shoulder"]) / (lengths["Right"] as float)
	check("a marker out of reach: reach() stops at 0.98, the elbow keeps a bend, and hand_gap() says how far the palm is short",
		absf(v.hold_reach().x - 0.98) <= 0.0001 and straight <= 0.9801 and v.hold_gap().x > 1.0, "reach %.4f, shoulder to wrist %.4f of the arm, gap %.2f m" % [v.hold_reach().x, straight, v.hold_gap().x])
	right.global_position = shoulder_r - right.global_transform.basis.z.normalized() * palm_m
	await frames(3)
	var folded: Vector3 = seen["Right"]["wrist"]
	check("a marker on the shoulder itself: the arm folds as far as its bones allow and nothing turns into NaN",
		folded.is_finite() and (seen["Right"]["elbow"] as Vector3).is_finite() and v.hold_reach().x > 0.0 and v.hold_reach().x <= reach_max and is_finite(v.hold_gap().x), "reach %.4f, gap %.1f mm" % [v.hold_reach().x, v.hold_gap().x * 1000.0])
	for side in sides:
		(grips[side] as Node3D).transform = homes[side]
	await frames(3)
	var standing: Vector2 = v.hold_gap()
	check("reach() never passes 0.98 (the scene's own grips)", v.hold_reach().x <= reach_max and v.hold_reach().y <= reach_max, "right %.3f, left %.3f" % [v.hold_reach().x, v.hold_reach().y])

	# -- a weapon switch: the hands travel to the new grips and are there within 0.3 s
	var trace: Array[Vector2] = []
	# "through the torso": a wrist that, on its way, comes nearer the body's upright axis than where it starts and
	# where it ends. (How near a hand rests is the mount's business: a shouldered rifle's grip sits beside the chest.)
	var axis_gap := func(side: String) -> float:
		var at: Vector3 = unit.global_transform.affine_inverse() * (seen[side]["wrist"] as Vector3)
		return Vector2(at.x, at.z).length()
	var start_gap := {"Right": axis_gap.call("Right"), "Left": axis_gap.call("Left")}
	var nearest := {"Right": INF, "Left": INF}
	unit.switch_weapon(1)
	for i in 36:
		await frames(1)
		trace.append(v.hold_gap())
		for side in sides:
			nearest[side] = minf(nearest[side], axis_gap.call(side))
	var settled_after := 0
	for i in trace.size():
		if (trace[i] - trace.back()).abs().x > 0.002 or (trace[i] - trace.back()).abs().y > 0.002:
			settled_after = i + 1
	check("after switching to the pistol the gaps settle within 0.3 s", unit.current_weapon is PugPistol and settled_after / 60.0 <= 0.3,
		"settled after %.2f s; first frame %s, at rest %s" % [settled_after / 60.0, mm(trace[0]), mm(trace.back())])
	var dips := []
	for side in sides:
		var ends: float = minf(start_gap[side], axis_gap.call(side))
		if (nearest[side] as float) < ends - 0.01:
			dips.append(side)
		print("INFO  %s wrist on its way to the pistol: nearest %.3f m from the body's axis (starts %.3f m, ends %.3f m)" % [side, nearest[side], start_gap[side], axis_gap.call(side)])
	check("on the way neither wrist dips nearer the body's axis than where it starts and ends (no hand through the torso)", dips.is_empty(), str(dips))
	metric("hold_switch_settle_s", settled_after / 60.0)
	unit.switch_weapon(0)
	await sim_seconds(0.3)

	# -- the reload is drawn: the gun rolls, the left hand goes to the pouch and the magazine well and comes back
	# untyped on purpose: naming the weapon classes in this script breaks their load (see the skin rifle check)
	var gun: Node3D = unit.current_weapon
	var fx: Node = gun.get_node_or_null("FX")
	if check("the drawn weapon has an FX node to draw its reload", fx != null):
		var was_enabled: bool = fx.get("enabled")
		fx.set("enabled", true)
		var left: Node3D = gun.call("grip", &"LeftGrip")
		var model: Node3D = gun.get_node("Model")
		var left_home := gun.to_local(left.global_position)
		var up_home := model.transform.basis.y.normalized()
		var travel := 0.0
		var worst_gap := 0.0
		var roll := 0.0
		var mag_seen := false
		gun.set("current_ammo", 1)
		gun.call("start_reload")
		for i in ceili(float(gun.get("stats").get("reload_time")) * 60.0) + 4:
			await frames(1)
			travel = maxf(travel, gun.to_local(left.global_position).distance_to(left_home))
			worst_gap = maxf(worst_gap, v.hold_gap().y)
			roll = maxf(roll, rad_to_deg(model.transform.basis.y.normalized().angle_to(up_home)))
			for child in left.get_children():
				mag_seen = mag_seen or (child is MeshInstance3D and (child as MeshInstance3D).visible)
		if gun.get("is_reloading"):
			gun.call("finish_reload")
		await frames(3)
		var back_home := gun.to_local(left.global_position).distance_to(left_home)
		var level := rad_to_deg(model.transform.basis.y.normalized().angle_to(up_home))
		check("a reload moves the left hand off the fore-end (over 15 cm) and the gun rolls over 20 degrees",
			travel > 0.15 and roll > 20.0, "hand travel %.2f m, roll %.0f degrees" % [travel, roll])
		check("the left palm stays on its moving grip through the reload (gap under 3 cm every frame)", worst_gap < 0.03, "worst %.1f mm" % (worst_gap * 1000.0))
		check("a magazine shows in the left hand during the reload, and after it the hand and the gun are home (1 mm, 1 degree)",
			mag_seen and back_home <= 0.001 and level <= 1.0, "magazine seen %s, hand %.2f mm off, gun %.2f degrees off" % [mag_seen, back_home * 1000.0, level])
		metric("reload_left_hand_travel_m", travel)
		metric("reload_worst_left_gap_m", worst_gap)
		fx.set("enabled", was_enabled)


	# -- death lets go at once, a respawn takes hold again
	v.set_process(true)
	await frames(2)
	var updates: int = seen["frames"]
	unit.health_component.take_damage(1000.0, false, null)
	check("the hands let go the frame the unit dies (holds_weapon() is false, no gap is reported)", not v.holds_weapon() and v.hold_gap() == Vector2(INF, INF))
	await frames(3)
	var sk: Skeleton3D = v.model.find_children("*", "Skeleton3D", true, false)[0]
	var clip_wrist: Vector3 = sk.global_transform * sk.get_bone_global_pose(sk.find_bone(v.skin.bone_prefix + "RightHand")).origin
	check("and the arms are back on the clip's pose (the skeleton was updated without the hold)", seen["frames"] > updates and (seen["Right"]["wrist"] as Vector3).distance_to(clip_wrist) <= 0.001,
		"%d updates since death, wrist %.1f mm from the clip's" % [seen["frames"] - updates, (seen["Right"]["wrist"] as Vector3).distance_to(clip_wrist) * 1000.0])
	unit.health_component.reset()
	unit.reset_for_respawn()
	var held_at_once := v.holds_weapon()
	await frames(3)
	said = v.hold_gap()
	read = own_gap.call()
	check("a respawn restores the hold within 3 frames", held_at_once and v.holds_weapon() and absf(said.x - read.x) <= 0.005 and absf(said.y - read.y) <= 0.005 and absf(said.x - standing.x) <= 0.02,
		"hold says %s; read %s; before death %s" % [mm(said), mm(read), mm(standing)])

# The loop clips of a model: feet stay near the ground, the hips do not wander, the loop closes.
# A model fit for the two-handed hold must pass (FAIL); on any other model a miss is listed (WARN).
func clip_checks(unit: BaseCharacter, strict: bool) -> void:
	var v: CharacterVisual = unit.visual
	var player_node: AnimationPlayer = v.animation_player
	var sk: Skeleton3D = v.model.find_children("*", "Skeleton3D", true, false)[0]
	var prefix: String = v.skin.bone_prefix
	var metres := sk.global_transform.basis.get_scale().x
	var feet: Array[int] = []
	for bone_name: String in ["LeftFoot", "RightFoot", "LeftToeBase", "RightToeBase"]:
		if sk.find_bone(prefix + bone_name) >= 0:
			feet.append(sk.find_bone(prefix + bone_name))
	var hips := sk.find_bone(prefix + "Hips")
	if feet.is_empty() or hips < 0:
		skip("loop clips: feet, hips, loop closure", "the model has no %sHips / foot bones" % prefix)
		return
	var lowest := func(pose: bool) -> float:
		var y := INF
		for bone in feet:
			y = minf(y, (sk.get_bone_global_pose(bone) if pose else sk.get_bone_global_rest(bone)).origin.y)
		return y * metres
	var rest_foot: float = lowest.call(false)
	v.set_process(false) # the visual must not pick a clip while this seeks through them
	var durations := {}
	for clip in CharacterVisual.CLIPS:
		if clip == &"death" or not player_node.has_animation(clip):
			continue
		var anim := player_node.get_animation(clip)
		var foot_lo := INF
		var foot_hi := -INF
		var travel := 0.0
		var start := Vector2.ZERO
		player_node.stop()
		player_node.play(clip, 0.0)
		for phase in 12:
			player_node.seek(anim.length * phase / 12.0, true)
			var foot: float = (lowest.call(true) as float) - rest_foot
			foot_lo = minf(foot_lo, foot)
			foot_hi = maxf(foot_hi, foot)
			var at := sk.get_bone_global_pose(hips).origin * metres
			if phase == 0:
				start = Vector2(at.x, at.z)
			travel = maxf(travel, Vector2(at.x, at.z).distance_to(start))
		# the loop: first key against last key of every track
		var worst_turn := 0.0
		var worst_bone := ""
		var drift := 0.0
		for track in anim.get_track_count():
			var last := anim.track_get_key_count(track) - 1
			if last < 1:
				continue
			if anim.track_get_type(track) == Animation.TYPE_ROTATION_3D:
				var turn := rad_to_deg((anim.track_get_key_value(track, 0) as Quaternion).angle_to(anim.track_get_key_value(track, last) as Quaternion))
				if turn > worst_turn:
					worst_turn = turn
					worst_bone = anim.track_get_path(track).get_concatenated_subnames()
			elif anim.track_get_type(track) == Animation.TYPE_POSITION_3D and anim.track_get_path(track).get_concatenated_subnames() == prefix + "Hips":
				var moved: Vector3 = ((anim.track_get_key_value(track, last) as Vector3) - (anim.track_get_key_value(track, 0) as Vector3)) * metres
				drift = Vector2(moved.x, moved.z).length()
		if clip == &"jump":
			print("INFO  clip jump is an airborne pose: its feet are not held to the floor (measured %.1f to %.1f cm above rest)" % [foot_lo * 100.0, foot_hi * 100.0])
		else:
			gated("clip %s: the lowest foot bone stays within -4 / +12 cm of its rest height over 12 phases" % clip, foot_lo >= -0.04 and foot_hi <= 0.12, strict, "%.1f to %.1f cm" % [foot_lo * 100.0, foot_hi * 100.0])
		gated("clip %s: the hips travel at most 12 cm sideways and end within 1 cm of where they start" % clip, travel <= 0.12 and drift <= 0.01, strict, "travel %.1f cm, start to end %.2f cm" % [travel * 100.0, drift * 100.0])
		gated("clip %s: the loop closes (no bone turns more than 3 degrees between its first and last frame)" % clip, worst_turn <= 3.0, strict, "worst %.1f degrees on %s" % [worst_turn, worst_bone])
		if clip in [&"walk", &"back", &"strafe_l", &"strafe_r"]:
			durations[clip] = anim.length
	if durations.size() >= 2:
		var longest: float = durations.values().max()
		gated("the walk, back and strafe clips last within 10 % of each other", (longest - (durations.values().min() as float)) / longest <= 0.10, strict, str(durations))
	else:
		skip("the walk, back and strafe clips last within 10 % of each other", "this model carries only %s of walk, back, strafe_l, strafe_r" % str(durations.keys()))
	player_node.stop()
	v.set_process(true)

func run() -> void:
	base_bodies() # D20: this suite measures the base body (100 HP, 6.5 m/s, the SMG)
	# ---------- constants ----------
	check("PRD 3.1: run 6.5, backward 4.2, jump 5.2, gravity 9.8, fall x1.2",
		BaseCharacter.RUN_SPEED == 6.5 and BaseCharacter.BACKWARD_SPEED == 4.2 and BaseCharacter.JUMP_VELOCITY == 5.2 and BaseCharacter.GRAVITY == 9.8 and BaseCharacter.FALL_MULTIPLIER == 1.2)
	check("PRD 3.3: bandage 14 s cooldown, 3 s; blazing 20 s cooldown, 6 s; burn 5 dps for 3 s",
		BaseCharacter.BANDAGE_COOLDOWN == 14.0 and BaseCharacter.BANDAGE_TICKS * BaseCharacter.BANDAGE_TICK_INTERVAL == 3.0 and BaseCharacter.BLAZING_COOLDOWN == 20.0 and BaseCharacter.BLAZING_DURATION == 6.0
		and BaseCharacter.BURN_TICKS * BaseCharacter.BURN_TICK_INTERVAL * BaseCharacter.BURN_DAMAGE_PER_SEC == 15.0)

	var c := lone_character()
	var enemy := lone_character(BaseCharacter.Team.RED, Vector3(10, 0, 0))
	await frames(3)

	# ---------- bandage ----------
	var used := [0]
	c.ability_bandage_used.connect(func(): used[0] += 1)
	c.health_component.current_hp = 50.0
	c.use_bandage()
	c.use_bandage()
	check("bandage starts the 14 s cooldown and fires its signal once", c.bandage_cooldown_timer == 14.0 and used[0] == 1 and c.bandage_ticks_remaining == 6)
	var healed := -total_damage(c, 3.1)
	near("bandage heals 40 hp over 3 s", healed, 40.0, 0.01, " hp")
	check("the heal stops after its 6 ticks", c.bandage_ticks_remaining == 0 and absf(-total_damage(c, 1.0)) < 0.001)
	c.health_component.current_hp = 50.0
	c.use_bandage()
	check("cannot re-use while on cooldown (4 s in)", c.bandage_ticks_remaining == 0 and used[0] == 1)
	for i in roundi(9.8 * 60):
		c.process_abilities_and_buffs(TICK)
	c.use_bandage()
	check("still cooling at 13.9 s after use", used[0] == 1, "cooldown %.2f s left" % c.bandage_cooldown_timer)
	for i in 12:
		c.process_abilities_and_buffs(TICK)
	c.use_bandage()
	check("ready again at ~14 s", used[0] == 2, "cooldown %.2f s left" % c.bandage_cooldown_timer)
	c.bandage_ticks_remaining = 0
	c.health_component.current_hp = 90.0
	c.bandage_cooldown_timer = 0.0
	c.use_bandage()
	total_damage(c, 3.2)
	check("a heal never overshoots max hp", c.health_component.current_hp == 100.0)
	c.health_component.is_dead = true
	c.bandage_cooldown_timer = 0.0
	c.use_bandage()
	check("a dead unit cannot bandage", c.bandage_ticks_remaining == 0)
	c.health_component.reset()

	# ---------- burn ----------
	enemy.apply_burn_debuff(c)
	near("burn deals 15 over 3 s", total_damage(enemy, 3.2), 15.0, 0.01, " hp")
	check("burn ends on its own", enemy.burn_ticks_remaining == 0 and total_damage(enemy, 1.0) == 0.0)
	enemy.health_component.reset()
	enemy.apply_burn_debuff(c)
	total_damage(enemy, 1.2)
	var mid_hp: float = enemy.health_component.current_hp
	enemy.apply_burn_debuff(c)
	var rest := total_damage(enemy, 3.2)
	near("re-applying burn refreshes it (6 fresh ticks), it does not stack", rest, 15.0, 0.01, " hp")
	check("2 ticks (5 hp) were already burnt before the refresh", absf(mid_hp - 95.0) < 0.01, "%.1f" % mid_hp)
	enemy.health_component.current_hp = 4.0
	var killer := []
	enemy.health_component.died.connect(func(k): killer.append(k))
	enemy.apply_burn_debuff(c)
	total_damage(enemy, 1.2)
	check("a burn kill credits the unit that lit the fuse", enemy.health_component.is_dead and killer == [c])
	enemy.health_component.reset()
	enemy.burn_ticks_remaining = 0

	# ---------- blazing barrel ----------
	var blaze := [0]
	c.ability_blazing_used.connect(func(): blaze[0] += 1)
	c.use_blazing_barrel()
	c.use_blazing_barrel()
	check("blazing barrel: one use, 20 s cooldown, 6 s active", blaze[0] == 1 and c.blazing_cooldown_timer == 20.0 and c.is_blazing_active())
	for i in 350:
		c.process_abilities_and_buffs(TICK)
	check("still blazing at 5.8 s", c.is_blazing_active())
	for i in 12:
		c.process_abilities_and_buffs(TICK)
	check("blazing ends at 6 s", not c.is_blazing_active())
	for i in roundi(14.0 * 60):
		c.process_abilities_and_buffs(TICK)
	c.use_blazing_barrel()
	check("ready again once the full 20 s are over", blaze[0] == 2, "%d uses" % blaze[0])

	# ---------- damage interrupts the bandage ----------
	c.health_component.current_hp = 40.0
	c.bandage_cooldown_timer = 0.0
	c.use_bandage()
	for i in 20:
		c.process_abilities_and_buffs(TICK)
	c.health_component.take_damage(5.0, false, enemy)
	check("taking damage restarts the 0.5 s tick timer", absf(c.bandage_tick_timer - 0.5) < 0.001, "%.2f" % c.bandage_tick_timer)
	c.bandage_ticks_remaining = 0
	c.health_component.reset()

	# ---------- weapon switching ----------
	var names := []
	c.weapon_switched.connect(func(n): names.append(n))
	check("two weapons, SMG drawn, pistol holstered", c.weapons.size() == 2 and c.current_weapon == c.weapons[0] and c.weapons[0].visible and not c.weapons[1].visible)
	c.switch_weapon(1)
	check("switching draws the pistol and hides the SMG", c.current_weapon is PugPistol and c.weapons[1].visible and not c.weapons[0].visible and names == ["Pug Pistol"])
	c.switch_weapon(1)
	c.switch_weapon(7)
	c.switch_weapon(-1)
	check("same slot, or a slot that does not exist, does nothing", names.size() == 1 and c.current_weapon is PugPistol)
	c.weapons[1].current_ammo = 2
	c.weapons[1].start_reload()
	c.switch_weapon(0)
	check("cannot switch away mid-reload", c.current_weapon is PugPistol and names.size() == 1)
	c.weapons[1].finish_reload()
	c.switch_weapon(0)
	check("after the reload the switch works", c.current_weapon is PeashooterSMG and names.size() == 2)

	# ---------- respawn reset ----------
	c.apply_burn_debuff(enemy)
	c.bandage_cooldown_timer = 0.0
	c.use_bandage()
	c.use_blazing_barrel()
	c.current_weapon.current_ammo = 3
	c.switch_weapon(1)
	c.reset_for_respawn()
	check("reset_for_respawn clears buffs, debuffs, cooldowns, refills ammo and re-draws the SMG",
		c.burn_ticks_remaining == 0 and c.bandage_ticks_remaining == 0 and c.bandage_cooldown_timer == 0.0 and c.blazing_cooldown_timer == 0.0 and not c.is_blazing_active()
		and c.weapons.all(func(w): return w.current_ammo == w.stats.magazine_size) and c.current_weapon is PeashooterSMG and c.weapons[0].visible and not c.weapons[1].visible)

	# ---------- death: the body topples, the gun goes, a respawn stands it up again ----------
	var topple := lone_character(BaseCharacter.Team.RED, Vector3(40, 0, 0))
	await frames(3)
	# A model with a death clip is laid down by the clip (the node stays upright: body_up() reads the spine);
	# a model without one topples as a whole (the node's own up axis ends horizontal).
	var death_clip: bool = topple.visual.animation_player != null and topple.visual.animation_player.has_animation(&"death")
	var up_before: float = topple.visual.body_up().y if death_clip else topple.visual.global_transform.basis.y.normalized().y
	topple.health_component.take_damage(1000.0, false, null)
	check("a dead unit is in the death state", topple.visual.locomotion_state() == &"death")
	await sim_seconds(maxf(0.6, topple.visual.animation_player.get_animation(&"death").length + 0.2) if death_clip else 0.6)
	var up_after: float = topple.visual.body_up().y if death_clip else topple.visual.global_transform.basis.y.normalized().y
	if death_clip:
		check("a dead unit's death clip lays the body down (spine from within 45 degrees of upright to within 20 degrees of flat) and its weapon is hidden", up_before > 0.7 and absf(up_after) < 0.35 and not topple.weapon_holder.visible, "spine up %.2f -> %.2f" % [up_before, up_after])
		var held_up: float = up_after
		await sim_seconds(0.5)
		check("the death clip does not loop: the body holds its last frame", topple.visual.animation_player.get_animation(&"death").loop_mode == Animation.LOOP_NONE and absf(topple.visual.body_up().y - held_up) < 0.01
			and is_equal_approx(topple.visual.global_transform.basis.y.normalized().y, 1.0), "spine up %.2f -> %.2f half a second later" % [held_up, topple.visual.body_up().y])
	else:
		check("a dead unit's model lies down (its up axis ends horizontal) and its weapon is hidden", up_before > 0.99 and absf(up_after) < 0.05 and not topple.weapon_holder.visible, "up %.2f -> %.2f" % [up_before, up_after])
		var lying_dir: Vector3 = topple.visual.global_transform.basis.y.normalized()
		var back: Vector3 = topple.global_transform.basis.z
		check("it falls backwards (away from where it faced)", lying_dir.dot(back) > 0.95, "dot %.2f" % lying_dir.dot(back))
	topple.health_component.reset()
	topple.reset_for_respawn()
	await frames(2)
	check("respawn stands the model up again and shows the weapon", topple.visual.global_transform.basis.y.normalized().y > 0.99 and topple.weapon_holder.visible and topple.visual.transform.basis.is_equal_approx(topple.visual.rest_basis)
		and topple.visual.body_up().y > 0.7 and topple.visual.locomotion_state() != &"death", "spine up %.2f" % topple.visual.body_up().y)
	topple.remove_from_group("characters")
	topple.queue_free()

	# ---------- looks ----------
	var blue_unit := lone_character(BaseCharacter.Team.BLUE, Vector3(-30, 0, 0))
	var red_unit := lone_character(BaseCharacter.Team.RED, Vector3(30, 0, 0))
	await frames(3)
	# Team identity. Every skin wears a team-colour outline (it works over any texture); the untextured robot
	# is also painted in flat team colours. Before the toon pass this read a StandardMaterial3D override.
	var outline_b: Color = ((blue_unit.visual.model.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D).material_overlay as ShaderMaterial).get_shader_parameter("outline_color")
	var outline_r: Color = ((red_unit.visual.model.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D).material_overlay as ShaderMaterial).get_shader_parameter("outline_color")
	check("blue unit wears a blue outline, red unit a red one (b > r channel for blue, r > b for red)", outline_b.b > outline_b.r + 0.3 and outline_r.r > outline_r.b + 0.3, "%s / %s" % [outline_b, outline_r])
	check("every mesh of the model carries the outline", blue_unit.visual.model.find_children("*", "MeshInstance3D", true, false).all(func(m): return (m as MeshInstance3D).material_overlay != null))
	check("the outline colour is the unit's team colour", outline_b.is_equal_approx(CharacterVisual.TEAM_COLORS[BaseCharacter.Team.BLUE]) and blue_unit.visual.team_color().is_equal_approx(outline_b))
	if blue_unit.visual.skin.repaint_in_team_colours:
		var torso_b: MeshInstance3D = blue_unit.visual.find_child("torso", true, false)
		var torso_r: MeshInstance3D = red_unit.visual.find_child("torso", true, false)
		var cb: Color = (torso_b.material_override as ShaderMaterial).get_shader_parameter("albedo")
		var cr: Color = (torso_r.material_override as ShaderMaterial).get_shader_parameter("albedo")
		check("blue torso reads blue, red torso reads red (b > r channel for blue, r > b for red)", cb.b > cb.r + 0.3 and cr.r > cr.b + 0.3, "%s / %s" % [cb, cr])
		var leg: MeshInstance3D = blue_unit.visual.find_child("leg-left", true, false)
		check("legs are neutral trousers on both teams", ((leg.material_override as ShaderMaterial).get_shader_parameter("albedo") as Color).is_equal_approx(CharacterVisual.TROUSER_COLOR))
	else:
		# a textured skin keeps its own texture on every surface: nothing is painted over it
		var kept := true
		var textured := 0
		for m in blue_unit.visual.model.find_children("*", "MeshInstance3D", true, false):
			var mi := m as MeshInstance3D
			kept = kept and mi.material_override == null
			for surface in mi.mesh.get_surface_count():
				var toon := mi.get_active_material(surface) as ShaderMaterial
				if toon and toon.get_shader_parameter("albedo_tex") != null:
					textured += 1
		check("a textured skin is not painted over, and its texture reaches the toon material", kept and textured > 0, "%d textured surfaces" % textured)
	# the pistol is a Kenney model on every skin (a skin may bring its own, untextured, rifle)
	var weapon_mesh := blue_unit.weapons[1].get_node("Model").find_children("*", "MeshInstance3D", true, false)
	if skin_of(blue_unit).smg_model_path == "":
		weapon_mesh += blue_unit.weapons[0].get_node("Model").find_children("*", "MeshInstance3D", true, false)
	check("the weapon models keep the Kenney palette texture (colormap.png is in the repo)", weapon_mesh.size() > 0 and weapon_mesh.all(func(m): return ((m as MeshInstance3D).get_active_material(0) as ShaderMaterial).get_shader_parameter("albedo_tex") != null))
	for unit: BaseCharacter in [blue_unit, red_unit]:
		var own_gun: String = skin_of(unit).smg_model_path
		if own_gun == "":
			continue
		# not typed as WeaponBase: in Godot 4.3 naming that class in this script before the weapon scenes load leaves
		# every PeashooterSMG without its stats (a script load cycle; measured, 2 'duplicate on null' errors per unit)
		var rifle: Node3D = unit.weapons[0]
		var rifle_model := rifle.get_node("Model") as Node3D
		var toon := rifle_model.find_children("*", "MeshInstance3D", true, false).all(func(m): return (m as MeshInstance3D).mesh.get_surface_count() > 0 and (m as MeshInstance3D).get_active_material(0) is ShaderMaterial)
		check("%s wears its skin's own rifle: the muzzle and both grips are the model's own, at real size, in the toon look" % unit.character_name,
			rifle_model.scene_file_path == own_gun and rifle_model.is_ancestor_of(rifle.get("muzzle_point")) and rifle_model.is_ancestor_of(rifle.get("hold")) and rifle.grip(&"RightGrip") != null and rifle.grip(&"LeftGrip") != null
			and rifle_model.global_transform.basis.is_equal_approx(unit.global_transform.basis) and toon and rifle.stats.damage_torso == load("res://data/weapons/peashooter_smg.tres").damage_torso and rifle is PeashooterSMG,
			"%s, muzzle %s" % [rifle_model.scene_file_path, rifle.to_local(rifle.muzzle_point.global_position).snapped(Vector3.ONE * 0.001)])
	check("the pistol sits at the skin's pistol offset from the mount", blue_unit.weapons[1].position.is_equal_approx(skin_of(blue_unit).pistol_offset), str(blue_unit.weapons[1].position))
	check("one skin is installed and its model exists", blue_unit.visual.skin != null and blue_unit.visual.skin.exists(), blue_unit.visual.skin.model_path if blue_unit.visual.skin else "none")
	near("blue and red stand equally tall (model_height within 1 mm), whatever models they wear", blue_unit.visual.model_height, red_unit.visual.model_height, 0.001, " m")
	check("idle/walk/jump clips exist; idle and walk loop", blue_unit.visual.animation_player != null and ["idle", "walk", "jump"].all(func(n): return blue_unit.visual.animation_player.has_animation(n))
		and blue_unit.visual.animation_player.get_animation("idle").loop_mode == Animation.LOOP_LINEAR and blue_unit.visual.animation_player.get_animation("walk").loop_mode == Animation.LOOP_LINEAR)
	check("a standing unit on no ground plays 'jump' (falling), never a stuck clip", blue_unit.visual.animation_player.current_animation in ["idle", "jump"], blue_unit.visual.animation_player.current_animation)

	# model height must match the hitboxes
	blue_unit.visual.animation_player.play("idle")
	await frames(4)
	var box := AABB()
	var first := true
	for m in blue_unit.visual.model.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		var b: AABB = mi.global_transform * mi.get_aabb()
		box = b if first else box.merge(b)
		first = false
	var height: float = box.size.y
	metric("model_height_m", height)
	between("character model is as tall as its hitboxes (1.6 to 2.0 m)", height, 1.6, 2.0, " m")
	near("the height the visual measured at load matches the model on screen", blue_unit.visual.model_height, height, 0.12, " m")
	var head_y: float = blue_unit.get_node("HitBoxes/HeadHitBox").global_position.y - blue_unit.global_position.y
	between("head hitbox is centred inside the upper part of the model", head_y, box.position.y - blue_unit.global_position.y + height * 0.8, box.end.y - blue_unit.global_position.y, " m above feet")

	var skin: CharacterSkin = blue_unit.visual.skin
	var head_shape := blue_unit.get_node("HitBoxes/HeadHitBox/CollisionShape3D").shape as SphereShape3D
	var torso_shape := blue_unit.get_node("HitBoxes/TorsoHitBox/CollisionShape3D").shape as BoxShape3D
	near("the head hit box is sized from the model's height by the skin's proportion", head_shape.radius, skin.head_radius * blue_unit.visual.model_height, 0.001, " m")
	check("the body hit box reaches from the body's centre to just under the head box (no gap a bullet slips through)",
		absf((blue_unit.get_node("HitBoxes/TorsoHitBox").position.y + torso_shape.size.y * 0.5) - (head_y - head_shape.radius)) < 0.12,
		"body top %.2f, head bottom %.2f" % [blue_unit.get_node("HitBoxes/TorsoHitBox").position.y + torso_shape.size.y * 0.5, head_y - head_shape.radius])
	check("each unit owns its hit shapes (fitting one unit does not resize another)", head_shape != (red_unit.get_node("HitBoxes/HeadHitBox/CollisionShape3D").shape))
	check("0.9 m above the feet is inside the body box on every skin (the suites fire body shots at that height)",
		absf(0.9 - blue_unit.get_node("HitBoxes/TorsoHitBox").position.y) < torso_shape.size.y * 0.5)
	near("bots aim at this unit's centre of mass, from the skin", blue_unit.aim_height, skin.aim_height * blue_unit.visual.model_height, 0.001, " m")
	check("the gun sits at the skin's mount", blue_unit.weapon_holder.position.is_equal_approx(skin.weapon_mount))

	# ---------- which clip a moving body plays (a pure function) ----------
	var every_clip := func(_clip: StringName) -> bool: return true
	var old_clips := func(clip: StringName) -> bool: return clip in [&"idle", &"walk", &"jump"]
	var heading := func(deg: float, speed: float = 5.0) -> Vector3: return Vector3(sin(deg_to_rad(deg)), 0.0, -cos(deg_to_rad(deg))) * speed # 0 = ahead, 90 = right
	var wrong := []
	for case: Array in [[0.0, &"walk"], [49.0, &"walk"], [-49.0, &"walk"], [51.0, &"strafe_r"], [-51.0, &"strafe_l"], [90.0, &"strafe_r"], [-90.0, &"strafe_l"],
			[129.0, &"strafe_r"], [-129.0, &"strafe_l"], [131.0, &"back"], [-131.0, &"back"], [180.0, &"back"]]:
		var got: StringName = CharacterVisual.pick_clip(heading.call(case[0]), true, false, every_clip)
		if got != case[1]:
			wrong.append("%s deg -> %s, want %s" % [case[0], got, case[1]])
	check("pick_clip: ahead within 50 degrees walks, beyond 130 degrees backs, between them strafes left or right", wrong.is_empty(), str(wrong))
	wrong = []
	for case: Array in [[54.0, &"walk", &"walk"], [56.0, &"walk", &"strafe_r"], [46.0, &"strafe_r", &"strafe_r"], [44.0, &"strafe_r", &"walk"], [-46.0, &"strafe_l", &"strafe_l"],
			[126.0, &"back", &"back"], [124.0, &"back", &"strafe_r"], [134.0, &"strafe_r", &"strafe_r"], [136.0, &"strafe_r", &"back"], [52.0, &"idle", &"strafe_r"]]:
		var got: StringName = CharacterVisual.pick_clip(heading.call(case[0]), true, false, every_clip, case[1])
		if got != case[2]:
			wrong.append("%s deg while in %s -> %s, want %s" % [case[0], case[1], got, case[2]])
	check("pick_clip: a 10 degree band of hysteresis on each sector edge (the clip in use holds 5 degrees past the edge)", wrong.is_empty(), str(wrong))
	check("pick_clip: standing (<= 0.5 m/s) idles, in the air jumps, dead plays death; speed alone never picks a sector",
		CharacterVisual.pick_clip(heading.call(90.0, 0.5), true, false, every_clip) == &"idle" and CharacterVisual.pick_clip(heading.call(90.0, 0.51), true, false, every_clip) == &"strafe_r"
		and CharacterVisual.pick_clip(heading.call(0.0), false, false, every_clip) == &"jump" and CharacterVisual.pick_clip(heading.call(0.0), false, true, every_clip) == &"death"
		and CharacterVisual.pick_clip(Vector3(0.0, -9.0, 0.0), true, false, every_clip) == &"idle")
	check("pick_clip: a model without back or strafe clips walks there, and without a death clip plays none (it topples)",
		CharacterVisual.pick_clip(heading.call(180.0), true, false, old_clips) == &"walk" and CharacterVisual.pick_clip(heading.call(90.0), true, false, old_clips) == &"walk"
		and CharacterVisual.pick_clip(heading.call(-90.0), true, false, old_clips) == &"walk" and CharacterVisual.pick_clip(Vector3.ZERO, true, true, old_clips) == &""
		and CharacterVisual.pick_state(heading.call(180.0), true, false) == &"back")
	var looping := []
	for clip in CharacterVisual.CLIPS:
		if blue_unit.visual.animation_player.has_animation(clip) and (blue_unit.visual.animation_player.get_animation(clip).loop_mode == Animation.LOOP_LINEAR) == (clip == &"death"):
			looping.append(clip)
	check("every clip the model carries loops, except death", looping.is_empty(), str(looping))

	# ---------- the two-handed weapon hold ----------
	var holder := lone_character(BaseCharacter.Team.BLUE, Vector3(-60, 0, 40))
	await frames(4)
	if holder.visual.skin.bone_prefix == "":
		skip("two-handed hold: solver exactness, elbows, reach clamp, independent gap reading, death, respawn, weapon switch; loop clip checks", "the skin in use (%s) names no bone prefix: it has no skeleton hold" % holder.visual.skin.model_path)
		check("a skin without a skeleton hold reports that it holds nothing", not holder.visual.holds_weapon() and not holder.visual.fit_for_two_hands() and holder.visual.hold_gap() == Vector2(INF, INF))
	else:
		await hold_checks(holder)
		await clip_checks(holder, holder.visual.fit_for_two_hands())
	holder.remove_from_group("characters")
	holder.queue_free()

	# ---------- sound players do not pile up ----------
	# A unit has one polyphonic voice; a sound used to make (and later free) a player node each time.
	var players_before := c.find_children("*", "AudioStreamPlayer3D", true, false).size()
	var voiced := [0]
	c.visual.voiced.connect(func(_stream): voiced[0] += 1)
	for i in 6:
		c.visual.play_sfx(CharacterVisual.SFX_POP)
	await frames(3)
	var added_players := c.find_children("*", "AudioStreamPlayer3D", true, false).size() - players_before
	check("six one-shot sounds play on the unit's one voice: no player node is made", voiced[0] == 6 and added_players == 0, "%d voiced, %d new nodes" % [voiced[0], added_players])
	voiced[0] = 0
	for i in 20:
		c.health_component.take_damage(0.5, false, null)
	check("a hail of hits plays the hurt sound at most once per 120 ms", voiced[0] <= 1, "%d hurt sounds for 20 hits in one frame" % voiced[0])

	for u in [c, enemy, blue_unit, red_unit]:
		u.remove_from_group("characters")
		u.queue_free()
	await frames(2)

	# ---------- the player on real ground ----------
	await boot(11)
	for b in characters():
		if not b is Player:
			b.set_physics_process(false)
			var br := brain_of(b)
			if br:
				br.set_physics_process(false)
	var p := player()
	place(p, Vector3(-20, 0.1, 25))
	p.rotation.y = 0.0
	await sim_seconds(0.5)
	var hspeed := func() -> float: return Vector2(p.velocity.x, p.velocity.z).length()

	Input.action_press("move_backward")
	await sim_seconds(0.6)
	near("walking backward tops out at 4.2 m/s", hspeed.call(), 4.2, 0.05, " m/s")
	Input.action_release("move_backward")
	await sim_seconds(0.5)
	Input.action_press("move_forward")
	Input.action_press("move_right")
	await sim_seconds(0.6)
	var diag: float = hspeed.call()
	near("running diagonally is no faster than straight (6.5 m/s)", diag, 6.5, 0.05, " m/s")
	Input.action_release("move_forward")
	Input.action_release("move_right")
	await sim_seconds(0.5)
	Input.action_press("move_right")
	await sim_seconds(0.6)
	near("strafing runs at full 6.5 m/s", hspeed.call(), 6.5, 0.05, " m/s")
	Input.action_release("move_right")
	await sim_seconds(0.5)

	# falls faster than it rises (x1.2 on the way down)
	place(p, Vector3(-20, 8.0, 25))
	p.velocity = Vector3.ZERO
	var t_fall := 0
	while (t_fall < 3 or not p.is_on_floor()) and t_fall < 400:
		await physics_frame
		t_fall += 1
	var ideal := sqrt(2.0 * 8.0 / (9.8 * 1.2))
	near("dropping 8 m takes sqrt(2h / (g * 1.2)) seconds", t_fall / 60.0, ideal, 0.1, " s")
	check("landing stops the fall (velocity.y resets, on floor)", p.is_on_floor() and absf(p.velocity.y) < 0.5)

	# a held jump key is a single jump, a second press mid-air does nothing
	var jumps := [0]
	p.jumped.connect(func(): jumps[0] += 1)
	Input.action_press("jump")
	await frames(2)
	Input.action_release("jump")
	await frames(10)
	Input.action_press("jump")
	await frames(2)
	Input.action_release("jump")
	await sim_seconds(1.0)
	check("no double jump: two presses in the air make one jump", jumps[0] == 1, "%d jumps" % jumps[0])

	# the hill is climbable at run speed
	place(p, Vector3(-17, 0.1, 6))
	p.rotation.y = -PI / 2.0
	await sim_seconds(0.3)
	Input.action_press("move_forward")
	await sim_seconds(1.6)
	Input.action_release("move_forward")
	check("running up the 25 degree hillside gains height (not blocked)", p.global_position.y > 1.5, "y = %.2f at x = %.1f" % [p.global_position.y, p.global_position.x])

	# ---------- the hold while the body moves (the strict checks) ----------
	# Sampled every frame for 1 s each of standing, running ahead, backing, both strafes and falling. The limits
	# (right palm within 1 cm of its grip, left within 2 cm, reach <= 0.97) apply to a model that can reach every
	# grip of its guns standing in its hold stance: fit_for_two_hands(). On a model that cannot, the numbers are
	# measured and the check is skipped out loud.
	var pv: CharacterVisual = p.visual
	var moves := [["standing", [], &"idle"], ["running ahead", ["move_forward"], &"walk"], ["backing", ["move_backward"], &"back"],
		["strafing left", ["move_left"], &"strafe_l"], ["strafing right", ["move_right"], &"strafe_r"], ["falling", [], &"jump"]]
	var worst := Vector2.ZERO
	var worst_reach := 0.0
	var over := []
	var misplayed := []
	# the gun rides the chest: its muzzle keeps its height above the chest bone, whatever the clip does with the body
	var p_sk: Skeleton3D = pv.model.find_children("*", "Skeleton3D", true, false)[0] if not pv.model.find_children("*", "Skeleton3D", true, false).is_empty() else null
	var chest_bone: int = p_sk.find_bone(pv.skin.bone_prefix + WeaponHold.CHEST_BONE) if p_sk and pv.skin.bone_prefix != "" else -1
	var lifts := {}
	var mount_moved := []
	for move: Array in moves:
		place(p, Vector3(-20, 8.0 if move[2] == &"jump" else 0.1, 22))
		await sim_seconds(0.05 if move[2] == &"jump" else 0.4)
		for action: String in move[1]:
			Input.action_press(action)
		await sim_seconds(0.05 if move[2] == &"jump" else 0.3)
		var gap := Vector2.ZERO
		var far := 0.0
		var states := {}
		var clips := {}
		for i in 60:
			await frames(1)
			if pv.holds_weapon():
				gap = gap.max(pv.hold_gap())
				far = maxf(far, maxf(pv.hold_reach().x, pv.hold_reach().y))
			states[pv.locomotion_state()] = true
			clips[pv.animation_player.current_animation] = true
			if chest_bone >= 0:
				var lift: float = p.current_weapon.muzzle_point.global_position.y - (p_sk.global_transform * p_sk.get_bone_global_pose(chest_bone).origin).y
				lifts[move[0]] = [minf(lift, lifts[move[0]][0]), maxf(lift, lifts[move[0]][1])] if lifts.has(move[0]) else [lift, lift]
			if not p.weapon_holder.position.is_equal_approx(pv.skin.weapon_mount) and not mount_moved.has(move[0]):
				mount_moved.append(move[0])
		for action: String in move[1]:
			Input.action_release(action)
		worst = worst.max(gap)
		worst_reach = maxf(worst_reach, far)
		if states.size() != 1 or clips.size() != 1 or str(states.keys()[0]) != str(move[2]) or str(clips.keys()[0]) != str(CharacterVisual.clip_for(move[2], pv.animation_player.has_animation)):
			misplayed.append("%s: states %s, clips %s" % [move[0], str(states.keys()), str(clips.keys())])
		if gap.x > 0.01 or gap.y > 0.02 or far > 0.97:
			over.append("%s: %s, reach %.3f" % [move[0], mm(gap), far])
		if pv.holds_weapon():
			print("INFO  hold while %s: worst gap %s, reach %.3f" % [move[0], mm(gap), far])
	check("a moving body is in the right state and plays that state's clip: idle, walk, back, strafe_l, strafe_r, jump (1 s each)", misplayed.is_empty(), str(misplayed))
	check("the weapon holder stays at the skin's mount in every move (the gun's ride with the chest is below it, a look only)", mount_moved.is_empty(), str(mount_moved))
	if chest_bone < 0 or not pv.holds_weapon():
		skip("the muzzle keeps its height above the chest bone while running", "the skin in use (%s) has no skeleton hold or no %s bone: its gun does not ride the chest" % [pv.skin.model_path, WeaponHold.CHEST_BONE])
	else:
		var idle_lift: float = ((lifts["standing"][0] as float) + (lifts["standing"][1] as float)) * 0.5
		var off := {}
		for move_name: String in lifts:
			off[move_name] = "%.1f" % (maxf(absf((lifts[move_name][0] as float) - idle_lift), absf((lifts[move_name][1] as float) - idle_lift)) * 100.0)
		check("while running forward the muzzle's height above the chest bone stays within 3 cm of its idle value (the gun rides the chest)",
			float(off["running ahead"]) <= 3.0, "idle %.3f m above the chest; furthest from that, in cm: %s" % [idle_lift, str(off)])
	# the same with the pistol drawn, in the two moves that ask most of the arms (standing: right arm; backing: left)
	var pistol_worst := Vector2.ZERO
	var pistol_reach := 0.0
	if pv.holds_weapon():
		p.switch_weapon(1)
		for backing: bool in [false, true]:
			place(p, Vector3(-20, 0.1, 22))
			await sim_seconds(0.4)
			if backing:
				Input.action_press("move_backward")
			await sim_seconds(0.3)
			for i in 60:
				await frames(1)
				pistol_worst = pistol_worst.max(pv.hold_gap())
				pistol_reach = maxf(pistol_reach, maxf(pv.hold_reach().x, pv.hold_reach().y))
			Input.action_release("move_backward")
		p.switch_weapon(0)
		print("INFO  hold with the pistol, standing and backing: worst gap %s, reach %.3f" % [mm(pistol_worst), pistol_reach])
	await sim_seconds(0.5)
	if pv.skin.bone_prefix == "":
		skip("strict two-handed hold while standing, running, backing, strafing and falling; recoil", "the skin in use (%s) has no skeleton hold" % pv.skin.model_path)
	else:
		check("reach() never passes 0.98 while the body moves", pv.holds_weapon() and worst_reach <= WeaponHold.REACH_LIMIT + 0.00001, "worst %.4f" % worst_reach)
		metric("hold_gap_right_worst_moving_m", worst.x)
		metric("hold_gap_left_worst_moving_m", worst.y)
		# recoil: the grips ride the kick, so no gap may open while the gun jumps back
		var before_kick: Vector2 = pv.hold_gap()
		var kick_gap := Vector2.ZERO
		p.current_weapon.reset_state()
		p.fire_weapon(p.global_position + Vector3(0, 30, 0), Vector3.UP)
		for i in 20:
			await frames(1)
			kick_gap = kick_gap.max(pv.hold_gap())
		if pv.fit_for_two_hands():
			check("STRICT hold: right palm within 1 cm and left palm within 2 cm of the grips, reach <= 0.97, every frame of standing, running, backing, both strafes and falling", over.is_empty(),
				"worst %s, reach %.3f; over the limit: %s" % [mm(worst), worst_reach, str(over)])
			check("STRICT hold: no gap opens while the gun kicks", kick_gap.x <= 0.01 and kick_gap.y <= 0.02, "during the kick %s (before %s)" % [mm(kick_gap), mm(before_kick)])
			check("STRICT hold: the same limits with the pistol drawn, standing and backing", pistol_worst.x <= 0.01 and pistol_worst.y <= 0.02 and pistol_reach <= 0.97, "worst %s, reach %.3f" % [mm(pistol_worst), pistol_reach])
		else:
			skip("STRICT hold: right palm within 1 cm and left palm within 2 cm of the grips, reach <= 0.97, every frame of standing, running, backing, both strafes and falling; no gap during the kick",
				"a grip is out of reach in the hold stance (measured %s); worst gap measured %s, reach %.3f, during a kick %s" % [pv.arm_fit_report(), mm(worst), worst_reach, mm(kick_gap)])
