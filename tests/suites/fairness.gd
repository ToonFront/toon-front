extends "res://tests/lib/test_case.gd"
# R1 (GAME_DESIGN 7.2, research/2026-11-22/combat_feel.md 4.3): the bullet starts at the gun. The camera may see round a
# corner; the round may not. Staged on the Cove's open lane (MapDef.test_spots) with a wall slab spawned by the test:
#   - the player: the slab's edge stands between its gun and an enemy its crosshair is on: the shot hits the slab
#   - a bot: its eye sees the enemy (BotBrain.has_line_of_sight), its gun does not: the shot hits the slab
#   - online: the same player shot run through NetSim.step (the client's prediction and the server run that step)
#   - the crosshair stays honest: in the open a round lands where the crosshair points (enemies at 3, 12 and 40 m, a
#     wall at 10 m)
# Spread is set to 0 here: these checks are about where a round starts and ends, not about the cone.

const LANE_Z: float = -27.0 # the Cove's open lane runs x -31..39, z -29..-22.5
const SLAB_DEPTH: float = 0.5
const SLAB_NEAR: float = 1.0 # the slab starts this far in front of the shooter's body

var _last_shot: Array = [] # [to, surface] of the last round the watched weapon resolved

func run() -> void:
	timeout_sec = 200.0
	base_bodies() # D20: this suite measures the base body (100 HP, 6.5 m/s, the SMG)
	await boot(11)
	await freeze_ai()
	for c: BaseCharacter in characters():
		for w in c.weapons:
			w.stats.base_spread_deg = 0.0
			w.stats.max_spread_deg = 0.0
	await _player_at_a_corner()
	await _left_shoulder_online()
	await _bot_at_a_corner()
	await _crosshair_stays_honest()
	await unboot()

# ---- staging ----------------------------------------------------------------------------------

func _ground(x: float, z: float) -> float:
	var r := root.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(x, 40.0, z), Vector3(x, -10.0, z), 1))
	return (r.position as Vector3).y if not r.is_empty() else 0.0

func _on_ground(p: Vector3) -> Vector3:
	return Vector3(p.x, _ground(p.x, p.z), p.z)

## A wall the test owns: a box on the Environment layer. `centre` is its middle; `size` is (across, up, along) in the
## frame of a shooter facing `yaw`.
func _slab(centre: Vector3, size: Vector3, yaw: float) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	main_node.add_child(body)
	body.global_transform = Transform3D(Basis(Vector3.UP, yaw), centre)
	return body

func _blocked(from: Vector3, to: Vector3) -> bool:
	return not root.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, 1)).is_empty()

## Where a unit's gun sits on its weapon line, beside the body's centre (the rules' mount, as the skin set it)
func _gun_of(c: BaseCharacter) -> Vector3:
	var mount := c.weapon_holder.position
	return c.global_transform * Vector3(mount.x, mount.y, 0.0)

func _watch(w: WeaponBase) -> void:
	if not w.shot_resolved.is_connected(_on_shot):
		w.shot_resolved.connect(_on_shot)

func _on_shot(_from: Vector3, to: Vector3, _normal: Vector3, surface: WeaponBase.Surface, _is_blazing: bool) -> void:
	_last_shot = [to, surface]

## Where `point` lies in the frame of a shooter at `at` facing `yaw`: (across to the right, up, ahead)
func _local(at: Vector3, yaw: float, point: Vector3) -> Vector3:
	var b := Basis(Vector3.UP, yaw)
	var d := point - at
	return Vector3(d.dot(b.x), d.y, d.dot(-b.z))

func _hp(c: BaseCharacter) -> float:
	return c.health_component.current_hp

# ---- the player ---------------------------------------------------------------------------------

func _player_at_a_corner() -> void:
	var p := player()
	var foe: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	var yaw := -PI / 2.0 # facing east; the right shoulder is to the south (+z)
	var b := Basis(Vector3.UP, yaw)
	var at := _on_ground(Vector3(-22.0, 0.0, LANE_Z))
	place(p, at, rad_to_deg(yaw))
	place(foe, _on_ground(at - b.z * 12.0 + b.x * CameraRig.SHOULDER.x), rad_to_deg(yaw) + 180.0)
	# the slab covers the left of the line ahead and ends 0.45 m right of the body's centre: the camera, over the right
	# shoulder (0.65 m), looks past its edge; the gun (at most 0.35 m right) is behind it
	var edge := 0.45
	var slab := _slab(at + Vector3.UP * 1.5 - b.z * (SLAB_NEAR + SLAB_DEPTH * 0.5) + b.x * (edge - 2.5) * 0.5, Vector3(2.5 + edge, 3.0, SLAB_DEPTH), yaw)
	await frames(3)
	await aim_at(p, body_point(foe))
	await sim_seconds(0.5)
	await aim_at(p, body_point(foe))
	var ray := p.camera_pivot.aim_ray(p.global_position + Vector3(0.0, p.aim_height, 0.0))
	var to_foe := body_point(foe) - ray[0]
	var miss := (to_foe - ray[1] * to_foe.dot(ray[1])).length()
	var staged := check("staging: the player's crosshair is on the enemy, the camera's line to it is clear, the gun's line is blocked",
		miss < 0.15 and not _blocked(ray[0], body_point(foe)) and _blocked(_gun_of(p), body_point(foe)),
		"crosshair passes %.2f m from the torso; camera line %s; gun line %s" % [miss, "blocked" if _blocked(ray[0], body_point(foe)) else "clear",
			"blocked" if _blocked(_gun_of(p), body_point(foe)) else "clear"])
	if staged:
		_watch(p.current_weapon)
		p.current_weapon.reset_state()
		var hp := _hp(foe)
		_last_shot = []
		p.attempt_shoot()
		var landed: Vector3 = _last_shot[0] if not _last_shot.is_empty() else Vector3.INF
		var where := _local(at, yaw, landed)
		metric("corner_player_enemy_damage", hp - _hp(foe))
		check("R1 player: behind a wall edge, the camera sees the enemy and the gun does not: the shot hits the wall",
			not _last_shot.is_empty() and _last_shot[1] == WeaponBase.Surface.WORLD and _hp(foe) == hp and where.z < SLAB_NEAR + SLAB_DEPTH + 0.05,
			"surface %s, enemy lost %.0f HP, the round ended %.2f m ahead" % [str(_last_shot[1]) if not _last_shot.is_empty() else "-", hp - _hp(foe), where.z])
		# online: the same shot as the client sends it (NetClient._read_input) through the step both ends run
		await sim_seconds(0.6)
		await aim_at(p, body_point(foe))
		p.current_weapon.reset_state()
		hp = _hp(foe)
		var shot := NetSim.step(p, _client_cmd(p), NetSim.Seat.new(), TICK, false)
		where = _local(at, yaw, shot.get("position", Vector3.INF))
		check("R1 online: the same shot through NetSim.step (prediction and server) hits the wall too",
			not shot.is_empty() and shot.get("target") == null and _hp(foe) == hp and where.z < SLAB_NEAR + SLAB_DEPTH + 0.05,
			"target %s, enemy lost %.0f HP, the round ended %.2f m ahead" % [str(shot.get("target")), hp - _hp(foe), where.z])
	slab.queue_free()
	foe.health_component.reset()
	await frames(3)

## The firing command NetClient._read_input sends for the player's view now (R3: its shoulder bit included)
func _client_cmd(p: Player) -> NetCmd:
	var ray := p.camera_pivot.aim_ray(p.global_position + Vector3(0.0, p.aim_height, 0.0))
	var cmd := NetCmd.new()
	cmd.seq = 1
	cmd.buttons = NetCmd.FIRE_HELD | NetCmd.FIRE_PRESSED
	cmd.yaw = p.rotation.y
	cmd.pitch = p.camera_pivot.rotation.x
	cmd.left_shoulder = p.camera_pivot.shoulder_side < 0.0
	var d: Vector3 = ray[1]
	cmd.aim_yaw = atan2(-d.x, -d.z)
	cmd.aim_pitch = asin(clampf(d.y, -1.0, 1.0))
	cmd.origin_offset = ray[0] - p.global_position
	return cmd.quantise()

# R3 online: the view over the left shoulder, the mirrored corner (the slab covers the right of the line). The command's
# left-shoulder bit moves ray 2 to the left side on both ends (NetSim.step): with the slab's edge 0.45 m left of the
# centre the left gun is behind it (R1 holds on the left too); with the edge 0.1 m left the left gun is clear and the
# right gun is not, so the bit decides the shot. Either gun point stays inside the body's capsule (ShotLine.GUN_REACH).
func _left_shoulder_online() -> void:
	var p := player()
	var foe: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	var yaw := -PI / 2.0
	var b := Basis(Vector3.UP, yaw)
	var at := _on_ground(Vector3(-22.0, 0.0, LANE_Z))
	place(p, at, rad_to_deg(yaw))
	place(foe, _on_ground(at - b.z * 12.0 - b.x * CameraRig.SHOULDER.x), rad_to_deg(yaw) + 180.0)
	p.camera_pivot.shoulder_side = -1.0
	var ends := {}
	for edge: float in [-0.45, -0.1]:
		var slab := _slab(at + Vector3.UP * 1.5 - b.z * (SLAB_NEAR + SLAB_DEPTH * 0.5) + b.x * (edge + 2.5) * 0.5, Vector3(2.5 - edge, 3.0, SLAB_DEPTH), yaw)
		await sim_seconds(0.6) # the arm slides over to the left (and the cooldown runs out)
		await aim_at(p, body_point(foe))
		var cmd := _client_cmd(p)
		for left: bool in [true, false]:
			cmd.left_shoulder = left
			p.current_weapon.reset_state()
			var hp := _hp(foe)
			var shot := NetSim.step(p, cmd, NetSim.Seat.new(), TICK, false)
			var gun := _local(at, yaw, ShotLine.gun_point(p))
			ends["%.2f %s" % [edge, "left" if left else "right"]] = [shot.get("target") == foe and _hp(foe) < hp, gun.x]
			foe.health_component.reset()
		slab.queue_free()
		await frames(3)
	var row := func(k: String) -> String: return "%s: %s at x %.2f" % [k, "enemy" if ends[k][0] else "wall", ends[k][1]]
	var said := ", ".join(ends.keys().map(row))
	check("R3 online: over the left shoulder behind the mirrored wall edge (0.45 m), the camera sees the enemy and the left gun does not: the shot hits the wall",
		not ends["-0.45 left"][0] and ends["-0.45 left"][1] < 0.0, said)
	check("R3 online: the left-shoulder bit moves ray 2 to the left (edge 0.1 m left of centre: left gun hits the enemy, the right gun the wall)",
		ends["-0.10 left"][0] and not ends["-0.10 right"][0], said)
	check("R3 online: the left gun point is the mirror of the right one, inside the capsule (|x| <= %.1f m)" % ShotLine.GUN_REACH,
		absf(ends["-0.10 left"][1] + ends["-0.10 right"][1]) < 0.002 and absf(ends["-0.10 left"][1]) <= ShotLine.GUN_REACH + 0.002, said)
	p.camera_pivot.shoulder_side = 1.0
	p.gun_side = 1.0
	await sim_seconds(0.6)

# ---- a bot --------------------------------------------------------------------------------------

func _bot_at_a_corner() -> void:
	var bot: BaseCharacter = team_units(BaseCharacter.Team.BLUE).filter(func(c: BaseCharacter) -> bool: return not c is Player)[0]
	var foe: BaseCharacter = team_units(BaseCharacter.Team.RED)[1]
	var yaw := -PI / 2.0
	var b := Basis(Vector3.UP, yaw)
	var at := _on_ground(Vector3(8.0, 0.0, LANE_Z))
	place(bot, at, rad_to_deg(yaw))
	place(foe, _on_ground(at - b.z * 12.0), rad_to_deg(yaw) + 180.0)
	# the slab covers the right of the line ahead from 0.1 m right of the body's centre: the bot's eye (on the centre
	# line) sees past its edge, its gun (right hand, 0.2-0.35 m out) does not
	var edge := 0.1
	var slab := _slab(at + Vector3.UP * 1.5 - b.z * (SLAB_NEAR + SLAB_DEPTH * 0.5) + b.x * (edge + 2.0) * 0.5, Vector3(2.0 - edge, 3.0, SLAB_DEPTH), yaw)
	await frames(3)
	var brain := brain_of(bot)
	var staged := check("staging: the bot sees the enemy (its own line-of-sight test) and its gun's line is blocked",
		brain.has_line_of_sight(foe) and _blocked(_gun_of(bot), body_point(foe)))
	if staged:
		_watch(bot.current_weapon)
		bot.current_weapon.reset_state()
		var hp := _hp(foe)
		# the bot's own verb, from where BotBrain.execute_combat fires, at the torso with no aim error
		var from := bot.global_position + Vector3(0.0, BotBrain.MUZZLE_HEIGHT, 0.0)
		var shot := bot.fire_weapon(from, (body_point(foe) - from).normalized())
		var where := _local(at, yaw, shot.get("position", Vector3.INF))
		metric("corner_bot_enemy_damage", hp - _hp(foe))
		check("R1 bot: behind a wall edge, its eye sees the enemy and its gun does not: the shot hits the wall",
			shot.get("target") == null and shot.get("hit", false) and _hp(foe) == hp and where.z < SLAB_NEAR + SLAB_DEPTH + 0.05,
			"target %s, enemy lost %.0f HP, the round ended %.2f m ahead" % [str(shot.get("target")), hp - _hp(foe), where.z])
	slab.queue_free()
	foe.health_component.reset()
	await frames(3)

# ---- the crosshair stays honest ------------------------------------------------------------------

func _crosshair_stays_honest() -> void:
	var p := player()
	var foe: BaseCharacter = team_units(BaseCharacter.Team.RED)[2]
	var yaw := -PI / 2.0
	var b := Basis(Vector3.UP, yaw)
	var at := _on_ground(Vector3(-24.0, 0.0, LANE_Z))
	place(p, at, rad_to_deg(yaw))
	for i in 2: # the two enemies of the corner checks leave the lane
		var other: BaseCharacter = team_units(BaseCharacter.Team.RED)[i]
		place(other, _on_ground(Vector3(-20.0 + 8.0 * i, 0.0, LANE_Z + 4.5)), 0.0)
	_watch(p.current_weapon)
	var landed_ok := []
	for dist: float in [3.0, 12.0, 40.0]:
		place(foe, _on_ground(at - b.z * dist + b.x * CameraRig.SHOULDER.x), rad_to_deg(yaw) + 180.0)
		await sim_seconds(0.6)
		await aim_at(p, body_point(foe))
		p.current_weapon.reset_state()
		var hp := _hp(foe)
		_last_shot = []
		p.attempt_shoot()
		var hit: bool = not _last_shot.is_empty() and _last_shot[1] == WeaponBase.Surface.CHARACTER and _hp(foe) < hp
		var end := _local(at, yaw, _last_shot[0]) if not _last_shot.is_empty() else Vector3.INF
		landed_ok.append("%.0f m %s (ended %.2f m ahead, %.2f across, %.2f up)" % [dist, "hit" if hit else "MISS", end.z, end.x, end.y])
		check("in the open the round goes where the crosshair is: the enemy %.0f m away on the crosshair is hit" % dist, hit, " ".join(landed_ok))
		foe.health_component.reset()
	place(foe, _on_ground(at - b.z * 30.0 + b.x * 6.0), rad_to_deg(yaw) + 180.0) # out of the way
	# a wall 10 m ahead: the round lands on the crosshair's point of it
	var slab := _slab(at + Vector3.UP * 1.5 - b.z * 10.25, Vector3(6.0, 3.0, SLAB_DEPTH), yaw)
	await frames(3)
	p.camera_pivot.rotation.x = 0.0
	await sim_seconds(0.6)
	var ray := p.camera_pivot.aim_ray(p.global_position + Vector3(0.0, p.aim_height, 0.0))
	var spot: Dictionary = root.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(ray[0], ray[0] + ray[1] * 50.0, 1))
	p.current_weapon.reset_state()
	_last_shot = []
	p.attempt_shoot()
	var gap := (_last_shot[0] as Vector3).distance_to(spot.position) if not _last_shot.is_empty() and not spot.is_empty() else INF
	metric("wall_impact_from_crosshair_point_m", gap)
	check("a round at a wall lands where the crosshair meets it (within 5 cm)", gap < 0.05, "%.3f m" % gap)
	slab.queue_free()
	await frames(2)
