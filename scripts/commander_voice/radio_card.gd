class_name RadioCard
extends PanelContainer
# The commander on the player's screen: a painted radio card with the speaker's portrait, its name and the line as a
# subtitle (GAME_DESIGN 1.2, 4: "his radio card is a painted portrait, bathtub included"). One line at a time: a line
# that comes while another is up waits its turn (own lines before intercepted ones) and is dropped when it has waited
# STALE_S (old news). A line stays up for its reading time (CommanderLines.READING_CPS), and never shorter than its
# voice; that time only runs while the card can be seen (the killcam hides the HUD), so no line is cut short.
# The portrait is the living puppet (PortraitPuppet, lane portrait): when a commander speaks it rises above the card's
# left end, PUPPET_H tall (at least 12 % of the screen height), in the line's mood (PortraitMoods), with its mouth in
# time with the voice; the card itself keeps its slot. The plain announcer of Test 1 has no portrait and no name: a radio grille
# and the faction's radio title.
# Display only: it never changes the game. It sits at the bottom centre, above the ability bars and clear of the
# touch buttons (tests/suites/commander_voice.gd checks the rect against every HUD block).
# Feature deeds: a line has a `priority` (2 a deed line, 1 an own line, 0 an intercepted one); the highest waits first.
# A deed line that finds a chatter line up ends it early at the next word gap of its voice (EARLY_END; never
# mid-word, never before CUT_FLOOR_S, never another deed line), so the deed is answered inside 2 s. While a deed
# settles the card is reserved: no chatter line starts. While the scoreboard is open the card is hidden and its
# line's time does not run: it never covers the score sheet nor the safety menu's "Right-click: report or mute a
# player" hint under it (main, C5), on any screen, from the frame the sheet opens (the HUD opens it before the card,
# its child, is processed). A line that would take a third row is set in a smaller font: the card never grows into
# the aim box.

signal line_shown(entry: Dictionary)
## A chatter line ended early for a deed line (its voice stops)
signal line_cut(entry: Dictionary)
## A line left the queue unseen (stale, or the queue was full)
signal line_dropped(entry: Dictionary)

## The card is as wide as before plus the puppet's wider slot, so the subtitle keeps its TEXT_WIDTH
const WIDTH: float = 608.0
## The 28 px the puppet's slot added all go to the left: the right edge stays where the 580 px card had it, since the
## touch bandage button starts just right of it on a 1280 x 720 phone layout (commander_voice checks the overlap).
const NUDGE_LEFT: float = (WIDTH - 580.0) * 0.5
const HEIGHT: float = 100.0
## The card's bottom edge, above the canvas bottom (the ability bars end 24 px up, the squad line 96 px up)
const BOTTOM: float = 128.0
## The portrait's slot in the card (its width; the slot is PORTRAIT_SLOT_H tall) and the puppet that rises from it
const PORTRAIT: float = 112.0
const PORTRAIT_SLOT_H: float = 84.0
const PUPPET_H: float = 150.0
const FONT_SIZE: int = 22
## A line that takes more than MAX_ROWS rows at FONT_SIZE is set in the first of these sizes that fits
const SMALL_SIZES: Array[int] = [20, 18, 16, 14]
const MAX_ROWS: int = 2
## A deed line may end the chatter line on the card early, at a word gap
const EARLY_END: bool = true
## ... but never before the chatter line was up this long (2026-11-25: never in a line's first 1.2 s)
const CUT_FLOOR_S: float = 1.2
const HEADER_SIZE: int = 15
const MARGIN: float = 10.0
const SEPARATION: float = 12.0
## Room for the subtitle: the card less its margins, the portrait and the gap
const TEXT_WIDTH: float = WIDTH - 2.0 * MARGIN - PORTRAIT - SEPARATION
const STALE_S: float = 6.0
const GAP_S: float = 0.25
const MAX_QUEUE: int = 3
const INTERCEPT_COLOR := FlagBadge.CONTESTED_COLOR

var portrait: Portrait = null
var header: Label = null
var subtitle: Label = null
## The line up now ({} = none) and the ones waiting
var current: Dictionary = {}
var queue: Array = []
## Every line shown: {id, team, intercepted, announcer, text, header, colour, portrait, audio_s, reading_s, hold_s,
## start, end, seen_s, done}; start and end on the card's clock (the checks read it)
var history: Array = []
var dropped: int = 0

var _clock: float = 0.0
var _rest: float = 0.0 # a short pause after a line before the next
var _reserved_until: float = -INF # no chatter line starts before this (a deed is settling)
## Chatter lines a deed line ended early
var cut: int = 0
var _style := StyleBoxFlat.new()

func _ready() -> void:
	name = "RadioCard"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	anchor_left = 0.5
	anchor_right = 0.5
	anchor_top = 1.0
	anchor_bottom = 1.0
	offset_left = -WIDTH * 0.5 - NUDGE_LEFT
	offset_right = WIDTH * 0.5 - NUDGE_LEFT
	offset_top = -BOTTOM - HEIGHT
	offset_bottom = -BOTTOM
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	_style.bg_color = Color(FlagBadge.BACK_COLOR, 0.9)
	_style.set_border_width_all(3)
	_style.set_corner_radius_all(10)
	_style.set_content_margin_all(MARGIN)
	add_theme_stylebox_override("panel", _style)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(SEPARATION))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(row)
	portrait = Portrait.new()
	portrait.custom_minimum_size = Vector2(PORTRAIT, PORTRAIT_SLOT_H)
	portrait.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(portrait)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 2)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(column)
	header = Label.new()
	header.name = "Header"
	header.add_theme_font_size_override("font_size", HEADER_SIZE)
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(header)
	subtitle = Label.new()
	subtitle.name = "Subtitle"
	subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	subtitle.custom_minimum_size = Vector2(TEXT_WIDTH, 0.0)
	subtitle.add_theme_font_size_override("font_size", FONT_SIZE)
	subtitle.add_theme_color_override("font_color", FlagBadge.LETTER_COLOR)
	subtitle.add_theme_color_override("font_outline_color", FlagBadge.BACK_COLOR)
	subtitle.add_theme_constant_override("outline_size", 4)
	subtitle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(subtitle)
	visible = false
	_below_scoreboard.call_deferred()

## The card is drawn under the score sheet (the HUD made it after the sheet, so it drew over the sheet's footer): it
## sits just before the scoreboard among the HUD's children. It is also hidden while the sheet is open (_covered).
func _below_scoreboard() -> void:
	var hud := get_parent()
	var board: Variant = hud.get("scoreboard") if hud else null
	if board is CanvasItem and (board as Node).get_parent() == hud and get_index() > (board as Node).get_index():
		hud.move_child(self, (board as Node).get_index())

## How many rows a subtitle takes on the card
static func rows_for(text: String, font_size: int = FONT_SIZE) -> int:
	var font := ThemeDB.fallback_font
	var tall := font.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, TEXT_WIDTH, font_size, -1,
		TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE).y
	return roundi(tall / font.get_height(font_size))

## The font size a subtitle is set in: FONT_SIZE, or the largest smaller size at which it takes MAX_ROWS rows
static func font_size_for(text: String) -> int:
	if rows_for(text) <= MAX_ROWS:
		return FONT_SIZE
	for small: int in SMALL_SIZES:
		if rows_for(text, small) <= MAX_ROWS:
			return small
	return SMALL_SIZES[-1]

## The priority of a line: 2 a deed line, 1 an own line, 0 an intercepted one (`priority`, else from `intercepted`)
static func priority_of(line: Dictionary) -> int:
	return int(line.get("priority", 0 if line.get("intercepted", false) else 1))

## No chatter line starts for this long: a deed is settling and its line comes next. `cut`: the deed will get its
## line, so a chatter line that is up ends at its next word gap now, while the deed settles (not when the deed line
## comes: that kept a deed waiting past 2 s behind a line that had just started)
func reserve(seconds: float, cut: bool = false) -> void:
	_reserved_until = maxf(_reserved_until, _clock + seconds)
	if cut and EARLY_END and not current.is_empty() and priority_of(current) < 2 and not current.has("cut_at"):
		current["cut_at"] = cut_time(str(current.text), float(current.get("audio_s", 0.0)), float(current.seen_s))

## A line for the card: {id, team, commander, intercepted, announcer, text, audio_s, priority}. It shows at once when
## the card is free, else it waits (the highest priority first, then the oldest). A deed line ends a chatter line
## that is up at its next word gap (EARLY_END).
func enqueue(entry: Dictionary) -> void:
	var line := entry.duplicate()
	line["queued_at"] = _clock
	var mine := priority_of(line)
	if current.is_empty() and _rest <= 0.0 and (mine >= 2 or _clock >= _reserved_until):
		_show(line)
		return
	if EARLY_END and mine >= 2 and not current.is_empty() and priority_of(current) < 2 and not current.has("cut_at"):
		current["cut_at"] = cut_time(str(current.text), float(current.get("audio_s", 0.0)), float(current.seen_s))
	queue.append(line)
	queue.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return priority_of(a) > priority_of(b) or (priority_of(a) == priority_of(b) and a.queued_at < b.queued_at))
	while queue.size() > MAX_QUEUE:
		line_dropped.emit(queue.pop_back())
		dropped += 1

## When a line that was up `seen_s` may end early: at the next word gap of its voice (the voice runs evenly over the
## text), never before CUT_FLOOR_S; a line in its last word runs out
static func cut_time(text: String, audio_s: float, seen_s: float) -> float:
	var from := maxf(seen_s, CUT_FLOOR_S)
	if audio_s <= 0.0 or text.is_empty() or from >= audio_s:
		return from
	var per_char := audio_s / text.length()
	var gap := text.find(" ", ceili(from / per_char))
	return audio_s if gap < 0 else gap * per_char

func _process(delta: float) -> void:
	_clock += delta
	if not current.is_empty():
		var covered := _covered()
		if visible == covered:
			visible = not covered
		if not covered and _can_be_seen():
			current.seen_s += delta
		var early: bool = current.has("cut_at") and current.seen_s >= float(current.cut_at) and current.seen_s < current.hold_s
		if early or current.seen_s >= current.hold_s:
			var ended := current
			current.end = _clock
			current.done = true
			current = {}
			visible = false
			portrait.puppet.stop_speaking()
			_rest = GAP_S
			if early:
				ended["cut"] = true
				cut += 1
				_rest = 0.0
				line_cut.emit(ended)
		return
	if _rest > 0.0:
		_rest -= delta
		return
	while not queue.is_empty():
		if _clock < _reserved_until and priority_of(queue[0]) < 2:
			return
		var next: Dictionary = queue.pop_front()
		if _clock - float(next.queued_at) <= STALE_S:
			_show(next)
			return
		line_dropped.emit(next)
		dropped += 1

## True while the scoreboard is open over the HUD: the card is hidden and its line waits
func _covered() -> bool:
	var hud := get_parent()
	var board: Variant = hud.get("scoreboard") if hud else null
	return board is CanvasItem and (board as CanvasItem).visible

func _show(line: Dictionary) -> void:
	var team: int = line.team
	var colour := CommanderCast.colour(team)
	var who: String = "" if line.announcer else str(line.commander)
	var title := ("%s radio" % CommanderCast.faction(team)) if line.announcer else CommanderCast.display_name(who)
	header.text = ("INTERCEPTED - " + title) if line.intercepted else title
	header.add_theme_color_override("font_color", INTERCEPT_COLOR if line.intercepted else colour.lightened(0.35))
	subtitle.add_theme_font_size_override("font_size", font_size_for(str(line.text)))
	subtitle.text = line.text
	_style.border_color = colour
	var mood := PortraitMoods.mood_for(line)
	portrait.show_speaker(who, team, mood)
	portrait.puppet.speak("" if who == "" else str(line.text), float(line.get("audio_s", 0.0)))
	line["mood"] = mood if who != "" else ""
	line["header"] = header.text
	line["colour"] = colour
	line["portrait"] = who
	line["reading_s"] = CommanderLines.reading_seconds(line.text)
	line["hold_s"] = CommanderLines.hold_seconds(line.text, float(line.get("audio_s", 0.0)))
	line["start"] = _clock
	line["end"] = -1.0
	line["seen_s"] = 0.0
	line["done"] = false
	current = line
	history.append(line)
	visible = not _covered() # a line that starts under the open scoreboard waits hidden: never one frame on the sheet
	line_shown.emit(line)

## True when nothing above the card hides it (the killcam hides the HUD layer)
func _can_be_seen() -> bool:
	var at: Node = get_parent()
	while at:
		if at is CanvasItem and not (at as CanvasItem).visible:
			return false
		if at is CanvasLayer and not (at as CanvasLayer).visible:
			return false
		at = at.get_parent()
	return true

## True when a living enemy of the viewer (the local Player's team) has its body box on screen overlapping `rect`
## (canvas = viewport coordinates). The box: the unit's foot and head corners, 0.45 m out each way (lane fuse)
static func enemy_under(from: Node, rect: Rect2) -> bool:
	var cam := from.get_viewport().get_camera_3d()
	if cam == null:
		return false
	var units := from.get_tree().get_nodes_in_group("characters")
	var team := -1
	for u: Node in units:
		if u is Player and (u as Player).is_player_controlled():
			team = (u as Player).team
			break
	if team < 0:
		return false
	for u: Node in units:
		var c := u as BaseCharacter
		if c == null or c.team == team or c.health_component.is_dead or not c.is_visible_in_tree():
			continue
		var box := Rect2()
		var first := true
		for y: float in [0.0, c.head_height + 0.25]:
			for dx: float in [-0.45, 0.45]:
				for dz: float in [-0.45, 0.45]:
					var pt := c.global_position + Vector3(dx, y, dz)
					if cam.is_position_behind(pt):
						continue
					var sp := cam.unproject_position(pt)
					box = Rect2(sp, Vector2.ZERO) if first else box.expand(sp)
					first = false
		if not first and box.intersects(rect):
			return true
	return false

## The portrait slot: the living puppet (PortraitPuppet, a child that rises above the card) for a commander with a rig;
## else a painted card in the faction's colours with the commander's silhouette (Puddifoot's bicorne and bathtub, Aunt
## Rook's bun and shawl); the announcer's is a radio grille
class Portrait extends Control:
	var puppet: PortraitPuppet = null
	var commander: String = ""
	var team: int = 0
	var face: Texture2D = null # feature charm: the painted portrait (assets/commanders/<id>.png); null keeps the silhouette
	var face_region := Rect2()

	func _ready() -> void:
		puppet = PortraitPuppet.new()
		puppet.name = "CommanderPuppet" # not "Puppet*": the replay suites count those as left-over kill-cam bodies
		puppet.anchor_top = 1.0
		puppet.anchor_bottom = 1.0
		puppet.offset_left = 0.0
		puppet.offset_right = RadioCard.PORTRAIT
		puppet.offset_top = -RadioCard.PUPPET_H
		puppet.offset_bottom = 0.0
		puppet.visible = false
		add_child(puppet)

	## Lane fuse (calmhud F3: the HUD never covers an enemy): while a living enemy's on-screen box overlaps the puppet,
	## the puppet ghosts to GHOST_ALPHA at once (under the 0.35 ink alpha a covering element counts from); it comes back
	## over GHOST_BACK_S when the enemy has left. Display only.
	const GHOST_ALPHA: float = 0.3
	const GHOST_BACK_S: float = 0.25

	func _process(delta: float) -> void:
		if puppet == null:
			return
		if not puppet.visible:
			puppet.modulate.a = 1.0
			return
		if RadioCard.enemy_under(self, puppet.get_global_rect()):
			puppet.modulate.a = GHOST_ALPHA
		else:
			puppet.modulate.a = minf(1.0, puppet.modulate.a + delta * (1.0 - GHOST_ALPHA) / GHOST_BACK_S)

	func show_speaker(who: String, for_team: int, mood: String = PortraitMoods.DEFAULT) -> void:
		commander = who
		team = for_team
		puppet.show_speaker(who, for_team, mood)
		puppet.visible = who != "" and puppet.has_rig()
		var path := "res://assets/commanders/%s.png" % who
		face = load(path) as Texture2D if who != "" and ResourceLoader.exists(path) else null
		face_region = Rect2(0, face.get_height() * 0.085, face.get_width(), face.get_width()) if face else Rect2() # the head and the tub
		queue_redraw()

	func _draw() -> void:
		var s := size
		var field := CommanderCast.colour(team)
		var ink := FlagBadge.BACK_COLOR
		var cream := FlagBadge.LETTER_COLOR
		draw_rect(Rect2(Vector2.ZERO, s), cream) # the painted frame
		draw_rect(Rect2(Vector2(4, 4), s - Vector2(8, 8)), field)
		if commander == "":
			for i in 5: # the announcer: a radio grille, no character
				var y := s.y * (0.28 + i * 0.11)
				draw_line(Vector2(s.x * 0.2, y), Vector2(s.x * 0.8, y), ink, 3.0)
			draw_line(Vector2(s.x * 0.7, s.y * 0.22), Vector2(s.x * 0.82, s.y * 0.08), ink, 2.0)
			return
		if puppet and puppet.visible:
			return # the puppet covers the slot
		if face:
			draw_texture_rect_region(face, Rect2(Vector2(4, 4), s - Vector2(8, 8)), face_region)
			return
		var head := Vector2(s.x * 0.5, s.y * 0.44)
		var r := s.x * 0.15
		draw_colored_polygon(PackedVector2Array([Vector2(s.x * 0.16, s.y - 4), Vector2(s.x * 0.3, s.y * 0.66), Vector2(s.x * 0.7, s.y * 0.66),
			Vector2(s.x * 0.84, s.y - 4)]), ink) # shoulders
		draw_circle(head, r, ink)
		if commander == CommanderCast.PUDDIFOOT:
			draw_colored_polygon(PackedVector2Array([Vector2(s.x * 0.22, s.y * 0.32), Vector2(s.x * 0.5, s.y * 0.12), Vector2(s.x * 0.78, s.y * 0.32),
				Vector2(s.x * 0.5, s.y * 0.26)]), ink) # the bicorne
			draw_rect(Rect2(Vector2(6, s.y * 0.8), Vector2(s.x - 12, s.y * 0.2 - 6)), cream) # the bathtub's rim
			for i in 3:
				draw_circle(Vector2(s.x * (0.25 + i * 0.25), s.y * 0.76), 3.0 + i, cream) # bubbles
		else:
			draw_circle(head + Vector2(0, -r * 1.25), r * 0.55, ink) # the bun
			draw_colored_polygon(PackedVector2Array([Vector2(s.x * 0.26, s.y * 0.7), Vector2(s.x * 0.5, s.y - 6), Vector2(s.x * 0.74, s.y * 0.7)]), cream) # the shawl
