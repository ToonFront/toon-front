extends "res://tests/lib/test_case.gd"
# Feature clips (2026-11-23): five Mixamo clips beyond walking on both team skins, drive on the cart's riders, victory on
# the winners. The bars, chosen here (the design gives none):
#   loop closes   no bone turns more than LOOP_TURN_DEG between a loop's first and last key (the old clips' bar,
#                 unit_character); the hips end within HIPS_DRIFT_M of where they start and never wander more than
#                 TRAVEL_M sideways: the game moves the body, not the clip
#   carry's feet  the lowest foot bone stays within FOOT_BAND_M of its rest height over CARRY_PHASES phases (the brief's
#                 3 cm; walk and strafe allow -4 / +12 cm because a run lifts the support heel)
#   short clips   drive and victory last SHORT_S seconds: a loop of 2-3 s (a 3 s loop is 90 frames at 30 fps)
#   victory       (lane finale: counted from the reveal) a winner plays the big cheer within 0.2 s of the reveal, the
#                 victory loop queued after it; its hands are above its head 1 s after the reveal (arms up reads from 30 m), the clip moves;
#                 under reduced motion it holds one still pose (no bone moves more than STILL_DEG over 1 s)
#   seated boxes  a seated rider's drawn head stays within SEAT_GAP_M of its head box (D19's rule, as the crouch keeps
#                 it): the head bone's height over the head box's centre, seated against standing; a shot at the drawn
#                 head hits the head box, now and rewound by the lag compensation to a tick when the rider sat
#   no twisted    both skins play the same Mixamo motion, so their hands, forearms and head turn the same way from
#   hands         rest (model space, which ignores how each rig rolls its bones). The old clips set the bar: their
#                 worst disagreement plus AGREE_MARGIN_DEG. Measured (Blender, 8 phases): old clips 15.1 deg (death);
#                 the new clips merged straight onto the marine's older rig 21-78 deg, retargeted 3-16 deg
#   seated aim    a bot's chest aim at a seated rider (BotBrain.sample_aim_point, no error) lands in its chest box and
#                 follows the drawn chest: its height over the Spine2 bone, seated against standing, within AIM_FOLLOW_M
#                 (the chest box is 1.42 m tall, so "in the box" alone holds on the base too); its head aim lands in the
#                 head box. Measured drop (Blender, drive vs idle): Spine2 0.27-0.29 m, so 0.10 m is three times that
#                 spread and a third of the drop. A seated player's eye (the camera pivot) drops with its drawn head
#                 within EYE_FOLLOW_M (head drop 0.25-0.27 m)
#   poses         (design note 4) against tests/clips_poses.json (tools/character_pipeline/clip_poses.py): every old clip
#                 keeps its hands, elbows and head within OLD_POSE_M of the shipped GLB (the base build's) in model space,
#                 8 whole frames a clip; every new clip draws its download's pose (each bone's direction, the shipped
#                 rig's lengths, hips-relative across the ground) within NEW_POSE_M at hands, elbows, head and the index
#                 fingers' bases (a twisted hand moves them), every 3rd frame of the part the merge does not bend

const NEW_CLIPS: Array[StringName] = [&"revive", &"carry", &"drive", &"cheer", &"victory"]
const LOOP_TURN_DEG: float = 3.0
const HIPS_DRIFT_M: float = 0.01
const TRAVEL_M: float = 0.12
const FOOT_BAND_M: float = 0.03
const CARRY_PHASES: int = 24
const SHORT_S := Vector2(2.0, 3.1)
const STILL_DEG: float = 0.5
const AGREE_BONES: Array[String] = ["LeftHand", "RightHand", "LeftForeArm", "RightForeArm", "Head"]
const OLD_CLIPS: Array[StringName] = [&"idle", &"walk", &"death"]
const AGREE_MARGIN_DEG: float = 5.0
const AGREE_PHASES: int = 8
const SEAT_GAP_M: float = 0.15
const AIM_FOLLOW_M: float = 0.10
const EYE_FOLLOW_M: float = 0.05
const POSES_PATH := "res://tests/clips_poses.json"
const OLD_POSE_M: float = 0.02
const NEW_POSE_M: float = 0.05

func run() -> void:
	timeout_sec = 400.0
	for team in CharacterVisual.TEAM_SKIN_PATHS:
		skin_checks(load(CharacterVisual.TEAM_SKIN_PATHS[team]) as CharacterSkin)
	agree_checks()
	pose_checks()
	await drive_checks()
	await victory_checks(false)
	await victory_checks(true)
	await draw_check()
	await online_draw_check()
	finish()

# ---- the clips on each skin -------------------------------------------------------------------------------------

func skin_checks(skin: CharacterSkin) -> void:
	var tag := skin.model_path.get_file().get_basename()
	var model := (load(skin.model_path) as PackedScene).instantiate() as Node3D
	root.add_child(model)
	var player_node := model.find_child("AnimationPlayer", true, false) as AnimationPlayer
	var sk := model.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	var missing := NEW_CLIPS.filter(func(c: StringName) -> bool: return not player_node.has_animation(c))
	check("%s carries the five new clips %s" % [tag, str(NEW_CLIPS)], missing.is_empty(), "missing %s" % str(missing))
	for clip in NEW_CLIPS:
		if player_node.has_animation(clip):
			metric("%s_%s_s" % [tag, clip], player_node.get_animation(clip).length)
	if player_node.has_animation(&"carry"):
		loop_checks(tag, player_node, sk, skin.bone_prefix, &"carry")
		feet_check(tag, player_node, sk, skin.bone_prefix)
	for clip in [&"drive", &"victory"]:
		if player_node.has_animation(clip):
			var length := player_node.get_animation(clip).length
			check("%s %s is short: %.1f-%.1f s" % [tag, clip, SHORT_S.x, SHORT_S.y], length >= SHORT_S.x and length <= SHORT_S.y, "%.2f s" % length)
			loop_checks(tag, player_node, sk, skin.bone_prefix, clip)
	player_node.stop()
	model.queue_free()

## First key against last key of every rotation track; the hips' start against their end, and their wander
func loop_checks(tag: String, player_node: AnimationPlayer, sk: Skeleton3D, prefix: String, clip: StringName) -> void:
	var anim := player_node.get_animation(clip)
	var metres := sk.global_transform.basis.get_scale().x
	var worst := 0.0
	var worst_bone := ""
	var drift := 0.0
	for track in anim.get_track_count():
		var last := anim.track_get_key_count(track) - 1
		if last < 1:
			continue
		var bone := anim.track_get_path(track).get_concatenated_subnames()
		if anim.track_get_type(track) == Animation.TYPE_ROTATION_3D:
			var turn := rad_to_deg((anim.track_get_key_value(track, 0) as Quaternion).angle_to(anim.track_get_key_value(track, last) as Quaternion))
			if turn > worst:
				worst = turn
				worst_bone = bone
		elif anim.track_get_type(track) == Animation.TYPE_POSITION_3D and bone == prefix + "Hips":
			var moved: Vector3 = ((anim.track_get_key_value(track, last) as Vector3) - (anim.track_get_key_value(track, 0) as Vector3)) * metres
			drift = Vector2(moved.x, moved.z).length()
	var hips := sk.find_bone(prefix + "Hips")
	var travel := 0.0
	var start := Vector2.INF
	player_node.play(clip, 0.0)
	for phase in 24:
		player_node.seek(anim.length * phase / 24.0, true)
		var at := sk.get_bone_global_pose(hips).origin * metres
		if phase == 0:
			start = Vector2(at.x, at.z)
		travel = maxf(travel, Vector2(at.x, at.z).distance_to(start))
	check("%s %s loops: no bone turns more than %.0f degrees from its first to its last key" % [tag, clip, LOOP_TURN_DEG], worst <= LOOP_TURN_DEG, "worst %.2f degrees on %s" % [worst, worst_bone])
	check("%s %s stays put: the hips end within %.0f cm of the start and wander at most %.0f cm" % [tag, clip, HIPS_DRIFT_M * 100.0, TRAVEL_M * 100.0],
		drift <= HIPS_DRIFT_M and travel <= TRAVEL_M, "end %.2f cm, wander %.1f cm" % [drift * 100.0, travel * 100.0])

func feet_check(tag: String, player_node: AnimationPlayer, sk: Skeleton3D, prefix: String) -> void:
	var metres := sk.global_transform.basis.get_scale().x
	var feet: Array[int] = []
	for bone_name: String in ["LeftFoot", "RightFoot", "LeftToeBase", "RightToeBase"]:
		if sk.find_bone(prefix + bone_name) >= 0:
			feet.append(sk.find_bone(prefix + bone_name))
	var lowest := func(pose: bool) -> float:
		var y := INF
		for bone in feet:
			y = minf(y, (sk.get_bone_global_pose(bone) if pose else sk.get_bone_global_rest(bone)).origin.y)
		return y * metres
	var rest: float = lowest.call(false)
	var anim := player_node.get_animation(&"carry")
	var lo := INF
	var hi := -INF
	player_node.play(&"carry", 0.0)
	for phase in CARRY_PHASES:
		player_node.seek(anim.length * phase / float(CARRY_PHASES), true)
		var y: float = (lowest.call(true) as float) - rest
		lo = minf(lo, y)
		hi = maxf(hi, y)
	check("%s carry keeps its feet on the ground: the lowest foot bone within %.0f cm of rest over %d phases" % [tag, FOOT_BAND_M * 100.0, CARRY_PHASES],
		lo >= -FOOT_BAND_M and hi <= FOOT_BAND_M, "%.1f to %.1f cm" % [lo * 100.0, hi * 100.0])

## The turn of each AGREE_BONES bone away from its rest, in the skeleton's space, at AGREE_PHASES phases of a clip
func turns_of(skin: Array, clip: StringName) -> Array:
	var ap := skin[1] as AnimationPlayer
	var sk := skin[2] as Skeleton3D
	if not ap.has_animation(clip):
		return []
	var out := []
	ap.play(clip, 0.0)
	for phase in AGREE_PHASES:
		ap.seek(ap.get_animation(clip).length * phase / float(AGREE_PHASES), true)
		for bone in AGREE_BONES:
			var i := sk.find_bone(skin[3] + bone)
			out.append(sk.get_bone_global_pose(i).basis.get_rotation_quaternion() * sk.get_bone_global_rest(i).basis.get_rotation_quaternion().inverse())
	ap.stop()
	return out

func disagree(a: Array, b: Array) -> float:
	if a.is_empty() or b.is_empty():
		return INF
	var worst := 0.0
	for i in a.size():
		worst = maxf(worst, rad_to_deg((a[i] as Quaternion).angle_to(b[i] as Quaternion)))
	return worst

func agree_checks() -> void:
	var skins := []
	for team in CharacterVisual.TEAM_SKIN_PATHS:
		var skin := load(CharacterVisual.TEAM_SKIN_PATHS[team]) as CharacterSkin
		var model := (load(skin.model_path) as PackedScene).instantiate() as Node3D
		root.add_child(model)
		skins.append([model, model.find_child("AnimationPlayer", true, false), model.find_children("*", "Skeleton3D", true, false)[0], skin.bone_prefix])
	var bar := 0.0
	for clip in OLD_CLIPS:
		bar = maxf(bar, disagree(turns_of(skins[0], clip), turns_of(skins[1], clip)))
	metric("clips_old_disagree_deg", bar)
	bar += AGREE_MARGIN_DEG
	for clip in NEW_CLIPS:
		var worst := disagree(turns_of(skins[0], clip), turns_of(skins[1], clip))
		metric("clips_%s_disagree_deg" % clip, worst if worst < INF else -1.0)
		check("no twisted hands: on %s both skins turn hands, forearms and head the same way, within %.1f degrees (the old clips' worst + %.0f)" % [clip, bar, AGREE_MARGIN_DEG],
			worst <= bar, "worst %.1f degrees" % worst)
	for skin in skins:
		(skin[0] as Node).queue_free()

# ---- poses against the shipped GLB and the downloads -------------------------------------------------------------

func pose_checks() -> void:
	var fx = JSON.parse_string(FileAccess.get_file_as_string(POSES_PATH))
	if not fx is Dictionary:
		check("poses: %s reads" % POSES_PATH, false)
		return
	for team in CharacterVisual.TEAM_SKIN_PATHS:
		var skin := load(CharacterVisual.TEAM_SKIN_PATHS[team]) as CharacterSkin
		var tag := skin.model_path.get_file().get_basename()
		var ref: Dictionary = fx["skins"].get(tag, {})
		var model := (load(skin.model_path) as PackedScene).instantiate() as Node3D
		root.add_child(model)
		var ap := model.find_child("AnimationPlayer", true, false) as AnimationPlayer
		var sk := model.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
		var olds: Dictionary = ref.get("old", {})
		var gap := pose_gap(model, ap, sk, skin.bone_prefix, olds, fx["bones_old"], false)
		metric("clips_%s_old_pose_m" % tag, minf(gap[0], 99.0))
		check("%s: the %d old clips keep hands, elbows and head within %.0f cm of the shipped GLB" % [tag, olds.size(), OLD_POSE_M * 100.0],
			olds.size() == 7 and gap[0] <= OLD_POSE_M, "worst %.1f cm %s" % [gap[0] * 100.0, gap[1]])
		var news: Dictionary = ref.get("new", {})
		for clip in NEW_CLIPS:
			gap = pose_gap(model, ap, sk, skin.bone_prefix, {clip: news.get(clip, {})}, fx["bones_new"], true)
			metric("clips_%s_%s_pose_m" % [tag, clip], minf(gap[0], 99.0))
			var what := "the hands sit above the head as in the download" if clip == &"victory" else "it draws the download's pose"
			check("%s %s: %s (hands, elbows, head, index fingers within %.0f cm)" % [tag, clip, what, NEW_POSE_M * 100.0],
				news.has(clip) and gap[0] <= NEW_POSE_M, "worst %.1f cm %s" % [gap[0] * 100.0, gap[1]])
		ap.stop()
		model.queue_free()

## The worst distance (m) between the drawn bones and `clips`' reference rows, in the model's space; `flat` measures
## from the hips across the ground (x, z) on both sides
func pose_gap(model: Node3D, ap: AnimationPlayer, sk: Skeleton3D, prefix: String, clips: Dictionary, bones: Array, flat: bool) -> Array:
	var worst := 0.0
	var where := ""
	var to_model := model.global_transform.affine_inverse() * sk.global_transform
	var hips := sk.find_bone(prefix + "Hips")
	for clip in clips:
		var rows: Dictionary = clips[clip]
		if not ap.has_animation(clip) or not rows.has("t"):
			return [INF, "%s missing" % clip]
		ap.play(clip, 0.0)
		for k in rows["t"].size():
			ap.seek(rows["t"][k], true)
			var base := Vector3.ZERO
			if flat:
				var h := to_model * sk.get_bone_global_pose(hips).origin
				base = Vector3(h.x, 0.0, h.z)
			for b in bones.size():
				var i := sk.find_bone(prefix + bones[b])
				var want: Array = rows["pos"][k][b]
				var d := (to_model * sk.get_bone_global_pose(i).origin - base).distance_to(Vector3(want[0], want[1], want[2])) if i >= 0 else INF
				if d > worst:
					worst = d
					where = "%s %s at %.2f s" % [clip, bones[b], rows["t"][k]]
	return [worst, where]

# ---- drive on the cart's riders ---------------------------------------------------------------------------------

func clip_of(unit: BaseCharacter) -> StringName:
	var ap := unit.visual.animation_player if unit.visual else null
	return StringName(ap.current_animation) if ap else &""

func drive_checks() -> void:
	await boot(7)
	await freeze_ai()
	await land(characters())
	var depot := CartDepot.of(main_node)
	if depot == null or depot.cart_of_team(0) == null or depot.cart_of_team(1) == null:
		check("drive: the match has a cart a team", false)
		await unboot()
		return
	# offline: three blue bots board the blue cart (the reins, then the two shooting seats)
	var cart := depot.cart_of_team(0)
	var riders: Array = team_units(BaseCharacter.Team.BLUE).filter(func(u: BaseCharacter) -> bool: return not u is Player).slice(0, 3)
	check("drive: the standing reference is drawn standing (idle, not jump)", riders.all(func(u: BaseCharacter) -> bool: return clip_of(u) == &"idle"), str(riders.map(clip_of)))
	var stand_gaps := riders.map(head_gap)
	var stand_aims := riders.map(chest_aim_gap)
	for i in riders.size():
		cart.board(riders[i], i)
	await frames(20)
	var clips := riders.map(clip_of)
	check("offline: the driver and both shooters play drive on their seats", riders.size() == 3 and clips.all(func(c: StringName) -> bool: return c == &"drive"), str(clips))
	seat_gap_check("offline", riders, stand_gaps)
	aim_checks("offline", riders, stand_aims)
	# a shot at a shooter's drawn head, from 3 m to its side: now, and rewound to this tick after it got off
	var target: BaseCharacter = riders[1]
	var shooter: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	var aim: Vector3 = drawn_head(target, stand_gaps[1])
	var from := aim + target.global_transform.basis.x * 3.0
	var hit := NetLagComp.ray_unit(target, target.global_position, target.rotation.y, from, (aim - from).normalized(), 6.0)
	check("offline: a shot at a seated rider's drawn head hits the head box", hit.get("collider") == head_box(target), box_name(hit))
	var lag := NetLagComp.new()
	lag.record(1, [target, shooter])
	var driver: BaseCharacter = riders[0]
	check("offline: the driver's hands leave the gun for the reins and the gun is put away",
		not driver.visual.holds_weapon() and driver.weapon_holder != null and not driver.weapon_holder.visible)
	check("offline: the shooters keep both hands on their guns", riders.slice(1).all(func(u: BaseCharacter) -> bool: return u.visual.holds_weapon() and u.weapon_holder.visible))
	for u in riders:
		cart.leave(u)
	await frames(20)
	lag.record(2, [target, shooter])
	lag.view = [1, 1, 0]
	var rewound := lag.resolve(PhysicsRayQueryParameters3D.create(from, from + (aim - from).normalized() * 6.0), shooter)
	check("online: a shot rewound (lag compensation) to a tick when the rider sat hits the head box where its head was drawn",
		rewound.get("collider") == head_box(target), box_name(rewound))
	clips = riders.map(clip_of)
	check("offline: off the cart they stand again (no drive) with the gun in both hands", clips.all(func(c: StringName) -> bool: return c != &"drive")
		and driver.visual.holds_weapon() and driver.weapon_holder.visible, str(clips))
	await eye_check(cart)
	await seat_crouch_check(cart)
	# online: the client's cart view seats remote riders from the cart event a snapshot carries (CartNet.client_event)
	var red: Array = team_units(BaseCharacter.Team.RED).slice(0, 3)
	var fake := FakeClient.new()
	main_node.add_child(fake)
	var red_cart := depot.cart_of_team(1)
	var red_gaps := red.map(head_gap)
	var red_aims := red.map(chest_aim_gap)
	for i in red.size():
		fake.units[100 + i] = red[i]
	CartNet.client_event(fake, {"type": CartNet.EV_CART, "id": red_cart.cart_id, "flags": CartNet.F_RED, "pos": red_cart.global_position,
		"yaw": red_cart.rotation.y, "seats": [100, 101, 102]}, 10, true)
	var view := depot.get_node_or_null("CartView")
	if view:
		view.set_process(false) # no interpolation: the fake client has no snapshot clock
		view.set_physics_process(false)
	await frames(20)
	clips = red.map(clip_of)
	check("online: a client draws every remote rider the snapshot seats playing drive", red.size() == 3 and red.all(func(u: BaseCharacter) -> bool: return u.ride != null)
		and clips.all(func(c: StringName) -> bool: return c == &"drive"), str(clips))
	seat_gap_check("online", red, red_gaps)
	aim_checks("online", red, red_aims)
	await unboot()

## freeze_ai stops units where they are, some in mid-air, where they draw the jump clip (head 1.25 m over the feet, not
## the idle 1.40): drop each to the floor so the standing reference is the idle pose (agent 4's finding 1)
func land(units: Array) -> void:
	for u: BaseCharacter in units:
		for i in 10:
			u.velocity = Vector3.DOWN * 20.0
			u.move_and_slide()
			if u.is_on_floor():
				break
		u.velocity = Vector3.ZERO
	await frames(10)

## A bot's aim point at `u` (BotBrain.sample_aim_point with no error): the chest, or the head
func bot_aim(u: BaseCharacter, head: bool) -> Vector3:
	var sheet := BotDifficulty.new()
	sheet.aim_error_radius = 0.0
	sheet.head_aim_chance = 2.0 if head else -1.0
	return BotBrain.sample_aim_point(u, sheet)

## The chest aim point's height over the drawn chest (the Spine2 bone)
func chest_aim_gap(u: BaseCharacter) -> float:
	return bot_aim(u, false).y - bone_y(u, "Spine2")

## Whether `point` lies in the hit box `name` of `u` (its collision shape: a sphere or a box)
func in_box(u: BaseCharacter, name: String, point: Vector3) -> bool:
	var shape_node := u.hit_boxes.get_node(name).get_node("CollisionShape3D") as CollisionShape3D
	var local := shape_node.global_transform.affine_inverse() * point
	if shape_node.shape is SphereShape3D:
		return local.length() <= (shape_node.shape as SphereShape3D).radius
	var half := (shape_node.shape as BoxShape3D).size * 0.5
	return absf(local.x) <= half.x and absf(local.y) <= half.y and absf(local.z) <= half.z

func aim_checks(tag: String, units: Array, stand_aims: Array) -> void:
	var worst := 0.0
	for i in units.size():
		worst = maxf(worst, absf(chest_aim_gap(units[i]) - stand_aims[i]))
	metric("clips_seated_aim_follow_%s_m" % tag, worst)
	check("%s: a bot's chest aim at a seated rider lands in its chest box and follows the drawn chest (within %.2f m)" % [tag, AIM_FOLLOW_M],
		units.size() == 3 and worst <= AIM_FOLLOW_M and units.all(func(u: BaseCharacter) -> bool: return in_box(u, "TorsoHitBox", bot_aim(u, false))), "%.3f m" % worst)
	check("%s: a bot's head aim at a seated rider lands in its head box" % tag,
		units.all(func(u: BaseCharacter) -> bool: return in_box(u, "HeadHitBox", bot_aim(u, true))),
		str(units.map(func(u: BaseCharacter) -> String: return "%.2f vs box %.2f" % [bot_aim(u, true).y, head_box(u).global_position.y])))

## A seated player's eye (the camera pivot) drops as far as its drawn head does
func eye_check(cart: MuleCart) -> void:
	var me: BaseCharacter = null
	for u: BaseCharacter in team_units(BaseCharacter.Team.BLUE):
		if u is Player:
			me = u
	if me == null or not me.get("camera_pivot"):
		check("offline: a seated player's eye drops with its drawn head", false, "no player")
		return
	var pivot := me.get("camera_pivot") as Node3D
	var eye0 := pivot.position.y
	var head0 := bone_y(me, "Head") - me.global_position.y
	cart.board(me, 1)
	await frames(20)
	var eye_drop := eye0 - pivot.position.y
	var head_drop := head0 - (bone_y(me, "Head") - me.global_position.y)
	cart.leave(me)
	await frames(20)
	metric("clips_seated_eye_drop_m", eye_drop)
	check("offline: a seated player is drawn sitting (head 0.15+ m lower) and its eye drops with its head (within %.2f m)" % EYE_FOLLOW_M,
		me.ride == null and head_drop > 0.15 and absf(eye_drop - head_drop) <= EYE_FOLLOW_M,
		"eye %.3f m, head %.3f m" % [eye_drop, head_drop])
	check("offline: off the seat the player's eye is back at standing height", absf(pivot.position.y - eye0) <= 0.001, "%.3f m" % (pivot.position.y - eye0))

## A seated rider cannot crouch (2026-11-23): a crouch held while boarding is let go at once and a crouch held on
## the seat does nothing, so the seat's drop and a crouch's never add up (0.27 + 0.8 m). The player's own step
## (Moves.step, which the client's prediction replays too) is driven by hand: freeze_ai stopped its physics.
func seat_crouch_check(cart: MuleCart) -> void:
	var me := player()
	if me == null:
		check("offline: a seated rider cannot crouch", false, "no player")
		return
	var head0 := head_box(me).position.y
	for i in 60:
		Moves.step(me, Vector3.ZERO, TICK, false, true)
		if Crouch.amount_of(me) >= 1.0:
			break
	var down := Crouch.amount_of(me)
	cart.board(me, 1)
	var on_board := Crouch.amount_of(me)
	for i in 20:
		Moves.step(me, Vector3.ZERO, TICK, false, true)
	await frames(1)
	var held := Crouch.amount_of(me)
	var crouching: bool = me.crouching
	var drop := head0 - head_box(me).position.y
	cart.leave(me)
	for i in 30:
		Moves.step(me, Vector3.ZERO, TICK, false, false)
	await frames(2)
	check("offline: a seated rider cannot crouch: a held crouch is let go on boarding, a crouch held on the seat does nothing, the head box drops by the seat only (%.2f m)" % SeatBoxes.DROP_M,
		down == 1.0 and on_board == 0.0 and held == 0.0 and not crouching and absf(drop - SeatBoxes.DROP_M) < 0.005,
		"crouch %.2f before, %.2f on boarding, %.2f held on the seat; head box down %.3f m" % [down, on_board, held, drop])

func head_box(u: BaseCharacter) -> Node3D:
	return u.hit_boxes.get_node("HeadHitBox") as Node3D

func box_name(hit: Dictionary) -> String:
	var c = hit.get("collider")
	return "hit %s" % (c.name if c is Node else "nothing")

## The head bone's height over the head box's centre (m)
func head_gap(u: BaseCharacter) -> float:
	return bone_y(u, "Head") - (head_box(u).get_node("CollisionShape3D") as Node3D).global_position.y

## Where the head is drawn: the head bone, less its standing height over the box's centre
func drawn_head(u: BaseCharacter, stand_gap: float) -> Vector3:
	var sk := u.visual.model.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	return (sk.global_transform * sk.get_bone_global_pose(sk.find_bone(u.visual.skin.bone_prefix + "Head"))).origin - Vector3.UP * stand_gap

func seat_gap_check(tag: String, units: Array, stand_gaps: Array) -> void:
	var worst := 0.0
	for i in units.size():
		worst = maxf(worst, absf(head_gap(units[i]) - stand_gaps[i]))
	metric("clips_seated_head_gap_%s_m" % tag, worst)
	check("%s: a seated rider's drawn head stays within %.2f m of its head box (D19)" % [tag, SEAT_GAP_M], units.size() == 3 and worst <= SEAT_GAP_M, "%.3f m" % worst)

class FakeClient extends Node:
	var player: Player = null
	var units: Dictionary = {}
	var _snaps: Array = []
	var _predicted: Dictionary = {}
	var rtt_ms: float = 0.0
	func render_tick() -> float:
		return 0.0
	func _report(_row: Dictionary) -> void:
		pass

# ---- victory on the winners -------------------------------------------------------------------------------------

func bone_y(unit: BaseCharacter, bone: String) -> float:
	var sk := unit.visual.model.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	return (sk.global_transform * sk.get_bone_global_pose(sk.find_bone(unit.visual.skin.bone_prefix + bone))).origin.y

func hands_up(unit: BaseCharacter) -> bool:
	var head := bone_y(unit, "Head")
	return bone_y(unit, "LeftHand") > head and bone_y(unit, "RightHand") > head

func pose_of(unit: BaseCharacter) -> Array:
	var sk := unit.visual.model.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	var out := []
	for b in sk.get_bone_count():
		out.append(sk.get_bone_pose_rotation(b))
	return out

func pose_turn(a: Array, b: Array) -> float:
	var worst := 0.0
	for i in a.size():
		worst = maxf(worst, rad_to_deg((a[i] as Quaternion).angle_to(b[i] as Quaternion)))
	return worst

## Lane finale (main's ruling 1, 2026-11-28): the results count from the reveal (Finale.reveal_at, after the quiet
## beat). Read by group and property, so the suite still parses on a tree with no finale. False: no reveal in 6 s.
func to_reveal() -> bool:
	for i in 360:
		var f := root.get_tree().get_first_node_in_group(&"finale")
		if f and float(f.get("reveal_at")) >= 0.0:
			return true
		await frames(1)
	return false

func victory_checks(reduced: bool) -> void:
	var tag := "reduced motion" if reduced else "full motion"
	AccessSettings.reduced_motion = reduced
	await boot(3)
	await freeze_ai()
	var winners_team := BaseCharacter.Team.RED if reduced else BaseCharacter.Team.BLUE
	var team_all: Array = team_units(winners_team)
	var beaten: BaseCharacter = team_all.back()
	beaten.health_component.take_damage(100000.0, false)
	await frames(2)
	gm.end_match(winners_team == BaseCharacter.Team.BLUE)
	var revealed: bool = await to_reveal()
	check("%s: the result is revealed after the finale's quiet beat (Finale.reveal_at)" % tag, revealed)
	await frames(12)
	var winners: Array = team_all.filter(func(u: BaseCharacter) -> bool: return not u.health_component.is_dead)
	var losers: Array = team_units(BaseCharacter.Team.BLUE if reduced else BaseCharacter.Team.RED)
	var clips := winners.map(clip_of)
	var queued := winners.map(func(u: BaseCharacter) -> bool: return Array(u.visual.animation_player.get_queue()).has(&"victory"))
	print("VICTORY %s: revealed %s, winners play %s, victory queued %s" % [tag, str(revealed), str(clips), str(queued)])
	check("%s: on the reveal every standing winner plays the big cheer within 0.2 s%s" % [tag, "" if reduced else ", the victory loop queued after it"],
		winners.size() >= 3 and clips.all(func(c: StringName) -> bool: return c == &"cheer") and (reduced or queued.all(func(q: bool) -> bool: return q)), "%s, queued %s" % [str(clips), str(queued)])
	check("%s: no loser and no beaten winner cheers or plays victory" % tag, losers.all(func(u: BaseCharacter) -> bool: return not clip_of(u) in [&"victory", &"cheer"])
		and not clip_of(beaten) in [&"victory", &"cheer"], "losers %s, beaten %s" % [str(losers.map(clip_of)), clip_of(beaten)])
	check("%s: the winners put their guns away" % tag, winners.all(func(u: BaseCharacter) -> bool: return u.weapon_holder == null or not u.weapon_holder.visible))
	await frames(48) # 1 s after the reveal, the match paused behind the results screen
	var before := winners.map(pose_of)
	check("%s: 1 s after the reveal every winner's hands are above its head (the tree is paused: %s)" % [tag, str(paused)], winners.all(hands_up),
		str(winners.map(func(u: BaseCharacter) -> String: return "%.2f/%.2f vs head %.2f" % [bone_y(u, "LeftHand"), bone_y(u, "RightHand"), bone_y(u, "Head")])))
	await frames(60)
	var turns := []
	for i in winners.size():
		turns.append(pose_turn(before[i], pose_of(winners[i])))
	if reduced:
		check("reduced motion: the winners hold one still pose (no bone turns more than %.1f degrees over 1 s)" % STILL_DEG, turns.all(func(t: float) -> bool: return t <= STILL_DEG), str(turns))
	else:
		check("full motion: the winners' clip moves while the results show (a bone turns more than 2 degrees over 1 s)", turns.all(func(t: float) -> bool: return t > 2.0), str(turns))
	AccessSettings.reduced_motion = false
	await unboot()

func draw_check() -> void:
	await boot(4)
	await freeze_ai()
	gm.end_match(false, true)
	await to_reveal() # lane finale: a wait only (the results come after the quiet beat)
	await frames(12)
	var clips := characters().map(clip_of)
	check("a draw: nobody plays victory", not clips.has(&"victory") and not clips.has(&"cheer"), str(clips))
	await unboot()

## A client that never connects: the check hands it the server's snapshot itself
class QuietClient extends NetClient:
	func _ready() -> void:
		process_mode = Node.PROCESS_MODE_DISABLED

## Online, a draw reaches a client as a draw (2026-11-23: it came as a red win). The server puts is_draw in the
## snapshot's over byte; the client's match state sets it before match_ended, so the results say DRAW and nobody
## plays victory. The snapshot is made and read by the real codec (NetProtocol), the state as the server sends it.
func online_draw_check() -> void:
	await boot(5)
	await freeze_ai()
	var client := QuietClient.new()
	client.gm = gm
	client.main = main_node
	main_node.add_child(client)
	var own := {"vel": Vector3.ZERO, "coyote": 0.0, "jump_buffer": 0.0, "was_on_floor": true, "weapon": 0, "ammo": [30, 7],
		"reloading": false, "reload_left": 0.0, "cooldown": 0.0, "bloom": 0.0, "bandage_cd": 0.0, "blazing_cd": 0.0, "blazing_left": 0.0, "respawn_left": 0.0}
	var shared := NetProtocol.snapshot_shared({"blue": gm.blue_tickets, "red": gm.blue_tickets, "over": true, "winner_blue": false, "draw": true,
		"flags": [], "units": [], "events": [], "scores": []})
	var buf := NetProtocol.reader(NetProtocol.snapshot(1, 100, 0, roundi(gm.match_time * 1000.0), shared, own, []))
	buf.get_u8()
	client._match_state(NetProtocol.read_snapshot(buf))
	await to_reveal() # lane finale: a wait only (the results screen comes after the quiet beat)
	await frames(12)
	var title := main_node.get_node("GameOverScreen/Panel/VBoxContainer/TitleLabel") as Label
	var clips := characters().map(clip_of)
	var server_src := FileAccess.get_file_as_string("res://scripts/net/net_server.gd")
	check("online: a draw reaches a client as a draw: the server sends it, the results say DRAW and nobody plays victory",
		server_src.contains("\"draw\": _gm.is_draw") and gm.is_game_over and gm.is_draw and title.text == "DRAW" and not clips.has(&"victory"),
		"server sends it %s, client is_draw %s, title %s, clips %s" % [server_src.contains("\"draw\": _gm.is_draw"), gm.is_draw, title.text, str(clips)])
	client.queue_free()
	await unboot()
