class_name Scoreboard
extends Control
# The score sheet, shown while Tab is held (and on the game-over screen): both squads side by side, sorted by
# kills, with kills, deaths and flags taken. It reads GameManager.scores when it opens and twice a second
# while it stays open; it holds no state of its own.

const REFRESH_SECONDS: float = 0.5
const ROW_HEIGHT: float = 30.0
const NAME_PX: int = 17
const NAME_MIN_PX: int = 13
const NAME_ROOM: float = 180.0 # from the row's left edge to the KILLS column
const BADGE_PX: float = 15.0 # the crew badge before a human's name (CrewBadge, feature party)
const HEADER_HEIGHT: float = 92.0
const PANEL_SIZE := Vector2(820.0, 330.0)
const BLUE := Color(0.45, 0.72, 1.0)
const RED := Color(1.0, 0.45, 0.4)
const DIM := Color(0.75, 0.78, 0.82)
const YOU := Color(1.0, 0.86, 0.35)

var _match: GameManager = null
var _timer: float = 0.0
var _tables: Array = [[], []]

func bind_match(game_manager: GameManager) -> void:
	_match = game_manager
	add_to_group(GROUP)

## Feature kits: the drawn sheet on the canvas, while open (TouchControls keeps its buttons off it)
const GROUP := &"score_sheet"
func sheet_rect() -> Rect2:
	return Rect2(get_global_rect().position + (size - PANEL_SIZE) * 0.5, PANEL_SIZE)

func open() -> void:
	visible = true
	refresh()

func close() -> void:
	visible = false

## The rows of one team, best first: {name, tag ("BOT" or "": BotTag), badge (the name a human's crew badge is drawn
## from, "" for a bot: CrewBadge), kills, deaths, flags, is_player, alive}
func rows(team: BaseCharacter.Team) -> Array:
	var out: Array = []
	if _match == null:
		return out
	for unit: BaseCharacter in _match.scores:
		if unit.team != team:
			continue
		var score: GameManager.Score = _match.scores[unit]
		out.append({"name": unit.character_name, "tag": BotTag.label(unit), "badge": "" if BotTag.is_bot(unit) else unit.character_name, "kills": score.kills, "deaths": score.deaths, "flags": score.flags,
			"is_player": unit.is_player_controlled(), "alive": not unit.health_component.is_dead})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a["kills"] != b["kills"]:
			return a["kills"] > b["kills"]
		if a["flags"] != b["flags"]:
			return a["flags"] > b["flags"]
		return a["name"] < b["name"])
	return out

## The type size at which `shown` fits `room` px: 17, or smaller for a long callsign behind a crew badge, so its
## number (what tells two humans apart) is never cut off
static func name_px(font: Font, shown: String, room: float) -> int:
	var px := NAME_PX
	while px > NAME_MIN_PX and font.get_string_size(shown, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x > room:
		px -= 1
	return px

func refresh() -> void:
	_tables = [rows(BaseCharacter.Team.BLUE), rows(BaseCharacter.Team.RED)]
	queue_redraw()

func _process(delta: float) -> void:
	if not visible:
		return
	_timer += delta
	if _timer >= REFRESH_SECONDS:
		_timer = 0.0
		refresh()

func _draw() -> void:
	var font := get_theme_default_font()
	var origin := (size - PANEL_SIZE) * 0.5
	draw_rect(Rect2(origin, PANEL_SIZE), Color(0.04, 0.07, 0.13, 0.88))
	draw_rect(Rect2(origin, PANEL_SIZE), Color(0.96, 0.9, 0.75, 0.35), false, 2.0)
	var tickets := [_match.blue_tickets, _match.red_tickets] if _match else [0, 0]
	var titles := ["MARINES", "SMUGGLERS"]
	var column_width := PANEL_SIZE.x * 0.5
	for side in 2:
		var x := origin.x + side * column_width + 28.0
		var colour: Color = BLUE if side == 0 else RED
		draw_string(font, Vector2(x, origin.y + 38.0), titles[side], HORIZONTAL_ALIGNMENT_LEFT, -1, 20, colour)
		draw_string(font, Vector2(x, origin.y + 38.0), "%d tickets" % tickets[side], HORIZONTAL_ALIGNMENT_RIGHT, column_width - 56.0, 16, DIM)
		var head_y := origin.y + 72.0
		draw_string(font, Vector2(x, head_y), "TROOPER", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, DIM)
		for i in 3:
			draw_string(font, Vector2(x + 190.0 + i * 60.0, head_y), ["KILLS", "DEATHS", "FLAGS"][i], HORIZONTAL_ALIGNMENT_CENTER, 60.0, 13, DIM)
		draw_line(Vector2(x, head_y + 8.0), Vector2(x + column_width - 56.0, head_y + 8.0), Color(1, 1, 1, 0.18), 1.0)
		var y := origin.y + HEADER_HEIGHT + 18.0
		for row: Dictionary in _tables[side]:
			var name_colour: Color = YOU if row["is_player"] else Color(0.96, 0.96, 0.93)
			if not row["alive"]:
				name_colour.a = 0.45
			var tag: String = row.get("tag", "")
			var badge: String = row.get("badge", "")
			var name_x := x + (CrewBadge.advance(BADGE_PX) if badge != "" else 0.0) # a human wears a crew badge before its name
			CrewBadge.draw(self, Vector2(x, y - BADGE_PX + 1.0), BADGE_PX, badge, Color(BLUE if side == 0 else RED, name_colour.a))
			var name_room := NAME_ROOM - (name_x - x) - (font.get_string_size(tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 6.0 if tag != "" else 0.0)
			var px := name_px(font, row["name"], name_room)
			draw_string(font, Vector2(name_x, y), row["name"], HORIZONTAL_ALIGNMENT_LEFT, name_room, px, name_colour)
			if tag != "":
				var name_width := minf(font.get_string_size(row["name"], HORIZONTAL_ALIGNMENT_LEFT, -1, px).x, name_room)
				draw_string(font, Vector2(name_x + name_width + 6.0, y - 1.0), tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(DIM, name_colour.a))
			var cells: Array = [row["kills"], row["deaths"], row["flags"]]
			for i in 3:
				draw_string(font, Vector2(x + 190.0 + i * 60.0, y), str(cells[i]), HORIZONTAL_ALIGNMENT_CENTER, 60.0, 17, name_colour)
			y += ROW_HEIGHT
	draw_line(Vector2(origin.x + column_width, origin.y + 20.0), Vector2(origin.x + column_width, origin.y + PANEL_SIZE.y - 20.0), Color(1, 1, 1, 0.15), 1.0)
