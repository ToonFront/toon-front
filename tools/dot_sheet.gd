extends "res://tests/lib/test_case.gd"
# Frames for the crosshair dot's LOOK sheet (lane playui, ruling P13): each role at the hip and the Lookout zoomed, the
# dot at 0.75 / 1.0 / 1.5 px, an enemy at 20 / 40 / 60 m in front of sand and of sky, the aim on its chest. Only the
# centre of the frame is saved. lens=1: the Lookout's lens mark (P19) instead: hip and zoom, one dot, a frame with no
# enemy too, and the mark's own pixels counted round the aim point (a viewport with nothing else in it). Run it as tools/death_sheet.gd (mutter headless, the monitor sets the size).

const DOTS: Array[float] = [0.75, 1.0, 1.5]
const METRES: Array[float] = [20.0, 40.0, 60.0]
const CROP := Vector2i(220, 140)
const SKY := Vector3(0.0, 90.0, 0.0)

var out := ""
var tag := ""
var p: Player
var foe: BaseCharacter
var cross: Crosshair
var from := Vector3.ZERO
var to := Vector3.ZERO
var away := Vector3.ZERO # the enemy stands this far from `to`

func run() -> void:
	timeout_sec = 1100.0
	out = str(arg("out", ProjectSettings.globalize_path("user://dot_sheet")))
	tag = str(arg("tag", "shot"))
	DirAccess.make_dir_recursive_absolute(out)
	print("WINDOW %s canvas %s" % [root.get_texture().get_size(), root.get_visible_rect().size])
	await boot(5)
	p = player()
	foe = team_units(BaseCharacter.Team.RED if p.team == BaseCharacter.Team.BLUE else BaseCharacter.Team.BLUE)[0]
	cross = main_node.get_node("HUD").crosshair
	await sim_seconds(1.0)
	await freeze_ai()
	p.set_physics_process(true) # the player still aims
	p.force_mouse_focus = true
	var sand: Array = [] # a place on the ground, seen from above at 60 m
	for x in range(-60, 61, 5):
		for z in range(-60, 61, 5):
			if _is_sand(Vector3(x, 0, z)):
				sand.append(Vector3(x, 0, z))
	var best := -1
	var spot := Vector3.ZERO
	for at: Vector3 in sand: # the colour decides: the spot with the most sand on the frame round the enemy
		to = at
		from = to + Vector3(0.0, 0.45, 0.893) * 40.0
		await _aim(8)
		var n := await _sandy()
		if n > best:
			best = n
			spot = at
	print("sand candidates %d, best %s with %d of 48 sand samples" % [sand.size(), spot, best])
	var lens := str(arg("lens", "0")) == "1"
	if lens:
		await _lens_pixels()
	for role in ([&"lookout"] if lens else Roles.ORDER):
		Roles.state(p).set_role(Roles.def(role))
		for zoom in ([false, true] if role == &"lookout" else [false]):
			if zoom: Input.action_press("aim")
			for bg in ["sky", "sand"]:
				for metres in METRES:
					if bg == "sky":
						to = SKY + Vector3(0.0, metres * 0.1, -metres)
						from = SKY
					elif sand.is_empty():
						continue
					else:
						to = spot
						from = to + Vector3(0.0, 0.45, 0.893) * metres
					await _aim()
					for dot in ([0.75] if lens else DOTS):
						cross.dot_radius = dot
						cross.queue_redraw()
						for i in 3: await _hold()
						await _shot("%s_%s_%s_%d_%d" % [role, "zoom" if zoom else "hip", bg, int(metres), int(dot * 100)])
					if lens and metres == METRES[0]:
						away = Vector3(0.0, 0.0, 300.0)
						for i in 60: await _hold()
						await _shot("%s_%s_%s_0_75" % [role, "zoom" if zoom else "hip", bg])
						away = Vector3.ZERO
			Input.action_release("aim")
	check("dot sheet frames taken", true)

## The lens mark alone on a 1280x720 canvas: how near its nearest pixel is to the aim point, and its box
func _lens_pixels() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(1280, 720)
	vp.transparent_bg = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var m := ToolMark.new()
	vp.add_child(m)
	m.mark = &"lens"
	await frames(30)
	await RenderingServer.frame_post_draw
	var im := vp.get_texture().get_image()
	var near := INF
	var box := Rect2i()
	for y in im.get_height():
		for x in im.get_width():
			if im.get_pixel(x, y).a > 0.0:
				near = minf(near, (Vector2(x, y) + Vector2.ONE * 0.5 - Vector2(640.0, 360.0)).length())
				box = Rect2i(x, y, 1, 1) if box.size == Vector2i.ZERO else box.merge(Rect2i(x, y, 1, 1))
	print("LENS PIXELS nearest %.1f px, box %s from the aim point, declared %s" % [near, Rect2i(box.position - Vector2i(640, 360), box.size), m.drawn_rects()])
	if "lens_alpha" in m: # a tree from before P19 has no mark without a camera
		check("the lens mark's pixels lie in its declared box, 24 px or more from the aim point", Rect2(m.lens_rect()).encloses(Rect2(box)) and near >= ToolMark.LENS_CLEAR, "%s %s" % [box, near])
	vp.queue_free()

## Open ground with a clear view down on it from the south at 60 m
func _is_sand(at: Vector3) -> bool:
	var w := p.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 30.0, at + Vector3.DOWN * 3.0)
	var hit := w.intersect_ray(q)
	if hit.is_empty() or absf(hit.position.y) > 0.3 or hit.normal.y < 0.98 or hit.collider is BaseCharacter:
		return false
	for x in range(-4, 5, 2): # and nothing but ground round it and behind it
		for z in range(0, 11, 2):
			var g := w.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3(x, 30.0, -z), at + Vector3(x, -3.0, -z)))
			if g.is_empty() or absf(g.position.y) > 0.3:
				return false
	for m in METRES:
		var l := w.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3(0.0, 0.45, 0.893) * m + Vector3.UP * 1.6, at + Vector3.UP))
		if not l.is_empty() and not l.collider is BaseCharacter:
			return false
	return true

## How many of 48 pixels on two rings round the aim point have the sand's colour
func _sandy() -> int:
	await RenderingServer.frame_post_draw
	var im := root.get_texture().get_image()
	var c := Vector2(im.get_size()) * 0.5
	var n := 0
	for ring in [70.0, 100.0]:
		for i in 24:
			var px := im.get_pixelv(Vector2i(c + Vector2.from_angle(TAU * i / 24.0) * ring))
			n += 1 if px.r >= px.g and px.g > px.b and px.r - px.b > 0.08 and px.v > 0.6 else 0
	return n

func _hold() -> void:
	place(p, from, rad_to_deg(yaw_towards(from, to)) if absf(p.rotation.y) > 3.0 else rad_to_deg(p.rotation.y))
	place(foe, to + away, rad_to_deg(yaw_towards(to, from)))
	await frames(1)

func _aim(n: int = 90) -> void:
	p.rotation.y = yaw_towards(from, to)
	for i in n:
		await _hold()
		var chest := to + Vector3.UP * 1.15
		var cam := p.camera.global_position
		p.camera_pivot.rotation.x = atan2(chest.y - cam.y, Vector2(chest.x - cam.x, chest.z - cam.z).length())
		var fwd := -p.camera.global_basis.z
		p.rotation.y -= Vector2(fwd.x, fwd.z).angle_to(Vector2(chest.x - cam.x, chest.z - cam.z))

func _shot(state: String) -> void:
	await RenderingServer.frame_post_draw
	var im := root.get_texture().get_image()
	var c := Vector2i(cross.get_global_transform_with_canvas().origin * Vector2(im.get_size()) / root.get_visible_rect().size)
	im.get_region(Rect2i(c - CROP / 2, CROP)).save_png(out.path_join("%s_%s.png" % [tag, state]))
