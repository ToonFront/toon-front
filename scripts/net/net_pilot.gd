class_name NetPilot
extends RefCounted
# Scripted hands for a test client (-- connect=... pilot=<name>): it fills the same NetCmd the keyboard would, so
# the netcode tests drive the real client end to end. Seeded: the same name and seed give the same inputs.
#   idle    no input
#   walk    a loop of runs, strafes, back steps, turns and jumps around where it stands
#   strafe  left and right at full speed, turning points at random 0.35-0.9 s, facing where it was placed
#   gunner  aims down the sights at the nearest enemy it can see (its torso, as this screen draws it) and fires

var kind: String = "idle"
var clock: float = 0.0
var _rng := RandomNumberGenerator.new()
var _strafe_dir: float = 1.0
var _strafe_left: float = 0.0
var _yaw0: float = INF

func _init(pilot_kind: String, rng_seed: int = 1) -> void:
	kind = pilot_kind
	_rng.seed = rng_seed

func fill(cmd: NetCmd, p: Player, client: NetClient, delta: float) -> void:
	clock += delta
	if _yaw0 == INF:
		_yaw0 = p.rotation.y
	match kind:
		"walk":
			_walk(cmd, p, delta)
		"strafe":
			_strafe(cmd, p, delta)
		"gunner":
			_gunner(cmd, p, client)
		"cart_drive": # at the reins of a mule cart: full throttle, a slow weave (tests/suites/cart_net.gd)
			CartNet.pilot_drive(cmd, p, clock)

func _walk(cmd: NetCmd, p: Player, delta: float) -> void:
	var t := fmod(clock, 7.0)
	if t < 1.5:
		cmd.move = Vector2(0.0, -1.0)
	elif t < 2.5:
		cmd.move = Vector2(1.0, 0.0)
		if t - delta < 2.0 and t >= 2.0:
			cmd.buttons |= NetCmd.JUMP
	elif t < 3.5:
		cmd.move = Vector2(0.0, 1.0)
	elif t < 4.5:
		cmd.move = Vector2(-1.0, 0.0)
	elif t < 6.0:
		cmd.move = Vector2(0.0, -1.0).normalized()
		p.rotation.y += 1.2 * delta
	else:
		cmd.move = Vector2(0.7, -0.7)
		if t - delta < 6.5 and t >= 6.5:
			cmd.buttons |= NetCmd.JUMP

func _strafe(cmd: NetCmd, p: Player, delta: float) -> void:
	_strafe_left -= delta
	if _strafe_left <= 0.0:
		_strafe_left = _rng.randf_range(0.35, 0.9)
		_strafe_dir = -_strafe_dir
	p.rotation.y = _yaw0
	cmd.move = Vector2(_strafe_dir, 0.0)

func _gunner(cmd: NetCmd, p: Player, client: NetClient) -> void:
	var target := _nearest_enemy(p, client)
	if target == null:
		return
	var point := (target.get_node("HitBoxes/TorsoHitBox") as Node3D).global_position
	# turn until the crosshair ray (the shot's ray: recoil in, shake out) passes through the torso
	for i in 4:
		var ray := p.camera_pivot.aim_ray(p.global_position + Vector3(0.0, p.aim_height, 0.0))
		var from := ray[0]
		var now_dir := ray[1]
		var want := (point - from).normalized()
		p.rotation.y += wrapf(atan2(-want.x, -want.z) - atan2(-now_dir.x, -now_dir.z), -PI, PI)
		p.camera_pivot.add_pitch(asin(clampf(want.y, -1.0, 1.0)) - asin(clampf(now_dir.y, -1.0, 1.0)))
	cmd.buttons |= NetCmd.ADS | NetCmd.FIRE_HELD
	if p.current_weapon and not p.current_weapon.stats.is_automatic and p.current_weapon.can_fire():
		cmd.buttons |= NetCmd.FIRE_PRESSED

func _nearest_enemy(p: Player, client: NetClient) -> BaseCharacter:
	var best: BaseCharacter = null
	var best_d := 60.0
	for id: int in client.units:
		var u: BaseCharacter = client.units[id]
		if u == p or not is_instance_valid(u) or not client.is_placed(id) or u.team == p.team or u.health_component.is_dead:
			continue
		var d := u.global_position.distance_to(p.global_position)
		if d < best_d:
			best_d = d
			best = u
	return best
