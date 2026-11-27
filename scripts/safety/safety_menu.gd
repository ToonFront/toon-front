class_name SafetyMenu
extends CanvasLayer
# Report and mute, on the player's screen (GAME_DESIGN 13.1). Three ways in:
#   - the scoreboard: while Tab shows it, a right-click opens the list of the other human players;
#   - the killcam: when a human killed you, "Report <name>" and "Mute" sit under its bar (the killcam lets those
#     clicks through: Killcam.keep_input);
#   - the pause menu: "Report or mute a player" (the way in on a touch screen, which has no scoreboard).
# The list shows each human player (never a bot, never yourself) with Report and Mute. Report asks for a reason from a
# fixed list (Moderation.REPORT_REASONS) and nothing else; online it goes to the match server, which answers; offline it
# is a note, nothing is sent. Mute hides the name on this screen at once (scoreboard, kill feed, killcam) and, when
# quick chat exists, the player's messages (Moderation.allows_message). Installed per match scene by Main.

const SCOREBOARD_HINT := "Right-click: report or mute a player"
const NOBODY_NOTE := "Nobody else is playing in this match: everyone else is a bot."
const MENU_ENTRY := "Report or mute a player"

var gm: GameManager = null
var hud: HUD = null
var killcam: Killcam = null

var hint := Label.new()
var killcam_bar := HBoxContainer.new()
var killcam_report := Button.new()
var killcam_mute := Button.new()
var panel := PanelContainer.new()
var title := Label.new()
var note := Label.new()
var rows := VBoxContainer.new()
var close_button := Button.new()

var _killer: BaseCharacter = null # the human whose kill the killcam replays
var _target: BaseCharacter = null # the player the reason list is for
var _freed_cursor: bool = false # this menu let the cursor go and takes it back when it closes

static func install(main: Node) -> SafetyMenu:
	var gm := main.get_node("GameManager") as GameManager
	if gm.net_role == GameManager.NetRole.SERVER:
		return null # nobody looks at a server's screen
	var menu := SafetyMenu.new()
	menu.name = "SafetyMenu"
	menu.gm = gm
	menu.hud = main.get_node_or_null("HUD") as HUD
	main.add_child(menu)
	menu.killcam = main.get_node_or_null("Killcam") as Killcam
	if menu.killcam:
		menu.killcam.keep_input = menu.keeps
		menu.killcam.started.connect(menu._on_killcam_started)
		menu.killcam.ended.connect(func(_skipped: bool) -> void: menu._show_killcam_bar(false))
	menu.gm.unit_killed.connect(menu._on_unit_killed)
	menu._add_pause_entry(main)
	return menu

func _ready() -> void:
	layer = 60 # over the killcam (40) and the pause menu (10)
	process_mode = Node.PROCESS_MODE_ALWAYS # it works over the paused pause menu and game-over screen
	hint.text = SCOREBOARD_HINT
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	hint.offset_left = -250.0
	hint.offset_right = 250.0
	hint.offset_top = Scoreboard.PANEL_SIZE.y * 0.5 + 8.0
	hint.offset_bottom = hint.offset_top + 24.0
	hint.modulate = Color(1, 1, 1, 0.75)
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint.visible = false
	add_child(hint)
	killcam_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE)
	killcam_bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	killcam_bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	killcam_bar.offset_bottom = -36.0
	killcam_bar.add_theme_constant_override("separation", 12)
	killcam_bar.visible = false
	killcam_bar.add_child(killcam_report)
	killcam_bar.add_child(killcam_mute)
	killcam_report.pressed.connect(func() -> void: open_reasons(_killer))
	killcam_mute.pressed.connect(func() -> void:
		toggle_mute(_killer)
		_show_killcam_bar(true))
	add_child(killcam_bar)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	title.add_theme_font_size_override("font_size", 22)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.custom_minimum_size = Vector2(440.0, 0.0)
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rows.add_theme_constant_override("separation", 6)
	close_button.text = "Close"
	close_button.pressed.connect(close)
	for node: Control in [title, rows, note, close_button]:
		box.add_child(node)
	panel.add_child(box)
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.visible = false
	add_child(panel)
	Moderation.ack_listener = _on_ack

func _exit_tree() -> void:
	if Moderation.ack_listener.is_valid() and Moderation.ack_listener.get_object() == self:
		Moderation.ack_listener = Callable()

func _process(_delta: float) -> void:
	var board := hud != null and is_instance_valid(hud) and hud.visible and hud.scoreboard.visible
	hint.visible = board and not panel.visible
	var own := client()
	if own and own.player and is_instance_valid(own.player) and own.player.has_meta(&"roster"):
		PlayerNames.own_name = str(own.player.get_meta(&"roster").get("name", PlayerNames.own_name))

func _input(event: InputEvent) -> void:
	if panel.visible or hud == null or not is_instance_valid(hud) or not hud.scoreboard.visible:
		return
	if event.is_action_pressed("aim"):
		get_viewport().set_input_as_handled()
		open_list()

# ---- what the menu shows -------------------------------------------------------------------------

## The other human players of this match, by name
func players() -> Array:
	var out: Array = []
	for unit: BaseCharacter in gm.scores.keys():
		if not is_instance_valid(unit) or unit.is_player_controlled():
			continue
		var row = unit.get_meta(&"roster", {})
		if row is Dictionary and row.get("human", false):
			out.append(unit)
	out.sort_custom(func(a: BaseCharacter, b: BaseCharacter) -> bool: return Moderation.true_name(a) < Moderation.true_name(b))
	return out

## The list: each other human with Report and Mute; offline, the note
func open_list(message: String = "") -> void:
	_clear_rows()
	_target = null
	title.text = "Players"
	var humans := players()
	for unit: BaseCharacter in humans:
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 10)
		var label := Label.new()
		label.text = unit.character_name
		label.custom_minimum_size = Vector2(220.0, 0.0)
		var report_button := Button.new()
		report_button.text = "Report"
		report_button.pressed.connect(open_reasons.bind(unit))
		var mute_button := Button.new()
		mute_button.text = "Unmute" if Moderation.is_muted(Moderation.true_name(unit)) else "Mute"
		mute_button.pressed.connect(func() -> void:
			toggle_mute(unit)
			open_list())
		for node: Control in [label, report_button, mute_button]:
			line.add_child(node)
		rows.add_child(line)
	note.text = message if message != "" else (Moderation.OFFLINE_NOTE if client() == null else (NOBODY_NOTE if humans.is_empty() else ""))
	note.visible = note.text != ""
	_open()

## The reasons for one player
func open_reasons(unit: BaseCharacter) -> void:
	if unit == null or not is_instance_valid(unit):
		return
	_clear_rows()
	_target = unit
	title.text = "Report %s for:" % unit.character_name
	for reason: Array in Moderation.REPORT_REASONS:
		var button := Button.new()
		button.text = reason[1]
		button.pressed.connect(report.bind(unit, int(reason[0])))
		rows.add_child(button)
	var back := Button.new()
	back.text = "Back"
	back.pressed.connect(open_list)
	rows.add_child(back)
	note.text = "Pick one. Reports go to the people who run the game; nothing else is sent."
	note.visible = true
	_open()

## Sends a report; offline it only says why nothing is sent. True when it went to the server.
func report(unit: BaseCharacter, reason: int) -> bool:
	var net := client()
	var seat: int = int(unit.get_meta(&"roster", {}).get("id", -1)) if is_instance_valid(unit) else -1
	if net == null:
		open_list(Moderation.OFFLINE_NOTE)
		return false
	if seat < 0 or not Moderation.send_report(net, seat, reason):
		open_list(Moderation.ACK_TEXTS[NetProtocol.ACK_INVALID])
		return false
	open_list("Sending your report...")
	return true

func toggle_mute(unit: BaseCharacter) -> void:
	if unit == null or not is_instance_valid(unit):
		return
	var real := Moderation.true_name(unit)
	if Moderation.is_muted(real):
		Moderation.unmute(real)
	else:
		Moderation.mute(real)
	apply_names()

## Every unit with a roster name shows it, or MUTED_NAME when muted; the kill feed's rows too
func apply_names() -> void:
	var renames := {}
	for unit: BaseCharacter in gm.scores.keys():
		if is_instance_valid(unit) and unit.has_meta(&"roster"):
			var real := Moderation.true_name(unit)
			unit.character_name = real if unit.is_player_controlled() else Moderation.shown_name(real)
			renames[real] = unit.character_name
	if hud and is_instance_valid(hud):
		for entry: Dictionary in hud.kill_feed.entries:
			for key in ["killer", "victim"]:
				if renames.has(entry[key]):
					entry[key] = renames[entry[key]]
		hud.kill_feed.queue_redraw()

func close() -> void:
	panel.visible = false
	_target = null
	if not killcam_bar.visible:
		_take_cursor_back()

## True for a click or a tap on this menu (the killcam must not take it as "skip")
func keeps(event: InputEvent) -> bool:
	if not (event is InputEventMouseButton or event is InputEventScreenTouch):
		return false
	var at: Vector2 = event.position
	return (panel.visible and panel.get_global_rect().has_point(at)) or (killcam_bar.visible and killcam_bar.get_global_rect().has_point(at))

## The client of an online match, or null offline
func client() -> NetClient:
	return get_tree().root.get_node_or_null("NetClient") as NetClient if is_inside_tree() else null

# ---- inner workings ---------------------------------------------------------------------------------

func _open() -> void:
	panel.visible = true
	_free_cursor()

func _clear_rows() -> void:
	for child in rows.get_children():
		rows.remove_child(child)
		child.queue_free()

func _on_ack(_target_seat: int, status: int) -> void:
	if panel.visible:
		open_list(Moderation.ACK_TEXTS.get(status, ""))

func _on_unit_killed(victim: BaseCharacter, killer: BaseCharacter, _headshot: bool) -> void:
	if victim and is_instance_valid(victim) and victim.is_player_controlled():
		var row = killer.get_meta(&"roster", {}) if killer and is_instance_valid(killer) else {}
		_killer = killer if row is Dictionary and row.get("human", false) and not killer.is_player_controlled() else null

func _on_killcam_started() -> void:
	_show_killcam_bar(_killer != null and is_instance_valid(_killer))

func _show_killcam_bar(on: bool) -> void:
	killcam_bar.visible = on and killcam != null and killcam.active
	if killcam_bar.visible:
		killcam_report.text = "Report %s" % _killer.character_name
		killcam_mute.text = "Unmute" if Moderation.is_muted(Moderation.true_name(_killer)) else "Mute"
		_free_cursor()
	elif not panel.visible:
		_take_cursor_back()

func _free_cursor() -> void:
	if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		_freed_cursor = true
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

func _take_cursor_back() -> void:
	if _freed_cursor and not get_tree().paused:
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	_freed_cursor = false

# The pause menu's way in, above Restart (a touch screen has no scoreboard)
func _add_pause_entry(main: Node) -> void:
	var menu := main.get_node_or_null("PauseMenu") as PauseMenu
	var list := main.get_node_or_null("PauseMenu/Root/Panel/Rows") as Container
	if menu == null or list == null:
		return
	var button := Button.new()
	button.name = "SafetyButton"
	button.text = MENU_ENTRY
	button.process_mode = Node.PROCESS_MODE_ALWAYS
	button.pressed.connect(func() -> void: open_list())
	list.add_child(button)
	if menu.restart_button:
		list.move_child(button, menu.restart_button.get_index())
