class_name KillmarkFeed
extends RefCounted
# The player's own kill in the kill feed (lane killmark): a row where the player is the killer gets a style of its
# own, a brighter gold box with a gold border, apart from a row where the player fell (the old dim gold box) and from
# every other row. It also stays at least OWN_SECONDS: in a busy fight six kills in two seconds used to push it out
# of the five rows before it could be read. KillFeed (scripts/kill_feed.gd) calls these two.

const OWN_SECONDS: float = 4.0
const BACK := Color(0.04, 0.07, 0.13, 0.62)
const MINE_BACK := Color(0.32, 0.26, 0.05, 0.75) # a row with the player in it (the player fell)
const OWN_BACK := Color(0.45, 0.34, 0.04, 0.85) # the player's own kill
const OWN_BORDER := Color(1.0, 0.82, 0.25, 0.95) # KillFeed.GOLD, as the kill confirm on the crosshair
const BORDER_PX: float = 2.0

## {back: Color, border: Color (or absent)} of a feed row
static func style(entry: Dictionary) -> Dictionary:
	if entry.get("by_me", false):
		return {"back": OWN_BACK, "border": OWN_BORDER}
	return {"back": MINE_BACK if entry["mine"] else BACK}

## Keeps `max_rows` rows, newest first: the oldest row goes, unless it is the player's own kill younger than
## OWN_SECONDS (then the oldest other row goes instead)
static func trim(entries: Array[Dictionary], max_rows: int) -> Array[Dictionary]:
	var out := entries.duplicate()
	while out.size() > max_rows:
		var drop := out.size() - 1
		while drop >= 0 and out[drop].get("by_me", false) and out[drop]["age"] < OWN_SECONDS:
			drop -= 1
		out.remove_at(drop if drop >= 0 else out.size() - 1)
	return out

## Draws a row's box (and its border)
static func draw_box(canvas: CanvasItem, rect: Rect2, entry: Dictionary, alpha: float) -> void:
	var st := style(entry)
	var back: Color = st["back"]
	back.a *= alpha
	canvas.draw_rect(rect, back)
	if st.has("border"):
		var border: Color = st["border"]
		border.a *= alpha
		canvas.draw_rect(rect, border, false, BORDER_PX)
