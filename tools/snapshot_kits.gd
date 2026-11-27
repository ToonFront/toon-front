extends "res://tests/lib/test_case.gd"
# Feature kits look tiles: the player in a match on the Cove's south strip, shot from the real shoulder camera. Each shot
# is a staged moment of a role's kit. A headless engine draws nothing: run it inside a headless mutter
# (tools/map_kit/README.md step 6):
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1400x820 --wayland-display kits-shots -- \
#     sh -c 'env -u WAYLAND_DISPLAY timeout 600 godot --display-driver x11 --resolution 1280x720 --path . \
#       --script tools/snapshot_kits.gd -- out=/abs/dir shots=why tag=16x9'
#   the phone screen (19.5:9): --virtual-monitor 1680x820, --resolution 1560x720, tag=phone touch=1
# The monitor is larger than the window: on a monitor of the same size mutter cuts 37 px off the window.
#
# shots=why: F refused (the reason over the tool cell) and F aimed where it works (the role's marker), each role.
# shots=cells: the F, E and Q cells of each role, all ready (Q lit) and cooling (E cooling, Q charging).
# shots=marks: the Boarder's hook and the Sapper's ghost wall, each measured (main's reviewed bar): the frame is shot
#   with and without the marker; the marker's pixels are those that changed; "MARKCHECK" prints their median contrast
#   against the frame behind (bar >= 3:1) and the marker's height in px at 720p (the hook: bar >= 24).
# shots=fx: each ability's effect on the body it hits (and its prop) at 10 m and 30 m from the shoulder camera, each
#   before (the same frame, no effect) and after (feature kits step 6).
# shots=sheet: the score sheet held open (on the phone: no touch button over it).
# Every shot waits until the commander's bark card has gone (sim time, no test-only hiding).
# Output: <out>/<tag>_<shot>.png. Field access is dynamic, so the base tree shoots the same moments ("before").

const STRIP := Vector3(-25.0, 0.05, -26.0)
const KitLedge := preload("res://tests/lib/kit_ledge.gd")

var _out := ""
var _tag := ""

func run() -> void:
	timeout_sec = 500.0
	_out = arg("out", "user://kits_shots")
	DirAccess.make_dir_recursive_absolute(_out)
	_tag = arg("tag", "16x9")
	TouchControls.force_on = arg("touch", "0") == "1"
	var shots: String = arg("shots", "why")
	await boot(5)
	await freeze_ai()
	var p := player()
	p.set_physics_process(true)
	p.force_mouse_focus = true
	if shots.split(",").has("why"):
		await shoot_why(p)
	if shots.split(",").has("marks"):
		await shoot_marks(p)
	if shots.split(",").has("cells"):
		await shoot_cells(p)
	if shots.split(",").has("fx"):
		await shoot_fx(p)
	if shots.split(",").has("sheet"):
		Input.action_press(&"scoreboard") # held, as the player does
		await frames(4)
		await shot("sheet_open")
		Input.action_release(&"scoreboard")
		await frames(2)
	await unboot()

func stage_box(center: Vector3, box_size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = box_size
	shape.shape = box
	body.add_child(shape)
	var mesh := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = box_size
	mesh.mesh = bm
	body.add_child(mesh)
	main_node.add_child(body)
	body.global_position = center
	return body

func stand(p: Player, role: StringName, at: Vector3, aim: Vector3) -> Node:
	var state: Node = Roles.assign(p, role)
	place(p, at)
	p.rotation.y = yaw_towards(at, Vector3(aim.x, at.y, aim.z))
	await frames(10)
	state.tool_cooldown = 0.0
	await aim_at(p, aim)
	await frames(4)
	return state

func press_tool() -> void:
	await wait_bark() # before the press: the reason shows 1.5 s, a wait after it would outlast the reason
	Input.action_press(&"role_tool")
	await frames(2)
	Input.action_release(&"role_tool")
	await frames(6)

## True while a commander bark card is on screen
func bark_up() -> bool:
	for card in root.find_children("*", "RadioCard", true, false):
		if (card as CanvasItem).is_visible_in_tree():
			return true
	return false

## Waits (sim time) until no bark card is up: [seconds waited]
func wait_bark() -> float:
	var waited := 0.0
	while bark_up() and waited < 20.0:
		await sim_seconds(0.25)
		waited += 0.25
	return waited

func shot(file: String) -> void:
	var waited: float = await wait_bark()
	if waited > 0.0:
		print("TILE %s: waited %.2f s for the bark (still up: %s)" % [file, waited, bark_up()])
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	img.save_png(_out.path_join("%s_%s.png" % [_tag, file]))
	print("TILE file=%s_%s.png" % [_tag, file])

func shoot_why(p: Player) -> void:
	var enemy: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	place(enemy, STRIP + Vector3(30.0, 0.0, 1.5))
	enemy.rotation.y = yaw_towards(enemy.global_position, STRIP)
	# refused presses
	await stand(p, &"boarder", STRIP, STRIP + Vector3(20.0, 40.0, 0.0))
	await press_tool()
	await shot("why_boarder_refused")
	await stand(p, &"lookout", STRIP, STRIP + Vector3(0.0, 1.5, -30.0))
	await press_tool()
	await shot("why_lookout_refused")
	var crate := stage_box(STRIP + Vector3(1.4, 0.6, 0.0), Vector3(1.0, 1.2, 1.0))
	await stand(p, &"sapper", STRIP, STRIP + Vector3(10.0, 0.5, 0.0))
	await press_tool()
	await shot("why_sapper_refused")
	crate.queue_free()
	var st: Node = await stand(p, &"cook", STRIP, STRIP + Vector3(10.0, 0.5, 0.0))
	await press_tool()
	await press_tool() # the second press: cooling down
	await shot("why_cook_cooling")
	for node in get_nodes_in_group(&"role_stew_pots"):
		node.queue_free() # main: the pot's heal ring stays out of the later shots
	await sim_seconds(1.8)
	# where it works: the markers
	# a real ledge of the map (a pull lands only on the navmesh: a staged box gets no hook), as the kits suite finds it
	if (await stand_on_ledge(p)).is_empty():
		print("TILE none: no ledge the shoulder camera's ray takes")
	else:
		print("TILE ledge: ", KitLedge.camera_hit(p))
		await shot("why_boarder_mark")
	await stand(p, &"lookout", STRIP, enemy.global_position + Vector3(0.0, 1.1, 0.0))
	await shot("why_lookout_mark")
	await stand(p, &"sapper", STRIP, STRIP + Vector3(10.0, 0.3, 0.0))
	await shot("why_sapper_mark")
	for node in get_nodes_in_group(&"role_stew_pots"):
		node.queue_free()
	st = await stand(p, &"cook", STRIP, STRIP + Vector3(10.0, 0.3, 0.0))
	await shot("why_cook_mark")

var ledge_misses: Array = [] ## what the camera ray struck at each refused candidate

## Stands the Boarder on the first real ledge whose grapnel the shoulder camera's ray takes: [feet, aim] or []
func stand_on_ledge(p: Player) -> Array:
	for c: Array in KitLedge.candidates(p, flags()):
		await stand(p, &"boarder", c[0], c[1])
		for i in 6:
			KitLedge.steer(p, c[1])
			await frames(1)
		if KitLedge.camera_takes(p):
			return c
		ledge_misses.append(KitLedge.camera_hit(p))
	return []

## The F, E and Q cells of each role: all ready with Q lit, then E cooling and Q charging
func shoot_cells(p: Player) -> void:
	for node in get_nodes_in_group(&"role_stew_pots"):
		node.queue_free()
	for id: StringName in Roles.ORDER:
		var st: Node = await stand(p, id, STRIP, STRIP + Vector3(10.0, 0.5, 0.0))
		var moment: Resource = st.get("role").get("moment")
		var gadget: Resource = st.get("role").get("gadget")
		if moment == null or gadget == null:
			print("TILE none: %s has no kit (the base tree)" % id)
			continue
		st.set("gadget_cooldown", 0.0)
		st.set("moment_charge", moment.get("charge"))
		await frames(3)
		await shot("cells_%s_ready" % id)
		st.set("gadget_cooldown", float(gadget.get("cooldown")) * 0.6)
		st.set("moment_charge", float(moment.get("charge")) * 0.45)
		await frames(3)
		await shot("cells_%s_cooling" % id)
		st.set("gadget_cooldown", 0.0)

static func _lum(c: Color) -> float:
	var lin := func(v: float) -> float: return v / 12.92 if v <= 0.04045 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * lin.call(c.r) + 0.7152 * lin.call(c.g) + 0.0722 * lin.call(c.b)

## Shoots the frame with the marker, then without it (same frame, marker hidden), and prints the measure
## `area`: the screen rect the marker may cover (the rest of the frame moves: idle bodies, clouds)
func measure_mark(file: String, area: Rect2i, hide: Callable, unhide: Callable) -> void:
	await shot(file)
	var with_mark := root.get_viewport().get_texture().get_image()
	hide.call()
	await frames(2)
	await RenderingServer.frame_post_draw
	var without := root.get_viewport().get_texture().get_image()
	unhide.call()
	var ratios: Array[float] = []
	var top := with_mark.get_height()
	var bottom := 0
	area = area.intersection(Rect2i(0, 0, with_mark.get_width(), with_mark.get_height()))
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var a := with_mark.get_pixel(x, y)
			var b := without.get_pixel(x, y)
			if absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) < 0.06:
				continue
			var la := _lum(a)
			var lb := _lum(b)
			ratios.append((maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05))
			top = mini(top, y)
			bottom = maxi(bottom, y)
	ratios.sort()
	var median: float = ratios[ratios.size() / 2] if not ratios.is_empty() else 0.0
	var tall := float(bottom - top + 1) * 720.0 / with_mark.get_height() if not ratios.is_empty() else 0.0
	print("MARKCHECK %s: median contrast %.2f:1 over %d px, height %.0f px at 720p" % [file, median, ratios.size(), tall])

func shoot_marks(p: Player) -> void:
	var layer := root.find_child("RoleLayer", true, false)
	var mark: Control = layer.get("mark") if layer else null
	if (await stand_on_ledge(p)).is_empty():
		print("MARKCHECK none: no ledge the shoulder camera's ray takes")
	else:
		var cam := root.get_viewport().get_camera_3d()
		var at: Vector2 = cam.unproject_position(mark.get("at")) * (float(root.get_viewport().get_texture().get_height()) / root.get_visible_rect().size.y)
		await measure_mark("marks_boarder_hook", Rect2i(Vector2i(at) - Vector2i(70, 110), Vector2i(140, 150)), func() -> void: mark.visible = false, func() -> void: mark.visible = true)
	await stand(p, &"sapper", STRIP, STRIP + Vector3(10.0, 0.3, 0.0))
	var ghost: Node3D = mark.get("ghost")
	var foot: Node3D = mark.get("footprint")
	var cam3 := root.get_viewport().get_camera_3d()
	var k := float(root.get_viewport().get_texture().get_height()) / root.get_visible_rect().size.y
	var box := Rect2(cam3.unproject_position(ghost.global_position) * k, Vector2.ZERO)
	for corner in 8:
		var local := Vector3((corner & 1) - 0.5, ((corner >> 1) & 1) - 0.5, ((corner >> 2) & 1) - 0.5) * (Sandbags.SIZE + Vector3(0.2, 0.2, 0.2))
		box = box.expand(cam3.unproject_position(ghost.global_transform * local) * k)
	await measure_mark("marks_sapper_wall", Rect2i(box.grow(4.0)), func() -> void: layer.set_physics_process(false); ghost.visible = false; foot.visible = false,
		func() -> void: layer.set_physics_process(true))

## Each ability: [tile name, the unit hit ("foe" or "mate"), the KitFx kind on it, the prop it leaves]
const FX_SHOTS := [["barge", "foe", &"barge", ""], ["party", "mate", &"party", ""], ["bandage", "mate", &"heal", ""],
	["pepper", "foe", &"pepper", "pepper"], ["keg", "foe", &"launch", "keg"], ["barrel", "foe", &"burn", "barrel"],
	["bell", "foe", &"spot", "bell"], ["flare", "foe", &"spot", "flare"]]

func shoot_fx(p: Player) -> void:
	for node in get_nodes_in_group(&"role_stew_pots"):
		node.queue_free()
	var foe: BaseCharacter = null
	var mate: BaseCharacter = null
	for u: BaseCharacter in characters():
		if u == p:
			continue
		if u.team != p.team and foe == null:
			foe = u
		elif u.team == p.team and mate == null:
			mate = u
	var shown_bad: Array = []
	for metres in [10.0, 30.0]:
		for row: Array in FX_SHOTS:
			var target: BaseCharacter = foe if row[1] == "foe" else mate
			var at := _ground(STRIP + Vector3(metres, 0.0, 0.0))
			for u: BaseCharacter in [foe, mate]:
				place(u, Vector3(0.0, -200.0, 0.0) if u != target else at, rad_to_deg(yaw_towards(at, STRIP)))
				u.set_physics_process(false)
			await stand(p, &"sapper" if row[0] in ["keg", "barrel"] else (&"lookout" if row[0] in ["bell", "flare"] else (&"cook" if row[0] in ["pepper", "bandage"] else &"boarder")), STRIP, at + Vector3(0.0, 1.0, 0.0))
			await frames(4)
			await shot("fx_%s_%dm_before" % [row[0], int(metres)])
			var prop: Node3D = null
			match row[3]:
				"pepper":
					prop = PepperCloud.throw(p, at)
				"keg":
					prop = KegMine.place(p.get_parent(), at - Vector3(1.2, 0.0, 0.0), p.team, p)
				"barrel":
					prop = BlazingBarrel.roll(p, Vector3(1.0, 0.0, 0.0))
					prop.global_position = at - Vector3(1.5, 0.0, 0.0)
				"bell":
					prop = SignalBell.place(p, at - Vector3(2.5, 0.0, 1.5))
				"flare":
					prop = Flare.fire(p, at)
			if prop and prop.get(&"shown_only") != null:
				prop.set(&"shown_only", true)
			KitFx.mark(target, row[2], 2.5)
			await sim_seconds(0.35 if row[3] != "flare" else 0.9)
			if prop and prop is BlazingBarrel:
				prop.set_physics_process(false)
			await shot("fx_%s_%dm_after" % [row[0], int(metres)])
			var sh := KitFx.showing(target, row[2]) # with a renderer the effect is drawn: its node and its word
			if not (sh[0] and sh[1]):
				shown_bad.append("%s %dm node %s word %s" % [row[0], int(metres), sh[0], sh[1]])
			if is_instance_valid(prop):
				prop.queue_free()
			var fx := target.get_node_or_null(^"KitFx")
			if fx:
				target.remove_child(fx)
				fx.queue_free()
			await frames(2)
	check("fx (renderer %s): every ability's effect is drawn on the unit it hits, node and word, at 10 m and 30 m" % DisplayServer.get_name(),
		KitFx.draws() and shown_bad.is_empty(), "draws %s; missing %s" % [KitFx.draws(), str(shown_bad)])

func _ground(at: Vector3) -> Vector3:
	var hit := root.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3(0.0, 5.0, 0.0), at - Vector3(0.0, 20.0, 0.0), 1))
	return hit.position if not hit.is_empty() else at

