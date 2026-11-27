extends "res://tests/lib/test_case.gd"
# Own view shots (feature ownview): the local player in a chosen state, shot from the real camera, with a GPU mask of the
# own meshes (a SubViewport that draws only them) beside the screenshot, and the CPU mask of tests/lib/own_view_probe.gd
# for the same frame: the AGREE line proves the headless check measures what the GPU draws. A headless engine draws
# nothing: run it inside a headless mutter with its own display name (tools/map_kit/README.md step 6 shows the line):
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1280x720 --wayland-display ownview-shots -- \
#     sh -c 'env -u WAYLAND_DISPLAY timeout 900 godot --display-driver x11 --fullscreen --path . \
#       --script tools/snapshot_ownview.gd -- out=/abs/dir targets=marine:boarder:stand:R0:12;...'
#
# targets: faction:role:state:cam:frame, `;` between them (tools/ownview_table.py prints the worst frame of each body).
# wall=<m>: a wall that far behind the player for every target (crouch against a wall, feature ownview2 item 6).
# Output: <out>/<faction>_<role>_<state>_<cam>.png (the frame), ..._mask.png (the GPU mask, white = own) and a line
#   TILE file=<name> body=<faction_role> state=<s> cam=<c> box=<cpu box> ring=<cpu ring %> screen=<cpu> gpu_box=<..>
#        gpu_screen=<..> iou=<cpu vs gpu mask> aspect=<w:h of the window>

const States := preload("res://tests/lib/own_view_states.gd")
const Probe := preload("res://tests/lib/own_view_probe.gd")
const LAYER_BIT := 1 << 19 # render layer 20: the own meshes, for the mask camera only

var st: States
var mask_vp: SubViewport
var mask_cam: Camera3D
var _out := ""
var _want := {} # "state|cam|frame" -> file stem
var _player: Player = null

class CamCopy extends Node:
	var from: Camera3D
	var to: Camera3D
	func _process(_d: float) -> void:
		if is_instance_valid(from) and from.is_inside_tree():
			to.global_transform = from.get_camera_transform()
			to.fov = from.fov
			to.near = from.near
			to.far = from.far

func run() -> void:
	timeout_sec = 1500.0
	_out = str(arg("out", ProjectSettings.globalize_path("user://ownview")))
	DirAccess.make_dir_recursive_absolute(_out)
	await boot(1)
	await freeze_ai()
	st = States.new(self)
	st.build_stage()
	st.on_sample = _on_sample
	var own_arg := str(arg("own", "")) # up_deg,up_pivot_m,up_drop_m: an upright-prop carry candidate (OwnView vars)
	if own_arg != "":
		var v := Array(own_arg.split(",")).map(func(x): return float(x))
		st.framing = {"own_up_deg": v[0], "own_up_pivot_m": v[1], "own_up_drop_m": v[2]}
		if v.size() > 3:
			st.framing["own_up_tilt_scale"] = v[3] # -1: the per-prop tilt the other way (the sign tile)
	for kv in str(arg("framing", "")).split(",", false): # framing=own_pitch_drop_m:0 (any CameraRig / own_ OwnView var)
		st.framing[kv.get_slice(":", 0)] = float(kv.get_slice(":", 1))
	var wall_m := float(arg("wall", "0")) # wall=2.0: a wall that far behind the player (as ownview.gd check_wall_behind)
	if wall_m > 0.0:
		st._box(States.LIFT + Vector3(0.0, 1.5, wall_m + 0.1), Vector3(8.0, 3.0, 0.2), Color("7a4a2a"))
	var targets: Array = []
	for t in str(arg("targets", "marine:boarder:stand:R0:30")).split(";", false):
		targets.append(t.split(":"))
	var size := root.get_visible_rect().size
	print("WINDOW %dx%d" % [size.x, size.y])
	mask_vp = SubViewport.new()
	mask_vp.size = Vector2i(size)
	mask_vp.transparent_bg = true
	mask_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	mask_vp.world_3d = root.world_3d
	root.add_child(mask_vp)
	mask_cam = Camera3D.new()
	mask_cam.cull_mask = LAYER_BIT
	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.background_color = Color(0, 0, 0, 0)
	mask_cam.environment = env
	mask_vp.add_child(mask_cam)
	mask_cam.current = true
	var copy := CamCopy.new()
	copy.process_priority = 1000 # after CameraRig's _process (ADS FOV, shake)
	copy.to = mask_cam
	root.add_child(copy)
	for faction in ["marine", "smuggler"]:
		var mine := targets.filter(func(t): return t[0] == faction)
		if mine.is_empty():
			continue
		_player = await st.local_player(gm, {"marine": BaseCharacter.Team.BLUE, "smuggler": BaseCharacter.Team.RED}[faction])
		copy.from = _player.camera
		for t in mine:
			Roles.assign(_player, StringName(t[1]))
			await frames(3)
			var label: String = t[2] if t[2] != "crouchin" else "crouchin%02d" % int(t[4]) # the transition strip: a tile a frame
			_want = {"%s|%s|%d" % [t[2], t[3], int(t[4])]: "%s_%s_%s_%s" % [t[0], t[1], label, t[3]]}
			await st.run_state(_player, StringName(t[1]), t[2], t[3])
			check("ownview shot %s taken" % ":".join(t), _want.is_empty())
	await unboot()

func _on_sample(state: String, cam: String, frame: int, _by_aspect: Dictionary) -> void:
	var key := "%s|%s|%d" % [state, cam, frame]
	if not _want.has(key):
		return
	var stem: String = _want[key]
	_want.erase(key)
	var own := Probe.own_meshes(_player)
	for mi in own:
		mi.layers |= LAYER_BIT
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw # the mask viewport has drawn with the new layers
	var shot := root.get_texture().get_image()
	var mask := mask_vp.get_texture().get_image()
	for mi in own:
		mi.layers &= ~LAYER_BIT
	shot.save_png(_out.path_join(stem + ".png"))
	var alpha := Image.create(mask.get_width(), mask.get_height(), false, Image.FORMAT_L8)
	var gpu := 0
	var size := Vector2(mask.get_width(), mask.get_height())
	for y in mask.get_height():
		for x in mask.get_width():
			if mask.get_pixel(x, y).a > 0.5:
				alpha.set_pixel(x, y, Color.WHITE)
				gpu += 1
	alpha.save_png(_out.path_join(stem + "_mask.png"))
	# The CPU mask of the same drawn frame (pose and camera as drawn), and how well it matches the GPU's
	var probe := st.probe
	probe.rasterize(probe.world_tris(_player), _player.camera.get_camera_transform(), _player.camera.fov, _player.camera.near)
	var aspect := size.x / size.y
	var key_aspect := "16:9"
	for a in Probe.ASPECTS:
		if absf(Probe.ASPECT_OF[a] - aspect) < absf(Probe.ASPECT_OF[key_aspect] - aspect):
			key_aspect = a
	var num := probe.numbers(key_aspect, -signf(_player.camera_pivot.shoulder_side))
	var cpu := probe.mask_image(key_aspect)
	var g := alpha.duplicate() as Image
	g.resize(cpu.get_width(), cpu.get_height(), Image.INTERPOLATE_BILINEAR)
	var inter := 0
	var union := 0
	var gpu_box := 0
	var box_px := 0
	var bw := Probe.BOX_W * cpu.get_width() * 0.5
	var bh := Probe.BOX_H * cpu.get_height() * 0.5
	var c := Vector2(cpu.get_width(), cpu.get_height()) * 0.5
	for y in cpu.get_height():
		for x in cpu.get_width():
			var a_on := cpu.get_pixel(x, y).r > 0.5
			var b_on := g.get_pixel(x, y).r > 0.5
			if a_on and b_on:
				inter += 1
			if a_on or b_on:
				union += 1
			if absf(x + 0.5 - c.x) < bw and absf(y + 0.5 - c.y) < bh:
				box_px += 1
				if b_on:
					gpu_box += 1
	print("TILE file=%s body=%s state=%s cam=%s box=%.4f zone=%.4f quad=%.4f ring=%.2f screen=%.4f gpu_box=%.4f gpu_screen=%.4f iou=%.3f aspect=%s frame=%d" % [
		stem, stem.get_slice("_", 0) + "_" + stem.get_slice("_", 1), state, cam, num.box, num.zone, num.quad, num.ring_pct, num.screen,
		float(gpu_box) / maxf(1.0, box_px), float(gpu) / (size.x * size.y), float(inter) / maxf(1.0, union), key_aspect, frame])
