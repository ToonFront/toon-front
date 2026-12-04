class_name WeaponBase
extends Node3D
# Hitscan weapon rules: ammo, cadence, bloom, the ray and its damage. Nothing here draws or plays a sound;
# WeaponFX (a child of each weapon scene) listens to the signals for that, so a simulation can switch the
# presentation off without touching the rules.

signal ammo_changed(current: int, max_mag: int)
signal reload_started()
signal reload_finished()
signal shot_fired(is_blazing: bool)
## Where the round went: from the muzzle to `to`, what it struck there and the surface normal
signal shot_resolved(from: Vector3, to: Vector3, normal: Vector3, surface: Surface, is_blazing: bool)
## The weapon wears another model now (a skin's own gun); the muzzle and the grips may have moved with it
signal model_swapped()
signal keg_launched(burst_at: Vector3, flight_s: float) ## a lobbed weapon's keg left (ArmsKeg; the server sends EV_KEG)

enum Surface { NONE, WORLD, CHARACTER }

const RAY_MASK: int = 1 | 8 # Environment and Hitboxes

@export var stats: WeaponStats

var weapon_name: String:
	get:
		return stats.display_name

var current_ammo: int = 0
var is_reloading: bool = false
var reload_timer: float = 0.0
var fire_cooldown: float = 0.0
var continuous_shots: float = 0.0
## The weapon's clock in simulation ticks, never wall time: process_weapon advances it by one. Online NetSim sets it
## to the command number on both ends, so a lost command cannot make the client and the server disagree on a pause
## (the tracer must take the server's line, NET.md). The pause before an exact round is counted on it.
const NEVER_FIRED: int = -(1 << 40)
var sim_tick: int = 0
var _last_shot_tick: int = NEVER_FIRED
## Netcode seams (scripts/net/), unset offline. ray_resolver(query, attacker) -> intersect_ray's Dictionary answers the
## shot in place of the live world (the server tests rewound hit boxes; the client draws a shot that damages nothing).
## spread_rng: both ends seed it alike per command, so the client's tracer and the server's round take one line.
var ray_resolver: Callable = Callable()
var spread_rng: RandomNumberGenerator = null

@onready var muzzle_point: Node3D = get_node_or_null("MuzzlePoint")
## Where the hands go: a node with a RightGrip and (for a two-handed gun) a LeftGrip marker.
## A grip's -Z is where the fingers point, its +Y is the back of the hand.
@onready var hold: Node3D = get_node_or_null("Hold")

func _ready() -> void:
	stats = stats.duplicate() as WeaponStats
	current_ammo = stats.magazine_size
	ammo_changed.emit(current_ammo, stats.magazine_size)

## The marker a hand goes to (&"RightGrip" or &"LeftGrip"), or null when this weapon has none for that hand
func grip(side: StringName) -> Node3D:
	return hold.get_node_or_null(NodePath(side)) as Node3D if hold else null

## Wears another model (a skin's own gun) in place of the Model child. Nodes named Hold and MuzzlePoint inside
## it replace the weapon's own; the rules (ammo, cadence, the ray) do not change.
func swap_model(scene: PackedScene) -> void:
	var fresh := scene.instantiate() as Node3D
	if fresh == null:
		return
	var old := get_node_or_null("Model")
	if old:
		remove_child(old)
		old.queue_free()
	fresh.name = "Model"
	add_child(fresh)
	move_child(fresh, 0)
	var own_hold := fresh.find_child("Hold", true, false) as Node3D
	if own_hold:
		hold = own_hold
	var own_muzzle := fresh.find_child("MuzzlePoint", true, false) as Node3D
	if own_muzzle:
		muzzle_point = own_muzzle
	model_swapped.emit()

# A respawned unit gets a full, ready weapon
func reset_state() -> void:
	is_reloading = false
	reload_timer = 0.0
	fire_cooldown = 0.0
	continuous_shots = 0.0
	_last_shot_tick = NEVER_FIRED
	current_ammo = stats.magazine_size
	ammo_changed.emit(current_ammo, stats.magazine_size)

func process_weapon(delta: float, is_trigger_held: bool) -> void:
	sim_tick += 1
	if fire_cooldown > 0.0:
		fire_cooldown -= delta

	if is_reloading:
		reload_timer -= delta
		if reload_timer <= 0.0:
			finish_reload()

	# Empty magazine reloads on its own, so a bot or player holding the trigger never stalls
	if current_ammo <= 0 and not is_reloading:
		start_reload()

	# Spread bloom fully recovers within spread_recovery_time of trigger release (PRD 3.2)
	if not is_trigger_held:
		continuous_shots = maxf(0.0, continuous_shots - delta * (stats.bloom_shots / stats.spread_recovery_time))

func start_reload() -> void:
	if is_reloading or current_ammo >= stats.magazine_size:
		return
	is_reloading = true
	reload_timer = stats.reload_time
	reload_started.emit()

func finish_reload() -> void:
	if ArmsRules.load_one_round(self):
		return
	is_reloading = false
	current_ammo = stats.magazine_size
	ammo_changed.emit(current_ammo, stats.magazine_size)
	reload_finished.emit()

## 0 at rest, 1 with the cone fully open
func get_bloom() -> float:
	return clampf(continuous_shots / stats.bloom_shots, 0.0, 1.0)

func get_current_spread_angle() -> float:
	return deg_to_rad(lerpf(stats.base_spread_deg, stats.max_spread_deg, get_bloom()))

## Ticks since the last round (huge when none since the weapon was readied)
func ticks_since_shot() -> int:
	return sim_tick - _last_shot_tick

## The pause before an exact round, in ticks: 15 for the SMG (0.25 s), 26 for the pistol (1.5 refire times)
func rest_ticks() -> int:
	return ceili(stats.first_shot_rest_s() * Engine.physics_ticks_per_second - 0.001)

## True when the next round is the first after a pause: it leaves exactly along the aim (GAME_DESIGN 7.2).
## A clock that went back (a seat changed hands and took the command numbers) counts as rested.
func is_rested() -> bool:
	var since := ticks_since_shot()
	return since < 0 or since >= rest_ticks()

func apply_cone_spread(direction: Vector3, spread_rad: float) -> Vector3:
	if spread_rad <= 0.001:
		return direction.normalized()

	var random_angle := (spread_rng.randf() if spread_rng else randf()) * TAU
	var random_radius := tan((spread_rng.randf() if spread_rng else randf()) * spread_rad)
	var right := direction.cross(Vector3.UP)
	if right.length_squared() < 0.001:
		right = direction.cross(Vector3.RIGHT)
	right = right.normalized()
	var up := right.cross(direction).normalized()

	var offset := (right * cos(random_angle) + up * sin(random_angle)) * random_radius
	return (direction + offset).normalized()

func can_fire() -> bool:
	return (not is_reloading or ArmsRules.can_interrupt_reload(self)) and fire_cooldown <= 0.0001 and current_ammo > 0

## Fires one round along `direction`. `spread_scale` narrows or widens the cone (aiming down sights).
## Returns {hit, position, is_headshot, damage, target}.
func fire(origin: Vector3, direction: Vector3, is_blazing: bool, attacker: Node, spread_scale: float = 1.0) -> Dictionary:
	if not can_fire():
		if current_ammo <= 0 and not is_reloading:
			start_reload()
		return {"hit": false}

	current_ammo -= 1
	is_reloading = false # only a shell-by-shell reload gets here mid-reload: the shot stops it
	# Carry the frame overshoot into the next cooldown: a plain reset made 10 rps fire every 7th frame at 60 fps (8.6 rps)
	fire_cooldown = 1.0 / stats.fire_rate + maxf(fire_cooldown, -0.02)
	var spread_angle := 0.0 if is_rested() else get_current_spread_angle() * spread_scale * ArmsRules.steady(self, attacker)
	_last_shot_tick = sim_tick
	continuous_shots = minf(stats.bloom_shots, continuous_shots + 1.0)
	ammo_changed.emit(current_ammo, stats.magazine_size)
	shot_fired.emit(is_blazing)

	var shoot_dir := apply_cone_spread(direction, spread_angle)
	if stats.lobbed:
		return ArmsKeg.launch(self, origin, shoot_dir, attacker)
	if stats.pellets > 1:
		return ArmsRules.fire_pellets(self, origin, shoot_dir, is_blazing, attacker)
	return fire_round(origin, shoot_dir, is_blazing, attacker)

## One round along `shoot_dir`: the crosshair's ray, then the gun's (R1), the damage with its falloff (scripts/arms/)
func fire_round(origin: Vector3, shoot_dir: Vector3, is_blazing: bool, attacker: Node, head_bonus: bool = true) -> Dictionary:
	var reach := origin + shoot_dir * stats.max_range
	var query := PhysicsRayQueryParameters3D.create(origin, reach, RAY_MASK)
	query.exclude = _ray_exclusions(attacker)
	query.collide_with_areas = true
	query.collide_with_bodies = true
	var result: Dictionary = ray_resolver.call(query, attacker) if ray_resolver.is_valid() else get_world_3d().direct_space_state.intersect_ray(query)
	# R1: that was the crosshair's ray; the round leaves the gun for the point it found, and a wall on the way takes it
	result = ShotLine.through_gun(attacker, result, reach)

	var hit_pos := reach
	var hit_normal := -shoot_dir
	var surface := Surface.NONE
	var is_head := false
	var hit_target: Node = null
	var damage_dealt := 0.0
	if not result.is_empty():
		hit_pos = result.position
		hit_normal = result.normal
		surface = Surface.WORLD
		Breakables.hit(result.collider, hit_pos, 1.0 / maxi(stats.pellets, 1)) # lane breakable: rounds wear cover down (a prop body only; the sim only)
		var hit_box := result.collider as HitBox
		if hit_box:
			surface = Surface.CHARACTER
			is_head = hit_box.is_headshot
			damage_dealt = (stats.damage_head if is_head and head_bonus else stats.damage_torso) * ArmsRules.falloff(stats, origin.distance_to(hit_pos))
			damage_dealt = RifleCharge.damage(self, attacker, hit_box, is_head and head_bonus, damage_dealt) # lane deadeye: the charged Long Rifle (scripts/roles/rifle_charge.gd)
			if damage_dealt > 0.0:
				hit_box.receive_damage(damage_dealt, attacker, hit_pos)
			hit_target = hit_box.character

	shot_resolved.emit(muzzle_point.global_position if muzzle_point else global_position, hit_pos, hit_normal, surface, is_blazing)
	return {
		"hit": not result.is_empty(),
		"position": hit_pos,
		"is_headshot": is_head,
		"damage": damage_dealt,
		"target": hit_target,
	}

# Bullets pass through the shooter, dead units and teammates (no friendly fire, no self-hits)
func _ray_exclusions(attacker: Node) -> Array[RID]:
	var rids: Array[RID] = []
	var shooter := attacker as BaseCharacter
	for node in get_tree().get_nodes_in_group("characters"):
		var c := node as BaseCharacter
		if c and (c == shooter or c.health_component.is_dead or (shooter and c.team == shooter.team)):
			rids.append_array(c.hit_box_rids)
	return rids
