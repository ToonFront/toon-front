class_name NetLagComp
extends RefCounted
# Lag compensation for hitscan. The server keeps where every unit stood (as the snapshots rounded it), and a
# human's shot is tested against the targets where that player saw them: the command names the two snapshots the
# client was drawing between and how far between. The LAG compensated is capped at MAX_LAG_MS: a shot is rewound
# at most that plus the shooter's own interpolation delay (the client draws the others that far in the past on
# purpose, at every ping; it says how far in its HELLO, believed up to MAX_INTERP_MS). An older view is tested at the cap.
# Walls are the live world (they do not move); the hit boxes are tested here, in maths, against the rewound
# transforms: the physics engine's areas are never moved back and forth.

const MAX_LAG_MS: float = 200.0
## The most interpolation delay a client may declare: 2.5 snapshot intervals at 20 a second. Enough for one lost
## snapshot plus 20 ms of jitter; a client that says more is not believed (it would buy itself older targets).
const MAX_INTERP_MS: float = 125.0
const KEEP_TICKS: int = 60 # 1 s of history: room for the longest cap (lag + interpolation)

## When false, resolve() answers from the live world: the "no lag compensation" measurement
var enabled: bool = true
## The most lag compensated, in ms (lag_ms= on the server's command line)
var max_lag_ms: float = MAX_LAG_MS
## The interpolation delay of the shooter whose command is running (NetServer sets it with `view`)
var interp_ms: float = 100.0
## The view of the command being run: [tick_from, gap, alpha 0..NetCmd.ALPHA_MAX], or [] for "now"
var view: Array = []
## Counters for the report: shots rewound, shots clamped at the cap, the rewinds asked for, in ticks
var rewound: int = 0
var clamped: int = 0
var rewind_ticks: Array = []

var _tick_rate: int = 60
var _history: Dictionary = {} # tick -> {unit: [pos, yaw, alive]}
var _now: int = 0

func _init(tick_rate: int = 60) -> void:
	_tick_rate = tick_rate

## Records where every unit stands at the end of `tick` (rounded as the snapshot sends it)
func record(tick: int, units: Array) -> void:
	_now = tick
	var row := {}
	for u: BaseCharacter in units:
		if is_instance_valid(u):
			row[u] = [NetProtocol.q_pos(u.global_position), NetCmd.dq_yaw(NetCmd.q_yaw(u.rotation.y)), not u.health_component.is_dead,
				Crouch.amount_of(u), SeatBoxes.drop_of(u)] # the crouch and a cart seat: a shot meets the boxes of that tick
	_history[tick] = row
	_history.erase(tick - KEEP_TICKS)

## The longest rewind for the running command: the lag cap plus the shooter's interpolation delay
func max_rewind_ticks() -> float:
	return (max_lag_ms + clampf(interp_ms, 0.0, MAX_INTERP_MS)) / 1000.0 * _tick_rate

## The ray resolver for a human seat's weapon (WeaponBase.ray_resolver)
func resolve(query: PhysicsRayQueryParameters3D, attacker: Node) -> Dictionary:
	var shooter := attacker as BaseCharacter
	var world := shooter.get_world_3d().direct_space_state
	if not enabled or view.is_empty():
		return world.intersect_ray(query)
	# where the shooter saw the targets: the snapshots it drew between, or the cap
	var view_tick := float(view[0]) + float(view[1]) * float(view[2]) / NetCmd.ALPHA_MAX
	var back := float(_now) - view_tick
	rewind_ticks.append(back) # what the shooter asked for (before any cap)
	if rewind_ticks.size() > 4000:
		rewind_ticks = rewind_ticks.slice(2000)
	var poses := {}
	if back > max_rewind_ticks() or not _history.has(view[0]) or not _history.has(view[0] + view[1]):
		clamped += 1
		back = minf(back, max_rewind_ticks())
		poses = poses_at(float(_now) - back)
	else:
		poses = _lerp_rows(_history[view[0]], _history[view[0] + view[1]], float(view[2]) / NetCmd.ALPHA_MAX)
	rewound += 1
	# the walls, live
	var env_query := PhysicsRayQueryParameters3D.create(query.from, query.to, 1)
	var env := world.intersect_ray(env_query)
	var best_t := query.from.distance_to(env.position) if not env.is_empty() else INF
	var best := env
	var dir := (query.to - query.from).normalized()
	var length := query.from.distance_to(query.to)
	for unit: BaseCharacter in poses:
		if unit == shooter or unit.team == shooter.team or unit.health_component.is_dead or not poses[unit][2]:
			continue
		var hit := ray_unit(unit, poses[unit][0], poses[unit][1], query.from, dir, minf(length, best_t), poses[unit][3], poses[unit][4])
		if not hit.is_empty() and hit.t < best_t:
			best_t = hit.t
			best = {"position": hit.position, "normal": hit.normal, "collider": hit.collider}
	return best

## Every unit's pose at a (fractional) tick, from the per-tick history
func poses_at(tick: float) -> Dictionary:
	var a := floori(tick)
	while a > _now - KEEP_TICKS and not _history.has(a):
		a -= 1
	var b := a + 1
	if not _history.has(a):
		return _history.get(_now, {})
	if not _history.has(b):
		return _history[a]
	return _lerp_rows(_history[a], _history[b], tick - a)

static func _lerp_rows(from: Dictionary, to: Dictionary, alpha: float) -> Dictionary:
	var out := {}
	for unit in to:
		if not from.has(unit):
			out[unit] = to[unit]
			continue
		var p: Array = from[unit]
		var q: Array = to[unit]
		# a unit that respawned in between is drawn at its new place at once (the client does the same)
		if p[2] != q[2] or (p[0] as Vector3).distance_to(q[0]) > 4.0:
			out[unit] = q if alpha >= 0.5 else p
		else:
			out[unit] = [(p[0] as Vector3).lerp(q[0], alpha), lerp_angle(p[1], q[1], alpha), q[2], lerpf(p[3], q[3], alpha),
				q[4] if alpha >= 0.5 else p[4]] # a seat is taken at once: the nearer tick's
	return out

## The first hit box of `unit` (standing at `pos` facing `yaw`) along the ray, or {}: {t, position, normal, collider}.
## `crouch`: the unit's crouch at that tick (Crouch.amount_of), or -1 for its crouch now; `seat` likewise its seat drop
## (SeatBoxes.drop_of).
static func ray_unit(unit: BaseCharacter, pos: Vector3, yaw: float, from: Vector3, dir: Vector3, max_t: float, crouch: float = -1.0, seat: float = -1.0) -> Dictionary:
	var body := Transform3D(Basis(Vector3.UP, yaw), pos)
	# the crouch moves the head and the chest down alike (scripts/moves/crouch.gd): undo today's, apply that tick's
	var lift := Vector3.UP * Crouch.DROP_M * (Crouch.amount_of(unit) - crouch) if crouch >= 0.0 else Vector3.ZERO
	if seat >= 0.0: # a cart seat moves them alike as well (scripts/moves/seat_boxes.gd)
		lift += Vector3.UP * (SeatBoxes.drop_of(unit) - seat)
	var inverse_now := unit.global_transform.affine_inverse()
	var best := {}
	var best_t := max_t
	for child in unit.hit_boxes.get_children():
		var box := child as HitBox
		if box == null or box.collision_layer == 0: # 0: spawn protection (LifeRules)
			continue
		var shape_node := box.get_node_or_null("CollisionShape3D") as CollisionShape3D
		if shape_node == null or shape_node.shape == null:
			continue
		# the hit box relative to its unit (fit_body placed it), carried to the rewound pose
		var xf: Transform3D = body * (inverse_now * shape_node.global_transform)
		xf.origin += lift
		var hit := {}
		if shape_node.shape is SphereShape3D:
			hit = ray_sphere(from, dir, xf.origin, (shape_node.shape as SphereShape3D).radius * xf.basis.get_scale().x)
		elif shape_node.shape is BoxShape3D:
			hit = ray_box(from, dir, xf, (shape_node.shape as BoxShape3D).size * 0.5)
		if not hit.is_empty() and hit.t <= best_t:
			best_t = hit.t
			hit["collider"] = box
			best = hit
	return best

static func ray_sphere(from: Vector3, dir: Vector3, centre: Vector3, radius: float) -> Dictionary:
	var oc := from - centre
	var b := oc.dot(dir)
	var c := oc.dot(oc) - radius * radius
	var disc := b * b - c
	if disc < 0.0:
		return {}
	var t := -b - sqrt(disc)
	if t < 0.0:
		t = -b + sqrt(disc)
		if t < 0.0:
			return {}
	var at := from + dir * t
	return {"t": t, "position": at, "normal": (at - centre).normalized()}

# Slab test in the box's own frame; `half` is the half size along its axes
static func ray_box(from: Vector3, dir: Vector3, xf: Transform3D, half: Vector3) -> Dictionary:
	var basis := xf.basis.orthonormalized()
	var scale := xf.basis.get_scale()
	var o := basis.transposed() * (from - xf.origin)
	var d := basis.transposed() * dir
	var h := half * scale
	var t_near := -INF
	var t_far := INF
	var axis_near := 0
	for axis in 3:
		if absf(d[axis]) < 1e-9:
			if absf(o[axis]) > h[axis]:
				return {}
			continue
		var t1 := (-h[axis] - o[axis]) / d[axis]
		var t2 := (h[axis] - o[axis]) / d[axis]
		if t1 > t2:
			var swap := t1
			t1 = t2
			t2 = swap
		if t1 > t_near:
			t_near = t1
			axis_near = axis
		t_far = minf(t_far, t2)
		if t_near > t_far:
			return {}
	if t_far < 0.0:
		return {}
	var t := t_near if t_near >= 0.0 else 0.0
	var local_normal := Vector3.ZERO
	local_normal[axis_near] = -signf(d[axis_near])
	return {"t": t, "position": from + dir * t, "normal": (basis * local_normal).normalized()}
