class_name ToolWords
extends CanvasLayer
# Lane gags (rubric B5 strict: every weapon AND every role tool has a punchline): a kill made by a role's tool hand
# pops that tool's cartoon word over the victim, in the tool's colour, with the tool's accent sound (KillGags plays it):
#   grapnel_twang  TWANG!  (the Boarder's grapnel, rope)       spyglass_pop   POP!   (the Lookout's spyglass, brass)
#   ladle_bell     BONG!   (the Cook's ladle on the pot, iron)  sandbag_whump  WHUMP! (the Sapper's sandbags, burlap)
# The word is a screen-space label at the victim's projected point, WORD_H of the view's height tall, so it reads at any
# range (>= 1 % of the screen at 20 m; tests/suites/gags_tools.gd). It never sits on the aim box: a word whose rect would
# touch the AIM_BOX (a share of the view's height around the middle) is moved up above it. It lives WORD_S (the brief's
# 0.5 s: it never hides anything for longer). One Label a word, made at the start; no node made later.
# Presentation only: KillGags.on_packed calls show_word on a peer that draws; the sim never reads it.

const WORDS := {&"grapnel_twang": "TWANG!", &"spyglass_pop": "POP!", &"ladle_bell": "BONG!", &"sandbag_whump": "WHUMP!"}
const COLORS := {&"grapnel_twang": Color("c8ae7a"), &"spyglass_pop": Color("c9973a"), &"ladle_bell": Color("8a9099"), &"sandbag_whump": Color("b08d57")}
const INK := Color("3b3f47") # kit.PALETTE iron
const WORD_S: float = 0.5
const POP_S: float = 0.08
const WORD_H: float = 0.085
const AIM_BOX: float = 0.08
const RISE: float = 1.7 # m over the victim's feet

var _labels: Dictionary = {} # accent -> Label
var _live: Dictionary = {} # accent -> {at, t}
var eye_camera: Camera3D = null
var death: DeathLayout = null ## the death screen's slots (DeathLayout sets it)
var keep_clear: Control = null ## a panel the words keep right of (the open role row in the camp: CampRoleMenu sets it)

static func make() -> ToolWords:
	var node := ToolWords.new()
	node.name = "ToolWords"
	node.layer = 2
	return node

func _ready() -> void:
	for accent: StringName in WORDS:
		var l := Label.new()
		l.text = WORDS[accent]
		var s := LabelSettings.new()
		s.font_color = COLORS[accent]
		s.outline_color = INK
		s.outline_size = 12
		s.font_size = 64
		l.label_settings = s
		l.visible = false
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(l)
		_labels[accent] = l

func show_word(accent: StringName, at: Vector3) -> void:
	if not _labels.has(accent):
		return
	_live[accent] = {"at": at + Vector3.UP * RISE, "t": 0.0}
	_place()

func _process(delta: float) -> void:
	if _live.is_empty():
		return
	for accent: StringName in _live.keys():
		_live[accent].t += delta
		if float(_live[accent].t) >= WORD_S:
			_live.erase(accent)
			(_labels[accent] as Label).visible = false
	_place()

## Each word up now: [accent, rect (pixels), view size]
func words() -> Array:
	var out: Array = []
	for accent: StringName in _live:
		var l: Label = _labels[accent]
		if l.visible:
			out.append([accent, Rect2(l.position + l.size * 0.5 * (Vector2.ONE - l.scale), l.size * l.scale), l.get_viewport_rect().size])
	return out

func _newest() -> float:
	return _live.values().map(func(w: Dictionary) -> float: return w.t).min()

func _place() -> void:
	var cam := eye_camera if is_instance_valid(eye_camera) else (get_viewport().get_camera_3d() if is_inside_tree() else null)
	for accent: StringName in _labels:
		var l: Label = _labels[accent]
		if not _live.has(accent) or cam == null or cam.is_position_behind(_live[accent].at):
			l.visible = false
			continue
		var view := l.get_viewport_rect().size
		var t: float = _live[accent].t
		var pop := 1.0 if AccessSettings.reduced_motion else minf(t / POP_S, 1.0) * (1.0 + 0.2 * sin(minf(t / POP_S, 1.0) * PI))
		l.label_settings.font_size = maxi(8, roundi(view.y * WORD_H * 1.35))
		l.label_settings.outline_size = maxi(2, roundi(view.y * 0.011))
		l.reset_size()
		l.pivot_offset = l.size * 0.5
		l.scale = Vector2.ONE * pop
		var p := cam.unproject_position(_live[accent].at)
		var rect := Rect2(p - l.size * 0.5, l.size)
		var mid := view * 0.5
		var box := Rect2(mid - Vector2.ONE * view.y * AIM_BOX * 0.5, Vector2.ONE * view.y * AIM_BOX)
		if rect.grow(rect.size.y * 0.1 * pop).intersects(box):
			rect.position.y = box.position.y - rect.size.y * 1.15
		rect.position = rect.position.clamp(Vector2(4, 4), view - rect.size - Vector2(4, 4))
		if is_instance_valid(death) and death.is_down(): # its own side of the free band, the newest word alone
			rect = DeathLayout.into(rect, death.side(view, true))
			l.visible = false
			if t > _newest():
				continue
		if is_instance_valid(keep_clear) and keep_clear.is_visible_in_tree() and rect.intersects(keep_clear.get_global_rect()):
			rect.position.x = keep_clear.get_global_rect().end.x + DeathLayout.GAP
		l.position = rect.position
		l.visible = true
