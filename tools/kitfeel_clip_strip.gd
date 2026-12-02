extends "res://tests/lib/test_case.gd"
# Lane kitfeel: the tool clips as strips, to pick the part that reads (RoleDef tool_clip_in / tool_clip_out). Run it in
# a headless mutter as tools/snapshot_kits.gd does:
#   ... godot --display-driver x11 --resolution 1280x720 --path . --script tools/kitfeel_clip_strip.gd -- out=/abs/dir
# One PNG a frame: <role>_<clip>_<NN>.png (NN: the step), STEPS a clip; "CLIP ..." prints each step's time.
const STRIP := Vector3(-25.0, 0.05, -26.0)

func run() -> void:
	timeout_sec = 500.0
	var out: String = arg("out", "user://strip")
	var steps := int(arg("steps", "16"))
	DirAccess.make_dir_recursive_absolute(out)
	await boot(5)
	await freeze_ai()
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.fov = 40.0
	for hud in root.find_children("*", "CanvasLayer", true, false):
		(hud as CanvasLayer).visible = false
	for id: StringName in Roles.ORDER:
		var def := Roles.def(id)
		var c := lone_character(BaseCharacter.Team.BLUE, STRIP)
		Roles.assign(c, id)
		await frames(4)
		var ap := c.visual.animation_player
		var clip: StringName = arg("clip_" + id, String(def.tool_clip))
		if not ap.has_animation(clip):
			print("CLIP %s %s: none (%s)" % [id, clip, ap.get_animation_list()])
			continue
		var len := ap.get_animation(clip).length
		var face := -c.global_basis.z
		cam.global_position = STRIP + Vector3(0, 1.3, 0) + face.rotated(Vector3.UP, 0.7) * 4.0
		cam.look_at(STRIP + Vector3(0, 0.95, 0))
		cam.make_current()
		print("CLIP %s %s length %.2f" % [id, clip, len])
		for i in steps:
			var t := len * (i + 0.5) / steps
			c.set_meta(CharacterVisual.GESTURE_META, 60.0)
			c.set_meta(&"gesture_left_hand", true)
			ap.play(clip, 0.0)
			ap.seek(t, true)
			ap.pause()
			await frames(12)
			await RenderingServer.frame_post_draw
			cam.make_current()
			root.get_viewport().get_texture().get_image().get_region(Rect2i(340, 0, 600, 720)).save_png("%s/%s_%02d.png" % [out, id, i])
		c.free()
	await unboot()
