extends "res://tests/lib/test_case.gd"
# Lane coverline, LOOK frames for step D (the blocked mark) and the fountain (step B), 1366x768, whole frames:
#   fountain   behind the Cove's PlazaFountain (north of it: it stands on the north edge), a foe across the basin to the south
#   crate_mark_on  behind NorthLaneCrateWest, where the sweep's worst spot is: the blocked mark on
#   sandbags_stand / sandbags_crouch  behind DistrictSandbagsWest (a horseshoe open to the east), standing and crouched
# Run it twice under mutter headless (the monitor sets the size), shot_skin=0 (the old hull, "before") and 1 ("after"):
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1366x768 --wayland-display lk-$$ -- sh -c \
#     "env -u WAYLAND_DISPLAY TF_NO_PUBLIC_SERVER=1 timeout 300 godot --display-driver x11 --rendering-method gl_compatibility \
#      --fullscreen --path . --script tools/look/coverline_look.gd -- out=<dir> tag=skin1"

const FOUNTAIN := Vector3(0.0, 0.0, -38.5)
const BAGS := Vector3(-33.0, 0.0, -1.0)

var out := ""
var tag := ""
var p: Player
var foe: BaseCharacter
var cross: Crosshair

func run() -> void:
	timeout_sec = 280.0
	out = str(arg("out", ProjectSettings.globalize_path("user://coverline_look")))
	tag = str(arg("tag", "shot"))
	DirAccess.make_dir_recursive_absolute(out)
	print("WINDOW %s canvas %s skin %s" % [root.get_texture().get_size(), root.get_visible_rect().size, ShotSkin.enabled])
	MapRegistry.select(&"cove")
	await boot(5)
	p = player()
	for c in team_units(BaseCharacter.Team.RED if p.team == BaseCharacter.Team.BLUE else BaseCharacter.Team.BLUE):
		if foe == null and not c.health_component.is_dead:
			foe = c
	cross = main_node.get_node("HUD").crosshair
	await sim_seconds(9.0) # the opening line of the commander has gone
	await freeze_ai()
	p.set_physics_process(true)
	foe.set_physics_process(true) # its body is drawn where its physics puts it
	p.force_mouse_focus = true
	# the fountain stands at the map's north edge (play_north %s): the foe 11 m NORTH of it stood in the cliff, undrawn.
	# The player is 2.4 m north of its centre and 0.9 m to the side of the spout, the foe 9 m south of the centre
	print("LOOK north edge z %s, fountain z %s" % [MapRegistry.active().play_north, FOUNTAIN.z])
	await _frame("fountain", FOUNTAIN + Vector3(0.9, 0.0, -2.4), FOUNTAIN + Vector3(0.9, 0.0, 9.0), "torso")
	# the crate the sweep names worst (parallax: the camera sees over it, the gun, 0.4 m lower, does not): mark on
	var crate := main_node.find_child("NorthLaneCrateWest", true, false) as Node3D
	if crate != null:
		var from := Vector3(-29.1, -0.2, -43.6)
		var along := Vector3(crate.global_position.x - from.x, 0.0, crate.global_position.z - from.z).normalized()
		await _frame("crate_mark_on", from, crate.global_position + along * 9.0, "torso")
	# the sandbags are a 1.2 m horseshoe open to the east: the nearest standing spot is 2.1 m east of the middle (the walk box
	# and the capsule), the foe 12 m west past the back wall. Standing, then crouched (the camera lower, the gun point not)
	await _frame("sandbags_stand", BAGS + Vector3(2.1, 0.0, 0.0), BAGS + Vector3(-12.0, 0.0, 0.0), "torso")
	await _frame("sandbags_crouch", BAGS + Vector3(2.1, 0.0, 0.0), BAGS + Vector3(-12.0, 0.0, 0.0), "crouch_torso")
	MapRegistry.reset()

func _ground(at: Vector3) -> Vector3:
	var hit := root.world_3d.direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3.UP * 1.5, at + Vector3.DOWN * 4.0, ShotSkin.unit_mask()))
	return hit.position + Vector3.UP * 0.05 if not hit.is_empty() else at + Vector3.UP * 0.5

func _stage(from: Vector3, to: Vector3, aim: String) -> void:
	var down := aim.begins_with("crouch_") # crouched behind the cover: the key does not reach a frozen player, so the move state is driven
	aim = aim.trim_prefix("crouch_")
	var moves := Moves.of(p)
	for i in 14:
		Crouch.tick(p, moves, down)
	p.set_physics_process(not down) # a running step would stand it up again (nothing holds the key)
	from = _ground(from)
	to = _ground(to)
	for i in 3:
		place(foe, to, rad_to_deg(yaw_towards(to, from)))
		place(p, from, rad_to_deg(yaw_towards(from, to)))
		foe.visible = true # the opening fly-in hid the far units (CullView's replay rule) and frozen, nothing draws them again
		await frames(12)
	var point := head_point(foe) if aim == "head" else body_point(foe)
	if aim == "legs":
		point = foe.global_position + Vector3.UP * 0.5
	elif aim == "low":
		point = foe.global_position + Vector3.UP * 0.25
	for k in 3: # turn by what the over-the-shoulder camera still misses
		var fwd := -p.camera.global_basis.z
		var dir := point - p.camera.global_position
		p.rotate_y(Vector2(fwd.x, fwd.z).angle_to(Vector2(dir.x, dir.z)) * -1.0)
		place(p, from, rad_to_deg(p.rotation.y))
		place(foe, to, rad_to_deg(yaw_towards(to, from)))
		await aim_at(p, point)
	await frames(3)

func _mark() -> BlockedMark:
	return cross.get_node_or_null(BlockedMark.NODE_NAME) as BlockedMark

func _probe(from: Vector3, to: Vector3, aim: String) -> bool:
	await _stage(from, to, aim)
	var m := _mark()
	print("LOOKPROBE from %s aim %s: crouch %.2f gun y %.2f, mark %s blocked %s stop %.2f m before aim" % [from, aim, Crouch.amount_of(p), ShotLine.gun_point(p).y - p.global_position.y, m != null, m.blocked if m else false, m.stop_point.distance_to(m.aim_point) if m else -1.0])
	return m != null and m.is_visible_in_tree() and m.blocked

func _frame(name: String, from: Vector3, to: Vector3, aim: String) -> void:
	await _stage(from, to, aim)
	await RenderingServer.frame_post_draw
	var m := _mark()
	var shown: bool = m != null and m.is_visible_in_tree() and m.blocked
	var meshes := foe.find_children("*", "MeshInstance3D", true, false)
	var drawn := 0
	for node in meshes:
		drawn += int((node as MeshInstance3D).is_visible_in_tree())
	print("LOOKDBG crouch %.2f gun y %.2f" % [Crouch.amount_of(p), ShotLine.gun_point(p).y - p.global_position.y])
	print("LOOKDBG foe meshes %d drawn %d, screen %s behind %s, camera %s, scale %s" % [meshes.size(), drawn, p.camera.unproject_position(foe.global_position + Vector3.UP), p.camera.is_position_behind(foe.global_position), p.camera.global_position, foe.scale])
	var path := out.path_join("%s_%s.png" % [name, tag])
	root.get_texture().get_image().save_png(path)
	print("LOOK %s %s: foe %s visible %s dead %s, mark %s, ray 2 stops %.2f m before the aim point, player %s, foe %s, aim %s -> %s" % [name, tag, foe.name, foe.is_visible_in_tree(), foe.health_component.is_dead, shown,
		m.stop_point.distance_to(m.aim_point) if m else -1.0, p.global_position, foe.global_position, aim, path])
