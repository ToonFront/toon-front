extends "res://tests/lib/test_case.gd"
# Lane rolecheck, measure 3: what the human sees when blue spots a foe. Measures only; changes no gameplay file.
# A drawn run (a headless engine draws nothing): inside a headless mutter, like tools/snapshot_kits.gd:
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1486x868 --wayland-display rolecheck-look -- \
#     sh -c 'env -u WAYLAND_DISPLAY TF_NO_PUBLIC_SERVER=1 timeout 900 godot --display-driver x11 --resolution 1366x768 \
#       --fixed-fps 60 --path . --script tools/rolecheck/look_spot.gd -- map=cove seed=3 out=/abs/dir'
#
# The Player (the human's seat: the SpotBoard ring and the minimap draw only for it) rides along a blue bot as a
# ghost: no collision, no own physics, full health, the bot's position and yaw each frame. Each new spot of a foe for
# blue is classed against that bot's view (the 75 deg camera at 16:9 = +-53.7 deg, a clear sight line):
#   seen    the foe was in the view with a clear line in the 1.5 s before (the human had it already)
#   cover   in the view's cone, sight line blocked (behind cover: the ring shows him something new)
#   out     outside the view's cone (behind or beside: only the minimap or an edge cue can tell)
# A frame is shot 0.2 s after the spot (at most 3 a class), named spot_<k>_<src>_<class>_<dist>m.png, and a line
#   SPOTLOOK {src, class, dist, on_screen, screen_xy, seconds}
# tells where on the screen the foe is (unproject) and how long the spot lasts (its expiry on the board's clock).

const SEE_BEFORE := 1.5
const HALF_FOV_H := 53.7
const PER_CLASS := 3
const SHOT_DELAY := 0.2

var _seat: BaseCharacter = null
var _ghost: Player = null
var _seen := {} # foe -> last time in the seat's view
var _prev := {} # foe -> expiry for blue last frame
var _bell_rings := {}
var _flare_lit := {}
var _pending: Array = [] # [t_shoot, name]
var _count := {"seen": 0, "cover": 0, "out": 0}
var _lines: Array = []
var _k := 0

func run() -> void:
	timeout_sec = 900.0
	var out_dir: String = arg("out", ProjectSettings.globalize_path("res://.runs/look"))
	var limit_s: float = arg("seconds", 300.0)
	await boot(int(arg("seed", 3)))
	print("MAP ", MapRegistry.active().id)
	DirAccess.make_dir_recursive_absolute(out_dir)
	_ghost = player()
	for c in characters():
		var u := c as BaseCharacter
		if u != _ghost and u.team == BaseCharacter.Team.BLUE and _seat == null:
			_seat = u
	check("a blue bot to ride along and the Player as the ghost", _seat != null and _ghost != null)
	_ghost.collision_layer = 0
	_ghost.collision_mask = 0
	_ghost.set_physics_process(false)
	var board: SpotBoard = null
	var t := 0.0
	var spotted := 0
	while t < limit_s and (_count.seen < PER_CLASS or _count.cover < PER_CLASS or _count.out < PER_CLASS):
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
			spotted += _spot_tick(board, t)
		for p: Array in _pending.duplicate():
			if t >= float(p[0]):
				_pending.erase(p)
				var img := root.get_texture().get_image()
				img.save_png(out_dir.path_join(p[1]))
				print("FRAME ", out_dir.path_join(p[1]), " ", img.get_size())
	for line in _lines:
		print("SPOTLOOK ", JSON.stringify(line))
	print("LOOKSPOT " + JSON.stringify({"seconds": snappedf(t, 0.1), "spots_for_blue": spotted, "frames": _count}))
	check("blue spotted foes in the run (the measure ran)", spotted > 0, str(spotted))

func _in_view(foe: BaseCharacter) -> Dictionary:
	var eye := _seat.global_position + Vector3(0.0, BotBrain.EYE_HEIGHT, 0.0)
	var chest := foe.global_position + Vector3(0.0, 1.1, 0.0)
	var to := chest - eye
	var flat := Vector3(to.x, 0.0, to.z)
	var facing := -_seat.global_basis.z
	var cone := flat.length() > 0.1 and rad_to_deg(facing.angle_to(flat.normalized())) <= HALF_FOV_H
	var los := _seat.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(eye, chest, 1)).is_empty()
	return {"cone": cone, "los": los, "dist": to.length()}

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

func _spot_tick(board: SpotBoard, t: float) -> int:
	var rang := {}
	for bell in get_nodes_in_group(SignalBell.GROUP):
		var b := bell as SignalBell
		if b.team == BaseCharacter.Team.BLUE and b.rings > int(_bell_rings.get(b, 0)):
			_bell_rings[b] = b.rings
			rang[b.by] = true
	var lit := {}
	for fl in get_nodes_in_group(Flare.GROUP):
		var f := fl as Flare
		if f.team == BaseCharacter.Team.BLUE and f.lit and not _flare_lit.has(f):
			_flare_lit[f] = true
			lit[f.by] = true
	var n := 0
	for foe in board.spots.keys():
		if not is_instance_valid(foe):
			continue
		var exp_t: float = float((board.spots[foe] as Dictionary).get(BaseCharacter.Team.BLUE, -1.0))
		var was: float = float(_prev.get(foe, -1.0))
		_prev[foe] = exp_t
		if exp_t <= was + 0.01 or _seat.health_component.is_dead:
			continue
		n += 1
		var by: Variant = board.spotted_by.get(foe, null)
		var src := "flare" if lit.has(by) else "signal_bell" if rang.has(by) else "spyglass"
		var v := _in_view(foe as BaseCharacter)
		var cls := "seen" if t - float(_seen.get(foe, -INF)) <= SEE_BEFORE else ("cover" if v.cone else "out")
		var cam := root.get_viewport().get_camera_3d()
		var head := (foe as BaseCharacter).global_position + Vector3(0.0, 1.1, 0.0)
		var on_screen := false
		var xy := Vector2(-1, -1)
		if cam and not cam.is_position_behind(head):
			xy = cam.unproject_position(head)
			on_screen = Rect2(Vector2.ZERO, root.get_visible_rect().size).has_point(xy)
		_lines.append({"t": snappedf(t, 0.1), "src": src, "class": cls, "dist": snappedf(v.dist, 0.1), "on_screen": on_screen,
			"screen_xy": [roundi(xy.x), roundi(xy.y)], "seconds": snappedf(exp_t - board.clock, 0.1), "by_seat": by == _seat})
		if int(_count[cls]) < PER_CLASS:
			_count[cls] = int(_count[cls]) + 1
			_k += 1
			_pending.append([t + SHOT_DELAY, "spot_%02d_%s_%s_%dm.png" % [_k, src, cls, roundi(v.dist)]])
	return n
