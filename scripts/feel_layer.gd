class_name FeelLayer
extends Node
# What the feel pass adds to a match, wired from ONE line in Main: the corner minimap, the district ambience, the
# statistics question and the match's statistics (TelemetryService, the autoload Telemetry), and two switches in the
# pause menu (Minimap; Send anonymous statistics, shown only where statistics are configured). Everything here
# listens to what the match and the menu already announce; nothing in the match calls back.

## The HUD blocks the minimap must not cover (the top banner and the kill feed; the bottom blocks for safety)
const HUD_BLOCKS: Array[String] = ["TopBanner", "KillFeed", "BottomLeft", "BottomRight", "BottomCenter"]

var minimap: Minimap = null
var ambience: DistrictAmbience = null
var consent: ConsentPanel = null
var statistics_switch: CheckButton = null

var _hud: HUD = null
var _touch: TouchControls = null
var _settings_seen: Dictionary = {} # what the settings were when the pause menu opened
var _telemetry: TelemetryService = null

static func install(main: Main) -> FeelLayer:
	FeelSettings.load_from_disk()
	TouchAutoFire.load_from_disk()
	var layer := FeelLayer.new()
	layer.name = "FeelLayer"
	layer._hud = main.hud
	layer._touch = main.touch_controls
	layer._telemetry = main.get_node_or_null("/root/Telemetry") as TelemetryService
	main.add_child(layer)
	layer.minimap = Minimap.create(main.game_manager, layer.avoid_rects)
	main.hud.add_child(layer.minimap)
	if layer._touch:
		# the thumbs' buttons appear at the first touch: the minimap moves clear of them
		layer._touch.visibility_changed.connect(layer.minimap.relayout)
	layer.ambience = DistrictAmbience.new()
	layer.ambience.name = "DistrictAmbience"
	layer.add_child(layer.ambience)
	if layer._telemetry:
		layer._telemetry.bind_match(main.game_manager)
		if layer._telemetry.should_ask():
			layer.consent = ConsentPanel.new()
			layer.consent.name = "ConsentPanel"
			layer.consent.answered.connect(layer._on_statistics_answered)
			layer.add_child(layer.consent)
	layer._add_pause_switches(main.pause_menu)
	return layer

## What the minimap must stay clear of, in canvas units: the HUD's blocks and, while the touch layer is in use,
## every one of its buttons
func avoid_rects() -> Array:
	return blocked_rects(_hud, _touch)

static func blocked_rects(hud: HUD, touch: TouchControls) -> Array:
	var out: Array = []
	if hud:
		for block in HUD_BLOCKS:
			var control := hud.get_node_or_null(block) as Control
			if control and control.visible:
				out.append(control.get_global_rect())
	if touch and touch.active:
		for key: StringName in touch.controls:
			var centre: Vector2 = touch.controls[key]["centre"]
			var radius: float = touch.controls[key]["radius"]
			out.append(Rect2(centre - Vector2(radius, radius), Vector2(radius, radius) * 2.0))
	return out

## The settings as names the statistics may carry (TelemetryService.SETTING_NAMES), with their values
static func settings_now() -> Dictionary:
	return {"sensitivity": GameSettings.sensitivity_scale, "volume": GameSettings.master_volume, "difficulty": GameSettings.difficulty,
		"minimap": FeelSettings.minimap_enabled, "statistics": FeelSettings.statistics_consent}

# Switch rows in the pause menu, before its Restart button: the menu's own scene stays as it is
func _add_pause_switches(menu: PauseMenu) -> void:
	if menu == null:
		return
	var rows := menu.get_node_or_null("Root/Panel/Rows") as VBoxContainer
	var restart := menu.get_node_or_null("Root/Panel/Rows/RestartButton") as Control
	if rows == null or restart == null:
		return
	var minimap_switch := _switch_row(rows, restart, "MinimapSwitch", "Minimap", FeelSettings.minimap_enabled)
	minimap_switch.toggled.connect(_on_minimap_switched)
	if DisplayServer.is_touchscreen_available(): # GAME_DESIGN 7.5: auto-fire, a touch setting (scripts/touch_auto_fire.gd)
		_switch_row(rows, restart, "AutoFireSwitch", "Auto-fire (touch)", TouchAutoFire.enabled).toggled.connect(TouchAutoFire.set_enabled)
	if _telemetry and _telemetry.configured():
		statistics_switch = _switch_row(rows, restart, "StatisticsSwitch", "Send anonymous statistics", FeelSettings.statistics_consent == FeelSettings.CONSENT_YES)
		statistics_switch.toggled.connect(_on_statistics_answered)
	# settings_changed: what differs between the menu's opening and its closing, by name only
	menu.root_control.visibility_changed.connect(_on_pause_menu_shown.bind(menu))

func _switch_row(rows: VBoxContainer, before: Control, node_name: String, label: String, on: bool) -> CheckButton:
	var row := CheckButton.new()
	row.name = node_name
	row.text = label
	row.button_pressed = on
	rows.add_child(row)
	rows.move_child(row, before.get_index())
	return row

func _on_minimap_switched(on: bool) -> void:
	FeelSettings.set_minimap(on)
	minimap.visible = on

# From the question panel or the pause menu's switch: whichever answers, the other follows
func _on_statistics_answered(allowed: bool) -> void:
	if _telemetry:
		_telemetry.answer(allowed)
	if statistics_switch:
		statistics_switch.set_pressed_no_signal(allowed)
	if consent and is_instance_valid(consent) and not consent.is_queued_for_deletion():
		consent.queue_free()

func _on_pause_menu_shown(menu: PauseMenu) -> void:
	if menu.root_control.visible:
		_settings_seen = settings_now()
		return
	var now := settings_now()
	var changed: Array[String] = []
	for setting: String in now:
		if _settings_seen.has(setting) and _settings_seen[setting] != now[setting]:
			changed.append(setting)
	if not changed.is_empty() and _telemetry:
		_telemetry.track("settings_changed", {"changed": changed})
