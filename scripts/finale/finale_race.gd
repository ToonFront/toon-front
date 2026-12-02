class_name FinaleRace
extends Control
# Lane finale (2026-11-28, item 4): the two ticket bars race from the tickets each side started with down to the
# final count, over RACE_S, easing out, so the loser's bar is seen running dry. Drawn, not a theme ProgressBar: the
# team colours come from TeamPalette (the colour-blind presets too).

const RACE_S := 2.0
const BAR_H := 14.0
const GAP := 8.0

var start_tickets := 100
var final := Vector2i.ZERO
var elapsed := 0.0
var teams: Array = [BaseCharacter.Team.BLUE, BaseCharacter.Team.RED]

func setup(start: int, blue: int, red: int) -> void:
	start_tickets = maxi(1, start)
	final = Vector2i(blue, red)
	elapsed = 0.0
	process_mode = Node.PROCESS_MODE_ALWAYS
	custom_minimum_size = Vector2(380.0, BAR_H * 2.0 + GAP + 4.0)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

## The two bars' counts now (blue, red)
func values() -> Vector2:
	var k := clampf(elapsed / RACE_S, 0.0, 1.0)
	var ease_k := 1.0 - pow(1.0 - k, 3.0)
	return Vector2(lerpf(start_tickets, final.x, ease_k), lerpf(start_tickets, final.y, ease_k))

func done() -> bool:
	return elapsed >= RACE_S

func _process(delta: float) -> void:
	if elapsed < RACE_S:
		elapsed += delta
		queue_redraw()

func _draw() -> void:
	var v := values()
	var font := ThemeDB.fallback_font
	var label_w := 44.0
	var w := size.x - label_w
	for i in 2:
		var y := i * (BAR_H + GAP)
		var share := clampf((v.x if i == 0 else v.y) / start_tickets, 0.0, 1.0)
		draw_rect(Rect2(0.0, y, w, BAR_H), Color(0.0, 0.0, 0.0, 0.35))
		draw_rect(Rect2(0.0, y, w * share, BAR_H), TeamPalette.color(teams[i]))
		draw_string(font, Vector2(w + 6.0, y + BAR_H - 1.0), str(roundi(v.x if i == 0 else v.y)), HORIZONTAL_ALIGNMENT_LEFT, label_w - 6.0, 14)
