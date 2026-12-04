class_name RoleLayer
extends Node
# What the crew roles add to a match, wired from ONE line in Main (GAME_DESIGN 5, roadmap M4):
#   - every unit gets a role as it enters (RoleState): the player the one it picked, each bot the one its side misses
#     (RolePicker), and the bot picks again at every respawn;
#   - the player's button 1 (action "role_tool", F) uses the role's tool along the crosshair;
#   - the HUD shows the tool and its cooldown, and the deploy row on the death screen (RoleRow) picks the next role;
#   - the spot board (SpotBoard) for the Lookouts' spots;
#   - a body pressed against sandbags hops over them, so a wall never traps a bot.
# A net client gets none of the match side: the server gives roles and runs the tools.

const ACTION := &"role_tool"
## The role the player starts with, and keeps across matches of this session (the deploy row changes it)
static var player_choice: StringName = &"boarder"

var _match: GameManager = null
var _player: Player = null
var tool_box: VBoxContainer = null
var tool_label: Label = null
var tool_bar: ProgressBar = null
var row: RoleRow = null
## Feature kits, step 1: why a press of button 1 did nothing (over the tool cell, WHY_SECONDS), the dull click, and the
## role marker at the crosshair while the tool would work (ToolAim, ToolMark)
const WHY_SECONDS: float = 1.5
const DENY_SOUND := "res://assets/audio/kits/tool_deny.ogg"
var why_label: Label = null
## The plate under the reason (white text on a dark plate: readable on sand and on sky), centred over its own cell
var why_plate: PanelContainer = null
var why_cell: Control = null
const WHY_FONT: int = 22
const WHY_TEXT := Color(1.0, 1.0, 1.0)
const WHY_PLATE := Color(0.05, 0.07, 0.11, 0.9)
var why_left: float = 0.0
## Feature kits, step 2: the E (gadget) and Q (big moment) cells beside the F cell; the touch screen's main
## (TouchControls) for the buttons' labels; the HUD's old shared Bandage and Blazing cells, hidden for a kit role
var gadget_box: VBoxContainer = null
var gadget_label: Label = null
var gadget_bar: ProgressBar = null
var moment_box: VBoxContainer = null
var moment_label: Label = null
var moment_bar: ProgressBar = null
var _old_cells: Array[Control] = []
## The HUD's bottom block (the cells), its offsets as built, and the corner panels it must never cover (HP, ammo)
var _bottom: HBoxContainer = null
var _bottom_base: Vector2 = Vector2.ZERO
var _corners: Array[Control] = []
var _touch: TouchControls = null
## Lane kitfeel: each cell's second line (what the button does), the ability its gauge paints the icon of, and the
## ground preview of E and Q. The on-use line stands on the reason's plate, the first LINE_USES times an ability is used.
var verbs: Array[Label] = []
var icons: Array[StringName] = [&"", &"", &""]
var cooling: Array[float] = [0.0, 0.0, 0.0]
var preview: KitPreview = null
const VERB_FONT: int = 15
const LINE_USES: int = 3
const LINE_SECONDS: float = 2.2
## Uses whose line was shown, by ability id: saved in the settings file (K9), in memory only where that path is empty
static var lines_seen: Dictionary = {}
const LINES_SECTION := "kit_lines"
var line_label: Label = null
var line_left: float = 0.0
## Q's ground preview stands this long when Q becomes full, then only the cell glows (K8)
const MOMENT_RING_SECONDS: float = 1.5
var moment_ring_left: float = 0.0
var banner: MomentBanner = null
const MOMENT_LIT := Color(1.0, 0.78, 0.25)
const MOMENT_DIM := Color(0.72, 0.74, 0.78)
var deny: AudioStreamPlayer = null
var mark: ToolMark = null
## Refused presses explained this match (the tests read it)
var denies: int = 0
## The last aim result the marker drew (the tests read it)
var aim: Dictionary = {}
var _trigger_was: bool = false

static func install(main: Main) -> RoleLayer:
	var layer := RoleLayer.new()
	layer.name = "RoleLayer"
	layer._match = main.game_manager
	ensure_action()
	main.add_child(layer)
	if main.game_manager.net_role != GameManager.NetRole.CLIENT:
		main.game_manager.unit_spawned.connect(layer._on_unit_spawned)
		var board := SpotBoard.new()
		board.name = "SpotBoard"
		layer.add_child(board) # the match's board lives (and goes) with the layer
		var charge := KitCharge.new()
		charge.name = "KitCharge"
		layer.add_child(charge)
		charge.bind(main.game_manager) # after the layer's own unit_spawned: the role is assigned first
	main.game_manager.player_spawned.connect(layer._on_player_spawned)
	if main.game_manager.net_role != GameManager.NetRole.SERVER:
		layer._add_hud(main.hud)
		layer._touch = main.touch_controls
	return layer

## The role tool's action, on F unless the project or the player bound it elsewhere
static func ensure_action() -> void:
	if InputMap.has_action(ACTION):
		return
	InputMap.add_action(ACTION)
	var key := InputEventKey.new()
	key.physical_keycode = KEY_F
	InputMap.action_add_event(ACTION, key)

func _ready() -> void:
	process_physics_priority = 110 # after the units have moved (the hop reads this frame's slide)
	load_lines()

## Reads the lines already shown on this device (a value of another type, from an edited file, is dropped)
static func load_lines() -> void:
	var config := ConfigFile.new()
	if GameSettings.config_path == "" or config.load(GameSettings.config_path) != OK or not config.has_section(LINES_SECTION):
		return
	for id in config.get_section_keys(LINES_SECTION):
		var uses: Variant = config.get_value(LINES_SECTION, id)
		if uses is int:
			lines_seen[StringName(id)] = maxi(int(uses), 0)

## Writes one ability's count and leaves the rest of the settings file as it was
static func _save_line(id: StringName) -> void:
	if GameSettings.config_path == "":
		return
	var config := ConfigFile.new()
	config.load(GameSettings.config_path) # a missing file is fine: it is made
	config.set_value(LINES_SECTION, id, lines_seen[id])
	config.save(GameSettings.config_path)

func _on_unit_spawned(unit: BaseCharacter) -> void:
	var units := get_tree().get_nodes_in_group("characters")
	if unit is Player:
		Roles.assign(unit, player_choice)
		return
	var state := Roles.assign(unit, RolePicker.pick(unit, units).id)
	state.auto_pick = unit.get_node_or_null("BotBrain") != null

func _on_player_spawned(player: Player) -> void:
	_player = player
	if banner:
		banner.player = player # lane moments: whose crew a call is for
	if row:
		row.bind(player, _match)

## Lane kitfeel (K4): a press of the trigger ends the player's own gesture in that tick, also when the gun cannot fire.
## Presentation only: the shot itself was fired (or refused) before this, by Player or NetClient. The held state leads
## the edge by a tick (Godot 4.3), so both are read; a touch tap is the thumb's held state.
func _trigger_ends_gesture() -> void:
	var held := _player.touch.fire_held if _player.touch.active else Input.is_action_pressed(&"shoot")
	var pressed := (held and not _trigger_was) or (not _player.touch.active and Input.is_action_just_pressed(&"shoot"))
	_trigger_was = held
	if pressed and _player.has_mouse_focus():
		ToolClips.end(_player)

func _physics_process(_delta: float) -> void:
	if is_instance_valid(_player) and not _player.health_component.is_dead:
		_trigger_ends_gesture()
		Knife.tick_player(_player, _player_ray()[1]) # lane deadeye: the Corsair's knife key (scripts/roles/kit/knife.gd)
		if ToolHold.tick(Roles.state(_player), _player.has_mouse_focus()): # play-test 2 (b): a placement tool on the release
			use_player_tool()
		elif _player.has_kit() and _player.has_mouse_focus() and (Input.is_action_just_pressed(&"ability_bandage") or Input.is_action_just_pressed(&"ability_blazing")):
			use_player_kit(Input.is_action_just_pressed(&"ability_blazing")) # buttons 2 and 3 (Player and NetClient leave them to the kit)
		elif mark:
			_show_aim()
	else:
		ToolHold.clear() # a held placement ends with the life
		if mark and mark.mark != &"":
			mark.show_aim({}, null)
		if preview and preview.visible:
			preview.show_plan({}, null)
	if Sandbags.HOPPED: _hop_over_sandbags() # lane tools a2: nobody hops the 1.6 m wall
	SandbagRound.step(get_tree(), get_physics_process_delta_time()) # a bot pressed on the wall walks round it

## The player's button 1: the tool along the crosshair. A press that does nothing says why (offline and online: a
## net client asks the same planners, then the server runs the press from the command's TOOL bit).
func use_player_tool() -> bool:
	var state := Roles.state(_player)
	if state == null:
		return false
	if Flare.locks(_player): # lane deadeye: a foe's Blackout stands here (a net client reads its shown copy)
		explain(Flare.COUNTER)
		return false
	var ray := _player_ray()
	var result := ToolAim.check(state, ray[0], ray[1])
	if not result.ok:
		explain(result.reason)
		return false
	if not _player.net_driver.is_null():
		state.tool_cooldown = state.role.tool_cooldown # online: the server uses it; the cell shows the cooldown now
		_say_line(ToolClips.Slot.TOOL)
		return true
	var used := state.use_tool(ray[0], ray[1])
	if used:
		_say_line(ToolClips.Slot.TOOL)
	return used

## Lane kitfeel: the first uses of an ability say what it does, over its cell
func _say_line(slot: int) -> void:
	var state := Roles.state(_player)
	if state == null or state.role == null or line_label == null:
		return
	var id := AbilityCues.id_of(state.role.id, slot)
	var kit: KitAbility = state.role.gadget if slot == ToolClips.Slot.GADGET else state.role.moment
	var line := state.role.tool_line if slot == ToolClips.Slot.TOOL else (kit.line if kit else "")
	if line == "" or int(lines_seen.get(id, 0)) >= LINE_USES:
		return
	lines_seen[id] = int(lines_seen.get(id, 0)) + 1
	_save_line(id)
	why_left = 0.0
	why_cell = [tool_box, gadget_box, moment_box][slot]
	line_label.text = line
	line_left = LINE_SECONDS

## Feature kits: the player's button 2 (E, `moment` false: the gadget) or 3 (Q, `moment` true: the big moment). A press
## that does nothing says why over its own cell. Online the server runs it from the command's KIT bit.
func use_player_kit(moment: bool) -> bool:
	var state := Roles.state(_player)
	if state == null or state.role == null or state.role.gadget == null:
		return false
	var cell: Control = moment_box if moment else gadget_box
	if Flare.locks(_player): # lane deadeye: a foe's Blackout stands here
		explain(Flare.COUNTER, cell)
		return false
	if moment and CutlassRun.q_in_run(state): return true # lane cutlass: Q in the run ends it (online the KIT_3 bit does)
	if moment and not state.moment_ready():
		explain("Charging %d %%" % floori(state.moment_charge / state.role.moment.charge * 100.0), cell)
		return false
	if not moment and state.gadget_ready_in() > 0.0:
		explain("Cooling down %d s" % ceili(state.gadget_ready_in()), cell)
		return false
	if not _player.net_driver.is_null():
		if moment:
			state.moment_charge = 0.0
		else:
			state.gadget_cooldown = state.role.gadget.cooldown
		_say_line(ToolClips.Slot.MOMENT if moment else ToolClips.Slot.GADGET)
		return true
	var ray := _player_ray()
	var ok := state.use_moment(ray[0], ray[1]) if moment else state.use_gadget(ray[0], ray[1])
	if ok:
		_say_line(ToolClips.Slot.MOMENT if moment else ToolClips.Slot.GADGET)
	else:
		explain(KitAbilities.why_not(state, moment), cell)
	return ok

## Shows why a press did nothing, with the dull click, over the cell of the button pressed (the F cell by default)
func explain(reason: String, cell: Control = null) -> void:
	if reason.is_empty() or why_label == null:
		return
	why_cell = cell if cell else tool_box
	why_label.text = reason
	why_left = WHY_SECONDS
	line_left = 0.0
	denies += 1
	if deny:
		deny.play()

## lane calmhud (goal 5): the first time button 3's ring fills in this game, one tip over its cell says how to use it,
## on the reason's plate, without the deny click. Once a game session (a static), never again.
static var ready_tip_done: bool = false
const READY_TIP_SECONDS: float = 3.0
var ready_tips: int = 0
var _was_full: bool = true

## Lets a test (or a new player profile) see the tip again
func reset_ready_tip() -> void:
	ready_tip_done = false
	_was_full = true

## Also the edge Q's ground preview stands on (K8), at every fill
func _ready_tip(full: bool, key: String) -> void:
	if full and not _was_full and not ready_tip_done and why_label != null:
		ready_tip_done = true
		ready_tips += 1
		why_cell = moment_box
		why_label.text = "Ready: press %s" % key
		why_left = READY_TIP_SECONDS
		line_left = 0.0
	if not full:
		moment_ring_left = 0.0
	elif not _was_full:
		moment_ring_left = MOMENT_RING_SECONDS
		if banner:
			banner.ready_sound() # lane moments: one sound with the one pulse
	_was_full = full

func _player_ray() -> Array:
	return _player.camera_pivot.aim_ray(_player.global_position + Vector3(0.0, _player.aim_height, 0.0))

func _show_aim() -> void:
	var state := Roles.state(_player)
	var ray := _player_ray()
	aim = ToolAim.check(state, ray[0], ray[1]) if state else {}
	if ToolHold.applies(state) and not ToolHold.held:
		aim = {} # play-test 2 (b): the ghost wall and the pot's ring only while button 1 is held
	mark.team_colour = TeamPalette.color(_player.team)
	mark.show_aim(aim, get_viewport().get_camera_3d())
	if preview:
		preview.show_plan(KitPreview.plan(state, ray[0], ray[1], moment_ring_left > 0.0) if not _trigger_was else {}, get_viewport().get_camera_3d())

func _hop_over_sandbags() -> void:
	for node in get_tree().get_nodes_in_group(Sandbags.GROUP):
		var wall := node as Sandbags
		for other in get_tree().get_nodes_in_group("characters"):
			var unit := other as BaseCharacter
			if unit == null or unit is Player or unit.health_component.is_dead or not unit.is_on_wall():
				continue
			for i in unit.get_slide_collision_count():
				if unit.get_slide_collision(i).get_collider() == wall:
					unit.request_jump()
					break

# ---- the screen ----------------------------------------------------------------------------------------

func _add_hud(hud: HUD) -> void:
	banner = MomentBanner.install(hud) # lane moments: the banner of a Big Moment's call
	var bottom := hud.get_node_or_null("BottomCenter") as HBoxContainer
	if bottom:
		var cell := _make_cell("RoleTool")
		tool_box = cell[0]; tool_label = cell[1]; tool_bar = cell[2]
		bottom.add_child(tool_box)
		bottom.move_child(tool_box, 0) # button 1 stands first
		cell = _make_cell("RoleGadget")
		gadget_box = cell[0]; gadget_label = cell[1]; gadget_bar = cell[2]
		bottom.add_child(gadget_box)
		bottom.move_child(gadget_box, 1)
		cell = _make_cell("RoleMoment", true)
		moment_box = cell[0]; moment_label = cell[1]; moment_bar = cell[2]
		bottom.add_child(moment_box)
		bottom.move_child(moment_box, 2)
		for old_name in ["Bandage", "Blazing"]:
			var old := bottom.get_node_or_null(old_name) as Control
			if old:
				_old_cells.append(old)
		# the block grows by one cell (a kit role shows F E Q in place of Bandage and Blazing): keep it centred
		bottom.offset_left -= 64.0
		bottom.offset_right += 64.0
		_bottom = bottom
		_bottom_base = Vector2(bottom.offset_top, bottom.offset_bottom)
		for corner_name in ["BottomLeft", "BottomRight"]:
			var corner := hud.get_node_or_null(corner_name) as Control
			if corner:
				_corners.append(corner)
	row = RoleRow.new()
	row.name = "RoleRow"
	hud.add_child(row)
	add_child(CampRoleMenu.on(hud)) # conquest's role change in the own camp
	mark = ToolMark.new()
	hud.add_child(mark)
	preview = KitPreview.new()
	add_child(preview)
	why_plate = PanelContainer.new()
	why_plate.name = "RoleWhy"
	why_plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var plate := StyleBoxFlat.new()
	plate.bg_color = WHY_PLATE
	plate.set_corner_radius_all(6)
	plate.content_margin_left = 12.0
	plate.content_margin_right = 12.0
	plate.content_margin_top = 4.0
	plate.content_margin_bottom = 4.0
	why_plate.add_theme_stylebox_override("panel", plate)
	why_plate.visible = false
	why_label = Label.new()
	why_label.add_theme_font_size_override("font_size", WHY_FONT)
	why_label.add_theme_color_override("font_color", WHY_TEXT)
	why_label.add_theme_color_override("font_outline_color", Color.BLACK)
	why_label.add_theme_constant_override("outline_size", 4)
	why_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	why_label.visible = false
	why_plate.add_child(why_label)
	line_label = why_label.duplicate() as Label
	line_label.add_theme_color_override("font_color", MOMENT_LIT)
	why_plate.add_child(line_label)
	hud.add_child(why_plate)
	deny = AudioStreamPlayer.new()
	deny.name = "RoleDeny"
	deny.bus = &"UI"
	if ResourceLoader.exists(DENY_SOUND):
		deny.stream = load(DENY_SOUND)
	add_child(deny)

## One rule for every screen: when the cells grow wider than the gap between the HP and ammo panels (the font scales
## with the canvas height, so a 4:3 window's cells are wider), the block rises above those panels instead of over them
func _lift_cells() -> void:
	if _bottom == null:
		return
	var r := _bottom.get_global_rect()
	var top := INF
	for corner in _corners:
		var c := corner.get_global_rect()
		if corner.is_visible_in_tree() and r.position.x < c.end.x and r.end.x > c.position.x:
			top = minf(top, corner.offset_top)
	var shift := 0.0 if top == INF else maxf(0.0, _bottom_base.y - (top - LIFT_GAP))
	_bottom.offset_top = _bottom_base.x - shift
	_bottom.offset_bottom = _bottom_base.y - shift

## The plate over an outer cell never covers the HP or ammo panel: it rises above it (same 8 px). Its y
func _above_corners(plate: Rect2) -> float:
	for corner in _corners:
		var c := corner.get_global_rect()
		if corner.is_visible_in_tree() and plate.intersects(c):
			plate.position.y = c.position.y - LIFT_GAP - plate.size.y
	return plate.position.y

## Pixels between a lifted cell block and the HP/ammo panels under it
const LIFT_GAP: float = 8.0

## One HUD cell: [box, label, bar]
## The F/E/Q cell labels' font size (main's reviewed: 14 drew an 8-10 px cap; the bar is a 13 px cap at 720p)
const CELL_FONT: int = 20

## The cell font for a canvas this tall: CELL_FONT at 720 and below, scaled with the canvas height above it ("expand"
## makes a 4:3 window's canvas 960 tall, and the cells shrank to a 9.6 px cap on 1024x768; main's bar there is 11 px)
static func cell_font(canvas_height: float) -> int:
	return roundi(CELL_FONT * maxf(1.0, canvas_height / 720.0))

func _make_cell(cell_name: String, ring: bool = false) -> Array:
	# lane calmhud: the label is drawn ON its gauge (one element, not two): a bar CELL_BAR tall for F and E, the charge
	# ring round the Q cell; the VBox's negative separation lays the gauge over the label's rect, z_index keeps the
	# words on top. Child 0 stays the label (roles reads it so).
	var box := VBoxContainer.new()
	box.name = cell_name
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var h := CELL_RING if ring else CELL_BAR
	box.add_theme_constant_override(&"separation", -int(h))
	var label := Label.new()
	label.add_theme_font_size_override("font_size", CELL_FONT)
	label.add_theme_constant_override("outline_size", 4)
	label.add_theme_color_override("font_outline_color", Color(0.05, 0.06, 0.08, 0.9))
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.custom_minimum_size = Vector2(0.0, h)
	label.z_index = 1
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bar: ProgressBar = ChargeRing.new() if ring else ProgressBar.new()
	bar.custom_minimum_size = Vector2(CELL_WIDTH + (24.0 if ring else 0.0), h)
	bar.show_percentage = false
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(label)
	box.add_child(bar)
	# lane kitfeel: the verb on the same gauge, under the name; the icon (or the seconds left) is painted by the gauge
	var verb := Label.new()
	verb.name = "Verb"
	verb.add_theme_font_size_override("font_size", VERB_FONT)
	verb.add_theme_constant_override("outline_size", 4)
	verb.add_theme_color_override("font_outline_color", Color(0.05, 0.06, 0.08, 0.9))
	verb.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	verb.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	verb.z_index = 1
	verb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	verb.visible = false
	box.add_child(verb)
	var slot := verbs.size()
	verbs.append(verb)
	bar.draw.connect(func() -> void: _paint_icon(bar, slot))
	return [box, label, bar]

const CELL_VEIL := Color(0.05, 0.06, 0.08, 0.62)
const RING_VEIL := Color(0.05, 0.06, 0.08, 0.78)
var _veil := StyleBoxFlat.new()

## The least contrast of a two-line cell's words on its gauge, the veil and (Q) a white world behind it
func cell_contrast(slot: int) -> float:
	var fill := tool_bar.get_theme_stylebox(&"fill") as StyleBoxFlat
	var under := fill.bg_color if slot != 2 and fill else Color.WHITE
	var veil := RING_VEIL if slot == 2 else CELL_VEIL
	var back := _luminance(Color.WHITE.blend(under).blend(veil))
	var ink := minf(_luminance(MOMENT_LIT), _luminance(MOMENT_DIM)) if slot == 2 else 1.0
	return (ink + 0.05) / (back + 0.05)

## The icon's square on its gauge (the seconds left stand in it too)
func icon_rect(slot: int) -> Rect2:
	var bar: ProgressBar = [tool_bar, gadget_bar, moment_bar][slot]
	var h := bar.custom_minimum_size.y
	var px := h - ICON_PAD * 2.0 - (RING_INSET * 2.0 if slot == 2 else 0.0)
	return Rect2(ICON_LEFT, (h - px) * 0.5, px, px)

func _paint_icon(bar: ProgressBar, slot: int) -> void:
	if not verbs[slot].visible or icons[slot] == &"":
		return
	# main's LOOK: white words on the cream fill, or on sand inside the ring, did not read: a dark veil under them
	_veil.bg_color = CELL_VEIL if slot != 2 else RING_VEIL
	_veil.set_corner_radius_all(0 if slot != 2 else int(bar.size.y * 0.5))
	bar.draw_style_box(_veil, Rect2(Vector2.ZERO, bar.size))
	AbilityIcons.paint(bar, icons[slot], icon_rect(slot), cooling[slot], slot != 2 or bar.value >= bar.max_value, verbs[slot].get_theme_font(&"font"))

## Fits a cell to its two lines (the death screen and a touch screen keep the one-line cell: no icon, no verb)
func _fit_cell(slot: int, box: VBoxContainer, label: Label, bar: ProgressBar, two_lines: bool) -> void:
	var verb := verbs[slot]
	verb.visible = two_lines
	var h := CELL_RING if slot == 2 else CELL_BAR
	if two_lines:
		h = ceilf(label.get_minimum_size().y + verb.get_minimum_size().y) + 4.0
	if is_equal_approx(bar.custom_minimum_size.y, h) and label.has_theme_stylebox_override(&"normal") == two_lines:
		return
	box.add_theme_constant_override(&"separation", -int(h))
	for part: Control in [label, bar, verb]:
		part.custom_minimum_size.y = h
	label.vertical_alignment = VERTICAL_ALIGNMENT_TOP if two_lines else VERTICAL_ALIGNMENT_CENTER
	for part: Label in [label, verb]:
		# a centred Label ignores its left margin (Godot 4.3), so the words stand left-aligned beside the icon
		part.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if two_lines else HORIZONTAL_ALIGNMENT_CENTER
		if two_lines: # the words stand right of the icon
			var margin := StyleBoxEmpty.new()
			margin.content_margin_left = icon_rect(slot).end.x + 4.0
			margin.content_margin_right = 12.0 if slot == 2 else 6.0 # the ring's round end
			if slot == 2: # inside the ring's line
				margin.set_content_margin(SIDE_TOP if part == label else SIDE_BOTTOM, RING_INSET)
			part.add_theme_stylebox_override(&"normal", margin)
		else:
			part.remove_theme_stylebox_override(&"normal")

const ICON_LEFT: float = 8.0
const ICON_PAD: float = 8.0
const RING_INSET: float = 3.0
## Between two cells: with icons the wider cells stand closer, so a full Q's name never lifts the block (16:9)
const CELL_GAP: int = 28
const CELL_GAP_TWO_LINES: int = 8

## The F/E bar's height and the Q ring's, with the cell's words drawn on them (lane calmhud)
const CELL_BAR: float = 30.0
const CELL_RING: float = 36.0
const CELL_WIDTH: float = 150.0

## The reason's contrast: its text against its plate laid over white (the plate's worst case)
static func why_contrast() -> float:
	var a := WHY_PLATE.a
	var plate := Color(WHY_PLATE.r * a + 1.0 - a, WHY_PLATE.g * a + 1.0 - a, WHY_PLATE.b * a + 1.0 - a)
	return (_luminance(WHY_TEXT) + 0.05) / (_luminance(plate) + 0.05)

static func _luminance(c: Color) -> float:
	var lin := func(v: float) -> float: return v / 12.92 if v <= 0.04045 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * lin.call(c.r) + 0.7152 * lin.call(c.g) + 0.0722 * lin.call(c.b)

## The commander's radio cards up now (the reason never sits under one)
func _cards_up() -> Array[Rect2]:
	var out: Array[Rect2] = []
	for card in get_tree().root.find_children("*", "RadioCard", true, false):
		if (card as Control).is_visible_in_tree():
			out.append((card as Control).get_global_rect())
	return out

func _process(delta: float) -> void:
	moment_ring_left = maxf(0.0, moment_ring_left - delta)
	KnifeHint.tick(self, _player if is_instance_valid(_player) else null) # lane deadeye (D-16; a freed player is no typed argument): the Corsair's first 3 lives name the knife key (scripts/roles/knife_hint.gd)
	if why_plate:
		why_left = maxf(0.0, why_left - delta)
		line_left = maxf(0.0, line_left - delta)
		if not is_instance_valid(_player) or _player.health_component.is_dead:
			line_left = 0.0 # nothing of it on the death screen
		why_label.visible = why_left > 0.0
		line_label.visible = line_left > 0.0 and not why_label.visible
		why_plate.visible = why_label.visible or line_label.visible
		var cell: Control = why_cell if why_cell and why_cell.is_visible_in_tree() else tool_box
		if why_plate.visible and cell:
			why_plate.reset_size()
			var at := cell.global_position + Vector2((cell.size.x - why_plate.size.x) * 0.5, -why_plate.size.y - 8.0)
			at.y = _above_corners(Rect2(at, why_plate.size))
			for card in _cards_up(): # above the commander's card, never under it
				if Rect2(at, why_plate.size).intersects(card):
					at.y = card.position.y - why_plate.size.y - 8.0
			why_plate.global_position = at
	if tool_box == null:
		return
	var font := cell_font(get_viewport().get_visible_rect().size.y)
	if tool_label.get_theme_font_size(&"font_size") != font:
		for label: Label in [tool_label, gadget_label, moment_label]:
			label.add_theme_font_size_override("font_size", font)
		for verb in verbs:
			verb.add_theme_font_size_override("font_size", roundi(VERB_FONT * font / float(CELL_FONT)))
	_lift_cells()
	var state := Roles.state(_player) if is_instance_valid(_player) else null
	tool_box.visible = state != null and state.role != null
	var kit := tool_box.visible and state.role.gadget != null and state.role.moment != null
	gadget_box.visible = kit
	moment_box.visible = kit
	for old in _old_cells:
		old.visible = not kit
	if _touch:
		_touch.set_labels({&"tool": state.role.tool_icon(), &"bandage": state.role.gadget.icon_text, &"blazing": state.role.moment.icon_text} if kit else {})
	if not tool_box.visible:
		return
	var on_touch: bool = _player.touch != null and _player.touch.active
	tool_label.text = "[%s] %s" % [_key(&"tool", ACTION, on_touch), state.role.tool_name]
	tool_bar.max_value = state.role.tool_cooldown
	tool_bar.value = state.role.tool_cooldown - state.ready_in()
	var two_lines := not _player.health_component.is_dead and not on_touch # touch keeps its one-line cells (mobile is paused)
	var gap := CELL_GAP_TWO_LINES if two_lines else CELL_GAP
	if _bottom.get_theme_constant(&"separation") != gap:
		_bottom.add_theme_constant_override(&"separation", gap)
	_fill_cell(0, state, state.ready_in(), two_lines)
	if not kit:
		return
	_fill_cell(1, state, state.gadget_ready_in(), two_lines)
	_fill_cell(2, state, 0.0, two_lines)
	gadget_label.text = "[%s] %s" % [_key(&"bandage", &"ability_bandage", on_touch), state.role.gadget.display_name]
	gadget_bar.max_value = state.role.gadget.cooldown
	gadget_bar.value = state.role.gadget.cooldown - state.gadget_ready_in()
	# the big moment: a charge bar until full, then its name lit (GAME_DESIGN 5: "shown only when ready")
	var full := state.moment_ready()
	_ready_tip(full, _key(&"blazing", &"ability_blazing", on_touch))
	moment_label.text = "[%s] %s" % [_key(&"blazing", &"ability_blazing", on_touch), state.role.moment.display_name if full else "%d %%" % floori(state.moment_charge / state.role.moment.charge * 100.0)]
	moment_label.modulate = MOMENT_LIT if full else MOMENT_DIM
	moment_bar.max_value = state.role.moment.charge
	moment_bar.value = state.moment_charge

## A cell's verb, icon and seconds left
func _fill_cell(slot: int, state: RoleState, left: float, two_lines: bool) -> void:
	var kit: KitAbility = [null, state.role.gadget, state.role.moment][slot]
	verbs[slot].text = kit.verb if kit else state.role.tool_verb
	var icon := AbilityCues.id_of(state.role.id, slot)
	var bar: ProgressBar = [tool_bar, gadget_bar, moment_bar][slot]
	if ceili(cooling[slot]) != ceili(left) or icons[slot] != icon:
		bar.queue_redraw()
	icons[slot] = icon
	cooling[slot] = left
	_fit_cell(slot, [tool_box, gadget_box, moment_box][slot], [tool_label, gadget_label, moment_label][slot], bar, two_lines)

## The key (or the touch button) a cell names
func _key(button: StringName, action: StringName, on_touch: bool) -> String:
	if on_touch:
		return _touch.label_of(button) if _touch else TouchControls.LABELS[button]
	return AccessInput.label_of(AccessInput.binding_of(action))
