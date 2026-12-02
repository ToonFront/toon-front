extends "res://tests/lib/test_case.gd"
# Where the code-built HUD controls really sit (lane killmark, the anchor audit). The kill confirm sat at the screen's
# top-left corner because set_anchors_preset() on a node already in the tree keeps the node where it was: it moves the
# anchors and rewrites the offsets to match (keep_offsets = false means "keep the position"). On a fresh Control that
# is (0, 0) with a size of 0. A call made before the node enters the tree, or followed by explicit offsets, is safe.
# This suite reads the global rect of each control built that way, at two desktop window sizes, against the place its
# code means. It names the branch that decided: every check prints the rect it measured.
#
#   1. squad line      SquadCommand.hud_line, bottom-left, 28 px in, its top 120 px above the bottom
#   2. lost panel      NetHud.lost_panel, centred: its centre-x on the screen's, its top 90 px above the centre
#   3. end vote        EndVote on the results screen, bottom centre, its bottom BOTTOM_GAP above the screen's bottom
#   4. crew bar        PerkBar "Crew", CREW_RECT from the bottom-left corner
#   5. perk cards      PerkBar "Cards", bottom centre, CARDS_BOTTOM_GAP above the bottom
#   6. role button     EscortRoleMenu's button, top centre, BUTTON_TOP below the top
#   7. escort clock    EscortMode._label, centred under the top banner's top edge + 31 (48 before ruling P4 moved it off the badges)
#   8. quick clock     QuickMode._clock, the same place
#
# Run windowed in a headless mutter to also save the frames (tag=, shots=/abs/dir); headless it sets each window size.

const MODES_PATH := "res://scripts/modes/match_modes.gd"
const SIZES := [["1920x1080", Vector2i(1920, 1080)], ["1366x768", Vector2i(1366, 768)]]
const TOL := 1.0

var MM = null
var shots := ""
var tag := ""
var windowed := false

func run() -> void:
	timeout_sec = 300.0
	MM = load(MODES_PATH)
	shots = str(arg("shots", ""))
	tag = str(arg("tag", "desktop"))
	windowed = DisplayServer.get_name() != "headless"
	if shots != "":
		DirAccess.make_dir_recursive_absolute(shots)
	await _conquest()
	await _escort()
	await _quick()
	NetBoot.options.erase("mode")
	MM.reset()
	MapRegistry.reset()

func _boot_mode(mode_id: String) -> void:
	MM.reset()
	MapRegistry.reset()
	if mode_id == "":
		NetBoot.options.erase("mode")
	else:
		NetBoot.options["mode"] = mode_id
	await boot(5)
	await freeze_ai()
	await frames(3)

## Runs `measure` at each window size (headless) or at the window's own size (windowed), then saves a frame
func _each_size(name: String, measure: Callable) -> void:
	if windowed:
		await frames(4)
		measure.call(root.get_visible_rect().size, "window %dx%d" % [root.size.x, root.size.y])
		if shots != "":
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png(shots.path_join("%s_%s.png" % [tag, name]))
		return
	var was := root.size
	for s: Array in SIZES:
		root.size = s[1]
		await frames(3)
		measure.call(root.get_visible_rect().size, str(s[0]))
	root.size = was
	await frames(2)

func _place(label: String, c: Control, at: String, want: Vector2, got: Vector2, canvas: Vector2) -> void:
	var r := c.get_global_rect() if c else Rect2()
	var inside := c != null and Rect2(Vector2.ZERO, canvas).grow(0.5).encloses(r)
	var ok := c != null and c.is_inside_tree() and got.distance_to(want) <= TOL and inside
	check("%s: %s" % [label, at], ok, "rect %s, %s %s (want %s), canvas %s, inside %s" % [r, "point", got, want, canvas, inside])
	print("SITE %s | %s | want %s | got %s | rect %s | canvas %s" % [label, at, want, got, r, canvas])

static func top_left(r: Rect2) -> Vector2:
	return r.position

static func top_centre(r: Rect2) -> Vector2:
	return Vector2(r.position.x + r.size.x * 0.5, r.position.y)

static func bottom_centre(r: Rect2) -> Vector2:
	return Vector2(r.position.x + r.size.x * 0.5, r.end.y)

# ---- conquest: 1-5 ------------------------------------------------------------------------------------------------

func _conquest() -> void:
	await _boot_mode("")
	var hud: HUD = main_node.get_node("HUD")
	var cmd := main_node.get_node_or_null("SquadCommand") as SquadCommand
	var hud_line: Label = cmd.hud_line if cmd else null
	check("1. the squad line is built", hud_line != null)
	var net_hud := NetHud.new() # as NetClient does on a net client (scripts/net/net_client.gd: hud.add_child)
	hud.add_child(net_hud)
	await frames(2)
	net_hud.show_lost()
	var perk_bar := hud.get_node_or_null("PerkBar") as Control
	var crew := perk_bar.get_node_or_null("Crew") as Control if perk_bar else null
	var cards := perk_bar.get_node_or_null("Cards") as Control if perk_bar else null
	check("4./5. the perk bar is built", crew != null and cards != null)
	var screen: Control = main_node.get("game_over_screen")
	var vote := EndVote.create(screen, EndVote.questions()[0], {})
	var ctx := {"hud_line": hud_line, "net_hud": net_hud, "crew": crew, "cards": cards, "vote": vote, "screen": screen}
	await _each_size("conquest", _m_conquest.bind(ctx))
	# the end vote on the results screen (shown for its own frame)
	net_hud.hide_lost()
	screen.visible = true
	await _each_size("endvote", _m_vote.bind(ctx))
	screen.visible = false
	await unboot()

func _m_conquest(canvas: Vector2, at: String, ctx: Dictionary) -> void:
	var hud_line: Label = ctx["hud_line"]
	if hud_line:
		_place("1. squad line", hud_line, at, Vector2(28.0, canvas.y - 120.0), top_left(hud_line.get_global_rect()), canvas)
	var net_hud: NetHud = ctx["net_hud"]
	_place("2. lost panel", net_hud.lost_panel, at, Vector2(canvas.x * 0.5, canvas.y * 0.5 - 90.0), top_centre(net_hud.lost_panel.get_global_rect()), canvas)
	print("     net hud rect %s" % net_hud.get_global_rect())
	var crew: Control = ctx["crew"]
	var cards: Control = ctx["cards"]
	if crew and cards:
		_place("4. crew bar", crew, at, Vector2(PerkBar.CREW_RECT.position.x, canvas.y + PerkBar.CREW_RECT.position.y), top_left(crew.get_global_rect()), canvas)
		_place("5. perk cards", cards, at, Vector2(canvas.x * 0.5, canvas.y - PerkBar.CARDS_BOTTOM_GAP), bottom_centre(cards.get_global_rect()), canvas)

func _m_vote(canvas: Vector2, at: String, ctx: Dictionary) -> void:
	var vote: Control = ctx["vote"]
	_place("3. end vote", vote, at, Vector2(canvas.x * 0.5, canvas.y - EndVote.BOTTOM_GAP), bottom_centre(vote.get_global_rect()), canvas)
	print("     results screen rect %s" % (ctx["screen"] as Control).get_global_rect())

# ---- escort: 6-7 --------------------------------------------------------------------------------------------------

func _escort() -> void:
	await _boot_mode("escort")
	var hud: HUD = main_node.get_node("HUD")
	var m: Object = gm.get("mode")
	var button := hud.get_node_or_null(EscortRoleMenu.BUTTON_NAME) as Control
	var label: Label = m.get("_label") if m else null
	var banner := hud.get_node_or_null("TopBanner") as Control
	check("6./7. escort is on, with its role button and clock", m is EscortMode and button != null and label != null and banner != null)
	if button and label and banner:
		await _each_size("escort", _m_escort.bind(button, label, banner))
	await unboot()

func _m_escort(canvas: Vector2, at: String, button: Control, label: Control, banner: Control) -> void:
	_place("6. role button", button, at, Vector2(canvas.x * 0.5, EscortRoleMenu.BUTTON_TOP), top_centre(button.get_global_rect()), canvas)
	_place("7. escort clock", label, at, Vector2(canvas.x * 0.5, banner.get_global_rect().position.y + 31.0), top_centre(label.get_global_rect()), canvas)

# ---- quick (team deathmatch): 8 -----------------------------------------------------------------------------------

func _quick() -> void:
	await _boot_mode("tdm")
	var hud: HUD = main_node.get_node("HUD")
	var m: Object = gm.get("mode")
	var clock: Label = m.get("_clock") if m else null
	var banner := hud.get_node_or_null("TopBanner") as Control
	check("8. a quick mode is on, with its clock", m is QuickMode and clock != null and banner != null)
	if clock and banner:
		await _each_size("quick", _m_quick.bind(clock, banner))
	await unboot()

func _m_quick(canvas: Vector2, at: String, clock: Control, banner: Control) -> void:
	_place("8. quick clock", clock, at, Vector2(canvas.x * 0.5, banner.get_global_rect().position.y + 48.0), top_centre(clock.get_global_rect()), canvas)
