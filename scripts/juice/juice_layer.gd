class_name JuiceLayer
extends CanvasLayer
# Hit and kill juice (lane juice, SHOWPIECE pillar 4): every hit and every death tells the player what happened, with
# a joke. One layer over the HUD, drawn in code by one Control (no node per number):
#   numbers    each hit the player deals shows its damage near the target (a headshot bigger), never in the aim box
#   flash      a blast within 6 m flashes the screen's edges, at most 3 a second, never over the aim box
#   banner     a streak ladder at 2, 3, 5 and 8 kills without dying, each rung its own words and chime
#   card       the death card: who got you, their kit, and this match's private head-to-head with them
#   lurch      a hit jolts the victim's model (JuiceLurch), seen at 20 m
# The kill feed's joke verbs are JuiceVerbs (one hook in kill_feed.gd). Presentation only: nothing here feeds the sim.

const LAYER: int = 6
const AIM_BOX_SHARE := 0.10 # a square of 10 % of the screen height round the crosshair stays clear
# numbers
const NUMBER_S: float = 0.7
const NUMBER_SHARE := 0.032 # of the screen height: 35 px type at 1080 (digits about 2.2 % tall), any range
const HEAD_NUMBER_SHARE := 0.044
const AIM_MARGIN_SHARE := 0.012 # a number keeps this far (of the height) clear of the aim box
const NUMBER_RISE_SHARE := 0.05 # how far a number climbs in its life
const NUMBER_MAX: int = 12
const WHITE := Color(1.0, 1.0, 1.0)
const HEAD_GOLD := Color(1.0, 0.8, 0.1)
# flash
const FLASH_M: float = 6.0
const FLASH_S: float = 0.45
const FLASH_PER_S: int = 3
const FLASH_BAND_SHARE := 0.16 # of the smaller screen side: the edge band; the middle stays clear
const FLASH_COLOR := Color(1.0, 0.93, 0.75)
const FLASH_ALPHA := 0.6
# banner
const LADDER := {2: "DOUBLE SPLASH", 3: "TRIPLE TIDE", 5: "STORM SURGE", 8: "LEGEND OF THE COVE"}
const BANNER_S: float = 1.8
const BANNER_SHARE := 0.05
const BANNER_Y_SHARE := 0.27
const BANNER_COLORS := [Color(0.55, 0.85, 1.0), Color(0.5, 1.0, 0.7), Color(1.0, 0.82, 0.25), Color(1.0, 0.5, 0.35)]
# card
const CARD_SHARE := 0.026
const CARD_PITCH := 1.2 # a line of the card, in type sizes

var death: DeathLayout = null ## the death screen's slots (HUD sets it)
var _player: BaseCharacter = null
var _match: Node = null
var _draw := Control.new()
var _sound := AudioStreamPlayer.new()
var _clock: float = 0.0
var _numbers: Array[Dictionary] = [] # {pos: Vector3, amount: int, head: bool, age: float}
var _flashes: Array[float] = [] # start times of the flashes of the last second
var _flash_age: float = FLASH_S
var _flash_strength: float = 0.0
var _streak: int = 0
var _banner_text: String = ""
var _banner_rung: int = -1
var _banner_age: float = BANNER_S
var _banner_count: int = 0 # rungs shown this match
var _card: Dictionary = {} # {killer, tag, kit, theirs, mine}; empty when hidden
var _score: Dictionary = {} # foe callsign -> [their kills on you, your kills on them]; this match only, this client only
var _lurched: Dictionary = {} # unit instance id -> true
var _caption_by: Node = null # the killcam whose caption holds the card now
var _caption_home: Dictionary = {} # the caption panel's own anchors and offsets, before ruling 10 moved it
var _caption_spot: int = 0 # 0 its own spot, 1 the bottom 10 %, 2 the top (above the killer)

func _init() -> void:
	layer = LAYER
	name = "JuiceLayer"
	add_to_group(JuiceDealt.GROUP) # JuiceDealt.show finds the layer here

## A layer freed before _ready (a Main freed off the tree) still owns its draw area and sound player: free them too
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for n: Node in [_draw, _sound]:
			if is_instance_valid(n) and n.get_parent() == null:
				n.free()

func _ready() -> void:
	_draw.name = "JuiceDraw"
	_draw.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_draw.set_anchors_preset(Control.PRESET_FULL_RECT)
	_draw.draw.connect(_paint)
	add_child(_draw)
	_sound.bus = &"UI"
	_sound.volume_db = -4.0
	add_child(_sound)
	get_tree().node_added.connect(_on_node_added)
	for node in get_tree().get_nodes_in_group("characters"):
		_lurch(node)

# ---- wiring (hud.gd) ------------------------------------------------------------------------------------------

func bind_match(game_manager: Node) -> void:
	_match = game_manager
	_score.clear()
	_streak = 0
	_banner_count = 0
	_card = {}
	if not game_manager.unit_killed.is_connected(on_kill):
		game_manager.unit_killed.connect(on_kill)
		game_manager.unit_respawned.connect(_on_respawned)

func _on_respawned(unit: BaseCharacter) -> void:
	if unit == _player:
		_card = {}

func bind_player(player: BaseCharacter) -> void:
	_player = player

func _on_node_added(node: Node) -> void:
	if node is ArmsKeg:
		(node as ArmsKeg).burst.connect(func(at: Vector3, _struck: Array) -> void: blast(at))
	elif node is KegMine:
		var mine := node as KegMine
		mine.blown.connect(func() -> void: blast(mine.global_position))
	elif node is BaseCharacter:
		_lurch.call_deferred(node)

func _lurch(node: Node) -> void:
	var unit := node as BaseCharacter
	if unit == null or not is_instance_valid(unit) or _lurched.has(unit.get_instance_id()) or unit.is_player_controlled():
		return
	if JuiceLurch.attach(unit):
		_lurched[unit.get_instance_id()] = true

# ---- numbers ---------------------------------------------------------------------------------------------------

func add_number(at: Vector3, amount: int, head: bool) -> void:
	_numbers.append({"pos": at, "amount": maxi(1, amount), "head": head, "age": 0.0})
	if _numbers.size() > NUMBER_MAX:
		_numbers.pop_front()

## A rect of `dim` set just outside `box` (by `margin`), centred on the box edge point nearest `at`
static func outside_box(box: Rect2, at: Vector2, dim: Vector2, margin: float) -> Rect2:
	var side := nearest_side(box, at)
	var c: Vector2 = nearest_edge(box, at) + [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT][side] * (margin + (dim.y if side < 2 else dim.x) * 0.5)
	return Rect2(c - dim * 0.5, dim)

## The side of `box` nearest `at`: 0 top, 2 left, 3 right (1, the bottom, is never picked)
## Never the bottom (main's ruling 12a): below the box sit the weapon and the HUD, so a number there reads as unrelated
static func nearest_side(box: Rect2, at: Vector2) -> int:
	var p := at.clamp(box.position, box.end)
	var d := [p.y - box.position.y, INF, p.x - box.position.x, box.end.x - p.x]
	return d.find(d.min())

## The point on the top, left or right edge of `box` nearest `at` (a point inside: straight out to that side)
static func nearest_edge(box: Rect2, at: Vector2) -> Vector2:
	var p := at.clamp(box.position, box.end)
	return [Vector2(p.x, box.position.y), Vector2(p.x, box.end.y), Vector2(box.position.x, p.y), Vector2(box.end.x, p.y)][nearest_side(box, at)]

func aim_box(size: Vector2) -> Rect2:
	var side := size.y * AIM_BOX_SHARE
	return Rect2(size * 0.5 - Vector2(side, side) * 0.5, Vector2(side, side))

## Each live number as drawn: {rect (px), text, head, age, px (type size)}. A number that would land in the aim box
## is set just above it.
## The numbers alive now (the tests count them)
func number_count() -> int:
	return _numbers.size()

func number_rects() -> Array:
	var out: Array = []
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return out
	var size := _draw.size if _draw.size.y > 0.0 else get_viewport().get_visible_rect().size
	var font := font()
	var box := aim_box(size)
	var stack: Dictionary = {}
	for n: Dictionary in _numbers:
		if cam.is_position_behind(n.pos):
			continue
		var px := int(ceilf(size.y * (HEAD_NUMBER_SHARE if n.head else NUMBER_SHARE)))
		var text := ("%d!" if n.head else "%d") % n.amount
		var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
		var u: float = n.age / NUMBER_S
		var anchor := cam.unproject_position(n.pos)
		var rect := Rect2(anchor.x - w * 0.5, anchor.y - px - size.y * NUMBER_RISE_SHARE * (1.0 - (1.0 - u) * (1.0 - u)), w, px)
		var margin := size.y * AIM_MARGIN_SHARE
		if rect.intersects(box.grow(margin)): # main's ruling 9: just outside the box edge nearest the target point
			rect = outside_box(box, anchor, Vector2(w, px), margin)
		if _down(): # its own side of the free band (DeathLayout)
			rect = DeathLayout.into(rect, death.side(size, false))
		var key := Vector2i(roundi(rect.position.x / 40.0), roundi(rect.position.y / 20.0))
		rect.position.y -= float(stack.get(key, 0)) * px * 0.9 # fast hits on one spot stack upward
		stack[key] = int(stack.get(key, 0)) + 1
		out.append({"rect": rect, "text": text, "head": n.head, "age": n.age, "px": px, "amount": n.amount, "anchor": anchor})
	return out

# ---- blast flash -----------------------------------------------------------------------------------------------

## A blast at `at`: within 6 m of the player the screen's edges flash, at most 3 times a second
func blast(at: Vector3) -> void:
	if _player == null or not is_instance_valid(_player) or _player.health_component.is_dead:
		return
	var d := at.distance_to(_player.global_position)
	if d > FLASH_M:
		return
	_flashes = _flashes.filter(func(t: float) -> bool: return _clock - t < 1.0)
	if _flashes.size() >= FLASH_PER_S:
		return
	_flashes.append(_clock)
	_flash_age = 0.0
	_flash_strength = lerpf(1.0, 0.55, d / FLASH_M)

## The flash now: {alpha, band (px)}; alpha 0 when none
func flash_state() -> Dictionary:
	var size := get_viewport().get_visible_rect().size
	var a := 0.0
	if _flash_age < FLASH_S:
		var u := _flash_age / FLASH_S
		a = FLASH_ALPHA * _flash_strength * (1.0 - u) * (1.0 - u)
	return {"alpha": a, "band": minf(size.x, size.y) * FLASH_BAND_SHARE, "count_last_s": _flashes.filter(func(t: float) -> bool: return _clock - t < 1.0).size()}

# ---- kills: streak banner and death card ----------------------------------------------------------------------

func on_kill(victim: BaseCharacter, killer: BaseCharacter, _is_headshot: bool) -> void:
	if _player == null or not is_instance_valid(_player):
		return
	if victim == _player:
		_streak = 0
		_banner_age = BANNER_S
		_show_card(killer)
	elif killer == _player and victim != null:
		_streak += 1
		var row: Array = _score.get(victim.character_name, [0, 0])
		row[1] += 1
		_score[victim.character_name] = row
		if LADDER.has(_streak):
			_banner_rung = LADDER.keys().find(_streak)
			_banner_text = LADDER[_streak]
			_banner_age = 0.0
			_banner_count += 1
			_sound.stream = JuiceSound.chime(_banner_rung)
			_sound.play()

func _show_card(killer: BaseCharacter) -> void:
	if killer == null or not is_instance_valid(killer) or killer == _player:
		_card = {"killer": "", "tag": "", "kit": "", "theirs": 0, "mine": 0}
		_draw.queue_redraw()
		return
	var row: Array = _score.get(killer.character_name, [0, 0])
	row[0] += 1
	_score[killer.character_name] = row
	var role := Roles.of(killer)
	_card = {"killer": killer.character_name, "tag": BotTag.label(killer), "kit": role.display_name if role else "",
		"theirs": row[0], "mine": row[1]}

## The banner now: {text, rung, age, alpha}; text "" when none
func banner_state() -> Dictionary:
	if _banner_age >= BANNER_S:
		return {"text": "", "rung": -1, "age": _banner_age, "alpha": 0.0, "count": _banner_count}
	return {"text": _banner_text, "rung": _banner_rung, "age": _banner_age, "count": _banner_count,
		"alpha": clampf((BANNER_S - _banner_age) / 0.4, 0.0, 1.0), "sound": _sound.stream}

## The death card's lines, top to bottom; [] when it is hidden
func card_lines() -> Array:
	if _card.is_empty():
		return []
	if _card.killer == "":
		return ["The Cove got you"]
	var who: String = _card.killer + (" " + _card.tag if _card.tag != "" else "")
	var lines := ["Sent packing by " + who]
	if _card.kit != "":
		lines.append("their kit: " + _card.kit)
	lines.append("%s %d - %d you" % [_card.killer, _card.theirs, _card.mine])
	return lines

## The death card is drawn: it is up and no killcam caption holds it
func card_shown() -> bool:
	return not _card.is_empty() and not (is_instance_valid(_caption_by) and bool(_caption_by.get("active")))

## The killcam's caption with the card in it (one box): "Killed by Kane" becomes "Sent packing by Kane BOT", and a
## line with this match's private head-to-head follows (the killer's line, a row of the box, names their kit: P6). The text as it was when there is no card.
func killcam_caption(by: Node, text: String) -> String:
	if _card.is_empty() or _card.killer == "" or not text.begins_with("Killed by " + _card.killer):
		return text
	_caption_by = by
	var lines := card_lines()
	var tail := "%s %d - %d you" % [_card.killer, _card.theirs, _card.mine]
	return lines[0] + text.substr(("Killed by " + _card.killer).length()) + "\n" + tail

## Main's ruling 10/12b: the caption box never covers the killer. Each frame of the killcam the panel stays where it is
## while it is clear of the killer's projected bounds, else it moves to the first clear spot of: its own, the bottom
## 10 % of the screen, the top (above the killer). Only the panel's anchors and offsets change; the camera is untouched.
const CAPTION_GAP_SHARE := 0.02 # of the height: the killer's bounds grow by this before the test (a frame of lag)
func _clear_killer() -> void:
	if not is_instance_valid(_caption_by) or not bool(_caption_by.get("active")):
		return
	var panel := caption_panel(_caption_by)
	var killer := killer_rect(_caption_by)
	if panel == null or killer.size == Vector2.ZERO:
		return
	if _caption_home.is_empty() or _caption_home.get("panel") != panel:
		_caption_home = {"panel": panel, "spot": [panel.anchor_left, panel.anchor_top, panel.anchor_right, panel.anchor_bottom,
			panel.offset_left, panel.offset_top, panel.offset_right, panel.offset_bottom]}
		_caption_spot = 0
	var view := panel.get_viewport_rect().size
	var grown := killer.grow(view.y * CAPTION_GAP_SHARE)
	var held: bool = death != null and death.safety_up() # the bottom spot is the safety buttons' then
	if not _spot_rect(panel, _caption_spot, view).intersects(grown) and not (held and _caption_spot == 1):
		return
	for spot in ([0, 2] if held else [0, 1, 2]):
		if not _spot_rect(panel, spot, view).intersects(grown):
			_set_spot(panel, spot)
			return
	_set_spot(panel, 2)

## The killcam's caption panel (the PanelContainer that holds its title)
static func caption_panel(by: Node) -> Control:
	var n: Node = by.get("_title") as Node if by else null
	while n and not n is PanelContainer:
		n = n.get_parent()
	return n as Control

## The killer's bounds on screen in the killcam (its meshes' boxes and a 2 m body, projected); size 0 when not in view
static func killer_rect(by: Node) -> Rect2:
	var cam: Camera3D = by.get("camera") as Camera3D
	var replay: Node = by.get("replay") as Node
	if cam == null or replay == null or not replay.has_method("puppet"):
		return Rect2()
	var unit: Node3D = replay.call("puppet", int(by.get("_killer_id"))) as Node3D
	if unit == null or not unit.is_visible_in_tree():
		return Rect2()
	var boxes: Array[AABB] = [AABB(unit.global_position + Vector3(-0.45, 0.0, -0.45), Vector3(0.9, 2.0, 0.9))]
	for m: Node in unit.find_children("*", "VisualInstance3D", true, false):
		var v := m as VisualInstance3D
		if v.is_visible_in_tree():
			boxes.append(v.global_transform * v.get_aabb())
	var out := Rect2()
	var any := false
	for b: AABB in boxes:
		for i in 8:
			var corner := b.get_endpoint(i)
			if cam.is_position_behind(corner):
				continue
			var q := cam.unproject_position(corner)
			out = out.expand(q) if any else Rect2(q, Vector2.ZERO)
			any = true
	return out.intersection(Rect2(Vector2.ZERO, cam.get_viewport().get_visible_rect().size)) if any else Rect2()

func _spot_rect(panel: Control, spot: int, view: Vector2) -> Rect2:
	var least := panel.get_combined_minimum_size()
	var dim := Vector2(maxf(panel.size.x, least.x), maxf(panel.size.y, least.y))
	if spot == 0:
		var h: Array = _caption_home.spot
		var top: float = view.y * h[1] + h[5]
		var bottom: float = view.y * h[3] + h[7]
		var y: float = bottom - dim.y if panel.grow_vertical == Control.GROW_DIRECTION_BEGIN else top
		return Rect2(view.x * 0.5 - dim.x * 0.5, y, dim.x, dim.y)
	var margin := view.y * 0.01
	return Rect2(view.x * 0.5 - dim.x * 0.5, view.y - margin - dim.y if spot == 1 else view.y * 0.06, dim.x, dim.y)

func _set_spot(panel: Control, spot: int) -> void:
	_caption_spot = spot
	if spot == 0:
		var h: Array = _caption_home.spot
		panel.anchor_left = h[0]
		panel.anchor_top = h[1]
		panel.anchor_right = h[2]
		panel.anchor_bottom = h[3]
		panel.offset_left = h[4]
		panel.offset_top = h[5]
		panel.offset_right = h[6]
		panel.offset_bottom = h[7]
		return
	var view := panel.get_viewport_rect().size
	var r := _spot_rect(panel, spot, view)
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = 0.0 if spot == 2 else 1.0
	panel.anchor_bottom = panel.anchor_top
	var base := 0.0 if spot == 2 else view.y
	panel.offset_left = -r.size.x * 0.5
	panel.offset_right = r.size.x * 0.5
	panel.offset_top = r.position.y - base
	panel.offset_bottom = r.end.y - base

## This client's private head-to-head (never sent anywhere): callsign -> [their kills on you, yours on them]
func head_to_head() -> Dictionary:
	return _score

# ---- the frame -------------------------------------------------------------------------------------------------

func _process(delta: float) -> void:
	_clock += delta
	_clear_killer()
	for n: Dictionary in _numbers:
		n.age += delta
	_numbers = _numbers.filter(func(n: Dictionary) -> bool: return n.age < NUMBER_S)
	_flash_age += delta
	_banner_age += delta
	_draw.queue_redraw()

## The HUD theme's font (calmhud themes each top Control of the HUD; a CanvasLayer passes no theme down, so the
## layer takes the theme of the HUD's first themed Control); the project font while none is themed
func font() -> Font:
	if _draw.theme == null and get_parent():
		for c in get_parent().get_children():
			if c is Control and (c as Control).theme != null:
				_draw.theme = (c as Control).theme
				break
	var t := _draw.theme
	if t and t.default_font:
		return t.default_font
	if t and t.has_font(&"font", &"Label"):
		return t.get_font(&"font", &"Label")
	return _draw.get_theme_default_font()

func _paint() -> void:
	var size := _draw.size
	var font := font()
	# the blast flash: four edge bands that fade toward the middle
	var f := flash_state()
	if f.alpha > 0.0:
		var b: float = f.band
		var c := FLASH_COLOR
		var clear := Color(c, 0.0)
		var edge := Color(c, f.alpha)
		_band(Vector2.ZERO, Vector2(size.x, 0), Vector2(size.x - b, b), Vector2(b, b), edge, clear)
		_band(Vector2(0, size.y), Vector2(size.x, size.y), Vector2(size.x - b, size.y - b), Vector2(b, size.y - b), edge, clear)
		_band(Vector2.ZERO, Vector2(0, size.y), Vector2(b, size.y - b), Vector2(b, b), edge, clear)
		_band(Vector2(size.x, 0), Vector2(size.x, size.y), Vector2(size.x - b, size.y - b), Vector2(size.x - b, b), edge, clear)
	# the numbers
	for r: Dictionary in number_rects():
		var a := clampf((NUMBER_S - float(r.age)) / 0.25, 0.0, 1.0)
		var colour: Color = HEAD_GOLD if r.head else WHITE
		var at := Vector2(r.rect.position.x, r.rect.end.y - r.px * 0.18)
		_draw.draw_string_outline(font, at, r.text, HORIZONTAL_ALIGNMENT_LEFT, -1, r.px, maxi(4, r.px / 5), Color(0, 0, 0, 0.85 * a))
		_draw.draw_string(font, at, r.text, HORIZONTAL_ALIGNMENT_LEFT, -1, r.px, Color(colour, a))
	# the streak banner: pops in big, settles, fades
	var s := banner_state()
	if s.text != "":
		var pop := 1.0 + 0.35 * maxf(0.0, 1.0 - float(s.age) / 0.15)
		var px := int(size.y * BANNER_SHARE * pop)
		var w := font.get_string_size(s.text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
		var at := Vector2((size.x - w) * 0.5, banner_base(size))
		var colour: Color = BANNER_COLORS[clampi(s.rung, 0, BANNER_COLORS.size() - 1)]
		_draw.draw_string_outline(font, at, s.text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, maxi(5, px / 6), Color(0, 0, 0, 0.8 * s.alpha))
		_draw.draw_string(font, at, s.text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, Color(colour, s.alpha))
	# the death card (not while the killcam's caption holds it)
	var lines := card_lines() if card_shown() else []
	if not lines.is_empty():
		lines = drawn_lines()
		var rect := card_rect(size)
		_draw.draw_rect(rect, Color(0.05, 0.07, 0.1, 0.72))
		_draw.draw_rect(Rect2(rect.position, Vector2(rect.size.x, 4.0)), Color(1.0, 0.45, 0.4, 0.9))
		var px := int(size.y * CARD_SHARE)
		var y := rect.position.y + px * CARD_PITCH * 1.2
		for i in lines.size():
			var line_px := px if i != 0 else int(px * 1.2)
			var w := font.get_string_size(lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, line_px).x
			var at := Vector2(rect.position.x + (rect.size.x - w) * 0.5, y)
			_draw.draw_string_outline(font, at, lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, line_px, 4, Color(0, 0, 0, 0.8))
			_draw.draw_string(font, at, lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, line_px, HEAD_GOLD if i == lines.size() - 1 and lines.size() > 1 else WHITE)
			y += px * CARD_PITCH

func _down() -> bool:
	return death != null and is_instance_valid(death) and death.is_down()

## The card's lines as drawn: its kit line gives its place to the killer's line ("Their kit: Lookout, 38 m",
## a Label of its own that names the kit too: seat_killer_line)
func drawn_lines() -> Array:
	var lines := card_lines()
	if lines.size() < 2:
		return lines
	return [lines[0], "", lines[-1]]

func card_height(size: Vector2) -> float:
	var n := maxi(1, drawn_lines().size())
	return size.y * CARD_SHARE * (CARD_PITCH * (n + 0.2) + 0.45)

## Where the death card sits: the death screen's slot (DeathLayout), above the aim box
func card_rect(size: Vector2) -> Rect2:
	var w := minf(size.x * 0.9, size.y * 0.62)
	return Rect2((size.x - w) * 0.5, DeathLayout.card_top(size, card_height(size)), w, card_height(size))

## The killer's line takes the card's second line
func seat_killer_line(line: Label) -> void:
	var rect := card_rect(_draw.size)
	var px := _draw.size.y * CARD_SHARE
	line.add_theme_font_size_override("font_size", int(px * 0.9))
	line.add_theme_font_override("font", font())
	var h := px * CARD_PITCH
	line.reset_size()
	line.size = Vector2(rect.size.x, line.size.y)
	line.position = Vector2(rect.position.x, rect.position.y + h * 1.2 + h * 0.5 + px * 0.3 - line.size.y * 0.5)

## The streak banner's base line: the death screen's headline slot while the player is down
func banner_base(size: Vector2) -> float:
	return death.headline_base(size.y * BANNER_SHARE * 1.35) if _down() else size.y * BANNER_Y_SHARE

## Where the layer draws now: the numbers, the streak banner, the card (the blast flash is a wash of the edges, no panel)
func drawn_rects() -> Array:
	var size := _draw.size
	var out: Array = number_rects().map(func(r: Dictionary) -> Rect2: return r.rect)
	var s := banner_state()
	if s.text != "":
		var px := size.y * BANNER_SHARE * (1.0 + 0.35 * maxf(0.0, 1.0 - float(s.age) / 0.15))
		var w := font().get_string_size(s.text, HORIZONTAL_ALIGNMENT_LEFT, -1, int(px)).x
		out.append(Rect2((size.x - w) * 0.5, banner_base(size) - px * 0.75, w, px * 0.75).grow(4.0))
	if card_shown():
		var card := card_rect(size)
		var strip := size.y * CARD_SHARE * CARD_PITCH
		if drawn_lines().size() < 3:
			out.append(card)
		else: # over and under the killer's line, which is a panel of its own and reports its own place
			out.append(Rect2(card.position, Vector2(card.size.x, strip)))
			out.append(Rect2(card.position.x, card.end.y - strip, card.size.x, strip))
	return out

func _band(a: Vector2, b: Vector2, c: Vector2, d: Vector2, edge: Color, clear: Color) -> void:
	_draw.draw_polygon(PackedVector2Array([a, b, c, d]), PackedColorArray([edge, edge, clear, clear]))
