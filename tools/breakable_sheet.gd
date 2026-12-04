extends "res://tests/lib/test_case.gd"
# Frames for the breakable LOOK sheet (lane breakable): each prop kind through its 5 stages (spec v1), its marks, the ruin by rounds, and a strip of a keg
# mine breaking a crate (4 frames). A headless engine draws nothing; run it under a virtual monitor:
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1366x768 --wayland-display brk-shots -- \
#     sh -c 'env -u WAYLAND_DISPLAY TF_NO_PUBLIC_SERVER=1 timeout 300 godot --display-driver x11 --fullscreen \
#       --rendering-method gl_compatibility --rendering-driver opengl3 --fixed-fps 60 --path . --script tools/breakable_sheet.gd -- out=/abs/dir tag=after'
#
# Desktop frames: --rendering-method forward_plus (drop --rendering-driver). Up to 58132e3 the toon shader did
# not compile on Forward+ (toon_point's parameter `albedo` met the uniform: every toon surface grey); the web build's
# renderer is the gl_compatibility line above.
# It runs on the base too (no Map/Breakables: three "whole" frames a kind): the "before" tiles.

const COVER := "Map/NavigationRegion3D/Cover/"
const KINDS := [["crate", "ZoneCrateSouthWest", 4.6, 2.2, "ZoneCrateSouthEast"], ["low_wall", "HillApproachWallWest", 5.2, 2.2, "HillApproachWallEast"],
	["sandbags", "DistrictSandbagsWest", 7.5, 3.4, "DistrictSandbagsEast"]]
## Destruction spec v1: five stages a kind, S4 the ruin
const STAGE_NAMES := {"crate": ["whole", "chipped", "cracked", "gutted", "ruin"], "low_wall": ["whole", "pocked", "notched", "breached", "ruin"],
	"sandbags": ["whole", "torn", "slumped", "burst", "ruin"]}
const STRIP_CRATE := "ZoneCrateNorthWest"

var out := ""
var tag := ""
var cam: Camera3D = null

func run() -> void:
	timeout_sec = 280.0
	out = str(arg("out", ProjectSettings.globalize_path("user://breakable_sheet")))
	tag = str(arg("tag", "shot"))
	DirAccess.make_dir_recursive_absolute(out)
	await boot(11)
	await freeze_ai()
	print("WINDOW %s" % [root.get_texture().get_size()])
	for u: BaseCharacter in characters():
		place(u, Vector3(0.0, 40.0, 70.0 + characters().find(u) * 2.0))
	var hud := main_node.get_node_or_null("HUD") as CanvasItem
	if hud == null and main_node.get_node_or_null("HUD"):
		(main_node.get_node("HUD") as CanvasLayer).visible = false
	elif hud:
		hud.visible = false
	cam = Camera3D.new()
	cam.fov = 55.0
	main_node.add_child(cam)
	cam.make_current()
	var b := main_node.get_node_or_null("Map/Breakables")
	if int(arg("draw", 1)) == 1:
		await _draw_cost(b)
		if b: # the frames below start from whole props: a fresh match
			await unboot()
			await boot(11)
			await freeze_ai()
			for u: BaseCharacter in characters():
				place(u, Vector3(0.0, 40.0, 70.0 + characters().find(u) * 2.0))
			if main_node.get_node_or_null("HUD"):
				main_node.get_node("HUD").set(&"visible", false)
			cam = Camera3D.new()
			cam.fov = 55.0
			main_node.add_child(cam)
			cam.make_current()
			b = main_node.get_node_or_null("Map/Breakables")
	for kind: Array in KINDS:
		var prop := main_node.get_node(COVER + kind[1]) as Node3D
		_look_at(prop, kind[2], kind[3])
		await frames(6)
		await _shot("%s_0_whole" % kind[0])
		await _marks(prop, 16) # S0 under fire: each round's mark
		await frames(4)
		await _shot("%s_0_marks" % kind[0])
		for state in range(1, 5):
			_step(b, prop, state, 1)
			await frames(6)
			await _shot("%s_%d_%s" % [kind[0], state, STAGE_NAMES[kind[0]][state]])
		# the twin worn to its ruin by rounds alone: no scorch, no debris fan
		var twin := main_node.get_node(COVER + kind[4]) as Node3D
		_look_at(twin, kind[2], kind[3])
		_step(b, twin, 4, 0)
		await frames(6)
		await _shot("%s_4_ruin_by_rounds" % kind[0])
	# the strip: a keg mine at the crate's foot
	var crate := main_node.get_node(COVER + STRIP_CRATE) as Node3D
	_look_at(crate, 5.6, 2.4)
	var foot := crate.global_position + crate.global_basis.x * 1.1 + crate.global_basis.z * 0.5
	foot.y = MapRegistry.active().height(foot.x, foot.z)
	var keg := KegMine.place(main_node, foot, BaseCharacter.Team.BLUE, null)
	await frames(20)
	await _shot("strip_0_keg")
	keg.blow()
	await frames(6) # the keg's own bang (a ball that swells for 0.45 s) stands in front of the break at first
	await _shot("strip_1_break")
	await frames(26)
	await _shot("strip_2_pieces")
	await frames(60)
	await _shot("strip_3_after")
	check("breakable sheet frames taken", true)

## Draw calls, objects and triangles of one frame from flag B's eye height, 8 ways round; the worst way is printed
## for the props whole, all damaged and all gone (a base tree prints the first line only).
func _draw_cost(b: Node) -> void:
	var flag: Node3D = null
	for cp in get_nodes_in_group("capture_points"):
		if flag == null or absf((cp as Node3D).global_position.x) < absf(flag.global_position.x):
			flag = cp
	for state in (5 if b else 1):
		if b and state > 0:
			for p in b.get(&"props"):
				b.call(&"set_state", p.index, state, flag.global_position, true, 1)
		await frames(4)
		var worst := [0, 0, 0, 0.0]
		for way in 8:
			var yaw := way * TAU / 8.0
			cam.global_position = flag.global_position + Vector3(0.0, 1.7, 0.0)
			cam.look_at(cam.global_position + Vector3(sin(yaw), -0.05, cos(yaw)))
			await frames(3)
			await RenderingServer.frame_post_draw
			var calls := int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
			if calls > worst[0]:
				worst = [calls, int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME)),
					int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)), rad_to_deg(yaw)]
		print("DRAW tag=%s props=%s flag=%s draw_calls=%d objects=%d primitives=%d worst_yaw=%.0f" % [tag, ("s%d" % state) if b else "base", flag.name, worst[0], worst[1], worst[2], worst[3]])

func _step(b: Node, prop: Node3D, state: int, cause: int) -> void:
	if b:
		for p in b.get(&"props"):
			if p.name == prop.name:
				b.call(&"set_state", p.index, state, prop.global_position + Vector3(1.0, 0.0, 1.0), true, cause)

## `n` round marks on the face the camera sees (rays from the camera at the prop, Breakables.mark as WeaponFX calls it)
func _marks(prop: Node3D, n: int) -> void:
	var b := main_node.get_node_or_null("Map/Breakables")
	if b == null:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var space := cam.get_world_3d().direct_space_state
	for i in n:
		var aim := prop.global_position + Vector3(rng.randf_range(-0.8, 0.8), rng.randf_range(0.2, 1.1), rng.randf_range(-0.8, 0.8))
		var q := PhysicsRayQueryParameters3D.create(cam.global_position, cam.global_position + (aim - cam.global_position) * 1.5)
		var hit := space.intersect_ray(q)
		if not hit.is_empty() and hit.collider == prop:
			b.get_script().call(&"mark", hit.position, hit.normal)
	await frames(1)

func _look_at(prop: Node3D, back: float, up: float) -> void:
	var side := (prop.global_basis.z + prop.global_basis.x * 0.55).normalized()
	side.y = 0.0
	cam.global_position = prop.global_position + side.normalized() * back + Vector3(0.0, up, 0.0)
	cam.look_at(prop.global_position + Vector3(0.0, 0.2, 0.0))

func _shot(state: String) -> void:
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out.path_join("%s_%s.png" % [tag, state]))
	print("shot ", state)
