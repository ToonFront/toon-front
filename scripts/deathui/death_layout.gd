class_name DeathLayout
extends Node
# The one owner of the death screen's layout (lane playui, play-test 1: "major overlap ... once you're dead and waiting
# to respawn"). From the death to the respawn each element has its own slot and nothing else draws there. On the
# 1280x720 canvas, top to bottom (the middle slots hang on the centre and grow with the height, as their type does):
#   16-136   tickets, flags, heads, announcer (as in play); minimap and kill feed in their corners
#   138-182  headline: the streak banner, else the arc's line (one at a time); under the caption box in a killcam
#   186-222  the countdown
#   223-300  the kill card, with the line "Their kit: ..." (RoleRow.killer_line) in it; in a killcam that line is a row
#            of the killcam's caption box, which holds the card then
#   304-418  the KO mark, where it always is (the crosshair); damage numbers keep left of it, tool words right of it
#   422-592  the commander's radio card, the crew bar (as in play)
#   596-715  the role row
# The fight's own panels (health, ammo, tool cells, reload, aim and hit cues) say nothing to a player who is down: they
# go off the canvas by their visibility layer, which no other code uses, so nobody's fade or `visible` is touched.
# With touch controls the bottom is the buttons' place: the role row keeps its place in the middle.

const FIGHT: Array[String] = ["BottomLeft", "BottomRight", "BottomCenter", "ReloadLabel", "ZoneStatus", "SquadLine", "RoleWhy",
	"DamageArc", "SoundCues", "ToolMark"]
const HEADLINE_TOP: float = 138.0
const HEADLINE_KILLCAM: float = 232.0 # under the caption box at its top spot
const ROW_TOP: float = 596.0 # on 720: from the bottom edge
const CARD_FOOT: float = 60.0 # the kill card's foot above the middle, on 720
const BAND_FOOT: float = 58.0 # the band's foot under the middle, on 720
const COUNT_H: float = 36.0
const GAP: float = 4.0

var hud: HUD = null
var down: bool = false
var _home: Dictionary = {} # Control -> [offset_top, offset_bottom] before the death moved it

var _controls: CanvasItem = null

func _init(owner_hud: HUD) -> void:
	hud = owner_hud
	name = "DeathLayout"
	process_priority = 100 # after everyone who writes the panels this frame

func is_down() -> bool:
	return down

static func k_of(view: Vector2) -> float:
	return view.y / 720.0

## The free band in the middle: the KO mark, the numbers, the words
static func band(view: Vector2) -> Rect2:
	var top := view.y * 0.5 - (CARD_FOOT - GAP) * k_of(view)
	return Rect2(0.0, top, view.x, view.y * 0.5 + BAND_FOOT * k_of(view) - top)

## The numbers' side of the band (left of the KO mark, clear of the controls card) and the tool words' side (right)
func side(view: Vector2, right: bool) -> Rect2:
	var b := band(view)
	var mark := hud.kill_marker.bounds(view.y)
	mark.position += view * 0.5
	var left := StoryControlsCard.LEFT + StoryControlsCard.CARD_W + GAP
	return Rect2(mark.end.x + GAP, b.position.y, view.x - mark.end.x - 2.0 * GAP, b.size.y) if right \
		else Rect2(left, b.position.y, mark.position.x - GAP - left, b.size.y)

static func into(rect: Rect2, room: Rect2) -> Rect2:
	var low := room.position
	return Rect2(rect.position.clamp(low, low.max(room.end - rect.size)), rect.size)

## Where the kill card sits, `h` high
static func card_top(view: Vector2, h: float) -> float:
	return view.y * 0.5 - CARD_FOOT * k_of(view) - h

## The headline slot's top edge now
func headline_top() -> float:
	return HEADLINE_KILLCAM if _killcam_on() else HEADLINE_TOP

## The streak banner's base line at type size `px` (its largest, the pop)
func headline_base(px: float) -> float:
	return headline_top() + GAP + px * 0.75

func _killcam() -> Killcam:
	return hud.get_parent().get_node_or_null("Killcam") as Killcam if hud.get_parent() else null

func _killcam_on() -> bool:
	var kc := _killcam()
	return kc != null and kc.active

## The Report and Mute buttons are up under the killcam's box
func safety_up() -> bool:
	var kc := _killcam()
	var menu: Object = kc.keep_input.get_object() if kc and kc.keep_input.is_valid() else null
	return menu is SafetyMenu and (menu as SafetyMenu).killcam_bar.visible

func _process(_delta: float) -> void:
	var player: Variant = hud.get("_player")
	var m: GameManager = hud.get("_match")
	var now: bool = is_instance_valid(player) and (player as BaseCharacter).health_component.is_dead and m != null and not m.is_game_over
	if now != down:
		down = now
		for path in FIGHT:
			var c := hud.get_node_or_null(path) as CanvasItem
			if c:
				c.visibility_layer = 0 if down else 1
		if down:
			_controls = hud.get_parent().find_child("StoryControlsCard", true, false) as CanvasItem
			for words in hud.get_parent().find_children("*", "ToolWords", true, false):
				(words as ToolWords).death = self
		else:
			_restore()
	if down:
		_place(hud.get_viewport().get_visible_rect().size, player as Player)
	_place_line()

func _place(view: Vector2, player: Player) -> void:
	var k := k_of(view)
	_move(hud.respawn_label, view.y * 0.5 - CARD_FOOT * k - hud.juice.card_height(view) - 1.0 - COUNT_H, COUNT_H)
	for arc in hud.find_children("*", "ArcBanner", false, false):
		var line := arc as Control
		_move(line, HEADLINE_TOP + 8.0, 0.0)
		line.visibility_layer = 0 if hud.juice.banner_state().text != "" else 1 # one headline at a time
	if is_instance_valid(_controls): # the beginner's controls card waits while the killcam's box is up
		_controls.visibility_layer = 0 if _killcam_on() else 1
	var row := hud.get_node_or_null("RoleRow") as RoleRow
	if row:
		row.place(not (player != null and player.touch != null and player.touch.active), view.y - (720.0 - ROW_TOP))

## The line that names the killer: a row of the killcam's box while that plays, else the kill card's second line
func _place_line() -> void:
	var row := hud.get_node_or_null("RoleRow") as RoleRow
	var line: Label = row.killer_line if row else null
	if line == null:
		return
	line.visible = down and line.text != ""
	var kc := _killcam()
	var room: Node = hud.juice
	if kc and kc.active and kc.caption_rows():
		room = kc.caption_rows()
	if line.get_parent() != room:
		line.reparent(room, false)
		if room is Container:
			room.move_child(line, kc.caption_line_index())
	if line.visible and not room is Container:
		hud.juice.seat_killer_line(line)

## Moves a HUD control to height `y` by its vertical offsets (its anchors stay); `h` 0 keeps its height
func _move(c: Control, y: float, h: float) -> void:
	if c == null:
		return
	if not _home.has(c):
		_home[c] = [c.offset_top, c.offset_bottom]
	var base: float = c.get_parent_area_size().y
	var tall: float = h if h > 0.0 else c.size.y
	c.offset_top = y - base * c.anchor_top
	c.offset_bottom = y + tall - base * c.anchor_bottom

func _restore() -> void:
	for c: Variant in _home:
		if is_instance_valid(c):
			(c as Control).offset_top = _home[c][0]
			(c as Control).offset_bottom = _home[c][1]
			(c as Control).visibility_layer = 1
	_home.clear()
	if is_instance_valid(_controls):
		_controls.visibility_layer = 1
	var row := hud.get_node_or_null("RoleRow") as RoleRow
	if row:
		row.place(false, 0.0)
