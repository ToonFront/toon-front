extends SceneTree
# Desktop renderer check for the toon shader (lane breakable, ruling B-10). A headless engine compiles no shader, so
# run it under a virtual monitor on Forward+ (the desktop default):
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1366x768 --wayland-display tfc -- \
#     sh -c 'env -u WAYLAND_DISPLAY TF_NO_PUBLIC_SERVER=1 timeout 120 godot --display-driver x11 --fullscreen \
#       --rendering-method forward_plus --path . --script tools/toon_forward_check.gd'
#
# Two quads in the sun with a point light near them: on the left a StandardMaterial3D in red (the control), on the
# right the toon material in the same red. When the toon shader does not compile, its quad draws grey (the old
# fault: toon_point's parameter `albedo` met the uniform `albedo`, GLSL "dot: no matching overloaded function").
# PASS when the toon pixel is red like the control: its red channel at least twice its green and blue.

const RED := Color(0.85, 0.12, 0.1)

func _initialize() -> void:
	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 0.0, 4.0)
	root.add_child(cam)
	cam.make_current()
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-35.0, 20.0, 0.0)
	root.add_child(sun)
	var lamp := OmniLight3D.new() # the toon_point path
	lamp.position = Vector3(0.0, 0.0, 1.5)
	lamp.omni_range = 4.0
	lamp.omni_attenuation = 0.0
	root.add_child(lamp)
	var std := StandardMaterial3D.new()
	std.albedo_color = RED
	var toon := ShaderMaterial.new()
	toon.shader = load("res://shaders/toon.gdshader")
	toon.set_shader_parameter("albedo", RED)
	for i in 2:
		var q := MeshInstance3D.new()
		q.mesh = QuadMesh.new()
		q.mesh.size = Vector2(1.6, 1.6)
		q.position = Vector3(-1.0 if i == 0 else 1.0, 0.0, 0.0)
		q.material_override = std if i == 0 else toon
		root.add_child(q)
	_shoot.call_deferred()

func _shoot() -> void:
	for i in 30:
		await process_frame
	var img := root.get_texture().get_image()
	var sz := img.get_size()
	var y := sz.y / 2
	var ctrl := img.get_pixel(int(sz.x * 0.5 - sz.x * 0.135), y)
	var px := img.get_pixel(int(sz.x * 0.5 + sz.x * 0.135), y)
	var out := str(OS.get_environment("TFC_OUT"))
	if out != "":
		img.save_png(out)
	print("RENDERER %s | %s | window %s" % [RenderingServer.get_video_adapter_name(), " ".join(OS.get_cmdline_args()), sz])
	var red_ok := px.r >= 2.0 * px.g and px.r >= 2.0 * px.b and px.r > 0.2
	var ctrl_ok := ctrl.r >= 2.0 * ctrl.g and ctrl.r > 0.2
	print("%s toon surface draws its colour on this renderer [toon pixel %s, control %s]" % [
		"PASS" if red_ok and ctrl_ok else "FAIL", px, ctrl])
	quit(0 if red_ok and ctrl_ok else 1)
