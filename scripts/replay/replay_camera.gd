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
const CROWD_HOLD: float = 0.11 # the eye lens lets the hero's head leave the frame rather than turn to a view a unit fills over this share
const BODY_RADIUS: float = 0.35
const FIT_SHARE: float = 0.75 # a kill's hero and victim are aimed inside this share of the field of view
const SWAY: Vector2 = Vector2(0.12, 10.0) # the slow side-to-side sway round the hero: radians each way, seconds a cycle
const CRANE_RATE: float = 0.25 # m/s the lens rises over a fallen hero
const ORBIT_RATE: float = 0.35 # rad/s round the hero
const ORBIT_UP: float = 0.55 # the orbit's lens height over the hero's feet: a low angle
const DRONE_FROM: Vector2 = Vector2(5.0, 3.5) # distance back and height at the start of the pull-back
const DRONE_TO: Vector2 = Vector2(14.0, 10.0) # ... and at its end
const DRONE_SECONDS: float = 9.0
const KEEP_SHARE: float = 0.6 # a spot a wall cuts to under this share of its wanted reach is blocked: pick another side
const HERO_GAP_M: float = 0.75 # ... and so is a lens nearer the hero's body than this
const HOLD_SHARE: float = 0.76 # the hero's box stays inside this share of the frame (the gate's limit: the middle 80 %)
const SIDE_CUT_ANGLE: float = 1.92 # radians round the hero (110 degrees): a spot further round than this, behind a wall, is reached by a cut
const SIDE_CUT_GAP: float = 1.0 # seconds between two such cuts, at least
const CUT_HOLD: float = 0.5 # seconds the lens keeps its place by the hero after any cut (to the far side, to the victim, back): no new side unless this one is walled
const WIDE_FOV: Vector2 = Vector2(110.0, 100.0) # [a vertical frame, a landscape one] the widest a squeezed lens opens to keep the hero's box inside HOLD_SHARE
const SIZE_AIM := {"follow": 0.135, "eye": 0.0, "orbit": 0.135, "drone": 0.085} # the hero's body is at least this share of the frame height (the gate's limits: 12 %, drone 8 %; eye has none)
const VICTIM_SHARE: float = 0.95 # a two-shot has the victim inside this share of the frame
const SIDE_RELEASE: float = 0.4 # seconds the style's own spot must be good again before the lens goes back to it
const SIDE_RETRY: float = 0.5 # seconds between two searches for a spot that was not there
const SIDE_REACH: Vector2 = Vector2(1.0, 9.0) # a picked side is this near and this far from the hero's chest
const STEP_MAX_M: float = 1.5 # the lens never moves further than this in one frame, except on a cut
const CUT_WINDOW: Vector2 = Vector2(0.3, 1.0) # a kill with no two-shot: the lens cuts to the victim this long before the kill, and stays this long after it
const CUT_LATEST: float = 0.5 # a two-shot that loses the victim up to this long after the kill cuts to it too (it holds to the window's end: no flicker)
const CUT_AHEAD_M: float = 0.6 # the cut's lens is this far in front of the hero's head: a point-of-view shot
const CUT_LIFTS: Array[float] = [0.05, 0.6, 1.2, 2.0, 3.0] # ... and this far over it: the first height that sees the victim clear of walls and units
const CUT_VICTIM_SHARE: float = 0.14 # the cut zooms in until the victim's body is this share of the frame height
const CUT_FOV_MIN: float = 20.0 # ... but never past this field of view (degrees)
const CUT_PUSH: float = 0.25 # m/s the cut's lens drifts forward: never a frozen frame
## The hero's box per style, [low, high] over the feet and a half width: what the view holds inside HOLD_SHARE
const HERO_BOX := {"follow": [1.0, 1.85, 0.3], "eye": [1.5, 1.5, 0.0], "orbit": [0.0, 1.85, 0.35], "drone": [0.0, 1.85, 0.35]}
const BODY_HEIGHT: float = 1.85
## Field of view per style: [vertical frame, landscape frame]
const FOV := {"follow": [70.0, 56.0], "eye": [78.0, 64.0], "orbit": [66.0, 54.0], "drone": [60.0, 50.0]}

var replay: ReplayPlayer = null
var hero_id: int = -1
var kills: Array = [] # [t, victim id, headshot]
var wide: Array = [] # [t0, t1, flag index]
var flags: Array = [] # flag positions
var vertical: bool = true
var style: String = "follow"
var asked_style: String = "follow" # the lens the caller chose; `style` is the lens that films (a drone under a roof films as "follow")
var shot: String = "follow"
var side_pick: bool = false ## the lens left the style's own spot for an open side (a wall cut the spot short)
var side_cut: bool = false ## this frame the lens cut to the far side of the hero (a wall blocked the way round): not a glide
var two_shot: bool = false ## at a kill: the hero and the victim are both in the frame
var victim_cut: bool = false ## at a kill with no two-shot: the lens has cut to the victim, seen from the hero's head (`shot` reads "victim")
var hero_seen_at: float = -INF ## the replay time at which the director's own lens last showed the hero (never set inside a cut to the victim)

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
var _feet := Vector3.ZERO
var _box_points: Array[Vector3] = []
var _sides: Array = [] # [cost, turn, rise, reach scale], the best first
var _side_arm := Vector3.ZERO # the picked side, from the hero's chest
var _side_good: float = 0.0
var _side_retry: float = 0.0
var _ball: SphereShape3D = null
var _size_aim: float = 0.135
var _own_fov: float = 70.0
var _wide_fov: float = 70.0
var _side_cut_ago: float = INF
var _hold_left: float = 0.0 # of CUT_HOLD
var _was_victim_cut: bool = false
var _hero_vel := Vector3.ZERO
var _cut_kill: float = -INF # the time of the kill the lens last cut to
var _cut_time: float = 0.0
var _cut_lift: int = 0
var _cut_eye := Vector3.ZERO

func setup(player: ReplayPlayer, plan: Dictionary, flag_positions: Array, is_vertical: bool, camera_style: String = "follow") -> void:
	replay = player
	hero_id = int(plan["hero"])
	kills = plan["kills"]
	wide = plan["wide"]
	flags = flag_positions
	vertical = is_vertical
	asked_style = camera_style if camera_style in STYLES else "follow"
	near = 0.1
	victim_cut = false
	_cut_kill = -INF
	hero_seen_at = -INF
	_side_cut_ago = INF
	_hold_left = 0.0
	_was_victim_cut = false
	_hero_vel = Vector3.ZERO
	_use_style(asked_style)
	_sides.clear() # the sides tried when a wall blocks the style's spot: the nearest to the style first
	for turn: float in [0.0, 0.3, -0.3, 0.6, -0.6, 0.9, -0.9, 1.2, -1.2, 1.5, -1.5, 1.8, -1.8, 2.1, -2.1, 2.4, -2.4, 2.7, -2.7, PI]:
		for rise: float in [0.0, 0.3, 0.6, 0.9, -0.2]:
			for reach: float in [1.0, 1.5, 2.2, 3.2, 0.7, 5.0, 8.0]:
				_sides.append([absf(turn) + 1.2 * absf(rise) + 0.8 * absf(log(reach)), turn, rise, reach])
	_sides.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	side_pick = false

# The lens that films: its field of view, its hero box and its size aim. `asked_style` is what the caller chose.
func _use_style(lens: String) -> void:
	style = lens
	fov = FOV[style][0 if vertical else 1]
	_own_fov = fov
	_size_aim = SIZE_AIM[style]
	var box: Array = HERO_BOX[style]
	_box_points.clear()
	for y: float in ([box[0]] if box[0] == box[1] else [box[0], box[1]]):
		for x: float in ([0.0] if box[2] == 0.0 else [-box[2], box[2]]):
			for z: float in ([0.0] if box[2] == 0.0 else [-box[2], box[2]]):
				_box_points.append(Vector3(x, y, z))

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
	fov = _own_fov # a cut to the victim zooms: the director itself always works with the style's own lens
	_shot_time += delta
	for w: Array in wide:
		if t >= float(w[0]) and t <= float(w[1]):
			_end_cut()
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
	_hero_vel = (hero.global_position - _hero_at) / delta if _primed and delta > 0.0 else Vector3.ZERO
	_hero_at = hero.global_position
	var from := _pos
	var cut := not _primed
	var feet := hero.global_position
	_feet = feet
	if cut and asked_style == "drone": # a shot starts: the drone never flies with a roof or a ceiling between the hero and its height
		var lens := "follow" if _walled(feet + Vector3.UP * 1.9, feet + Vector3.UP * DRONE_TO.y) else "drone"
		if lens != style:
			_use_style(lens)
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
	var spot := Vector3.ZERO # the style's spot before any wall
	var settled := Vector3.ZERO # ... and with no intro: what a side pick turns round the hero
	var kept := 1.0 # the share of the spot's reach a wall left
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
			spot = feet + Vector3(sin(_orbit_angle), 0.0, cos(_orbit_angle)) * radius + Vector3.UP * ORBIT_UP
			settled = spot
			want = _clear(chest, spot)
			kept = want.distance_to(chest) / maxf(0.01, spot.distance_to(chest))
			look = chest.lerp(victim_at, 0.35 * w) if w > 0.0 else chest
		"drone":
			var to := flat if w > 0.0 else Vector3(aim.x, 0.0, aim.z).normalized()
			_drone_dir = _drone_dir.slerp(to, 1.0 - exp(-1.5 * delta)) if _primed and _drone_dir.angle_to(to) < PI - 0.05 else to
			var s := smoothstep(0.0, DRONE_SECONDS, _shot_time)
			var across := _drone_dir.cross(Vector3.UP).normalized() * 1.2
			spot = feet - _drone_dir * lerpf(DRONE_FROM.x, DRONE_TO.x, s) + across + Vector3.UP * lerpf(DRONE_FROM.y, DRONE_TO.y, s)
			while s > 0.0 and _hero_size(spot, chest - spot) < _size_aim: # the pull-back ends where the hero would get too small
				s = maxf(0.0, s - 0.02)
				spot = feet - _drone_dir * lerpf(DRONE_FROM.x, DRONE_TO.x, s) + across + Vector3.UP * lerpf(DRONE_FROM.y, DRONE_TO.y, s)
			settled = spot
			want = _clear(chest, spot)
			kept = want.distance_to(chest) / maxf(0.01, spot.distance_to(chest))
			look = chest.lerp(victim_at, 0.35 * w) if w > 0.0 else chest + _drone_dir * 4.0
			rates = Vector2(2.5, 4.0)
		_: # follow and eye: over the shoulder, eye closer and quicker
			var reach := 0.0
			if _intro_left > 0.0:
				reach = INTRO_REACH * pow(_intro_left / _intro_total, 2.0) # eased out: fast at first, settling at the end
				_intro_left = maxf(0.0, _intro_left - delta)
			var lift := 0.12 if style == "eye" else 0.25
			spot = head - flat * back() * (1.0 + reach) + right * side() + Vector3.UP * (lift + 2.0 * reach)
			settled = head - flat * back() + right * side() + Vector3.UP * lift
			want = _clear(head, spot)
			kept = want.distance_to(head) / maxf(0.01, spot.distance_to(head))
			look = head + look_dir * 10.0
			if style == "eye":
				rates = Vector2(9.0, 10.0)
	if style != "orbit": # never a frozen frame: the lens sways slowly round the hero at a constant speed
		var swayed := chest + (want - chest).rotated(Vector3.UP, _sway())
		want = _clear(chest, swayed)
		kept = minf(kept, want.distance_to(chest) / maxf(0.01, swayed.distance_to(chest)))
	var must_see: Array = [hero_probe(hero), victim_at] if w > 0.5 else []
	# The eye lens stays at the hero's head: it never backs off or climbs for a two-shot (it rose 9.5 m over a hero with
	# his back to a wall and a victim 30 m off). Where its own view does not show the victim, the cut to the victim does.
	if not must_see.is_empty() and style != "eye":
		want = _fit(want, look, must_see, chest, FIT_SHARE, 1.5)
	if hero.health_component.is_dead and _primed:
		want = _clear(chest, _pos + Vector3.UP * CRANE_RATE * delta) # the hero fell: crane slowly up over the body
		look = feet + Vector3.UP * 0.4
	two_shot = false
	if not hero.health_component.is_dead:
		var directed := _direct(want, look, kept, settled - chest, chest, victim_at, not must_see.is_empty(), delta)
		want = directed[0]
		look = directed[1]
		two_shot = not must_see.is_empty() and directed[2] >= 2
		if not must_see.is_empty() and directed[2] < 2:
			must_see = [] # no spot shows both: the hero alone, and nothing below trades the hero for the victim
	var fixed := _unclutter(want, look, chest, must_see)
	want = fixed[0]
	look = fixed[1]
	var kp := 1.0 if not _primed or hero.health_component.is_dead else 1.0 - exp(-rates.x * delta) # the crane moves at its own pace
	var kl := 1.0 if not _primed else 1.0 - exp(-rates.y * delta)
	side_cut = false
	_side_cut_ago += delta
	if _primed and not cut and not hero.health_component.is_dead and _side_cut_ago >= SIDE_CUT_GAP:
		# The new spot is on the far side of the hero and a wall blocks the way round: a glide would whip past the
		# body (11 m in 0.2 s under the porch roof, 1 m from the hero). An editor cuts there, and so does the lens.
		var a := Vector3(from.x - chest.x, 0.0, from.z - chest.z)
		var b := Vector3(want.x - chest.x, 0.0, want.z - chest.z)
		var near := Geometry3D.get_closest_point_to_segment(chest, from, want) - chest
		near.y = 0.0
		var round := chest + near.normalized() * minf(a.length(), b.length()) # the way round the hero passes here
		if a.length() > 1.5 and b.length() > 1.5 and a.angle_to(b) > SIDE_CUT_ANGLE and near.length() > 0.01 \
				and (_walled(chest, round) or (ReplayWorld.extent().has_point(Vector2(feet.x, feet.z)) and not ReplayWorld.extent().has_point(Vector2(round.x, round.z)))):
			cut = true
			side_cut = true
			_side_cut_ago = 0.0
			_hold_left = CUT_HOLD
			kp = 1.0
			kl = 1.0
	_primed = true
	_pos = _pos.lerp(want, kp)
	_look = _look.lerp(look, kl)
	var alive := not hero.health_component.is_dead
	if alive and not cut:
		var least := minf(from.distance_to(chest), want.distance_to(chest)) # a glide to another side arcs round the hero
		if _pos.distance_to(chest) < least and _pos.distance_to(chest) > 0.05:
			_pos = chest + (_pos - chest).normalized() * least
	if not must_see.is_empty() and alive and not side_pick and style != "eye": # a picked side is a rated spot: the lens glides to it, nothing backs it off
		_pos = _fit(_pos, _look, must_see, chest, 0.95, 0.3, 2) # the smoothed camera lags its target; two steps a frame: no jump
	_pos.y = maxf(_pos.y, _ground_y(_pos, chest) + GROUND_CLEARANCE) # a low or swinging lens never dips into a slope
	_pos = _clear(chest, _pos) # nor does the glide between two clear spots cut through a wall (a round tower)
	fixed = _unclutter(_pos, _look, chest, must_see) # ... and never runs into a unit on the way
	_pos = fixed[0]
	_look = fixed[1]
	if alive:
		_pos = _round_hero(_pos, 0.55) # never inside the hero's body
	if not cut and _pos.distance_to(from) > STEP_MAX_M: # only a cut moves the lens further in one frame
		_pos = _clear(chest, from + (_pos - from).normalized() * STEP_MAX_M)
		if _pos.distance_to(from) > STEP_MAX_M: # a wall cut the step short, far from where the lens was: go there a step at a time
			var part := from + (_pos - from).normalized() * STEP_MAX_M
			if not _walled(chest, part) and not _tight(part, 0.15):
				_pos = part
			elif not _walled(chest, from) and not _tight(from, 0.15):
				_pos = from # no clear step that way: the lens waits a frame where it stands, it never jumps
	var play := ReplayWorld.extent()
	if play.has_point(Vector2(feet.x, feet.z)): # the lens never leaves the map its hero stands on
		_pos.x = clampf(_pos.x, play.position.x + 0.05, play.end.x - 0.05)
		_pos.z = clampf(_pos.z, play.position.y + 0.05, play.end.y - 0.05)
	_pos.y = maxf(_pos.y, _ground_y(_pos, chest) + GROUND_CLEARANCE) # the last moves (round a unit, round the hero, the step limit) can end over a higher step
	global_position = _pos
	var view := _hold(_pos, _look) if alive else _look
	if style == "eye" and must_see.is_empty() and view != _look and _pos.distance_to(_look) > 0.1:
		# a mate walks through the hero: the lifted lens, turned down to hold the head, would show the mate filling the
		# frame (17 to 22 % on seed 7; the clip gate's limit is 15 %). The close lens keeps its own view for those frames.
		# Only a unit on its feet does that: a body on the ground 3 m off filled the held view and the head left the frame.
		var held: float = crowding(_pos, Basis.looking_at((view - _pos).normalized(), Vector3.UP), true)["share"]
		if held > CROWD_HOLD and crowding(_pos, Basis.looking_at((_look - _pos).normalized(), Vector3.UP), true)["share"] < held:
			view = _look
	_wide_fov = _own_fov
	if alive and _pos.distance_to(view) > 0.05:
		# squeezed between the hero and a wall, the lens is too near for the hero's box: it widens, it never crops the hero
		var edge := _hero_edge(_pos, view - _pos)
		if edge > HOLD_SHARE and is_finite(edge):
			_wide_fov = minf(WIDE_FOV.x if vertical else WIDE_FOV.y, rad_to_deg(2.0 * atan(tan(deg_to_rad(_own_fov) * 0.5) * edge / HOLD_SHARE)))
	if _pos.distance_to(view) > 0.05:
		look_at(view, Vector3.UP)
	_cut_to_victim(t, delta, hero, feet + Vector3(0.0, 1.62, 0.0))
	if victim_cut != _was_victim_cut: # a cut to the victim or back from it: the director's lens holds its place too
		_hold_left = CUT_HOLD
	_was_victim_cut = victim_cut
	if not victim_cut:
		fov = _wide_fov
	if not victim_cut and sees(hero_probe(hero))["on_screen"]:
		hero_seen_at = t

# A kill replay shows the kill. When the lens the director placed (above) does not show the hero and the victim
# together in the CUT_WINDOW.x seconds before a kill, the view cuts to the victim, seen from the hero's head, and
# stays on it until CUT_WINDOW.y seconds after the kill (or the next kill's window). The director's own lens keeps
# running underneath: the cut back is to where it stands by then. A cut is not a move of the lens.
func _cut_to_victim(t: float, delta: float, hero: BaseCharacter, eye: Vector3) -> void:
	var alive := not hero.health_component.is_dead
	var mine: Array = [] # the kill the cut is on: it holds to the end of its window
	if victim_cut:
		for k: Array in kills:
			if float(k[0]) == _cut_kill and t - _cut_kill <= CUT_WINDOW.y:
				mine = k
	var due: Array = [] # the kill the frame must show now: the next one, else the one just made
	for k: Array in kills:
		var dt := float(k[0]) - t
		if dt >= -CUT_LATEST and dt <= CUT_WINDOW.x + 0.02:
			due = k
	if not due.is_empty() and not (victim_cut and float(due[0]) == _cut_kill):
		var due_body := replay.puppet(int(due[1]))
		var seen := sees(due_body.global_position + Vector3(0.0, 0.9, 0.0)) if due_body else {}
		# "shown" is well inside the frame (4 % from its edge, at the body's middle): a body that slides out is cut to before it is gone
		if due_body == null or not alive or (seen["on_screen"] and not seen["occluded"] and _inside(sees(due_body.global_position + Vector3(0.0, 0.8, 0.0)), 0.04) and sees(hero_probe(hero))["on_screen"]):
			if float(due[0]) >= t - 0.0001:
				mine = [] # the director's lens shows the next kill (or nothing can): the cut to the last victim ends
		else:
			mine = due
			_end_cut()
			_cut_kill = float(due[0])
			_cut_time = 0.0
			_cut_lift = 0
	var body: BaseCharacter = replay.puppet(int(mine[1])) if not mine.is_empty() else null
	if body == null:
		_end_cut()
		return
	var victim_at := body.global_position + Vector3(0.0, 0.9, 0.0)
	if alive or not victim_cut:
		_cut_eye = eye # a hero who falls during the cut: the lens stays where the head was
	var to := victim_at - _cut_eye
	var ahead := Vector3(to.x, 0.0, to.z)
	var zoom := clampf(rad_to_deg(2.0 * atan(BODY_HEIGHT / (2.0 * maxf(0.5, to.length()) * CUT_VICTIM_SHARE))), CUT_FOV_MIN, _own_fov)
	var best := Vector3.INF
	var best_bad := INF
	fov = zoom
	for i in range(_cut_lift, CUT_LIFTS.size() if ahead.length() > 0.5 else 0): # the lens only ever rises during a cut: no hunting up and down
		var at := _clear(_cut_eye, _cut_eye + ahead.normalized() * (CUT_AHEAD_M + CUT_PUSH * _cut_time) + Vector3.UP * CUT_LIFTS[i])
		if _walled(at, victim_at) or _tight(at, 0.15) or at.distance_to(victim_at) < 0.5:
			continue
		var c := crowding(at, Basis.looking_at((victim_at - at).normalized(), Vector3.UP))
		var bad: float = maxf(0.0, c["share"] - CROWD_AIM) + maxf(0.0, UNIT_GAP_AIM - c["gap"])
		if bad < best_bad:
			best = at
			best_bad = bad
			_cut_lift = i
		if bad <= 0.0:
			break
	if not best.is_finite(): # no line from the hero's head to the victim (a kill over a wall): the director's lens stays
		fov = _own_fov
		victim_cut = false
		return
	victim_cut = true
	two_shot = false
	shot = "victim"
	_cut_time += delta
	global_position = best
	look_at(victim_at, Vector3.UP)

func _end_cut() -> void:
	if victim_cut:
		fov = _own_fov
	victim_cut = false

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
func _fit(want: Vector3, look: Vector3, points: Array, anchor: Vector3, share: float, step: float, steps: int = 16) -> Vector3:
	var at := want
	for i in steps:
		if (look - at).length() < 0.1 or _fits(at, look, points, share):
			return at
		var next := _clear(anchor, at + (at - look).normalized() * step + Vector3.UP * step * 0.25)
		if _hero_size(next, look - next) < _size_aim or next.distance_to(at) < step * 0.5:
			return at # no further: the hero would get too small, or a wall is behind the lens (the director looks for another side)
		at = next
	return at

# ---- the hero is never lost: the open side, the held view ----

static func _flat(v: Vector3) -> float:
	return Vector2(v.x, v.z).length()

## How far out the hero's box reaches in a view from `at` along `dir`: 0 = the middle, 1 = the edge, INF = behind
func _hero_edge(at: Vector3, dir: Vector3) -> float:
	if dir.length() < 0.01 or absf(dir.normalized().y) > 0.995:
		return INF
	var size := get_viewport().get_visible_rect().size
	var tan_v := tan(deg_to_rad(fov) * 0.5)
	var tan_h := tan_v * size.x / maxf(1.0, size.y)
	var inverse := Basis.looking_at(dir.normalized(), Vector3.UP).inverse()
	var edge := 0.0
	for p in _box_points:
		var local := inverse * (_feet + p - at)
		if local.z > -0.1:
			return INF
		edge = maxf(edge, maxf(absf(local.x / -local.z) / tan_h, absf(local.y / -local.z) / tan_v))
	return edge

## The hero's body as a share of the frame height, in a view from `at` along `dir` (0 = behind the lens)
func _hero_size(at: Vector3, dir: Vector3) -> float:
	if dir.length() < 0.01 or absf(dir.normalized().y) > 0.995:
		return 0.0
	var inverse := Basis.looking_at(dir.normalized(), Vector3.UP).inverse()
	var low := inverse * (_feet - at)
	var high := inverse * (_feet + Vector3.UP * BODY_HEIGHT - at)
	if low.z > -0.1 or high.z > -0.1:
		return 0.0
	return absf(high.y / -high.z - low.y / -low.z) / (2.0 * tan(deg_to_rad(fov) * 0.5))

func _box_centre() -> Vector3:
	var box: Array = HERO_BOX[style]
	_box_points.clear()
	for y: float in ([box[0]] if box[0] == box[1] else [box[0], box[1]]):
		for x: float in ([0.0] if box[2] == 0.0 else [-box[2], box[2]]):
			for z: float in ([0.0] if box[2] == 0.0 else [-box[2], box[2]]):
				_box_points.append(Vector3(x, y, z))
	return _feet + Vector3.UP * (float(box[0]) + float(box[1])) * 0.5

## The view from `at` towards `look`, turned onto the hero by as little as keeps the hero's box inside HOLD_SHARE.
## Returns the point to look at (`look` itself when the box is inside already).
func _hold(at: Vector3, look: Vector3) -> Vector3:
	var d0 := look - at
	if d0.length() < 0.05:
		return look
	d0 = d0.normalized()
	if _hero_edge(at, d0) <= HOLD_SHARE:
		return look
	var dh := (_box_centre() - at).normalized()
	var far := maxf(1.0, at.distance_to(look))
	if d0.angle_to(dh) > PI - 0.05:
		return at + dh * far
	var lo := 0.0
	var hi := 1.0
	for i in 7:
		var mid := (lo + hi) * 0.5
		if _hero_edge(at, d0.slerp(dh, mid)) <= HOLD_SHARE:
			hi = mid
		else:
			lo = mid
	return at + d0.slerp(dh, hi) * far

## What a lens at `at`, looking towards `toward`, shows: [grade, the point to look at]. 0 = it loses the hero (a wall
## between, in the hero's body, the box too large for the frame, the hero too small), 1 = the hero, 2 = the hero and
## the victim (at a kill only).
func _rate(at: Vector3, toward: Vector3, chest: Vector3, victim_at: Vector3, kill: bool) -> Array:
	if _flat(at - _feet) < HERO_GAP_M and at.y < _feet.y + BODY_HEIGHT + 0.4:
		return [0, toward]
	if _walled(at, chest):
		return [0, toward]
	var aim := _hold(at, toward)
	if _hero_edge(at, aim - at) > HOLD_SHARE + 0.005 or _hero_size(at, aim - at) < _size_aim:
		return [0, aim]
	if kill and _fits(at, aim, [victim_at], VICTIM_SHARE):
		return [2, aim]
	return [1, aim]

# Where a picked side puts the lens: the arm from the chest, swayed, in front of any wall and over the ground.
# INF when a wall leaves under `least` of the arm.
func _side_at(chest: Vector3, arm: Vector3, sway: float, least: float, wall_gap: float = CLEARANCE) -> Vector3:
	var at := _clear(chest, chest + arm.rotated(Vector3.UP, sway))
	if at.distance_to(chest) < least * arm.length():
		return Vector3.INF
	at.y = maxf(at.y, _ground_y(at, chest) + GROUND_CLEARANCE)
	return Vector3.INF if _tight(at, wall_gap) else at

# True when a wall is nearer than the clearance on any side of `at` (the ray of _clear only looks along the arm: a
# spot beside a wall the arm runs along would sit centimetres from it)
func _tight(at: Vector3, gap: float) -> bool:
	if _ball == null:
		_ball = SphereShape3D.new()
	_ball.radius = gap
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = _ball
	q.transform = Transform3D(Basis(), at)
	q.collision_mask = 1
	return not get_world_3d().direct_space_state.intersect_shape(q, 1).is_empty()

## The director's choice for this frame: the style's own spot while it shows the hero (and, at a kill, the victim);
## else an open side. Returns [position, look, grade (see _rate)].
func _direct(want: Vector3, look: Vector3, kept: float, arm: Vector3, chest: Vector3, victim_at: Vector3, kill: bool, delta: float) -> Array:
	var need := 2 if kill and style != "eye" else 1
	var toward := victim_at if kill else look
	var own: Array = _rate(want, look, chest, victim_at, kill) if kept >= KEEP_SHARE else [0, look]
	_side_good = _side_good + delta if own[0] >= need else 0.0
	_side_retry -= delta
	_hold_left -= delta
	var held := _hold_left > 0.0 # after a cut the lens keeps the place it has: the search waits, unless that place is walled or shows no hero
	if held and not side_pick and own[0] >= 1:
		return [want, look, own[0]]
	if own[0] >= need and (not side_pick or _side_good >= SIDE_RELEASE) and not held:
		side_pick = false
		return [want, look, own[0]]
	var side: Array = [0, want, look]
	if side_pick:
		var at := _side_at(chest, _side_arm, _sway(), KEEP_SHARE * 0.8, 0.15)
		if at.is_finite():
			var rated := _rate(at, toward, chest, victim_at, kill)
			side = [rated[0], at, rated[1]]
	if held and side[0] >= 1:
		return [side[1], side[2], side[0]]
	var have: int = maxi(own[0], side[0])
	if have < need and (_side_retry <= 0.0 or have == 0): # with the hero lost the search never waits
		var found := _search(arm, chest, toward, victim_at, kill, need, have)
		if found[0] > have:
			side_pick = true
			_side_arm = found[1]
			var at := _side_at(chest, _side_arm, _sway(), 0.0, 0.15)
			var rated := _rate(at, toward, chest, victim_at, kill)
			side = [maxi(rated[0], 1), at, rated[1]]
		if found[0] < need:
			_side_retry = SIDE_RETRY
	if side_pick and side[0] >= 1 and side[0] >= own[0]:
		return [side[1], side[2], side[0]]
	side_pick = false
	return [want, look, own[0]]

# Looks for an open side: the sides of _sides in order, the first that reaches grade `need`; failing that, the first
# of a grade over `have`. Returns [grade, arm from the chest] ([0, ...] = none).
func _search(arm: Vector3, chest: Vector3, toward: Vector3, victim_at: Vector3, kill: bool, need: int, have: int) -> Array:
	var best: Array = [0, Vector3.ZERO]
	var reach := arm.length()
	var flat := Vector3(arm.x, 0.0, arm.z)
	if reach < 0.1 or flat.length() < 0.01:
		return best
	flat = flat.normalized()
	var rise0 := asin(clampf(arm.y / reach, -1.0, 1.0))
	var sway := _sway()
	var seen := {}
	var ahead := _hero_vel * CUT_HOLD
	for s: Array in _sides:
		var rise := clampf(rise0 + float(s[2]), -0.3, 1.2)
		var length := clampf(reach * float(s[3]), SIDE_REACH.x, SIDE_REACH.y)
		var key := Vector3i(roundi(float(s[1]) * 100.0), roundi(rise * 100.0), roundi(length * 20.0))
		if seen.has(key):
			continue
		seen[key] = true
		var cand := (flat * cos(rise) + Vector3.UP * sin(rise)).rotated(Vector3.UP, float(s[1])) * length
		var at := _side_at(chest, cand, sway, KEEP_SHARE)
		if not at.is_finite() or (kill and at.distance_to(victim_at) < 1.6):
			continue
		if ahead.length() > 0.25 and (_walled(chest + ahead, at + ahead) or _tight(at + ahead, CLEARANCE)):
			continue # the hero walks on: CUT_HOLD later a wall stands before this spot (a roof's edge over a door), and the lens would jump
		if best[0] > have and need == 2 and (_box_centre() - at).angle_to(victim_at - at) > deg_to_rad(fov) * 1.1:
			continue # too far apart for any frame: no two-shot from here, and a lesser spot is in hand
		var grade: int = _rate(at, toward, chest, victim_at, kill)[0]
		if grade > best[0] and grade > have:
			best = [grade, (at - chest).rotated(Vector3.UP, -sway)]
			if grade >= need:
				break
	return best

# Keeps the lens at least `least` metres (flat) from the hero's body axis, at the body's height
func _round_hero(at: Vector3, least: float) -> Vector3:
	var off := Vector3(at.x - _feet.x, 0.0, at.z - _feet.z)
	if off.length() >= least or at.y > _feet.y + BODY_HEIGHT + 0.4 or at.y < _feet.y - 0.4:
		return at
	off = off.normalized() if off.length() > 0.01 else Vector3(sin(rotation.y), 0.0, cos(rotation.y))
	var axis := Vector3(_feet.x, at.y, _feet.z)
	for turn: float in [0.0, 0.5, -0.5, 1.0, -1.0, 1.6, -1.6, 2.4, -2.4, PI]: # the hero's back is to a wall: the nearest side in no wall
		var out := axis + off.rotated(Vector3.UP, turn) * least
		if not _walled(axis, out) and not _tight(out, 0.2):
			return out
	return Vector3(at.x, _feet.y + BODY_HEIGHT + 0.45, at.z) # walled in all round: over the head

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
func crowding(at: Vector3 = Vector3.INF, basis: Basis = Basis(), standing_only: bool = false) -> Dictionary:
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
		if lying and standing_only:
			continue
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

func _uncrowded(at: Vector3, look: Vector3, must_see: Array, moved: bool = false) -> float:
	if at.distance_to(look) < 0.1:
		return INF
	var basis := Basis.looking_at((look - at).normalized(), Vector3.UP)
	var c := crowding(at, basis)
	var hero := replay.puppet(hero_id)
	if style == "eye" and hero and not hero.health_component.is_dead: # the close lens is judged on the view it will really show:
		var aim := _hold(at, look) # ... held on the hero's head, unless a unit fills that view (see _follow)
		if aim != look and at.distance_to(aim) > 0.1:
			var held := crowding(at, Basis.looking_at((aim - at).normalized(), Vector3.UP))
			if not (must_see.is_empty() and held["share"] > CROWD_HOLD and c["share"] < held["share"]):
				c = held
	var bad: float = maxf(0.0, c["share"] - CROWD_AIM) + maxf(0.0, UNIT_GAP_AIM - c["gap"]) + (1.0 if c["blocker"] != "" else 0.0)
	# a wall between the lens and the hero, or (at a kill) the victim
	for p in ([hero_probe(hero)] if hero and must_see.is_empty() else []) + must_see:
		if _walled(at, p):
			bad += 1.0
	if not must_see.is_empty() and not _fits(at, look, must_see, 0.98):
		bad += 2.0 # the moving lens may not put the kill's hero or victim off screen
	if moved and hero and not hero.health_component.is_dead: # only for a spot the lens would move to: it never starts a move
		var aim := _hold(at, look)
		if _hero_edge(at, aim - at) > HOLD_SHARE + 0.005 or _hero_size(at, aim - at) < _size_aim:
			bad += 3.0 # nor may it lose the hero: too near for the frame, or too far to be seen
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
		c.y = maxf(c.y, _ground_y(c, anchor) + GROUND_CLEARANCE)
		for l in looks:
			var bad := _uncrowded(c, l, must_see, true) + (0.001 if l != look else 0.0)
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
func _ground_y(at: Vector3, seen_from: Vector3) -> float: # a point in the open under a roof stands on what is under it, never on the roof
	var space := get_world_3d().direct_space_state
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3.UP * 3.0, at + Vector3.DOWN * 30.0, 1))
	if hit.is_empty():
		return -INF
	if hit.position.y > at.y + 0.05 and not _walled(seen_from, at):
		var under := space.intersect_ray(PhysicsRayQueryParameters3D.create(at, at + Vector3.DOWN * 30.0, 1))
		return under.position.y if not under.is_empty() else -INF
	return hit.position.y

# Pulls a camera spot in front of any wall between it and `from`
func _clear(from: Vector3, to: Vector3) -> Vector3:
	var hit := get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, 1))
	if hit.is_empty():
		return to
	var d := from.distance_to(hit.position)
	return from + (to - from).normalized() * maxf(0.3, d - CLEARANCE)

func _inside(seen: Dictionary, margin: float) -> bool:
	var px: Array = seen["px"]
	var view: Array = seen["view"]
	return seen["on_screen"] and absf(float(px[0]) / maxf(1.0, view[0]) * 2.0 - 1.0) <= 1.0 - margin and absf(float(px[1]) / maxf(1.0, view[1]) * 2.0 - 1.0) <= 1.0 - margin

## Where a world point lands on the screen, and whether it can be seen there: {on_screen, occluded, px}
func sees(point: Vector3) -> Dictionary:
	var view := Rect2(Vector2.ZERO, get_viewport().get_visible_rect().size)
	var behind := is_position_behind(point)
	var px := unproject_position(point)
	var hit := get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(global_position, point, 1))
	return {"on_screen": not behind and view.grow(-4.0).has_point(px), "occluded": not hit.is_empty(), "px": [px.x, px.y], "view": [view.size.x, view.size.y]}
