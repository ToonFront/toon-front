extends SceneTree
# Shoots the look-gate corner (scenes/dev/look_corner.tscn) from the cameras that scene carries under "Shots",
# and prints what each view costs to draw. It needs a real window (a headless engine draws nothing); to keep that
# window off the desktop, run it inside a headless mutter with its own Xwayland:
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1280x720 --wayland-display corner-shots -- \
#     sh -c 'env -u WAYLAND_DISPLAY godot --display-driver x11 --path . --script tools/snapshot_corner.gd -- out=/abs/dir'
#
# Arguments: out=<dir> (default user://), shots=a,b (default: every camera under Shots), scene=<res path>.
# Output: <out>/<camera name>.png and two lines per shot, the view as it is and the same view without the units
# (a unit is a 20 000 triangle mesh drawn in several passes: it can cost more than the whole corner):
#   RENDER shot=<name> units=<1|0> draw_calls=<n> primitives=<n> objects=<n> frame_ms=<wall mean>

const SCENE := "res://scenes/dev/look_corner.tscn"

func _initialize() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.split("=", true, 1)
		if kv.size() == 2:
			args[kv[0]] = kv[1]
	GameSettings.config_path = "" # a probe never reads or writes the player's settings
	_run(args)

func _run(args: Dictionary) -> void:
	var out: String = args.get("out", "user://")
	DirAccess.make_dir_recursive_absolute(out)
	await process_frame
	var corner: Node = (load(args.get("scene", SCENE)) as PackedScene).instantiate()
	root.add_child(corner)
	current_scene = corner
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var wanted: PackedStringArray = String(args.get("shots", "")).split(",", false)
	for i in 90: # shaders compile, the units settle on the ground and take up their idle stance
		await process_frame
	for node in corner.get_node("Shots").get_children():
		var camera := node as Camera3D
		if camera == null or (not wanted.is_empty() and not wanted.has(camera.name)):
			continue
		camera.make_current()
		for i in 20:
			await process_frame
		var units := corner.get_node_or_null("Units") as Node3D
		for with_units: bool in [false, true]:
			if units:
				units.visible = with_units
			for i in 10:
				await process_frame
			var draws := 0.0
			var prims := 0.0
			var objects := 0.0
			var start := Time.get_ticks_usec()
			for i in 60:
				await process_frame
				draws += RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
				prims += RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
				objects += RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME)
			print("RENDER shot=%s units=%d draw_calls=%d primitives=%d objects=%d frame_ms=%.2f" % [camera.name, int(with_units), roundi(draws / 60.0), roundi(prims / 60.0), roundi(objects / 60.0),
				(Time.get_ticks_usec() - start) / 60000.0])
		await RenderingServer.frame_post_draw
		var path := "%s/%s.png" % [out, camera.name]
		root.get_texture().get_image().save_png(path)
		print("SHOT ", path)
	quit()
