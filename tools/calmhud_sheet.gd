extends "res://tests/lib/test_case.gd"
# Frames for the calm HUD's LOOK sheet (lane calmhud, pillar 8). Runs on the base build and on the branch head alike, so
# the sheet shows before and after. A headless engine draws nothing: run it in a headless mutter, once per screen:
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1920x1080 --wayland-display calmhud-shots -- \
#     sh -c 'env -u WAYLAND_DISPLAY timeout 600 godot --display-driver x11 --fullscreen --fixed-fps 60 --path . \
#       --script tools/calmhud_sheet.gd -- out=/abs/dir tag=after_1920'
#
# Output: <out>/<tag>_fight.png (a far foe in the sights, a hit taken from the side, Q charging) and <out>/<tag>_ready.png
# (Q just filled: the head shows the one-time tip). tools/calmhud_sheet.py lays them out.

func run() -> void:
	timeout_sec = 600.0
	var out := str(arg("out", ProjectSettings.globalize_path("user://calmhud_sheet")))
	var tag := str(arg("tag", "shot"))
	DirAccess.make_dir_recursive_absolute(out)
	await boot(7)
	await sim_seconds(8.0)
	await freeze_ai()
	var p := player()
	var st: RoleState = Roles.assign(p, &"cook")
	var layer := main_node.get_node_or_null("RoleLayer")
	if layer and layer.has_method("reset_ready_tip"):
		layer.call("reset_ready_tip")
	st.moment_charge = st.role.moment.charge * 0.4
	var reds: Array = team_units(BaseCharacter.Team.RED)
	var foe: BaseCharacter = reds[0]
	var ahead := -p.global_transform.basis.z
	ahead.y = 0.0
	var spot := p.global_position + ahead.normalized() * float(arg("range", 24.0))
	place(foe, spot, yaw_towards(spot, p.global_position))
	await sim_seconds(0.5)
	await aim_at(p, body_point(foe))
	if reds.size() > 1: # a hit from the right side: the damage arc and the taken number
		p.health_component.take_damage(18.0, false, reds[1])
	await frames(6)
	print("WINDOW %s canvas %s" % [root.get_texture().get_size(), root.get_visible_rect().size])
	var img := await _shot(out.path_join("%s_fight.png" % tag))
	_rendered_checks(img, tag)
	st.moment_charge = st.role.moment.charge
	await frames(8)
	await _shot(out.path_join("%s_ready.png" % tag))
	check("calmhud sheet frames taken", true)
	await unboot()

func _shot(path: String) -> Image:
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	img.save_png(path)
	print("SHOT %s" % path)
	return img

## The bar numbers must stand out on a rendered frame (main ruling 14a: WCAG contrast >= 4.5 between the text and the
## bar under it), and the roster heads must be heads, not dots (14b: >= 15 px tall at 1366x768, >= 4 px apart).
const MIN_CONTRAST: float = 4.5
const MIN_HEAD_PX: float = 15.0
const MIN_HEAD_GAP_PX: float = 4.0

func _rendered_checks(img: Image, tag: String) -> void:
	var hud := main_node.get_node("HUD")
	var to_px := root.get_final_transform()
	var pairs: Array = [["blue tickets", hud.get("blue_ticket_label"), hud.get("blue_progress_bar")],
		["red tickets", hud.get("red_ticket_label"), hud.get("red_progress_bar")], ["hp", hud.get("hp_label"), hud.get("hp_bar")]]
	var worst := 99.0
	var lines: Array = []
	for t: Array in pairs:
		var label := t[1] as Label
		var bar := t[2] as Range
		if label == null or bar == null:
			lines.append("%s missing" % t[0])
			worst = 0.0
			continue
		# the text's own box (centred in the label) inside the bar's filled part, in window pixels
		var font := label.get_theme_font(&"font")
		var fs := label.get_theme_font_size(&"font_size")
		var ts := font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		var lr := label.get_global_rect()
		var box := Rect2(lr.position + (lr.size - ts) * 0.5, ts)
		var br := (bar as Control).get_global_rect()
		var share := (bar.value - bar.min_value) / maxf(0.001, bar.max_value - bar.min_value)
		var fill := Rect2(br.position, Vector2(br.size.x * share, br.size.y))
		if bar is ProgressBar and (bar as ProgressBar).fill_mode == ProgressBar.FILL_END_TO_BEGIN:
			fill = Rect2(br.end.x - br.size.x * share, br.position.y, br.size.x * share, br.size.y)
		var area := box.intersection(fill)
		var px := Rect2(to_px * area.position, (to_px * area.end) - (to_px * area.position))
		var lums: Array = []
		for y in range(int(px.position.y), int(px.end.y)):
			for x in range(int(px.position.x), int(px.end.x)):
				if x >= 0 and y >= 0 and x < img.get_width() and y < img.get_height():
					lums.append(_lum(img.get_pixel(x, y)))
		if lums.size() < 20:
			lines.append("%s: %d px only" % [t[0], lums.size()])
			worst = 0.0
			continue
		lums.sort()
		var lo: float = lums[int(lums.size() * 0.02)]
		var hi: float = lums[int(lums.size() * 0.98)]
		var ratio := (hi + 0.05) / (lo + 0.05)
		worst = minf(worst, ratio)
		lines.append("%s '%s' %.2f:1 (%d px)" % [t[0], label.text, ratio, lums.size()])
	print("CONTRAST %s | %s" % [tag, " | ".join(lines)])
	check("%s: every bar number has contrast >= %.1f:1 on the rendered frame (worst %.2f)" % [tag, MIN_CONTRAST, worst], worst >= MIN_CONTRAST, " | ".join(lines))
	var heads := hud.get_node_or_null("TopBanner/RosterHeads")
	if heads == null or not heads.has_method("head_rects"):
		check("%s: roster heads drawn" % tag, false)
		return
	var hx := heads as Control
	var rects: Array = []
	for pair: Array in heads.call("head_rects"):
		var r: Rect2 = pair[1]
		var g := hx.get_global_transform_with_canvas() * r.position
		var e := hx.get_global_transform_with_canvas() * r.end
		rects.append(Rect2(to_px * g, (to_px * e) - (to_px * g)))
	rects.sort_custom(func(a: Rect2, b: Rect2) -> bool: return a.position.x < b.position.x)
	var min_h := 999.0
	var min_gap := 999.0
	for i in rects.size():
		min_h = minf(min_h, (rects[i] as Rect2).size.y)
		if i > 0:
			min_gap = minf(min_gap, (rects[i] as Rect2).position.x - (rects[i - 1] as Rect2).end.x)
	print("HEADS %s | %d heads | min height %.1f px | min gap %.1f px" % [tag, rects.size(), min_h, min_gap])
	check("%s: roster heads >= %d px tall and >= %d px apart (%.1f, %.1f)" % [tag, MIN_HEAD_PX, MIN_HEAD_GAP_PX, min_h, min_gap],
		rects.size() > 0 and min_h >= MIN_HEAD_PX and min_gap >= MIN_HEAD_GAP_PX)

static func _lum(c: Color) -> float:
	var f := func(v: float) -> float: return v / 12.92 if v <= 0.04045 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * f.call(c.r) + 0.7152 * f.call(c.g) + 0.0722 * f.call(c.b)
