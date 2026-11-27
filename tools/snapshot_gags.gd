extends "res://tests/lib/test_case.gd"
# Kill-gag shots (feature slapstick): one kill per target, shot through a real camera on the GPU as a strip of frames
# after the puff, with the "before" frame of the same camera. Beside each frame it prints the share of the screen the
# suite's CPU model gives the gag (tests/suites/slapstick.gd rasterise) and the share of pixels the GPU frame changed
# against the before frame: the two agree when the headless check measures what the screen shows. It runs on a tree
# without KillGags too (the base: the 0.7 s puff), so the same line shoots "before" and "after".
# A headless engine draws nothing: run it inside a headless mutter (tools/map_kit/README.md step 6):
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1280x720 --wayland-display gag-shots -- \
#     sh -c 'env -u WAYLAND_DISPLAY timeout 600 godot --display-driver x11 --fullscreen --path . \
#       --script tools/snapshot_gags.gd -- out=/abs/dir targets=blunderbuss:40;pug_pistol:10'
#
# targets: weapon:range_m[:view_deg], `;` between them. With no view the first clear one of VIEWS is taken (0: the
# killer's own side, the body flies away from the lens). frames=1,8,20,34,46 (physics frames after the puff).
# Output: <out>/<weapon>_<range>_before.png, ..._f<nn>.png and a line
#   TILE file=<name> weapon=<id> range=<m> view=<deg> frame=<n> cpu=<% of the screen> gpu_changed=<%> bodies=<n>

const VIEWS: Array[float] = [0.0, 90.0, 270.0, 45.0, 315.0, 180.0, 135.0, 225.0]
const GRID := Vector2i(256, 144)
const SEEN_ALPHA: float = 0.15
const CHANGED: float = 0.06 # a pixel changed: a channel moved by this much

var _out := ""

func run() -> void:
	timeout_sec = 900.0
	_out = str(arg("out", ProjectSettings.globalize_path("user://gag_shots")))
	DirAccess.make_dir_recursive_absolute(_out)
	var want: Array = []
	for f in str(arg("frames", "1,8,20,34,46")).split(","):
		want.append(int(f))
	base_bodies()
	await boot(11)
	await freeze_ai()
	var gull := get_first_node_in_group("hat_gull")
	if gull:
		gull.set("active", false)
	var victim: BaseCharacter = team_units(BaseCharacter.Team.BLUE)[1]
	var killer: BaseCharacter = team_units(BaseCharacter.Team.RED)[1]
	for target in str(arg("targets", "blunderbuss:40")).split(";", false):
		var t := target.split(":")
		await shoot(victim, killer, StringName(t[0]), float(t[1]), float(t[2]) if t.size() > 2 else -1.0, want)
	await unboot()

func clear_view(from: Vector3, at: Vector3) -> bool:
	var space := root.get_world_3d().direct_space_state
	for to: Vector3 in [at + Vector3.UP * 1.0, at + Vector3.UP * 8.0]:
		var q := PhysicsRayQueryParameters3D.create(from, to)
		q.collision_mask = 1
		if not space.intersect_ray(q).is_empty():
			return false
	return true

func shoot(victim: BaseCharacter, killer: BaseCharacter, weapon_id: StringName, range_m: float, view_deg: float, want: Array) -> void:
	var g := get_first_node_in_group("kill_gags")
	var at := victim.global_position
	var away := Vector3(at.x - killer.global_position.x, 0.0, at.z - killer.global_position.z).normalized()
	var cam := Camera3D.new()
	root.add_child(cam)
	var player_cam := root.get_camera_3d()
	cam.fov = player_cam.fov if player_cam else 75.0
	var views: Array = [view_deg] if view_deg >= 0.0 else VIEWS
	var picked: float = views[0]
	for v: float in views:
		picked = v
		if clear_view(at - away.rotated(Vector3.UP, deg_to_rad(v)) * range_m + Vector3.UP * 1.7, at):
			break
	cam.global_position = at - away.rotated(Vector3.UP, deg_to_rad(picked)) * range_m + Vector3.UP * 1.7
	cam.look_at(at + Vector3.UP * 1.0, Vector3.UP)
	cam.make_current()
	if killer.current_weapon:
		killer.current_weapon.stats = load(RoleCombat.weapon_path(weapon_id))
	await frames(20)
	var stem := "%s_%d" % [weapon_id, int(range_m)]
	var before := await grab()
	before.save_png(_out.path_join(stem + "_before.png"))
	victim.health_component.take_damage(10000.0, false, killer, Vector3.INF)
	if weapon_id == &"keg_mortar":
		VfxSheets.on_keg(self, at)
	var start := -1
	for f in 200:
		await physics_frame
		if start < 0 and victim.visual and not victim.visual.visible: # the puff took the body
			start = f
		if start >= 0 and want.has(f - start):
			var elements: Array = g.call("drawn") if g else []
			var grid := PackedByteArray()
			grid.resize(GRID.x * GRID.y)
			var cpu := float(rasterise(cam, elements, grid, root.get_visible_rect().size)) / float(grid.size())
			var bodies := elements.filter(func(e: Array) -> bool: return int(e[2]) == 2).size()
			var shot := await grab()
			var file := "%s_f%02d.png" % [stem, f - start]
			shot.save_png(_out.path_join(file))
			print("TILE file=%s weapon=%s range=%d view=%d frame=%d cpu=%.2f gpu_changed=%.2f bodies=%d" % [file, weapon_id, int(range_m), int(picked), f - start, cpu * 100.0, changed(before, shot) * 100.0, bodies])
			for e: Array in elements:
				if int(e[2]) == 1 and float(e[3]) >= 0.9 and float(e[1]) > 0.0:
					var k := rim_contrast(cam, e, shot)
					print("STAR_RIM file=%s weapon=%s range=%d frame=%d rays=%d rim_l=%.3f ring_l=%.3f view=%d rim_contrast=%.2f fill_contrast=%.2f edge=%.2f %s (main: the stronger of rim and fill >= %.1f) rim_p10=%.2f" % [file, weapon_id, int(range_m), f - start, k.rays, k.rim, k.ring, int(picked), k.median, k.fill, maxf(k.median, k.fill), "PASS" if maxf(k.median, k.fill) >= EDGE_BAR else "FAIL", EDGE_BAR, k.p10])
			if f - start >= int(want.max()):
				break
	if start < 0:
		print("TILE weapon=%s range=%d NO PUFF in 200 frames" % [weapon_id, int(range_m)])
	cam.queue_free()
	await sim_seconds(1.2)
	gm.blue_tickets = maxi(gm.blue_tickets, 50)
	gm.red_tickets = maxi(gm.red_tickets, 50)
	gm._respawn_at.erase(victim)
	gm._respawn(victim)
	await frames(4)

## WCAG relative luminance of an sRGB pixel
static func luma(c: Color) -> float:
	var l := func(v: float) -> float: return v / 12.92 if v <= 0.04045 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * l.call(c.r) + 0.7152 * l.call(c.g) + 0.0722 * l.call(c.b)

## main's reviewed note on the star (2026-11-25): the luminance contrast between the star's ink rim and the ring of
## background just outside it, read off the GPU frame. Along RAYS rays from the star's middle (inside it the bone fill)
## the rim is the darkest pixel of the first RIM_WINDOW px after the fill ends (a pixel under half the fill's
## luminance), the ring the median of the RING px past that window. Contrast (lighter + 0.05) / (darker + 0.05) per
## ray; the median and the tenth percentile over the rays. The star's roll is not needed: rays walk the real pixels.
const RAYS: int = 72
const EDGE_BAR: float = 3.0 # 2026-11-25: the star's edge, rim OR fill whichever is stronger, 3:1 or more
const RIM_WINDOW: int = 5
const RING: Vector2i = Vector2i(3, 7)
func rim_contrast(cam: Camera3D, e: Array, img: Image) -> Dictionary:
	var view := Vector2(img.get_size())
	var depth := -(cam.global_transform.affine_inverse() * (e[0] as Vector3)).z
	var c := cam.unproject_position(e[0])
	var r := float(e[1]) / (depth * tan(deg_to_rad(cam.fov) * 0.5)) * view.y * 0.5
	var at := func(p: Vector2) -> float:
		var q := Vector2i(clampi(int(p.x), 0, img.get_width() - 1), clampi(int(p.y), 0, img.get_height() - 1))
		return luma(img.get_pixelv(q))
	var fill: float = at.call(c)
	var ratios: Array[float] = []
	var fills: Array[float] = [] # the bone fill against the same ring (the fill, not the rim, carries a star on a dark wall)
	var rims := 0.0
	var rings := 0.0
	for i in RAYS:
		var d := Vector2.from_angle(TAU * i / RAYS)
		var edge := -1
		for s in range(1, int(r * 1.05)):
			if float(at.call(c + d * s)) < fill * 0.5:
				edge = s
				break
		if edge < 0:
			continue
		var rim := 1.0
		for s in range(edge, edge + RIM_WINDOW):
			rim = minf(rim, at.call(c + d * s))
		var ring: Array[float] = []
		for s in range(edge + RIM_WINDOW + RING.x, edge + RIM_WINDOW + RING.y):
			ring.append(at.call(c + d * s))
		ring.sort()
		var bg := ring[ring.size() / 2]
		ratios.append((maxf(rim, bg) + 0.05) / (minf(rim, bg) + 0.05))
		var inner: float = at.call(c + d * maxf(1.0, edge - RIM_WINDOW - 2))
		fills.append((maxf(inner, bg) + 0.05) / (minf(inner, bg) + 0.05))
		rims += rim
		rings += bg
	ratios.sort()
	fills.sort()
	var n := ratios.size()
	return {"rays": n, "rim": rims / maxf(n, 1), "ring": rings / maxf(n, 1), "median": ratios[n / 2] if n > 0 else 0.0,
		"p10": ratios[n / 10] if n > 0 else 0.0, "fill": fills[n / 2] if n > 0 else 0.0}

func grab() -> Image:
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()

## The share of pixels that differ between two frames (sampled every second pixel)
func changed(a: Image, b: Image) -> float:
	if a.get_size() != b.get_size():
		return -1.0
	var n := 0
	var hit := 0
	for y in range(0, a.get_height(), 2):
		for x in range(0, a.get_width(), 2):
			var p := a.get_pixel(x, y)
			var q := b.get_pixel(x, y)
			n += 1
			if absf(p.r - q.r) > CHANGED or absf(p.g - q.g) > CHANGED or absf(p.b - q.b) > CHANGED:
				hit += 1
	return float(hit) / float(maxi(n, 1))

## tests/suites/slapstick.gd rasterise: a blob is a disc (the shader's edge), a star the shader's star, a body a disc
func rasterise(cam: Camera3D, elements: Array, grid: PackedByteArray, view: Vector2) -> int:
	var half := tan(deg_to_rad(cam.fov) * 0.5)
	for e: Array in elements:
		var at: Vector3 = e[0]
		var depth := -(cam.global_transform.affine_inverse() * at).z
		if float(e[3]) < SEEN_ALPHA or float(e[1]) <= 0.0 or depth <= cam.near:
			continue
		var c := cam.unproject_position(at) / view * Vector2(GRID)
		var r := float(e[1]) / (depth * half) * GRID.y * 0.5
		for y in range(maxi(0, floori(c.y - r)), mini(GRID.y, ceili(c.y + r) + 1)):
			for x in range(maxi(0, floori(c.x - r)), mini(GRID.x, ceili(c.x + r) + 1)):
				var q := (Vector2(x + 0.5, y + 0.5) - c).abs() / maxf(r, 0.001)
				if (sqrt(q.x) + sqrt(q.y) <= 0.92) if int(e[2]) == 1 else (q.length() <= 0.86):
					grid[y * GRID.x + x] = 1
	return grid.count(1)
