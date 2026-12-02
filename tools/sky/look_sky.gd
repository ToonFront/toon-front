extends "res://tests/lib/test_case.gd"
# LOOK sheet shots of the moving sun and the cloud shade (lane sky, 2026-12-01). A map in play (AI frozen, HUD off),
# two fixed cameras (flag: a player's height near a flag; wide: over the field), the match clock set to each time.
# Runs on the base tree too (no SkyDriver there: the clock moves nothing), so one script shoots before and after.
#   godot --display-driver x11 --rendering-method gl_compatibility --fullscreen --path . --script tools/sky/look_sky.gd
#     -- map=cove out=/abs tag=head times=0,300,600
# Output: <out>/<map>_<view>_<tag>_t<time>.png at the window's size, and a "DRAWCALLS map view tag t n" line each.

func run() -> void:
	timeout_sec = 600.0
	var out := str(arg("out", ""))
	var tag := str(arg("tag", "head"))
	var map_id := str(arg("map", "cove"))
	DirAccess.make_dir_recursive_absolute(out)
	MapRegistry.select(StringName(map_id))
	await boot(3)
	await freeze_ai()
	for layer in main_node.find_children("*", "CanvasLayer", true, false):
		(layer as CanvasLayer).visible = false
	var map := main_node.get_node("Map")
	var sun := map.get_node("Sun") as DirectionalLight3D
	var driver := sun.get_node_or_null("SkyDriver") # untyped: the base tree has no SkyDriver class
	print("LOOKSKY map %s tag %s driver %s" % [map_id, tag, driver != null])
	var cam := Camera3D.new()
	main_node.add_child(cam)
	cam.make_current()
	var spot: Vector3 = (flags()[1] as Node3D).global_position if flags().size() > 1 else Vector3.ZERO
	gm.process_mode = Node.PROCESS_MODE_DISABLED # this script sets the clock
	for c in characters():
		c.process_mode = Node.PROCESS_MODE_DISABLED
	for view in ["flag", "wide"]:
		if view == "flag":
			cam.fov = 60.0
			cam.global_position = spot + Vector3(6.0, 3.2, 9.0)
			cam.look_at(spot + Vector3(0, 0.8, 0))
		else:
			cam.fov = 70.0
			cam.global_position = spot + Vector3(-18.0, 14.0, 24.0)
			cam.look_at(spot)
		for t in str(arg("times", "0,300,600")).split(","):
			gm.match_time = float(t) + 0.01
			if driver:
				driver.set("shown_at", -1.0)
			await frames(6)
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png(out.path_join("%s_%s_%s_t%s.png" % [map_id, view, tag, t]))
			# L-D1: draw calls of this frame, the same counter on the base and the head (median of 5 frames)
			var dc: Array = []
			for i in 5:
				await RenderingServer.frame_post_draw
				dc.append(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
			dc.sort()
			print("DRAWCALLS %s %s %s t%s %d" % [map_id, view, tag, t, dc[2]])
	check("look sky shots", true)
	await unboot()
