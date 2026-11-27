class_name AccessLayer
extends Node
# What the access pass adds to a match, wired from ONE line in Main (after FeelLayer): it loads AccessSettings and
# applies them (key bindings, bus volumes, the units' team colours), keeps the toggle latch for held actions
# (AccessInput), puts the sound cues on the HUD (SoundCues), and adds an "Accessibility" button to the pause menu
# that opens the settings panel (AccessPanel). The enemy cue rides on each unit (EnemyCue, from CharacterVisual).
# It also gives the pause menu its second key (AccessInput.PAUSE_ALT) and, in a browser, opens the pause menu when
# the pointer lock is lost: there Esc ends the lock and never reaches the game.
# Everything here listens; nothing in the match calls back.

## Losing the pointer lock while playing opens the pause menu (the browser's Esc). On by default on the web only.
static var pause_on_lock_loss: bool = OS.has_feature("web")

var panel: AccessPanel = null
var sound_cues: SoundCues = null
var input: AccessInput = null

var _menu: PauseMenu = null
var _match: GameManager = null
var _last_mouse_mode: int = Input.MOUSE_MODE_VISIBLE
## Where the cursor's state is read (the checks put a stand-in here: a headless engine has no pointer to lock)
var mouse_mode: Callable = Input.get_mouse_mode

static func install(main: Main) -> AccessLayer:
	AccessSettings.load_from_disk()
	AccessInput.release_all()
	var layer := AccessLayer.new()
	layer.name = "AccessLayer"
	layer.process_mode = Node.PROCESS_MODE_ALWAYS # the second pause key also closes the menu, under a paused tree
	layer._match = main.game_manager
	main.add_child(layer)
	layer.input = AccessInput.new()
	layer.input.name = "AccessInput"
	layer.input.process_mode = Node.PROCESS_MODE_PAUSABLE # a click in a menu never flips a toggle
	layer.add_child(layer.input)
	layer.sound_cues = SoundCues.new()
	layer.sound_cues.name = "SoundCues"
	main.hud.add_child(layer.sound_cues)
	main.game_manager.unit_spawned.connect(layer.sound_cues.listen)
	layer.panel = AccessPanel.new()
	layer.panel.name = "AccessPanel"
	layer.add_child(layer.panel)
	layer.panel.preset_changed.connect(repaint_units.bind(main.get_tree()))
	layer.panel.closed.connect(layer._on_panel_closed)
	layer._menu = main.pause_menu
	layer._add_pause_button(main.pause_menu)
	# a toggled aim does not outlive the life it was switched on in
	main.game_manager.player_spawned.connect(func(player: Player) -> void:
		player.respawned.connect(AccessInput.release_all)
		player.health_component.died.connect(func(_killer: Node) -> void: AccessInput.release_all()))
	repaint_units(main.get_tree())
	return layer

## Every unit in its team's colour on this screen again (after the colour preset changed)
static func repaint_units(tree: SceneTree) -> void:
	for node in tree.get_nodes_in_group("characters"):
		var visual := (node as Node).get_node_or_null("CharacterModel") as CharacterVisual
		if visual:
			visual.repaint()

# The "Accessibility" row in the pause menu, before its Restart button: the menu's own scene stays as it is
func _add_pause_button(menu: PauseMenu) -> void:
	if menu == null:
		return
	var rows := menu.get_node_or_null("Root/Panel/Rows") as VBoxContainer
	var restart := menu.get_node_or_null("Root/Panel/Rows/RestartButton") as Control
	if rows == null or restart == null:
		return
	var button := Button.new()
	button.name = "AccessButton"
	button.text = "Accessibility"
	button.custom_minimum_size = Vector2(0.0, 40.0)
	button.pressed.connect(open_panel)
	rows.add_child(button)
	rows.move_child(button, restart.get_index())
	menu.root_control.visibility_changed.connect(_show_bindings_hint)

## Opens the settings panel over the pause menu
func open_panel() -> void:
	panel.open()

# The second pause key: the pause menu's own key handling knows only "pause"
func _unhandled_input(event: InputEvent) -> void:
	if _menu == null or event.is_echo() or not InputMap.has_action(AccessInput.PAUSE_ALT) or not event.is_action_pressed(AccessInput.PAUSE_ALT):
		return
	get_viewport().set_input_as_handled()
	_menu.toggle()

func _process(_delta: float) -> void:
	var now: int = mouse_mode.call()
	if pause_on_lock_loss and _last_mouse_mode == Input.MOUSE_MODE_CAPTURED and now != Input.MOUSE_MODE_CAPTURED and _lock_loss_pauses():
		_menu.open()
	_last_mouse_mode = now

# The lock was lost while playing, and no screen let the cursor go on purpose (a pause, the end of the match, a
# panel with buttons such as "Connection lost")
func _lock_loss_pauses() -> bool:
	if _menu == null or _menu.is_open or get_tree().paused or (_match and _match.is_game_over):
		return false
	for node in get_tree().root.find_children("*", "BaseButton", true, false):
		var button := node as BaseButton
		if button.is_visible_in_tree() and not _menu.is_ancestor_of(button) and not panel.is_ancestor_of(button):
			return false
	return true

func _on_panel_closed() -> void:
	var button := _menu.get_node_or_null("Root/Panel/Rows/AccessButton") as Control if _menu else null
	if button and _menu.is_open:
		button.grab_focus()

# The pause menu's key hint names the keys as they are bound now
func _show_bindings_hint() -> void:
	var hint := _menu.get_node_or_null("Root/Panel/Rows/Hint") as Label
	if hint == null or not _menu.root_control.visible:
		return
	if not hint.has_meta("own_text"):
		hint.set_meta("own_text", hint.text)
	if AccessSettings.bindings.is_empty():
		hint.text = hint.get_meta("own_text") # the game's own keys: the scene's own line
		return
	var k := func(action: StringName) -> String: return AccessInput.label_of(AccessInput.binding_of(action))
	hint.text = "%s %s %s %s move   Mouse aim   %s fire   %s sights   %s jump\n%s reload   %s / %s weapons   %s bandage   %s blazing barrel   %s scores" % [
		k.call(&"move_forward"), k.call(&"move_left"), k.call(&"move_backward"), k.call(&"move_right"), k.call(&"shoot"), k.call(&"aim"),
		k.call(&"jump"), k.call(&"reload"), k.call(&"weapon_1"), k.call(&"weapon_2"), k.call(&"ability_bandage"), k.call(&"ability_blazing"),
		k.call(&"scoreboard")]
