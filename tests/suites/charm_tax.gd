extends "res://tests/lib/test_case.gd"
# Feature charm, step 3: the Tax Notice board at every spawn (GAME_DESIGN 4.1, running jokes): a kit board with a painted
# notice that shows one absurd tea-tax line from a list in data (20 lines, tr() keys).
#   1 the lines: 20 distinct lines, a title and a signature in a Translation resource; tr() gives each one; every one
#     passes the names blocklist (letters joined across words and numbers, as PlayerNames.is_clean reads them)
#   2 on every map (MapRegistry.all_ids()): one board at each camp, 5-8 m from its base point (outside the spawn box,
#     +-3 x and +-4 z), on the ground, in a clear spot (no world collider in its box), seen from the base point (no
#     world collider on the line of sight), with no collider of its own (it changes no path and stops no shot)
#   3 the board shows a line of the list; both camps show the same notice
#   4 readable from the spawn point: the player at the base point, turned to the board; the font's em projected on a
#     720-px-tall view: body 14 px or more, title 20 px or more (the title is 10 capitals; the paper's width bounds it)
#   5 every one of the 20 lines fits the paper (wrapped at the label's width, the text block is no taller than the
#     body box), and the title fits the paper's width
#   6 the frame cost per device class from a camp: the boards in view draw 4 draw calls at most, no transparent
#     surface (the text is alpha-cut: the opaque pass), and the far camp's board is culled
# The feature is found by its group (duck-typed), so on a build without it every check FAILs with a number.

const BOARD_PATH := "res://scripts/charm/tax_board.gd"
const LINES_PATH := "res://data/charm/tax_notice.tres"
const LINE_COUNT: int = 20
const TITLE_KEY := "TAX_NOTICE_TITLE"
const SIGNED_KEY := "TAX_NOTICE_SIGNED"
const VIEW_HEIGHT: float = 720.0
const BODY_MIN_PX: float = 14.0
const TITLE_MIN_PX: float = 20.0
const CAMP_MIN_M: float = 5.0
const CAMP_MAX_M: float = 8.0
## The board's footprint must be clear of world colliders (layer 1) in this box, centred 1.6 m over its feet
const CLEAR_BOX := Vector3(2.8, 2.6, 0.3)
## Draw calls per device class (DeviceClass.Kind order) the boards in view may take: one board mesh and three labels
const DRAW_BUDGET: Array[int] = [4, 4, 4, 4]

var _lines: Array[String] = []

func run() -> void:
	check("the Tax Notice script exists (%s)" % BOARD_PATH, ResourceLoader.exists(BOARD_PATH))
	section_lines()
	for id in MapRegistry.all_ids():
		await section_map(id)
	MapRegistry.reset()

# ---- 1 the lines -------------------------------------------------------------------------------

func line_keys() -> Array[String]:
	var keys: Array[String] = []
	for i in LINE_COUNT:
		keys.append("TAX_LINE_%02d" % (i + 1))
	return keys

func section_lines() -> void:
	var res: Translation = load(LINES_PATH) as Translation if ResourceLoader.exists(LINES_PATH) else null
	var texts: Array[String] = []
	for key in line_keys():
		var text := String(res.get_message(key)) if res else ""
		if not text.is_empty():
			texts.append(text)
	var unique := {}
	for t in texts:
		unique[t] = true
	_lines = texts
	check("%d tax lines in the data (%s), all distinct (%d distinct), with a title and a signature" % [texts.size(), LINES_PATH, unique.size()],
		texts.size() == LINE_COUNT and unique.size() == LINE_COUNT and res != null
		and not String(res.get_message(TITLE_KEY)).is_empty() and not String(res.get_message(SIGNED_KEY)).is_empty())
	var dirty: Array = []
	for key in line_keys() + [TITLE_KEY, SIGNED_KEY]:
		var text := String(res.get_message(key)) if res else ""
		if text.is_empty() or not passes_blocklist(text):
			dirty.append(key)
	check("every line, the title and the signature pass the names blocklist (%d fail)" % dirty.size(), res != null and dirty.is_empty(), str(dirty))

## PlayerNames.is_clean's word checks on a free text: the letters joined across words and the digits joined
## (its 24-character and ASCII-only rules are for names, not for a notice)
func passes_blocklist(text: String) -> bool:
	var letters := ""
	var digits := ""
	for ch in text:
		var code := ch.unicode_at(0)
		if code >= 48 and code <= 57:
			digits += ch
		elif (code >= 65 and code <= 90) or (code >= 97 and code <= 122):
			letters += ch.to_lower()
	for fragment in PlayerNames.BLOCKED_FRAGMENTS:
		if letters.contains(fragment):
			return false
	for number in PlayerNames.BLOCKED_NUMBERS:
		if digits.contains(number):
			return false
	return true

# ---- 2-6 per map -------------------------------------------------------------------------------

func section_map(id: StringName) -> void:
	MapRegistry.select(id)
	await boot(3)
	await freeze_ai()
	await frames(6) # the boards look for their spot after the first physics frames
	var boards: Array = get_nodes_in_group("tax_board")
	check("%s: one Tax Notice board at each camp (%d boards, want 2)" % [id, boards.size()], boards.size() == 2)
	if id == MapRegistry.all_ids()[0]:
		check("tr() gives every tax line once the boards are up (%d of %d)" % [line_keys().filter(func(k: String) -> bool: return tr(k) != k).size(), LINE_COUNT],
			line_keys().all(func(k: String) -> bool: return tr(k) != k and _lines.has(tr(k))))
		section_fit(boards)
	var shown: Array[String] = []
	for team in [BaseCharacter.Team.BLUE, BaseCharacter.Team.RED]:
		var base := gm.base_position(team)
		var board := nearest(boards, base)
		var tag := "%s %s camp" % [id, "blue" if team == BaseCharacter.Team.BLUE else "red"]
		if board == null:
			check("%s: a board stands at the camp" % tag, false)
			continue
		var flat := Vector2(board.global_position.x - base.x, board.global_position.z - base.z).length()
		check("%s: the board stands %.1f m from the base point (%.0f-%.0f m)" % [tag, flat, CAMP_MIN_M, CAMP_MAX_M], flat >= CAMP_MIN_M and flat <= CAMP_MAX_M)
		var ground := ground_under(board.global_position)
		check("%s: the board stands on the ground (feet %.2f m over it)" % [tag, board.global_position.y - ground], absf(board.global_position.y - ground) <= 0.25)
		var hits := clear_box_hits(board)
		check("%s: no world collider in the board's box (%d hit)" % [tag, hits], hits == 0)
		var body := label(board, "Body")
		var text_at := body.global_position if body else board.global_position + Vector3.UP * 1.8
		var los := root.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(base + Vector3.UP * 1.6, text_at, 1))
		check("%s: the notice is seen from the base point (nothing on the line of sight)" % tag, los.is_empty(), str(los.get("collider", "")))
		check("%s: the board has no collider (it stops no shot and changes no path)" % tag, board.find_children("*", "CollisionObject3D", true, false).is_empty())
		shown.append(body.text if body else "")
		await section_readable(board, base, tag)
		await section_cost(board, boards, base, tag)
	check("%s: both boards show one line of the list, the same one (%s)" % [id, str(shown)],
		shown.size() == 2 and shown[0] == shown[1] and _lines.has(shown[0]))
	await unboot()

func nearest(boards: Array, at: Vector3) -> Node3D:
	var best: Node3D = null
	for b: Node3D in boards:
		if best == null or b.global_position.distance_to(at) < best.global_position.distance_to(at):
			best = b
	return best

func label(board: Node, label_name: String) -> Label3D:
	return board.find_child(label_name, true, false) as Label3D

func ground_under(at: Vector3) -> float:
	var hit := root.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3.UP * 4.0, at + Vector3.DOWN * 6.0, 1))
	return (hit.position as Vector3).y if not hit.is_empty() else -INF

func clear_box_hits(board: Node3D) -> int:
	var shape := BoxShape3D.new()
	shape.size = CLEAR_BOX
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.collision_mask = 1
	query.transform = Transform3D(Basis(Vector3.UP, board.global_rotation.y), board.global_position + Vector3.UP * (CLEAR_BOX.y / 2.0 + 0.3))
	return root.get_world_3d().direct_space_state.intersect_shape(query, 8).size()

# ---- 4 readable --------------------------------------------------------------------------------

func section_readable(board: Node3D, base: Vector3, tag: String) -> void:
	var p := player()
	var body := label(board, "Body")
	var title := label(board, "Title")
	if p == null or body == null or title == null:
		check("%s: the notice is readable from the spawn point (no player, body or title label)" % tag, false)
		return
	place(p, base, rad_to_deg(yaw_towards(base, body.global_position)))
	await frames(2)
	await aim_at(p, body.global_position)
	await frames(2)
	var cam := p.camera
	var body_px := em_px(cam, body)
	var title_px := em_px(cam, title)
	check("%s: readable from the spawn point: body %.1f px (min %.0f), title %.1f px (min %.0f) on a %.0f-px-tall view, in view %s" % [tag, body_px, BODY_MIN_PX, title_px, TITLE_MIN_PX, VIEW_HEIGHT, cam.is_position_in_frustum(body.global_position)],
		body_px >= BODY_MIN_PX and title_px >= TITLE_MIN_PX and cam.is_position_in_frustum(body.global_position) and cam.is_position_in_frustum(title.global_position))
	metric("charm_tax_body_px_%s" % tag.replace(" ", "_"), body_px)

## The label's em (font size times pixel size) as pixels on a VIEW_HEIGHT-tall view through this camera
func em_px(cam: Camera3D, l: Label3D) -> float:
	var depth := (l.global_position - cam.global_position).dot(-cam.global_basis.z)
	if depth <= 0.0:
		return 0.0
	return l.font_size * l.pixel_size * VIEW_HEIGHT / (2.0 * depth * tan(deg_to_rad(cam.fov) / 2.0))

# ---- 5 every line fits ---------------------------------------------------------------------------

func section_fit(boards: Array) -> void:
	var board: Node3D = boards[0] if not boards.is_empty() else null
	var body: Label3D = label(board, "Body") if board else null
	var title: Label3D = label(board, "Title") if board else null
	if body == null or title == null or _lines.size() != LINE_COUNT:
		check("every tax line fits the paper (no board, label or lines)", false)
		return
	var box_h := float(board.get("body_height"))
	var paper_w := float(board.get("paper_width"))
	var worst := 0.0
	var too_tall: Array = []
	for text in _lines:
		var h := text_height(body, text)
		worst = maxf(worst, h)
		if h > box_h:
			too_tall.append(text)
	check("every tax line fits the paper: the tallest wraps to %.2f m (body box %.2f m)" % [worst, box_h], box_h > 0.0 and too_tall.is_empty(), str(too_tall))
	var font := title.font if title.font else ThemeDB.fallback_font
	var title_w := font.get_string_size(tr(TITLE_KEY), HORIZONTAL_ALIGNMENT_LEFT, -1, title.font_size).x * title.pixel_size
	check("the title fits the paper's width (%.2f m of %.2f m)" % [title_w, paper_w], paper_w > 0.0 and title_w <= paper_w)

func text_height(l: Label3D, text: String) -> float:
	var font := l.font if l.font else ThemeDB.fallback_font
	var flags := TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND
	var size := font.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_CENTER, l.width, l.font_size, -1, flags)
	return (size.y + l.line_spacing * maxf(0.0, roundf(size.y / font.get_height(l.font_size)) - 1.0)) * l.pixel_size

# ---- 6 frame cost --------------------------------------------------------------------------------

func section_cost(board: Node3D, boards: Array, base: Vector3, tag: String) -> void:
	var holder := board.get_parent()
	var eye := base + Vector3.UP * 1.6
	for kind in DeviceClass.NAMES.size():
		DeviceClass.current = kind as DeviceClass.Kind
		if holder and holder.has_method("apply_device_class"):
			holder.call("apply_device_class")
		var draws := 0
		var transparent := 0
		for b: Node3D in boards:
			for g: GeometryInstance3D in b.find_children("*", "GeometryInstance3D", true, false):
				if not g.is_visible_in_tree():
					continue
				if g.visibility_range_end > 0.0 and eye.distance_to(g.global_position) > g.visibility_range_end:
					continue
				if g is Label3D:
					draws += 1
					transparent += 1 if (g as Label3D).alpha_cut == Label3D.ALPHA_CUT_DISABLED else 0
				elif g is MeshInstance3D and (g as MeshInstance3D).mesh:
					draws += (g as MeshInstance3D).mesh.get_surface_count()
		var name: String = DeviceClass.NAMES[kind]
		check("%s, %s: the boards in view draw %d draw calls (budget %d), %d transparent (want 0)" % [tag, name, draws, DRAW_BUDGET[kind], transparent],
			draws > 0 and draws <= DRAW_BUDGET[kind] and transparent == 0)
	DeviceClass.current = DeviceClass.Kind.DESKTOP
	if holder and holder.has_method("apply_device_class"):
		holder.call("apply_device_class")
