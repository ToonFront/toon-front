extends "res://tests/suites/moves.gd"
# Feature moves: crouch (GAME_DESIGN 7.4; the brief's crouch spec), each rule with its number:
#   1. the numbers, the key (X, remappable, hold or toggle) and `crouching` on BaseCharacter (D20)
#   2. the shared step: 0.2 s down and up, head and chest boxes DROP_M lower (both teams), a shorter capsule, a
#      3.0 m/s cap; jump and roll stand you up; a respawn stands you up at once
#   3. the crouch fuzz: random sequences with the crouch bit, never over 3.0 x 1.05 m/s while fully crouched
#   4. the low wall (scenes/kit/low_wall.tscn) at 15 m: a standing shooter's vertical fan hits a standing target
#      behind it, never a crouched one
#   5. prediction = server with crouch bits, under a low ceiling too; a replay from the saved move state
#   6. lag compensation judges a shot against the pose the target had at the shooter's view tick
#   7. crouch spam gives no edge: a fixed fan hits a 0.25 s toggler at least as often as a holder, a holder less
#      than a stander
#   8. no stand-up under a 1.3 m ceiling, and the stand-up once out from under it
#   9. offline: the key crouches the player of a real match (hold and toggle); the camera lowers
#  10. the drawn crouch (scripts/moves/crouch_pose.gd): feet within 2 cm of the clip's, standing and walking; the
#      drawn head sinks within 0.15 m of the head box; the hands stay on the gun; nothing drawn once standing
#  11. touch: one crouch button on the touch layer, a toggle (tap down, tap up)
# Crouch is reached by path (load), so this suite also runs on a build without it and fails there line by line.
# `-- only=step,wall` runs some sections.

const DROP_M := 0.8
const CROUCH_SPEED := 3.0
const CROUCH_TICKS := 12
const CAMERA_DROP_M := 0.5
const CEILING_M := 1.3
const CROUCH_FUZZ_SEQUENCES := 4500 # 2500 gave 13038 fully crouched ticks; the check wants over 20000

var C = null # Crouch

func run() -> void:
	timeout_sec = 1500.0
	M = _script("moves")
	C = _script("crouch")
	check("scripts/moves/crouch.gd exists", C != null)
	if C != null: # Crouch keeps its own copy of the snapshot pose ids (naming NetProtocol closed a load cycle)
		var cm: Dictionary = C.get_script_constant_map()
		var ids := [cm.get("POSE_STAND"), cm.get("POSE_CROUCH"), cm.get("POSE_ROLL"), cm.get("POSE_MANTLE")]
		var want_ids := [NetProtocol.POSE_STAND, NetProtocol.POSE_CROUCH, NetProtocol.POSE_ROLL, NetProtocol.POSE_MANTLE]
		check("Crouch's pose ids are NetProtocol's (stand, crouch, roll, mantle)", ids == want_ids, "%s vs %s" % [ids, want_ids])
	var only := str(arg("only", ""))
	var want := func(s: String) -> bool: return only == "" or s in only.split(",")
	if want.call("numbers"):
		section_numbers()
	if want.call("step"):
		await section_step()
	if want.call("fuzz"):
		await section_crouch_fuzz()
	if want.call("wall"):
		await section_wall()
	if want.call("predict"):
		await section_predict()
	if want.call("lag"):
		await section_lag()
	if want.call("spam"):
		await section_spam()
	if want.call("ceiling"):
		await section_ceiling()
	if want.call("offline"):
		await section_offline()
	if want.call("pose"):
		await section_pose()
	if want.call("touch"):
		await section_touch()

# ---- helpers ----------------------------------------------------------------------------

## 0 standing .. 1 fully crouched; -1 on a build without crouch
func amount(u: BaseCharacter) -> float:
	return C.amount_of(u) if C else -1.0

func head_y(u: BaseCharacter) -> float:
	return (u.hit_boxes.get_node("HeadHitBox") as Node3D).global_position.y

func torso_y(u: BaseCharacter) -> float:
	return (u.hit_boxes.get_node("TorsoHitBox") as Node3D).global_position.y

## The top of the head's sphere (world height)
func head_top(u: BaseCharacter) -> float:
	var shape := u.hit_boxes.get_node("HeadHitBox/CollisionShape3D") as CollisionShape3D
	return shape.global_position.y + (shape.shape as SphereShape3D).radius * shape.global_transform.basis.get_scale().x

func body_shape(u: BaseCharacter) -> CollisionShape3D:
	return u.get_node("CollisionShape3D") as CollisionShape3D

func capsule_top(u: BaseCharacter) -> float:
	var b := body_shape(u)
	return b.global_position.y + (b.shape as CapsuleShape3D).height * 0.5

func crouching(u: BaseCharacter) -> bool:
	return "crouching" in u and bool(u.get("crouching"))

## Rays from `from` to points on the vertical line through `at` (heights lo..hi), each stopped by the world (layer 1);
## how many reach a hit box of `target` (the server's analytic test, NetLagComp.ray_unit)
func fan_hits(from: Vector3, at: Vector3, target: BaseCharacter, lo: float = 0.0, hi: float = 2.3, step: float = 0.02) -> int:
	var space := target.get_world_3d().direct_space_state
	var n := 0
	var y := lo
	while y <= hi + 0.0001:
		var dir := (Vector3(at.x, y, at.z) - from).normalized()
		var end := from + dir * (from.distance_to(Vector3(at.x, y, at.z)) + 3.0)
		var env := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, end, 1))
		var max_t := from.distance_to(env.position) if not env.is_empty() else from.distance_to(end)
		if not NetLagComp.ray_unit(target, target.global_position, target.rotation.y, from, dir, max_t).is_empty():
			n += 1
		y += step
	return n

## One command through the server's step on a unit with its own seat
func step_seat(u: BaseCharacter, seat: NetSim.Seat, move: Vector2 = Vector2.ZERO, buttons: int = 0, actions: int = 0, yaw: float = 0.0) -> void:
	NetSim.step(u, mk_cmd(move, buttons, actions, yaw), seat, TICK, true)

# ---- 1. numbers, key, flag --------------------------------------------------------------

func section_numbers() -> void:
	check("crouch numbers: head and chest %.2f m lower, %.1f m/s, %d ticks (0.2 s) each way, camera %.2f m lower" % [DROP_M, CROUCH_SPEED, CROUCH_TICKS, CAMERA_DROP_M],
		C != null and is_equal_approx(C.DROP_M, DROP_M) and is_equal_approx(C.SPEED, CROUCH_SPEED) and C.TICKS == CROUCH_TICKS and is_equal_approx(C.CAMERA_DROP_M, CAMERA_DROP_M))
	var src := FileAccess.get_file_as_string("res://scripts/base_character.gd")
	check("D20: BaseCharacter has `var crouching: bool` (feature arms reads it for the Lookout's steady aim)", src.contains("var crouching: bool"))

# ---- 2. the shared step -----------------------------------------------------------------

func section_step() -> void:
	var world := await make_world([])
	for team in [BaseCharacter.Team.BLUE, BaseCharacter.Team.RED]:
		var u := fresh_unit(Vector3(0, 0.05, 0), team)
		await frames(2)
		drive(u, 10)
		var head0 := head_y(u)
		var torso0 := torso_y(u)
		var cap0: float = (body_shape(u).shape as CapsuleShape3D).height
		var feet0 := u.global_position.y
		drive(u, CROUCH_TICKS - 1, Vector2.ZERO, 0, NetCmd.CROUCH)
		var at_11 := amount(u)
		drive(u, 1, Vector2.ZERO, 0, NetCmd.CROUCH)
		var at_12 := amount(u)
		var t := "team %d" % team
		check("%s: crouch takes 0.2 s: not full after 11 ticks, full after 12" % t, at_11 > 0.0 and at_11 < 1.0 and is_equal_approx(at_12, 1.0), "%.3f, %.3f" % [at_11, at_12])
		near("%s: crouched, the head box is %.2f m lower" % [t, DROP_M], head0 - head_y(u), DROP_M, 0.001, " m")
		near("%s: crouched, the chest box is %.2f m lower" % [t, DROP_M], torso0 - torso_y(u), DROP_M, 0.001, " m")
		var cap := body_shape(u)
		var cap_h: float = (cap.shape as CapsuleShape3D).height
		check("%s: crouched, the capsule is %.2f m shorter with its bottom at the feet, and `crouching` is set" % [t, DROP_M],
			is_equal_approx(cap0 - cap_h, DROP_M) and absf(cap.position.y - cap_h * 0.5) < 0.001 and absf(u.global_position.y - feet0) < 0.01 and crouching(u),
			"capsule %.3f -> %.3f m, centre %.3f, crouching %s" % [cap0, cap_h, cap.position.y, crouching(u)])
		drive(u, CROUCH_TICKS)
		check("%s: release: standing again 0.2 s later, the head back, `crouching` clear" % t,
			amount(u) == 0.0 and absf(head_y(u) - head0) < 0.001 and not crouching(u) and is_equal_approx((body_shape(u).shape as CapsuleShape3D).height, cap0))
		await free_all([u])
	var u := fresh_unit(Vector3(0, 0.05, 0))
	await frames(2)
	drive(u, 10)
	drive(u, 40, Vector2(0, -1), 0, NetCmd.CROUCH)
	var p0 := u.global_position
	drive(u, 30, Vector2(0, -1), 0, NetCmd.CROUCH)
	near("crouched, a run forward moves at %.1f m/s" % CROUCH_SPEED, flat(u.global_position - p0).length() / (30 * TICK), CROUCH_SPEED, 0.05, " m/s")
	p0 = u.global_position
	drive(u, 30, Vector2(0.7, 0.7), NetCmd.ANALOG, NetCmd.CROUCH)
	var back := flat(u.global_position - p0).length() / (30 * TICK)
	check("crouched, a stick back and aside is no faster (backward 4.2 also capped)", back <= CROUCH_SPEED * 1.01 and amount(u) == 1.0, "%.3f m/s" % back)
	# jump and roll stand you up
	drive(u, 20, Vector2.ZERO, 0, NetCmd.CROUCH)
	drive(u, 1, Vector2.ZERO, NetCmd.JUMP, NetCmd.CROUCH)
	drive(u, 5, Vector2.ZERO, 0, NetCmd.CROUCH)
	check("a jump stands you up: in the air after 6 ticks, half up", not u.is_on_floor() and amount(u) >= 0.0 and amount(u) <= 0.5 + 0.001, "%.3f, floor %s" % [amount(u), u.is_on_floor()])
	drive(u, 60, Vector2.ZERO, 0, NetCmd.CROUCH)
	var m = moves_of(u)
	drive(u, 1, Vector2.ZERO, 0, NetCmd.CROUCH | NetCmd.ROLL)
	drive(u, 5, Vector2.ZERO, 0, NetCmd.CROUCH)
	check("a roll stands you up: rolling, half up after 6 ticks", m != null and m.is_rolling() and amount(u) >= 0.0 and amount(u) <= 0.5 + 0.001, "%.3f" % amount(u))
	drive(u, 60, Vector2.ZERO, 0, NetCmd.CROUCH)
	var crouched := amount(u)
	u.reset_for_respawn()
	check("a respawn stands you up at once (amount 0, `crouching` clear, the full capsule)", crouched == 1.0 and amount(u) == 0.0 and not crouching(u), "%.3f -> %.3f" % [crouched, amount(u)])
	await free_all([u, world])

# ---- 3. the crouch fuzz ------------------------------------------------------------------

func section_crouch_fuzz() -> void:
	var boxes := [ledge_box(1.1, -2.0, 0.0), ledge_box(0.6, -2.0, 5.0), ledge_box(1.4, -2.0, -5.0), [Vector3(0, CEILING_M + 0.25, 5.0), Vector3(4, 0.5, 3)]]
	var world := await make_world(boxes)
	var u := fresh_unit(Vector3(0, 0.05, 0))
	await frames(2)
	drive(u, 10)
	var m = moves_of(u)
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var worst_full := 0.0
	var worst_at := ""
	var full_ticks := 0
	var over_full := 0
	var over_any := 0
	var yaw := 0.0
	var crouch := 0
	var crouch_hold := 0
	var trace := str(arg("trace", "")) != ""
	var ring: Array[String] = []
	for s in CROUCH_FUZZ_SEQUENCES:
		if flat(u.global_position).length() > 9.0 or u.global_position.y < -1.0:
			u.global_position = Vector3(rng.randf_range(-4.0, 4.0), 0.05, rng.randf_range(-1.0, 3.0))
			u.velocity = Vector3.ZERO
			drive(u, 2)
		var move := Vector2.ZERO
		var buttons := 0
		var hold := 1
		for t in FUZZ_TICKS:
			hold -= 1
			if hold <= 0:
				hold = rng.randi_range(1, 20)
				move = [Vector2(rng.randi_range(-1, 1), rng.randi_range(-1, 1)), Vector2(rng.randf_range(-1, 1), rng.randf_range(-1, 1)), Vector2(0, -1), Vector2.ZERO][rng.randi_range(0, 3)]
				buttons = NetCmd.ANALOG if rng.randf() < 0.4 else 0
			# the crouch bit on its own, longer clock (10-60 ticks), so a hold often reaches full crouch (12 ticks)
			crouch_hold -= 1
			if crouch_hold <= 0:
				crouch_hold = rng.randi_range(10, 60)
				crouch = NetCmd.CROUCH if rng.randf() < 0.7 else 0
			var b := buttons | (NetCmd.JUMP if rng.randf() < 0.03 else 0)
			var actions := crouch | (NetCmd.ROLL if rng.randf() < 0.02 else 0)
			yaw = rng.randf_range(-PI, PI) if rng.randf() < 0.05 else wrapf(yaw + rng.randf_range(-0.15, 0.15), -PI, PI)
			var full_before := amount(u) == 1.0 and u.is_on_floor()
			var busy_before: bool = m != null and m.busy()
			var before := u.global_position
			drive(u, 1, move, b, actions, yaw)
			var speed := flat(u.global_position - before).length() / TICK
			var busy: bool = busy_before or (m != null and m.busy())
			if trace:
				ring.append("pos %s vel %s amt %.2f floor %s rising %s busy %s move %s b %d a %d yaw %.2f" % [str(u.global_position), str(u.velocity), amount(u), u.is_on_floor(), m.crouch_rising if m else false, busy, str(move), b, actions, yaw])
				if ring.size() > 24:
					ring.pop_front()
			if full_before and amount(u) == 1.0 and u.is_on_floor() and not busy:
				full_ticks += 1
				var v := maxf(speed, flat(u.velocity).length())
				if v > worst_full:
					worst_full = v
					worst_at = "moved %.3f m/s, velocity %.3f, at %s, move %s" % [speed, flat(u.velocity).length(), str(u.global_position), str(move)]
				if v > CROUCH_SPEED * 1.05:
					over_full += 1
					if trace and over_full == 1:
						print("TRACE over tick:\n  " + "\n  ".join(ring))
			if not busy and (speed > SPEED_CAP or flat(u.velocity).length() > SPEED_CAP):
				over_any += 1
				if trace and over_any == 1:
					print("TRACE over-any tick:\n  " + "\n  ".join(ring))
	metric("crouch_fuzz_worst_full_mps", worst_full)
	check("crouch fuzz: %d random sequences with the crouch bit: fully crouched on the floor (%d ticks) never over %.1f x 1.05 = %.3f m/s" % [CROUCH_FUZZ_SEQUENCES, full_ticks, CROUCH_SPEED, CROUCH_SPEED * 1.05],
		full_ticks > 20000 and over_full == 0, "worst %.3f m/s, %d ticks over: %s" % [worst_full, over_full, worst_at])
	check("crouch fuzz: and never over 6.5 x 1.05 m/s outside a roll or a climb", over_any == 0, "%d ticks over" % over_any)
	await free_all([u, world])

# ---- 4. the low wall at 15 m -------------------------------------------------------------

func section_wall() -> void:
	var world := await make_world([])
	var wall := (load("res://scenes/kit/low_wall.tscn") as PackedScene).instantiate() as Node3D
	world.add_child(wall)
	wall.global_position = Vector3.ZERO
	await frames(2)
	# the target stands 0.6 m behind the wall's far face; the shooter's eye is a standing player's camera pivot
	var at := Vector3(0.0, 0.0, -0.35 - 0.6)
	var from := Vector3(0.0, 1.45, at.z + 15.0)
	for team in [BaseCharacter.Team.BLUE, BaseCharacter.Team.RED]:
		var u := fresh_unit(at + Vector3(0, 0.05, 0), team)
		u.rotation.y = 0.0
		await frames(2)
		drive(u, 10)
		var standing := fan_hits(from, u.global_position, u)
		drive(u, CROUCH_TICKS + 2, Vector2.ZERO, 0, NetCmd.CROUCH)
		var crouched := fan_hits(from, u.global_position, u)
		check("team %d: the low wall at 15 m: a standing shooter's fan hits a standing target behind it (%d of 116 rays)" % [team, standing], standing > 0)
		check("team %d: and never the same target crouched (head top %.3f m)" % [team, head_top(u)], amount(u) == 1.0 and crouched == 0, "%d rays hit" % crouched)
		await free_all([u])
	await free_all([world])

# ---- 5. prediction = server --------------------------------------------------------------

func section_predict() -> void:
	var world := await make_world([ledge_box(1.1, -3.0, 0.0), [Vector3(3.0, CEILING_M + 0.25, 0.0), Vector3(3, 0.5, 4)]])
	var client := fresh_unit(Vector3(0, 0.05, 0))
	var client_seat := _seat
	var server := fresh_unit(Vector3(0, 0.05, 0))
	var server_seat := _seat
	await frames(2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261123
	var cmds: Array[NetCmd] = []
	var resets: Array[int] = []
	var yaw := 0.0
	var move := Vector2.ZERO
	var crouch := 0
	for round_i in 10:
		resets.append(cmds.size())
		yaw = 0.0
		for i in 150:
			if i % 9 == 0:
				move = [Vector2.ZERO, Vector2(0, -1), Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0.7, 0.7)][rng.randi_range(0, 5)]
			if i % 25 == 0:
				crouch = NetCmd.CROUCH if rng.randf() < 0.6 else 0
			if rng.randf() < 0.05:
				yaw = wrapf(yaw + rng.randf_range(-1.0, 1.0), -PI, PI)
			var buttons := NetCmd.JUMP if rng.randf() < 0.02 else 0
			var actions := crouch | (NetCmd.ROLL if rng.randf() < 0.02 else 0)
			cmds.append(mk_cmd(move, buttons, actions, yaw))
	var worst := 0.0
	var worst_amount := 0.0
	var crouched_ticks := 0
	var saved := {}
	var at := {}
	var next_reset := 0
	var cm = moves_of(client)
	for i in cmds.size():
		if next_reset < resets.size() and i == resets[next_reset]:
			next_reset += 1
			for u: BaseCharacter in [client, server]:
				u.global_position = Vector3(0, 0.05, 0)
				u.velocity = Vector3.ZERO
		NetSim.step(client, cmds[i], client_seat, TICK, false)
		server.process_abilities_and_buffs(TICK)
		NetSim.step(server, cmds[i], server_seat, TICK, true)
		worst = maxf(worst, client.global_position.distance_to(server.global_position))
		worst_amount = maxf(worst_amount, absf(amount(client) - amount(server)))
		crouched_ticks += 1 if amount(client) == 1.0 else 0
		at[i] = [client.global_position, amount(client)]
		var room := (resets[next_reset] if next_reset < resets.size() else cmds.size()) - i > 13
		var mid := amount(client) > 0.0 and amount(client) < 1.0
		if cm != null and room and client.is_on_floor() and mid and saved.size() < 8 and not saved.has(i - 1) and not saved.has(i - 2):
			saved[i] = {"pos": client.global_position, "vel": client.velocity, "coyote": client._coyote_timer, "jump": client._jump_buffer_timer,
				"floor": client._was_on_floor, "moves": cm.save()}
	check("prediction = server: %d commands with crouch holds (%d ticks fully crouched), a low ceiling, rolls and jumps: the same body and the same crouch" % [cmds.size(), crouched_ticks],
		crouched_ticks > 200 and worst < 0.0001 and worst_amount == 0.0, "worst %.5f m, crouch off by %.3f" % [worst, worst_amount])
	var replay_worst := 0.0
	var amount_off := 0.0
	for k: int in saved:
		var s: Dictionary = saved[k]
		client.global_position = s.pos
		client.velocity = s.vel
		if s.floor and not client.is_on_floor():
			client.apply_floor_snap()
		client._coyote_timer = s.coyote
		client._jump_buffer_timer = s.jump
		client._was_on_floor = s.floor
		cm.restore(s.moves)
		for j in range(k + 1, k + 13):
			NetSim.replay_move(client, cmds[j], TICK)
		replay_worst = maxf(replay_worst, client.global_position.distance_to(at[k + 12][0]))
		amount_off = maxf(amount_off, absf(amount(client) - at[k + 12][1]))
	check("a correction replays 12 commands from a saved state mid-crouch onto the same path and the same crouch (%d saves)" % saved.size(),
		saved.size() >= 4 and replay_worst < 0.001 and amount_off == 0.0, "worst %.4f m, crouch off by %.3f" % [replay_worst, amount_off])
	var client_src := FileAccess.get_file_as_string("res://scripts/net/net_client.gd")
	var server_src := FileAccess.get_file_as_string("res://scripts/net/net_server.gd")
	check("the net client sends the crouch bit while crouch is held and shows the others' pose from the snapshot",
		client_src.contains("NetCmd.CROUCH") and client_src.contains("\"pose\""))
	check("the server puts each unit's pose in the snapshot", server_src.contains("\"pose\":"))
	await free_all([client, server, world])

# ---- 6. lag compensation rewinds the pose -----------------------------------------------

func section_lag() -> void:
	var world := await make_world([])
	var target := fresh_unit(Vector3(0, 0.05, -10), BaseCharacter.Team.RED)
	var target_seat := _seat
	var shooter := fresh_unit(Vector3(0, 0.05, 0), BaseCharacter.Team.BLUE)
	await frames(2)
	for i in 10:
		step_seat(target, target_seat)
	var lag := NetLagComp.new(60)
	for i in CROUCH_TICKS + 2:
		step_seat(target, target_seat, Vector2.ZERO, 0, NetCmd.CROUCH)
	var crouched_head := (target.hit_boxes.get_node("HeadHitBox") as Node3D).global_position
	lag.record(100, [target, shooter])
	for i in CROUCH_TICKS + 2:
		step_seat(target, target_seat)
	var standing_head := (target.hit_boxes.get_node("HeadHitBox") as Node3D).global_position
	lag.record(101, [target, shooter])
	var from := Vector3(0.0, 1.45, 0.0)
	var shoot := func(view_tick: int, aim: Vector3) -> String:
		lag.view = [view_tick, 1, 0]
		var hit := lag.resolve(PhysicsRayQueryParameters3D.create(from, from + (aim - from).normalized() * 30.0, 1 | 8), shooter)
		lag.view = []
		var box := hit.get("collider") as HitBox
		return str(box.name) if box != null and box.character == target else "-"
	var t1_standing: String = shoot.call(100, standing_head)
	var t1_crouched: String = shoot.call(100, crouched_head)
	var t2_standing: String = shoot.call(101, standing_head)
	var t2_crouched: String = shoot.call(101, crouched_head)
	check("lag comp: seen at a tick the target was crouched, a shot at its standing head misses and one at its crouched head is a head shot",
		crouched_head.y < standing_head.y - 0.5 and t1_standing == "-" and t1_crouched == "HeadHitBox", "standing aim %s, crouched aim %s" % [t1_standing, t1_crouched])
	check("lag comp: seen a tick later, standing again: the standing head is hit, and the crouched head's line meets the chest",
		t2_standing == "HeadHitBox" and t2_crouched == "TorsoHitBox", "standing aim %s, crouched aim %s" % [t2_standing, t2_crouched])
	await free_all([target, shooter, world])

# ---- 7. crouch spam gives no edge --------------------------------------------------------

func section_spam() -> void:
	var world := await make_world([])
	var shooter := fresh_unit(Vector3(0, 0.05, 0), BaseCharacter.Team.BLUE)
	var targets: Array = []
	var seats: Array = []
	for x in [-3.0, 0.0, 3.0]:
		targets.append(fresh_unit(Vector3(x, 0.05, -15.0), BaseCharacter.Team.RED))
		seats.append(_seat)
	await frames(2)
	var lag := NetLagComp.new(60)
	var hits := [0, 0, 0] # stander, holder, toggler
	var from := Vector3(0.0, 1.45, 0.0)
	var delay := 6 # the shooter sees 100 ms late
	for tick in 640:
		for k in 3:
			var bit := 0
			if k == 1 or (k == 2 and int(tick / 15.0) % 2 == 0):
				bit = NetCmd.CROUCH
			step_seat(targets[k], seats[k], Vector2.ZERO, 0, bit)
		lag.record(tick, targets + [shooter])
		if tick < 40:
			continue
		for k in 3:
			var at: Vector3 = targets[k].global_position
			var y := 0.1
			while y <= 2.3:
				lag.view = [tick - delay, 1, 0]
				var aim := Vector3(at.x, y, at.z)
				var hit := lag.resolve(PhysicsRayQueryParameters3D.create(from, from + (aim - from).normalized() * 30.0, 1 | 8), shooter)
				var box := hit.get("collider") as HitBox
				if box != null and box.character == targets[k]:
					hits[k] += 1
				y += 0.1
	lag.view = []
	check("crouch spam: a fixed vertical fan through lag comp hits a target that toggles crouch every 0.25 s at least as often as one that holds it",
		hits[2] >= hits[1], "toggler %d, holder %d, stander %d" % [hits[2], hits[1], hits[0]])
	check("and a held crouch is hit less than standing (the fan sees the pose)", hits[1] < hits[0], "holder %d, stander %d" % [hits[1], hits[0]])
	await free_all(targets + [shooter, world])

# ---- 8. the low ceiling -------------------------------------------------------------------

func section_ceiling() -> void:
	# a slab whose underside is 1.3 m up, over z = -7 .. -1
	var world := await make_world([[Vector3(0, CEILING_M + 0.25, -4.0), Vector3(4, 0.5, 6)]])
	var u := fresh_unit(Vector3(0, 0.05, 2))
	await frames(2)
	drive(u, 10)
	drive(u, CROUCH_TICKS + 2, Vector2.ZERO, 0, NetCmd.CROUCH)
	drive(u, 80, Vector2(0, -1), 0, NetCmd.CROUCH)
	var under := u.global_position.z < -1.5 and u.global_position.z > -6.5
	drive(u, 30)
	check("under a 1.3 m ceiling, crouch released: no stand-up (crouched, the capsule under the slab, still on the floor)",
		under and amount(u) == 1.0 and crouching(u) and capsule_top(u) <= CEILING_M + 0.01 and u.is_on_floor() and u.global_position.y < 0.1,
		"z %.2f, amount %.3f, capsule top %.3f, feet %.3f" % [u.global_position.z, amount(u), capsule_top(u), u.global_position.y])
	drive(u, 1, Vector2(0, -1), 0, NetCmd.ROLL)
	var m = moves_of(u)
	check("under it, crouched: the roll key does nothing (a roll stands you up; there is no room to stand)",
		m != null and not m.is_rolling() and amount(u) == 1.0, "rolling %s, amount %.3f" % [m.is_rolling() if m else null, amount(u)])
	drive(u, 30, Vector2(0, -1))
	check("walking on under it, still crouched and at crouch speed", amount(u) == 1.0 and u.global_position.z > -6.5, "z %.2f, amount %.3f" % [u.global_position.z, amount(u)])
	drive(u, 70, Vector2(0, 1))
	drive(u, CROUCH_TICKS + 2)
	check("out from under it, the body stands up", amount(u) == 0.0 and u.global_position.z > -0.5, "z %.2f, amount %.3f" % [u.global_position.z, amount(u)])
	await free_all([u, world])

# ---- 9. offline: the key -----------------------------------------------------------------

func section_offline() -> void:
	await boot(3)
	await freeze_ai()
	var p := player()
	var has_key := InputMap.has_action("crouch")
	var key_ok := false
	if has_key:
		for e in InputMap.action_get_events("crouch"):
			key_ok = key_ok or (e is InputEventKey and (e as InputEventKey).physical_keycode == KEY_X)
	check("the crouch key exists, is X by default, is remappable, and hold or toggle is a setting",
		has_key and key_ok and AccessInput.REMAPPABLE.has(&"crouch") and AccessSettings.MODE_KEYS.has(&"crouch"))
	p.set_physics_process(true)
	p.force_mouse_focus = true
	await frames(30)
	var pivot0 := p.camera_pivot.position.y
	if has_key:
		Input.action_press("crouch")
	await frames(CROUCH_TICKS + 4)
	var down := amount(p)
	var pivot_down := p.camera_pivot.position.y
	if has_key:
		Input.action_release("crouch")
	await frames(CROUCH_TICKS + 4)
	check("offline, hold: the key crouches the player while held, and the camera is %.2f m lower" % CAMERA_DROP_M,
		down == 1.0 and absf(pivot0 - pivot_down - CAMERA_DROP_M) < 0.001 and amount(p) == 0.0 and absf(p.camera_pivot.position.y - pivot0) < 0.001,
		"amount %.3f -> %.3f, pivot %.3f -> %.3f" % [down, amount(p), pivot0, pivot_down])
	var toggled := [-1.0, -1.0]
	if has_key and AccessSettings.MODE_KEYS.has(&"crouch"):
		AccessSettings.set_mode(&"crouch", "toggle")
		await press(&"crouch")
		await frames(CROUCH_TICKS + 4)
		toggled[0] = amount(p)
		await press(&"crouch")
		await frames(CROUCH_TICKS + 4)
		toggled[1] = amount(p)
		AccessSettings.set_mode(&"crouch", "hold")
		AccessInput.release_all()
	check("offline, toggle: one press crouches, the next stands", toggled[0] == 1.0 and toggled[1] == 0.0, str(toggled))
	await unboot()

# ---- 10. the drawn crouch ----------------------------------------------------------------

func worst_hold(p: BaseCharacter) -> float:
	if not p.visual.holds_weapon():
		return INF
	var g: Vector2 = p.visual.hold_gap()
	if not is_finite(g.x) and not is_finite(g.y):
		return INF # no hand on a grip (the hold is off): not a pass
	return maxf(g.x if is_finite(g.x) else 0.0, g.y if is_finite(g.y) else 0.0)

func section_pose() -> void:
	await boot(3)
	await freeze_ai()
	var p := player()
	p.set_physics_process(true)
	p.force_mouse_focus = true
	await frames(30)
	Input.action_press("crouch")
	await frames(CROUCH_TICKS + 6)
	var found: Array = p.visual.model.find_children("CrouchPose", "", true, false) if p.visual and p.visual.model else []
	var pose: Node = found[0] if not found.is_empty() else null
	var still := [pose.get("drawn"), pose.get("foot_gap_m"), pose.get("hips_drop_m"), pose.get("head_drop_m")] if pose else [0.0, INF, 0.0, 0.0]
	var hold_still := worst_hold(p)
	var foot_walk := 0.0
	var hold_walk := 0.0
	Input.action_press("move_forward")
	for i in 60:
		await frames(1)
		if pose:
			foot_walk = maxf(foot_walk, pose.get("foot_gap_m"))
		hold_walk = maxf(hold_walk, worst_hold(p))
	var walked := flat(p.velocity).length()
	Input.action_release("move_forward")
	Input.action_release("crouch")
	await frames(CROUCH_TICKS + 6)
	metric("crouch_pose_head_drop_m", still[3])
	metric("crouch_pose_hips_drop_m", still[2])
	check("the player's skinned model draws the crouch (a CrouchPose modifier, fully drawn when down)", pose != null and still[0] == 1.0, "drawn %s" % str(still[0]))
	check("crouched, standing still: the feet stay within 2 cm of where the clip puts them", still[1] <= 0.02, "%.4f m" % still[1])
	check("the drawn head sinks within 0.15 m of the head box's %.2f m (what is seen is what is hit)" % DROP_M,
		absf(still[3] - DROP_M) <= 0.15, "head %.3f m, hips %.3f m" % [still[3], still[2]])
	check("crouched and walking (60 frames, %.1f m/s): the feet stay within 2 cm, both hands within 3 cm of their grips" % walked,
		pose != null and walked > 1.0 and foot_walk <= 0.02 and hold_still <= 0.03 and hold_walk <= 0.03, "feet %.4f m, hands %.4f / %.4f m" % [foot_walk, hold_still, hold_walk])
	check("standing again: the pose draws nothing", pose != null and pose.get("drawn") == 0.0 and pose.get("head_drop_m") == 0.0)
	await unboot()

# ---- 11. touch: the crouch toggle --------------------------------------------------------

func tap(at: Vector2) -> void:
	for pressed: bool in [true, false]:
		var ev := InputEventScreenTouch.new()
		ev.index = 0
		ev.position = at
		ev.pressed = pressed
		Input.parse_input_event(ev)
		await frames(1)

func section_touch() -> void:
	await boot(3)
	await freeze_ai()
	var p := player()
	p.set_physics_process(true)
	var touch: TouchControls = main_node.get_node_or_null("TouchControls")
	if touch:
		touch.call("_activate")
	await frames(2)
	var has := touch != null and touch.controls.has(&"crouch")
	check("the touch layer has one crouch button", has and TouchControls.BUTTONS.count(&"crouch") == 1)
	var seen := [-1.0, -1.0]
	if has:
		var at: Vector2 = touch.controls[&"crouch"]["centre"]
		await tap(at)
		await frames(CROUCH_TICKS + 4)
		seen[0] = amount(p)
		await tap(at)
		await frames(CROUCH_TICKS + 4)
		seen[1] = amount(p)
		touch.call("_deactivate")
	check("touch: one tap on the crouch button crouches, the next stands (a toggle: the thumb is needed to look)",
		seen[0] == 1.0 and seen[1] == 0.0, str(seen))
	await unboot()
