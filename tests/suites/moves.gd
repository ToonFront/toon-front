extends "res://tests/lib/test_case.gd"
# Feature moves: the movement and combat half of M5 (GAME_DESIGN 7.1-7.5), each rule with its number:
#   1. the dodge roll: 3.5 m in 0.4 s, cooldown 5 s, no invulnerability, no firing, same hit box; prediction = server
#   2. auto-mantle: a 1.1 m box is climbed by a stick push alone, in 0.35 s; 1.2 m is the limit
#   3. the speed fuzz: 10,000 random input sequences on the server's step, no horizontal speed over 6.5 x 1.05 m/s
#      (a roll over its own profile x 1.05)
#   4. regeneration: after 8 s without damage, 10 HP/s
#   5. 5 s spawn waves at camp or a safe held flag; 2 s of protection that ends on the first shot
#   6. the randf lint for gameplay code (the damage-path lint itself lives in combat_feel)
#   7. the 15 m rule through the shared step: paused fire 100 % torso, held fire 45-65 %
#   8. "show sounds" inside the real hearing range: an arc for a step 15 m away on stone, none on sand
#   9. "less shake" halves both the camera shake and the hit roll
#  10. R3: the shoulder swap (a key; by itself when blocked within 0.5 m); mirrored corners within 10 %
#  11. touch + the real assist against a real bot at the touch rooms' tier (D21): touch wins 35-50 % of mirrored duels
#      at 10 and 15 m; against the mouse model (mixed private rooms) the share is measured, not gated
# The new classes are reached by path (load) so this file also runs on a build without them and fails there line by
# line instead of not compiling. `-- only=roll,mantle` runs some sections.

const FUZZ_SEQUENCES := 10000
const FUZZ_TICKS := 48
const SPEED_CAP := BaseCharacter.RUN_SPEED * 1.05
const DUELS_A_DISTANCE := 300
# GAME_DESIGN 7.1: duel TTK is the median of 60 runs; the median's SD over 60 is about 0.06 s, the band is 0.6 s wide
const MOUSE_DUELS := 60
# 15 m held fire: the true share is 0.632 (2 x 1000 kills, feature touch 2026-11-23), 1.8 points under the 0.65 top. About 15
# rounds a kill: at 60 kills the SD is 1.6 points and a correct build failed 13 % of runs (it read 0.650 once); at 240
# it is 0.8 points: 1-3 % (true 0.632-0.635)
const HELD_KILLS := 240
## D21 (2026-11-23): a public touch room plays touch players and bots of this tier (feature rooms' InputPool).
## A key of GameSettings.DIFFICULTY_PATHS.
const TOUCH_ROOM_TIER: String = InputPool.TOUCH_ROOM_TIER
# Touch against a bot, per distance: a share inside 35-50 % (a correct build at 0.40-0.45) leaves the band in 1-4 % of
# runs of 300 (SD 2.8-2.9 points); 100 fails a build at 0.40 about 15 % of the time
const BOT_DUELS := 300
const LIFT := Vector3(0.0, 40.0, 0.0) # staged fights above the Cove: open sky

var M = null # Moves
var LR = null # LifeRules
var SW = null # SpawnWaves
var MI = null # MoveInput
var AF = null # TouchAutoFire (feature touch): the duel sim's touch model has auto-fire on (GAME_DESIGN 7.5, D21)
var _seat: NetSim.Seat = null
var _seq := 0

func _script(file: String) -> Variant:
	var path := "res://scripts/moves/%s.gd" % file
	return load(path) if ResourceLoader.exists(path) else null

func run() -> void:
	timeout_sec = 1500.0
	base_bodies() # D20: this suite measures the base body (100 HP, 6.5 m/s, the SMG)
	M = _script("moves")
	LR = _script("life_rules")
	SW = _script("spawn_waves")
	MI = _script("move_input")
	AF = load("res://scripts/touch_auto_fire.gd") if ResourceLoader.exists("res://scripts/touch_auto_fire.gd") else null
	check("scripts/moves/ has the move, life-rule, wave and key scripts", M != null and LR != null and SW != null and MI != null)
	var only := str(arg("only", ""))
	var want := func(s: String) -> bool: return only == "" or s in only.split(",")
	if want.call("roll"):
		await section_roll()
	if want.call("mantle"):
		await section_mantle()
	if want.call("fuzz"):
		await section_fuzz()
	if want.call("regen"):
		await section_regen()
	if want.call("waves"):
		await section_waves()
	if want.call("protect"):
		await section_protection()
	if want.call("lint"):
		section_lint()
	if want.call("first"):
		await section_first_shot()
	if want.call("sounds"):
		await section_sounds()
	if want.call("shake"):
		await section_shake()
	if want.call("shoulder"):
		await section_shoulder()
	if want.call("duel"):
		await section_duels()

# ---- helpers ----------------------------------------------------------------------------

func moves_of(u: BaseCharacter) -> Variant:
	return M.of(u) if M else null

func rules_of(u: BaseCharacter) -> Variant:
	return LR.of(u) if LR else null

## A floor (top at y = at.y) and boxes [[centre offset, size], ...], on the environment layer
func make_world(boxes: Array, at: Vector3 = Vector3.ZERO) -> Node3D:
	var world := Node3D.new()
	world.name = "MovesWorld"
	root.add_child(world)
	add_box(world, at + Vector3(0.0, -0.5, 0.0), Vector3(400.0, 1.0, 400.0))
	for b in boxes:
		add_box(world, at + (b[0] as Vector3), b[1])
	await frames(2)
	return world

func add_box(parent: Node, centre: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	parent.add_child(body)
	body.global_position = centre
	return body

## A box of height h standing on the floor, its near face (toward +Z) at z = face_z, centred on x
func ledge_box(h: float, face_z: float, x: float = 0.0, depth: float = 2.0, width: float = 4.0) -> Array:
	return [Vector3(x, h / 2.0, face_z - depth / 2.0), Vector3(width, h, depth)]

func mk_cmd(move: Vector2 = Vector2.ZERO, buttons: int = 0, actions: int = 0, yaw: float = 0.0) -> NetCmd:
	_seq += 1
	var c := NetCmd.new()
	c.seq = _seq
	c.move = move
	c.buttons = buttons
	c.actions = actions
	c.yaw = yaw
	c.aim_yaw = yaw
	return c.quantise()

## Runs `n` commands on `u` through the server's step
func drive(u: BaseCharacter, n: int, move: Vector2 = Vector2.ZERO, buttons: int = 0, actions: int = 0, yaw: float = 0.0) -> void:
	for i in n:
		NetSim.step(u, mk_cmd(move, buttons, actions, yaw), _seat, TICK, true)

func fresh_unit(pos: Vector3, team: BaseCharacter.Team = BaseCharacter.Team.BLUE) -> BaseCharacter:
	var u := lone_character(team, pos)
	u.velocity = Vector3.ZERO
	_seat = NetSim.Seat.new()
	return u

func flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)

func free_all(nodes: Array) -> void:
	for n in nodes:
		if is_instance_valid(n):
			n.queue_free()
	await frames(2)

# ---- 1. the dodge roll ------------------------------------------------------------------

func section_roll() -> void:
	var world := await make_world([])
	var u := fresh_unit(Vector3(0, 0.05, 0))
	await frames(2)
	drive(u, 20) # settle on the floor
	var m = moves_of(u)
	var p0 := u.global_position
	drive(u, 1, Vector2.ZERO, 0, NetCmd.ROLL)
	var left_after_1: int = m.roll_left if m else -1
	drive(u, 22)
	var left_after_23: int = m.roll_left if m else -1
	drive(u, 1)
	var left_after_24: int = m.roll_left if m else -1
	var d := flat(u.global_position - p0)
	near("roll: 3.5 m on flat ground, standing, no move input (forward)", d.length(), 3.5, 0.05, " m")
	check("roll: straight ahead (-Z, the way the body faces)", d.z < -3.4 and absf(d.x) < 0.02, str(d))
	check("roll: 0.4 s = 24 ticks, the press tick included (23 left after it, 1 after 23, 0 after 24)", left_after_1 == 23 and left_after_23 == 1 and left_after_24 == 0, "%d / %d / %d" % [left_after_1, left_after_23, left_after_24])
	check("roll: it hands on run speed at most (6.5 m/s)", flat(u.velocity).length() <= BaseCharacter.RUN_SPEED + 0.001, "%.3f m/s" % flat(u.velocity).length())
	metric("roll_distance_m", d.length())

	# in the move direction at the press: a strafe right rolls right
	drive(u, 360)
	p0 = u.global_position
	drive(u, 1, Vector2(1, 0), 0, NetCmd.ROLL)
	drive(u, 23)
	d = flat(u.global_position - p0)
	check("roll: in the direction of the move input at the press (strafe right: 3.5 m to the right)", absf(d.x - 3.5) < 0.1 and absf(d.z) < 0.05, str(d))

	# cooldown 5 s from the press
	drive(u, 360)
	var r0: int = m.rolls if m else 0
	drive(u, 1, Vector2.ZERO, 0, NetCmd.ROLL)
	drive(u, 293) # 294 commands after the press: 4.9 s
	drive(u, 1, Vector2.ZERO, 0, NetCmd.ROLL)
	var r_early: int = (m.rolls if m else 0) - r0
	drive(u, 5) # the press at 300 commands: 5.0 s
	drive(u, 1, Vector2.ZERO, 0, NetCmd.ROLL)
	var r_late: int = (m.rolls if m else 0) - r0
	check("roll: cooldown 5 s: a press 4.9 s after the last roll does nothing, one at 5.0 s rolls", r_early == 1 and r_late == 2, "after 4.9 s: %d rolls, after 5.0 s: %d" % [r_early, r_late])

	# only from the ground
	drive(u, 360)
	drive(u, 1, Vector2.ZERO, NetCmd.JUMP)
	drive(u, 15)
	var r_air0: int = m.rolls if m else 0
	var y_air := u.global_position.y
	drive(u, 1, Vector2.ZERO, 0, NetCmd.ROLL)
	check("roll: not in the air (a press at the top of a jump does nothing)", y_air > 0.5 and m != null and m.rolls == r_air0, "y %.2f, rolls %d -> %d" % [y_air, r_air0, m.rolls if m else -1])
	drive(u, 120)

	# no jump out of a roll: a jump pressed mid-roll is dropped, and the body never leaves the floor
	drive(u, 360)
	var top := u.global_position.y
	drive(u, 1, Vector2.ZERO, 0, NetCmd.ROLL)
	for i in 30:
		drive(u, 1, Vector2.ZERO, NetCmd.JUMP if i == 10 else 0)
		top = maxf(top, u.global_position.y)
	check("roll: a jump pressed mid-roll is dropped (the body stays on the floor)", top < 0.02, "highest %.3f m" % top)

	# no firing during it; the first tick after it may fire
	drive(u, 360)
	var w := u.current_weapon
	w.reset_state()
	drive(u, 30) # a rested weapon
	var ammo0 := w.current_ammo
	drive(u, 1, Vector2.ZERO, NetCmd.FIRE_HELD, NetCmd.ROLL) # the press tick fires before the roll starts
	var ammo1 := w.current_ammo
	drive(u, 23, Vector2.ZERO, NetCmd.FIRE_HELD)
	var ammo24 := w.current_ammo
	drive(u, 1, Vector2.ZERO, NetCmd.FIRE_HELD)
	var ammo25 := w.current_ammo
	check("roll: no round leaves during it (23 ticks of a held trigger after the press tick)", ammo1 == ammo24, "ammo %d -> %d -> %d" % [ammo0, ammo1, ammo24])
	check("roll: the first tick after it fires", ammo25 == ammo24 - 1, "%d -> %d" % [ammo24, ammo25])

	# no invulnerability, the same hit box: a round mid-roll deals the sheet's number
	drive(u, 360)
	var torso := u.get_node("HitBoxes/TorsoHitBox") as Area3D
	var box_before: Vector3 = ((torso.get_node("CollisionShape3D") as CollisionShape3D).shape as BoxShape3D).size
	var at_before := torso.position
	var foe := lone_character(BaseCharacter.Team.RED, u.global_position + Vector3(8, 0, 0))
	await frames(2)
	u.health_component.reset()
	drive(u, 1, Vector2.ZERO, 0, NetCmd.ROLL)
	drive(u, 11)
	await frames(1) # the hit boxes follow the body into the physics space
	var rolling_now: bool = m != null and m.is_rolling()
	var fw := foe.current_weapon
	fw.reset_state()
	var origin := foe.global_position + Vector3(0, BotBrain.MUZZLE_HEIGHT, 0)
	var shot: Dictionary = fw.fire(origin, (body_point(u) - origin).normalized(), false, foe)
	var size_now: Vector3 = ((torso.get_node("CollisionShape3D") as CollisionShape3D).shape as BoxShape3D).size
	check("roll: no invulnerability: a round at the torso mid-roll deals the sheet's 12", rolling_now and shot.get("target") == u and is_equal_approx(u.health_component.current_hp, 100.0 - fw.stats.damage_torso),
		"rolling %s, hit %s, hp %.1f" % [rolling_now, shot.get("target"), u.health_component.current_hp])
	check("roll: the same hit box (size and place on the body)", size_now == box_before and torso.position == at_before)
	drive(u, 30)
	await free_all([u, foe, world])
	await roll_prediction()
	await roll_offline_player()

# The client predicts with NetSim.step (abilities off), the server runs it (abilities on): the same commands give the
# same body tick for tick. A correction replays from the acknowledged command with the move state saved then.
func roll_prediction() -> void:
	var world := await make_world([ledge_box(1.1, -3.0, 0.0)])
	var client := fresh_unit(Vector3(0, 0.05, 0))
	var client_seat := _seat
	var server := fresh_unit(Vector3(0, 0.05, 0)) # the same place: units never collide, so the two do not touch
	var server_seat := _seat
	await frames(2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261122
	# 12 rounds of 150 commands: from the start spot, walk into the ledge (a climb), then 110 random commands
	var cmds: Array[NetCmd] = []
	var resets: Array[int] = []
	var yaw := 0.0
	var move := Vector2.ZERO
	for round_i in 12:
		resets.append(cmds.size())
		for i in 40:
			cmds.append(mk_cmd(Vector2(0, -1), 0, 0, 0.0))
		yaw = 0.0
		for i in 110:
			if i % 9 == 0:
				move = [Vector2.ZERO, Vector2(0, 1), Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0.7, 0.7)][rng.randi_range(0, 5)]
			if rng.randf() < 0.05:
				yaw = wrapf(yaw + rng.randf_range(-1.0, 1.0), -PI, PI)
			var buttons := NetCmd.JUMP if rng.randf() < 0.02 else 0
			var actions := NetCmd.ROLL if (i == 20 or rng.randf() < 0.03) else 0
			cmds.append(mk_cmd(move, buttons, actions, yaw))
	var worst := 0.0
	var saved := {}
	var at_pos := {}
	var next_reset := 0
	var cm = moves_of(client)
	for i in cmds.size():
		if next_reset < resets.size() and i == resets[next_reset]:
			next_reset += 1
			for u: BaseCharacter in [client, server]:
				u.global_position = Vector3(0, 0.05, 0)
				u.velocity = Vector3.ZERO
		NetSim.step(client, cmds[i], client_seat, TICK, false)
		server.process_abilities_and_buffs(TICK) # as the server does for a seat
		NetSim.step(server, cmds[i], server_seat, TICK, true)
		worst = maxf(worst, client.global_position.distance_to(server.global_position))
		at_pos[i] = client.global_position
		# keep the state at a few commands mid-roll and mid-climb, on the ground, 12 commands from the next reset
		var room := (resets[next_reset] if next_reset < resets.size() else cmds.size()) - i > 13
		if cm != null and room and client.is_on_floor() and saved.size() < 6 and (cm.is_rolling() or cm.is_mantling()) and not saved.has(i - 1) and not saved.has(i - 2):
			if saved.values().filter(func(v): return v.rolling == cm.is_rolling()).size() < 3:
				saved[i] = {"pos": client.global_position, "vel": client.velocity, "coyote": client._coyote_timer, "jump": client._jump_buffer_timer,
					"floor": client._was_on_floor, "moves": cm.save(), "rolling": cm.is_rolling()}
	var rolls: int = cm.rolls if cm else 0
	var mantles: int = cm.mantles if cm else 0
	check("prediction = server: %d commands with rolls (%d), climbs (%d), jumps and turns put the client's body exactly where the server's is" % [cmds.size(), rolls, mantles],
		rolls >= 5 and mantles >= 8 and worst < 0.0001, "worst %.5f m" % worst)
	# the replay from a saved state, as NetClient._own does after a correction (movement only)
	var replay_worst := 0.0
	var unsaved_worst := 0.0
	for k: int in saved:
		var s: Dictionary = saved[k]
		for restore_moves in [true, false]:
			client.global_position = s.pos
			client.velocity = s.vel
			if s.floor and not client.is_on_floor():
				client.apply_floor_snap()
			client._coyote_timer = s.coyote
			client._jump_buffer_timer = s.jump
			client._was_on_floor = s.floor
			if restore_moves and cm:
				cm.restore(s.moves)
			for j in range(k + 1, k + 13):
				NetSim.replay_move(client, cmds[j], TICK)
			var err := client.global_position.distance_to(at_pos[k + 12])
			if restore_moves:
				replay_worst = maxf(replay_worst, err)
			else:
				unsaved_worst = maxf(unsaved_worst, err)
	check("a correction replays 12 commands from the saved move state onto the same path (%d saves mid-roll or mid-climb; worst under 1 mm)" % saved.size(),
		M != null and saved.size() >= 4 and replay_worst < 0.001, "worst %.4f m (without the saved move state: %.3f m)" % [replay_worst, unsaved_worst])
	var src := FileAccess.get_file_as_string("res://scripts/net/net_client.gd")
	check("the net client sends the roll bit and keeps and restores the move state with each prediction",
		src.contains("NetCmd.ROLL") and src.contains("Moves.of(p).save()") and src.contains("Moves.of(p).restore("))
	await free_all([client, server, world])

# Offline: the key (Left Shift by default) rolls the player of a real match
func roll_offline_player() -> void:
	await boot(3)
	await freeze_ai()
	var p := player()
	var has_key := InputMap.has_action("roll")
	var key_ok := false
	if has_key:
		for e in InputMap.action_get_events("roll"):
			key_ok = key_ok or (e is InputEventKey and (e as InputEventKey).physical_keycode == KEY_SHIFT)
	check("the roll key exists and is Left Shift by default", has_key and key_ok)
	p.set_physics_process(true)
	p.force_mouse_focus = true
	await frames(30)
	var p0 := p.global_position
	if has_key:
		Input.action_press("roll")
	await frames(1)
	if has_key:
		Input.action_release("roll")
	await frames(24)
	var d := flat(p.global_position - p0)
	between("offline: the player's roll key rolls the player about 3.5 m (the map's ground, not flat)", d.length(), 3.2, 3.6, " m")
	await unboot()

# ---- 2. the auto-mantle -----------------------------------------------------------------

## Pushes `u` with `move` until it has climbed (then lets go and stands 5 ticks) or `limit` commands passed. Returns
## [commands to the start of the climb, commands the climb took, feet height at the end]
func push_into(u: BaseCharacter, move: Vector2, limit: int = 90, buttons: int = 0) -> Array:
	var m = moves_of(u)
	var started := -1
	var took := -1
	for i in limit:
		var before: bool = m != null and m.is_mantling()
		drive(u, 1, move, buttons)
		var now: bool = m != null and m.is_mantling()
		if now and not before and started < 0:
			started = i + 1
		if before and not now and took < 0:
			took = i + 1 - started
			drive(u, 5)
			break
	return [started, took, u.global_position.y]

func section_mantle() -> void:
	var cases := {1.1: true, 1.2: true, 1.25: false, 1.4: false, 0.6: true}
	var x := 0.0
	var boxes := []
	for h: float in cases:
		boxes.append(ledge_box(h, -2.0, x))
		x += 10.0
	boxes.append(ledge_box(1.1, -2.0, 60.0)) # for keys
	boxes.append(ledge_box(1.1, -2.0, 80.0)) # with a roof over its top: no room
	boxes.append([Vector3(80.0, 1.1 + 0.9 + 0.5, -3.5), Vector3(4.0, 1.0, 3.0)])
	boxes.append(ledge_box(1.1, -2.0, 100.0)) # a strafe along its face
	var world := await make_world(boxes)
	# the design's check: a 1.1 m box climbed by a stick push alone
	var u := fresh_unit(Vector3(0, 0.05, 0))
	await frames(2)
	drive(u, 10)
	var r := push_into(u, Vector2(0, -1), 90, NetCmd.ANALOG) # a full stick forward
	var stick: Array = r
	check("mantle: a 1.1 m box is climbed by a stick push alone (no jump): the feet end on its top", absf(float(r[2]) - 1.1) < 0.05 and u.is_on_floor(), "feet %.3f m, climb started after %d commands" % [r[2], r[0]])
	check("mantle: the climb takes 0.35 s (21 ticks)", int(r[1]) == 21, "%d ticks" % r[1])
	await free_all([u])
	var i := 0
	for h: float in cases:
		u = fresh_unit(Vector3(i * 10.0, 0.05, 0))
		await frames(2)
		drive(u, 10)
		r = push_into(u, Vector2(0, -1), 120)
		var climbed := absf(float(r[2]) - h) < 0.05
		check("mantle: a %.2f m ledge is %s" % [h, "climbed" if cases[h] else "not climbed (over 1.2 m)"], climbed == cases[h], "feet %.3f m after %d commands" % [r[2], 120])
		await free_all([u])
		i += 1
	# keys: the same climb at the same tick (a key press is not ANALOG: the same move struct)
	u = fresh_unit(Vector3(60, 0.05, 0))
	await frames(2)
	drive(u, 10)
	var keys := push_into_keys(u)
	check("mantle: the same for keys and touch (the same start tick, the same 21 ticks, the same top)", keys[0] == stick[0] and keys[1] == stick[1] and absf(float(keys[2]) - float(stick[2])) < 0.001,
		"keys %s, stick %s" % [str(keys), str(stick)])
	await free_all([u])
	# no room on top
	u = fresh_unit(Vector3(80, 0.05, 0))
	await frames(2)
	drive(u, 10)
	r = push_into(u, Vector2(0, -1), 90)
	check("mantle: no climb under a roof with no room for the body on top", float(r[2]) < 0.1, "feet %.3f m" % r[2])
	await free_all([u])
	# a strafe along the face of a low ledge never climbs it
	u = fresh_unit(Vector3(98.5, 0.05, -1.58)) # 2 cm off the face, no push into it
	await frames(2)
	drive(u, 10)
	var m = moves_of(u)
	drive(u, 90, Vector2(1, 0), NetCmd.ANALOG)
	check("mantle: a strafe along the face of a 1.1 m ledge does not climb it", m != null and m.mantles == 0 and u.global_position.y < 0.1, "feet %.3f m, %d mantles" % [u.global_position.y, m.mantles if m else -1])
	await free_all([u])
	# no firing while climbing
	u = fresh_unit(Vector3(0, 0.05, 0))
	await frames(2)
	drive(u, 10)
	var w := u.current_weapon
	w.reset_state()
	m = moves_of(u)
	var fired_climbing := 0
	for k in 90:
		var a0 := w.current_ammo
		var was: bool = m != null and m.is_mantling()
		drive(u, 1, Vector2(0, -1), NetCmd.FIRE_HELD)
		if was and w.current_ammo < a0:
			fired_climbing += 1
	check("mantle: no round leaves while climbing (trigger held all the way)", m != null and m.mantles == 1 and fired_climbing == 0, "%d rounds while climbing" % fired_climbing)
	await free_all([u, world])
	await mantle_offline_player()

func push_into_keys(u: BaseCharacter) -> Array:
	# a key push: the move vector without the ANALOG bit (NetCmd.ANALOG is how a stick is told apart)
	return push_into(u, Vector2(0, -1), 90)

# Offline: the player's own path (Player._physics_process) climbs too: W held into a 1.1 m box at the lift
func mantle_offline_player() -> void:
	await boot(4)
	await freeze_ai()
	var p := player()
	var stage := Node3D.new()
	root.add_child(stage)
	add_box(stage, LIFT + Vector3(0, -0.5, 0), Vector3(30, 1, 30))
	add_box(stage, LIFT + Vector3(0, 0.55, -3.0), Vector3(4, 1.1, 2))
	place(p, LIFT + Vector3(0, 0.05, 0), 0.0)
	p.set_physics_process(true)
	p.force_mouse_focus = true
	await frames(10)
	var pm = moves_of(p)
	Input.action_press("move_forward")
	for i in 60:
		await frames(1)
		if pm != null and pm.mantles > 0 and not pm.is_mantling():
			break # on top: let go before walking off its far side
	Input.action_release("move_forward")
	await frames(5)
	near("offline: the player holding forward into a 1.1 m box ends on its top", p.global_position.y - LIFT.y, 1.1, 0.06, " m")
	await free_all([stage])
	await unboot()

# ---- 3. the speed fuzz ------------------------------------------------------------------

func section_fuzz() -> void:
	var boxes := [ledge_box(1.1, -2.0, 0.0), ledge_box(0.6, -2.0, 5.0), ledge_box(1.4, -2.0, -5.0), ledge_box(1.2, 4.0, 0.0, 1.0, 6.0)]
	var world := await make_world(boxes)
	var u := fresh_unit(Vector3(0, 0.05, 0))
	await frames(2)
	drive(u, 10)
	var m = moves_of(u)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var worst := 0.0
	var worst_at := ""
	var worst_roll := 0.0
	var worst_roll_dist := 0.0
	var over := 0 # ticks over the cap outside a roll
	var over_roll := 0 # ticks over the roll's own profile x 1.05
	var roll_from := Vector3.INF
	var rolls0: int = m.rolls if m else 0
	var mantles0: int = m.mantles if m else 0
	var steps := 0
	var t0 := Time.get_ticks_msec()
	var yaw := 0.0
	for s in FUZZ_SEQUENCES:
		# a hostile client: any move vector (keys or stick, even (1, 1)), any buttons, any yaw jumps, the roll bit
		if flat(u.global_position).length() > 9.0 or u.global_position.y < -1.0:
			u.global_position = Vector3(rng.randf_range(-4.0, 4.0), 0.05, rng.randf_range(-1.0, 3.0))
			u.velocity = Vector3.ZERO
			roll_from = Vector3.INF
			drive(u, 2)
		var move := Vector2.ZERO
		var buttons := 0
		var hold := 1
		for t in FUZZ_TICKS:
			hold -= 1
			if hold <= 0:
				hold = rng.randi_range(1, 12)
				match rng.randi_range(0, 3):
					0:
						move = Vector2(rng.randi_range(-1, 1), rng.randi_range(-1, 1)) # keys, diagonals unnormalised
					1:
						move = Vector2(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0))
					2:
						move = Vector2(0, -1)
					3:
						move = Vector2.ZERO
				buttons = (NetCmd.ANALOG if rng.randf() < 0.4 else 0) | (NetCmd.FIRE_HELD if rng.randf() < 0.2 else 0) | (NetCmd.ADS if rng.randf() < 0.3 else 0)
			var b := buttons | (NetCmd.JUMP if rng.randf() < 0.06 else 0)
			var actions := NetCmd.ROLL if rng.randf() < 0.05 else 0
			if rng.randf() < 0.05:
				yaw = rng.randf_range(-PI, PI) # a flick
			else:
				yaw = wrapf(yaw + rng.randf_range(-0.15, 0.15), -PI, PI)
			var rolling_before: bool = m != null and m.is_rolling()
			var n_roll: int = M.ticks(M.ROLL_SECONDS) if M else 24
			var roll_i: int = (n_roll - m.roll_left) if rolling_before else 0
			var before := u.global_position
			drive(u, 1, move, b, actions, yaw)
			steps += 1
			var speed := flat(u.global_position - before).length() / TICK
			var started_now: bool = m != null and m.roll_cooldown == (M.ticks(M.ROLL_COOLDOWN_S) if M else -1)
			if started_now:
				roll_from = before
				roll_i = 0
			if rolling_before or started_now:
				var cap: float = M.roll_speed(roll_i, n_roll) * 1.05 if M else SPEED_CAP
				worst_roll = maxf(worst_roll, speed / (cap / 1.05))
				if speed > cap:
					over_roll += 1
				if m != null and not m.is_rolling() and roll_from.is_finite():
					worst_roll_dist = maxf(worst_roll_dist, flat(u.global_position - roll_from).length())
					roll_from = Vector3.INF
			else:
				var v := maxf(speed, flat(u.velocity).length())
				if v > worst:
					worst = v
					worst_at = "moved %.3f m/s, velocity %.3f m/s, from %s to %s, floor %s, wall %s, mantling %s, move %s, buttons %d" % [speed, flat(u.velocity).length(),
						str(before), str(u.global_position), u.is_on_floor(), u.is_on_wall(), m != null and m.is_mantling(), str(move), b]
				if speed > SPEED_CAP or flat(u.velocity).length() > SPEED_CAP:
					over += 1
	var ms := Time.get_ticks_msec() - t0
	metric("fuzz_worst_speed_mps", worst)
	metric("fuzz_worst_roll_speed_share", worst_roll)
	metric("fuzz_steps_per_s", steps * 1000.0 / maxf(1.0, ms))
	var rolls: int = (m.rolls if m else 0) - rolls0
	var mantles: int = (m.mantles if m else 0) - mantles0
	check("speed fuzz: %d random sequences (%d commands, %d rolls, %d mantles): horizontal speed never over 6.5 x 1.05 = %.3f m/s outside a roll" % [FUZZ_SEQUENCES, steps, rolls, mantles, SPEED_CAP],
		worst <= SPEED_CAP and over == 0 and rolls > 1000 and mantles > 50, "worst %.3f m/s, %d ticks over: %s" % [worst, over, worst_at])
	check("speed fuzz: inside a roll never over the roll's own speed x 1.05, and no roll covers more than 3.5 x 1.05 m",
		M != null and over_roll == 0 and worst_roll <= 1.05 and worst_roll_dist <= 3.5 * 1.05, "worst %.3f of the profile, longest roll %.3f m, %d ticks over" % [worst_roll, worst_roll_dist, over_roll])
	await free_all([u, world])

# ---- 4. regeneration --------------------------------------------------------------------

func tick_life(u: BaseCharacter, n: int) -> void:
	for i in n:
		u.process_abilities_and_buffs(TICK)

func section_regen() -> void:
	var u := lone_character(BaseCharacter.Team.BLUE, Vector3(0, 0, 0))
	await frames(2)
	tick_life(u, 5)
	var hp := u.health_component
	hp.take_damage(30.0, false, null)
	tick_life(u, 479)
	var at_479 := hp.current_hp
	tick_life(u, 1)
	var at_480 := hp.current_hp
	tick_life(u, 60)
	var at_540 := hp.current_hp
	check("regeneration: nothing before 8 s without damage (70 HP after 7.98 s)", is_equal_approx(at_479, 70.0), "%.3f" % at_479)
	check("regeneration: it starts at 8.0 s", at_480 > 70.0, "%.3f" % at_480)
	near("regeneration: 10 HP a second", at_540 - at_480, 10.0, 0.01, " HP")
	tick_life(u, 300)
	check("regeneration: it stops at full health (100, never over)", is_equal_approx(hp.current_hp, 100.0), "%.3f" % hp.current_hp)
	# a hit during regeneration starts the 8 s again
	hp.take_damage(50.0, false, null)
	tick_life(u, 500)
	var mid := hp.current_hp
	hp.take_damage(5.0, false, null)
	var after_hit := hp.current_hp
	tick_life(u, 479)
	check("regeneration: a hit during it starts the 8 s again", mid > 50.0 and is_equal_approx(hp.current_hp, after_hit), "%.2f -> %.2f -> %.2f" % [mid, after_hit, hp.current_hp])
	tick_life(u, 600)
	# a burn tick is damage; a bandage is not
	hp.take_damage(40.0, false, null)
	u.apply_burn_debuff(null)
	var burn_ticks := 0
	while u.burn_ticks_remaining > 0 and burn_ticks < 400:
		tick_life(u, 1) # the six burn ticks, the last near 3.0 s
		burn_ticks += 1
	var after_burn := hp.current_hp
	tick_life(u, 479)
	var still := hp.current_hp
	tick_life(u, 2)
	check("regeneration: a burn tick counts as damage (8 s from the last tick)", is_equal_approx(still, after_burn) and hp.current_hp > after_burn, "%.2f, %.2f, %.2f" % [after_burn, still, hp.current_hp])
	tick_life(u, 900)
	hp.take_damage(60.0, false, null)
	tick_life(u, 60)
	u.use_bandage()
	tick_life(u, 419) # 8.0 s after the hit, 3 s of bandage in between
	var before_regen := hp.current_hp
	tick_life(u, 2)
	check("regeneration: a bandage does not restart the clock (regeneration still starts 8 s after the hit)", hp.current_hp > before_regen, "%.2f -> %.2f" % [before_regen, hp.current_hp])
	hp.take_damage(500.0, false, null)
	tick_life(u, 900)
	check("regeneration: never on a dead unit", hp.is_dead and hp.current_hp == 0.0)
	await free_all([u])
	# in a real match: a bot (BotBrain ticks it) and the player (Player ticks it)
	await boot(5)
	var bot: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	var p := player()
	await sim_seconds(1.0)
	bot.bandage_cooldown_timer = 60.0 # it would bandage itself: regeneration alone is measured here
	for c in characters(): # feature kits: a Cook's E bandages itself and a hurt mate within 6 m
		var rs := Roles.state(c)
		if rs:
			rs.gadget_cooldown = 60.0
	bot.health_component.take_damage(40.0, false, null)
	p.health_component.take_damage(40.0, false, null)
	await sim_seconds(9.5)
	check("regeneration in a match: a bot hit for 40 has healed about 15 HP 9.5 s later", bot.health_component.current_hp >= 72.0 and bot.health_component.current_hp <= 78.0, "%.1f HP" % bot.health_component.current_hp)
	check("regeneration in a match: so has the player", p.health_component.current_hp >= 72.0 and p.health_component.current_hp <= 78.0, "%.1f HP" % p.health_component.current_hp)
	await unboot()

# ---- 5. waves and protection ------------------------------------------------------------

func wave_of(t: float) -> float:
	return SW.respawn_time(t) if SW else t + GameManager.RESPAWN_DELAY

func section_waves() -> void:
	var waits: Array = []
	var off_wave := 0
	for i in 2000:
		var t := i * 0.05
		var back := wave_of(t)
		waits.append(back - t)
		if absf(back / 5.0 - roundf(back / 5.0)) > 0.0001:
			off_wave += 1
	waits.sort()
	check("waves: every respawn lands on a 5 s wave of the match clock", off_wave == 0, "%d of %d off a wave" % [off_wave, waits.size()])
	check("waves: the wait is 6 to 11 s", float(waits[0]) >= 6.0 - 0.0001 and float(waits.back()) < 11.0 + 0.0001, "%.2f..%.2f s" % [waits[0], waits.back()])
	near("waves: the mean wait is the old fixed delay, 8.5 s (the match-length knob)", mean(waits), GameManager.RESPAWN_DELAY, 0.05, " s")
	check("waves: two deaths 2.5 s apart (10.5 s and 13.0 s) come back on the same wave", wave_of(10.5) == wave_of(13.0), "%.1f / %.1f" % [wave_of(10.5), wave_of(13.0)])
	check("waves: MIN_WAIT_S + half a wave is GameManager.RESPAWN_DELAY", SW != null and is_equal_approx(SW.MIN_WAIT_S + SW.WAVE_S / 2.0, GameManager.RESPAWN_DELAY))
	# in a match: a bot killed comes back on its wave, not before
	await boot(6)
	await freeze_ai()
	await sim_seconds(1.3)
	var bot: BaseCharacter = team_units(BaseCharacter.Team.RED)[1]
	var died_at := gm.match_time
	bot.health_component.take_damage(1000.0, false, null)
	var told := gm.respawn_time_left(bot)
	near("waves in a match: the game says how long the bot stays down (to its wave)", told, wave_of(died_at) - died_at, 0.02, " s")
	await sim_seconds(told - 0.1)
	var down := bot.health_component.is_dead
	await sim_seconds(0.2)
	check("waves in a match: down until its wave, back on it", down and not bot.health_component.is_dead, "down %s, back %s at %.2f s" % [down, not bot.health_component.is_dead, gm.match_time])
	# a held flag with an enemy within 15 m is no spawn point
	var f: CapturePoint = flags()[0]
	f.current_owner = CapturePoint.OwnerTeam.RED
	var blue: BaseCharacter = team_units(BaseCharacter.Team.BLUE)[1]
	place(blue, f.global_position + Vector3(6, 0.5, 0))
	await frames(2)
	var near_flag := 0
	for i in 60:
		if flat(gm.get_team_spawn_position(BaseCharacter.Team.RED) - f.global_position).length() < 7.0:
			near_flag += 1
	place(blue, f.global_position + Vector3(25, 0.5, 0))
	await frames(2)
	var near_flag_safe := 0
	for i in 60:
		if flat(gm.get_team_spawn_position(BaseCharacter.Team.RED) - f.global_position).length() < 7.0:
			near_flag_safe += 1
	check("safe held flag: with an enemy 6 m from it, no spawn there (60 draws)", near_flag == 0, "%d of 60" % near_flag)
	check("safe held flag: with the enemy 25 m away, spawns there again", near_flag_safe > 0, "%d of 60" % near_flag_safe)
	await unboot()

func section_protection() -> void:
	var world := await make_world([])
	var u := lone_character(BaseCharacter.Team.RED, Vector3(0, 0, 0))
	var foe := lone_character(BaseCharacter.Team.BLUE, Vector3(0, 0, 6))
	await frames(2)
	tick_life(u, 2) # the rules run for this unit (offline or on the server)
	var hp := u.health_component
	var hurt := 100.0 - foe.current_weapon.stats.damage_torso # one SMG round at 6 m (no falloff): the gun's .tres, not a copy
	var shoot := func() -> Dictionary:
		var fw := foe.current_weapon
		fw.reset_state()
		var origin := foe.global_position + Vector3(0, BotBrain.MUZZLE_HEIGHT, 0)
		return fw.fire(origin, (body_point(u) - origin).normalized(), false, foe)
	u.reset_for_respawn()
	hp.reset()
	tick_life(u, 60)
	await frames(1)
	var r: Dictionary = shoot.call()
	check("protection: 1 s after a respawn a round at the torso passes through (no damage, no hit)", is_equal_approx(hp.current_hp, 100.0) and r.get("target") == null, "hp %.1f, hit %s" % [hp.current_hp, r.get("target")])
	tick_life(u, 59)
	await frames(1)
	r = shoot.call()
	var at_119 := hp.current_hp
	tick_life(u, 1)
	await frames(1)
	r = shoot.call()
	check("protection: it lasts 2.0 s (still on at 1.98 s, off at 2.0 s)", is_equal_approx(at_119, 100.0) and is_equal_approx(hp.current_hp, hurt), "%.1f then %.1f (want %.1f)" % [at_119, hp.current_hp, hurt])
	var rules = rules_of(u)
	check("protection: it ended on time", rules != null and rules.last_guard_end == &"time", str(rules.last_guard_end if rules else ""))
	# the unit's own first shot ends it at once
	u.reset_for_respawn()
	hp.reset()
	tick_life(u, 10)
	var uw := u.current_weapon
	uw.reset_state()
	u.fire_weapon(u.global_position + Vector3(0, 1.3, 0), Vector3.FORWARD)
	await frames(1)
	r = shoot.call()
	check("protection: the unit's first shot ends it at once (the next enemy round hurts)", is_equal_approx(hp.current_hp, hurt) and rules != null and rules.last_guard_end == &"shot", "hp %.1f (want %.1f), ended by %s" % [hp.current_hp, hurt, rules.last_guard_end if rules else ""])
	u.reset_for_respawn()
	hp.reset()
	tick_life(u, 10)
	u.bandage_cooldown_timer = 0.0
	u.use_bandage()
	check("protection: a bandage ends it", rules != null and not rules.is_guarded() and rules.last_guard_end == &"ability")
	# in lag compensation: a protected unit's boxes are not there
	u.reset_for_respawn()
	tick_life(u, 2)
	var from := foe.global_position + Vector3(0, 1.0, 0)
	var dir := (body_point(u) - from).normalized()
	var guarded_hit := NetLagComp.ray_unit(u, u.global_position, u.rotation.y, from, dir, 50.0)
	tick_life(u, 120)
	var open_hit := NetLagComp.ray_unit(u, u.global_position, u.rotation.y, from, dir, 50.0)
	check("protection: the server's lag compensation passes through a protected unit and hits it after", guarded_hit.is_empty() and not open_hit.is_empty())
	# where the rules do not run (a net client's puppets and own unit), a respawn guards nothing
	var puppet := lone_character(BaseCharacter.Team.RED, Vector3(3, 0, 0))
	await frames(1)
	puppet.reset_for_respawn()
	var layers := puppet.hit_boxes.get_children().map(func(b): return (b as Area3D).collision_layer)
	check("protection runs only where the match rules tick (a net client keeps its puppets' hit boxes)", layers.all(func(l): return l == 8), str(layers))
	await free_all([u, foe, puppet, world])
	# a flag zone the team does not hold ends it; its own held flag does not
	await boot(7)
	await freeze_ai()
	var red: BaseCharacter = team_units(BaseCharacter.Team.RED)[2]
	var fs := flags()
	var own: CapturePoint = fs[0]
	var foreign: CapturePoint = fs[1]
	own.current_owner = CapturePoint.OwnerTeam.RED
	foreign.current_owner = CapturePoint.OwnerTeam.BLUE
	for f in fs:
		f.set_process(false)
	tick_life(red, 2)
	red.reset_for_respawn()
	place(red, own.global_position + Vector3(1, 0.3, 0))
	await frames(4)
	tick_life(red, 10)
	var kept: bool = rules_of(red) != null and rules_of(red).is_guarded()
	place(red, foreign.global_position + Vector3(1, 0.3, 0))
	await frames(4)
	tick_life(red, 2)
	check("protection: standing in its own held flag keeps it; stepping into one it does not hold ends it", kept and rules_of(red) != null and not rules_of(red).is_guarded() and rules_of(red).last_guard_end == &"flag",
		"kept %s, then %s" % [kept, rules_of(red).last_guard_end if rules_of(red) else ""])
	await unboot()

# ---- 6. the randf lint ------------------------------------------------------------------

## The rules of motion, health and the moves: no random number at all
const RULE_FILES := ["res://scripts/base_character.gd", "res://scripts/health_component.gd", "res://scripts/hit_box.gd", "res://scripts/weapon_stats.gd"]
## Code that decides the match and may draw from the global generator, which the shared boot seeds (seed(n)).
## Everything else draws from its own seeded RandomNumberGenerator, so a visual can never shift a seeded match.
## The perk offer (scripts/perks/team_levels.gd) is on the list: which perks a team is offered decides the match, so a
## seed must repeat it (feature perks; added by intfix2 2026-11-23).
## The pellet spread (scripts/arms/arms_rules.gd fire_pellets) is weapon_base.gd's spread for a scatter gun: the same
## `spread_rng if online else randf()` draw, and where a pellet goes decides a hit (feature arms; added by intfix3 2026-11-23).
## The TDM hunt (scripts/modes/team_deathmatch.gd _pick_prey): which enemy a bot hunts decides the match, so a seed
## must repeat it (feature modes; added at the cart merge 2026-11-23).
## The siege's wave and phase lengths, spawn spots, carrier flags and carrier reflexes (bot_brain's own draws) decide a
## siege run, so a seed must repeat it: the 50-run gates replay seeds (feature siege; added by siege-17 2026-11-24).
const MATCH_RNG_FILES := ["res://scripts/bot_brain.gd", "res://scripts/game_manager.gd", "res://scripts/weapon_base.gd", "res://scripts/command/",
	"res://scripts/perks/team_levels.gd", "res://scripts/arms/arms_rules.gd", "res://scripts/modes/team_deathmatch.gd",
	"res://scripts/modes/harbour_siege.gd", "res://scripts/siege/siege_director.gd", "res://scripts/siege/siege_run.gd", "res://scripts/siege/siege_carriers.gd",
	"res://scripts/roles/kit/bot_senses.gd"] # moments M-24: a peppered bot's aim error, bot_brain's aim split out (BotSenses.aim)
## Code outside the rules of the match whose OWN generator is seeded from the clock on purpose (`rng.randomize()`, the
## instance's method: the match generator is untouched): a player's name differs from session to session
## (PlayerNames.session_name offline, the server's seat names). A seed need not repeat a name, and no name draw can
## shift a seeded match. A bare randomize() is still caught in these files (added by intfix2 2026-11-23).
## A party code (scripts/front/front_server.gd, feature front) is the same kind: a seed must not repeat it, or a stranger
## could guess a friend's party (added by intfix3 2026-11-23).
## A room code (scripts/rooms/room_host.gd, M7 step 4) is the same kind: a private room's code is its key (feature rooms3).
const CLOCK_RNG_FILES := ["res://scripts/safety/player_names.gd", "res://scripts/safety/safety_server.gd",
	"res://scripts/front/front_server.gd", "res://scripts/rooms/room_host.gd"]
## randomize() of the global scope (not a generator's own `.randomize()`)
const RESEED_GLOBAL := "(?<![A-Za-z0-9_.])randomize\\s*\\("
const RAND_ANY := "(?<![A-Za-z0-9_])(randf|randi|randfn|randf_range|randi_range|rand_range|RandomNumberGenerator|randomize)(?![A-Za-z0-9_])"
const RAND_GLOBAL := "(?<![A-Za-z0-9_.])(randf|randi|randfn|randf_range|randi_range|rand_range)\\s*\\("

func scripts_under(dir: String) -> Array:
	var out: Array = []
	var d := DirAccess.open(dir)
	if d == null:
		return out
	for f in d.get_files():
		if f.ends_with(".gd"):
			out.append(dir.path_join(f))
	for sub in d.get_directories():
		out.append_array(scripts_under(dir.path_join(sub)))
	return out

static func code_only(src: String) -> String:
	var lines := []
	for line in src.split("\n"):
		var cut := line.find("#")
		lines.append(line if cut < 0 else line.substr(0, cut))
	return "\n".join(lines)

## [path, rule] for every breach of the gameplay rules on random numbers in `sources` (path -> text)
static func rng_violations(sources: Dictionary) -> Array:
	var out: Array = []
	var any := RegEx.create_from_string(RAND_ANY)
	var global := RegEx.create_from_string(RAND_GLOBAL)
	for path: String in sources:
		var code := code_only(sources[path])
		var by_clock := code.contains(".randomize(")
		if RegEx.create_from_string(RESEED_GLOBAL).search(code):
			out.append([path, "randomize() reseeds the match generator from the clock"])
		if by_clock and not (path in CLOCK_RNG_FILES):
			out.append([path, "a generator seeded from the clock outside the name code: a seed cannot repeat it"])
		if code.contains("RandomNumberGenerator.new()") and not RegEx.create_from_string("\\.seed\\s*=").search(code) and not by_clock:
			out.append([path, "an unseeded RandomNumberGenerator"])
		if path in RULE_FILES or path.begins_with("res://scripts/moves/"):
			if any.search(code):
				out.append([path, "a random number in the rules of motion, health or the moves"])
		elif global.search(code) and not MATCH_RNG_FILES.any(func(p: String) -> bool: return path == p or (p.ends_with("/") and path.begins_with(p))):
			out.append([path, "draws from the match generator but does not decide the match"])
	return out

func section_lint() -> void:
	var sources := {}
	for path in scripts_under("res://scripts"):
		sources[path] = FileAccess.get_file_as_string(path)
	var bad := rng_violations(sources)
	check("randf lint (%d scripts): no randomize(), every RandomNumberGenerator seeded, no random number in the rules of motion, health and the moves, the match generator only in code that decides the match" % sources.size(),
		bad.is_empty(), str(bad))
	check("randf lint: scripts/moves/ is covered and clean", sources.keys().any(func(p: String) -> bool: return p.begins_with("res://scripts/moves/")))
	# the lint bites (its own self-tests, on made-up sources)
	check("and it catches randomize()", rng_violations({"res://scripts/x.gd": "func _ready():\n\trandomize()\n"}).size() == 1)
	check("and an unseeded RandomNumberGenerator", rng_violations({"res://scripts/x.gd": "var r := RandomNumberGenerator.new()\nfunc f():\n\treturn r.randf()\n"}).size() == 1)
	var name_file: String = CLOCK_RNG_FILES[0]
	var clock_rng := "var r := RandomNumberGenerator.new()\nfunc f():\n\tr.randomize()\n\treturn r.randi()\n"
	check("and a generator seeded from the clock (r.randomize()) outside the name code", rng_violations({"res://scripts/combat_fx.gd": clock_rng}).size() == 1,
		str(rng_violations({"res://scripts/combat_fx.gd": clock_rng})))
	check("but not in the name code (CLOCK_RNG_FILES: a name need not repeat), where a bare randomize() is still caught",
		rng_violations({name_file: clock_rng}).is_empty() and rng_violations({name_file: "func _ready():\n\trandomize()\n"}).size() == 1)
	check("and a random roll length in the moves", rng_violations({"res://scripts/moves/moves.gd": "func f():\n\treturn 3.5 * randf_range(0.9, 1.1)\n"}).size() == 1)
	check("and a regeneration with a random rate", rng_violations({"res://scripts/base_character.gd": "func f():\n\thealth_component.heal(randf() * 10.0)\n"}).size() == 1)
	check("and a visual that draws from the match generator", rng_violations({"res://scripts/combat_fx.gd": "func f():\n\treturn randf()\n"}).size() == 1)
	check("but not a seeded generator of its own, nor a comment", rng_violations({"res://scripts/combat_fx.gd": "var r := RandomNumberGenerator.new() # never randf()\nfunc _ready():\n\tr.seed = 4\nfunc f():\n\treturn r.randf()\n"}).is_empty())
	check("the damage-path lint (no random damage) is combat_feel's: it is still there", FileAccess.get_file_as_string("res://tests/suites/combat_feel.gd").contains("func random_damage_violations"))

# ---- 7. the 15 m rule through the shared step ------------------------------------------

func section_first_shot() -> void:
	var world := await make_world([])
	var shooter := fresh_unit(Vector3(0, 0, 0))
	var victim := lone_character(BaseCharacter.Team.RED, Vector3(0, 0, -15))
	await frames(3)
	var seat := NetSim.Seat.new()
	var origin_off := Vector3(0, BotBrain.MUZZLE_HEIGHT, 0)
	var chest := body_point(victim)
	var dir := (chest - (shooter.global_position + origin_off)).normalized()
	var fire_cmd := func(buttons: int) -> NetCmd:
		_seq += 1
		var c := NetCmd.new()
		c.seq = _seq
		c.buttons = buttons
		c.yaw = atan2(-dir.x, -dir.z)
		c.pitch = asin(dir.y)
		c.aim_yaw = c.yaw
		c.aim_pitch = c.pitch
		c.origin_offset = origin_off
		return c.quantise()
	var smg := shooter.current_weapon
	victim.health_component.max_hp = 100000.0
	victim.health_component.reset()
	smg.reset_state()
	var torso := 0
	var rounds := 0
	while rounds < 60:
		for k in 17:
			NetSim.step(shooter, fire_cmd.call(0), seat, TICK, true)
		if smg.current_ammo <= 0:
			smg.finish_reload()
		var shot := NetSim.step(shooter, fire_cmd.call(NetCmd.FIRE_HELD | NetCmd.FIRE_PRESSED), seat, TICK, true)
		if not shot.is_empty():
			rounds += 1
			if shot.get("target") == victim and not shot.get("is_headshot", false):
				torso += 1
	check("15 m through the shared step (online): one round every 0.3 s lands 100 % torso (60 rounds)", torso == rounds, "%d of %d" % [torso, rounds])
	victim.health_component.max_hp = 100.0
	var hits := 0
	var shots := 0
	var held_kills: int = arg("held_kills", HELD_KILLS)
	_seq += int(arg("seq0", 0)) # the round's spread is seeded by the command seq: a probe moves it to sample others
	for run_i in held_kills:
		victim.health_component.reset()
		smg.reset_state()
		for k in 30:
			NetSim.step(shooter, fire_cmd.call(0), seat, TICK, true)
		var guard := 0
		while not victim.health_component.is_dead and guard < 600:
			guard += 1
			var shot := NetSim.step(shooter, fire_cmd.call(NetCmd.FIRE_HELD), seat, TICK, true)
			if not shot.is_empty():
				shots += 1
				hits += 1 if shot.get("target") == victim else 0
	metric("held_fire_15m_hit_share", hits / maxf(1.0, shots))
	between("15 m through the shared step: the trigger held lands 45-65 %% (%d kills)" % held_kills, hits / maxf(1.0, shots), 0.45, 0.65)
	await free_all([shooter, victim, world])

# ---- 8. show sounds -----------------------------------------------------------------------

func section_sounds() -> void:
	await boot(8)
	await freeze_ai()
	AccessSettings.show_sounds = true
	var p := player()
	place(p, LIFT, 0.0)
	await frames(3)
	var cues := main_node.find_child("SoundCues", true, false)
	var foe: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	var feet := foe.get_node_or_null("CharacterModel/Footsteps")
	var ear: Vector3 = cues.listener() if cues else p.global_position
	var put := func(metres: float, deg: float) -> void:
		var forward := -p.global_transform.basis.z
		var right := p.global_transform.basis.x
		foe.global_position = ear + (forward * cos(deg_to_rad(deg)) + right * sin(deg_to_rad(deg))).normalized() * metres
	if cues == null or feet == null:
		check("show sounds: the HUD has its sound cues and the foe its footsteps", false)
		await unboot()
		return
	cues.cues.clear()
	put.call(15.0, -90.0)
	feet.stepped.emit(&"stone", foe.global_position)
	var shown: Array = cues.shown()
	check("show sounds: an enemy step on stone 15 m to the left draws one mark, pointing left (-90 deg +/- 15)",
		shown.size() == 1 and shown[0]["kind"] == &"footstep" and absf(float(shown[0]["angle_deg"]) + 90.0) <= 15.0, str(shown))
	cues.cues.clear()
	put.call(15.0, -90.0)
	feet.stepped.emit(&"sand", foe.global_position)
	check("show sounds: an enemy step on sand 15 m away draws none", cues.shown().is_empty(), str(cues.shown()))
	var voice: AudioStreamPlayer3D = cues._voice_of(foe)
	var ranges := {}
	for surface: StringName in Footsteps.STREAMS:
		ranges[surface] = cues.step_range_m(surface, voice)
		metric("step_range_%s_m" % surface, ranges[surface])
	check("show sounds: the hearing ranges the design names: about 20 m on wood and stone (17-23), about 12 m on sand (10-14)",
		ranges[&"stone"] >= 17.0 and ranges[&"stone"] <= 23.0 and ranges[&"wood"] >= 17.0 and ranges[&"wood"] <= 23.0 and ranges[&"sand"] >= 10.0 and ranges[&"sand"] <= 14.0, str(ranges))
	AccessSettings.show_sounds = false
	await unboot()

# ---- 9. less shake ------------------------------------------------------------------------

func section_shake() -> void:
	await boot(9)
	await freeze_ai()
	var p := player()
	var rig := p.camera_pivot
	AccessSettings.reduced_motion = false
	var traces := {}
	for scale: float in [1.0, 0.5]:
		AccessSettings.set_shake_scale(scale)
		rig.trauma = 1.0
		rig.set("_shake_time", 0.0)
		var trace: Array = []
		for i in 40:
			rig._update_shake(TICK)
			trace.append(Vector2(rig.camera.rotation.length(), rig.camera.h_offset))
		traces[scale] = trace
	var worst := 0.0
	var peak := 0.0
	for i in 40:
		var full: Vector2 = traces[1.0][i]
		var half: Vector2 = traces[0.5][i]
		peak = maxf(peak, full.x)
		if full.x > 0.0001:
			worst = maxf(worst, absf(half.x / full.x - 0.5))
	check("less shake (the shake setting at 50 %%): the camera shake is half at every frame (peak %.2f deg at full)" % rad_to_deg(peak), peak > 0.0 and worst < 0.01, "worst ratio off 0.5 by %.4f" % worst)
	var flinch := p.find_child("HitFlinch", true, false)
	var rolls := {}
	for scale: float in [1.0, 0.5]:
		AccessSettings.set_shake_scale(scale)
		if flinch == null:
			break
		p.health_component.last_hit_position = p.global_position + Vector3(2, 1, 0)
		flinch.call("_on_damage_taken", 18.0, false, null)
		var top := 0.0
		for i in 12:
			flinch.call("_process", TICK)
			top = maxf(top, absf(float(flinch.get("kick_roll_deg"))))
		rolls[scale] = top
	check("less shake: the hit roll is half too", rolls.size() == 2 and rolls[1.0] > 0.0 and absf(rolls[0.5] / rolls[1.0] - 0.5) < 0.01, str(rolls))
	AccessSettings.set_shake_scale(1.0)
	await unboot()

# ---- 10. R3 the shoulder swap -------------------------------------------------------------

func arm_x(p: Player) -> float:
	return p.camera_pivot.spring_arm.position.x

func press(action: StringName) -> void:
	var e := InputEventAction.new()
	e.action = action
	e.pressed = true
	Input.parse_input_event(e)
	await frames(1)
	var up := InputEventAction.new()
	up.action = action
	up.pressed = false
	Input.parse_input_event(up)
	await frames(1)

func section_shoulder() -> void:
	await boot(10)
	await freeze_ai()
	var p := player()
	var stage := Node3D.new()
	root.add_child(stage)
	add_box(stage, LIFT + Vector3(0, -0.5, 0), Vector3(60, 1, 60))
	place(p, LIFT + Vector3(0, 0.05, 0), 0.0)
	await frames(20)
	var right0 := arm_x(p)
	var has_key := InputMap.has_action("shoulder_swap")
	if has_key:
		await press(&"shoulder_swap")
	await frames(20)
	var left := arm_x(p)
	if has_key:
		await press(&"shoulder_swap")
	await frames(20)
	check("R3: the shoulder-swap key (V) puts the arm over the left shoulder, and again over the right (CameraRig.SHOULDER.x)",
		has_key and absf(right0 - CameraRig.SHOULDER.x) < 0.01 and absf(left + CameraRig.SHOULDER.x) < 0.01 and absf(arm_x(p) - CameraRig.SHOULDER.x) < 0.01, "%.2f -> %.2f -> %.2f" % [right0, left, arm_x(p)])
	# by itself: a wall 0.4 m to the right (blocked within 0.5 m), the left open
	var wall := add_box(stage, LIFT + Vector3(0.4 + 0.5, 1.5, 0), Vector3(1.0, 3.0, 6.0))
	await frames(20)
	var auto_left := arm_x(p)
	wall.queue_free()
	await frames(5)
	check("R3: blocked on the right within 0.5 m and open on the left, the arm swaps by itself", auto_left < -CameraRig.SHOULDER.x + 0.05, "arm at %.2f m" % auto_left)
	if p.camera_pivot.get("shoulder_side") != null:
		p.camera_pivot.set("shoulder_side", 1.0)
	await frames(20)
	var w1 := add_box(stage, LIFT + Vector3(0.4 + 0.5, 1.5, 0), Vector3(1.0, 3.0, 6.0))
	var w2 := add_box(stage, LIFT + Vector3(-0.4 - 0.5, 1.5, 0), Vector3(1.0, 3.0, 6.0))
	await frames(20)
	check("R3: in a narrow alley (walls 0.4 m both sides) it stays on its side, squeezed in", arm_x(p) >= 0.0 and arm_x(p) < 0.2, "arm at %.2f m" % arm_x(p))
	w1.queue_free()
	w2.queue_free()
	await frames(5)
	await free_all([stage])
	await mirrored_corners(p)
	await unboot()

# The peek needed to hit past a corner: right-hand corner with the arm on the right, the mirrored left-hand corner
# with the arm on the left. Measured with the player's own shot (attempt_shoot) on a dummy past the corner.
func mirrored_corners(p: Player) -> void:
	var results := {}
	for side: float in [1.0, -1.0]:
		var stage := Node3D.new()
		root.add_child(stage)
		var base := LIFT + Vector3(0, 0, 200)
		add_box(stage, base + Vector3(0, -0.5, 0), Vector3(60, 1, 60))
		# the cover: a wall north of the player whose edge is at x = 0; it covers -x for side = 1 (+x for -1)
		add_box(stage, base + Vector3(-side * 3.0, 1.5, -1.5), Vector3(6.0, 3.0, 1.0))
		var dummy := lone_character(BaseCharacter.Team.RED, base + Vector3(side * 2.0, 0, -15.0))
		dummy.health_component.max_hp = 100000.0
		dummy.health_component.reset()
		dummy.add_to_group("moves_dummy")
		place(p, base + Vector3(-side * 1.2, 0.05, 0.0), 0.0)
		await frames(20)
		if side < 0.0 and p.camera_pivot.has_method("swap_shoulder") and float(p.camera_pivot.get("shoulder_side")) > 0.0:
			p.camera_pivot.call("swap_shoulder") # the player presses the key at a left-hand corner
		await frames(20)
		var step_found := INF
		var exposure := 0.0
		for i in 250:
			var x := -side * 1.2 + side * i * 0.01
			place(p, base + Vector3(x, 0.05, 0.0), 0.0)
			# aim the crosshair at the dummy's chest (yaw of the body, pitch of the rig)
			for it in 3:
				await frames(1)
				var cam: Vector3 = p.camera.global_position
				var to := body_point(dummy) - cam
				var fwd := -p.camera.global_transform.basis.z
				var err := atan2(-to.x, -to.z) - atan2(-fwd.x, -fwd.z)
				p.rotate_y(wrapf(err, -PI, PI))
				p.camera_pivot.rotation.x = atan2(to.y, Vector2(to.x, to.z).length())
			await frames(1)
			var w := p.current_weapon
			w.reset_state()
			var hp0 := dummy.health_component.current_hp
			p.attempt_shoot()
			if dummy.health_component.current_hp < hp0:
				step_found = side * (x - (-side * 1.2)) # metres stepped out from cover
				exposure = torso_exposure(p, dummy)
				break
		results[side] = [step_found, exposure]
		await free_all([stage, dummy])
	var r: Array = results[1.0]
	var l: Array = results[-1.0]
	metric("corner_step_right_m", r[0])
	metric("corner_step_left_m", l[0])
	metric("corner_exposure_right", r[1])
	metric("corner_exposure_left", l[1])
	var step_ok: bool = r[0] < INF and l[0] < INF and absf(l[0] - r[0]) <= 0.1 * maxf(l[0], r[0])
	check("R3: mirrored corners: the step out of cover needed to hit, left vs right, within 10 %", step_ok, "right %.2f m, left %.2f m" % [r[0], l[0]])
	check("R3: mirrored corners: the share of the body the enemy sees at that moment, within 10 points", absf(l[1] - r[1]) <= 0.10, "right %.2f, left %.2f" % [r[1], l[1]])
	if p.camera_pivot.get("shoulder_side") != null:
		p.camera_pivot.set("shoulder_side", 1.0)

# Share of 7 x 9 points on the torso box and 9 on the head that the dummy's head sees past the cover
func torso_exposure(p: Player, dummy: BaseCharacter) -> float:
	var eye := head_point(dummy)
	var space := p.get_world_3d().direct_space_state
	var pts: Array = []
	var torso := p.get_node("HitBoxes/TorsoHitBox") as Node3D
	var size: Vector3 = ((torso.get_node("CollisionShape3D") as CollisionShape3D).shape as BoxShape3D).size
	for i in 7:
		for j in 9:
			pts.append(torso.global_transform * Vector3((i / 6.0 - 0.5) * size.x, (j / 8.0 - 0.5) * size.y, 0.0))
	var head := head_point(p)
	for i in 3:
		for j in 3:
			pts.append(head + Vector3((i - 1) * 0.12, (j - 1) * 0.12, 0.0))
	var seen := 0
	for pt: Vector3 in pts:
		if space.intersect_ray(PhysicsRayQueryParameters3D.create(eye, pt, 1)).is_empty():
			seen += 1
	return seen / float(pts.size())

# ---- 11. touch + assist against a mouse ---------------------------------------------------

## A human aiming model. Numbers are ESTIMATES (GAME_DESIGN 7.5 and section 22: no source measures thumbs against a
## mouse in this game); they are frozen here so that the band gates assist changes, not model changes.
## The mouse side is calibrated to the design duel band (feature touch, 2026-11-23): against itself at 15 m its median
## TTK sits in 1.8-2.4 s (GAME_DESIGN 7.1, the frozen reference bot's band). Gain 10 and delay 0.10 s gave 5.8 s:
## the touch share was measured against a mouse that could not win a duel. Gain 22, delay 0.08 s: 2.13 s (200 duels).
## The trigger fix (both models fire on what the eye saw, c6725fd) took that to 2.85 s; delay 0.07 s: 2.20 s
## (the suite's 60 seeds; 2.15 s on 100 other seeds). The trigger window stays 1.5 half-widths for both.
class Aimer extends RefCounted:
	var reaction_s: float
	var delay_s: float # how old the seen target is
	var predict: float # share of the eye's delay the brain extrapolates the target's motion over
	var gain: float # per second: how hard the error is closed
	var lead: float # share of the target's own motion the hand follows
	var max_deg_s: float # fastest turn the device allows
	var motor_noise: float # share of each turn that goes astray
	var tremor_deg: float # jitter a tick, at rest
	var touch: bool
	func _init(t: bool) -> void:
		touch = t
		if t: # a thumb on glass: later, slower, a fixed top speed, twice the scatter
			reaction_s = 0.27
			delay_s = 0.12
			predict = 0.7
			gain = 6.0
			lead = 0.6
			max_deg_s = 300.0
			motor_noise = 0.2
			tremor_deg = 0.1
		else:
			reaction_s = 0.22
			delay_s = 0.07
			predict = 0.9
			gain = 22.0
			lead = 0.8
			max_deg_s = 900.0
			motor_noise = 0.1
			tremor_deg = 0.04

# The bearing (yaw, pitch) of a point from the camera, and of the camera's own forward
static func bearing(from: Vector3, to: Vector3) -> Vector2:
	var d := to - from
	return Vector2(atan2(-d.x, -d.z), atan2(d.y, Vector2(d.x, d.z).length()))

func section_duels() -> void:
	var stage := Node3D.new()
	root.add_child(stage)
	add_box(stage, LIFT + Vector3(0, -0.5, 0), Vector3(200, 1, 200))
	var scene := load("res://scenes/characters/player.tscn") as PackedScene
	var a := scene.instantiate() as Player # touch, with the real assist
	var b := scene.instantiate() as Player # mouse
	a.team = BaseCharacter.Team.BLUE
	b.team = BaseCharacter.Team.RED
	for u in [a, b]:
		u.add_to_group("characters")
		stage.add_child(u)
		u.set_physics_process(false)
		u.camera_pivot.is_aiming = true
	await frames(30)
	for u in [a, b]:
		u.camera_pivot.aim_blend = 1.0
		u.camera.fov = u.camera_pivot.ads_fov
		for w in u.weapons: # hundreds of duels and no frames to clear their effects: the effects change no outcome
			if w.has_node("FX"):
				(w.get_node("FX") as WeaponFX).enabled = false
	await frames(10)
	# The mouse model against itself first: the touch share means nothing against a mouse that cannot win a duel in
	# the design's time. Same clock as the balance suite's duel TTK (from the killer's first round to the kill); a
	# draw counts as no kill (INF), so a sim that stalls cannot pull the median into the band.
	var mm_ttk: Array = []
	for i in arg("mouse_duels", MOUSE_DUELS):
		var res := duel(a, b, 15.0, 50000 + i, false, true)
		mm_ttk.append(res[2] if res[0] != 0.5 else INF)
	mm_ttk.sort()
	metric("duel_median_s_mouse_vs_mouse_15m", minf(99.0, percentile(mm_ttk, 0.5)))
	between("duel sim: the mouse model against itself has a median TTK at 15 m inside 1.8-2.4 s (the design duel band, %d duels, from the killer's first round)" % mm_ttk.size(), percentile(mm_ttk, 0.5), 1.8, 2.4, " s")
	var results := {}
	var draws := 0
	var played := 0
	for assist in [true, false]:
		for dist in [10.0, 15.0]:
			var wins := 0.0
			var n: int = arg("duels", DUELS_A_DISTANCE) if assist else maxi(1, arg("duels", DUELS_A_DISTANCE) / 3)
			var ttk: Array = []
			for i in n:
				var res := duel(a, b, dist, int(dist) * 1000 + i, assist)
				if arg("duel_debug", 0) == 1:
					print("DUEL %s %d m #%d: %s" % ["assist" if assist else "bare", int(dist), i, str(res)])
				wins += res[0]
				played += 1
				draws += 1 if res[0] == 0.5 else 0
				if res[1] > 0.0:
					ttk.append(res[1])
			ttk.sort()
			results["%s_%d" % ["assist" if assist else "bare", int(dist)]] = wins / n
			metric("duel_touch_share_%s_%dm" % ["assist" if assist else "bare", int(dist)], wins / n)
			metric("duel_median_s_%s_%dm" % ["assist" if assist else "bare", int(dist)], percentile(ttk, 0.5) if ttk.size() else 0.0)
	check("duels: at least 95 %% end in a kill within 8 s (a draw counts half, so a broken sim must not pass)", played > 0 and draws <= 0.05 * played, "%d draws of %d" % [draws, played])
	# D21: public rooms pool touch apart from pointer; this measures mixed private rooms. Report-only (share, band, n).
	for dist in [10, 15]:
		var share: float = results["assist_%d" % dist]
		print("INFO  touch + the real assist against the mouse model, %d m (D21: mixed private rooms, not gated): touch wins %.3f of %d mirrored duels, band 35-50 %% (%s)"
			% [dist, share, arg("duels", DUELS_A_DISTANCE), "inside" if share >= 0.35 and share <= 0.50 else "outside"])
	print("INFO  and the assist is what lifts it, against the mouse model (D21: not gated): %s" % str(results))
	# D21: a touch room. The touch model with the real assist against a real bot (its own brain: senses, reaction,
	# bursts, aim error and its own moves: the tier's combat speed, strafe rhythm and range). The touch
	# player keeps the strafe above at the bot's own combat speed; the start is mirrored (distance, look-off angle). The bot's retreat is off (its
	# bandage is on cooldown), so both fight to the death like the models above. Its Blazing Barrel is off too: the
	# touch model never lights one, and the check measures aim and assist, not kits. Every tier is measured; the room's
	# is gated. On the mirrored strafe (the bot run at 6.5 m/s, faster than any tier's 0.6 x) touch won 0 of 600.
	b.global_position = LIFT + Vector3(0, 0, 500) # the mouse unit leaves the stage
	var bot := (load("res://scenes/characters/bot.tscn") as PackedScene).instantiate() as BaseCharacter
	bot.team = BaseCharacter.Team.RED
	bot.add_to_group("characters")
	stage.add_child(bot)
	bot.set_physics_process(false)
	brain_of(bot).set_physics_process(false)
	for w in bot.weapons:
		if w.has_node("FX"):
			(w.get_node("FX") as WeaponFX).enabled = false
	await frames(2)
	var vs_bot := {}
	var n_bot: int = arg("bot_duels", BOT_DUELS)
	for tier: String in GameSettings.DIFFICULTY_PATHS:
		if str(arg("tiers", "")) != "" and not tier in str(arg("tiers", "")).split(","):
			continue
		brain_of(bot).difficulty = _probe_sheet(load(GameSettings.DIFFICULTY_PATHS[tier]) as BotDifficulty)
		for dist in [10.0, 15.0]:
			var wins := 0.0
			var bot_draws := 0
			var chunks: Array[float] = [] # `-- bot_chunk=N`: the share of each N duels in a row (the gate's reshuffle spread)
			var chunk_wins := 0.0
			for i in n_bot:
				var res := duel(a, bot, dist, arg("bot_seed", 60000) + int(dist) * 1000 + i, true) # `-- bot_seed=` for fresh seeds
				wins += res[0]
				bot_draws += 1 if res[0] == 0.5 else 0
				chunk_wins += res[0]
				if arg("bot_chunk", 0) > 0 and (i + 1) % arg("bot_chunk", 0) == 0:
					chunks.append(snappedf(chunk_wins / arg("bot_chunk", 0), 0.001))
					chunk_wins = 0.0
			if not chunks.is_empty():
				print("INFO  chunks %s %d m, %d a chunk: %s, outside 35-50 %%: %d of %d" % [tier, int(dist), arg("bot_chunk", 0), str(chunks),
					chunks.filter(func(s: float) -> bool: return s < 0.35 or s > 0.50).size(), chunks.size()])
			var key := "%s_%d" % [tier, int(dist)]
			vs_bot[key] = wins / n_bot
			metric("duel_touch_share_vs_bot_%s_%dm" % [tier, int(dist)], wins / n_bot)
			print("INFO  touch + the real assist against a real %s bot, %d m: touch wins %.3f of %d mirrored duels (%d draws), band 35-50 %%"
				% [tier, int(dist), wins / n_bot, n_bot, bot_draws])
	check("D21: the touch rooms' tier is a tier of the game (GameSettings.DIFFICULTY_PATHS)", GameSettings.DIFFICULTY_PATHS.has(TOUCH_ROOM_TIER), TOUCH_ROOM_TIER)
	if vs_bot.has("%s_10" % TOUCH_ROOM_TIER):
		for dist in [10, 15]:
			between("D21 touch room: touch + the real assist against a real %s bot, %d m, %d mirrored duels: touch wins 35-50 %%" % [TOUCH_ROOM_TIER, dist, n_bot],
				vs_bot["%s_%d" % [TOUCH_ROOM_TIER, dist]], 0.35, 0.50)
	await free_all([stage])

## A probe of the tier tuning (feature touch, 2026-11-23): `-- sheet=aim_error_radius:0.28/burst_pause:0.25` runs the
## measured tiers on a copy of their sheet with these fields changed (a Vector2 or Vector2i field takes "x|y").
## Without the arg it returns the sheet unchanged.
func _probe_sheet(sheet: BotDifficulty) -> BotDifficulty:
	if str(arg("sheet", "")) == "":
		return sheet
	var copy := sheet.duplicate() as BotDifficulty
	for pair: String in str(arg("sheet", "")).split("/"):
		var kv := pair.split(":")
		var old: Variant = copy.get(kv[0])
		var xy := kv[1].split("|")
		if old is Vector2i:
			copy.set(kv[0], Vector2i(xy[0].to_int(), xy[1].to_int()))
		elif old is Vector2:
			copy.set(kv[0], Vector2(xy[0].to_float(), xy[1].to_float()))
		else:
			copy.set(kv[0], kv[1].to_float())
	print("INFO  probe sheet %s: %s" % [copy.display_name, str(arg("sheet", ""))])
	return copy

## One mirrored duel. Returns [touch's score (1 win, 0 loss, 0.5 draw), seconds to the kill (0 on a draw), seconds from
## the killer's first round to the kill (0 on a draw)]. `mouse_both`: A plays the mouse model too (no touch, no assist).
## B is a Player run by the mouse model, or a bot run by its own brain (D21).
func duel(a: Player, b: BaseCharacter, dist: float, duel_seed: int, assist: bool, mouse_both: bool = false) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = duel_seed
	var brain := brain_of(b)
	if brain:
		seed(duel_seed) # the brain draws from the global generator
		for u: BaseCharacter in [a, b]:
			u.reset_for_respawn() # a fresh life: Blazing Barrel ready, no burn left over
			LifeRules.of(u).end_guard(&"time") # but no spawn protection: it would shield whoever has not fired yet
		brain.reset()
		b.bandage_cooldown_timer = 1.0e6 # no retreat to bandage: a duel to the death
		if arg("bot_blazing", 0) == 0: # `-- bot_blazing=1` gives it back (a probe of step 1, feature touch 2026-11-23)
			b.blazing_cooldown_timer = 1.0e6 # no big moment: the touch model never lights one, and this measures aim, not kits
		b.velocity = Vector3.ZERO
	var models := {a: Aimer.new(not mouse_both), b: Aimer.new(false)}
	var first := {a: -1.0, b: -1.0} # when each fired its first round
	var foes := {a: b, b: a}
	var base := LIFT + Vector3(0, 0.05, 0)
	# the starting view: each looks off the other by the same angle, to its own right (yaw) and up or down (pitch)
	var off_yaw := deg_to_rad(rng.randf_range(4.0, 20.0))
	var off_pitch := deg_to_rad(rng.randf_range(-3.0, 3.0))
	a.global_position = base + Vector3(0, 0, dist / 2.0)
	b.global_position = base + Vector3(0, 0, -dist / 2.0)
	a.rotation = Vector3(0, -off_yaw, 0)
	b.rotation = Vector3(0, PI - off_yaw, 0)
	for u: BaseCharacter in [a, b]:
		if u is Player:
			(u as Player).camera_pivot.rotation.x = off_pitch
		u.health_component.reset()
		for w in u.weapons:
			w.reset_state()
		var spread := RandomNumberGenerator.new()
		spread.seed = duel_seed * 2 + (1 if u == a else 0)
		u.current_weapon.spread_rng = spread
		var foe: BaseCharacter = foes[u]
		u.current_weapon.ray_resolver = func(query: PhysicsRayQueryParameters3D, _attacker: Node) -> Dictionary:
			var dir := (query.to - query.from).normalized()
			var hit := NetLagComp.ray_unit(foe, foe.global_position, foe.rotation.y, query.from, dir, query.from.distance_to(query.to))
			return {} if hit.is_empty() else {"position": hit.position, "normal": hit.normal, "collider": hit.collider}
	a.touch.active = not mouse_both
	a.aim_assist.enabled = assist and not mouse_both
	a.aim_assist.target = null
	var seen := {a: [], b: []} # bearing history of each one's foe chest, newest last
	var seen_view := {a: [], b: []} # the crosshair's own bearing on the same ticks: the eye sees both in one frame
	var reaction := {a: models[a].reaction_s + rng.randf_range(-0.03, 0.03), b: models[b].reaction_s + rng.randf_range(-0.03, 0.03)}
	var pulled := false
	# a mirrored strafe: each runs to its own right and left on the same seeded rhythm. Against a bot (D21) the touch
	# player strafes at the bot's own combat speed (the tier's combat_speed_scale x run speed): equal footing. The bot's
	# aim ignores its target's motion, so a 6.5 m/s strafe against its 3.9 m/s only shook the touch player's own aim
	var strafe_speed := BaseCharacter.RUN_SPEED * (brain.difficulty.combat_speed_scale if brain and arg("touch_run", 0) == 0 else 1.0)
	var strafe_dir := 1.0 if rng.randf() < 0.5 else -1.0
	var strafe_left := rng.randf_range(0.3, 0.9)
	var lateral := 0.0
	var t := 0.0
	for tick in 480:
		t += TICK
		strafe_left -= TICK
		if strafe_left <= 0.0 or absf(lateral) > 3.0:
			strafe_dir = -signf(lateral) if absf(lateral) > 3.0 else -strafe_dir
			strafe_left = rng.randf_range(0.3, 0.9)
		lateral += strafe_dir * strafe_speed * TICK
		a.global_position = base + Vector3(-lateral, 0, dist / 2.0) # A faces -Z: its right is +X... mirrored: B runs the other way
		if not brain: # a bot moves itself
			b.global_position = base + Vector3(lateral, 0, -dist / 2.0)
		var order: Array = [a, b] if tick % 2 == 0 else [b, a]
		for unit: BaseCharacter in order:
			if unit.health_component.is_dead or (foes[unit] as BaseCharacter).health_component.is_dead:
				continue
			if brain and unit == b: # the bot's own tick, as in a match: senses, timers, moves, weapon, fire
				brain._physics_process(TICK)
				if first[b] < 0.0 and b.current_weapon.current_ammo < b.current_weapon.stats.magazine_size:
					first[b] = t
				continue
			var u := unit as Player
			if brain:
				u.process_abilities_and_buffs(TICK) # the burn a bot's Blazing Barrel leaves ticks on the player
			var model: Aimer = models[u]
			var foe: BaseCharacter = foes[u]
			var cam := u.camera.global_position
			var chest := foe.global_position + Vector3(0, foe.aim_height, 0)
			var hist: Array = seen[u]
			hist.append(bearing(cam, chest))
			var lag := roundi(model.delay_s / TICK)
			var fwd := -u.camera.global_transform.basis.z
			var view := Vector2(atan2(-fwd.x, -fwd.z), asin(clampf(fwd.y, -1.0, 1.0)))
			var views: Array = seen_view[u]
			views.append(view)
			var trigger := false
			if t >= reaction[u] and hist.size() > lag + 6:
				var then: Vector2 = hist[hist.size() - 1 - lag]
				var before: Vector2 = hist[hist.size() - 7 - lag]
				var rate := Vector2(wrapf(then.x - before.x, -PI, PI), then.y - before.y) / (6.0 * TICK)
				var aim := then + rate * model.delay_s * model.predict # where the brain puts the target now
				var err := Vector2(wrapf(aim.x - view.x, -PI, PI), aim.y - view.y)
				var turn := (err * model.gain + rate * model.lead) * TICK
				var cap := deg_to_rad(model.max_deg_s) * TICK
				if turn.length() > cap:
					turn = turn.normalized() * cap
				turn += turn * rng.randfn(0.0, model.motor_noise) + Vector2(rng.randfn(0.0, 1.0), rng.randfn(0.0, 1.0)) * deg_to_rad(model.tremor_deg)
				if model.touch:
					var scale := u.camera_pivot.look_scale()
					u.look_from_touch(turn.x / scale, turn.y / scale)
					if not pulled:
						pulled = true
						u.aim_assist.on_aim_pressed(u) # the aim button goes down as the thumb starts to work
				else:
					u.look(turn.x, turn.y)
				var half_width := atan2(0.3, chest.distance_to(cam))
				# the finger fires on what the eye saw: the crosshair and the chest from the same old frame (no prediction;
				# steering above uses the predicted aim, as the hand knows its own motion)
				var then_view: Vector2 = views[views.size() - 1 - lag]
				var seen_err := Vector2(wrapf(then.x - then_view.x, -PI, PI), then.y - then_view.y)
				trigger = seen_err.length() < half_width * 1.5 # near enough to spend rounds on
			if model.touch:
				u.aim_assist.update(u, TICK, true) # the move stick is deflected all duel: adhesion may act
				# auto-fire on touch (default on, GAME_DESIGN 7.5): the thumb leaves the trigger to it. It decides on the view
				# the round leaves along, as in Player (`-- auto_fire=0` off, 2 both the finger and auto-fire)
				var auto_mode: int = arg("auto_fire", 1) if AF else 0
				if auto_mode > 0:
					var auto: bool = AF.held(u)
					trigger = auto if auto_mode == 1 else (trigger or auto)
			u.current_weapon.process_weapon(TICK, trigger)
			if trigger and u.current_weapon.can_fire():
				if first[u] < 0.0:
					first[u] = t
				u.attempt_shoot()
		if a.health_component.is_dead or b.health_component.is_dead:
			break
	if arg("duel_debug", 0) == 1:
		print("  hp touch %.0f mouse %.0f, rounds touch %d mouse %d" % [a.health_component.current_hp, b.health_component.current_hp, 30 - a.current_weapon.current_ammo, 30 - b.current_weapon.current_ammo])
	var score := 0.5
	if b.health_component.is_dead and not a.health_component.is_dead:
		score = 1.0
	elif a.health_component.is_dead and not b.health_component.is_dead:
		score = 0.0
	var killer: BaseCharacter = a if score == 1.0 else b
	return [score, t if score != 0.5 else 0.0, t - float(first[killer]) if score != 0.5 else 0.0]
