extends "res://tests/lib/test_case.gd"
# Lane deadeye, the brief's check "What the human sees": the share of spots that are NEW information to the seat.
# The classing is lane rolecheck's (tools/rolecheck/look_spot.gd, its base number: 39-45 % were seen already); this
# file counts only, so it runs headless, and it names no class the base lacks: the same file runs on the base tree.
#
#   timeout 900 godot --headless --fixed-fps 60 --path . --script tools/deadeye/look_mark.gd -- map=cove seed=3 seconds=240
#
# The Player rides along a blue bot (the seat) as a ghost, as in look_spot. Every new spot of a foe for blue is classed
# against the seat's view (a 75 deg camera at 16:9 = +-53.7 deg, a clear sight line to the chest):
#   seen   in the view with a clear line in the 1.5 s before: the human had him already
#   cover  in the view's cone, the line blocked: the outline shows him something new
#   out    outside the cone: the edge arrow (and the minimap) shows him something new
# NEW = cover + out. Printed for all spots, for the spots a Deadeye made (`by` wears the role `lookout`), for the
# seat's own, and for the Spyglass Marks alone (`mark`).
# seat=deadeye rides the first blue Deadeye bot (a human who plays the role); the default is the first blue bot.

const SEE_BEFORE := 1.5
const HALF_FOV_H := 53.7

var _seat: BaseCharacter = null
var _ghost: Player = null
var _seen := {}
var _prev := {}
var _count := {"all": {"seen": 0, "cover": 0, "out": 0}, "deadeye": {"seen": 0, "cover": 0, "out": 0}, "own": {"seen": 0, "cover": 0, "out": 0},
	"mark": {"seen": 0, "cover": 0, "out": 0}} # mark: the spot is a Spyglass Mark (the board holds a mark with the same expiry; none on the base)

func run() -> void:
	timeout_sec = 1500.0
	var limit_s: float = arg("seconds", 240.0)
	if float(arg("hunt", 0.0)) > 0.0:
		DeadeyeBot.HUNT_WITHIN_M = float(arg("hunt", 0.0)) # a sweep: the Corsair bots' hunt range of this run (scripts/roles/deadeye_bot.gd)
	await boot(int(arg("seed", 3)))
	_ghost = player()
	var want_deadeye: bool = str(arg("seat", "first")) == "deadeye"
	for c in characters():
		var u := c as BaseCharacter
		if u == _ghost or u.team != BaseCharacter.Team.BLUE:
			continue
		if _seat == null or (want_deadeye and _role(_seat) != &"lookout" and _role(u) == &"lookout"):
			_seat = u
	check("a blue bot to ride along and the Player as the ghost", _seat != null and _ghost != null)
	_ghost.collision_layer = 0
	_ghost.collision_mask = 0
	_ghost.set_physics_process(false)
	var board: SpotBoard = null
	var t := 0.0
	while t < limit_s:
		await physics_frame
		t += 1.0 / 60.0
		_ghost.global_position = _seat.global_position
		_ghost.rotation = Vector3(0.0, _seat.global_rotation.y, 0.0)
		_ghost.health_component.current_hp = _ghost.health_component.max_hp
		if board == null:
			board = get_first_node_in_group(SpotBoard.GROUP) as SpotBoard
		if int(Engine.get_physics_frames()) % 3 == 0:
			_view_tick(t)
		if board:
			_spot_tick(board, t)
	var out := {"map": str(MapRegistry.active().id), "seed": int(arg("seed", 3)), "seconds": snappedf(t, 0.1), "seat_role": str(_role(_seat))}
	for key: String in _count:
		var c: Dictionary = _count[key]
		var n: int = c.seen + c.cover + c.out
		out[key] = {"n": n, "seen": c.seen, "cover": c.cover, "out": c.out, "new_share": snappedf(float(c.cover + c.out) / maxf(1.0, n), 0.001)}
	print("LOOKMARK " + JSON.stringify(out))
	check("blue spotted foes in the run (the measure ran)", int(out.all.n) > 0, str(out.all.n))

func _role(u: Node) -> StringName:
	var state := Roles.state(u as BaseCharacter)
	return state.role.id if state and state.role else &""

func _in_view(foe: BaseCharacter) -> Dictionary:
	var eye := _seat.global_position + Vector3(0.0, BotBrain.EYE_HEIGHT, 0.0)
	var chest := foe.global_position + Vector3(0.0, 1.1, 0.0)
	var to := chest - eye
	var flat := Vector3(to.x, 0.0, to.z)
	var facing := -_seat.global_basis.z
	var cone := flat.length() > 0.1 and rad_to_deg(facing.angle_to(flat.normalized())) <= HALF_FOV_H
	var los := _seat.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(eye, chest, 1)).is_empty()
	return {"cone": cone, "los": los}

func _view_tick(t: float) -> void:
	if _seat.health_component.is_dead:
		return
	for c in characters():
		var foe := c as BaseCharacter
		if foe.team == _seat.team or foe.health_component.is_dead:
			continue
		var v := _in_view(foe)
		if v.cone and v.los:
			_seen[foe] = t

func _spot_tick(board: SpotBoard, t: float) -> void:
	for foe in board.spots.keys():
		if not is_instance_valid(foe):
			continue
		var exp_t: float = float((board.spots[foe] as Dictionary).get(BaseCharacter.Team.BLUE, -1.0))
		var was: float = float(_prev.get(foe, -1.0))
		_prev[foe] = exp_t
		if exp_t <= was + 0.01 or _seat.health_component.is_dead:
			continue
		var by: Variant = board.spotted_by.get(foe, null)
		var v := _in_view(foe as BaseCharacter)
		var cls := "seen" if t - float(_seen.get(foe, -INF)) <= SEE_BEFORE else ("cover" if v.cone else "out")
		_count.all[cls] += 1
		var marks: Variant = board.get(&"marks")
		if marks != null and absf(float(((marks as Dictionary).get(foe, {}) as Dictionary).get(BaseCharacter.Team.BLUE, -9.0)) - exp_t) < 0.001:
			_count.mark[cls] += 1
		if by != null and is_instance_valid(by) and _role(by) == &"lookout":
			_count.deadeye[cls] += 1
			if by == _seat:
				_count.own[cls] += 1
