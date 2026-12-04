extends "res://tests/lib/test_case.gd"
# Suite replaycam (lane replaycam): the replay camera always shows the hero and the victim, wherever they stand.
# Seed-free: every clip is a hand-made recording (a hero, a victim, one kill) played by the real ReplayPlayer and
# framed by the real ReplayCamera; no match is simulated and nothing is random.
#
# Placements (BRIEF 1): the hero BACKS metres from a wall (centre distance; a body's radius is 0.4 m, so 0.45 is the
# nearest place a unit can stand: main's ruling of 2026-11-27 put it in place of 0.20, where no unit can be), the victim in 8 headings (0 = straight away from the wall) at VICTIM_M metres.
# A heading whose line of fire a wall blocks cannot be a kill: it is skipped, and counted.
#   open    nothing near: the control. It passes on the old camera, which shows the bars fit what the lenses do.
#   wall    a 12 x 6 x 5 m building behind the hero, on flat ground
#   corner  two buildings in an L, the hero in the inside corner
#   roof    a wall behind and a porch roof 2.4 m over the ground
#   stair   the hero on a landing 2 m up with its back to a wall, a stair going down in front
#   walkin  the hero backs up to the wall during the clip (the lens must change sides while it films)
#   late    nothing near, the kill 9.5 s into the clip: the drone at the far end of its pull-back
#   hall    the real map: the four sides of DistrictHallWest, 0.42 m off the wall (the seed 7 kill at 32.6 s)
#   edge    the real map: the hero 1 m inside each edge of the play area, the victim inward
# Lenses: every style of ReplayCamera.STYLES in a vertical (1080 x 1920) and a landscape (1920 x 1080) frame.
#
# Bars, on projected frames (the lens's transform and field of view; no pixels are read):
#   hero    every frame: the hero's subject box (SUBJECT below) inside the middle 80 % of the frame, and the hero's
#           body at least 12 % of the frame height. On the old camera only the follow style holds this on open
#           ground: the eye style lets the head leave the frame at a kill, the orbit and the drone push the hero to
#           the edge to fit the victim, and the drone's pull-back ends with the hero at 8 to 10 %.
#   victim  the two-shot window (TWO_SHOT seconds round the kill): the victim inside the frame. A kill replay shows
#           the kill (2026-11-27): where a wall leaves no two-shot, the lens cuts to the victim
#           (ReplayCamera.victim_cut). Then: the victim in the frame with no wall before it in every frame of the
#           cut, and the hero in the frame in the second before the kill. The hero's bars do not apply in a cut,
#           and a cut is not a jump. `-- oracle=1` also reports where a near two-shot was possible (a count only).
#   clear   every frame: no wall, roof or prop on the ray from the lens to the hero's chest; the lens is not inside
#           a body, nor inside a wall
#   move    the lens never jumps more than 2 m between two frames, never goes under the ground or outside the map

const BACKS: Array[float] = [0.45, 0.4, 0.7, 1.0]
const VICTIM_M: Array[float] = [3.0, 10.0, 30.0]
const SHAPES := [[Vector2i(1080, 1920), true, "v"], [Vector2i(1920, 1080), false, "l"]]
const KILL_FIRST := 2.6 # the hero's kill, seconds into the clip; the clip ends 1 s after it
const KILL_LATE := 9.5
const TWO_SHOT := Vector2(-0.3, 0.5) # seconds round the kill: every style is on the victim (LOOKAHEAD.y .. LINGER)
const MIDDLE := 0.8
## The body is at least this share of the frame height, per lens (main's ruling 3, 2026-11-27: a lens keeps its designed
## look; the drone ends its pull-back at 8-10 %, the eye lens holds the head point only)
const MIN_HEIGHT := {"follow": 0.12, "eye": 0.0, "orbit": 0.12, "drone": 0.08}
const JUMP_M := 2.0
const HOLD_S := 0.5 # after any cut (to the far side, to the victim, back from the victim) the lens keeps its side this long (main's ruling 2 for agent 5)
const HOLD_TURN := 45.0 # degrees round the hero: a lens that turns more inside HOLD_S has changed its side
const HOLD_STEP_M := 0.5 # the lens's place by the hero steps no further in one frame inside HOLD_S (the sway and the glide stay under 0.1 m)
const GROUND_M := 0.2
const BODY_RADIUS := 0.4 # the body capsule (base_character.tscn)
const BODY_HEIGHT := 1.85
const NEAR_M := 0.1
## The hero's subject box per style, as heights over the feet [low, high] and a half width: what must sit inside the
## middle 80 %. The over-the-shoulder style crops the legs by design (follow: the upper body), the eye style puts the
## head and the shoulder in a corner (the point the clip gate probes, 1.5 m); the far styles show the whole body.
const SUBJECT := {"follow": [1.0, 1.85, 0.3], "eye": [1.5, 1.5, 0.0], "orbit": [0.0, 1.85, 0.35], "drone": [0.0, 1.85, 0.35]}
const ORACLE_MIDDLE := 0.7 # the oracle's stricter bars: a two-shot it finds has room to spare
const ORACLE_HEIGHT := {"follow": 0.15, "eye": 0.15, "orbit": 0.15, "drone": 0.10}
const ORACLE_VICTIM := 0.9

var replay: ReplayPlayer = null
var stage: Node3D = null
var on_map: bool = false
var measure_only: bool = false
var oracle_on: bool = false
var shots: String = "" # `-- shots=/abs/dir class=wall trace="<placement>" lens=orbit_l tag=after`: PNGs of that clip (a real window)
var trace: String = ""
var trace_lens: String = ""
var worst: Array = [] # [score, class, placement name, lens, detail]
var kill_t: float = KILL_FIRST
var clip_end: float = KILL_FIRST + 1.0

func run() -> void:
	timeout_sec = arg("timeout", 840.0)
	measure_only = int(arg("measure", 0)) == 1
	oracle_on = int(arg("oracle", 0)) == 1
	shots = str(arg("shots", ""))
	trace = str(arg("trace", ""))
	trace_lens = str(arg("lens", ""))
	var only: String = arg("class", "")
	check("the replay camera's script uses no randomness (the same recording gives the same film)", not (ReplayCamera as GDScript).source_code.contains("rand"))
	# ---- the fixtures, on a bare flat world ----
	stage = Node3D.new()
	stage.name = "ReplaycamStage"
	root.add_child(stage)
	_box(stage, Vector3(0.0, -0.5, 0.0), Vector3(400.0, 1.0, 400.0))
	replay = ReplayPlayer.new()
	stage.add_child(replay)
	await frames(3)
	for cls: String in ["open", "wall", "corner", "roof", "stair", "walkin", "late"]:
		if only != "" and only != cls:
			continue
		kill_t = KILL_LATE if cls == "late" else KILL_FIRST
		clip_end = kill_t + 1.0
		var fixture := Node3D.new()
		stage.add_child(fixture)
		_fixture(cls, fixture) # the boxes first: a ray sees a new body only after a physics step
		for i in 3:
			await root.get_tree().physics_frame
		await frames(1)
		skipped.erase(cls)
		var placements := _fixture(cls, null) # ... then the placements, tested against the boxes
		if trace != "": # debug: `-- class=wall trace="back 0.20, heading 0, victim 10 m" lens=follow_l` prints that clip's frames
			placements = placements.filter(func(q: Dictionary) -> bool: return q["name"] == trace)
		if shots != "":
			await _shoot(cls, placements, true)
			fixture.queue_free()
			continue
		_run_class(cls, placements)
		if cls in ["open", "wall", "corner", "roof"] and not measure_only:
			_killcam_class(cls, placements)
		if cls == "wall" and not measure_only:
			_same_film_twice(placements[0])
		fixture.queue_free()
		await frames(2)
	replay.stop()
	stage.queue_free()
	await frames(2)
	# ---- the real map: the building of the seed 7 kill ----
	kill_t = KILL_FIRST
	clip_end = kill_t + 1.0
	if (only == "" or only == "hall" or only == "edge") and not measure_only:
		main_node = ReplayWorld.build_stage(self)
		await frames(5)
		stage = main_node as Node3D
		replay = ReplayPlayer.new()
		main_node.add_child(replay)
		on_map = true
		if shots != "":
			await _shoot(only, (_hall_placements() if only == "hall" else _edge_placements()).filter(func(q: Dictionary) -> bool: return q["name"] == trace), false)
			only = "none"
		if only != "edge" and only != "none":
			_run_class("hall", _hall_placements())
		if only != "hall" and only != "none":
			_run_class("edge", _edge_placements())
		replay.stop()
		on_map = false
	worst.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	for i in mini(8, worst.size()):
		print("WORST %d: %s %s %s (%d bad frames) %s" % [i + 1, worst[i][1], worst[i][2], worst[i][3], worst[i][0], worst[i][4]])
	root.size = Vector2i(1280, 720)

# ---- fixtures ---------------------------------------------------------------------------------

func _box(parent: Node, at: Vector3, size: Vector3) -> StaticBody3D:
	if parent == null:
		return null
	var body := StaticBody3D.new()
	body.position = at
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	var mesh := MeshInstance3D.new() # so a rendered sheet shows the fixture; the checks never read pixels
	var box_mesh := BoxMesh.new()
	box_mesh.size = size
	mesh.mesh = box_mesh
	body.add_child(mesh)
	parent.add_child(body)
	return body

## Builds the fixture of a class and returns its placements: {name, hero, from, victim, dist, heading}
func _fixture(cls: String, parent: Node) -> Array:
	var out: Array = []
	match cls:
		"open", "late":
			for h in (8 if cls == "open" else 4):
				for dist in VICTIM_M:
					_add(out, cls, 9.0, h * (1 if cls == "open" else 2), dist, Vector3.ZERO, Vector3.RIGHT)
		"wall", "walkin":
			_box(parent, Vector3(-3.0, 2.5, 0.0), Vector3(6.0, 5.0, 12.0)) # the face is the plane x = 0
			for back in (BACKS if cls == "wall" else [0.4] as Array[float]):
				for h in 8:
					for dist in VICTIM_M:
						var p := _add(out, cls, back, h, dist, Vector3(back, 0.0, 0.0), Vector3.RIGHT)
						if cls == "walkin" and not p.is_empty():
							p["from"] = p["hero"] + Vector3(4.6, 0.0, 0.0) # backs up 4.6 m in 2 s, then stands 0.6 s before the kill
		"corner":
			_box(parent, Vector3(-3.0, 2.5, 3.0), Vector3(6.0, 5.0, 18.0)) # x < 0
			_box(parent, Vector3(6.0, 2.5, -3.0), Vector3(12.0, 5.0, 6.0)) # z < 0
			for back in BACKS:
				for h in 8:
					for dist in VICTIM_M:
						_add(out, cls, back, h, dist, Vector3(back, 0.0, back), Vector3(1.0, 0.0, 1.0).normalized())
		"roof":
			_box(parent, Vector3(-3.0, 2.5, 0.0), Vector3(6.0, 5.0, 12.0))
			_box(parent, Vector3(2.0, 2.55, 0.0), Vector3(4.0, 0.3, 12.0)) # the underside 2.4 m over the ground
			for back in BACKS:
				for h in 8:
					for dist in VICTIM_M:
						_add(out, cls, back, h, dist, Vector3(back, 0.0, 0.0), Vector3.RIGHT)
		"stair":
			_box(parent, Vector3(-3.0, 3.5, 0.0), Vector3(6.0, 7.0, 12.0))
			_box(parent, Vector3(0.75, 1.0, 0.0), Vector3(1.5, 2.0, 4.0)) # the landing, 2 m up
			for i in 8: # 8 steps down, 0.25 m each, 0.5 m deep
				var top := 2.0 - 0.25 * (i + 1)
				_box(parent, Vector3(1.75 + 0.5 * i, top * 0.5, 0.0), Vector3(0.5, top, 4.0))
			for back in BACKS:
				for h in 8:
					for dist in VICTIM_M:
						_add(out, cls, back, h, dist, Vector3(back, 2.0, 0.0), Vector3.RIGHT)
	return out

func _hall_placements() -> Array:
	var out: Array = []
	var block := ReplayWorld.map_node(self).find_child("DistrictHallWest", true, false) as Node3D
	if not check("hall: the map has the building of the seed 7 kill (DistrictHallWest)", block != null):
		return out
	var centre := block.global_position
	for normal: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.BACK, Vector3.FORWARD]:
		var tangent := normal.cross(Vector3.UP)
		var hit := {}
		for off in [0.0, 1.5, -1.5, 3.0, -3.0]:
			var shift: Vector3 = tangent * off
			var h := _ray(centre + shift + normal * 12.0 + Vector3.UP * 1.0, centre + shift + Vector3.UP * 1.0)
			if not h.is_empty() and ((h["collider"] as Node) == block or block.is_ancestor_of(h["collider"] as Node)):
				hit = h
				break
		if hit.is_empty():
			continue
		var back := 0.42
		for b in [0.42, 0.6, 0.9, 1.3]: # the first stand-off whose roof probe (a 0.05 m cross) is unanimous: the drone check must not sit on an eave's edge
			back = b
			var at: Vector3 = (hit["position"] as Vector3) + normal * b
			var ground := _on_ground(at)
			var votes := 0
			for d in [Vector3.ZERO, Vector3(0.05, 0, 0), Vector3(-0.05, 0, 0), Vector3(0, 0, 0.05), Vector3(0, 0, -0.05)]:
				votes += int(not _ray(ground + d + Vector3.UP * 1.9, ground + d + Vector3.UP * ReplayCamera.DRONE_TO.y).is_empty())
			if votes == 0 or votes == 5:
				break
		for h in 8:
			for dist in VICTIM_M:
				var p := _add(out, "hall", back, h, dist, (hit["position"] as Vector3) + normal * back, normal)
				if not p.is_empty():
					p["name"] += " side(%d,%d)" % [roundi(normal.x), roundi(normal.z)]
	return out

func _edge_placements() -> Array:
	var out: Array = []
	var area := ReplayWorld.extent(self)
	var mid := area.get_center()
	for normal: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.BACK, Vector3.FORWARD]: # the direction into the map
		var at := Vector3(mid.x - normal.x * (area.size.x * 0.5 - 1.0), 0.0, mid.y - normal.z * (area.size.y * 0.5 - 1.0))
		for h in [0, 1, 7]:
			for dist in VICTIM_M:
				var p := _add(out, "edge", 1.0, h, dist, at, normal)
				if not p.is_empty():
					p["name"] += " edge(%d,%d)" % [roundi(-normal.x), roundi(-normal.z)]
	return out

# One placement: the hero at `at` (the ground under it is found), the victim `dist` metres away, `heading` eighths of
# a turn off `away` (the direction straight away from the wall). Dropped when a wall blocks the line of fire, or when
# the victim would stand inside a wall or off the map.
func _add(out: Array, cls: String, back: float, heading: int, dist: float, at: Vector3, away: Vector3) -> Dictionary:
	var dir := away.rotated(Vector3.UP, heading * TAU / 8.0)
	var hero := _on_ground(at)
	var victim := _on_ground(at + dir * dist)
	var p := {"cls": cls, "name": "back %.2f, heading %d, victim %d m" % [back, heading * 45, roundi(dist)], "hero": hero, "from": hero, "victim": victim, "dist": dist, "heading": heading, "back": back}
	if not _ray(hero + Vector3.UP * 1.5, victim + Vector3.UP * 0.9).is_empty() or _inside_solid(victim + Vector3.UP * 0.9) or _inside_solid(hero + Vector3.UP * 0.9) or absf(victim.y - hero.y) > 6.0:
		skipped[cls] = int(skipped.get(cls, 0)) + 1
		return {}
	if on_map and not ReplayWorld.extent(self).has_point(Vector2(victim.x, victim.z)):
		skipped[cls] = int(skipped.get(cls, 0)) + 1
		return {}
	out.append(p)
	return p

var skipped: Dictionary = {}

func _on_ground(at: Vector3) -> Vector3:
	var hit := _ray(at + Vector3.UP * 1.0, at + Vector3.DOWN * 40.0)
	return hit["position"] if not hit.is_empty() else at

func _ray(from: Vector3, to: Vector3) -> Dictionary:
	return stage.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, 1))

func _inside_solid(at: Vector3) -> bool:
	var q := PhysicsPointQueryParameters3D.new()
	q.position = at
	q.collision_mask = 1
	return not stage.get_world_3d().direct_space_state.intersect_point(q, 1).is_empty()

# ---- one clip -----------------------------------------------------------------------------------

func _yaw_pitch(from: Vector3, to: Vector3) -> Vector2:
	var d := to - from
	return Vector2(atan2(-d.x, -d.z), atan2(d.y, maxf(0.01, Vector2(d.x, d.z).length())))

func _recording(p: Dictionary) -> ReplayRecording:
	var rec := ReplayRecording.new()
	rec.meta = {"map": "test", "flags": []}
	rec.units[0] = {"team": 0, "name": "Hero"}
	rec.units[1] = {"team": 1, "name": "Victim"}
	rec.add_event([kill_t, ReplayRecording.Kind.KILL, 1, 0, false, "Peashooter SMG", p["dist"], 80.0])
	var steps := roundi(clip_end * ReplayRecording.SAMPLE_HZ) + 2
	for i in steps:
		var t := float(i) / ReplayRecording.SAMPLE_HZ
		var at: Vector3 = (p["from"] as Vector3).lerp(p["hero"], clampf(t / 2.0, 0.0, 1.0))
		var vel: Vector3 = ((p["hero"] as Vector3) - (p["from"] as Vector3)) / 2.0 if t < 2.0 else Vector3.ZERO
		var aim := _yaw_pitch(at + Vector3.UP * 1.5, (p["victim"] as Vector3) + Vector3.UP * 0.9)
		var back_aim := _yaw_pitch((p["victim"] as Vector3) + Vector3.UP * 1.5, at + Vector3.UP * 0.9)
		var states: Array = [
			{"id": 0, "pos": at, "yaw": aim.x, "pitch": aim.y, "vel": vel, "hp": 100.0, "alive": true, "reloading": false, "floor": true, "burning": false, "bandaging": false, "weapon": 0, "ammo": 30},
			{"id": 1, "pos": p["victim"], "yaw": back_aim.x, "pitch": back_aim.y, "vel": Vector3.ZERO, "hp": 100.0 if t < kill_t else 0.0, "alive": t < kill_t, "reloading": false, "floor": true, "burning": false, "bandaging": false, "weapon": 0, "ammo": 30}]
		rec.add_sample(ReplayRecording.encode_sample(t, Vector2i(150, 150), [], states), t)
	return rec

func _new_tally() -> Dictionary:
	return {"clips": 0, "hero_ok": 0, "victim_ok": 0, "single_ok": 0, "victim_bad": 0, "clear_ok": 0, "move_ok": 0, "min_height": INF, "max_jump": 0.0, "far": 0.0, "kills": 0}

# Films one placement with every lens. Returns per lens ("follow_v") the clip's numbers.
func _film(p: Dictionary, keep_path: bool = false) -> Dictionary:
	var rec := _recording(p)
	var out := {}
	for shape: Array in SHAPES:
		root.size = shape[0]
		var aspect := float(shape[0].x) / float(shape[0].y)
		replay.play(rec, 0.0, clip_end)
		replay.playing = false
		var cams: Array[ReplayCamera] = []
		var ms: Array[Dictionary] = []
		for style in ReplayCamera.STYLES:
			var cam := ReplayCamera.new()
			stage.add_child(cam)
			cam.setup(replay, {"hero": 0, "kills": [[kill_t, 1, false, "Peashooter SMG", p["dist"]]], "wide": []}, [], shape[1], style)
			cam.start_intro(1.4)
			cams.append(cam)
			ms.append({"frames": 0, "hero_bad": 0, "small": 0, "min_height": INF, "edge": 0.0, "two": 0, "victim_bad": 0, "walled": 0, "in_body": 0, "solid": 0, "jump": 0.0, "low": 0, "off_map": 0, "far": 0.0,
				"prev": Vector3.INF, "first_bad": "", "path": PackedByteArray(), "view_ok": true, "kill_xform": Transform3D(), "cut": 0, "was_cut": false, "hero_at": -INF, "kill_cut": false, "kill_hero_gap": INF})
		var hero := replay.puppet(0)
		var victim := replay.puppet(1)
		var was_alive := not victim.health_component.is_dead
		while replay.time < clip_end - 0.0001:
			var before := replay.time
			replay.advance(TICK)
			for i in cams.size():
				cams[i].frame(TICK)
				_measure(cams[i], aspect, hero, victim, replay.time, ms[i])
				if trace != "" and "%s_%s" % [ReplayCamera.STYLES[i], shape[2]] == trace_lens:
					var rel := cams[i].global_position - hero.global_position
					print("TRACE t %.2f lens (%.2f, %.2f, %.2f) from the feet, yaw %.0f pitch %.0f, side %s two %s, edge %.2f, bad %d small %d victim_bad %d walled %d solid %d" % [replay.time, rel.x, rel.y, rel.z,
						rad_to_deg(cams[i].rotation.y), rad_to_deg(cams[i].rotation.x), cams[i].get("side_pick"), cams[i].get("two_shot"), ms[i]["edge"], ms[i]["hero_bad"], ms[i]["small"], ms[i]["victim_bad"], ms[i]["walled"], ms[i]["solid"]])
				if keep_path:
					var path: PackedByteArray = ms[i]["path"] # a packed array read out of a dictionary is a copy: put it back
					path.append_array(var_to_bytes(cams[i].global_transform))
					ms[i]["path"] = path
				if before < kill_t and replay.time >= kill_t:
					ms[i]["kill_xform"] = cams[i].global_transform
					ms[i]["kill_cut"] = cams[i].get("victim_cut") == true
					ms[i]["kill_hero_gap"] = kill_t - float(ms[i]["hero_at"])
		var size := cams[0].get_viewport().get_visible_rect().size
		for i in cams.size():
			ms[i]["view_ok"] = absf(size.x / maxf(1.0, size.y) - aspect) < 0.01
			ms[i]["killed"] = was_alive and victim.health_component.is_dead
			ms[i]["fov"] = cams[i].fov
			ms[i]["aspect"] = aspect
			ms[i]["style"] = cams[i].style # the lens that filmed: a drone asked for under a roof films as "follow"
			out["%s_%s" % [ReplayCamera.STYLES[i], shape[2]]] = ms[i]
			cams[i].queue_free()
	return out

func _ndc(xform_inverse: Transform3D, tan_v: float, aspect: float, point: Vector3) -> Vector3:
	var local := xform_inverse * point
	if local.z > -0.05:
		return Vector3(signf(local.x) * 99.0, signf(local.y) * 99.0, -1.0)
	return Vector3(local.x / -local.z / (tan_v * aspect), local.y / -local.z / tan_v, -local.z)

## The box of a standing body between two heights, on the frame: [low corner, high corner] in -1..1 (99 = behind)
func _box_ndc(xform_inverse: Transform3D, tan_v: float, aspect: float, feet: Vector3, y0: float, y1: float, half: float) -> Array:
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for cx in [-half, half]:
		for cz in [-half, half]:
			for cy in [y0, y1]:
				var n := _ndc(xform_inverse, tan_v, aspect, feet + Vector3(cx, cy, cz))
				lo = Vector2(minf(lo.x, n.x), minf(lo.y, n.y))
				hi = Vector2(maxf(hi.x, n.x), maxf(hi.y, n.y))
	return [lo, hi]

func _measure(cam: ReplayCamera, aspect: float, hero: BaseCharacter, victim: BaseCharacter, t: float, m: Dictionary) -> void:
	var at := cam.global_position
	var inverse := cam.global_transform.affine_inverse()
	var tan_v := tan(deg_to_rad(cam.fov) * 0.5)
	var feet := hero.global_position
	m["frames"] += 1
	var cut: bool = cam.get("victim_cut") == true # the base camera has no such member: never a cut there
	m["cut"] += int(cut)
	# hero: the subject box inside the middle 80 %, the body at least the lens's share of the frame height
	var least: float = MIN_HEIGHT[cam.style]
	var subject: Array = SUBJECT[cam.style]
	var box := _box_ndc(inverse, tan_v, aspect, feet, subject[0], subject[1], subject[2])
	var edge := maxf(maxf(absf((box[0] as Vector2).x), absf((box[0] as Vector2).y)), maxf(absf((box[1] as Vector2).x), absf((box[1] as Vector2).y)))
	var body := _box_ndc(inverse, tan_v, aspect, feet, 0.0, BODY_HEIGHT, 0.35)
	var height := ((body[1] as Vector2).y - (body[0] as Vector2).y) * 0.5 if (body[1] as Vector2).y < 90.0 and (body[0] as Vector2).y > -90.0 else 0.0
	if not cut: # a cut to the victim is not a shot of the hero
		m["widest"] = maxf(m.get("widest", 0.0), cam.fov)
		m["edge"] = maxf(m["edge"], edge)
		m["min_height"] = minf(m["min_height"], height)
		if edge > MIDDLE:
			m["hero_bad"] += 1
		if height < least:
			m["small"] += 1
		if (edge > MIDDLE or height < least) and m["first_bad"] == "":
			m["first_bad"] = "t %.2f: box edge %.2f, height %.0f %%, lens %.2f m from the hero" % [t, edge, height * 100.0, at.distance_to(feet + Vector3.UP * 1.2)]
		if edge > MIDDLE and edge >= m["edge"]:
			m["worst_at"] = t
		if edge <= 1.0:
			m["hero_at"] = t
	# victim: inside the frame while the lens is on the kill, and in every frame of a cut to it (with no wall before it)
	if cut or (t >= kill_t + TWO_SHOT.x and t <= kill_t + TWO_SHOT.y):
		m["two"] += 1
		var v := _ndc(inverse, tan_v, aspect, victim.global_position + Vector3(0.0, 0.8, 0.0))
		if v.z < 0.0 or absf(v.x) > 0.99 or absf(v.y) > 0.99 or (cut and not _ray(at, victim.global_position + Vector3(0.0, 0.9, 0.0)).is_empty()):
			m["victim_bad"] += 1
	# clear: nothing on the ray to the chest, the lens in no body and in no wall
	if not _ray(at, feet + Vector3.UP * 1.2).is_empty():
		m["walled"] += 1
	for unit: BaseCharacter in [hero, victim]:
		var base := unit.global_position
		var near_body := Geometry3D.get_closest_point_to_segment(at, base + Vector3.UP * BODY_RADIUS, base + Vector3.UP * (1.8 - BODY_RADIUS))
		if unit.health_component.is_dead:
			near_body = base + Vector3.UP * 0.3
		if at.distance_to(near_body) < (0.9 if unit.health_component.is_dead else BODY_RADIUS + NEAR_M):
			m["in_body"] += 1
	if _inside_solid(at):
		m["solid"] += 1
	# move: no jump, never under the ground, never outside the map
	# A cut to the far side of the hero (ReplayCamera.side_cut) is a cut too, when it is one: over 100 degrees round the
	# hero, and never two inside a second. Any other frame the camera calls a cut counts as the jump it is.
	var far_side := false
	if cam.get("side_cut") == true and (m["prev"] as Vector3).is_finite():
		var a := (m["prev"] as Vector3) - feet
		var b := at - feet
		far_side = Vector2(a.x, a.z).angle_to(Vector2(b.x, b.z)) != 0.0 and absf(Vector2(a.x, a.z).angle_to(Vector2(b.x, b.z))) > deg_to_rad(100.0) and t - float(m.get("side_cut_at", -INF)) >= 0.99
		m["side_cut_at"] = t
		m["side_cuts"] = int(m.get("side_cuts", 0)) + 1
	if (m["prev"] as Vector3).is_finite() and cut == m["was_cut"] and cam.style == m.get("was_style", cam.style) and not far_side: # inside one lens: a cut or a lens change is not a jump (ruling 4)
		m["jump"] = maxf(m["jump"], at.distance_to(m["prev"]))
	# hold: a cut is followed by HOLD_S at one place by the hero. Inside it the lens turns no more than HOLD_TURN round
	# the hero in all, and its place by the hero never steps over HOLD_STEP_M in a frame (a new pick of the search does).
	# It may leave only where that place, carried along with the hero, is in a wall or has a wall before the chest.
	var arm := at - feet
	if cam.get("side_cut") == true or (m["frames"] > 1 and cut != m["was_cut"]):
		m["hold_from"] = -INF if cut else t # in a cut to the victim the lens is at the hero's head: no side
		m["hold_arm"] = arm
		m["cuts_seen"] = int(m.get("cuts_seen", 0)) + int(not cut)
	elif not cut and t - float(m.get("hold_from", -INF)) < HOLD_S - 0.01:
		var arm0: Vector3 = m["hold_arm"]
		var last: Vector3 = m["hold_last"]
		var turn := 0.0
		if Vector2(arm0.x, arm0.z).length() >= 1.0 and Vector2(arm.x, arm.z).length() >= 1.0:
			turn = absf(rad_to_deg(Vector2(arm0.x, arm0.z).angle_to(Vector2(arm.x, arm.z))))
		var step := arm.distance_to(last)
		if turn > HOLD_TURN or step > HOLD_STEP_M:
			var kept := feet + (arm0 if turn > HOLD_TURN else last)
			if _inside_solid(kept) or not _ray(feet + Vector3.UP * 1.2, kept).is_empty():
				m["hold_from"] = -INF # the place it held is walled now: free to go
			else:
				m["hold_bad"] = int(m.get("hold_bad", 0)) + 1
				if not m.has("hold_first"):
					m["hold_first"] = "%.0f degrees round the hero, a step of %.2f m at t %.2f (%.2f s after the cut)" % [turn, step, t, t - float(m["hold_from"])]
		if float(m.get("hold_from", -INF)) > -INF:
			m["hold_turn"] = maxf(m.get("hold_turn", 0.0), turn)
			m["hold_step"] = maxf(m.get("hold_step", 0.0), step)
	m["hold_last"] = arm
	m["prev"] = at
	m["was_cut"] = cut
	m["was_style"] = cam.style
	var ground := Terrain.height(at.x, at.z) if on_map else -INF
	var under := _ray(at, at + Vector3.DOWN * 80.0)
	if not on_map:
		ground = (under["position"] as Vector3).y if not under.is_empty() else INF # nothing under the lens: it left the world
	if at.y - ground < GROUND_M:
		m["low"] += 1
	if on_map and not ReplayWorld.extent(self).has_point(Vector2(at.x, at.z)):
		m["off_map"] += 1
	m["far"] = maxf(m["far"], at.distance_to(feet))

# ---- the killcam: the same wall, behind the killer ----
# Killcam._place_camera driven without its match: the node never enters the tree, so only the camera placement runs.
func _killcam_class(cls: String, placements: Array) -> void:
	var cam := Killcam.new()
	cam.replay = replay
	cam.camera = Camera3D.new()
	cam.camera.fov = 70.0
	stage.add_child(cam.camera)
	var tan_v := tan(deg_to_rad(35.0))
	var clips := 0
	var ok := 0
	var picked := 0
	var two := 0
	var worst_edge := 0.0
	var least_gap := INF
	var max_jump := 0.0
	var first := ""
	for p: Dictionary in placements:
		var rec := _recording(p)
		for shape: Array in SHAPES:
			root.size = shape[0]
			var aspect := float(shape[0].x) / float(shape[0].y)
			replay.play(rec, 0.0, clip_end)
			replay.playing = false
			cam._killer_id = 0
			cam._victim_id = 1
			cam.death_time = kill_t
			var hero := replay.puppet(0)
			var victim := replay.puppet(1)
			var bad := 0
			var side := false
			var victim_seen := 0
			var victim_frames := 0
			var prev := Vector3.INF
			while replay.time < kill_t - 0.0001: # the puppets of a killcam are alive up to the kill
				replay.advance(TICK)
				cam._place_camera(not prev.is_finite(), TICK)
				var at := cam.camera.global_position
				var inverse := cam.camera.global_transform.affine_inverse()
				var head := _ndc(inverse, tan_v, aspect, hero.global_position + Vector3.UP * 1.5)
				var edge := maxf(absf(head.x), absf(head.y))
				var base := hero.global_position
				var gap := at.distance_to(Geometry3D.get_closest_point_to_segment(at, base + Vector3.UP * BODY_RADIUS, base + Vector3.UP * (1.8 - BODY_RADIUS)))
				var jump := at.distance_to(prev) if prev.is_finite() else 0.0
				prev = at
				worst_edge = maxf(worst_edge, edge)
				least_gap = minf(least_gap, gap)
				max_jump = maxf(max_jump, jump)
				side = side or cam.get("side_pick") == true
				if replay.time >= kill_t - 0.3:
					victim_frames += 1
					var v := _ndc(inverse, tan_v, aspect, victim.global_position + Vector3(0.0, 0.8, 0.0))
					if v.z > 0.0 and absf(v.x) <= 0.99 and absf(v.y) <= 0.99:
						victim_seen += 1
				if edge > MIDDLE or gap < BODY_RADIUS + NEAR_M or jump > JUMP_M or _inside_solid(at) or not _ray(at, base + Vector3.UP * 1.5).is_empty():
					bad += 1
					if first == "":
						first = "%s %s t %.2f: head edge %.2f, lens %.2f m from the body, jump %.2f m" % [p["name"], shape[2], replay.time, edge, gap, jump]
			clips += 1
			ok += 1 if bad == 0 else 0
			picked += 1 if side else 0
			two += 1 if victim_frames > 0 and victim_seen == victim_frames else 0
	cam.camera.queue_free()
	cam.free()
	print("KILLCAM %s: %d clips, ok %d, open side in %d, the victim in frame at the kill in %d, worst head edge %.2f, least gap %.2f m, largest jump %.2f m" % [cls, clips, ok, picked, two, worst_edge, least_gap, max_jump])
	check("killcam %s: the killer's head is inside the middle %d %% of the frame, the lens is in no body and no wall with a clear line to the head, and never jumps over %.0f m, in every frame of every clip" % [cls, roundi(MIDDLE * 100.0), JUMP_M],
		clips >= 24 and ok == clips, "%d of %d clips; worst head edge %.2f, least gap %.2f m, largest jump %.2f m; first: %s" % [ok, clips, worst_edge, least_gap, max_jump, first])
	if cls == "open":
		check("killcam open: on open ground the view keeps its shoulder spot (no side is picked) and shows the victim at the kill", picked == 0 and two == clips, "side picked in %d, the victim in frame in %d of %d clips" % [picked, two, clips])
	else:
		check("killcam %s: the view took an open side where the wall cut the shoulder spot (the subject ran)" % cls, picked > 0, "%d of %d clips" % [picked, clips])
	metric("replaycam_killcam_%s_two_shot_share" % cls, two / maxf(1.0, clips))

# ---- a class ------------------------------------------------------------------------------------

func _run_class(cls: String, placements: Array) -> void:
	var tallies := {}
	var total := _new_tally()
	var details := {"hero": "", "victim": "", "clear": "", "move": "", "hold": ""}
	var views_ok := true
	var oracle_runs := 0
	var drone := {"roofed": 0, "wrong": 0, "first": ""}
	for p: Dictionary in placements:
		var film := _film(p)
		var roofed := not _ray((p["from"] as Vector3) + Vector3.UP * 1.9, (p["from"] as Vector3) + Vector3.UP * ReplayCamera.DRONE_TO.y).is_empty()
		for lens: String in film:
			var m: Dictionary = film[lens]
			if lens.begins_with("drone"):
				drone["roofed"] += int(roofed)
				if m["style"] != ("follow" if roofed else "drone"):
					drone["wrong"] += 1
					if drone["first"] == "":
						drone["first"] = "%s, %s: a roof over the hero %s, filmed by the %s lens" % [p["name"], lens, roofed, m["style"]]
			if not tallies.has(lens):
				tallies[lens] = _new_tally()
			var hero_ok: bool = m["hero_bad"] == 0 and m["small"] == 0
			var clear_ok: bool = m["walled"] == 0 and m["in_body"] == 0 and m["solid"] == 0
			var move_ok: bool = m["jump"] <= JUMP_M and m["low"] == 0 and m["off_map"] == 0
			var victim_ok: bool = m["victim_bad"] == 0 and m["two"] > 0 and (not m["kill_cut"] or m["kill_hero_gap"] <= 1.0)
			var single := false # no more "the hero alone" at a kill (main's ruling 1, 2026-11-27): a count for the report only
			if m["kill_cut"] and oracle_on:
				oracle_runs += 1
				single = not _two_shot_possible(p, lens.get_slice("_", 0), m["fov"], m["aspect"])
			views_ok = views_ok and m["view_ok"]
			for tally: Dictionary in [tallies[lens], total]:
				tally["clips"] += 1
				tally["kills"] += int(m["killed"])
				tally["hero_ok"] += int(hero_ok)
				tally["victim_ok"] += int(victim_ok)
				tally["single_ok"] += int(single)
				tally["cut"] = int(tally.get("cut", 0)) + int(m["kill_cut"])
				tally["victim_bad"] += int(not victim_ok)
				tally["clear_ok"] += int(clear_ok)
				tally["move_ok"] += int(move_ok)
				tally["min_height"] = minf(tally["min_height"], m["min_height"])
				tally["max_jump"] = maxf(tally["max_jump"], m["jump"])
				tally["far"] = maxf(tally["far"], m["far"])
				tally["widest"] = maxf(tally.get("widest", 0.0), m.get("widest", 0.0))
				tally["side_cuts"] = int(tally.get("side_cuts", 0)) + int(m.get("side_cuts", 0))
				tally["hold_bad"] = int(tally.get("hold_bad", 0)) + int(int(m.get("hold_bad", 0)) > 0)
				tally["cuts_seen"] = int(tally.get("cuts_seen", 0)) + int(m.get("cuts_seen", 0))
				tally["hold_turn"] = maxf(tally.get("hold_turn", 0.0), m.get("hold_turn", 0.0))
				tally["hold_step"] = maxf(tally.get("hold_step", 0.0), m.get("hold_step", 0.0))
				tally["edge"] = maxf(tally.get("edge", 0.0), m["edge"])
				if not hero_ok and not tally.has("first"):
					tally["first"] = "%s: %d outside, %d small of %d; %s; worst at t %.2f" % [p["name"], m["hero_bad"], m["small"], m["frames"], m["first_bad"], m.get("worst_at", -1.0)]
			if not hero_ok and details["hero"] == "":
				details["hero"] = "%s, %s: %d of %d frames outside, %d too small; %s" % [p["name"], lens, m["hero_bad"], m["frames"], m["small"], m["first_bad"]]
			if not victim_ok and details["victim"] == "":
				details["victim"] = "%s, %s: the victim out of frame (or, in a cut, behind a wall) in %d of %d kill frames; cut at the kill %s, the hero last in frame %.2f s before it" % [p["name"], lens, m["victim_bad"], m["two"], m["kill_cut"], m["kill_hero_gap"]]
			if not clear_ok and details["clear"] == "":
				details["clear"] = "%s, %s: a wall on the ray in %d frames, in a body in %d, in a wall in %d" % [p["name"], lens, m["walled"], m["in_body"], m["solid"]]
			if int(m.get("hold_bad", 0)) > 0 and details["hold"] == "":
				details["hold"] = "%s, %s: %d frames; %s" % [p["name"], lens, int(m["hold_bad"]), m["hold_first"]]
			if not move_ok and details["move"] == "":
				details["move"] = "%s, %s: largest jump %.2f m, under the ground in %d frames, off the map in %d" % [p["name"], lens, m["jump"], m["low"], m["off_map"]]
			var score: int = m["hero_bad"] + m["small"] + m["walled"] + m["in_body"] + m["solid"] + m["low"] + m["off_map"] + (m["victim_bad"] if not victim_ok else 0)
			if score > 0:
				worst.append([score, cls, p["name"], lens, m["first_bad"]])
	var per_lens := ""
	for lens: String in tallies:
		var t: Dictionary = tallies[lens]
		per_lens += "%s %d/%d(%d cut)/%d/%d " % [lens, t["hero_ok"], t["victim_ok"], int(t.get("cut", 0)), t["clear_ok"], t["move_ok"]]
		if measure_only:
			print("MEASURE %s %s: clips %d, hero ok %d, worst edge %.2f, least height %.1f %%, victim ok %d, clear ok %d, move ok %d, jump %.2f, far %.1f" % [cls, lens, t["clips"], t["hero_ok"], t["edge"], t["min_height"] * 100.0, t["victim_ok"], t["clear_ok"], t["move_ok"], t["max_jump"], t["far"]])
			print("   first: ", t.get("first", "-"))
	var n: int = total["clips"]
	print("CLASS %s: %d placements (%d headings skipped: the line of fire is blocked), %d clips; per lens hero/victim/clear/move: %s" % [cls, placements.size(), int(skipped.get(cls, 0)), n, per_lens])
	check("%s: every clip ran its subject (%d placements, every lens of ReplayCamera.STYLES in 2 frame shapes, the kill fired in each, the frame had its shape)" % [cls, placements.size()],
		placements.size() >= 12 and n == placements.size() * ReplayCamera.STYLES.size() * 2 and total["kills"] == n and views_ok, "%d clips, %d kills fired, shape ok %s" % [n, total["kills"], views_ok])
	check("%s: the hero is inside the middle %d %% of the frame and at least its lens's share of the frame height (follow, orbit %d %%, drone %d %%, eye: the head point only), in every frame of every clip" % [cls, roundi(MIDDLE * 100.0), roundi(MIN_HEIGHT["follow"] * 100.0), roundi(MIN_HEIGHT["drone"] * 100.0)],
		total["hero_ok"] == n, "%d of %d clips; least height %.1f %%; first: %s" % [total["hero_ok"], n, total["min_height"] * 100.0, details["hero"]])
	check("%s: the victim is inside the frame round the kill in every clip: in a two-shot, or in a cut to the victim with the hero in the frame in the second before the kill" % cls,
		total["victim_bad"] == 0 and total["victim_ok"] == n, "the victim shown in %d of %d clips (%d by a cut), missed in %d; first: %s" % [total["victim_ok"], n, int(total.get("cut", 0)), total["victim_bad"], details["victim"]])
	check("%s: no wall, roof or prop between the lens and the hero's chest, and the lens is in no body and in no wall" % cls,
		total["clear_ok"] == n, "%d of %d clips; first: %s" % [total["clear_ok"], n, details["clear"]])
	check("%s: the lens never jumps over %.0f m between two frames, never goes under the ground%s" % [cls, JUMP_M, " or outside the map" if on_map else ""],
		total["move_ok"] == n, "%d of %d clips; largest jump %.2f m; first: %s" % [total["move_ok"], n, total["max_jump"], details["move"]])
	check("%s: after a cut (to the far side of the hero, or back from the victim) the lens keeps its place by the hero for %.1f s: it turns no more than %.0f degrees round the hero and never steps over %.1f m in a frame, unless that place is walled" % [cls, HOLD_S, HOLD_TURN, HOLD_STEP_M],
		int(total.get("hold_bad", 0)) == 0, "%d of %d clips left their place (%d cuts seen); largest turn %.0f degrees, largest step %.2f m; first: %s" % [int(total.get("hold_bad", 0)), n, int(total.get("cuts_seen", 0)), total.get("hold_turn", 0.0), total.get("hold_step", 0.0), details["hold"]])
	check("%s: the drone lens films only under open sky: with a roof or a ceiling over the hero under the drone's height (%.0f m) the follow lens films the clip" % [cls, ReplayCamera.DRONE_TO.y],
		drone["wrong"] == 0 and (cls != "roof" or drone["roofed"] > 0), "%d drone clips with a roof over the hero, %d filmed by the wrong lens; first: %s" % [drone["roofed"], drone["wrong"], drone["first"]])
	metric("replaycam_%s_hero_ok_share" % cls, total["hero_ok"] / maxf(1.0, n))
	metric("replaycam_%s_two_shot_share" % cls, total["victim_ok"] / maxf(1.0, n))
	metric("replaycam_%s_victim_cut_share" % cls, int(total.get("cut", 0)) / maxf(1.0, n))
	metric("replaycam_%s_farthest_m" % cls, total["far"])
	metric("replaycam_%s_hold_step_m" % cls, total.get("hold_step", 0.0))
	metric("replaycam_%s_side_cuts_per_clip" % cls, int(total.get("side_cuts", 0)) / maxf(1.0, n))
	metric("replaycam_%s_widest_fov" % cls, total.get("widest", 0.0)) # a lens squeezed against a wall widens (ReplayCamera.WIDE_FOV at most)

# The oracle: is there any near two-shot for this placement? It tries lens spots on a dome round the hero and, from
# each, views between the hero and the victim, at bars stricter than the check's. It knows nothing of the camera's
# own code. The hero stands still at the kill in every class.
func _two_shot_possible(p: Dictionary, style: String, fov_deg: float, aspect: float) -> bool:
	var feet: Vector3 = p["hero"]
	var chest := feet + Vector3.UP * 1.2
	var victim_at: Vector3 = (p["victim"] as Vector3) + Vector3.UP * 0.8
	var subject: Array = SUBJECT[style]
	var tan_v := tan(deg_to_rad(fov_deg) * 0.5)
	for elevation_deg: float in [5.0, 20.0, 35.0, 50.0, 65.0]:
		for turn in 16:
			for reach: float in [1.2, 1.8, 2.5, 4.0, 6.0, 9.0]:
				var arm := Vector3(cos(deg_to_rad(elevation_deg)), sin(deg_to_rad(elevation_deg)), 0.0).rotated(Vector3.UP, turn * TAU / 16.0)
				var at := chest + arm * reach
				if not _ray(chest, at).is_empty() or _inside_solid(at):
					continue
				var under := _ray(at, at + Vector3.DOWN * 80.0)
				if under.is_empty() or at.y - (under["position"] as Vector3).y < 0.4 or at.distance_to(victim_at) < 1.5:
					continue
				if at.distance_to(Geometry3D.get_closest_point_to_segment(at, feet + Vector3.UP * 0.4, feet + Vector3.UP * 1.4)) < 0.7:
					continue
				var to_hero: Vector3 = (feet + Vector3.UP * (float(subject[0]) + float(subject[1])) * 0.5 - at).normalized()
				var to_victim := (victim_at - at).normalized()
				if to_hero.angle_to(to_victim) > PI - 0.1:
					continue
				for blend: float in [0.2, 0.35, 0.5, 0.65, 0.8]:
					var dir := to_hero.slerp(to_victim, blend)
					if absf(dir.y) > 0.98:
						continue
					var inverse := Transform3D(Basis.looking_at(dir, Vector3.UP), at).affine_inverse()
					var v := _ndc(inverse, tan_v, aspect, victim_at)
					if v.z < 0.0 or absf(v.x) > ORACLE_VICTIM or absf(v.y) > ORACLE_VICTIM:
						continue
					var box := _box_ndc(inverse, tan_v, aspect, feet, subject[0], subject[1], subject[2])
					if maxf(maxf(absf((box[0] as Vector2).x), absf((box[0] as Vector2).y)), maxf(absf((box[1] as Vector2).x), absf((box[1] as Vector2).y))) > ORACLE_MIDDLE:
						continue
					var body := _box_ndc(inverse, tan_v, aspect, feet, 0.0, BODY_HEIGHT, 0.35)
					if (body[1] as Vector2).y > 90.0 or (body[0] as Vector2).y < -90.0 or ((body[1] as Vector2).y - (body[0] as Vector2).y) * 0.5 < float(ORACLE_HEIGHT[style]):
						continue
					return true
	return false

# BRIEF 4: the same recording gives the same film, byte for byte
# The sheet for a look: the frames 0.4 s before the kill and 0.1 s after it, as <shots>/<tag>_<class>_<lens>_<a|b>.png.
# It draws, so it needs a window (tools/snapshot_corner.gd says how to keep one off the desktop). No check reads it.
func _shoot(cls: String, placements: Array, bare: bool) -> void:
	if bare: # the fixtures stand on a bare stage: give it a sun and a sky colour
		var sun := DirectionalLight3D.new()
		sun.rotation = Vector3(-0.9, 0.6, 0.0)
		stage.add_child(sun)
		var env := WorldEnvironment.new()
		env.environment = Environment.new()
		env.environment.background_mode = Environment.BG_COLOR
		env.environment.background_color = Color(0.55, 0.7, 0.85)
		env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.environment.ambient_light_color = Color(0.7, 0.7, 0.7)
		stage.add_child(env)
	for p: Dictionary in placements:
		var rec := _recording(p)
		for shape: Array in SHAPES:
			if not trace_lens.ends_with("_" + str(shape[2])):
				continue
			root.size = Vector2i(shape[0]) / 3
			replay.play(rec, 0.0, clip_end)
			replay.playing = false
			var cam := ReplayCamera.new()
			stage.add_child(cam)
			cam.setup(replay, {"hero": 0, "kills": [[kill_t, 1, false, "Peashooter SMG", p["dist"]]], "wide": []}, [], shape[1], trace_lens.get_slice("_", 0))
			cam.start_intro(1.4)
			cam.make_current()
			for stop: Array in [[kill_t - 0.4, "a"], [kill_t + 0.1, "b"]]:
				while replay.time < float(stop[0]):
					replay.advance(TICK)
					cam.frame(TICK)
				await frames(3)
				await RenderingServer.frame_post_draw
				var file := "%s/%s_%s_%s_%s.png" % [shots, str(arg("tag", "shot")), cls, trace_lens, stop[1]]
				root.get_texture().get_image().save_png(file)
				print("SHOT %s: %s, %s, t %.2f, side %s two %s cut %s" % [file, cls, p["name"], replay.time, cam.get("side_pick"), cam.get("two_shot"), cam.get("victim_cut")])
			cam.queue_free()

func _same_film_twice(p: Dictionary) -> void:
	var first := _film(p, true)
	var second := _film(p, true)
	var same := 0
	var bytes := 0
	for lens: String in first:
		same += int((first[lens]["path"] as PackedByteArray) == (second[lens]["path"] as PackedByteArray))
		bytes += (first[lens]["path"] as PackedByteArray).size()
	check("the same recording filmed twice gives the same camera path, byte for byte, in every lens", same == first.size() and bytes > 0, "%d of %d lenses equal over %d bytes" % [same, first.size(), bytes])
