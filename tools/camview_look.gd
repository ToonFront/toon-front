extends "res://tools/camview_gap.gd"
# Lane camview LOOK frames: the same shot in SHOULDER and CENTRED, crosshair on a foe's chest. Needs a window:
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1366x768 --wayland-display tf-camview -- \
#     sh -c 'env -u WAYLAND_DISPLAY godot --display-driver x11 --resolution 1366x768 --path . \
#       --script tools/camview_look.gd -- map=cove out=/abs/dir'
# Shots (<out>/<shot>_<mode>.png): fountain (the Cove fountain as cover, the foe hugging its far side, 7 m), peek (the
# first cover-point pair on the map where the SHOULDER camera sees the chest and the gun is blocked), crate (a crate-like
# piece, the foe behind it, 10 m), below (a foe 3 m ahead and 1.5 m lower, on a block in open sky).

const LIFT := Vector3(0.0, 60.0, 400.0)

var _out := ""

func run() -> void:
	timeout_sec = 600.0
	_out = str(arg("out", "user://"))
	DirAccess.make_dir_recursive_absolute(_out)
	await boot(1)
	await freeze_ai()
	await frames(10)
	var p: Player = null
	for n in root.get_tree().get_nodes_in_group("characters"):
		if n is Player and (n as Player).is_multiplayer_authority():
			p = n
			break
	p.set_physics_process(true) # freeze_ai stopped every character; the own one moves and its camera must be the view
	p.camera.current = true
	print("LOOKPLAYER %s team=%d cam_current=%s" % [p.name, p.team, str(p.camera.current)])
	await frames(int(arg("settle", 480))) # the opening radio card goes before the first shot
	_space = p.get_world_3d().direct_space_state
	_pivot_y = p.camera_pivot.position.y
	_chest = p.aim_height
	_gun_local = Basis(Vector3.UP, -p.rotation.y) * (ShotLine.gun_point(p) - p.global_position)
	_arm_mask = p.spring_arm.collision_mask
	var foe := gm.player_scene.instantiate() as Player
	foe.character_name = "LookFoe"
	gm._enter_match(foe, BaseCharacter.Team.RED, LIFT + Vector3(0, 0.05, -60))
	await frames(3)
	foe.set_physics_process(false)
	foe.set_process_input(false)
	foe.set_process_unhandled_input(false)
	var cover := main_node.find_child("Cover", true, false)
	var shots := {} # shot -> [shooter feet, foe feet]
	for piece in cover.get_children():
		var box := _aabb(piece)
		if box.size == Vector3.ZERO:
			continue
		var nm := str(piece.name).to_lower()
		var foes := _cover_points(box)
		if foes.is_empty():
			continue
		if nm.contains("fountain") and not shots.has("fountain"):
			shots.fountain = _opposite(box, foes[0], 7.0)
		if (nm.contains("crate") or nm.contains("box")) and not shots.has("crate"):
			shots.crate = _opposite(box, foes[0], 10.0)
		if not shots.has("peek"):
			for f in foes:
				for s in _shooter_spots(box):
					var r := _pair(s, f + Vector3(0, _chest, 0), Vector3(CameraRig.SHOULDER.x, CameraRig.SHOULDER.y, 0.0), CameraRig.ARM_LENGTH)
					if r.false_hope == 1 and s.distance_to(f) < 12.0 and not shots.has("peek"):
						shots.peek = [s, f]
	var pad := [LIFT + Vector3(0, 1.5, 0), LIFT + Vector3(0, 0, -3)]
	var b := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(1.2, 1.5, 1.2)
	cs.shape = bs
	b.add_child(cs)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = bs.size
	mi.mesh = bm
	b.add_child(mi)
	root.add_child(b)
	b.global_position = LIFT + Vector3(0, 0.75, 0)
	var floor_b := b.duplicate()
	root.add_child(floor_b)
	(floor_b.get_child(0) as CollisionShape3D).shape = BoxShape3D.new()
	((floor_b.get_child(0) as CollisionShape3D).shape as BoxShape3D).size = Vector3(40, 1, 40)
	var fm := BoxMesh.new()
	fm.size = Vector3(40, 1, 40)
	(floor_b.get_child(1) as MeshInstance3D).mesh = fm
	floor_b.global_position = LIFT + Vector3(0, -0.5, 0)
	shots.below = pad
	for shot in shots:
		var pair: Array = shots[shot]
		print("LOOKSPOT %s shooter=%s foe=%s" % [shot, str(pair[0]), str(pair[1])])
		for m in [0, 1]:
			p.camera_pivot.set("mode", m)
			p.velocity = Vector3.ZERO
			p.global_position = pair[0] + Vector3(0, 0.05, 0)
			foe.global_position = pair[1]
			var to: Vector3 = pair[0] - pair[1]
			foe.rotation.y = atan2(to.x, to.z)
			var chest: Vector3 = pair[1] + Vector3(0, foe.aim_height, 0)
			for k in 8: # turn the body and pitch the rig until the lens axis runs through the chest
				var d := (chest - p.camera.global_position).normalized()
				var fwd := -p.camera.global_transform.basis.z
				p.rotation.y += wrapf(atan2(-d.x, -d.z) - atan2(-fwd.x, -fwd.z), -PI, PI)
				p.camera_pivot.rotation.x = clampf(p.camera_pivot.rotation.x + asin(clampf(d.y, -1, 1)) - asin(clampf(fwd.y, -1, 1)), CameraRig.PITCH_MIN, CameraRig.PITCH_MAX)
				await frames(6)
			await frames(20)
			p.camera.current = true
			await frames(2)
			print("LOOKCAM %s %s mode=%d arm_x=%.2f lens=%s pitch=%.1f" % [shot, ["shoulder", "centred"][m], int(p.camera_pivot.get("mode")), p.spring_arm.position.x, str(p.camera.global_position), rad_to_deg(p.camera_pivot.rotation.x)])
			await RenderingServer.frame_post_draw
			var path := "%s/%s_%s.png" % [_out, shot, ["shoulder", "centred"][m]]
			root.get_texture().get_image().save_png(path)
			print("SHOT ", path)
	p.camera_pivot.set("mode", 0)
	await unboot()

## [shooter feet, foe feet]: the shooter `dist` m from the piece on the far side from the foe's cover point
func _opposite(box: AABB, foe: Vector3, dist: float) -> Array:
	var c := box.get_center()
	var dir := Vector3(c.x - foe.x, 0, c.z - foe.z).normalized()
	for extra in [0.0, 2.0, -2.0, 4.0]:
		var g := _ground(c.x + dir.x * (dist + extra), c.z + dir.z * (dist + extra), box.position.y)
		if not is_nan(g.x):
			return [g, foe]
	return [c + dir * dist, foe]
