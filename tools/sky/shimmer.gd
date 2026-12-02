extends "res://tests/lib/test_case.gd"
# Shadow shimmer of a moving sun (lane sky, 2026-12-01). A still scene (no unit, no animal, no sea, no HUD), a fixed
# camera, the sun on the match clock at the in-game rate: the mean pixel change from one frame to the next
# (Image.compute_image_metrics, 0-255 a channel), the largest single frame, and how many frames changed at all.
# Variants: still (no travel: the base), step (the preset's sun_step_s) and crawl (a new sun every frame).
# Needs a real GL context, so not headless (tools/sky/shimmer.sh runs it in a headless compositor):
#   godot --display-driver x11 --rendering-method gl_compatibility --fixed-fps 60 --path . --script tools/sky/shimmer.gd
#     -- map=cove frames=600 views=flag,wide variants=still,step,crawl clouds=0
# Prints one "SHIMMER {json}" a view and variant, and checks the bar: the still base changes 0.0000 a frame (cove,
# 2026-12-01); a moving sun may add MOST_MEAN at the in-game rate. The planted fault (crawl: a new sun every frame)
# must be over it: cove 0.0044 / 0.0025 (flag / wide) against step 0.0011 / 0.0006.

const MOST_MEAN := 0.002 ## mean change a frame, 0-255 a channel: base still (0) + a margin under the crawl
const MOST_POP := 0.25 ## the largest single frame (a step's jump)

func run() -> void:
	timeout_sec = 880.0
	var n := int(arg("frames", 600))
	var views := str(arg("views", "flag,wide")).split(",")
	var variants := str(arg("variants", "still,step,crawl")).split(",")
	MapRegistry.select(StringName(str(arg("map", "cove"))))
	await boot(3)
	await freeze_ai()
	for layer in main_node.find_children("*", "CanvasLayer", true, false):
		(layer as CanvasLayer).visible = false
	for c in characters():
		c.visible = false
		c.process_mode = Node.PROCESS_MODE_DISABLED
	var map := main_node.get_node("Map")
	for path in ["Scenery/Sea", "Wildlife"]:
		var hide := map.get_node_or_null(path) as Node3D
		if hide:
			hide.visible = false
	for w in main_node.find_children("*", "MultiMeshInstance3D", true, false):
		if (w as MultiMeshInstance3D).material_override and (w as MultiMeshInstance3D).material_override.resource_path.contains("wildlife"):
			w.visible = false
	var sun := map.get_node("Sun") as DirectionalLight3D
	var driver := sun.get_node("SkyDriver") as SkyDriver
	var light: MapLight = driver.light
	var keep := {"travel": light.sun_travel, "step": light.sun_step_s, "cloud": light.cloud_shade}
	if str(arg("clouds", "0")) == "0":
		light.cloud_shade = 0.0
	var cam := Camera3D.new()
	main_node.add_child(cam)
	cam.make_current()
	var spot: Vector3 = (flags()[1] as Node3D).global_position if flags().size() > 1 else Vector3.ZERO
	gm.process_mode = Node.PROCESS_MODE_DISABLED # this script moves the clock: one 60th of a second a frame
	for view: String in views:
		if view == "flag":
			cam.fov = 60.0
			cam.global_position = spot + Vector3(6.0, 3.2, 9.0)
			cam.look_at(spot + Vector3(0, 0.8, 0))
		else:
			cam.fov = 70.0
			cam.global_position = spot + Vector3(-18.0, 14.0, 24.0)
			cam.look_at(spot)
		for v: String in variants:
			light.sun_travel = Vector2.ZERO if v == "still" else keep["travel"]
			light.sun_step_s = 0.0 if v == "crawl" else float(arg("step", keep["step"]))
			var t0 := float(arg("at", 300.0)) + 0.01
			gm.match_time = t0
			driver.shown_at = -1.0
			await frames(6)
			await RenderingServer.frame_post_draw
			var prev := root.get_texture().get_image()
			var sum := 0.0
			var most := 0.0
			var moved := 0
			for i in n:
				gm.match_time = t0 + float(i + 1) / 60.0
				await RenderingServer.frame_post_draw
				var img := root.get_texture().get_image()
				var mean: float = img.compute_image_metrics(prev, false)["mean"]
				sum += mean
				most = maxf(most, mean)
				moved += 1 if mean > 0.0 else 0
				prev = img
			var row := {"map": str(arg("map", "cove")), "view": view, "variant": v, "step_s": light.sun_step_s, "frames": n,
				"mean": snappedf(sum / n, 0.00001), "most": snappedf(most, 0.0001), "changed": moved, "clouds": light.cloud_shade}
			print("SHIMMER ", JSON.stringify(row))
			if v == "crawl":
				check("%s %s: the planted crawl (a new sun every frame) is over the bar %.4f" % [row.map, view, MOST_MEAN], row.mean > MOST_MEAN, "mean %.5f" % row.mean)
			else:
				check("%s %s %s: shadow change a frame %.4f or less, no frame over %.2f" % [row.map, view, v, MOST_MEAN, MOST_POP], row.mean <= MOST_MEAN and row.most <= MOST_POP,
					"mean %.5f, most %.4f, %d of %d frames changed" % [row.mean, row.most, moved, n])
			if str(arg("out", "")) != "":
				root.get_texture().get_image().save_png(str(arg("out", "")).path_join("%s_%s_%s.png" % [row.map, view, v]))
	light.sun_travel = keep["travel"]
	light.sun_step_s = keep["step"]
	light.cloud_shade = keep["cloud"]
	await unboot()
