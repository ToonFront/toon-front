class_name FrontCredits
extends PanelContainer
# The credits screen (GAME_DESIGN 11, the footer; D13): who made the game and how, the tools and what came from
# others, the Godot Engine licence, and links to the about page and the legal pages (feature safety writes those:
# tools/web/legal/). The same facts as tools/web/about.html, which a browser shows without the game.

const MADE_BY: String = "Toon Front is made by AI-AG, a Danish company."
const BUILT_BY: String = "AI agents built this game: the design, the code, the tests, the maps and the 3D models were made by AI agents, in a pipeline AI-AG directs and checks."
const MADE_WITH: Array[String] = [
	"Engine: Godot Engine 4.3 (MIT licence, below)",
	"Characters and props: concept images from Google Gemini, 3D meshes from TRELLIS, cleaned and rigged by script in Blender; animation clips from Mixamo",
	"Buildings, cover, weapons and most sounds: made by our own scripts",
	"A weapon model and a texture: Kenney Starter Kit (CC0)",
]
const LINKS: Array = [["About this game", "about.html"], ["Privacy", "legal/privacy.html"], ["Terms", "legal/terms.html"],
	["Contact", "legal/contact.html"], ["How to report", "legal/report.html"]]

signal closed()

func _ready() -> void:
	name = "Credits"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.06, 0.1, 0.97)
	style.set_content_margin_all(40.0)
	add_theme_stylebox_override("panel", style)
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 10)
	add_child(rows)
	var title := Label.new()
	title.text = "CREDITS"
	title.add_theme_font_size_override("font_size", 40)
	rows.add_child(title)
	var body := RichTextLabel.new()
	body.name = "Body"
	body.fit_content = false
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.text = "%s\n\n%s\n\n%s\n\n%s" % [MADE_BY, BUILT_BY, "\n".join(MADE_WITH.map(func(line: String) -> String: return "- " + line)),
		"Godot Engine licence:\n" + Engine.get_license_text()]
	rows.add_child(body)
	var links := HBoxContainer.new()
	links.visible = FrontConfig.legal_links # gate L (front_config.gd): no link to a page that is not published
	links.add_theme_constant_override("separation", 22)
	rows.add_child(links)
	for pair: Array in LINKS:
		var link := LinkButton.new()
		link.text = pair[0]
		link.pressed.connect(OS.shell_open.bind(FrontConfig.page_url(pair[1])))
		links.add_child(link)
	var back := Button.new()
	back.text = "Back"
	back.custom_minimum_size = Vector2(160.0, 44.0)
	back.pressed.connect(func() -> void:
		visible = false
		closed.emit())
	rows.add_child(back)
