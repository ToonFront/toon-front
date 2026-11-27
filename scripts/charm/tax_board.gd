class_name TaxBoard
extends Node3D
# The Governor's Tax Notice board (GAME_DESIGN 4.1, running jokes): one at every camp, a kit board
# (assets/charm/tax_board.glb, tools/world_kit/charm_kit.py) with one absurd tea-tax line painted on its paper. The lines
# are data: a Translation resource (data/charm/tax_notice.tres, keys TAX_LINE_01..20, TAX_NOTICE_TITLE, TAX_NOTICE_SIGNED),
# added to the TranslationServer at runtime (the project has no translation table yet), so tr() gives each line.
# The board is big on purpose (the Tax is pompous) and the text is sized to read from the spawn point:
# tests/suites/charm_tax.gd wants a 14 px body em and a 20 px title em on a 720-px-tall view from about 9 m.
# It has no collider: it stops no shot and changes no path. Placed by TaxNotices (scripts/charm/tax_notices.gd).

const GROUP := "tax_board"
const MODEL := preload("res://assets/charm/tax_board.glb")
const LINES_PATH := "res://data/charm/tax_notice.tres"
const LINE_COUNT: int = 20
const TITLE_KEY := "TAX_NOTICE_TITLE"
const SIGNED_KEY := "TAX_NOTICE_SIGNED"
## The paper of the kit model (charm_kit.py): x -1.55..1.55, y 0.90..3.05, its face at z 0.07
const PAPER_WIDTH: float = 3.1
const PAPER_FACE_Z: float = 0.07
## Metres per font pixel; the ems below are the font sizes times this
const PIXEL: float = 0.005
const TITLE_SIZE: int = 80   # em 0.40 m
const BODY_SIZE: int = 56    # em 0.28 m
const SIGNED_SIZE: int = 32  # em 0.16 m
const TITLE_Y: float = 2.70
## The body box: 1.19..2.39 m (three wrapped lines take 1.15 m); the line wraps at TEXT_WIDTH (inside the nails, above the seal)
const BODY_Y: float = 1.79
const BODY_HEIGHT: float = 1.20
const TEXT_WIDTH: float = 2.7
const SIGNED_Y: float = 1.06
## Ink: kit.PALETTE wood_dark
const INK := Color("4f2f1c")
## Draw distance per device class (DeviceClass.Kind order): the camp's own board is seen, the far camp's is culled
## (the Arena's camps are 34 m apart). Shadows from the board mesh on a desktop only.
const DRAW_RANGE: Array[float] = [28.0, 24.0, 24.0, 24.0]

## Read by the checks (duck-typed)
var body_height: float = BODY_HEIGHT
var paper_width: float = PAPER_WIDTH
var line_key: String = ""

static var _lines_added: bool = false

## Adds the lines to the TranslationServer once per process
static func ensure_lines() -> void:
	if _lines_added:
		return
	var lines := load(LINES_PATH) as Translation
	if lines:
		TranslationServer.add_translation(lines)
		_lines_added = true

## The line a match shows: no generator needed (the Governor posts a new tax each match; both camps read the same one)
static func pick_key(map_id: StringName, match_count: int) -> String:
	return "TAX_LINE_%02d" % (posmod(hash(String(map_id)) + match_count, LINE_COUNT) + 1)

static func make(key: String) -> TaxBoard:
	var board := TaxBoard.new()
	board.name = "TaxBoard"
	board.line_key = key
	return board

func _ready() -> void:
	add_to_group(GROUP)
	ensure_lines()
	var model := MODEL.instantiate() as Node3D
	model.name = "Model"
	add_child(model)
	ToonKit.restyle(model)
	_label("Title", tr(TITLE_KEY), TITLE_SIZE, TITLE_Y, 0.0)
	_label("Body", tr(line_key), BODY_SIZE, BODY_Y, TEXT_WIDTH)
	_label("Signed", tr(SIGNED_KEY), SIGNED_SIZE, SIGNED_Y, 0.0)
	apply_device_class()

func _label(label_name: String, text: String, size: int, y: float, wrap_width: float) -> void:
	var label := Label3D.new()
	label.name = label_name
	label.text = text
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED # already translated
	label.font = ThemeDB.fallback_font
	label.font_size = size
	label.pixel_size = PIXEL
	label.modulate = INK
	label.outline_size = 0
	label.double_sided = false
	label.alpha_cut = Label3D.ALPHA_CUT_DISCARD # the opaque pass: no transparent surface
	label.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if wrap_width > 0.0:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD
		label.width = wrap_width / PIXEL
	label.position = Vector3(0.0, y, PAPER_FACE_Z + 0.006)
	add_child(label)

func apply_device_class() -> void:
	var kind := int(DeviceClass.current)
	for node in find_children("*", "GeometryInstance3D", true, false):
		var g := node as GeometryInstance3D
		g.visibility_range_end = DRAW_RANGE[kind]
		if not g is Label3D:
			g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if kind == DeviceClass.Kind.DESKTOP else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
