class_name AimAssist
extends RefCounted
# Aim assist for a thumb on glass. It does three things, and none of them is aiming for the player:
#   friction  - the look slows down while the crosshair is on an enemy, so a thumb can stop on it;
#   adhesion  - while the player moves or looks, the view takes a share of the enemy's motion across it;
#   aim pull  - one small eased turn toward the enemy when the aim button goes down.
# It never fires, never bends a shot, never turns the view while the thumbs are still (the aim pull is the
# answer to a button press). The mouse never gets it. It draws no random number and costs one ray a frame.

const CONFIG_PATH := "res://data/aim_assist.tres"

var config: AimAssistConfig = null
## On while a touch screen (or, by its setting, a gamepad) is the input in use
var enabled: bool = false
## The enemy the assist is working on, or null
var target: BaseCharacter = null
## 0..1: how much of the assist applies right now (angle and distance fall-off)
var weight: float = 0.0
## Degrees between the crosshair and the target
var target_angle_deg: float = 0.0
## Ray queries made in the last update (never more than 1)
var rays_last_update: int = 0
## What the last update turned the view by (radians: x yaw, y pitch), for the checks
var last_adhesion: Vector2 = Vector2.ZERO
var last_pull: Vector2 = Vector2.ZERO

var _since_input: float = 99.0
var _bearing: Vector2 = Vector2.ZERO # of the target from the camera, last frame (yaw, pitch)
var _bearing_of: BaseCharacter = null
var _blocked: Dictionary = {} # unit -> seconds left before its line of sight is tried again
var _pull_total: Vector2 = Vector2.ZERO
var _pull_time: float = -1.0

func _init() -> void:
	config = load(CONFIG_PATH) as AimAssistConfig
	if config == null:
		config = AimAssistConfig.new()

## The player moved a stick or dragged a look this frame
func note_input() -> void:
	_since_input = 0.0

## Multiplier for a look input right now: 1 off a target, lower on one
func friction(player: Player) -> float:
	if not enabled or target == null:
		return 1.0
	var at_centre := lerpf(config.friction_hip, config.friction_ads, player.camera_pivot.aim_blend)
	return lerpf(1.0, at_centre, weight * _weapon_strength(player))

## A look turn (radians: x yaw, y pitch) after friction. Friction slows only the part that moves the crosshair across
## or away from the target; the part that brings it closer keeps its speed, up to the target and no further.
## Friction is for stopping on an enemy, not for reaching one (feature touch, 2026-11-23: a slowed approach cost the
## thumb 0.96 s to reach a target 15 m away, against the mouse's 0.33 s).
func slow(player: Player, turn: Vector2) -> Vector2:
	var factor := friction(player)
	if factor >= 1.0:
		return turn
	var error := _view_error(player, target)
	var gap := error.length()
	if gap < 0.000001:
		return turn * factor
	var closer := error / gap * clampf(turn.dot(error / gap), 0.0, gap)
	return closer + (turn - closer) * factor

## The aim button went down: one pull toward the target, if it is inside the pull cone
func on_aim_pressed(player: Player) -> void:
	if not enabled or target == null or target_angle_deg > config.pull_cone_deg or _pull_time >= 0.0:
		return
	var error := _view_error(player, target)
	var turn := error * config.pull_share
	var cap := deg_to_rad(config.pull_max_deg)
	if turn.length() > cap:
		turn = turn.normalized() * cap
	_pull_total = turn
	_pull_time = 0.0

## Once a physics frame, after the player's own input: choose the target, then adhesion and the aim pull.
## `gave_input` is true when the move stick is deflected (a look drag reports itself through note_input).
func update(player: Player, delta: float, gave_input: bool) -> void:
	rays_last_update = 0
	last_adhesion = Vector2.ZERO
	last_pull = Vector2.ZERO
	if gave_input:
		_since_input = 0.0
	if not enabled or player.health_component.is_dead:
		target = null
		weight = 0.0
		_bearing_of = null
		_pull_time = -1.0
		_since_input += delta
		return
	for unit: BaseCharacter in _blocked.keys():
		_blocked[unit] -= delta
		if _blocked[unit] <= 0.0 or not is_instance_valid(unit):
			_blocked.erase(unit)
	_choose_target(player)
	# adhesion: a share of how the target moved across the view since the last frame, while there is input
	if target != null:
		var bearing := _bearing_from(player.camera.global_position, _body_point(target))
		if _bearing_of == target and _since_input <= config.input_grace_s:
			var moved := Vector2(wrapf(bearing.x - _bearing.x, -PI, PI), bearing.y - _bearing.y)
			var share := lerpf(config.adhesion_hip, config.adhesion_ads, player.camera_pivot.aim_blend) * weight * _weapon_strength(player)
			var turn := moved * share
			var cap := deg_to_rad(config.adhesion_cap_deg_per_s) * delta
			if turn.length() > cap:
				turn = turn.normalized() * cap
			if turn != Vector2.ZERO:
				player.look(turn.x, turn.y)
				last_adhesion = turn
		_bearing = bearing
		_bearing_of = target
	else:
		_bearing_of = null
	# the aim pull, eased over its few frames
	if _pull_time >= 0.0:
		var before := smoothstep(0.0, 1.0, _pull_time / config.pull_seconds)
		_pull_time += delta
		var after := smoothstep(0.0, 1.0, minf(1.0, _pull_time / config.pull_seconds))
		var step := _pull_total * (after - before)
		player.look(step.x, step.y)
		last_pull = step
		if _pull_time >= config.pull_seconds:
			_pull_time = -1.0
	_since_input += delta

## The aim pull may run again (the aim button was released)
func on_aim_released() -> void:
	pass

func _weapon_strength(player: Player) -> float:
	return config.strength_for(player.current_weapon.weapon_name) if player.current_weapon else 1.0

func _body_point(unit: BaseCharacter) -> Vector3:
	return unit.global_position + Vector3(0.0, unit.aim_height, 0.0)

# Yaw and pitch of a point seen from `from` (yaw like rotation.y: 0 looks down -Z, positive turns left)
func _bearing_from(from: Vector3, to: Vector3) -> Vector2:
	var d := to - from
	return Vector2(atan2(-d.x, -d.z), atan2(d.y, Vector2(d.x, d.z).length()))

# How far the crosshair is from a unit's body point: the turn (yaw, pitch) that would put it there
func _view_error(player: Player, unit: BaseCharacter) -> Vector2:
	var local := player.camera.global_transform.affine_inverse() * _body_point(unit)
	return Vector2(atan2(-local.x, -local.z), atan2(local.y, -local.z))

# Enemies only, alive, in range, inside the window, in sight. Best = smallest angle, distance breaking ties;
# the current target keeps its place unless another beats it by the hysteresis margin. One ray: the line of
# sight of the unit chosen this frame. If cover hides it, it is set aside for a moment and there is no target.
func _choose_target(player: Player) -> void:
	var eye := player.camera.global_position
	var forward := -player.camera.global_transform.basis.z
	var best: BaseCharacter = null
	var best_score := INF
	var best_angle := 0.0
	var best_distance := 0.0
	var current_score := INF
	var current_angle := 0.0
	var current_distance := 0.0
	for node in player.get_tree().get_nodes_in_group("characters"):
		var unit := node as BaseCharacter
		if unit == null or unit == player or unit.team == player.team or unit.health_component.is_dead or _blocked.has(unit):
			continue
		var to := _body_point(unit) - eye
		var distance := to.length()
		if distance > config.range_m or distance < 0.5:
			continue
		var angle := rad_to_deg(forward.angle_to(to))
		if angle > config.window_deg:
			continue
		var score := angle + distance * config.distance_weight_deg_per_m
		if unit == target:
			current_score = score
			current_angle = angle
			current_distance = distance
		if score < best_score:
			best = unit
			best_score = score
			best_angle = angle
			best_distance = distance
	# hysteresis: the current target stays unless the best one is clearly better
	if target != null and current_score < INF and best != target and best_score > current_score * (1.0 - config.hysteresis):
		best = target
		best_angle = current_angle
		best_distance = current_distance
	if best != null:
		rays_last_update = 1
		var query := PhysicsRayQueryParameters3D.create(eye, _body_point(best), 1) # the environment layer: walls, cover, ground
		if not player.get_world_3d().direct_space_state.intersect_ray(query).is_empty():
			_blocked[best] = config.blocked_seconds
			best = null
	target = best
	if target == null:
		weight = 0.0
		target_angle_deg = 0.0
		return
	target_angle_deg = best_angle
	weight = (1.0 - smoothstep(config.inner_deg, config.window_deg, best_angle)) * (1.0 - smoothstep(config.full_strength_m, config.range_m, best_distance))
