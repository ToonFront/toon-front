extends "res://tests/lib/test_case.gd"
# Lane tools LOOK frames: the player in a match, shot from the real shoulder camera, one staged moment a pick.
# A headless engine draws nothing: run it inside a headless mutter (like tools/snapshot_kits.gd):
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1486x868 --wayland-display tools-look -- \
#     sh -c 'env -u WAYLAND_DISPLAY TF_NO_PUBLIC_SERVER=1 timeout 600 godot --display-driver x11 --resolution 1366x768 \
#       --fixed-fps 60 --path . --script tools/look_tools.gd -- out=/abs/dir shots=grapnel tag=after'
#
# shots=grapnel: a hook to a roof top (a landing off the walking map, the highest rise near a flag of the Cove).
#   Frames: <tag>_grapnel_aim.png (the crosshair on the wall under the roof: the marker or the refusal),
#   <tag>_grapnel_on_top.png (0.5 s after the pull ended). "LOOK grapnel spot=..." prints the place; give it back as
#   spot=x,y,z,ax,ay,az to shoot the same place on another tree (the base refuses the throw: its frame shows that).
# Field access is dynamic where the base lacks a name, so the base tree shoots the same moments ("before").

var _out := ""
var _tag := ""

func run() -> void:
	timeout_sec = 500.0
	_out = arg("out", "user://tools_look")
	DirAccess.make_dir_recursive_absolute(_out)
	_tag = arg("tag", "after")
	var shots: PackedStringArray = str(arg("shots", "grapnel")).split(",")
	await boot(5)
	await freeze_ai()
	var p := player()
	p.set_physics_process(true)
	p.force_mouse_focus = true
	for u: BaseCharacter in characters(): # nobody walks into the frame: the bots stand far off
		if u != p:
			u.global_position += Vector3(0.0, -300.0, 0.0)
	if shots.has("grapnel"):
		await shoot_grapnel(p)
	await unboot()

func bark_up() -> bool:
	for card in root.find_children("*", "RadioCard", true, false):
		if (card as CanvasItem).is_visible_in_tree():
			return true
	return false

func shot(file: String) -> void:
	var waited := 0.0
	while bark_up() and waited < 20.0:
		await sim_seconds(0.25)
		waited += 0.25
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	img.save_png(_out.path_join("%s_%s.png" % [_tag, file]))
	print("LOOK file=%s_%s.png %dx%d" % [_tag, file, img.get_width(), img.get_height()])

func stand(p: Player, role: StringName, at: Vector3, aim: Vector3) -> Node:
	var state: Node = Roles.assign(p, role)
	place(p, at)
	p.rotation.y = yaw_towards(at, Vector3(aim.x, at.y, aim.z))
	await frames(10)
	state.tool_cooldown = 0.0
	await aim_at(p, aim)
	await frames(4)
	return state

## The place of the grapnel frame: [feet, aim point] with the highest rise onto a top off the navmesh, within 25 m of
## a flag, the wall 5-10 m away (so the roof fills the frame). [] when the tree takes no such throw.
func roof_spot(p: Player) -> Array:
	var nav_map := p.get_world_3d().navigation_map
	var space := p.get_world_3d().direct_space_state
	var best: Array = []
	var best_rise := 2.9
	for f: CapturePoint in flags():
		for ix in range(-12, 13):
			for iz in range(-12, 13):
				var at := f.global_position + Vector3(ix * 2.0, 0.0, iz * 2.0)
				var near := NavigationServer3D.map_get_closest_point(nav_map, at)
				if Vector2(near.x - at.x, near.z - at.z).length() > 0.6:
					continue
				p.global_position = near
				var origin := near + Vector3(0.0, 1.4, 0.0)
				for b in 8:
					var a := TAU * b / 8.0
					var dir := Vector3(sin(a), 0.0, -cos(a))
					var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, origin + dir * Grapnel.RANGE, 1))
					if hit.is_empty() or origin.distance_to(hit.position) < 5.0 or origin.distance_to(hit.position) > 10.0:
						continue
					var path := Grapnel.plan(p, origin, dir)
					if path.is_empty():
						continue
					var land: Vector3 = path.back()
					if land.y - near.y > best_rise and not Grapnel.walkable(p, land):
						best_rise = land.y - near.y
						best = [near, hit.position, land]
	return best

func shoot_grapnel(p: Player) -> void:
	var found_wall := Vector3.ZERO
	var feet := Vector3.ZERO
	var aim := Vector3.ZERO
	var given: PackedStringArray = str(arg("spot", "")).split(",")
	if given.size() == 6:
		feet = Vector3(float(given[0]), float(given[1]), float(given[2]))
		aim = Vector3(float(given[3]), float(given[4]), float(given[5]))
		found_wall = aim
	else:
		var found := roof_spot(p)
		if found.is_empty():
			print("LOOK grapnel none: this tree takes no throw onto a top off the walking map (give spot=...)")
			return
		feet = found[0]
		found_wall = found[1]
		aim = found[1] # the wall point the level eye ray hit; the sweep below finds the camera's own ray onto that top
	print("LOOK grapnel spot=%.2f,%.2f,%.2f,%.2f,%.2f,%.2f" % [feet.x, feet.y, feet.z, aim.x, aim.y, aim.z])
	var state: Node = await stand(p, &"boarder", feet, aim)
	# the spot was found along a level ray from the eyes; the shoulder camera's ray runs elsewhere: sweep the camera's
	# pitch (-22.5..+22.5 deg) and yaw (-6..+6 deg) until ITS ray (the one the F key uses) takes the hook onto a top off the
	# walking map; keep the highest such landing
	var layers := root.find_children("*", "RoleLayer", true, false)
	if not layers.is_empty():
		var pitch0: float = p.camera_pivot.rotation.x
		var yaw0: float = p.rotation.y
		var best := [-1.0, pitch0, yaw0, Vector3.ZERO]
		var sp := p.get_world_3d().direct_space_state
		var eye_path := Grapnel.plan(p, feet + Vector3(0, 1.4, 0), (Vector3(found_wall.x, feet.y + 1.4, found_wall.z) - (feet + Vector3(0, 1.4, 0))).normalized())
		print("LOOK grapnel diag: real feet y %.2f; the level eye ray now plans %d points%s" % [p.global_position.y, eye_path.size(), (" to " + str(eye_path.back())) if not eye_path.is_empty() else ""])
		for pt: Vector3 in [found_wall]:
			var tp := sp.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(pt.x, 7.5, pt.z), Vector3(pt.x, -0.5, pt.z), 1))
			print("LOOK grapnel diag: top over the wall point %s: %s normal %s" % [str(pt), str(tp.get("position", "-")), str(tp.get("normal", "-"))])
		var r0: Array = layers[0].call("_player_ray")
		var h0 := p.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(r0[0], r0[0] + r0[1] * 40.0, 1))
		print("LOOK grapnel camera ray: from %s (feet %s) dir %s hit %s at %.1f m normal %s" % [str((r0[0] as Vector3).snapped(Vector3.ONE * 0.1)), str(p.global_position.snapped(Vector3.ONE * 0.1)), str((r0[1] as Vector3).snapped(Vector3.ONE * 0.01)),
			str(h0.get("position", "-")), (r0[0] as Vector3).distance_to(h0.get("position", r0[0])), str(h0.get("normal", "-"))])
		for iy in range(-4, 5):
			for ip in range(-30, 31):
				p.rotation.y = yaw0 + deg_to_rad(iy * 1.5)
				p.camera_pivot.rotation.x = pitch0 + deg_to_rad(ip * 0.75)
				await frames(1)
				var ray: Array = layers[0].call("_player_ray")
				var path := Grapnel.plan(p, ray[0], ray[1])
				if not path.is_empty() and path.back().y - p.global_position.y > best[0] and not Grapnel.walkable(p, path.back()):
					best = [path.back().y - p.global_position.y, p.camera_pivot.rotation.x, p.rotation.y, path.back()]
		p.rotation.y = best[2]
		p.camera_pivot.rotation.x = best[1]
		await frames(2)
		print("LOOK grapnel camera sweep: best rise=%.1f lands=%s (pitch %+.1f deg, yaw %+.1f deg off the spot's aim)" % [best[0], str((best[3] as Vector3).snapped(Vector3.ONE * 0.1)), rad_to_deg(best[1] - pitch0), rad_to_deg(best[2] - yaw0)])
	await sim_seconds(0.4)
	await shot("grapnel_aim")
	Input.action_press(&"role_tool")
	await frames(2)
	Input.action_release(&"role_tool")
	if state.pull == null and not layers.is_empty(): # the F key did not reach the layer in this run: the same call it makes
		print("LOOK grapnel F press took no pull; RoleLayer.use_player_tool() -> %s" % layers[0].call("use_player_tool"))
	var pulled: bool = state.pull != null
	var t := 0.0
	while state.pull != null and t < 4.0:
		await frames(1)
		t += TICK
	await sim_seconds(0.5)
	var at := p.global_position
	print("LOOK grapnel pulled=%s seconds=%.2f from=%s to=%s rise=%.1f on_floor=%s on_navmesh=%s" % [pulled, t, str(feet.snapped(Vector3.ONE * 0.1)), str(at.snapped(Vector3.ONE * 0.1)),
		at.y - feet.y, p.is_on_floor(), Grapnel.walkable(p, at)])
	await shot("grapnel_on_top")
	# the way down: the shoulder camera looks back over the edge the player came up
	p.rotation.y = yaw_towards(at, Vector3(feet.x, at.y, feet.z))
	await frames(6)
	await aim_at(p, feet)
	await frames(6)
	await shot("grapnel_look_down")
