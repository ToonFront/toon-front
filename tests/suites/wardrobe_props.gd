extends "res://tools/wardrobe/pose_film.gd"
# W2 (2026-11-29): no role prop reads upside down. The 64 role-poses of the step 1 table (12 poses on the 8
# role-and-faction bodies, worst faction, and 4 own-view states) are played by the game's own code; a role-pose reads
# upside down when a DRAWN prop's up is past TIPPED deg from the world's up for at least SHARE of its frames (the rule
# of tools/wardrobe/pose_table.py). Checks:
#   upside     0 of 64. Base 3573921: 24 (the own view carried the flag and the shovel on their heads, and the prop
#              rides the spine through a death and a roll).
#   tipped     no frame at all draws a prop past TIPPED. The subject ran: the props went past it (hidden > 0).
#   own        the own camera draws no role prop mesh in any state; another camera of the same view does (the prop is
#              there, seen by every other player, and the killcam).
#   upright    a prop that stands upright is drawn in the other views (the fix must not take the prop away).
#   re-dress   a role change under the own camera draws no frame of the new prop either.
#   sim        presentation only: the unit's collision shapes, hit boxes, eye and speed are the same with the prop and without.
#   dead       W6: from the first frame of death no view draws the prop, and no dead frame has a drawn prop under the floor. The
#              subject ran: dead frames with the body shown. The living frames under the floor (the roll) are a METRIC, no bar.
#   replay     the same on a replay's puppet (ReplayPlayer.make_puppet, UnitState.apply: the killcam's and the replay's body):
#              drawn alive, not drawn from the first dead frame, drawn again alive.
const TIPPED: float = 100.0
const SHARE: float = 0.10
const POSE_ROLES: int = 64
var _rows := {} # "view|role|pose" -> faction -> [frames, drawn past TIPPED, hidden past TIPPED, drawn upright, drawn lowest m]
var _own_drawn := 0
var _own_frames := 0
var _other_drawn := 0
var _under := {true: 0, false: 0} # dead? -> frames with a drawn prop vertex below the floor
var _under_pose := {} # the living ones, per pose
var _dead_frames := 0 # dead, the body shown
var _dead_drawn := 0

func run() -> void:
	timeout_sec = 900.0
	_out = ProjectSettings.globalize_path("user://wardrobe_props")
	DirAccess.make_dir_recursive_absolute(_out)
	_csv = FileAccess.open(_out.path_join("poses.csv"), FileAccess.WRITE)
	await boot(1)
	await freeze_ai()
	gm.arc.time_cap_seconds = 0.0
	_build_floor()
	for pose: String in POSES:
		await film(pose)
	await film_own()
	await check_redress()
	await check_replay()
	await check_sim()
	judge()
	_csv.close()
	await unboot()

func measure(view: String, unit: BaseCharacter, faction: String, role: StringName, pose: String, _n: int) -> void:
	var prop := RoleWear.prop_of(unit)
	if prop == null:
		return
	var up := rad_to_deg(prop.global_basis.orthonormalized().y.angle_to(Vector3.UP))
	var cam := unit.get_viewport().get_camera_3d() if view == "own" else null
	var drawn := draws(prop, cam)
	if view == "own":
		_own_frames += 1
		_own_drawn += 1 if drawn else 0
		_other_drawn += 1 if prop.visible and draws(prop, null) else 0
	var key := "%s|%s|%s" % [view, role, pose]
	var by: Dictionary = _rows.get_or_add(key, {})
	var r: Array = by.get_or_add(faction, [0, 0, 0, 0, INF])
	r[0] += 1
	if up > TIPPED:
		r[1 if drawn else 2] += 1
	elif drawn:
		r[3] += 1
	var dead: bool = unit.health_component.is_dead
	if dead and unit.visual.is_visible_in_tree():
		_dead_frames += 1
	if dead and drawn:
		_dead_drawn += 1
	var frame_low := INF
	if drawn and view == "other":
		for node in prop.find_children("*", "MeshInstance3D", true, false):
			var mi := node as MeshInstance3D
			if not _verts.has(mi.mesh):
				_verts[mi.mesh] = mi.mesh.get_faces()
			for v: Vector3 in _verts[mi.mesh]:
				frame_low = minf(frame_low, (mi.global_transform * v).y - FLOOR.y)
		r[4] = minf(r[4], frame_low)
		if frame_low < 0.0:
			_under[dead] += 1
			if not dead:
				_under_pose[pose] = int(_under_pose.get(pose, 0)) + 1

# Whether a camera draws any mesh of the prop (no camera named: a fresh one, its mask at the default)
func draws(prop: Node3D, cam: Camera3D) -> bool:
	var mask := cam.cull_mask if cam else 0xFFFFF
	for node in prop.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.is_visible_in_tree() and mi.layers & mask != 0:
			return true
	return false

func judge() -> void:
	var bad: Array[String] = []
	var tipped := 0
	var hidden := 0
	var upright := 0
	for key: String in _rows:
		var over := false
		for f: String in _rows[key]:
			var r: Array = _rows[key][f]
			tipped += r[1]
			hidden += r[2]
			upright += r[3] if key.begins_with("other") else 0
			over = over or float(r[1]) / r[0] >= SHARE
		if over:
			bad.append(key)
	check("wardrobe: no role-pose reads upside down (a drawn prop past %.0f deg on %d %% of its frames), of %d" % [TIPPED, int(SHARE * 100.0), POSE_ROLES],
		_rows.size() == POSE_ROLES and bad.is_empty(), "%d of %d role-poses: %s" % [bad.size(), _rows.size(), bad.slice(0, 6)])
	check("wardrobe: no frame draws a prop past %.0f deg, and the subject ran (the props tipped past it)" % TIPPED,
		tipped == 0 and hidden > 0, "drawn past it on %d frames, hidden past it on %d" % [tipped, hidden])
	check("wardrobe: an upright prop is drawn in the other views", upright > 1000, "%d frames drawn upright" % upright)
	check("wardrobe: the own camera draws no role prop; another camera does",
		_own_frames > 0 and _own_drawn == 0 and _other_drawn > 0, "own camera drew it on %d of %d frames, another camera on %d" % [_own_drawn, _own_frames, _other_drawn])
	check("wardrobe: a dead body draws no prop from its first frame, none under the floor (W6)",
		_dead_frames > 100 and _dead_drawn == 0 and _under[true] == 0, "dead frames with the body shown %d, prop drawn on %d, under the floor: dead %d, living %d %s" % [
			_dead_frames, _dead_drawn, _under[true], _under[false], _under_pose])
	metric("wardrobe_under_floor_frames_dead", _under[true])
	metric("wardrobe_under_floor_frames_living", _under[false])
	for pose: String in POSES:
		var low := INF
		for key: String in _rows:
			if key.begins_with("other") and key.ends_with("|" + pose):
				for f: String in _rows[key]:
					low = minf(low, _rows[key][f][4])
		metric("wardrobe_prop_low_m_%s" % pose, low if low != INF else 0.0)

# A role change in the own view: no frame of the new prop is drawn by the own camera
func check_redress() -> void:
	var p := root.find_children("*", "Player", true, false).filter(func(n: Node) -> bool: return (n as Player).camera != null).front() as Player
	if p == null:
		check("wardrobe: a role change under the own camera draws no frame of the new prop", false, "no player")
		return
	p.camera.make_current()
	await frames(20)
	var seen := 0
	var worn := 0
	var last := Last.new()
	last.process_priority = 10000
	root.add_child(last)
	for role in ROLE_IDS:
		Roles.assign(p, role)
		for n in 20:
			await last.ran # what is drawn: after every other _process of the frame (headless has no frame_pre_draw)
			var prop := RoleWear.prop_of(p)
			worn += 1 if prop != null else 0
			seen += 1 if prop != null and draws(prop, p.camera) else 0
	check("wardrobe: a role change under the own camera draws no frame of the new prop", worn > 0 and seen == 0,
		"drawn on %d of %d frames" % [seen, worn])
	last.queue_free()

# The killcam's and the replay's body is a puppet: it dies and lives by UnitState.apply
func check_replay() -> void:
	var holder := Node3D.new()
	root.add_child(holder)
	var last := Last.new()
	last.process_priority = 10000
	root.add_child(last)
	var counts := {"alive": [0, 0], "dead": [0, 0], "again": [0, 0]}
	for team: BaseCharacter.Team in [BaseCharacter.Team.BLUE, BaseCharacter.Team.RED]:
		for role in ROLE_IDS:
			var p := ReplayPlayer.make_puppet(holder, team)
			p.process_mode = Node.PROCESS_MODE_INHERIT
			p.visible = true
			Roles.assign(p, role)
			for phase: String in counts:
				UnitState.apply(p, {"alive": phase != "dead", "pos": FLOOR + Vector3(0, 0.05, 40)})
				for n in 20:
					await last.ran
					if p.visual.is_visible_in_tree() and RoleWear.prop_of(p) != null:
						counts[phase][0] += 1
						counts[phase][1] += 1 if draws(RoleWear.prop_of(p), null) else 0
			p.queue_free()
	last.queue_free()
	holder.queue_free()
	check("wardrobe: a replay's puppet draws no prop while it is dead, and draws it alive (the killcam and the replay)",
		counts.alive[1] > 0 and counts.alive[1] == counts.alive[0] and counts.dead[0] > 0 and counts.dead[1] == 0 and counts.again[1] == counts.again[0] and counts.again[0] > 0,
		"drawn of shown frames: alive %s, dead %s, alive again %s" % [counts.alive, counts.dead, counts.again])

class Last extends Node:
	signal ran
	func _process(_delta: float) -> void:
		ran.emit()

# Presentation only: what the sim reads of a unit is the same with the prop on and off
func check_sim() -> void:
	var rows: Array = []
	for team: BaseCharacter.Team in [BaseCharacter.Team.BLUE, BaseCharacter.Team.RED]:
		for role in ROLE_IDS:
			var unit := lone_character(team, FLOOR + Vector3(0, 0.05, 30))
			Roles.assign(unit, role)
			var on := sim_read(unit)
			RoleWear.undress(unit)
			var off := sim_read(unit)
			if on != off:
				rows.append("%s %s: %s / %s" % [team, role, on, off])
			await frames(2) # the layers that hear of a new unit defer to it
			unit.queue_free()
	check("wardrobe: a prop changes no hit box or sim value (shapes, layers, health, speed)", rows.is_empty(), str(rows.slice(0, 2)))

func sim_read(unit: BaseCharacter) -> Array:
	var out: Array = [unit.collision_layer, unit.collision_mask, unit.health_component.max_hp, unit.velocity]
	for node in unit.find_children("*", "CollisionObject3D", true, false):
		var c := node as CollisionObject3D
		out.append([String(unit.get_path_to(c)), c.collision_layer, c.collision_mask, c.global_position.snapped(Vector3.ONE * 0.001)])
	for node in unit.find_children("*", "CollisionShape3D", true, false):
		var s := node as CollisionShape3D
		out.append([String(unit.get_path_to(s)), s.disabled, s.shape.get_class(), s.global_position.snapped(Vector3.ONE * 0.001)])
	return out
