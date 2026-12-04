class_name KillFeed
extends Control
# The last few kills, newest on top, in the top-right corner: killer, how, victim, each name in its team's
# colour. Rows that involve the player are highlighted. Drawn in code: no node is made per kill.

const MAX_ROWS: int = 5
const ROW_SECONDS: float = 6.0
const FADE_SECONDS: float = 0.8
const ROW_HEIGHT: float = 24.0
const FONT_SIZE: int = 15
const BLUE := Color(0.45, 0.72, 1.0)
const RED := Color(1.0, 0.45, 0.4)
const GOLD := Color(1.0, 0.82, 0.25)
const PLAIN := Color(0.93, 0.93, 0.9)
const TAG := Color(0.7, 0.72, 0.76) # the BOT tag beside a bot's name (BotTag)
const BADGE_PX: float = 13.0 # the crew badge before a human's name (CrewBadge, feature party)
const MIN_FONT_SIZE: int = 12 # a row wider than its room is set smaller, down to this
const BASE_WIDTH: float = 1280.0 # the screen the feed's box (314 px) is laid out for; a wider one adds half its extra

## Newest first. Each: {killer, victim (String), killer_team, victim_team (int, -1 = none), killer_tag, victim_tag ("BOT"
## or ""), killer_badge, victim_badge (the name a human's crew badge is drawn from, "" for a bot), headshot, mine
## (bool), age (float)}
var entries: Array[Dictionary] = []

func add_kill(victim: BaseCharacter, killer: BaseCharacter, is_headshot: bool) -> void:
	entries.push_front({
		"killer": killer.character_name if killer else "",
		"killer_team": int(killer.team) if killer else -1,
		"victim": victim.character_name,
		"victim_team": int(victim.team),
		"killer_tag": BotTag.label(killer) if killer else "",
		"victim_tag": BotTag.label(victim),
		"killer_badge": killer.character_name if killer and not BotTag.is_bot(killer) else "",
		"victim_badge": "" if BotTag.is_bot(victim) else victim.character_name,
		"headshot": is_headshot,
		"mine": victim.is_player_controlled() or (killer != null and killer.is_player_controlled()),
		"by_me": killer != null and killer != victim and killer.is_player_controlled(), # its own style (lane killmark)
		"age": 0.0,
		"verb": JuiceVerbs.pick(killer, is_headshot), # lane juice: a joke verb per weapon, never twice running
	})
	if entries.size() > MAX_ROWS:
		entries = KillmarkFeed.trim(entries, MAX_ROWS) # the player's own kill stays >= 4 s
	queue_redraw()

## Where the rows draw now (calmhud's cover audit): the box of the rows on screen, not the whole control
func drawn_rect() -> Rect2:
	return Rect2(get_global_rect().position, Vector2(size.x, entries.size() * ROW_HEIGHT))

func _process(delta: float) -> void:
	if entries.is_empty():
		return
	for entry in entries:
		entry["age"] += delta
	entries = entries.filter(func(e: Dictionary) -> bool: return e["age"] < ROW_SECONDS)
	queue_redraw()

## The pieces of one row, left to right: [text, colour]. A bot's name is followed by its tag.
static func row_parts(entry: Dictionary) -> Array:
	var parts: Array = []
	if entry["killer"] != "":
		parts.append([entry["killer"], team_color(entry["killer_team"])])
		if entry.get("killer_tag", "") != "":
			parts.append([" " + entry["killer_tag"], TAG])
		parts.append(["  %s  " % entry.get("verb", "headshot" if entry["headshot"] else "dropped"), GOLD if entry["headshot"] else PLAIN])
	parts.append([entry["victim"], team_color(entry["victim_team"])])
	if entry.get("victim_tag", "") != "":
		parts.append([" " + entry["victim_tag"], TAG])
	if entry["killer"] == "":
		parts.append(["  went down", PLAIN])
	return parts

## For each piece of row_parts(entry): the name whose crew badge is drawn before it, or "" (a human's name only)
static func badge_parts(entry: Dictionary) -> Array:
	var out: Array = []
	if entry["killer"] != "":
		out.append(entry.get("killer_badge", ""))
		if entry.get("killer_tag", "") != "":
			out.append("")
		out.append("")
	out.append(entry.get("victim_badge", ""))
	if entry.get("victim_tag", "") != "":
		out.append("")
	if entry["killer"] == "":
		out.append("")
	return out

## The width of a row's pieces and badges at type size `px`
static func row_width(font: Font, entry: Dictionary, px: int) -> float:
	var parts: Array = row_parts(entry)
	var badges: Array = badge_parts(entry)
	var width := 0.0
	for i in parts.size():
		width += font.get_string_size(parts[i][0], HORIZONTAL_ALIGNMENT_LEFT, -1, px).x + (CrewBadge.advance(BADGE_PX * px / FONT_SIZE) if badges[i] != "" else 0.0)
	return width

## The type size of a row: 15, or smaller (never under 12) when two long callsigns make it wider than `room` px.
## The feed's upper rows share their band with the top banner: a row that grows left ends on the tickets.
static func row_px(font: Font, entry: Dictionary, room: float) -> int:
	var px := FONT_SIZE
	while px > MIN_FONT_SIZE and row_width(font, entry, px) > room:
		px -= 1
	return px

## The px a row's text may take: the feed's own box, and half of what a screen wider than 1280 px adds (the banner
## stays in the middle, the feed in the corner)
func row_room() -> float:
	return size.x + maxf(0.0, (get_viewport_rect().size.x - BASE_WIDTH) * 0.5)

static func team_color(team: int) -> Color:
	return TeamPalette.shade(BLUE, team) if team == BaseCharacter.Team.BLUE else (TeamPalette.shade(RED, team) if team == BaseCharacter.Team.RED else PLAIN)

func _draw() -> void:
	var font := get_theme_default_font()
	var y := 0.0
	for entry in entries:
		var alpha := clampf((ROW_SECONDS - entry["age"]) / FADE_SECONDS, 0.0, 1.0)
		var parts: Array = row_parts(entry)
		var badges: Array = badge_parts(entry)
		var px := row_px(font, entry, row_room())
		var badge_px := BADGE_PX * px / FONT_SIZE
		var width := row_width(font, entry, px)
		var x := size.x - width - 10.0
		KillmarkFeed.draw_box(self, Rect2(x - 10.0, y, width + 20.0, ROW_HEIGHT - 3.0), entry, alpha) # own kill: gold box and border
		for i in parts.size():
			var part: Array = parts[i]
			var colour: Color = part[1]
			colour.a = alpha
			if badges[i] != "":
				CrewBadge.draw(self, Vector2(x, y + 17.0 - badge_px), badge_px, badges[i], colour)
				x += CrewBadge.advance(badge_px)
			draw_string_outline(font, Vector2(x, y + 16.0), part[0], HORIZONTAL_ALIGNMENT_LEFT, -1, px, 4, Color(0, 0, 0, 0.7 * alpha))
			draw_string(font, Vector2(x, y + 16.0), part[0], HORIZONTAL_ALIGNMENT_LEFT, -1, px, colour)
			x += font.get_string_size(part[0], HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
		y += ROW_HEIGHT
