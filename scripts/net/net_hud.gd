class_name NetHud
extends Control
# What an online match adds to the HUD: the round trip to the server and this machine's frame rate in the
# top-left corner, and a panel when the connection is gone (try again, or play on offline against bots). NetClient
# makes it and tells it things.

const GOOD_MS: float = 80.0
const FAIR_MS: float = 150.0

var ping_label := Label.new()
var lost_panel := PanelContainer.new()
var lost_label := Label.new()
var retry_button := Button.new()
var offline_button := Button.new()

var _client: NetClient = null

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	ping_label.position = Vector2(14.0, 8.0)
	ping_label.add_theme_font_size_override("font_size", 15)
	ping_label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.8))
	ping_label.add_theme_constant_override("outline_size", 4)
	ping_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(ping_label)
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 12)
	lost_label.text = "Connection lost"
	lost_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lost_label.add_theme_font_size_override("font_size", 26)
	retry_button.text = "Try again"
	offline_button.text = "Play offline"
	for node: Control in [lost_label, retry_button, offline_button]:
		rows.add_child(node)
	lost_panel.add_child(rows)
	lost_panel.set_anchors_preset(Control.PRESET_CENTER)
	lost_panel.custom_minimum_size = Vector2(320.0, 0.0)
	lost_panel.position = Vector2(-160.0, -90.0)
	lost_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	lost_panel.visible = false
	add_child(lost_panel)
	retry_button.pressed.connect(func() -> void: NetBoot.go_online(get_tree()))
	offline_button.pressed.connect(func() -> void: NetBoot.go_offline(get_tree()))

func bind(client: NetClient) -> void:
	_client = client

func show_lost(text: String = "Connection lost") -> void:
	lost_label.text = text
	lost_panel.visible = true
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

func hide_lost() -> void:
	lost_panel.visible = false

## The ping line: "Ping 48 ms", green under GOOD_MS, amber under FAIR_MS, red above
static func ping_text(rtt_ms: float) -> String:
	return "Ping --" if rtt_ms < 0.0 else "Ping %d ms" % roundi(rtt_ms)

## After the ping: this machine's frames a second. A client reads the server's answers once a frame, so a slow
## frame rate shows as ping too (10 fps adds up to 200 ms): the two side by side tell the laptop from the line.
static func fps_text(fps: float) -> String:
	return "   %d fps" % roundi(fps)

static func ping_colour(rtt_ms: float) -> Color:
	if rtt_ms < 0.0:
		return Color(0.8, 0.8, 0.8)
	if rtt_ms < GOOD_MS:
		return Color(0.55, 1.0, 0.55)
	return Color(1.0, 0.82, 0.35) if rtt_ms < FAIR_MS else Color(1.0, 0.45, 0.4)

func _process(_delta: float) -> void:
	if _client == null or not is_instance_valid(_client):
		return
	ping_label.text = ping_text(_client.rtt_ms) + _client.line_note() + fps_text(Engine.get_frames_per_second())
	ping_label.modulate = ping_colour(_client.rtt_ms)
