extends "res://tests/lib/test_case.gd"
# World gag shots (lane gags): one tile per world gag kind on the Cove, "before" (the world gags switched off: the spot
# as the base tree shows it) and "after" (the gag in the middle of its act), through the same camera, plus each role
# tool's word on a kill seen from 20 m and a close kill at 5 m. A headless engine draws nothing: run it inside a
# headless mutter (tools/map_kit/README.md step 6), desktop 16x9:
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1920x1080 --wayland-display gags-shots -- \
#     sh -c 'env -u WAYLAND_DISPLAY timeout 900 godot --display-driver x11 --fullscreen --path . \
#       --script tools/snapshot_world_gags.gd -- out=/abs/dir'
#
# Output: <out>/<kind>_before.png, <kind>_after.png, tool_<role>.png, close_before.png, close_after.png, and a line a tile:
#   TILE kind=<kind> spot=<name> cam_m=<distance> at=<s into the act>

const WORLD_PATH := "res://scripts/gags/world_gags.gd"
const FrameProbe := preload("res://tests/lib/frame_probe.gd")
const CAM_M := 7.0 # the camera's distance from the piece
const CAM_UP := 2.2
const AT_SHARE := 0.3 # the "after" frame: this share into the act's run
const AT_KIND := {&"fish_leap": 0.5} # the fish at the top of its leap (sin(u * PI) peaks at u = 0.5; ruling 15)

var _out := ""

func run() -> void:
	timeout_sec = 900.0
	_out = str(arg("out", ProjectSettings.globalize_path("user://world_gag_shots")))
	DirAccess.make_dir_recursive_absolute(_out)
	MapRegistry.select(&"cove")
	var world: Script = load(WORLD_PATH)
	# the spots and their pieces, read from a match with the gags on
	await boot(11)
	await freeze_ai()
	var node := get_first_node_in_group("world_gags")
	# the map's art as probe bodies (the gag pieces hidden), to find a camera side with a clear view of each piece
	if node:
		node.visible = false
	var holder := Node3D.new()
	root.add_child(holder)
	FrameProbe.build(main_node.get_node("Map"), holder)
	await frames(3)
	var space := root.get_world_3d().direct_space_state
	if node:
		node.visible = true
	var shots: Array = [] # [kind, spot, home, away]
	var done := {}
	for p: Node3D in (node.get("pieces") if node else []):
		var kind: StringName = p.get("kind")
		if done.has(kind) or (str(arg("kinds", "")) != "" and not str(arg("kinds", "")).split(",").has(String(kind))):
			continue
		done[kind] = true
		var home: Vector3 = p.get("home")
		var away := Vector3(home.x, 0.0, home.z).normalized() * -1.0 # look outward from the map's middle
		if away.length() < 0.5:
			away = Vector3.FORWARD
		away = _clear_side(space, home, away, (node.get("pieces") as Array).map(func(q: Node3D) -> Vector3: return q.get("home")))
		shots.append([kind, p.get("spot_name"), home, away])
	holder.queue_free()
	await unboot()
	# before: the same cameras with the world gags off
	world.set("enabled", false)
	await boot(11)
	await freeze_ai()
	for s: Array in shots:
		var cam := _camera(s[2], s[3])
		await frames(6)
		(await grab()).save_png(_out.path_join("%s_before.png" % s[0]))
		cam.queue_free()
	await unboot()
	world.set("enabled", true)
	# after: each piece poked, shot AT_SHARE into its run
	await boot(11)
	await freeze_ai()
	node = get_first_node_in_group("world_gags")
	for s: Array in shots:
		var p: Node3D = null
		for q: Node3D in node.get("pieces"):
			if q.get("kind") == s[0]:
				p = q
				break
		var cam := _camera(s[2], s[3])
		await frames(6)
		p.call("poke", (s[2] as Vector3) - (s[3] as Vector3) * 2.0)
		var at := float(p.call("tune", "run")) * float(AT_KIND.get(s[0], AT_SHARE))
		await sim_seconds(at)
		(await grab()).save_png(_out.path_join("%s_after.png" % s[0]))
		var r := _rect(cam, p)
		var vp := Rect2(Vector2.ZERO, root.get_visible_rect().size)
		var inside := r.size.x > 0.0 and vp.has_point(r.get_center()) and r.intersection(vp).get_area() >= 0.0005 * vp.get_area()
		print("TILE kind=%s spot=%s cam_m=%.1f at=%.2f rect=%s inframe=%s" % [s[0], s[1], CAM_M, at, str(r), "yes" if inside else "NO"])
		check("LOOK %s: the piece's drawn rect is inside the after frame" % s[0], inside, str(r))
		cam.queue_free()
	if str(arg("kinds", "")) == "":
		await _kills()
	await unboot()

## The camera side nearest `away` (16 yaws) whose eye sees the piece's foot, middle and top with no art between
func _clear_side(space: PhysicsDirectSpaceState3D, home: Vector3, away: Vector3, others: Array = []) -> Vector3:
	var best := away
	var best_score := -1.0
	for k in 16:
		var dir := away.rotated(Vector3.UP, TAU * k / 16.0)
		var eye := home - dir * CAM_M + Vector3.UP * CAM_UP
		var clear := 0
		for h: float in [0.3, 0.8, 1.6]:
			var q := PhysicsRayQueryParameters3D.create(eye, home + Vector3.UP * h, FrameProbe.PROBE_LAYER)
			if space.intersect_ray(q).is_empty():
				clear += 1
		var crowd := 0 # another piece within 2.5 m of the sight line (from the eye to this piece) fills the frame
		for o: Vector3 in others:
			if o.distance_to(home) < 0.5:
				continue
			var seg := Geometry3D.get_closest_point_to_segment(o + Vector3.UP, eye, home + Vector3.UP * 0.8)
			if seg.distance_to(o + Vector3.UP) < 2.5:
				crowd += 1
		var score := clear * 10.0 - crowd * 5.0 - absf(wrapf(TAU * k / 16.0, -PI, PI))
		if score > best_score:
			best_score = score
			best = dir
	print("SIDE %s score=%.1f" % [str(home.snapped(Vector3.ONE)), best_score])
	return best

## A camera CAM_M from `home`, on the map's side of it, looking at it
func _camera(home: Vector3, away: Vector3) -> Camera3D:
	var cam := Camera3D.new()
	root.add_child(cam)
	var player_cam := root.get_camera_3d()
	cam.fov = player_cam.fov if player_cam else 75.0
	cam.global_position = home - away * CAM_M + Vector3.UP * CAM_UP
	cam.look_at(home + Vector3.UP * 0.8, Vector3.UP)
	cam.make_current()
	return cam

## The role words at 20 m (one kill a role) and the close kill at 5 m
func _kills() -> void:
	var blue := team_units(BaseCharacter.Team.BLUE)
	var red := team_units(BaseCharacter.Team.RED)
	var killer: BaseCharacter = blue[1]
	var victim: BaseCharacter = red[1]
	var gags := get_first_node_in_group("kill_gags")
	for role: StringName in KillGags.TOOL_GAGS:
		Roles.assign(killer, role)
		await frames(2)
		var cam := _kill_camera(victim, killer, 20.0)
		await frames(4)
		victim.health_component.take_damage(10000.0, false, killer, Vector3.INF)
		var shot: Image = null
		for f in 40: # the first frame the word is up, 6 frames in (past its pop)
			await physics_frame
			var words: Node = gags.get("words") if gags else null
			if words and not (words.call("words") as Array).is_empty():
				await frames(6)
				shot = await grab()
				break
		if shot:
			shot.save_png(_out.path_join("tool_%s.png" % role))
		print("TILE tool=%s word=%s" % [role, "yes" if shot else "no"])
		cam.queue_free()
		await _revive(victim)
	var cam := _kill_camera(victim, killer, 5.0)
	await frames(6)
	(await grab()).save_png(_out.path_join("close_before.png"))
	victim.health_component.take_damage(10000.0, false, killer, Vector3.INF)
	await sim_seconds(0.45)
	(await grab()).save_png(_out.path_join("close_after.png"))
	cam.queue_free()

func _kill_camera(victim: BaseCharacter, killer: BaseCharacter, range_m: float) -> Camera3D:
	var at := victim.global_position
	var away := Vector3(at.x - killer.global_position.x, 0.0, at.z - killer.global_position.z).normalized()
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.global_position = at - away * range_m + Vector3.UP * 1.7
	cam.look_at(at + Vector3.UP * 1.0, Vector3.UP)
	cam.make_current()
	return cam

func _revive(unit: BaseCharacter) -> void:
	gm.blue_tickets = maxi(gm.blue_tickets, 50)
	gm.red_tickets = maxi(gm.red_tickets, 50)
	gm._respawn_at.erase(unit)
	gm._respawn(unit)
	await frames(2)

func grab() -> Image:
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()

## The screen rect of what the piece draws now (its visible meshes, or the stall it borrows); empty when behind the lens
func _rect(cam: Camera3D, p: Node3D) -> Rect2:
	var meshes: Array = p.find_children("*", "MeshInstance3D", true, false)
	meshes.append_array(p.get("_stall") as Array)
	var r := Rect2()
	var any := false
	for m in meshes:
		var mi := m as MeshInstance3D
		if mi == null or not mi.is_visible_in_tree():
			continue
		var box := mi.global_transform * mi.get_aabb()
		for i in 8:
			var c := box.get_endpoint(i)
			if cam.is_position_behind(c):
				continue
			var q := cam.unproject_position(c)
			r = Rect2(q, Vector2.ZERO) if not any else r.expand(q)
			any = true
	return r
