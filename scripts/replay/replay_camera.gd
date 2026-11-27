class_name ReplayCamera
extends Camera3D
# The camera of a replay (the clip factory and "Watch the finish"). One style per clip:
#   follow  behind the hero's shoulder, looking where the hero aims
#   eye     close behind the hero's head: the killer's-eye view, the head and shoulder in the corner of the frame
#   orbit   low, circling the hero and looking up at it; before a kill it swings round behind the hero
#   drone   high behind the hero, pulling back and up over the clip
# In every style the view turns onto the victim before each of the hero's kills, so the kill itself has both of
# them in frame. On a capture near the hero there is a hard cut to a high wide view of the flag (the wide shot) and
# back. Smoothed so a bot's snappy turns do not shake the frame; it never goes through a wall or the ground. A clip
# opens with start_intro: a push-in (follow, eye), so the first second always moves even when the hero waits.
# No other unit crowds the lens: none within UNIT_GAP_M of it, none between it and the hero, and none filling more
# than CROWD_AIM of the frame (the clip gate rejects CROWD_SHARE); when one would, the camera rises, swings round the
# hero or moves in (_unclutter). crowding() measures it, for the gate.

const STYLES: Array[String] = ["follow", "eye", "orbit", "drone"]
const LOOKAHEAD: Vector2 = Vector2(1.8, 0.45) # seconds before a kill: the view starts turning to the victim, and is on it
const LINGER: float = 0.9 # seconds the view stays on a victim after the kill
const FOLLOW_POS: float = 5.0 # 1/s
const FOLLOW_LOOK: float = 7.0 # 1/s
const CLEARANCE: float = 0.35
const WIDE_BACK: float = 15.0
const WIDE_UP: float = 9.0
const WIDE_DRIFT: float = 0.09 # rad/s round the flag during the wide shot
const TELEPORT_M: float = 4.0 # the hero moving further than this in one frame respawned
const INTRO_REACH: float = 0.7 # the push-in starts this much further back (share of the follow distance) and higher
const GROUND_CLEARANCE: float = 0.4
const UNIT_GAP_M: float = 1.2 # no other unit's body nearer the lens than this (the clip gate's limit)
const UNIT_GAP_AIM: float = 1.4 # the director keeps this far, with room to spare (aimed at the limit, a hair under it failed)
const CROWD_SHARE: float = 0.15 # the clip gate's limit: a unit near the lens may fill at most this share of the frame
const CROWD_AIM: float = 0.06 # the director keeps under this, with room to spare
const CROWD_RANGE_M: float = 4.0 # only units this near the lens can fill that much
const BODY_RADIUS: float = 0.35
const FIT_SHARE: float = 0.75 # a kill's hero and victim are aimed inside this share of the field of view
const SWAY: Vector2 = Vector2(0.12, 10.0) # the slow side-to-side sway round the hero: radians each way, seconds a cycle
const CRANE_RATE: float = 0.25 # m/s the lens rises over a fallen hero
const ORBIT_RATE: float = 0.35 # rad/s round the hero
const ORBIT_UP: float = 0.55 # the orbit's lens height over the hero's feet: a low angle
const DRONE_FROM: Vector2 = Vector2(5.0, 3.5) # distance back and height at the start of the pull-back
const DRONE_TO: Vector2 = Vector2(14.0, 10.0) # ... and at its end
const DRONE_SECONDS: float = 9.0
## Field of view per style: [vertical frame, landscape frame]
const FOV := {"follow": [70.0, 56.0], "eye": [78.0, 64.0], "orbit": [66.0, 54.0], "drone": [60.0, 50.0]}

var replay: ReplayPlayer = null
var hero_id: int = -1
var kills: Array = [] # [t, victim id, headshot]
var wide: Array = [] # [t0, t1, flag index]
var flags: Array = [] # flag positions
var vertical: bool = true
var style: String = "follow"
var shot: String = "follow"

var _pos := Vector3.ZERO
var _look := Vector3.ZERO
var _primed: bool = false
var _hero_at := Vector3.ZERO
var _intro_total: float = 0.0
var _intro_left: float = 0.0
var _shot_time: float = 0.0
var _orbit_angle: float = 0.0
var _drone_dir := Vector3.FORWARD
var _wide_dir := Vector3.BACK
var _wide_time: float = 0.0

func setup(player: ReplayPlayer, plan: Dictionary, flag_positions: Array, is_vertical: bool, camera_style: String = "follow") -> void:
	replay = player
	hero_id = int(plan["hero"])
	kills = plan["kills"]
	wide = plan["wide"]
	flags = flag_positions
	vertical = is_vertical
	style = camera_style if camera_style in STYLES else "follow"
	fov = FOV[style][0 if vertical else 1]
	near = 0.1

## Opens the shot: from further back and higher, gliding in over `seconds` (follow, eye); the orbit and the drone
## start their own move from here
func start_intro(seconds: float) -> void:
	_intro_total = seconds
	_intro_left = seconds if style in ["follow", "eye"] else 0.0
	_shot_time = 0.0
	_primed = false

func back() -> float:
	if style == "eye":
		return 0.95 if vertical else 1.15
	return 3.4 if vertical else 3.8

func side() -> float:
	if style == "eye":
		return 0.2 if vertical else 0.38
	return 0.45 if vertical else 0.85

## The point of the hero that must be on screen at the kill: the chest, or (eye) the head and shoulder
func hero_probe(hero: Node3D) -> Vector3:
	return hero.global_position + Vector3(0.0, 1.5 if style == "eye" else 1.0, 0.0)

## Places the camera for the replay's current time. `delta` is the frame's real (unscaled) seconds.
func frame(delta: float) -> void:
	var t := replay.time
	_shot_time += delta
	for w: Array in wide:
		if t >= float(w[0]) and t <= float(w[1]):
			_wide_shot(int(w[2]), delta)
			return
	if shot == "wide":
		_primed = false # a hard cut back to the hero
	shot = style
	_follow(t, delta)

func _wide_shot(flag_index: int, delta: float) -> void:
	var flag_pos: Vector3 = flags[flag_index]
	var hero := replay.puppet(hero_id)
	var from_dir := Vector3(0.0, 0.0, 1.0)
	if hero:
		from_dir = Vector3(hero.global_position.x - flag_pos.x, 0.0, hero.global_position.z - flag_pos.z)
		if from_dir.length() < 1.0:
			from_dir = Vector3(_pos.x - flag_pos.x, 0.0, _pos.z - flag_pos.z)
		from_dir = from_dir.normalized() if from_dir.length() > 0.01 else Vector3(0.0, 0.0, 1.0)
	if shot != "wide":
		shot = "wide"
		_wide_dir = from_dir
		_wide_time = 0.0
	# a slow drift round the flag and a little in: a capture is a held moment, never a frozen frame
	_wide_time += delta
	var dir := _wide_dir.rotated(Vector3.UP, WIDE_DRIFT * _wide_time)
	var at := flag_pos + dir * (WIDE_BACK - 0.3 * _wide_time) + Vector3.UP * (WIDE_UP - 0.15 * _wide_time)
	global_position = _clear(flag_pos + Vector3.UP * 2.0, at)
	look_at(flag_pos + Vector3.UP * 1.2, Vector3.UP)

func _follow(t: float, delta: float) -> void:
	var hero := replay.puppet(hero_id)
	if hero == null:
		return
	if _primed and hero.global_position.distance_to(_hero_at) > TELEPORT_M:
		_primed = false # a respawn: cut to the new place, never fly across the map
	_hero_at = hero.global_position
	var feet := hero.global_position
	var head := feet + Vector3(0.0, 1.85 if style != "eye" else 1.62, 0.0)
	var yaw := hero.rotation.y
	var pitch := clampf(float(hero.get_meta(UnitState.META_PITCH, 0.0)), -0.5, 0.5)
	var aim := -Basis(Vector3.UP, yaw).z
	aim = Vector3(aim.x * cos(pitch), sin(pitch), aim.z * cos(pitch))
	var look_dir := aim
	var w := 0.0
	var victim_at := Vector3.ZERO
	var victim := _focus_victim(t)
	if not victim.is_empty():
		var body := replay.puppet(victim["id"])
		if body:
			w = victim["w"]
			victim_at = body.global_position + Vector3(0.0, 0.9, 0.0)
			var to_victim := (victim_at - head).normalized()
			look_dir = aim.slerp(to_victim, w) if aim.angle_to(to_victim) < PI - 0.05 else to_victim
	var flat := Vector3(look_dir.x, 0.0, look_dir.z)
	flat = flat.normalized() if flat.length() > 0.05 else -Basis(Vector3.UP, yaw).z
	var right := flat.cross(Vector3.UP).normalized()
	var chest := feet + Vector3(0.0, 1.2, 0.0)
	var want := Vector3.ZERO
	var look := Vector3.ZERO
	var rates := Vector2(FOLLOW_POS, FOLLOW_LOOK)
	match style:
		"orbit":
			if w > 0.0: # swing round behind the hero, a quarter off the line to the victim
				var target := atan2(-flat.x, -flat.z) + (0.3 if vertical else 0.6)
				_orbit_angle = lerp_angle(_orbit_angle, target, 1.0 - exp(-4.0 * w * delta)) if _primed else target
			elif not _primed:
				_orbit_angle = atan2(-flat.x, -flat.z) + 0.9
			else:
				_orbit_angle += ORBIT_RATE * delta
			var radius := 4.2 if vertical else 5.0
			want = _clear(chest, feet + Vector3(sin(_orbit_angle), 0.0, cos(_orbit_angle)) * radius + Vector3.UP * ORBIT_UP)
			look = chest.lerp(victim_at, 0.35 * w) if w > 0.0 else chest
		"drone":
			var to := flat if w > 0.0 else Vector3(aim.x, 0.0, aim.z).normalized()
			_drone_dir = _drone_dir.slerp(to, 1.0 - exp(-1.5 * delta)) if _primed and _drone_dir.angle_to(to) < PI - 0.05 else to
			var s := smoothstep(0.0, DRONE_SECONDS, _shot_time)
			var dist := lerpf(DRONE_FROM.x, DRONE_TO.x, s)
			var up := lerpf(DRONE_FROM.y, DRONE_TO.y, s)
			want = _clear(chest, feet - _drone_dir * dist + _drone_dir.cross(Vector3.UP).normalized() * 1.2 + Vector3.UP * up)
			look = chest.lerp(victim_at, 0.35 * w) if w > 0.0 else chest + _drone_dir * 4.0
			rates = Vector2(2.5, 4.0)
		_: # follow and eye: over the shoulder, eye closer and quicker
			var reach := 0.0
			if _intro_left > 0.0:
				reach = INTRO_REACH * pow(_intro_left / _intro_total, 2.0) # eased out: fast at first, settling at the end
				_intro_left = maxf(0.0, _intro_left - delta)
			var lift := 0.12 if style == "eye" else 0.25
			want = _clear(head, head - flat * back() * (1.0 + reach) + right * side() + Vector3.UP * (lift + 2.0 * reach))
			look = head + look_dir * 10.0
			if style == "eye":
				rates = Vector2(9.0, 10.0)
	if style != "orbit": # never a frozen frame: the lens sways slowly round the hero at a constant speed
		want = _clear(chest, chest + (want - chest).rotated(Vector3.UP, _sway()))
	var must_see: Array = [hero_probe(hero), victim_at] if w > 0.5 else []
	if not must_see.is_empty():
		want = _fit(want, look, must_see, chest, FIT_SHARE, 1.5)
	if hero.health_component.is_dead and _primed:
		want = _clear(chest, _pos + Vector3.UP * CRANE_RATE * delta) # the hero fell: crane slowly up over the body
		look = feet + Vector3.UP * 0.4
	var fixed := _unclutter(want, look, chest, must_see)
	want = fixed[0]
	look = fixed[1]
	var kp := 1.0 if not _primed or hero.health_component.is_dead else 1.0 - exp(-rates.x * delta) # the crane moves at its own pace
	var kl := 1.0 if not _primed else 1.0 - exp(-rates.y * delta)
	_primed = true
	_pos = _pos.lerp(want, kp)
	_look = _look.lerp(look, kl)
	if not must_see.is_empty() and not hero.health_component.is_dead:
		_pos = _fit(_pos, _look, must_see, chest, 0.95, 0.3) # the smoothed camera lags its target: never let a kill slip out of frame
	_pos.y = maxf(_pos.y, _ground_y(_pos) + GROUND_CLEARANCE) # a low or swinging lens never dips into a slope
	_pos = _clear(chest, _pos) # nor does the glide between two clear spots cut through a wall (a round tower)
	fixed = _unclutter(_pos, _look, chest, must_see) # ... and never runs into a unit on the way
	_pos = fixed[0]
	_look = fixed[1]
	global_position = _pos
	if _pos.distance_to(_look) > 0.05:
		look_at(_look, Vector3.UP)

# The victim of the hero's next kill, with how far the view should be on it (0..1); with no kill coming, the one
# just made. The next one always wins: in a multi-kill the view moves on to the next victim at once.
func _focus_victim(t: float) -> Dictionary:
	var next := {}
	var last := {}
	for k: Array in kills:
		var dt := float(k[0]) - t
		if dt >= 0.0 and dt <= LOOKAHEAD.x and (next.is_empty() or dt < next["dt"]):
			next = {"id": int(k[1]), "w": 1.0 if dt <= LOOKAHEAD.y else smoothstep(LOOKAHEAD.x, LOOKAHEAD.y, dt), "dt": dt}
		elif dt < 0.0 and dt >= -LINGER and (last.is_empty() or dt > last["dt"]):
			last = {"id": int(k[1]), "w": 1.0, "dt": dt}
	return next if not next.is_empty() else last

# Backs the camera away from `look` (and up a little) until every point fits inside FIT_SHARE of the field of view:
# the hero and the victim of a kill must both be in frame, whatever the style and the frame's shape
func _fit(want: Vector3, look: Vector3, points: Array, anchor: Vector3, share: float, step: float) -> Vector3:
	var at := want
	for i in 16:
		if (look - at).length() < 0.1 or _fits(at, look, points, share):
			return at
		at = _clear(anchor, at + (at - look).normalized() * step + Vector3.UP * step * 0.25)
	return at

## True when every point is inside `share` of the field of view of a lens at `at` looking at `look`
func _fits(at: Vector3, look: Vector3, points: Array, share: float) -> bool:
	if (look - at).length() < 0.1:
		return false
	var size := get_viewport().get_visible_rect().size
	var tan_v := tan(deg_to_rad(fov) * 0.5) * share
	var tan_h := tan(deg_to_rad(fov) * 0.5) * size.x / maxf(1.0, size.y) * share
	var inverse := Basis.looking_at((look - at).normalized(), Vector3.UP).inverse()
	for p: Vector3 in points:
		var local := inverse * (p - at)
		if local.z > -0.2 or absf(local.x / -local.z) > tan_h or absf(local.y / -local.z) > tan_v:
			return false
	return true

## How the frame is crowded by units other than the hero, seen from `at` with `basis` (the camera's own by default):
## {share: the largest share of the frame one unit's box fills, unit: its name, gap: the nearest body's distance from
##  the lens in metres, blocker: the name of a unit between the lens and the hero's chest ("" = none)}
func crowding(at: Vector3 = Vector3.INF, basis: Basis = Basis()) -> Dictionary:
	if not at.is_finite():
		at = global_position
		basis = global_transform.basis.orthonormalized()
	var out := {"share": 0.0, "unit": "", "gap": INF, "blocker": ""}
	if replay == null:
		return out
	var hero := replay.puppet(hero_id)
	var chest := hero.global_position + Vector3(0.0, 1.2, 0.0) if hero else Vector3.INF
	var size := get_viewport().get_visible_rect().size
	var tan_v := tan(deg_to_rad(fov) * 0.5)
	var tan_h := tan_v * size.x / maxf(1.0, size.y)
	var inverse := basis.inverse()
	for id: int in replay.puppets:
		var u: BaseCharacter = replay.puppets[id]
		if id == hero_id or not u.visible:
			continue
		var feet := u.global_position
		var lying := u.health_component.is_dead
		var a := feet + Vector3(0.0, 0.3 if lying else BODY_RADIUS, 0.0)
		var b := feet + Vector3(0.0, 0.3 if lying else 1.85 - BODY_RADIUS, 0.0)
		var reach := 0.9 if lying else BODY_RADIUS # a body on the ground spreads round its feet
		var gap := at.distance_to(Geometry3D.get_closest_point_to_segment(at, a, b)) - reach
		if gap < out["gap"]:
			out["gap"] = gap
		if chest.is_finite() and out["blocker"] == "":
			var pair := Geometry3D.get_closest_points_between_segments(at, chest, a, b)
			if (pair[0] as Vector3).distance_to(pair[1]) < (0.45 if lying else BODY_RADIUS) and (pair[0] as Vector3).distance_to(chest) > 0.5:
				out["blocker"] = u.character_name
		if gap > CROWD_RANGE_M:
			continue
		# the unit's box on screen, clipped to the frame; a corner behind the lens throws the box to the frame's edge
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		var any_front := false
		for cx in [-reach, reach]:
			for cz in [-reach, reach]:
				for cy in [0.0, 0.6 if lying else 1.85]:
					var local: Vector3 = inverse * (feet + Vector3(cx, cy, cz) - at)
					var n := Vector2(signf(local.x) * 9.0, signf(local.y) * 9.0)
					if local.z < -0.05:
						any_front = true
						n = Vector2(local.x / -local.z / tan_h, local.y / -local.z / tan_v)
					lo = Vector2(minf(lo.x, n.x), minf(lo.y, n.y))
					hi = Vector2(maxf(hi.x, n.x), maxf(hi.y, n.y))
		if not any_front:
			continue
		var share := maxf(0.0, minf(hi.x, 1.0) - maxf(lo.x, -1.0)) * maxf(0.0, minf(hi.y, 1.0) - maxf(lo.y, -1.0)) / 4.0
		if share > out["share"]:
			out["share"] = share
			out["unit"] = u.character_name
	return out

func _uncrowded(at: Vector3, look: Vector3, must_see: Array) -> float:
	if at.distance_to(look) < 0.1:
		return INF
	var basis := Basis.looking_at((look - at).normalized(), Vector3.UP)
	var c := crowding(at, basis)
	var bad: float = maxf(0.0, c["share"] - CROWD_AIM) + maxf(0.0, UNIT_GAP_AIM - c["gap"]) + (1.0 if c["blocker"] != "" else 0.0)
	# a wall between the lens and the hero, or (at a kill) the victim
	var hero := replay.puppet(hero_id)
	for p in ([hero_probe(hero)] if hero and must_see.is_empty() else []) + must_see:
		if _walled(at, p):
			bad += 1.0
	if not must_see.is_empty() and not _fits(at, look, must_see, 0.98):
		bad += 2.0 # the moving lens may not put the kill's hero or victim off screen
	return bad

## Moves the camera off a crowded spot: up, round the hero, in towards it or back out, whichever is clear first
## (else the least crowded). Returns [position, look]: at a kill a moved lens may aim between the hero and the victim
## to keep both in frame.
func _unclutter(at: Vector3, look: Vector3, anchor: Vector3, must_see: Array) -> Array:
	var best := [at, look]
	var best_bad := _uncrowded(at, look, must_see)
	if best_bad <= 0.0:
		return best
	var looks: Array[Vector3] = [look]
	if not must_see.is_empty():
		looks.append((must_see[0] + must_see[1]) * 0.5)
	var arm := at - anchor
	var candidates: Array[Vector3] = []
	for lift in [0.5, 1.0, 1.6, 2.4, 3.4, 4.6]: # the last two: a low drone lens with a unit right under it
		candidates.append(at + Vector3.UP * lift)
	for lift in [0.0, 0.6, 1.4]:
		for turn in [0.35, -0.35, 0.7, -0.7, 1.1, -1.1, 1.6, -1.6]:
			candidates.append(anchor + arm.rotated(Vector3.UP, turn) + Vector3.UP * lift)
	for keep in [0.7, 0.5, 1.8, 2.8]: # in towards the hero, or (a close eye view with a mate at its shoulder) out
		candidates.append(anchor + arm * keep + Vector3.UP * (0.3 if keep < 1.0 else 0.5 * keep))
	for c in candidates:
		c = _clear(anchor, c)
		c.y = maxf(c.y, _ground_y(c) + GROUND_CLEARANCE)
		for l in looks:
			var bad := _uncrowded(c, l, must_see) + (0.001 if l != look else 0.0)
			if bad < best_bad:
				best = [c, l]
				best_bad = bad
		if best_bad <= 0.001:
			break
	return best

## The name of a unit (not the hero) whose body is between the lens and `point`, or ""
func unit_between(point: Vector3) -> String:
	for id: int in replay.puppets:
		var u: BaseCharacter = replay.puppets[id]
		if id == hero_id or not u.visible:
			continue
		var feet := u.global_position
		var lying := u.health_component.is_dead
		var a := feet + Vector3(0.0, 0.3 if lying else BODY_RADIUS, 0.0)
		var b := feet + Vector3(0.0, 0.3 if lying else 1.85 - BODY_RADIUS, 0.0)
		var pair := Geometry3D.get_closest_points_between_segments(global_position, point, a, b)
		if (pair[0] as Vector3).distance_to(pair[1]) < (0.45 if lying else BODY_RADIUS) and (pair[0] as Vector3).distance_to(point) > 0.6:
			return u.character_name
	return ""

## The current sway angle: a triangle wave, so the lens never stands still at a turn
func _sway() -> float:
	var phase := fposmod(_shot_time / SWAY.y, 1.0)
	return SWAY.x * (4.0 * absf(phase - 0.5) - 1.0)

func _walled(from: Vector3, to: Vector3) -> bool:
	return not get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, 1)).is_empty()

# The height of whatever the map has under a point (ground, pier, roof), or -INF over nothing
func _ground_y(at: Vector3) -> float:
	var hit := get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3.UP * 3.0, at + Vector3.DOWN * 30.0, 1))
	return hit.position.y if not hit.is_empty() else -INF

# Pulls a camera spot in front of any wall between it and `from`
func _clear(from: Vector3, to: Vector3) -> Vector3:
	var hit := get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, 1))
	if hit.is_empty():
		return to
	var d := from.distance_to(hit.position)
	return from + (to - from).normalized() * maxf(0.3, d - CLEARANCE)

## Where a world point lands on the screen, and whether it can be seen there: {on_screen, occluded, px}
func sees(point: Vector3) -> Dictionary:
	var view := Rect2(Vector2.ZERO, get_viewport().get_visible_rect().size)
	var behind := is_position_behind(point)
	var px := unproject_position(point)
	var hit := get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(global_position, point, 1))
	return {"on_screen": not behind and view.grow(-4.0).has_point(px), "occluded": not hit.is_empty(), "px": [px.x, px.y], "view": [view.size.x, view.size.y]}
